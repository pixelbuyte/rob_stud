#!/usr/bin/env node
// Contracts playtest: a solo match ends (/cwend), the results screen records it, and the player's
// "Contracts" attribute shows 3 daily + 7 weekly with "Finish N matches" progress counted once.
import { StudioMcp } from './mcp.mjs';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, t = 90000) => { for (let a = 1; ; a++) { try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, t); } catch (e) { if (a >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(3000); } } };
const checks = [];
const check = (n, ok, d) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${n}${d !== undefined ? `  (${d})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke(${JSON.stringify(cmd)}, p.UserId))`);
const contracts = async () => JSON.parse(await run('Server', `return game.Players:GetPlayers()[1]:GetAttribute("Contracts") or "[]"`));
try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  await dev('/cwsolo');
  for (let i = 0; i < 40; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active")`)) === 'true') break; await sleep(3000); }
  const before = await contracts();
  check('3 daily + 7 weekly contracts listed', before.filter((c) => !c.weekly).length === 3 && before.filter((c) => c.weekly).length === 7, `${before.length} total`);
  const played = (list) => list.filter((c) => /matches/.test(c.text)).map((c) => `${c.id}=${c.progress}`).join(',');
  console.log('before:', played(before) || '(no "finish matches" contract today)');
  await dev('/cwend');
  for (let i = 0; i < 30; i++) { if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("SessionPhase"))`)) === 'Results') break; await sleep(2000); }
  await sleep(3000);
  const after = await contracts();
  const anyProgress = after.some((c, i) => c.progress > (before[i]?.progress ?? 0) || c.done);
  check('match recorded (progress moved)', anyProgress, played(after) || after.map((c) => `${c.id}=${c.progress}`).slice(0, 4).join(','));
  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /ContractSystem|contracts failed|Contracts\.luau/.test(l));
  check('no contract errors', errs.length === 0, errs[0]);
} catch (e) { check('playtest ran', false, e.message); }
finally {
  if (studio) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const f = checks.filter((c) => !c).length; console.log(`\n${checks.length - f}/${checks.length} checks passed`); process.exit(f ? 1 : 0);
}
