#!/usr/bin/env node
// Build the Ember Isle arena in the open Studio place (edit mode) through Studio's MCP server.
//
//   node tools/emberisle/build_emberisle.mjs                    # (re)build ServerStorage.CrosswireArenas.EmberIsle
//   node tools/emberisle/build_emberisle.mjs --graybox          # ignore the imported kit (shell + box cover only)
//   node tools/emberisle/build_emberisle.mjs --workspace        # build into Workspace instead (inspection)
//   node tools/emberisle/build_emberisle.mjs --normalize EmberIsleKit [--no-turn]   # after importing GLBs
//   node tools/emberisle/build_emberisle.mjs --only volcano     # rebuild just the volcano in the built arena
//   node tools/emberisle/build_emberisle.mjs --studio <name|id> # pick a Studio window when several are open
//
// Write the terrain first: node tools/emberisle/write_terrain.mjs --clear
// Builder source: tools/emberisle/EmberIsleBuilder.luau, with shells.json, layout.json and build/derived.json
// inlined. Nothing is saved or published; save the place yourself if you want to keep the result.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StudioMcp } from '../studio/mcp.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const option = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};

function longString(s) {
  let level = 0;
  while (s.includes(`]${'='.repeat(level)}]`)) level++;
  const eq = '='.repeat(level);
  return `[${eq}[\n${s}]${eq}]`;
}

const read = (p) => fs.readFileSync(path.join(here, p), 'utf8');
const source = [
  `local SHELLS_JSON = ${longString(read('shells.json'))}`,
  `local LAYOUT_JSON = ${longString(read('layout.json'))}`,
  `local COLLIDERS_JSON = ${longString(read('colliders.json'))}`,
  `local DERIVED_JSON = ${longString(read('build/derived.json'))}`,
  `local LAVA_SRC = ${longString(read('LavaDamage.server.luau'))}`,
  `local LIFT_SRC = ${longString(read('VolcanoLift.server.luau'))}`,
  read('EmberIsleBuilder.luau'),
].join('\n');
const normalize = option('--normalize');
const call = normalize
  ? `return Builder.normalize(game:GetService("ServerStorage"):WaitForChild(${JSON.stringify(normalize)}), ${!flag('--no-turn')})`
  : `return Builder.build({ graybox = ${flag('--graybox')}, workspace = ${flag('--workspace')}, only = ${JSON.stringify(option('--only') ?? null)} })`;
const code = `
local src = ${longString(source)}
local chunk, err = loadstring(src)
if not chunk then error("EmberIsleBuilder: " .. tostring(err)) end
local Builder = chunk()
${call}
`;

const mcp = await new StudioMcp().init();
try {
  // A fresh StudioMCP needs a few seconds to find the running Studio.
  let studios = [];
  for (let i = 0; i < 15 && studios.length === 0; i++) {
    studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
    if (studios.length === 0) await new Promise((r) => setTimeout(r, 2000));
  }
  const wanted = option('--studio');
  const studio = wanted ? studios.find((s) => s.name === wanted || s.id === wanted) : studios.length === 1 ? studios[0] : null;
  if (!studio) {
    console.error('Pick a Studio with --studio <name|id>. Connected:', studios.map((s) => `${s.name} (${s.id})`).join(', ') || '(none)');
    process.exit(1);
  }
  if (studio.mode && studio.mode !== 'Edit') {
    console.error(`Studio "${studio.name}" is in ${studio.mode} mode; stop the playtest first.`);
    process.exit(1);
  }
  const t0 = Date.now();
  const out = await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code }, 600000);
  console.log(out);
  console.log(`(${((Date.now() - t0) / 1000).toFixed(1)} s)`);
} finally {
  mcp.close?.();
}
process.exit(0);
