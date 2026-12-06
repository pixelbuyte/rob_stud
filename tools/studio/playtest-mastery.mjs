#!/usr/bin/env node
// Mastery + achievements playtest (Part 2 step 2). In a solo match:
//   /cwfrag ar47_vandal 2   -> AR-47 mastery XP +200, Double Tap unlocks (2 kills inside 4 s)
//   /cwfrag glacial_slam 1  -> the Frost Axe power's kill counts for frost_axe, and as a melee kill
//   /cwmxp p9_sidekick ..   -> crossing level 5 pays 300 Credits
//   /cwmxp m45_enforcer ..  -> level 10 grants the Arctic Fang charm
//   /cwend                  -> results: First Blood unlocks from career kills; no system errors
import { StudioMcp } from './mcp.mjs';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, t = 90000) => { for (let a = 1; ; a++) { try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, t); } catch (e) { if (a >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(3000); } } };
const checks = [];
const check = (n, ok, d) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${n}${d !== undefined ? `  (${d})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke(${JSON.stringify(cmd)}, p.UserId))`);
const attr = async (name, fallback) => { const raw = await run('Server', `local v = game.Players:GetPlayers()[1]:GetAttribute(${JSON.stringify(name)}) return if v == nil then "" else tostring(v)`); return raw === '' ? fallback : raw; };
const mastery = async () => JSON.parse(await attr('Mastery', '{}'));
const achievements = async () => JSON.parse(await attr('Achievements', '[]'));
const ach = (list, id) => list.find((a) => a.id === id) ?? {};
// Mastery maths, mirrored from src/shared/Mastery.luau.
const xpForLevel = (L) => { const n = Math.min(Math.max(Math.floor(L), 1), 20) - 1; return 200 * n + Math.floor((50 * n * (n - 1)) / 2); };
try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  await dev('/cwsolo');
  for (let i = 0; i < 40; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active")`)) === 'true') break; await sleep(3000); }
  await sleep(4000); // deploy + arm after the briefing
  const list0 = await achievements();
  check('30 achievements mirrored, hidden ones masked', list0.length === 30 && list0.filter((a) => a.hidden && !a.done).every((a) => a.title === '???'), `${list0.length} listed`);

  const m0 = await mastery();
  const frag = await dev('/cwfrag ar47_vandal 2');
  await sleep(1500);
  const m1 = await mastery();
  const gained = (m1.ar47_vandal ?? 0) - (m0.ar47_vandal ?? 0);
  check('AR-47 frags add mastery XP', gained >= 200 || (m1.ar47_vandal ?? 0) >= xpForLevel(20), `${frag}; +${gained}`);
  const list1 = await achievements();
  check('Double Tap unlocks from two quick kills', ach(list1, 'double_kill').done === true, JSON.stringify(ach(list1, 'double_kill')));

  const melee0 = ach(list1, 'melee_25').progress ?? 0;
  const fragAxe = await dev('/cwfrag glacial_slam 1');
  await sleep(1500);
  const m2 = await mastery();
  check('Frost Axe power kill counts for frost_axe', (m2.frost_axe ?? 0) > (m1.frost_axe ?? 0), `${fragAxe}; frost_axe=${m2.frost_axe ?? 0}`);
  const list2 = await achievements();
  check('power kill counts as a melee kill', (ach(list2, 'melee_25').progress ?? 0) > melee0 || ach(list2, 'melee_25').done, `melee_25 ${melee0} -> ${ach(list2, 'melee_25').progress}`);

  const p9 = m2.p9_sidekick ?? 0;
  if (p9 < xpForLevel(5)) {
    const c0 = Number(await attr('Credits', '0'));
    const out = await dev(`/cwmxp p9_sidekick ${xpForLevel(5) - p9}`);
    await sleep(1000);
    const c1 = Number(await attr('Credits', '0'));
    check('mastery 5 pays 300 Credits', c1 - c0 >= 300, `${out}; credits ${c0} -> ${c1}`);
  } else {
    console.log('skip: P-9 already past mastery 5 in this profile');
  }
  const m45 = (await mastery()).m45_enforcer ?? 0;
  if (m45 < xpForLevel(10)) {
    const out = await dev(`/cwmxp m45_enforcer ${xpForLevel(10) - m45}`);
    await sleep(1000);
    const owned = await attr('Owned', '');
    check('mastery 10 grants the Arctic Fang charm', /charm_arctic_fang/.test(owned) || /Credits/.test(out), out);
  } else {
    console.log('skip: M45 already past mastery 10 in this profile');
  }

  await dev('/cwend');
  for (let i = 0; i < 30; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("SessionPhase"))`)) === 'Results') break; await sleep(2000); }
  await sleep(3000);
  const list3 = await achievements();
  check('First Blood unlocks after the match', ach(list3, 'first_blood').done === true, JSON.stringify(ach(list3, 'first_blood')));
  check('match damage best recorded', (ach(list3, 'match_damage_3000').progress ?? 0) > 0 || ach(list3, 'match_damage_3000').done, `match_damage_3000=${ach(list3, 'match_damage_3000').progress}`);
  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /MasterySystem|AchievementSystem|ProgressPanel|mastery failed|achievements failed|achievement kill hook/.test(l));
  check('no mastery / achievement errors', errs.length === 0, errs[0]);
} catch (e) { check('playtest ran', false, e.message); }
finally {
  if (studio) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const f = checks.filter((c) => !c).length; console.log(`\n${checks.length - f}/${checks.length} checks passed`); process.exit(f ? 1 : 0);
}
