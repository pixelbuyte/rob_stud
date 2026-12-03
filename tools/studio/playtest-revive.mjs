#!/usr/bin/env node
// Revival + Starter Pack playtest. node tools/studio/playtest-revive.mjs [--keep]
import { StudioMcp } from './mcp.mjs';

const args = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, timeoutMs = 60000) => {
  for (let attempt = 1; ; attempt++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, timeoutMs); }
    catch (e) { if (attempt >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(2500); }
  }
};
const checks = [];
const check = (name, ok, detail) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail !== undefined ? `  (${detail})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] return tostring(game.ServerStorage.CrosswireDev:Invoke(${JSON.stringify(cmd)}, p.UserId))`);
const me = () => run('Server', `local c = game.Players:GetPlayers()[1].Character local h = c and c:FindFirstChildOfClass("Humanoid") return tostring(c and c:GetAttribute("Downed")) .. " " .. tostring(h and math.floor(h.Health))`);

try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (!studio) throw new Error('No Studio connected.');
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(8000); }
  await run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() if game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") ~= "Active" then game.ServerStorage:WaitForChild("CrosswireDev"):Invoke("/cwsolo", p.UserId) end return "ok"`);
  let live = false;
  for (let i = 0; i < 40 && !live; i++) {
    live = (await run('Server', `local p = game.Players:GetPlayers()[1] local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid") return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active" and h ~= nil and h.Health > 0)`)).startsWith('true');
    if (!live) await sleep(3000);
  }
  check('match reached live play', live);
  if (!live) throw new Error('match never went live');
  await dev('/cwtime 600');
  // Park enemies; keep teammate bots far for now.
  await run('Server', `
    local p = game.Players:GetPlayers()[1]
    for _, b in workspace.CrosswireBots:GetChildren() do
      if b:FindFirstChild("HumanoidRootPart") then b.HumanoidRootPart.Anchored = true b:PivotTo(CFrame.new(math.random(-90, 90), -150, math.random(-90, 90))) end
    end return "parked"`);
  await sleep(1000);

  const down = await dev('/cwhurt 150');
  const s1 = await me();
  check('lethal hit downs the player (Health 1)', s1 === 'true 1', `${s1}; ${down}`);
  const ui = await run('Client', `return tostring(game.Players.LocalPlayer.PlayerGui:FindFirstChild("BlacklineDowned") ~= nil)`);
  check('downed screen shown', ui === 'true');
  const prompt = await run('Server', `local c = game.Players:GetPlayers()[1].Character return tostring(c.HumanoidRootPart:FindFirstChild("RevivePrompt") ~= nil)`);
  check('revive prompt on the downed player', prompt === 'true');

  // Bring a teammate bot next to us and let it revive.
  const bring = await run('Server', `
    local p = game.Players:GetPlayers()[1]
    local root = p.Character.HumanoidRootPart
    for _, b in workspace.CrosswireBots:GetChildren() do
      local h = b:FindFirstChildOfClass("Humanoid")
      if b:GetAttribute("CrosswireTeam") == p.Team.Name and h and h.Health > 0 then
        b.HumanoidRootPart.Anchored = false
        b:PivotTo(root.CFrame * CFrame.new(3, 0, 0))
        return b.Name
      end
    end return "none"`);
  await sleep(6000);
  const s2 = await me();
  check('teammate bot revives (35 HP, then normal regen)', s2.startsWith('nil ') && Number(s2.split(' ')[1]) >= 35, `${s2} (bot ${bring})`);

  // Second down with every teammate parked: bleed out after 15 s.
  await run('Server', `local p = game.Players:GetPlayers()[1] for _, b in workspace.CrosswireBots:GetChildren() do if b:FindFirstChild("HumanoidRootPart") then b.HumanoidRootPart.Anchored = true b:PivotTo(CFrame.new(math.random(-90, 90), -150, math.random(-90, 90))) end end return "ok"`);
  await dev('/cwhurt 150');
  const s3 = await me();
  await sleep(16500);
  const s4 = await me();
  check('bleeds out after 15 s alone', s3.startsWith('true') && /0$/.test(s4), `${s3} -> ${s4}`);

  const pack = await run('Client', `
    local ok, mod = pcall(require, game.Players.LocalPlayer.PlayerScripts.CrosswireClient.Screens.Armory.StarterPack)
    return tostring(ok) .. " " .. tostring(game.Players.LocalPlayer:GetAttribute("StarterPackOwned"))`);
  check('starter pack module loads (product id 0: coming soon)', pack.startsWith('true'), pack);
  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /ReviveSystem|PurchaseSystem|DownedController|StarterPack|DataService.*:\d+:|\[Crosswire bot\]/.test(l) && /error|attempt|:\d+:/i.test(l));
  check('no revive / purchase errors', errs.length === 0, errs[0]);
} catch (err) {
  check('playtest ran', false, err.message);
} finally {
  if (studio && !args.includes('--keep')) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const failed = checks.filter((c) => !c).length;
  console.log(`\n${checks.length - failed}/${checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
