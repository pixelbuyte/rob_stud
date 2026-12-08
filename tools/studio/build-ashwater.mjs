// Build the Ashwater Caldera arena in the open Studio place (edit mode) through Studio's MCP server.
//
//   node tools/studio/build-ashwater.mjs                     # (re)build ServerStorage.CrosswireArenas.Ashwater
//   node tools/studio/build-ashwater.mjs --graybox           # ignore the kit / props (shell only)
//   node tools/studio/build-ashwater.mjs --workspace         # build into Workspace instead (inspection)
//   node tools/studio/build-ashwater.mjs --no-water          # skip writing the bay's Terrain water
//   node tools/studio/build-ashwater.mjs --water             # only (re)write the Terrain water
//   node tools/studio/build-ashwater.mjs --clear-water       # remove the Terrain water
//   node tools/studio/build-ashwater.mjs --templates         # split imported AW_Kit_All / AW_Props_All into templates
//   node tools/studio/build-ashwater.mjs --normalize AshwaterKit    # re-pivot a template folder on its bounding boxes
//   node tools/studio/build-ashwater.mjs --studio <name|id>  # pick a Studio window when several are open
//
// The builder source is tools/studio/ashwater/AshwaterBuilder.luau. Save the place afterwards (Ctrl+S).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StudioMcp } from './mcp.mjs';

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

const source = fs.readFileSync(path.join(here, 'ashwater', 'AshwaterBuilder.luau'), 'utf8');
const normalize = option('--normalize');
const call = flag('--templates')
  ? 'return Builder.templates()'
  : flag('--water')
  ? 'return Builder.water()'
  : flag('--clear-water')
  ? 'return Builder.clearWater()'
  : normalize
  ? `return Builder.normalize(game:GetService("ServerStorage"):WaitForChild(${JSON.stringify(normalize)}))`
  : `return Builder.build({ graybox = ${flag('--graybox')}, workspace = ${flag('--workspace')}, noWater = ${flag('--no-water')} })`;
// loadstring keeps the module's own `return` intact; fall back to an inline function if unavailable.
const code = `
local src = ${longString(source)}
local chunk, err = loadstring(src)
if not chunk then error("AshwaterBuilder: " .. tostring(err)) end
local Builder = chunk()
${call}
`;

const mcp = await new StudioMcp().init();
try {
  const listing = JSON.parse(await mcp.call('list_roblox_studios'));
  const wanted = option('--studio');
  const studios = listing.studios ?? [];
  const studio = wanted
    ? studios.find((s) => s.name === wanted || s.id === wanted)
    : studios.length === 1
      ? studios[0]
      : null;
  if (!studio) {
    console.error('Pick a Studio with --studio <name|id>. Connected:', studios.map((s) => `${s.name} (${s.id})`).join(', ') || '(none)');
    process.exit(1);
  }
  if (studio.mode !== 'Edit') {
    console.error(`Studio "${studio.name}" is in ${studio.mode} mode; stop the playtest first.`);
    process.exit(1);
  }
  const t0 = Date.now();
  const out = await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code }, 600000);
  console.log(out);
  console.log(`(${((Date.now() - t0) / 1000).toFixed(1)} s) Save the place in Studio (Ctrl+S) to keep it.`);
} finally {
  mcp.close();
}
