#!/usr/bin/env node
// One-command Recon Drone playtest through Studio's MCP server (replaces ~40 manual tool calls).
//
//   node tools/studio/playtest-drone.mjs [--studio <id|name>] [--keep]
//
// Starts a playtest (if Studio is in Edit), queues a solo match with bots, waits for live play, parks every
// bot except one frozen enemy, launches the drone from the client, fires 6 gun rounds and 1 grenade at the
// enemy, then checks the server results and stops the playtest (unless --keep). Exit code 0 = all checks pass.
// Studio must be open on the BLACKLINE place with its MCP server on, and the code synced (tools/studio/sync.mjs).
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
const checks = [];
const check = (name, ok, detail) => { checks.push({ name, ok: !!ok, detail }); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`); };

try {
  const studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
  const wanted = option('--studio');
  studio = wanted ? studios.find((s) => s.id === wanted || s.name === wanted) : studios[0];
  if (!studio) throw new Error('No Studio connected. Open the place and enable the MCP server.');
  console.log(`studio ${studio.name} (${studio.mode})`);

  if (studio.mode !== 'Play') {
    await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {});
    await sleep(8000);
  }

  // Queue a solo match.
  console.log(await run('Server', `
    local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
    local st = game.ReplicatedStorage.CrosswireState
    if st:GetAttribute("Phase") == "Active" then return "already live" end
    return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke("/cwsolo", p.UserId))`));

  // Wait for live play with short polls (long single calls time out over MCP).
  let live = false;
  for (let i = 0; i < 40 && !live; i++) {
    const s = await run('Server', `
      local st = game.ReplicatedStorage.CrosswireState
      local p = game.Players:GetPlayers()[1]
      local h = p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
      return tostring(st:GetAttribute("Phase") == "Active" and h ~= nil and h.Health > 0) .. " " .. tostring(st:GetAttribute("Phase")) .. "/" .. tostring(st:GetAttribute("SessionPhase"))`);
    live = s.startsWith('true');
    if (!live) await sleep(3000);
  }
  check('match reached live play', live);
  if (!live) throw new Error('match never went live');

  // Arena setup: long timer, protected pilot, one frozen enemy, drone kept alive, hit logs.
  console.log(await run('Server', `
    local CS = game:GetService("CollectionService")
    local p = game.Players:GetPlayers()[1]
    game.ServerStorage.CrosswireDev:Invoke("/cwtime 600", p.UserId)
    for k in p:GetAttributes() do if k:find("GadgetReady") then p:SetAttribute(k, nil) end end
    if not p.Character:FindFirstChildOfClass("ForceField") then Instance.new("ForceField", p.Character).Visible = false end
    local myTeam = p.Team and p.Team.Name
    local enemy
    for _, b in workspace.CrosswireBots:GetChildren() do
      local bh = b:FindFirstChildOfClass("Humanoid")
      if b:GetAttribute("CrosswireTeam") ~= myTeam and bh and bh.Health > 0 and not enemy then enemy = b
      else b.HumanoidRootPart.Anchored = true b:PivotTo(CFrame.new(math.random(-90, 90), -150, math.random(-90, 90))) end
    end
    _G.__pt = { enemy = enemy, hp = {}, fires = 0 }
    workspace:SetAttribute("PtEnemy", nil)
    enemy.Humanoid.HealthChanged:Connect(function(hp) table.insert(_G.__pt.hp, math.floor(hp)) end)
    local remote = game.ReplicatedStorage.CrosswireNet.DroneFire
    if _G.__ptConn then _G.__ptConn:Disconnect() end
    _G.__ptConn = remote.OnServerEvent:Connect(function() _G.__pt.fires += 1 end)
    task.spawn(function()
      for i = 1, 600 do
        local d = CS:GetTagged("BlacklineDrone")[1]
        if d then
          task.wait(0.6)
          d:SetAttribute("Health", 1000)
          local cf = d:GetPivot()
          local flat = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z).Unit
          local params = RaycastParams.new() params.FilterDescendantsInstances = { enemy, d, p.Character }
          local down = workspace:Raycast(cf.Position + flat * 16 + Vector3.new(0, 15, 0), Vector3.new(0, -60, 0), params)
          if down then
            enemy.HumanoidRootPart.Anchored = true
            enemy:PivotTo(CFrame.lookAt(down.Position + Vector3.new(0, 3, 0), Vector3.new(cf.X, down.Position.Y + 3, cf.Z)))
            enemy.Humanoid.Health = enemy.Humanoid.MaxHealth
            workspace:SetAttribute("PtEnemy", enemy.Name)
          end
          return
        end
        task.wait(0.1)
      end
    end)
    return "enemy " .. enemy.Name .. " on " .. tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("ArenaId"))`));

  // Launch, shoot 6 rounds, throw 1 grenade (all from the client, like the real controls do).
  const client = await run('Client', `
    local Net = require(game.ReplicatedStorage.CrosswireShared.Net)
    local look = workspace.CurrentCamera.CFrame.LookVector
    Net.event("GadgetUse"):FireServer("recon_drone", Vector3.new(look.X, 0, look.Z).Unit)
    for i = 1, 50 do task.wait(0.1) if workspace:GetAttribute("PtEnemy") then break end end
    local d = game:GetService("CollectionService"):GetTagged("BlacklineDrone")[1]
    local e = workspace.CrosswireBots:FindFirstChild(workspace:GetAttribute("PtEnemy") or "")
    if not (d and e) then return "launch-failed" end
    local a0, g0 = d:GetAttribute("Ammo"), d:GetAttribute("Grenades")
    for i = 1, 6 do
      Net.event("DroneFire"):FireServer("gun", (e.UpperTorso.Position - d:GetPivot().Position).Unit)
      task.wait(0.16)
    end
    Net.event("DroneFire"):FireServer("grenade", (e.HumanoidRootPart.Position - d:GetPivot().Position).Unit)
    task.wait(2.5)
    return string.format("%d %d %d %d", a0, g0, d:GetAttribute("Ammo") or -1, d:GetAttribute("Grenades") or -1)`, 90000);
  check('drone launched with ammo', client !== 'launch-failed', client);
  if (client !== 'launch-failed') {
    const [a0, g0, a1, g1] = client.split(' ').map(Number);
    check('starts with 40 rounds and 2 grenades', a0 === 40 && g0 === 2, `${a0} | ${g0}`);
    check('server counted 6 rounds', a0 - a1 === 6, `${a0} -> ${a1}`);
    check('server counted 1 grenade', g0 - g1 === 1, `${g0} -> ${g1}`);
  }

  const server = JSON.parse(await run('Server', `
    local pt = _G.__pt
    local h = pt.enemy:FindFirstChildOfClass("Humanoid")
    return game:GetService("HttpService"):JSONEncode({ hp = pt.hp, fires = pt.fires, enemyHp = h and h.Health or -1 })`));
  check('server received 7 fire messages', server.fires === 7, `${server.fires}`);
  check('enemy took damage', server.hp.length > 0 && Math.min(...server.hp, 100) < 100, `hp ${server.hp.join(',') || 'unchanged'}`);

  const errors = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const ours = errors.split('\n').filter((l) => /GadgetSystem|DroneController|DroneFire/.test(l) && /error|attempt|nil/i.test(l));
  check('no drone errors in the output', ours.length === 0, ours[0]);
} catch (err) {
  check('playtest ran', false, err.message);
} finally {
  if (studio && !args.includes('--keep')) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const failed = checks.filter((c) => !c.ok).length;
  console.log(`\n${checks.length - failed}/${checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
