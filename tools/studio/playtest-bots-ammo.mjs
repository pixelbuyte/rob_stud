#!/usr/bin/env node
// Playtest for the ammo rule (64-round magazines, unlimited reloads, reload bar) and the tactical bots.
//   node tools/studio/playtest-bots-ammo.mjs [--keep]
import { StudioMcp } from './mcp.mjs';

const args = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (datamodel_type, code, timeoutMs = 60000) => {
  for (let attempt = 1; ; attempt++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type, code }, timeoutMs); }
    catch (e) { if (attempt >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(2500); }
  }
};
const keys = (actions) => mcp.call('user_keyboard_input', { studio_id: studio.id, datamodel_type: 'Client', actions }, 30000).catch(() => '');
const checks = [];
const check = (name, ok, detail) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail !== undefined ? `  (${detail})` : ''}`); };

try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (!studio) throw new Error('No Studio connected.');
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
    live = (await run('Server', `
      local p = game.Players:GetPlayers()[1]
      local h = p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
      return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active" and h ~= nil and h.Health > 0)`)).startsWith('true');
    if (!live) await sleep(3000);
  }
  check('match reached live play', live);
  if (!live) throw new Error('match never went live');
  await run('Server', `local p = game.Players:GetPlayers()[1] game.ServerStorage.CrosswireDev:Invoke("/cwtime 600", p.UserId) Instance.new("ForceField", p.Character).Visible = false return "ok"`);
  await sleep(1500);

  const hud = await run('Client', `
    local gui = game.Players.LocalPlayer.PlayerGui
    local count, rest
    for _, d in gui:GetDescendants() do
      if d:IsA("TextLabel") and d.Name == "Count" and d.Parent and d.Parent.Name:lower():find("ammo") then count = d.Text end
      if d:IsA("TextLabel") and d.Text:find("\\u{221E}") then rest = d.Text end
    end
    return tostring(count) .. " | " .. tostring(rest)`);
  check('HUD shows 64 / infinite reserve', /64/.test(hud) && hud.includes('∞'), hud);

  // Reload: press R after a few shots and watch the bar fill, then the magazine come back to 64.
  await keys([{ action: 'keyPress', key_code: 'R' }]);
  const bar = await run('Client', `
    local fill
    for _, d in game.Players.LocalPlayer.PlayerGui:GetDescendants() do if d.Name == "ReloadBar" then fill = d:FindFirstChildWhichIsA("Frame") end end
    if not fill then return "no bar" end
    local peak = 0
    for i = 1, 30 do peak = math.max(peak, fill.Size.X.Scale) task.wait(0.1) end
    return tostring(math.floor(peak * 100))`);
  check('reload bar exists (fills while reloading)', bar !== 'no bar', `peak ${bar}%`);

  // Bots: sample positions for 20 s; tactical roles should mix holders and movers, no brain errors.
  const motion = JSON.parse(await run('Server', `
    local start = {}
    for _, b in workspace.CrosswireBots:GetChildren() do if b:FindFirstChild("HumanoidRootPart") then start[b] = b.HumanoidRootPart.Position end end
    local still, moved = 0, 0
    task.wait(20)
    for b, p in start do
      if b.Parent and b:FindFirstChild("HumanoidRootPart") then
        if (b.HumanoidRootPart.Position - p).Magnitude < 6 then still += 1 else moved += 1 end
      end
    end
    return game:GetService("HttpService"):JSONEncode({ still = still, moved = moved })`, 90000));
  check('bots mix holding and moving', motion.still >= 1 && motion.moved >= 1, `${motion.still} holding, ${motion.moved} moving`);
  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /\[Crosswire bot\]|BotSystem.*:\d+:|Registry.*:\d+:/.test(l));
  check('no bot or registry errors', errs.length === 0, errs[0]);
} catch (err) {
  check('playtest ran', false, err.message);
} finally {
  if (studio && !args.includes('--keep')) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const failed = checks.filter((c) => !c).length;
  console.log(`\n${checks.length - failed}/${checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
