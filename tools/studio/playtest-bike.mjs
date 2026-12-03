#!/usr/bin/env node
// One-command NIGHTSHIFT bike playtest through Studio's MCP server.
//
//   node tools/studio/playtest-bike.mjs [--studio <id|name>] [--keep]
//
// Starts a playtest, queues a solo match, mounts the player with /cwbike, then checks: rider armor on
// (attribute + plates + HUD), driving with the real W key, ramming a frozen enemy placed in the path,
// the side pods (BikeFire: heat drops, enemy hurt), armor soaking a /cwboom blast before health, and
// getting off with F (armor and plates removed). Exit code 0 = all checks pass.
import { StudioMcp } from './mcp.mjs';

const args = process.argv.slice(2);
const option = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const mcp = await new StudioMcp().init();
let studio;
const run = async (datamodel_type, code, timeoutMs = 60000) => {
  // Studio's MCP bridge sometimes drops a call while play mode settles; retry those.
  for (let attempt = 1; ; attempt++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type, code }, timeoutMs); }
    catch (e) { if (attempt >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(2500); }
  }
};
const keys = (actions) => mcp.call('user_keyboard_input', { studio_id: studio.id, datamodel_type: 'Client', actions }, 30000).catch(() => '');
const checks = [];
const check = (name, ok, detail) => { checks.push({ name, ok: !!ok }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail !== undefined ? `  (${detail})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] return tostring(game.ServerStorage.CrosswireDev:Invoke(${JSON.stringify(cmd)}, p.UserId))`);

try {
  const studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
  const wanted = option('--studio');
  studio = wanted ? studios.find((s) => s.id === wanted || s.name === wanted) : studios[0];
  if (!studio) throw new Error('No Studio connected.');
  console.log(`studio ${studio.name} (${studio.mode})`);
  if (studio.mode !== 'Play') {
    await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {});
    await sleep(8000);
  }
  console.log(await run('Server', `
    local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
    if game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active" then return "already live" end
    return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke("/cwsolo", p.UserId))`));
  let live = false;
  for (let i = 0; i < 40 && !live; i++) {
    const s = await run('Server', `
      local st = game.ReplicatedStorage.CrosswireState
      local p = game.Players:GetPlayers()[1]
      local h = p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
      return tostring(st:GetAttribute("Phase") == "Active" and h ~= nil and h.Health > 0)`);
    live = s.startsWith('true');
    if (!live) await sleep(3000);
  }
  check('match reached live play', live);
  if (!live) throw new Error('match never went live');
  await dev('/cwtime 600');

  const bikes = await run('Server', `
    local n = 0 for _, b in workspace.BlacklineVehicles:GetChildren() do n += 1 end
    return n .. " bikes on " .. tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("ArenaId"))`);
  check('bikes spawned for the match', /^[1-9]/.test(bikes), bikes);

  // Park every bot; mount.
  await run('Server', `
    for _, b in workspace.CrosswireBots:GetChildren() do
      if b:FindFirstChild("HumanoidRootPart") then b.HumanoidRootPart.Anchored = true b:PivotTo(CFrame.new(math.random(-90, 90), -150, math.random(-90, 90))) end
    end return "parked"`);
  const ride = await dev('/cwbike here');
  // The frozen enemy still shoots back; shield the rider until the armor check.
  await run('Server', 'local c = game.Players:GetPlayers()[1].Character if c and not c:FindFirstChildOfClass("ForceField") then Instance.new("ForceField", c).Visible = false end return "shielded"');
  check('mounted with /cwbike', ride.startsWith('riding'), ride);
  await sleep(1500);
  const armor = await run('Client', `
    local c = game.Players.LocalPlayer.Character
    local gui = game.Players.LocalPlayer.PlayerGui:FindFirstChild("BlacklineBikeHud")
    local plates = c:FindFirstChild("RiderArmor")
    return string.format("%s %s %d %s", tostring(c:GetAttribute("Armor")), tostring(c:GetAttribute("ArmorMax")), plates and #plates:GetChildren() or 0, tostring(gui ~= nil))`);
  const [a, aMax, plates, gui] = armor.split(' ');
  check('rider armor 60/60 while riding', a === '60' && aMax === '60', `${a}/${aMax}`);
  check('armor plates worn', Number(plates) >= 9, `${plates} parts`);
  check('bike HUD shown', gui === 'true');

  // Put a frozen enemy 30 studs ahead on the ground in the bike's path.
  console.log(await run('Server', `
    local p = game.Players:GetPlayers()[1]
    local bike for _, b in workspace.BlacklineVehicles:GetChildren() do if b:GetAttribute("RiderId") == p.UserId then bike = b end end
    local enemy
    for _, b in workspace.CrosswireBots:GetChildren() do
      local h = b:FindFirstChildOfClass("Humanoid")
      if b:GetAttribute("CrosswireTeam") ~= (p.Team and p.Team.Name) and h and h.Health > 0 then enemy = b break end
    end
    local cf = bike:GetPivot()
    local params = RaycastParams.new() params.FilterDescendantsInstances = { bike, enemy, p.Character }
    local spot = cf.Position + cf.LookVector * 20
    local hit = workspace:Raycast(spot + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0), params)
    local ground = hit and hit.Position or spot
    enemy:PivotTo(CFrame.new(ground + Vector3.new(0, 3, 0)))
    for _, f in enemy:GetChildren() do if f:IsA("ForceField") then f:Destroy() end end
    enemy.Humanoid.Health = enemy.Humanoid.MaxHealth
    _G.__bt = { enemy = enemy, bike = bike, hp = {}, start = cf.Position }
    enemy.Humanoid.HealthChanged:Connect(function(hp) table.insert(_G.__bt.hp, math.floor(hp)) end)
    return "enemy at " .. tostring(math.floor((ground - cf.Position).Magnitude)) .. " studs, clear path: " .. tostring(workspace:Spherecast(cf.Position + Vector3.new(0, 1.9, 0), 1.15, cf.LookVector * 20, params) == nil)`));

  await keys([{ action: 'keyDown', key_code: 'W' }, { action: 'wait', wait_time_ms: 2600 }, { action: 'keyUp', key_code: 'W' },
    { action: 'keyDown', key_code: 'S' }, { action: 'wait', wait_time_ms: 1600 }, { action: 'keyUp', key_code: 'S' }]);
  await sleep(1500);
  const drive = JSON.parse(await run('Server', `
    local bt = _G.__bt
    local moved = (bt.bike:GetPivot().Position - bt.start)
    return game:GetService("HttpService"):JSONEncode({ moved = math.floor(Vector3.new(moved.X, 0, moved.Z).Magnitude), hp = bt.hp })`));
  check('W key drives the bike forward', drive.moved > 10, `${drive.moved} studs`);
  check('ramming hurt the enemy', drive.hp.length > 0 && Math.min(...drive.hp) < 100, `hp ${drive.hp.join(',') || 'unchanged'}`);

  // Side pods: re-place the enemy 25 studs ahead, fire 6 rounds straight at it.
  await run('Server', `
    local bt = _G.__bt
    local p = game.Players:GetPlayers()[1]
    -- The ram may have killed the first enemy: take any living enemy bot.
    if bt.enemy.Humanoid.Health <= 0 or bt.enemy.Parent == nil then
      for _, b in workspace.CrosswireBots:GetChildren() do
        local h = b:FindFirstChildOfClass("Humanoid")
        if b:GetAttribute("CrosswireTeam") ~= (p.Team and p.Team.Name) and h and h.Health > 0 then bt.enemy = b break end
      end
      bt.enemy.Humanoid.HealthChanged:Connect(function(hp) table.insert(_G.__bt.hp, math.floor(hp)) end)
    end
    local cf = bt.bike:GetPivot()
    bt.enemy:PivotTo(CFrame.new(cf.Position + cf.LookVector * 25 + Vector3.new(0, 3, 0)))
    bt.enemy.HumanoidRootPart.Anchored = true
    for _, f in bt.enemy:GetChildren() do if f:IsA("ForceField") then f:Destroy() end end
    bt.enemy.Humanoid.Health = bt.enemy.Humanoid.MaxHealth
    bt.hp = {}
    workspace:SetAttribute("BtEnemy", bt.enemy.Name)
    return "ok"`);
  // Aim from the server's muzzles (the server fires from its own bike pose), and measure client/server drift.
  await run('Server', `
    local bt = _G.__bt
    for _, tag in { "L", "R" } do
      local pod = bt.bike:FindFirstChild("Pod_" .. tag, true)
      workspace:SetAttribute("PodDir" .. tag, (bt.enemy.UpperTorso.Position - pod.Muzzle.WorldPosition).Unit)
    end
    workspace:SetAttribute("ServerBikePos", bt.bike:GetPivot().Position)
    return "ok"`);
  const gap = await run('Client', `
    local bike for _, b in workspace.BlacklineVehicles:GetChildren() do if b:GetAttribute("RiderId") == game.Players.LocalPlayer.UserId then bike = b end end
    task.wait(0.3)
    local s = workspace:GetAttribute("ServerBikePos")
    local c = bike:GetPivot().Position
    return tostring(math.floor(Vector3.new(c.X - s.X, 0, c.Z - s.Z).Magnitude * 10) / 10)`);
  check('client and server agree on the bike position', Number(gap) < 3, gap + ' studs apart');
  const fired = await run('Client', `
    local Net = require(game.ReplicatedStorage.CrosswireShared.Net)
    local bike for _, b in workspace.BlacklineVehicles:GetChildren() do if b:GetAttribute("RiderId") == game.Players.LocalPlayer.UserId then bike = b end end
    local e = workspace.CrosswireBots:FindFirstChild(workspace:GetAttribute("BtEnemy"))
    local h0 = bike:GetAttribute("Heat")
    for i = 1, 6 do
      local pod = bike:FindFirstChild(i % 2 == 1 and "Pod_L" or "Pod_R", true)
      Net.event("BikeFire"):FireServer(workspace:GetAttribute(i % 2 == 1 and "PodDirR" or "PodDirL")) -- the server alternates, starting with the right pod
      task.wait(0.15)
    end
    task.wait(0.4)
    return h0 .. " " .. tostring(bike:GetAttribute("Heat"))`);
  const [h0, h1] = fired.split(' ').map(Number);
  check('side pods use heat', h0 - h1 >= 5, `${h0} -> ${h1}`);
  const podHp = JSON.parse(await run('Server', `return game:GetService("HttpService"):JSONEncode(_G.__bt.hp)`));
  const lane = await run('Server', `
    local bt = _G.__bt
    local pod = bt.bike:FindFirstChild("Pod_L", true)
    local o = pod.Muzzle.WorldPosition
    local params = RaycastParams.new() params.FilterDescendantsInstances = { bt.bike, game.Players:GetPlayers()[1].Character }
    local r = workspace:Raycast(o, (bt.enemy.UpperTorso.Position - o).Unit * 260, params)
    return r and (r.Instance:GetFullName() .. " @" .. math.floor((r.Position - o).Magnitude)) or "nothing"`);
  check('side pods hurt the enemy', podHp.length > 0 && Math.min(...podHp) < 100, `hp ${podHp.join(',') || 'unchanged'}; pod ray hits ${lane}`);

  await run('Server', 'local bt = _G.__bt bt.enemy.Humanoid.Health = 0 for _, b in workspace.CrosswireBots:GetChildren() do if b:FindFirstChild("HumanoidRootPart") then b.HumanoidRootPart.Anchored = true b:PivotTo(CFrame.new(0, -150, 0)) end end local f = game.Players:GetPlayers()[1].Character:FindFirstChildOfClass("ForceField") if f then f:Destroy() end return "cleared"');
  // Armor soaks damage before health (25 hazard damage: armor 60 -> 35, health stays 100).
  const hurt = await dev('/cwhurt 25');
  check('armor soaked damage first', /health 100 -> 100, armor 60 -> 35/.test(hurt), hurt);
  const hurt2 = await dev('/cwhurt 50');
  check('overflow past armor reaches health', /armor 35 -> 0/.test(hurt2) && /health 100 -> 85/.test(hurt2), hurt2);

  // Get off with F.
  await keys([{ action: 'keyPress', key_code: 'F' }]);
  await sleep(1500);
  const off = await run('Server', `
    local p = game.Players:GetPlayers()[1]
    local c = p.Character
    local riding = false for _, b in workspace.BlacklineVehicles:GetChildren() do if b:GetAttribute("RiderId") == p.UserId then riding = true end end
    return tostring(riding) .. " " .. tostring(c:GetAttribute("Armor")) .. " " .. tostring(c:FindFirstChild("RiderArmor") ~= nil) .. " " .. tostring(c.Humanoid.Sit)`);
  const [stillRiding, armorOff, platesOn, sit] = off.split(' ');
  check('F gets off the bike', stillRiding === 'false' && sit === 'false', off);
  check('armor removed on foot', armorOff === 'nil' && platesOn === 'false', off);

  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const ours = log.split('\n').filter((l) => /VehicleSystem|BikeController|BikeModel|RiderArmor/.test(l));
  check('no bike errors in the output', ours.length === 0, ours[0]);
} catch (err) {
  check('playtest ran', false, err.message);
} finally {
  if (studio && !args.includes('--keep')) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const failed = checks.filter((c) => !c.ok).length;
  console.log(`\n${checks.length - failed}/${checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
