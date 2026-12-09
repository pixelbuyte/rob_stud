// Upload the Ember Isle kit GLBs to Roblox as Model assets through Studio's MCP (Open Cloud).
// Needs rob_stud/assets approved under Assistant Settings > MCP Permissions > Open Cloud upload directories.
// Writes tools/emberisle/kit_assets.json: { "<lane>/<module>": assetId }. Modules already listed are skipped.
//   node tools/emberisle/upload_kit.mjs [--only a,b] [--creator <userId>]
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StudioMcp } from '../studio/mcp.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const OUT = path.join(ROOT, 'tools/emberisle/kit_assets.json');
const arg = (n) => { const i = process.argv.indexOf(n); return i > 0 ? process.argv[i + 1] : undefined; };
const only = arg('--only')?.split(',');
const creator = arg('--creator') ?? '3859647653';
const done = fs.existsSync(OUT) ? JSON.parse(fs.readFileSync(OUT, 'utf8')) : {};
const seed = arg('--seed'); // "<lane>/<module>=<operationId>" for an upload already started
const pending = [];
if (seed) { const [k, op] = seed.split('='); pending.push({ key: k, op }); }

const mcp = await new StudioMcp().init();
const studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
const studio = studios.find((s) => s.mode === 'Edit' && s.name);
if (!studio) throw new Error('no Studio place open in Edit');
const sid = studio.id;

const files = [];
for (const lane of ['emberisle', 'shared']) {
  for (const f of fs.readdirSync(path.join(ROOT, 'assets/kit', lane)).filter((f) => f.endsWith('.glb')).sort()) {
    const mod = f.slice(0, -4), key = `${lane}/${mod}`;
    if (done[key] || pending.some((p) => p.key === key)) continue;
    if (only && !only.includes(mod)) continue;
    files.push({ key, mod, p: path.join(ROOT, 'assets/kit', lane, f) });
  }
}
console.log(`studio ${studio.name}; uploading ${files.length}`);
for (const f of files) {
  const body = JSON.stringify({ request: { assetType: 'Model', displayName: `EmberIsle_${f.mod}`, description: 'Ember Isle kit module (BLACKLINE)', creationContext: { creator: { userId: creator } } } });
  try {
    const out = await mcp.call('open_cloud_invoke', { studio_id: sid, method: 'POST', endpoint: '/assets/v1/assets', body, files: [{ name: 'fileContent', path: f.p }], scopes: ['asset:read', 'asset:write'] });
    const op = JSON.parse(out.slice(out.indexOf('{'))).operationId;
    pending.push({ key: f.key, op });
    console.log('started', f.key);
  } catch (e) { console.log('FAILED', f.key, String(e.message).slice(0, 200)); }
}
const save = () => fs.writeFileSync(OUT, JSON.stringify(Object.fromEntries(Object.entries(done).sort()), null, 1) + '\n');
for (let round = 0; pending.length && round < 60; round++) {
  await new Promise((r) => setTimeout(r, 5000));
  for (const p of [...pending]) {
    const out = await mcp.call('open_cloud_invoke', { studio_id: sid, method: 'GET', endpoint: `/assets/v1/operations/${p.op}`, scopes: ['asset:read'] });
    const j = JSON.parse(out.slice(out.indexOf('{')));
    if (j.done) {
      pending.splice(pending.indexOf(p), 1);
      if (j.response?.assetId) { done[p.key] = j.response.assetId; console.log('done', p.key, j.response.assetId); }
      else console.log('ERROR', p.key, JSON.stringify(j.error ?? j).slice(0, 200));
      save();
    }
  }
}
for (const p of pending) console.log('STILL PENDING', p.key, p.op);
save();
mcp.close?.();
process.exit(0);
