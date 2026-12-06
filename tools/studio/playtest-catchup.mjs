#!/usr/bin/env node
// Catch-up bonus + unlock banner playtest (Part 2 step 5):
//   /cwsweek 3 (two missed weeks) then 1000 season XP -> 1500 lands, the pool (3000) drops to 2500 and
//   the notice says "Welcome back"; a second 1000 -> 1500 again, no second welcome; the SEASON window
//   shows the CATCH-UP line; outside a match a season tier and a level up show as unlock banners
//   (BlacklineUnlock) instead of toasts; no errors.
import { StudioMcp } from './mcp.mjs';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, t = 90000) => { for (let a = 1; ; a++) { try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, t); } catch (e) { if (a >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(3000); } } };
const checks = [];
const check = (n, ok, d) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${n}${d !== undefined ? `  (${d})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke(${JSON.stringify(cmd)}, p.UserId))`);
const attr = async (name) => run('Server', `local v = game.Players:GetPlayers()[1]:GetAttribute(${JSON.stringify(name)}) return if v == nil then "" else tostring(v)`);
const season = async () => JSON.parse((await attr('Season')) || '{}');
// Watches BlacklineUnlock on the client for `secs` and returns the banner names seen.
const watchBanners = (secs) => run('Client', `
  local gui = game.Players.LocalPlayer.PlayerGui
  local seen, list = {}, {}
  local t0 = os.clock()
  while os.clock() - t0 < ${secs} do
    local s = gui:FindFirstChild("BlacklineUnlock")
    local h = s and s:FindFirstChild("Holder")
    if h then
      for _, c in h:GetChildren() do
        if not seen[c.Name] then
          seen[c.Name] = true
          local head = c:FindFirstChild("Headline")
          table.insert(list, c.Name .. "=" .. (head and head.Text or ""))
        end
      end
    end
    task.wait(0.1)
  end
  return table.concat(list, ";")`, 60000);
try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  for (let i = 0; i < 20 && (await attr('ProfileLoaded')) !== 'true'; i++) await sleep(1000);
  await sleep(1500);

  await dev('/cwsweek 3');
  await sleep(500);
  const s0 = await season();
  check('pool starts empty after /cwsweek', s0.catchup === 0, JSON.stringify(s0));

  const out1 = await dev('/cwsxp 1000');
  await sleep(800);
  const s1 = await season();
  check('missed weeks: 1000 XP lands as 1500', s1.xp - s0.xp === 1500, `${s0.xp} -> ${s1.xp}`);
  check('pool = 2 weeks x 1500, minus 500 used', s1.catchup === 2500, `catchup ${s1.catchup}`);
  check('notice welcomes the player back', /Welcome back/.test(out1), out1.slice(0, 140));

  const out2 = await dev('/cwsxp 1000');
  await sleep(800);
  const s2 = await season();
  check('bonus keeps paying until the pool is used', s2.xp - s1.xp === 1500 && s2.catchup === 2000, `${s1.xp} -> ${s2.xp}, catchup ${s2.catchup}`);
  check('no second welcome', !/Welcome back/.test(out2), out2.slice(0, 140));

  const panel = await run('Client', `
    local SeasonPanel = require(game.Players.LocalPlayer.PlayerScripts:FindFirstChild("SeasonPanel", true))
    SeasonPanel.open()
    task.wait(0.5)
    local label = game.Players.LocalPlayer.PlayerGui:FindFirstChild("Catchup", true)
    return label and label.Text or "missing"`);
  check('SEASON window shows the catch-up line', /CATCH-UP \+50%.*2000 BONUS XP LEFT/.test(panel), panel);
  await run('Client', `local g = game.Players.LocalPlayer.PlayerGui:FindFirstChild("BlacklineSeason") if g then g.Enabled = false end return "ok"`).catch(() => {});

  // Banners: a tier (season XP) and a level up, both outside a match.
  const view = await run('Client', `return tostring(require(game.Players.LocalPlayer.PlayerScripts:FindFirstChild("FlowController", true)).view())`);
  const level = Number(await attr('Level'));
  const watch = watchBanners(14);
  await sleep(1200);
  await dev('/cwsxp 1000');
  await sleep(500);
  await dev(`/cwxp level ${level + 1}`);
  const seen = await watch;
  check(`season tier banner shows (view ${view})`, /Banner_Season=TIER \d+ REACHED/.test(seen), seen);
  check('level up banner shows', /Banner_LevelUp=LEVEL \d+/.test(seen), seen);

  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /SeasonSystem|SeasonPanel|UnlockBanner|FlowController|Season\.luau/.test(l) && /error|Error|attempt|failed/.test(l));
  check('no catch-up / banner errors', errs.length === 0, errs[0]);
} catch (e) { check('playtest ran', false, e.message); }
finally {
  if (studio) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const f = checks.filter((c) => !c).length; console.log(`\n${checks.length - f}/${checks.length} checks passed`); process.exit(f ? 1 : 0);
}
