#!/usr/bin/env node
// Writes the Ember Isle terrain (tools/emberisle/build/terrain.json from terrain_gen.py) into the open Studio
// place through Studio's MCP server, in 100 x 100-stud chunks.
//
//   node tools/emberisle/write_terrain.mjs [--studio <id|name>] [--clear] [--only i,j]
//
// Each chunk rewrites its full column, so reruns are clean; --clear also empties a 100-stud ring round the grid.
// The map sits at layout.origin (6000, 0, 0) so its terrain never overlaps the other arenas at the world origin.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StudioMcp } from '../studio/mcp.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const layout = JSON.parse(fs.readFileSync(path.join(HERE, 'layout.json'), 'utf8'));
const T = JSON.parse(fs.readFileSync(path.join(HERE, 'build', 'terrain.json'), 'utf8'));
const args = process.argv.slice(2);
const opt = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : undefined; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const [OX, , OZ] = layout.origin;
const YMIN = -48, YMAX = 200, CH = 25; // chunk = 25 x 25 cells = 100 x 100 studs
const mcp = await new StudioMcp().init();
// A fresh StudioMCP needs a few seconds to find the running Studio.
let studios = [];
for (let i = 0; i < 15 && studios.length === 0; i++) {
  studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
  if (studios.length === 0) await sleep(2000);
}
const studio = opt('--studio') ? studios.find((s) => s.id === opt('--studio') || s.name === opt('--studio')) : studios[0];
if (!studio) { console.error('No Studio connected'); process.exit(1); }
const run = async (code) => {
  for (let a = 1; ; a++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code }, 120000); }
    catch (e) { if (a >= 4) throw e; await sleep(3000); }
  }
};

// Every chunk below rewrites its whole column (Y -48..200, Air included), so a rebuild is clean without a separate
// clear. --clear only empties the 24-stud sea ring outside the grid, in 100-stud pieces (one huge FillBlock froze
// Studio on this machine).
if (args.includes('--clear')) {
  const [w, d] = layout.size;
  for (let x = -w / 2 - 50; x < w / 2 + 50; x += 100) {
    for (const z of [-d / 2 - 50, d / 2 + 50]) {
      await run(`workspace.Terrain:FillBlock(CFrame.new(${OX + x + 50}, ${(YMIN + YMAX) / 2}, ${OZ + z}), Vector3.new(100, ${YMAX - YMIN}, 100), Enum.Material.Air) return 1`);
    }
  }
  console.log('cleared the ring round the grid');
}

const only = opt('--only')?.split(',').map(Number);
const mats = JSON.stringify(T.mats).replace('[', '{').replace(/]$/, '}');
let n = 0;
for (let ci = 0; ci < T.nz; ci += CH) {
  for (let cj = 0; cj < T.nx; cj += CH) {
    if (only && (only[0] !== ci / CH || only[1] !== cj / CH)) continue;
    const nzC = Math.min(CH, T.nz - ci), nxC = Math.min(CH, T.nx - cj);
    const H = [], M = [];
    for (let i = ci; i < ci + nzC; i++) for (let j = cj; j < cj + nxC; j++) { H.push(T.h2[i * T.nx + j]); M.push(T.m[i * T.nx + j]); }
    const ox = OX + T.x0 + cj * T.cell, oz = OZ + T.z0 + ci * T.cell;
    const code = `
local T = workspace.Terrain
local NAMES = ${mats}
local MAT = {} for i, n in NAMES do MAT[i] = Enum.Material[n] end
local H = {${H.join(',')}}
local Mi = {${M.join(',')}}
local nx, nz, YMIN, YMAX = ${nxC}, ${nzC}, ${YMIN}, ${YMAX}
local ny = (YMAX - YMIN) // 4
local mats, occ = table.create(nx), table.create(nx)
for x = 1, nx do
  mats[x], occ[x] = table.create(ny), table.create(ny)
  for y = 1, ny do mats[x][y], occ[x][y] = table.create(nz, Enum.Material.Air), table.create(nz, 0) end
end
for z = 1, nz do
  for x = 1, nx do
    local k = (z - 1) * nx + x
    local h = H[k] / 2
    local top = MAT[Mi[k] + 1]
    local isLand = h > 0
    local deep = if isLand then (if top == Enum.Material.Basalt or top == Enum.Material.CrackedLava then Enum.Material.Basalt else Enum.Material.Rock) else top
    for y = 1, ny do
      local y0 = YMIN + (y - 1) * 4
      local fill = math.clamp((h - y0) / 4, 0, 1)
      if fill > 0.02 then
        mats[x][y][z] = if h - y0 > 10 then deep else top
        occ[x][y][z] = fill
      elseif y0 < 0 then
        mats[x][y][z] = Enum.Material.Water
        occ[x][y][z] = 1
      end
    end
  end
end
local region = Region3.new(Vector3.new(${ox}, YMIN, ${oz}), Vector3.new(${ox + nxC * 4}, YMAX, ${oz + nzC * 4})):ExpandToGrid(4)
T:WriteVoxels(region, 4, mats, occ)
return "ok"`;
    const r = await run(code);
    n++;
    process.stdout.write(`chunk ${ci / CH},${cj / CH} ${r}\n`);
  }
}
console.log(`wrote ${n} chunks to ${studio.name}`);
process.exit(0);
