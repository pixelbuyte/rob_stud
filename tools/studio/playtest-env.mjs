#!/usr/bin/env node
// Environment lane check in Studio: EnvDev self-test, mapTest for each arena, client effect counters, errors.
//   node tools/studio/playtest-env.mjs [--keep]
import { StudioMcp } from './mcp.mjs';

const args = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, timeoutMs = 120000) => {
  for (let attempt = 1; ; attempt++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, timeoutMs); }
    catch (e) { if (attempt >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(2500); }
  }
};
const checks = [];
const check = (name, ok, detail) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail !== undefined ? `  (${detail})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke(${JSON.stringify(cmd)}, p.UserId))`);

try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (!studio) throw new Error('No Studio connected.');
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }

  const self = await dev('/cwenv selftest');
  check('EnvDev self-test', /-> true/.test(self), self.slice(0, 160));
  for (const arena of ['District09', 'Blacksite', 'Frostline']) {
    const r = await dev(`/cwenv map ${arena}`);
    check(`mapTest ${arena}`, /-> true/.test(r), r.slice(0, 160));
  }
  const counts = await run('Client', `
    local ok, env = pcall(require, game.Players.LocalPlayer.PlayerScripts.CrosswireClient.Environment.EnvClient)
    if not ok then return "require failed: " .. tostring(env) end
    local h = env.hazardCounts and game:GetService("HttpService"):JSONEncode(env.hazardCounts()) or "n/a"
    local l = env.lightCounts and game:GetService("HttpService"):JSONEncode(env.lightCounts()) or "n/a"
    return h .. " | " .. l`);
  check('client env counters load', !/require failed/.test(counts), counts);

  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const lines = log.split('\n');
  const fails = lines.filter((l) => /\[EnvDev\].*FAIL|FAIL\s/.test(l)).slice(0, 8);
  if (fails.length) console.log('EnvDev FAIL lines:\n  ' + fails.join('\n  '));
  const errs = lines.filter((l) => /Environment\.|CameraService|CameraFx|HazardFx|EnvClient|KitBuilder|MapPlacer|DestructionService/.test(l) && /:\d+:/.test(l)).slice(0, 5);
  check('no environment script errors', errs.length === 0, errs[0]);
} catch (err) {
  check('playtest ran', false, err.message);
} finally {
  if (studio && !args.includes('--keep')) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const failed = checks.filter((c) => !c).length;
  console.log(`\n${checks.length - failed}/${checks.length} checks passed`);
  process.exit(failed ? 1 : 0);
}
