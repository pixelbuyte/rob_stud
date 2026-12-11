#!/usr/bin/env node
// Scores a set of box colliders against a kit GLB, so the boxes in tools/emberisle/colliders.json can be fitted
// to the mesh without opening Studio.
//
//   node tools/emberisle/collider_fit.mjs <module> [--boxes-file f.json] [--views] [--slice y0,y1]
//        [--xslice x0,x1] [--zslice z0,z1] [--band y0,y1] [--open x0,x1,y0,y1,z0,z1] [--cell 0.5]
//        [--viewcell 1] [--stand] [--json] [--gate]
//
//   node tools/emberisle/collider_fit.mjs <module> --auto [--max N] [--gap 3] [--standcost N] [--write]
//        [--out f.json] [--views] [--deckmap] [--deckmax N] [--overhang W] [--deckmin A]
//   node tools/emberisle/collider_fit.mjs --all [--auto --write]      (one line per module)
//
// --auto fits the boxes itself (see autoFit below): it keeps the module's boxes marked "keep": true (hand-made
// ones), grows axis-aligned boxes over the rest of the mesh, then scores the result.
// A module with a "deck" entry gets its sloped deck fitted first (see deckFit below; --deckmap draws which deck
// the boxes cover, and --deckmax, --overhang and --deckmin try other settings). "limit" raises the 16-box gate
// for one module.
// --write puts the fitted boxes back into colliders.json. Per-module settings live under "auto" in
// colliders.json: { "max": box budget, "gap": passable gap width in studs (default 3), "see": "auto" | "all" | "none",
// "stand": for props players walk on (a deck): what a cell of hover space above a walkable surface costs, in
// covered cells (default 0 = off; 4 keeps a deck collider on the deck instead of level with its rails) }.
//
// Without --boxes-file it scores the module's entry in colliders.json. A boxes file is either a JSON array of
// boxes or { "boxes": [...] }, each box { "c": [x,y,z], "s": [x,y,z], "rot": [rx,ry,rz]?, "see": true? }.
// Everything is in the GLB's own space (X right, Y up, Z toward the viewer, origin bottom centre, 1 unit = 1 stud).
//
// How it measures:
//   - The mesh surface is voxelised (default 0.5-stud cells). Space is flood-filled from outside; cells the flood
//     can't reach are the solid inside. The ground (y < 0) stops the flood. "mesh" below = surface + inside.
//   - coverage: share of mesh cells inside any box, or within 0.3 stud of one. Reported for the band (the height
//     players touch) and overall.
//   - uncovered: clusters of band mesh cells no box covers (what a player could still walk into).
//   - walk air: cells inside any box that are open air more than 1 stud from the mesh, in the band (a player is
//     stopped by nothing there). shot air: the same for boxes without see=true, at any height (a shot is stopped
//     by nothing there).
//   - open: regions that must stay free of boxes (a tunnel mouth). Mesh inside one is not counted as mesh to cover.
//   - stand: every spot of a box top in the band with a player's height free above it, compared with the visible
//     surface under it. float = the top is more than 0.5 above the mesh (the player hovers), sink = the mesh is more
//     than 0.5 above the top (feet go into it), shelf = no mesh within 3 studs below (standing on thin air).
//     --stand draws it from above: '=' within 0.5, '^' float, 'v' sink, 'o' shelf.
// Views: '#' mesh not covered, '@' mesh covered, '+' box with no mesh behind it, '.' empty.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.join(HERE, '..', '..');
const args = process.argv.slice(2);
if (args.includes('--all')) {
  const { spawnSync } = await import('node:child_process');
  const J = JSON.parse(fs.readFileSync(path.join(HERE, 'colliders.json'), 'utf8'));
  let bad = 0;
  for (const m of Object.keys(J).filter((k) => !k.startsWith('_'))) {
    const pass = args.filter((a) => a !== '--all' && a !== '--views' && a !== '--stand' && a !== '--deckmap');
    const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url), m, ...pass, '--json'], { encoding: 'utf8' });
    let o = null;
    try { o = JSON.parse(r.stdout.trim().split('\n').pop()); } catch { /* reported below */ }
    if (!o) { console.log(`${m.padEnd(17)} ERROR ${(r.stderr || r.stdout).trim().split('\n').pop()}`); bad++; continue; }
    if (o.gate !== 'pass') bad++;
    console.log(`${m.padEnd(17)} boxes ${String(o.boxCount).padStart(2)}  band ${o.coverageBand.toFixed(3)}  all ${o.coverageAll.toFixed(3)}  walkAir ${String(o.walkAirVolume).padStart(7)} (${o.walkAirShare.toFixed(2)})  shotAir ${String(o.shotAirVolume).padStart(7)}  open ${o.openViolationVolume}  stand ${String(o.stand.area).padStart(6)} float ${String(o.stand.floatArea).padStart(5)} sink ${String(o.stand.sinkArea).padStart(5)} shelf ${String(o.stand.shelfArea).padStart(5)}  ${o.gate === 'pass' ? 'pass' : 'FAIL ' + o.gate.join('; ')}`);
  }
  process.exit(bad ? 1 : 0);
}
const mod = args[0];
const opt = (n, d) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : d; };
const opts = (n) => args.flatMap((a, i) => (a === n ? [args[i + 1]] : []));
const flag = (n) => args.includes(n);
if (!mod || mod.startsWith('--')) { console.error('usage: collider_fit.mjs <module> [--boxes-file f.json] [--views] ...'); process.exit(2); }
const file = ['emberisle', 'shared'].map((l) => path.join(ROOT, 'assets', 'kit', l, `${mod}.glb`)).find((f) => fs.existsSync(f));
if (!file) { console.error(`no GLB for ${mod} in assets/kit/emberisle or assets/kit/shared`); process.exit(2); }

const all = JSON.parse(fs.readFileSync(path.join(HERE, 'colliders.json'), 'utf8'));
const entry = all[mod] ?? {};
const AUTO = flag('--auto');
let boxes = AUTO ? (entry.boxes ?? []).filter((b) => b.keep && !b.deck) : entry.boxes ?? [];
if (opt('--boxes-file')) {
  const b = JSON.parse(fs.readFileSync(opt('--boxes-file'), 'utf8'));
  boxes = Array.isArray(b) ? b : b.boxes;
}
let CELL = +opt('--cell', 0.5);
const VC = +opt('--viewcell', 1);
const band = (opt('--band') ? opt('--band').split(',').map(Number) : entry.band) ?? [0, 12];
const open = [...(entry.open ?? []), ...opts('--open').map((s) => s.split(',').map(Number))];

// ---- GLB -> triangles (glTF space) -------------------------------------------------------------------------
const buf = fs.readFileSync(file);
const jl = buf.readUInt32LE(12);
const g = JSON.parse(buf.subarray(20, 20 + jl).toString('utf8'));
const bin = 20 + jl + 8;
const qrot = (q, v) => {
  const [x, y, z, w] = q;
  const ix = w * v[0] + y * v[2] - z * v[1], iy = w * v[1] + z * v[0] - x * v[2], iz = w * v[2] + x * v[1] - y * v[0], iw = -x * v[0] - y * v[1] - z * v[2];
  return [ix * w + iw * -x + iy * -z - iz * -y, iy * w + iw * -y + iz * -x - ix * -z, iz * w + iw * -z + ix * -y - iy * -x];
};
const tris = [];
for (const node of g.nodes) {
  if (node.mesh === undefined) continue;
  const t = node.translation || [0, 0, 0], r = node.rotation || [0, 0, 0, 1], s = node.scale || [1, 1, 1];
  for (const prim of g.meshes[node.mesh].primitives) {
    const acc = g.accessors[prim.attributes.POSITION], bv = g.bufferViews[acc.bufferView];
    if (bv.extensions) throw new Error('compressed GLB');
    const stride = bv.byteStride || 12, base = bin + (bv.byteOffset || 0) + (acc.byteOffset || 0);
    const V = new Float64Array(acc.count * 3);
    for (let i = 0; i < acc.count; i++) {
      const v = qrot(r, [0, 1, 2].map((k) => buf.readFloatLE(base + i * stride + k * 4) * s[k]));
      V[i * 3] = v[0] + t[0]; V[i * 3 + 1] = v[1] + t[1]; V[i * 3 + 2] = v[2] + t[2];
    }
    const ia = g.accessors[prim.indices], ib = g.bufferViews[ia.bufferView], ibase = bin + (ib.byteOffset || 0) + (ia.byteOffset || 0);
    const rd = ia.componentType === 5125 ? (i) => buf.readUInt32LE(ibase + i * 4) : ia.componentType === 5121 ? (i) => buf.readUInt8(ibase + i) : (i) => buf.readUInt16LE(ibase + i * 2);
    for (let i = 0; i < ia.count; i += 3) for (let k = 0; k < 3; k++) { const vi = rd(i + k) * 3; tris.push(V[vi], V[vi + 1], V[vi + 2]); }
  }
}
const mn = [1e9, 1e9, 1e9], mx = [-1e9, -1e9, -1e9];
for (let i = 0; i < tris.length; i += 3) for (let k = 0; k < 3; k++) { if (tris[i + k] < mn[k]) mn[k] = tris[i + k]; if (tris[i + k] > mx[k]) mx[k] = tris[i + k]; }

// ---- grid ---------------------------------------------------------------------------------------------------
if (AUTO && !opt('--cell')) {
  // the finest grid that stays under about 5 million cells
  const cells = (c) => [0, 1, 2].reduce((v, k) => v * ((mx[k] - mn[k]) / c + 12), 1);
  CELL = cells(0.25) <= 5e6 ? 0.25 : 0.5;
}
// a gap stays open only where a player fits: GAPW studs wide and GAPH studs tall
const GAPW = +opt('--gap', entry.auto?.gap ?? 3), GAPH = +opt('--gaph', entry.auto?.gaph ?? 5.5);
// the closing in autoFit must not reach the edge of the grid, so pad by more than its radius
const PAD = AUTO ? Math.ceil(Math.max(GAPW, GAPH) / 2 / CELL) + 3 : 6;
const lo = [0, 1, 2].map((k) => { let v = mn[k]; for (const b of boxes) v = Math.min(v, b.c[k] - Math.hypot(...b.s) / 2); return v; });
const hi = [0, 1, 2].map((k) => { let v = mx[k]; for (const b of boxes) v = Math.max(v, b.c[k] + Math.hypot(...b.s) / 2); return v; });
const org = lo.map((v) => (Math.floor(v / CELL) - PAD) * CELL);
const N = [0, 1, 2].map((k) => Math.ceil((hi[k] - org[k]) / CELL) + PAD);
const NX = N[0], NY = N[1], NZ = N[2], TOTAL = NX * NY * NZ;
if (TOTAL > 60e6) { console.error(`grid too large (${TOTAL} cells); raise --cell`); process.exit(2); }
const id = (i, j, k) => (j * NZ + k) * NX + i;
const centre = (i, j, k) => [org[0] + (i + 0.5) * CELL, org[1] + (j + 0.5) * CELL, org[2] + (k + 0.5) * CELL];
const surface = new Uint8Array(TOTAL);
const topY = new Float32Array(TOTAL).fill(-1e9); // highest mesh point in each cell, for exact box tops
for (let t = 0; t < tris.length; t += 9) {
  const a = [tris[t], tris[t + 1], tris[t + 2]], b = [tris[t + 3], tris[t + 4], tris[t + 5]], c = [tris[t + 6], tris[t + 7], tris[t + 8]];
  const L = Math.max(Math.hypot(b[0] - a[0], b[1] - a[1], b[2] - a[2]), Math.hypot(c[0] - a[0], c[1] - a[1], c[2] - a[2]), Math.hypot(c[0] - b[0], c[1] - b[1], c[2] - b[2]));
  const n = Math.max(1, Math.ceil(L / (CELL * 0.45)));
  for (let u = 0; u <= n; u++) for (let w = 0; w <= n - u; w++) {
    const fu = u / n, fw = w / n;
    const i = Math.floor((a[0] + (b[0] - a[0]) * fu + (c[0] - a[0]) * fw - org[0]) / CELL);
    const j = Math.floor((a[1] + (b[1] - a[1]) * fu + (c[1] - a[1]) * fw - org[1]) / CELL);
    const k = Math.floor((a[2] + (b[2] - a[2]) * fu + (c[2] - a[2]) * fw - org[2]) / CELL);
    const q = id(i, j, k), py = a[1] + (b[1] - a[1]) * fu + (c[1] - a[1]) * fw;
    surface[q] = 1;
    if (py > topY[q]) topY[q] = py;
  }
}
const dilate = (src) => {
  const dst = new Uint8Array(src);
  for (let j = 0; j < NY; j++) for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
    if (!src[id(i, j, k)]) continue;
    if (i > 0) dst[id(i - 1, j, k)] = 1; if (i < NX - 1) dst[id(i + 1, j, k)] = 1;
    if (j > 0) dst[id(i, j - 1, k)] = 1; if (j < NY - 1) dst[id(i, j + 1, k)] = 1;
    if (k > 0) dst[id(i, j, k - 1)] = 1; if (k < NZ - 1) dst[id(i, j, k + 1)] = 1;
  }
  return dst;
};
const shell = dilate(surface);
const jGround = Math.round((0 - org[1]) / CELL); // first cell row at or above y = 0
// flood the outside air from the top face; the shell and the ground stop it
const outside = new Uint8Array(TOTAL);
{
  const stack = new Int32Array(TOTAL);
  let sp = 0;
  const push = (i, j, k) => { const q = id(i, j, k); if (!outside[q] && !shell[q] && j >= jGround) { outside[q] = 1; stack[sp++] = q; } };
  for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) push(i, NY - 1, k);
  while (sp > 0) {
    const q = stack[--sp];
    const i = q % NX, r = (q - i) / NX, k = r % NZ, j = (r - k) / NZ;
    if (i > 0) push(i - 1, j, k); if (i < NX - 1) push(i + 1, j, k);
    if (j > 0) push(i, j - 1, k); if (j < NY - 1) push(i, j + 1, k);
    if (k > 0) push(i, j, k - 1); if (k < NZ - 1) push(i, j, k + 1);
  }
}
const mesh = new Uint8Array(TOTAL); // surface + enclosed inside
for (let q = 0; q < TOTAL; q++) {
  const j = Math.floor(q / (NX * NZ));
  if (surface[q] || (!outside[q] && !shell[q] && j >= jGround)) mesh[q] = 1;
}
let near = mesh;
for (let n = 0; n < Math.max(1, Math.round(1 / CELL)); n++) near = dilate(near);

// ---- boxes --------------------------------------------------------------------------------------------------
const rotMat = (rot) => {
  const [rx, ry, rz] = (rot ?? [0, 0, 0]).map((d) => (d * Math.PI) / 180);
  const cx = Math.cos(rx), sx = Math.sin(rx), cy = Math.cos(ry), sy = Math.sin(ry), cz = Math.cos(rz), sz = Math.sin(rz);
  // Rx * Ry * Rz, the same as Roblox CFrame.Angles(rx, ry, rz)
  return [
    [cy * cz, -cy * sz, sy],
    [sx * sy * cz + cx * sz, -sx * sy * sz + cx * cz, -sx * cy],
    [-cx * sy * cz + sx * sz, cx * sy * sz + sx * cz, cx * cy],
  ];
};
// cells inside an "open" region: no box may enter, and mesh there (a tunnel's inner lining, a threshold) is
// deliberately left without cover, so it is not counted as mesh to cover
const openCell = new Uint8Array(TOTAL);
if (open.length) for (let q = 0; q < TOTAL; q++) {
  const i = q % NX, r = (q - i) / NX, k = r % NZ, j = (r - k) / NZ, p = centre(i, j, k);
  if (open.some((o) => p[0] > o[0] && p[0] < o[1] && p[1] > o[2] && p[1] < o[3] && p[2] > o[4] && p[2] < o[5])) openCell[q] = 1;
}
const VOLC = CELL ** 3;
const yOf = (j) => org[1] + (j + 0.5) * CELL;
const inBandQ = (q) => { const y = org[1] + (Math.floor(q / (NX * NZ)) + 0.5) * CELL; return y >= band[0] && y <= band[1]; };
// A mesh cell counts as covered when its centre is within COVER_TOL of a box: the surface of a deck lies in cells
// whose centres are a hair above the box that carries it, and chasing those with more boxes lifts the player off
// the deck.
const COVER_TOL = 0.3;
// calls fn(q) for every cell whose centre is inside box b (grown by `grow` studs on every side)
const eachCell = (b, fn, grow = 0) => {
  const R = rotMat(b.rot), h = b.s.map((v) => v / 2 + 1e-6 + grow);
  const e = [0, 1, 2].map((r) => Math.abs(R[r][0]) * h[0] + Math.abs(R[r][1]) * h[1] + Math.abs(R[r][2]) * h[2]);
  const a = [0, 1, 2].map((k) => Math.max(0, Math.floor((b.c[k] - e[k] - org[k]) / CELL)));
  const z = [0, 1, 2].map((k) => Math.min(N[k] - 1, Math.floor((b.c[k] + e[k] - org[k]) / CELL)));
  for (let j = a[1]; j <= z[1]; j++) for (let k = a[2]; k <= z[2]; k++) for (let i = a[0]; i <= z[0]; i++) {
    const p = centre(i, j, k), d = [p[0] - b.c[0], p[1] - b.c[1], p[2] - b.c[2]];
    let inside = true;
    for (let col = 0; col < 3 && inside; col++) if (Math.abs(R[0][col] * d[0] + R[1][col] * d[1] + R[2][col] * d[2]) > h[col]) inside = false;
    if (inside) fn(id(i, j, k));
  }
};
if (AUTO && entry.deck) boxes = boxes.concat(deckFit(entry.deck));
if (AUTO) boxes = boxes.concat(autoFit());
const inAny = new Uint8Array(TOTAL), inSolid = new Uint8Array(TOTAL), inTol = new Uint8Array(TOTAL);
for (const b of boxes) eachCell(b, (q) => { inTol[q] = 1; }, COVER_TOL);
const boxInfo = boxes.map((b, n) => {
  let cells = 0, meshCells = 0, airCells = 0;
  eachCell(b, (q) => {
    inAny[q] = 1; if (!b.see) inSolid[q] = 1;
    cells++; if (mesh[q]) meshCells++; if (outside[q] && !near[q]) airCells++;
  });
  const vol = CELL ** 3;
  return { n: n + 1, label: b.label ?? '', see: !!b.see, volume: +(b.s[0] * b.s[1] * b.s[2]).toFixed(1), meshShare: cells ? +(meshCells / cells).toFixed(2) : 0, airVolume: +(airCells * vol).toFixed(1) };
});

// ---- deck fit -----------------------------------------------------------------------------------------------
// A sloped deck players walk on ("deck": { "plane": [y0, dy/dx, dy/dz], "thick": 4, "max": 7 } in colliders.json):
// the mesh surface within tol of the plane is covered, seen from above, with up to max rectangles, and each becomes
// a box tilted to the plane with its top on it. A rectangle may only overhang the deck's outline where that gains
// more deck than `overhang` times the thin air it adds, so notches and tapers in the outline stay open.
function deckFit(cfg) {
  const [p0, p1, p2] = cfg.plane, tol = cfg.tol ?? 0.4, thick = cfg.thick ?? 4, MAXD = +opt('--deckmax', cfg.max ?? 6), W = +opt('--overhang', cfg.overhang ?? 1.5);
  const MINA = +opt('--deckmin', cfg.minArea ?? 1); // stop when the best rectangle left gains less deck than this (stud2)
  const plane = (x, z) => p0 + p1 * x + p2 * z;
  const D = new Uint8Array(NX * NZ);
  for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
    const yp = plane(org[0] + (i + 0.5) * CELL, org[2] + (k + 0.5) * CELL);
    const ja = Math.max(0, Math.floor((yp - tol - org[1]) / CELL)), jb = Math.min(NY - 1, Math.floor((yp + tol - org[1]) / CELL));
    for (let j = ja; j <= jb; j++) { const q = id(i, j, k); if (surface[q] && Math.abs(topY[q] - yp) <= tol) { D[k * NX + i] = 1; break; } }
  }
  const PXd = NX + 1;
  const prefix2 = (fn) => {
    const P = new Int32Array(PXd * (NZ + 1));
    for (let k = 0; k < NZ; k++) { let row = 0; for (let i = 0; i < NX; i++) { row += fn(k * NX + i); P[(k + 1) * PXd + i + 1] = row + P[k * PXd + i + 1]; } }
    return P;
  };
  const sum2 = (P, r) => P[(r[3] + 1) * PXd + r[1] + 1] - P[r[2] * PXd + r[1] + 1] - P[(r[3] + 1) * PXd + r[0]] + P[r[2] * PXd + r[0]];
  const PN = prefix2((v) => (D[v] ? 0 : 1)), cov = new Uint8Array(NX * NZ), lim = [0, NX - 1, 0, NZ - 1], rects = [];
  while (rects.length < MAXD) {
    const PU = prefix2((v) => (D[v] && !cov[v] ? 1 : 0));
    const todo = [];
    for (let v = 0; v < NX * NZ; v++) if (D[v] && !cov[v]) todo.push(v);
    if (todo.length * CELL * CELL < MINA) break;
    const step = Math.max(1, Math.floor(todo.length / 128));
    let best = null, bestScore = 0;
    for (let t = 0; t < todo.length; t += step) {
      const i = todo[t] % NX, k = (todo[t] - i) / NX, r = [i, i, k, k];
      for (;;) {
        let bf = -1, bg = 0;
        for (let f = 0; f < 4; f++) {
          if (f & 1 ? r[f] >= lim[f] : r[f] <= lim[f]) continue;
          const L = r.slice(), ax = f >> 1;
          L[ax * 2] = L[ax * 2 + 1] = r[f] + (f & 1 ? 1 : -1);
          const g = (sum2(PU, L) - W * sum2(PN, L)) / ((L[1] - L[0] + 1) * (L[3] - L[2] + 1));
          if (g > bg) { bg = g; bf = f; }
        }
        if (bf < 0) break;
        r[bf] += bf & 1 ? 1 : -1;
      }
      const sc = sum2(PU, r) - W * sum2(PN, r);
      if (sc > bestScore) { bestScore = sc; best = r; }
    }
    if (!best || sum2(PU, best) * CELL * CELL < MINA) break;
    for (let k = best[2]; k <= best[3]; k++) for (let i = best[0]; i <= best[1]; i++) cov[k * NX + i] = 1;
    rects.push(best);
  }
  const a = Math.atan(-p2), c = Math.atan(p1 * Math.cos(a));
  const n = [-Math.sin(c), Math.cos(a) * Math.cos(c), Math.sin(a) * Math.cos(c)];
  const r2 = (v) => Math.round(v * 100) / 100, r3 = (v) => Math.round(v * 1000) / 1000;
  let deckCells = 0, got = 0, over = 0;
  for (let v = 0; v < NX * NZ; v++) { if (D[v]) { deckCells++; if (cov[v]) got++; } else if (cov[v]) over++; }
  if (flag('--deckmap')) {
    console.log(`DECK (from above): columns X from ${org[0].toFixed(2)} step ${CELL}, rows Z (low edge); '=' deck under a box, '!' deck with no box, '+' box past the deck's edge`);
    for (let k = NZ - 1; k >= 0; k--) {
      let row = '';
      for (let i = 0; i < NX; i++) { const v = k * NX + i; row += D[v] ? (cov[v] ? '=' : '!') : cov[v] ? '+' : '.'; }
      if (/[=!+]/.test(row)) console.log(`${(org[2] + k * CELL).toFixed(2).padStart(8)} ${row}`);
    }
  }
  if (!flag('--json')) console.log(`deck fit: ${rects.length} boxes cover ${(100 * got / Math.max(1, deckCells)).toFixed(1)}% of ${(deckCells * CELL * CELL).toFixed(0)} stud2 of deck, ${(over * CELL * CELL).toFixed(1)} stud2 past its edge`);
  return rects.map((r, m) => {
    const x0 = org[0] + r[0] * CELL, x1 = org[0] + (r[1] + 1) * CELL, z0 = org[2] + r[2] * CELL, z1 = org[2] + (r[3] + 1) * CELL;
    const xm = (x0 + x1) / 2, zm = (z0 + z1) / 2, top = [xm, plane(xm, zm), zm];
    return { c: top.map((v, t) => r3(v - n[t] * thick / 2)), s: [Math.max(0.75, r2((x1 - x0) / Math.cos(c))), thick, Math.max(0.75, r2((z1 - z0) / Math.cos(a)))],
      rot: [r2((a * 180) / Math.PI), 0, r2((c * 180) / Math.PI)], deck: true, label: `deck ${m + 1}` };
  });
}

// ---- auto fit -----------------------------------------------------------------------------------------------
// What must be covered ("target"):
//   - in the band: the mesh closed with a player-sized box (3 wide, 5.5 tall), so every gap a player doesn't
//     fit through is filled, plus the space under anything less than 5.5 above the ground;
//   - above the band: the same, minus rods and cables (anything thin in two directions), so shots stop on masses.
// Boxes grow from seed cells one layer at a time. A layer is added while (target it gains) > lambda * (open air it
// swallows); lambda starts strict and is relaxed until the band is covered within the box budget. Cells in an
// "open" region are never entered. Tops are then lowered to the highest mesh point under them, bottoms near the
// ground go 1 stud into it, and a box whose mesh is a frame you can see through is marked see.
function autoFit() {
  const cfg = entry.auto ?? {};
  const MAXB = +opt('--max', cfg.max ?? 8), SEE = cfg.see ?? 'auto', STAND = +opt('--standcost', cfg.stand ?? 0);
  const strides = [1, NX * NZ, NX]; // index step along x, y, z
  const filt = (src, radii, dilate) => {
    let cur = src;
    for (let ax = 0; ax < 3; ax++) {
      const r = radii[ax];
      if (!r) continue;
      const dst = new Uint8Array(TOTAL), n = N[ax], st = strides[ax], P = new Int32Array(n + 1);
      const [nu, su, nv, sv] = ax === 0 ? [NY, NX * NZ, NZ, NX] : ax === 1 ? [NZ, NX, NX, 1] : [NY, NX * NZ, NX, 1];
      for (let u = 0; u < nu; u++) for (let v = 0; v < nv; v++) {
        const base = u * su + v * sv;
        for (let t = 0; t < n; t++) P[t + 1] = P[t] + cur[base + t * st];
        for (let t = 0; t < n; t++) {
          const a = Math.max(0, t - r), b = Math.min(n - 1, t + r), c = P[b + 1] - P[a];
          dst[base + t * st] = dilate ? (c > 0 ? 1 : 0) : c === b - a + 1 ? 1 : 0;
        }
      }
      cur = dst;
    }
    return cur;
  };
  const rw = Math.max(1, Math.round(GAPW / 2 / CELL)), rh = Math.max(1, Math.round(GAPH / 2 / CELL)), r1 = Math.max(1, Math.round(1 / CELL));
  const closed = filt(filt(mesh, [rw, rh, rw], true), [rw, rh, rw], false);
  const thick = new Uint8Array(TOTAL);
  for (const rr of [[r1, r1, 0], [r1, 0, r1], [0, r1, r1]]) {
    const o = filt(filt(closed, rr, false), rr, true);
    for (let q = 0; q < TOTAL; q++) if (o[q]) thick[q] = 1;
  }
  const tgt = new Uint8Array(TOTAL), forbid = new Uint8Array(TOTAL), cost = new Uint8Array(TOTAL);
  for (let j = jGround; j < NY; j++) for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
    const q = id(i, j, k), p = centre(i, j, k);
    if (openCell[q]) { forbid[q] = 1; continue; }
    if (p[1] >= band[0] && p[1] <= band[1]) { if (closed[q]) tgt[q] = 1; } else if (p[1] > band[1] && thick[q]) tgt[q] = 2;
  }
  if (band[0] <= 0.01) {
    for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
      let j0 = -1;
      for (let j = jGround; j < NY && j0 < 0; j++) if (tgt[id(i, j, k)] === 1) j0 = j;
      if (j0 > jGround && (j0 - jGround) * CELL < GAPH) for (let j = jGround; j < j0; j++) if (!forbid[id(i, j, k)]) tgt[id(i, j, k)] = 1;
    }
  }
  for (let q = NX * NZ * jGround; q < TOTAL; q++) if (outside[q] && !near[q] && !tgt[q]) cost[q] = 1;
  // headroom: the stud of open air right above a surface a player can stand on (mesh with GAPH clear above it).
  // A box that swallows it makes the player hover over the visible surface, so each such cell costs STAND target
  // cells, whatever lambda is.
  const head = new Uint8Array(TOTAL), nClear = Math.round(GAPH / CELL);
  if (STAND > 0) for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
    let clear = 0;
    for (let j = NY - 1; j >= jGround; j--) {
      const q = id(i, j, k);
      if (!mesh[q]) { clear++; continue; }
      const y = yOf(j);
      if (clear >= nClear && y >= band[0] && y <= band[1]) for (let t = 1; t <= r1 && j + t < NY; t++) { const u = id(i, j + t, k); if (!tgt[u] && !forbid[u]) head[u] = 1; }
      clear = 0;
    }
  }

  const PX = NX + 1, PZ = NZ + 1;
  const pid = (i, j, k) => (j * PZ + k) * PX + i;
  const prefix = (fn) => {
    const P = new Int32Array(PX * (NY + 1) * PZ);
    for (let j = 0; j < NY; j++) for (let k = 0; k < NZ; k++) {
      let row = 0;
      for (let i = 0; i < NX; i++) {
        row += fn(id(i, j, k));
        P[pid(i + 1, j + 1, k + 1)] = row + P[pid(i + 1, j, k + 1)] + P[pid(i + 1, j + 1, k)] - P[pid(i + 1, j, k)];
      }
    }
    return P;
  };
  const sum = (P, b) => P[pid(b[1] + 1, b[3] + 1, b[5] + 1)] - P[pid(b[0], b[3] + 1, b[5] + 1)] - P[pid(b[1] + 1, b[2], b[5] + 1)] - P[pid(b[1] + 1, b[3] + 1, b[4])]
    + P[pid(b[0], b[2], b[5] + 1)] + P[pid(b[0], b[3] + 1, b[4])] + P[pid(b[1] + 1, b[2], b[4])] - P[pid(b[0], b[2], b[4])];
  const PC = prefix((q) => cost[q]), PO = prefix((q) => forbid[q]), PH = prefix((q) => head[q]);
  const kept = new Uint8Array(TOTAL);
  for (const b of boxes) eachCell(b, (q) => { kept[q] = 1; }, COVER_TOL);
  let totalBand = 0, totalAbove = 0, meshBandCells = 0;
  for (let q = 0; q < TOTAL; q++) {
    if (tgt[q] === 1) totalBand++; else if (tgt[q] === 2) totalAbove++;
    if (mesh[q] && !openCell[q] && q >= NX * NZ * jGround && inBandQ(q)) meshBandCells++;
  }
  const whole = [0, NX - 1, 0, NY - 1, 0, NZ - 1], lim = [0, NX - 1, 0, NY - 1, 0, NZ - 1];

  const run = (lambda) => {
    const cov = new Uint8Array(kept), out = [];
    let PU = prefix((q) => (tgt[q] === 1 && !cov[q] ? 1 : 0)), PA = prefix((q) => (tgt[q] === 2 && !cov[q] ? 1 : 0));
    const grow = (seed, wU, wA) => {
      const i = seed % NX, r = (seed - i) / NX, k = r % NZ, j = (r - k) / NZ, b = [i, i, j, j, k, k];
      for (;;) {
        let best = -1, bestG = 0;
        for (let f = 0; f < 6; f++) {
          const L = b.slice(), ax = f >> 1;
          if (f & 1) { if (b[f] >= lim[f]) continue; L[ax * 2] = L[ax * 2 + 1] = b[f] + 1; } else { if (b[f] <= lim[f]) continue; L[ax * 2] = L[ax * 2 + 1] = b[f] - 1; }
          if (sum(PO, L) > 0) continue;
          const area = (L[1] - L[0] + 1) * (L[3] - L[2] + 1) * (L[5] - L[4] + 1);
          const g = (wU * sum(PU, L) + wA * sum(PA, L) - lambda * sum(PC, L) - STAND * sum(PH, L)) / area;
          if (g > bestG) { bestG = g; best = f; }
        }
        if (best < 0) return b;
        b[best] += best & 1 ? 1 : -1;
      }
    };
    while (out.length < MAXB - boxes.length) {
      const uB = sum(PU, whole), uA = sum(PA, whole);
      const phase = uB > 0.012 * totalBand ? 1 : 2;
      if (phase === 2 && uA * VOLC < Math.max(12, 0.04 * totalAbove * VOLC)) break;
      const [wU, wA] = phase === 1 ? [1, 0.5] : [1, 1];
      const want = phase, seeds = [];
      let count = 0;
      for (let q = 0; q < TOTAL; q++) if (tgt[q] === want && !cov[q]) count++;
      const step = Math.max(1, Math.floor(count / 96));
      let c = 0;
      for (let q = 0; q < TOTAL; q++) if (tgt[q] === want && !cov[q] && c++ % step === 0) seeds.push(q);
      let best = null, bestScore = 0;
      for (const sd of seeds) {
        const b = grow(sd, wU, wA), sc = wU * sum(PU, b) + wA * sum(PA, b) - lambda * sum(PC, b) - STAND * sum(PH, b);
        if (sc > bestScore) { bestScore = sc; best = b; }
      }
      if (!best) break;
      const gain = phase === 1 ? sum(PU, best) : sum(PA, best);
      if (phase === 1 && gain < Math.max(4, 0.002 * totalBand)) break;
      if (phase === 2 && gain * VOLC < Math.max(12, 0.04 * totalAbove * VOLC)) break;
      for (let j = best[2]; j <= best[3]; j++) for (let k = best[4]; k <= best[5]; k++) for (let i = best[0]; i <= best[1]; i++) cov[id(i, j, k)] = 1;
      out.push(best);
      PU = prefix((q) => (tgt[q] === 1 && !cov[q] ? 1 : 0)); PA = prefix((q) => (tgt[q] === 2 && !cov[q] ? 1 : 0));
    }
    let covered = 0, air = 0;
    const st = NX * NZ; // a mesh cell right above or below a covered cell is within COVER_TOL of the box
    for (let q = st * jGround; q < TOTAL; q++) {
      if (mesh[q] && !openCell[q] && inBandQ(q) && (cov[q] || cov[q - st] || (q + st < TOTAL && cov[q + st]))) covered++;
      if (cov[q] && cost[q]) air++;
    }
    return { out, coverage: meshBandCells ? covered / meshBandCells : 1, air };
  };
  let pick = null;
  for (const lambda of [8, 4, 2, 1, 0.5, 0.25, 0.12, 0.05]) {
    const r = run(lambda);
    if (!pick || r.coverage > pick.coverage) pick = { ...r, lambda };
    if (r.coverage >= 0.965) break;
  }
  if (!flag('--json')) console.log(`auto fit: cell ${CELL}, lambda ${pick.lambda}, ${pick.out.length} boxes, band coverage ${pick.coverage.toFixed(3)}`);

  // 2D test on the box's mesh, projected along x and along z: holes enclosed by mesh mean a see-through frame
  const holes = (b, ax) => {
    const [u0, u1] = ax === 0 ? [b[4], b[5]] : [b[0], b[1]], W = u1 - u0 + 1, H = b[3] - b[2] + 1;
    const m = new Uint8Array(W * H);
    for (let j = b[2]; j <= b[3]; j++) for (let k = b[4]; k <= b[5]; k++) for (let i = b[0]; i <= b[1]; i++) if (mesh[id(i, j, k)]) m[(j - b[2]) * W + ((ax === 0 ? k : i) - u0)] = 1;
    const st = [];
    const push = (x, y) => { if (x >= 0 && y >= 0 && x < W && y < H && !m[y * W + x]) { m[y * W + x] = 2; st.push(x, y); } };
    for (let x = 0; x < W; x++) { push(x, 0); push(x, H - 1); }
    for (let y = 0; y < H; y++) { push(0, y); push(W - 1, y); }
    while (st.length) { const y = st.pop(), x = st.pop(); push(x + 1, y); push(x - 1, y); push(x, y + 1); push(x, y - 1); }
    let hole = 0;
    for (let v = 0; v < W * H; v++) if (!m[v]) hole++;
    return hole / (W * H);
  };
  const res = [];
  for (const b of pick.out) {
    let y0 = org[1] + b[2] * CELL, y1 = org[1] + (b[3] + 1) * CELL, top = -1e9;
    for (let j = Math.max(b[2], b[3] - 2); j <= b[3]; j++) for (let k = b[4]; k <= b[5]; k++) for (let i = b[0]; i <= b[1]; i++) { const q = id(i, j, k); if (surface[q] && topY[q] > top) top = topY[q]; }
    if (top > -1e8) { const t = Math.ceil((top + 0.02) * 20) / 20; if (t < y1 && t > y1 - CELL - 1e-6) y1 = t; }
    if (band[0] <= 0.01 && y0 <= 1 + 1e-6) y0 = -1;
    const x0 = org[0] + b[0] * CELL, x1 = org[0] + (b[1] + 1) * CELL, z0 = org[2] + b[4] * CELL, z1 = org[2] + (b[5] + 1) * CELL;
    const r3 = (v) => Math.round(v * 1000) / 1000;
    const box = { c: [r3((x0 + x1) / 2), r3((y0 + y1) / 2), r3((z0 + z1) / 2)], s: [r3(x1 - x0), r3(y1 - y0), r3(z1 - z0)].map((v) => Math.max(v, 0.75)) };
    if (SEE === 'all' || (SEE === 'auto' && Math.max(holes(b, 0), holes(b, 2)) >= 0.25)) box.see = true;
    res.push(box);
  }
  // drop a box that sits wholly inside another, then label
  const inside = (a, b) => [0, 1, 2].every((k) => a.c[k] - a.s[k] / 2 >= b.c[k] - b.s[k] / 2 - 1e-6 && a.c[k] + a.s[k] / 2 <= b.c[k] + b.s[k] / 2 + 1e-6);
  const kept2 = res.filter((a, n) => !res.some((b, m) => m !== n && inside(a, b) && !(inside(b, a) && m > n)));
  kept2.forEach((b, n) => { b.label = `auto ${n + 1}`; });
  return kept2;
}

// ---- metrics ------------------------------------------------------------------------------------------------
const VOL = CELL ** 3;
const clusters = (maskFn, limit) => {
  const seen = new Uint8Array(TOTAL), out = [], stack = [];
  for (let q0 = 0; q0 < TOTAL; q0++) {
    if (seen[q0] || !maskFn(q0)) continue;
    const c = { cells: 0, min: [1e9, 1e9, 1e9], max: [-1e9, -1e9, -1e9] };
    stack.push(q0); seen[q0] = 1;
    while (stack.length) {
      const q = stack.pop();
      const i = q % NX, r = (q - i) / NX, k = r % NZ, j = (r - k) / NZ;
      c.cells++;
      const p = [i, j, k];
      for (let a = 0; a < 3; a++) { if (p[a] < c.min[a]) c.min[a] = p[a]; if (p[a] > c.max[a]) c.max[a] = p[a]; }
      for (let dj = -1; dj <= 1; dj++) for (let dk = -1; dk <= 1; dk++) for (let di = -1; di <= 1; di++) {
        const ii = i + di, jj = j + dj, kk = k + dk;
        if (ii < 0 || jj < 0 || kk < 0 || ii >= NX || jj >= NY || kk >= NZ) continue;
        const qq = id(ii, jj, kk);
        if (!seen[qq] && maskFn(qq)) { seen[qq] = 1; stack.push(qq); }
      }
    }
    out.push(c);
  }
  out.sort((a, b) => b.cells - a.cells);
  return out.slice(0, limit).map((c) => ({
    volume: +(c.cells * VOL).toFixed(1),
    x: [+(org[0] + c.min[0] * CELL).toFixed(1), +(org[0] + (c.max[0] + 1) * CELL).toFixed(1)],
    y: [+(org[1] + c.min[1] * CELL).toFixed(1), +(org[1] + (c.max[1] + 1) * CELL).toFixed(1)],
    z: [+(org[2] + c.min[2] * CELL).toFixed(1), +(org[2] + (c.max[2] + 1) * CELL).toFixed(1)],
  }));
};
const inBand = (q) => { const y = yOf(Math.floor(q / (NX * NZ))); return y >= band[0] && y <= band[1]; };
let meshBand = 0, covBand = 0, meshAll = 0, covAll = 0, walkAir = 0, shotAir = 0, boxBand = 0, solidCells = 0;
for (let q = 0; q < TOTAL; q++) {
  const b = inBand(q), far = outside[q] && !near[q];
  if (mesh[q] && !openCell[q] && yOf(Math.floor(q / (NX * NZ))) >= 0) { meshAll++; if (inTol[q]) covAll++; if (b) { meshBand++; if (inTol[q]) covBand++; } }
  if (inAny[q] && b) { boxBand++; if (far) walkAir++; }
  if (inSolid[q]) { solidCells++; if (far) shotAir++; }
}
let openHits = 0;
for (let q = 0; q < TOTAL; q++) if (inAny[q] && openCell[q]) openHits++;

// ---- standing surfaces --------------------------------------------------------------------------------------
// For every grid column and every box: the exact height of the box's up-facing face there. It counts as a place to
// stand when it is in the band and no box fills the GAPH studs above it. The visible surface is the highest mesh
// point from 1.5 above that height to 3 below it.
const STAND_TOL = 0.5;
const standClass = new Uint8Array(NX * NZ); // worst per column: 1 ok, 2 float, 3 sink, 4 shelf
const stand = (() => {
  const faces = boxes.map((b) => {
    const R = rotMat(b.rot), h = b.s.map((v) => v / 2);
    let a = 0;
    for (let c = 1; c < 3; c++) if (Math.abs(R[1][c]) > Math.abs(R[1][a])) a = c;
    const sg = R[1][a] >= 0 ? 1 : -1, [u, w] = [0, 1, 2].filter((c) => c !== a);
    return { b, R, h, a, sg, u, w, det: R[0][u] * R[2][w] - R[0][w] * R[2][u] };
  });
  const topAt = (f, x, z) => {
    const { b, R, h, a, sg, u, w, det } = f;
    if (Math.abs(det) < 1e-9) return null;
    const dx = x - b.c[0] - R[0][a] * sg * h[a], dz = z - b.c[2] - R[2][a] * sg * h[a];
    const pu = (dx * R[2][w] - R[0][w] * dz) / det, pw = (R[0][u] * dz - dx * R[2][u]) / det;
    if (Math.abs(pu) > h[u] || Math.abs(pw) > h[w]) return null;
    return b.c[1] + R[1][a] * sg * h[a] + R[1][u] * pu + R[1][w] * pw;
  };
  let n = 0, nFloat = 0, nSink = 0, nShelf = 0;
  const gaps = [];
  let worstFloat = null, worstSink = null;
  for (let k = 0; k < NZ; k++) for (let i = 0; i < NX; i++) {
    const x = org[0] + (i + 0.5) * CELL, z = org[2] + (k + 0.5) * CELL;
    for (const f of faces) {
      const T = topAt(f, x, z);
      if (T === null || T < Math.max(0.75, band[0] + 0.5) || T > band[1] + 0.5) continue;
      const j0 = Math.max(0, Math.ceil((T + 0.05 - org[1]) / CELL - 0.5)), j1 = Math.min(NY - 1, Math.floor((T + GAPH - org[1]) / CELL - 0.5));
      let clear = true;
      for (let j = j0; j <= j1 && clear; j++) if (inAny[id(i, j, k)]) clear = false;
      if (!clear) continue;
      n++;
      let M = null;
      const jh = Math.min(NY - 1, Math.floor((T + 1.5 - org[1]) / CELL)), jl = Math.max(0, Math.floor((T - 3 - org[1]) / CELL));
      for (let j = jh; j >= jl && M === null; j--) { const q = id(i, j, k); if (surface[q] && topY[q] <= T + 1.5) M = topY[q]; }
      let cls = 1;
      if (M === null) { nShelf++; cls = 4; } else {
        const gap = T - M;
        gaps.push(Math.abs(gap));
        if (gap > STAND_TOL) { nFloat++; cls = 2; if (!worstFloat || gap > worstFloat.gap) worstFloat = { gap: +gap.toFixed(2), at: [+x.toFixed(1), +T.toFixed(1), +z.toFixed(1)] }; }
        else if (gap < -STAND_TOL) { nSink++; cls = 3; if (!worstSink || -gap > worstSink.gap) worstSink = { gap: +(-gap).toFixed(2), at: [+x.toFixed(1), +T.toFixed(1), +z.toFixed(1)] }; }
      }
      if (cls > standClass[k * NX + i]) standClass[k * NX + i] = cls;
    }
  }
  gaps.sort((a, b) => a - b);
  const A = CELL * CELL, r1 = (v) => +(v * A).toFixed(1);
  return { area: r1(n), floatArea: r1(nFloat), sinkArea: r1(nSink), shelfArea: r1(nShelf), gapMedian: gaps.length ? +gaps[gaps.length >> 1].toFixed(2) : 0,
    gapP95: gaps.length ? +gaps[Math.floor(gaps.length * 0.95)].toFixed(2) : 0, worstFloat, worstSink };
})();
const result = {
  module: mod,
  meshBounds: { min: mn.map((v) => +v.toFixed(2)), max: mx.map((v) => +v.toFixed(2)) },
  band,
  boxCount: boxes.length,
  coverageBand: meshBand ? +(covBand / meshBand).toFixed(3) : 1,
  coverageAll: meshAll ? +(covAll / meshAll).toFixed(3) : 1,
  uncovered: clusters((q) => mesh[q] && !inTol[q] && !openCell[q] && inBand(q), 10).filter((c) => c.volume >= 1),
  walkAirVolume: +(walkAir * VOL).toFixed(1),
  walkAirShare: boxBand ? +(walkAir / boxBand).toFixed(3) : 0,
  walkAirPockets: clusters((q) => inAny[q] && outside[q] && !near[q] && inBand(q), 6).filter((c) => c.volume >= 4),
  shotAirVolume: +(shotAir * VOL).toFixed(1),
  shotAirShare: solidCells ? +(shotAir / solidCells).toFixed(3) : 0,
  shotAirPockets: clusters((q) => inSolid[q] && outside[q] && !near[q], 6).filter((c) => c.volume >= 4),
  openViolationVolume: +(openHits * VOL).toFixed(1),
  stand,
  boxes: boxInfo,
};
const fails = [];
if (result.coverageBand < 0.95) fails.push(`band coverage ${result.coverageBand} < 0.95`);
if (result.openViolationVolume > 0) fails.push(`boxes enter an open region (${result.openViolationVolume} stud3)`);
const LIMIT = entry.limit ?? 16;
if (result.boxCount > LIMIT) fails.push(`${result.boxCount} boxes > ${LIMIT}`);
if (boxes.some((b) => Math.min(...b.s) < 0.6)) fails.push('a box dimension is under 0.6');
result.gate = fails.length ? fails : 'pass';
if (AUTO && opt('--out')) fs.writeFileSync(opt('--out'), JSON.stringify(boxes, null, 1));
if (AUTO && flag('--write')) {
  all[mod] = { ...entry, boxes };
  const keys = Object.keys(all).filter((k) => !k.startsWith('_'));
  const body = keys.map((k) => {
    const e = all[k], head = Object.keys(e).filter((f) => f !== 'boxes').map((f) => `${JSON.stringify(f)}: ${JSON.stringify(e[f])}`).join(', ');
    return ` ${JSON.stringify(k)}: { ${head}${head ? ', ' : ''}"boxes": [\n${e.boxes.map((b) => '   ' + JSON.stringify(b)).join(',\n')}\n ] }`;
  });
  fs.writeFileSync(path.join(HERE, 'colliders.json'), `{\n "_doc": ${JSON.stringify(all._doc)},\n${body.join(',\n')}\n}\n`);
}

// ---- views --------------------------------------------------------------------------------------------------
const view = (title, ax, ay, keep) => {
  const step = Math.max(1, Math.round(VC / CELL));
  const W = Math.ceil(N[ax] / step), H = Math.ceil(N[ay] / step);
  const grid = new Uint8Array(W * H);
  for (let q = 0; q < TOTAL; q++) {
    if (!mesh[q] && !inAny[q]) continue;
    const i = q % NX, r = (q - i) / NX, k = r % NZ, j = (r - k) / NZ, p = [i, j, k];
    if (keep && !keep(centre(i, j, k))) continue;
    if (!mesh[q] && !inAny[q]) continue;
    const v = Math.floor(p[ay] / step) * W + Math.floor(p[ax] / step);
    grid[v] |= mesh[q] ? (inTol[q] ? 2 : 1) : 4;
  }
  const rows = [];
  for (let b = H - 1; b >= 0; b--) {
    let row = '';
    for (let a = 0; a < W; a++) { const v = grid[b * W + a]; row += v & 1 ? '#' : v & 2 ? '@' : v & 4 ? '+' : '.'; }
    if (/[#@+]/.test(row)) rows.push(`${(org[ay] + b * step * CELL).toFixed(1).padStart(7)} ${row}`);
  }
  const names = 'XYZ';
  console.log(`${title}: columns ${names[ax]} from ${org[ax].toFixed(1)} step ${(step * CELL).toFixed(1)}, rows ${names[ay]} (value = low edge of the row)`);
  let ruler = '        ';
  for (let a = 0; a < W; a++) { const x = org[ax] + a * step * CELL; ruler += Math.abs(x) < 1e-6 ? '0' : Math.abs(x % 5) < 1e-6 ? '|' : ' '; }
  console.log(ruler + `  ('0' = ${names[ax]} 0, '|' every 5)`);
  console.log(rows.join('\n'));
};
if (flag('--json')) console.log(JSON.stringify(result));
else {
  console.log(JSON.stringify({ ...result, boxes: undefined }, null, 1));
  for (const b of result.boxes) console.log(`box ${b.n} ${b.label}${b.see ? ' (see)' : ''}: volume ${b.volume}, mesh share ${b.meshShare}, far-air ${b.airVolume}`);
}
if (flag('--views')) {
  view('FRONT', 0, 1);
  view('SIDE', 2, 1);
  view('TOP', 0, 2);
}
for (const s of opts('--slice')) { const [a, b] = s.split(',').map(Number); view(`TOP slice Y ${a}..${b}`, 0, 2, (p) => p[1] >= a && p[1] < b); }
for (const s of opts('--xslice')) { const [a, b] = s.split(',').map(Number); view(`SIDE slice X ${a}..${b}`, 2, 1, (p) => p[0] >= a && p[0] < b); }
for (const s of opts('--zslice')) { const [a, b] = s.split(',').map(Number); view(`FRONT slice Z ${a}..${b}`, 0, 1, (p) => p[2] >= a && p[2] < b); }
if (flag('--stand')) {
  console.log(`STAND (from above): columns X from ${org[0].toFixed(2)} step ${CELL}, rows Z (value = low edge), '=' within ${STAND_TOL}, '^' float, 'v' sink, 'o' shelf`);
  for (let k = NZ - 1; k >= 0; k--) {
    let row = '';
    for (let i = 0; i < NX; i++) row += ' =^vo'[standClass[k * NX + i]];
    if (row.trim()) console.log(`${(org[2] + k * CELL).toFixed(2).padStart(8)} ${row.replace(/ /g, '.')}`);
  }
}
if (flag('--gate') && fails.length) process.exit(1);
