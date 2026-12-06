#!/usr/bin/env node
// Season pass playtest (Part 2 step 4):
//   the "Season" attribute shows S01; /cwsxp 1000 reaches tier 1 and pays 50 CR; tier 10 grants the
//   Cyan Tracer (or its Credits); tier 25 grants the P-9 Obsidian skin; premium stays locked while the
//   product id is 0; a finished solo match adds its profile XP to the season.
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
try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  for (let i = 0; i < 20 && (await attr('ProfileLoaded')) !== 'true'; i++) await sleep(1000);
  await sleep(1500);
  const s0 = await season();
  check('Season S01 mirrored', s0.id === 'S01', JSON.stringify(s0));

  const c0 = Number(await attr('Credits'));
  const out1 = await dev(`/cwsxp ${1000 - (s0.xp % 1000)}`);
  await sleep(800);
  const s1 = await season();
  const c1 = Number(await attr('Credits'));
  check('reaching a tier pays its free reward', s1.tier === s0.tier + 1 && c1 > c0, `${out1}; tier ${s0.tier} -> ${s1.tier}, credits ${c0} -> ${c1}`);

  const out10 = await dev(`/cwsxp ${10000 - s1.xp}`);
  await sleep(800);
  const s10 = await season();
  check('tier 10 pays the Cyan Tracer (or Credits if owned)', s10.tier >= 10 && /Tier 10: (Cyan Tracer|300 CR)/.test(out10), out10.slice(0, 160));

  const out25 = await dev(`/cwsxp ${25000 - s10.xp}`);
  await sleep(800);
  const owned = await attr('Owned');
  check('tier 25 grants the P-9 Obsidian skin', owned.split(',').includes('p9_sidekick_obsidian'), out25.slice(0, 160));
  const s25 = await season();
  check('premium stays locked (product id 0)', s25.premium === false && s25.paidPremium === 0, JSON.stringify(s25));

  await dev('/cwsolo');
  for (let i = 0; i < 40; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active")`)) === 'true') break; await sleep(3000); }
  const before = (await season()).xp;
  await dev('/cwend');
  for (let i = 0; i < 30; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("SessionPhase"))`)) === 'Results') break; await sleep(2000); }
  await sleep(3000);
  const after = (await season()).xp;
  check('match XP counts toward the season', after - before >= 100, `${before} -> ${after}`);

  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /SeasonSystem|SeasonPanel|Season\.luau|PurchaseSystem/.test(l) && /error|Error|attempt|failed/.test(l));
  check('no season errors', errs.length === 0, errs[0]);
} catch (e) { check('playtest ran', false, e.message); }
finally {
  if (studio) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const f = checks.filter((c) => !c).length; console.log(`\n${checks.length - f}/${checks.length} checks passed`); process.exit(f ? 1 : 0);
}
