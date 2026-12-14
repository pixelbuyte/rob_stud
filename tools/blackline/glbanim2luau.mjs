// Converts the skeletal animations inside a rigged GLB (Tripo exports) into ONE Luau data module per
// creature kit, src/shared/CreatureAnim/<kit>.luau, which src/client/Controllers/BoneClipPlayer.luau
// plays on the imported Bones (docs/blackline/CREATURE_CLIPS.md).
//
//   node tools/blackline/glbanim2luau.mjs cloister_husk                  # a registered kit (KITS below)
//   node tools/blackline/glbanim2luau.mjs path/to/model.glb my_kit       # any GLB, explicit kit name
//   node tools/blackline/glbanim2luau.mjs cloister_husk --check          # report only, writes nothing
//
// Options:
//   --fps <n>          sample rate (default 20). A clip is re-sampled lower if the module is over budget.
//   --bones a,b,c      only these bones (glTF joint names)
//   --keep-fingers     keep finger bones (Thumb/Index/Mid/Ring/Pinky; dropped by default)
//   --out <file>       write somewhere else than src/shared/CreatureAnim/<kit>.luau
//   --force            overwrite a module that also carries procedural clips (see dragonclips.mjs)
//
// Why local deltas: Roblox imports the GLB skin as Bones with the same names and the same local frames
// (only the root gets the importer's 180 degree turn about Y, which is applied to the left of the root's
// rest frame), and plays a Bone as Bone.CFrame * Bone.Transform in the bone's own frame. So the value
// to write is, per bone and key, delta = restLocal^-1 * animLocal (glTF node TRS at rest vs. sampled),
// translation in glTF units (1 unit = 1 stud at import), times the model's scale at runtime.
//
// Kits with procedural clips (ash_dragon, roof_gnawer) are written by tools/blackline/dragonclips.mjs,
// which runs this conversion first and merges its clips after it. This file is also its library.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
export const outDir = path.join(root, 'src', 'shared', 'CreatureAnim');

export const KITS = {
  cloister_husk: { glb: 'assets/tripo/monastery/roblox/cloister_husk_rigged.glb' },
  roof_gnawer: { glb: 'assets/tripo/monastery/roblox/roof_gnawer_rigged.glb', procedural: true },
  ash_dragon: { glb: 'assets/tripo/ashwater/roblox/ash_dragon.glb', procedural: true },
};

// glTF animation name -> clip name the game uses.
export const CLIP_NAMES = {
  idle: 'idle',
  walk: 'walk',
  chop: 'slam',
  hit_to_body_01: 'hurt',
  defeat_02: 'death',
  angry_01: 'roar',
  'preset:quadruped:walk': 'walk',
};
export const LOOPING = new Set(['idle', 'walk', 'run', 'fly', 'breath']);
export const HOLDING = new Set(['death']); // a held clip stays on its last frame until stopped
// Default layer priority written into the data (BoneClipPlayer uses it when play() passes none):
// 0 = locomotion base, 1 = actions over it, 2 = death over everything.
export const PRIORITY = { slam: 1, roar: 1, hurt: 1, bite: 1, breath: 1, snatch: 1, death: 2 };

// Studio refuses a script Source over 199,999 characters, so keep headroom under that.
export const MAX_MODULE_BYTES = 195000;
export const FPS_STEPS = [30, 24, 20, 15, 12, 10, 8, 6, 5, 4];
export const ROT_TOL_DEG = 0.3; // a bone whose delta never turns more than this...
export const POS_TOL = 0.001; // ...and never moves more than this (glTF units) is left out of the clip
const FINGER = /(thumb|index|mid|middle|ring|pinky|finger)\d/i;
const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;

// ---------------------------------------------------------------------------------------------
// Quaternions [x, y, z, w] and vectors [x, y, z]
// ---------------------------------------------------------------------------------------------

export const Q_ID = [0, 0, 0, 1];
export function qmul(a, b) {
  return [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
  ];
}
export const qconj = (q) => [-q[0], -q[1], -q[2], q[3]];
export function qnorm(q) {
  const l = Math.hypot(q[0], q[1], q[2], q[3]);
  return l < 1e-12 ? [0, 0, 0, 1] : [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
}
export function qrot(q, v) {
  const p = qmul(qmul(q, [v[0], v[1], v[2], 0]), qconj(q));
  return [p[0], p[1], p[2]];
}
export function qaxis(axis, rad) {
  const a = vnorm(axis);
  const s = Math.sin(rad / 2);
  return [a[0] * s, a[1] * s, a[2] * s, Math.cos(rad / 2)];
}
export function qslerp(a, b, t) {
  let d = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
  let bb = b;
  if (d < 0) {
    d = -d;
    bb = [-b[0], -b[1], -b[2], -b[3]];
  }
  if (d > 0.9995) return qnorm([a[0] + (bb[0] - a[0]) * t, a[1] + (bb[1] - a[1]) * t, a[2] + (bb[2] - a[2]) * t, a[3] + (bb[3] - a[3]) * t]);
  const th = Math.acos(d);
  const s = Math.sin(th);
  const wa = Math.sin((1 - t) * th) / s;
  const wb = Math.sin(t * th) / s;
  return [a[0] * wa + bb[0] * wb, a[1] * wa + bb[1] * wb, a[2] * wa + bb[2] * wb, a[3] * wa + bb[3] * wb];
}
export const qangleDeg = (q) => (2 * Math.acos(Math.min(1, Math.abs(qnorm(q)[3]))) * 180) / Math.PI;
// Mirror a rotation across the plane with unit normal n: axis a -> -(a - 2(a.n)n), same angle.
export function qmirror(q, n) {
  const v = [q[0], q[1], q[2]];
  const d = vdot(v, n);
  return [-(v[0] - 2 * d * n[0]), -(v[1] - 2 * d * n[1]), -(v[2] - 2 * d * n[2]), q[3]];
}
export const vadd = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
export const vsub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
export const vscale = (a, s) => [a[0] * s, a[1] * s, a[2] * s];
export const vdot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
export const vcross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
export const vlen = (a) => Math.hypot(a[0], a[1], a[2]);
export function vnorm(a) {
  const l = vlen(a);
  return l < 1e-12 ? [0, 0, 0] : [a[0] / l, a[1] / l, a[2] / l];
}
const vlerp = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];

// ---------------------------------------------------------------------------------------------
// GLB reading
// ---------------------------------------------------------------------------------------------

export function readGlb(file) {
  const buf = fs.readFileSync(file);
  if (buf.length < 20 || buf.readUInt32LE(0) !== 0x46546c67) throw new Error(`${file}: not a binary glTF (.glb)`);
  let off = 12;
  let json = null;
  let bin = null;
  while (off + 8 <= buf.length) {
    const len = buf.readUInt32LE(off);
    const type = buf.readUInt32LE(off + 4);
    const chunk = buf.subarray(off + 8, off + 8 + len);
    if (type === 0x4e4f534a) json = JSON.parse(chunk.toString('utf8'));
    else if (type === 0x004e4942 && !bin) bin = chunk;
    off += 8 + len;
  }
  if (!json) throw new Error(`${file}: no JSON chunk`);
  for (const ext of json.extensionsRequired ?? []) {
    throw new Error(`${file}: needs glTF extension ${ext} (decompress it first, e.g. gltf-transform copy)`);
  }
  return { json, bin };
}

const COMPONENT = {
  5120: { size: 1, get: (b, o) => b.readInt8(o), norm: (v) => Math.max(v / 127, -1) },
  5121: { size: 1, get: (b, o) => b.readUInt8(o), norm: (v) => v / 255 },
  5122: { size: 2, get: (b, o) => b.readInt16LE(o), norm: (v) => Math.max(v / 32767, -1) },
  5123: { size: 2, get: (b, o) => b.readUInt16LE(o), norm: (v) => v / 65535 },
  5125: { size: 4, get: (b, o) => b.readUInt32LE(o), norm: (v) => v },
  5126: { size: 4, get: (b, o) => b.readFloatLE(o), norm: (v) => v },
};
const TYPE_SIZE = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 };

// Accessor -> array of elements (each an array of numbers, or a number for SCALAR).
export function readAccessor(gltf, index) {
  const { json, bin } = gltf;
  const acc = json.accessors[index];
  const comp = COMPONENT[acc.componentType];
  const n = TYPE_SIZE[acc.type];
  if (!comp || !n) throw new Error(`accessor ${index}: unsupported ${acc.componentType}/${acc.type}`);
  if (acc.sparse) throw new Error(`accessor ${index}: sparse accessors are not supported`);
  const out = new Array(acc.count);
  if (acc.bufferView === undefined) {
    for (let i = 0; i < acc.count; i++) out[i] = n === 1 ? 0 : new Array(n).fill(0);
    return out;
  }
  const view = json.bufferViews[acc.bufferView];
  if ((view.buffer ?? 0) !== 0 || !bin) throw new Error(`accessor ${index}: data is not in the GLB binary chunk`);
  const stride = view.byteStride || comp.size * n;
  const base = (view.byteOffset ?? 0) + (acc.byteOffset ?? 0);
  for (let i = 0; i < acc.count; i++) {
    const el = new Array(n);
    for (let k = 0; k < n; k++) {
      const v = comp.get(bin, base + i * stride + k * comp.size);
      el[k] = acc.normalized ? comp.norm(v) : v;
    }
    out[i] = n === 1 ? el[0] : el;
  }
  return out;
}

// ---------------------------------------------------------------------------------------------
// Skeleton
// ---------------------------------------------------------------------------------------------

export function loadSkeleton(gltf) {
  const { json } = gltf;
  const nodes = json.nodes.map((n, i) => {
    if (n.matrix) throw new Error(`node ${i} (${n.name}) uses a matrix; only TRS nodes are supported`);
    return {
      index: i,
      name: n.name ?? `node_${i}`,
      parent: -1,
      children: n.children ?? [],
      restT: n.translation ?? [0, 0, 0],
      restR: qnorm(n.rotation ?? [0, 0, 0, 1]),
      restS: n.scale ?? [1, 1, 1],
      isJoint: false,
      weighted: false,
    };
  });
  nodes.forEach((n) => n.children.forEach((c) => (nodes[c].parent = n.index)));
  const skin = json.skins?.[0];
  if (!skin) throw new Error('no skin in this GLB');
  skin.joints.forEach((j) => (nodes[j].isJoint = true));
  // Weighted joints (Roblox drops joints no vertex is weighted to).
  for (const node of json.nodes) {
    if (node.mesh === undefined || node.skin === undefined) continue;
    const jointsOf = json.skins[node.skin].joints;
    for (const prim of json.meshes[node.mesh].primitives) {
      for (let set = 0; set < 4; set++) {
        const ja = prim.attributes[`JOINTS_${set}`];
        const wa = prim.attributes[`WEIGHTS_${set}`];
        if (ja === undefined || wa === undefined) break;
        const J = readAccessor(gltf, ja);
        const W = readAccessor(gltf, wa);
        for (let v = 0; v < J.length; v++) {
          for (let k = 0; k < 4; k++) if (W[v][k] > 1e-4) nodes[jointsOf[J[v][k]]].weighted = true;
        }
      }
    }
  }
  // Rest world transforms (rotation, position, scale), from node TRS.
  const world = new Array(nodes.length);
  const worldOf = (i) => {
    if (world[i]) return world[i];
    const n = nodes[i];
    if (n.parent < 0) return (world[i] = { R: n.restR, P: n.restT, S: n.restS });
    const p = worldOf(n.parent);
    const st = [n.restT[0] * p.S[0], n.restT[1] * p.S[1], n.restT[2] * p.S[2]];
    return (world[i] = { R: qmul(p.R, n.restR), P: vadd(p.P, qrot(p.R, st)), S: [p.S[0] * n.restS[0], p.S[1] * n.restS[1], p.S[2] * n.restS[2]] });
  };
  nodes.forEach((n) => worldOf(n.index));
  // Roblox keeps a joint when it or anything below it is weighted (verified on the husk: 50 weighted
  // + BoneRoot, Hip, NeckTwist01, NeckTwist02 = the 54 Bones Studio shows). Leaf chains with no weight
  // (twist, share, facial, eye bones) are dropped.
  const weightAtOrBelow = (n) => {
    if (n.weightBelow === undefined) {
      const below = n.children.map((c) => weightAtOrBelow(nodes[c])).some(Boolean);
      n.weightBelow = (n.isJoint && n.weighted) || below;
    }
    return n.weightBelow;
  };
  nodes.forEach((n) => (n.kept = n.isJoint && weightAtOrBelow(n)));
  const byName = new Map(nodes.map((n) => [n.name, n]));
  const joints = nodes.filter((n) => n.isJoint);
  const nonUnitScale = joints.filter((n) => n.restS.some((s) => Math.abs(s - 1) > 1e-4) || world[n.index].S.some((s) => Math.abs(s - 1) > 1e-4));
  return { nodes, joints, byName, world, skin, nonUnitScale };
}

// Max deviation of IBM_j * restWorld_j from identity over all joints (0 = the bind pose IS the node rest pose).
export function bindPoseDeviation(gltf, skel) {
  const ibms = skel.skin.inverseBindMatrices === undefined ? null : readAccessor(gltf, skel.skin.inverseBindMatrices);
  if (!ibms) return 0;
  let worst = 0;
  skel.skin.joints.forEach((j, k) => {
    const w = skel.world[j];
    const m = trsMatrix(w.P, w.R);
    const prod = mat4mul(ibms[k], m);
    for (let i = 0; i < 16; i++) worst = Math.max(worst, Math.abs(prod[i] - (i % 5 === 0 ? 1 : 0)));
  });
  return worst;
}
function trsMatrix(t, q) {
  const [x, y, z, w] = q;
  // column-major like glTF
  return [
    1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0,
    2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0,
    2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0,
    t[0], t[1], t[2], 1,
  ];
}
function mat4mul(a, b) {
  const o = new Array(16).fill(0);
  for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) for (let k = 0; k < 4; k++) o[c * 4 + r] += a[k * 4 + r] * b[c * 4 + k];
  return o;
}

// ---------------------------------------------------------------------------------------------
// Animation sampling
// ---------------------------------------------------------------------------------------------

// { name, length, channels: Map<nodeIndex, { translation?, rotation?, scale? }> } per glTF animation.
export function loadAnimations(gltf) {
  const { json } = gltf;
  const out = [];
  for (const a of json.animations ?? []) {
    const channels = new Map();
    let length = 0;
    for (const ch of a.channels) {
      if (ch.target.node === undefined) continue;
      const s = a.samplers[ch.sampler];
      const times = readAccessor(gltf, s.input);
      const values = readAccessor(gltf, s.output);
      length = Math.max(length, times[times.length - 1] ?? 0);
      const entry = channels.get(ch.target.node) ?? {};
      entry[ch.target.path] = { times, values, interp: s.interpolation ?? 'LINEAR' };
      channels.set(ch.target.node, entry);
    }
    out.push({ name: a.name ?? `anim_${out.length}`, length, channels });
  }
  return out;
}

function sampleTrack(tr, t, isQuat) {
  const { times, values, interp } = tr;
  const n = times.length;
  const cubic = interp === 'CUBICSPLINE';
  const val = (i) => (cubic ? values[i * 3 + 1] : values[i]);
  if (n === 1 || t <= times[0]) return val(0);
  if (t >= times[n - 1]) return val(n - 1);
  let lo = 0;
  let hi = n - 1;
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (times[mid] <= t) lo = mid;
    else hi = mid;
  }
  if (interp === 'STEP') return val(lo);
  const dt = times[hi] - times[lo];
  const s = dt > 1e-9 ? (t - times[lo]) / dt : 0;
  if (cubic) {
    const s2 = s * s;
    const s3 = s2 * s;
    const v0 = values[lo * 3 + 1];
    const b0 = values[lo * 3 + 2];
    const v1 = values[hi * 3 + 1];
    const a1 = values[hi * 3];
    const r = v0.map((_, k) => (2 * s3 - 3 * s2 + 1) * v0[k] + (s3 - 2 * s2 + s) * dt * b0[k] + (-2 * s3 + 3 * s2) * v1[k] + (s3 - s2) * dt * a1[k]);
    return isQuat ? qnorm(r) : r;
  }
  return isQuat ? qslerp(qnorm(val(lo)), qnorm(val(hi)), s) : vlerp(val(lo), val(hi), s);
}

// The local delta of one node at time t: { q, t } with delta = restLocal^-1 * animLocal.
export function sampleDelta(skel, anim, nodeIndex, time) {
  const node = skel.nodes[nodeIndex];
  const ch = anim.channels.get(nodeIndex);
  if (!ch) return { q: Q_ID, t: [0, 0, 0] };
  const aT = ch.translation ? sampleTrack(ch.translation, time, false) : node.restT;
  const aR = ch.rotation ? qnorm(sampleTrack(ch.rotation, time, true)) : node.restR;
  const inv = qconj(node.restR);
  return { q: qnorm(qmul(inv, aR)), t: qrot(inv, vsub(aT, node.restT)) };
}

// ---------------------------------------------------------------------------------------------
// Clip sources and building
// ---------------------------------------------------------------------------------------------
//
// A clip source: { name, from, length, loop, hold, fps, notes: [], evalAt(t) -> Map<boneName, { q, t }> }.
// evalAt returns the deltas of every bone it animates; buildClip samples it at a fixed rate.

export function normaliseClipName(name) {
  if (CLIP_NAMES[name]) return CLIP_NAMES[name];
  return name.toLowerCase().replace(/^preset:[a-z]+:/, '').replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '') || 'clip';
}

export function boneFilter(skel, opts = {}) {
  const include = opts.bones ? new Set(opts.bones) : null;
  return (node) => node.isJoint && (!include || include.has(node.name)) && (opts.keepFingers || !FINGER.test(node.name));
}

export function convertedSources(gltf, skel, anims, opts = {}) {
  const keep = boneFilter(skel, opts);
  const sources = [];
  const seen = new Set();
  for (const anim of anims) {
    const name = normaliseClipName(anim.name);
    if (seen.has(name)) {
      console.warn(`  warning: two animations map to clip "${name}"; keeping the first (${anim.name} skipped)`);
      continue;
    }
    seen.add(name);
    const nodesAnimated = [...anim.channels.keys()].map((i) => skel.nodes[i]).filter((n) => keep(n) && n.kept !== false);
    const notes = [];
    for (const [i, ch] of anim.channels) if (ch.scale) notes.push(`${skel.nodes[i].name} has a scale channel (ignored)`);
    const length = anim.length > 0 ? anim.length : 1 / (opts.fps ?? 20);
    const loop = LOOPING.has(name);
    // A looping clip must play in place: the travel of a translated bone from the first to the last
    // key (root motion) is removed linearly, and reported as rootSpeed so a controller can match its
    // move speed to the feet (studs/s = rootSpeed * model scale).
    const drift = new Map();
    let rootSpeed = 0;
    if (loop) {
      for (const node of nodesAnimated) {
        const ch = anim.channels.get(node.index);
        if (!ch?.translation) continue;
        const d = vsub(sampleDelta(skel, anim, node.index, length).t, sampleDelta(skel, anim, node.index, 0).t);
        if (vlen(d) > POS_TOL) {
          drift.set(node.index, d);
          rootSpeed = Math.max(rootSpeed, vlen(d) / length);
          notes.push(`root motion of ${node.name} removed (${vlen(d).toFixed(4)} units per loop, rootSpeed ${(vlen(d) / length).toFixed(4)} units/s)`);
        }
      }
    }
    // A looping clip whose last key differs from its first pops at the wrap (BoneClipPlayer wraps time
    // with %). The mismatch is spread linearly over the clip, like the drift: at t = length the delta
    // equals the delta at 0.
    const seam = new Map();
    if (loop) {
      let worst = 0;
      let worstName = '';
      for (const node of nodesAnimated) {
        const a = sampleDelta(skel, anim, node.index, 0);
        const b = sampleDelta(skel, anim, node.index, length);
        const dr = drift.get(node.index) ?? [0, 0, 0];
        let q = qnorm(qmul(qconj(b.q), a.q));
        if (q[3] < 0) q = [-q[0], -q[1], -q[2], -q[3]];
        const t = vsub(a.t, vsub(b.t, dr));
        const deg = qangleDeg(q);
        if (deg > 0.01 || vlen(t) > 1e-6) seam.set(node.index, { q, t });
        if (deg > worst) {
          worst = deg;
          worstName = node.name;
        }
      }
      if (seam.size) notes.push(`loop seam closed (last key vs first: worst ${worst.toFixed(3)} deg on ${worstName}, spread over the clip)`);
    }
    const deltaAt = (index, t) => {
      const d = sampleDelta(skel, anim, index, t);
      const dr = drift.get(index);
      const sm = seam.get(index);
      if (!dr && !sm) return d;
      const u = t / length;
      let q = d.q;
      let tt = dr ? vsub(d.t, vscale(dr, u)) : d.t;
      if (sm) {
        q = qnorm(qmul(q, qslerp(Q_ID, sm.q, u)));
        tt = vadd(tt, vscale(sm.t, u));
      }
      return { q, t: tt };
    };
    sources.push({
      name,
      from: anim.name,
      length,
      loop,
      hold: HOLDING.has(name),
      priority: PRIORITY[name] ?? 0,
      fps: opts.fps ?? 20,
      rootSpeed,
      notes,
      anim,
      // The delta of any node at time t with drift removal and seam closure applied (dragonclips.mjs
      // samples single bones through this).
      deltaAt,
      evalAt(t) {
        const m = new Map();
        for (const node of nodesAnimated) m.set(node.name, deltaAt(node.index, t));
        return m;
      },
    });
  }
  return sources;
}

const q4 = (v) => {
  const r = Math.round(v * 1e4) / 1e4;
  return Object.is(r, -0) ? 0 : r;
};

// Samples a source at `fps` -> { name, length, loop, hold, fps, frames, bones: { name: { r, t?, maxDeg, maxPos } }, dropped }
export function buildClip(src, fps) {
  let length = src.length;
  const frameCount = (len) => Math.max(2, Math.round(len * fps) + 1);
  let frames = frameCount(length);
  let samples = [];
  for (let i = 0; i < frames; i++) samples.push(src.evalAt((length * i) / (frames - 1)));
  const notes = [];
  // A one-shot that sits still at its end: cut the still tail (kept 0.1 s) so held clips stay small.
  if (!src.loop && src.trimStill !== false && frames > 4) {
    const last = samples[frames - 1];
    let lastMoving = 0;
    for (let i = frames - 2; i >= 0; i--) {
      let moved = false;
      for (const [bone, d] of samples[i]) {
        const e = last.get(bone);
        if (!e) continue;
        if (qangleDeg(qmul(qconj(e.q), d.q)) > ROT_TOL_DEG || vlen(vsub(e.t, d.t)) > POS_TOL) {
          moved = true;
          break;
        }
      }
      if (moved) {
        lastMoving = i + 1;
        break;
      }
    }
    const keepTo = (lastMoving * length) / (frames - 1) + 0.1;
    if (keepTo < length - 0.25) {
      notes.push(`still after ${keepTo.toFixed(2)} s of ${length.toFixed(2)} s: trimmed`);
      length = keepTo;
      frames = frameCount(length);
      samples = [];
      for (let i = 0; i < frames; i++) samples.push(src.evalAt((length * i) / (frames - 1)));
    }
  }
  const boneNames = new Set();
  for (const s of samples) for (const k of s.keys()) boneNames.add(k);
  const bones = {};
  const dropped = [];
  for (const name of boneNames) {
    let maxDeg = 0;
    let maxPos = 0;
    let prev = null;
    const r = [];
    const t = [];
    for (const s of samples) {
      const d = s.get(name) ?? { q: Q_ID, t: [0, 0, 0] };
      let q = qnorm(d.q);
      if (prev ? q[0] * prev[0] + q[1] * prev[1] + q[2] * prev[2] + q[3] * prev[3] < 0 : q[3] < 0) q = [-q[0], -q[1], -q[2], -q[3]];
      prev = q;
      maxDeg = Math.max(maxDeg, qangleDeg(q));
      maxPos = Math.max(maxPos, vlen(d.t));
      r.push(...q.map(q4));
      t.push(...d.t.map(q4));
    }
    if (maxDeg < ROT_TOL_DEG && maxPos < POS_TOL) {
      dropped.push(name);
      continue;
    }
    const constant = (arr, n) => arr.every((v, i) => v === arr[i % n]);
    bones[name] = {
      r: constant(r, 4) ? r.slice(0, 4) : r,
      t: maxPos >= POS_TOL ? (constant(t, 3) ? t.slice(0, 3) : t) : null,
      maxDeg,
      maxPos,
    };
  }
  return { name: src.name, from: src.from, length, loop: src.loop, hold: src.hold, fps: (frames - 1) / length, frames, rootSpeed: src.rootSpeed ?? 0, priority: src.priority ?? PRIORITY[src.name] ?? 0, bones, dropped, notes: [...(src.notes ?? []), ...notes] };
}

// ---------------------------------------------------------------------------------------------
// Module writing
// ---------------------------------------------------------------------------------------------

const num = (v) => {
  if (!Number.isFinite(v)) return '0';
  const r = Math.round(v * 1e4) / 1e4;
  return Object.is(r, -0) ? '0' : String(r);
};
// Same value, shorter literal for the big arrays: 0.1234 -> .1234, -0.5 -> -.5 (valid Luau numerals).
const short = (v) => num(v).replace(/^(-?)0\./, '$1.');
const key = (k) => (IDENT.test(k) ? k : `[${JSON.stringify(k)}]`);
const flat = (arr) => `{${arr.map(short).join(',')}}`;

function clipSource(c) {
  const lines = [];
  lines.push(`\t\t${key(c.name)} = {`);
  lines.push(`\t\t\tlength = ${num(c.length)}, loop = ${c.loop}, hold = ${c.hold}, fps = ${num(c.fps)}, frames = ${c.frames}, priority = ${c.priority},${c.rootSpeed > 0 ? ` rootSpeed = ${num(c.rootSpeed)},` : ''}`);
  if (c.from) lines.push(`\t\t\tsource = ${JSON.stringify(c.from)},`);
  lines.push('\t\t\tbones = {');
  for (const name of Object.keys(c.bones).sort()) {
    const b = c.bones[name];
    lines.push(`\t\t\t\t${key(name)} = { r = ${flat(b.r)}${b.t ? `, t = ${flat(b.t)}` : ''} },`);
  }
  lines.push('\t\t\t},');
  lines.push('\t\t},');
  return lines.join('\n') + '\n';
}

// Bones Roblox keeps whose rest offset to their parent Bone is a good scale reference (not the root,
// whose offset the importer changes). BoneClipPlayer divides Bone.Position.Magnitude by these.
export function restLengths(skel, max = 12) {
  return skel.joints
    .filter((n) => n.kept && n.parent >= 0 && skel.nodes[n.parent].isJoint && skel.nodes[n.parent].kept && vlen(n.restT) > 0.02)
    .sort((a, b) => vlen(b.restT) - vlen(a.restT))
    .slice(0, max)
    .map((n) => [n.name, vlen(n.restT)]);
}

export function moduleSource(kit, clips, meta) {
  const head = [];
  head.push('--!strict');
  head.push(`-- GENERATED by ${meta.generator} from ${meta.glb}. Do not edit by hand.`);
  head.push(`-- Regenerate: ${meta.regenerate}`);
  head.push('-- Played by src/client/Controllers/BoneClipPlayer.luau (docs/blackline/CREATURE_CLIPS.md).');
  head.push('-- clips[name].bones[boneName] = { r = quaternions qx,qy,qz,qw per frame (4 numbers = constant), t = xyz per frame');
  head.push('-- (3 = constant) or nil }. Each value is that Bone\'s LOCAL DELTA from its rest pose:');
  head.push('--   Bone.Transform = CFrame.new(t * modelScale) * CFrame.new(0, 0, 0, qx, qy, qz, qw)');
  head.push('-- t is in glTF units (1 unit = 1 stud at import). Frames are evenly spaced over length (frames - 1 steps).');
  head.push('-- priority = default layer priority. rootSpeed = in-place walk speed in units/s (studs/s = rootSpeed * model scale).');
  head.push('-- restLengths = rest offsets of a few Bones from their parent Bone, used to measure the model scale.');
  for (const line of meta.extraHeader ?? []) head.push(`-- ${line}`);
  head.push('-- stylua: ignore');
  head.push('return {');
  head.push(`\tkit = ${JSON.stringify(kit)},`);
  head.push(`\tfps = ${num(meta.fps)},`);
  head.push(`\trestLengths = { ${meta.restLengths.map(([n, l]) => `${key(n)} = ${num(l)}`).join(', ')} },`);
  head.push('\tclips = {');
  const parts = clips.map(clipSource);
  const tail = '\t},\n} :: any\n';
  const source = head.join('\n') + '\n' + parts.join('') + tail;
  return { source, perClip: clips.map((c, i) => [c.name, Buffer.byteLength(parts[i])]) };
}

// Max joint position error (glTF units) of a clip built at `fps` against its source, sampled at
// ERROR_HZ (between the stored frames, where the player's slerp/lerp differs from the source), kept
// non-finger bones only. { error, joint, time }.
export const ERROR_HZ = 60;
export function clipErrorDetail(skel, src, fps) {
  const c = buildClip(src, fps);
  const joints = skel.joints.filter((j) => j.kept !== false && !FINGER.test(j.name));
  const ID = { q: Q_ID, t: [0, 0, 0] };
  const fk = (get) => {
    const w = [];
    const go = (i) => {
      if (w[i]) return w[i];
      const n = skel.nodes[i];
      const d = get(n.name);
      const R = qmul(n.restR, d.q);
      const T = vadd(n.restT, qrot(n.restR, d.t));
      if (n.parent < 0) return (w[i] = { R, P: T });
      const p = go(n.parent);
      return (w[i] = { R: qmul(p.R, R), P: vadd(p.P, qrot(p.R, T)) });
    };
    joints.forEach((j) => go(j.index));
    return w;
  };
  let worst = 0;
  let worstJoint = '';
  let worstTime = 0;
  // A 60 Hz grid plus the quarter points of every stored frame interval (the interpolation error
  // peaks between stored frames, which a grid can step over).
  const steps = Math.max(60, Math.ceil(c.length * ERROR_HZ));
  const times = [];
  for (let k = 0; k <= steps; k++) times.push((c.length * k) / steps);
  for (let k = 0; k < c.frames - 1; k++) for (const q of [0.25, 0.5, 0.75]) times.push((c.length * (k + q)) / (c.frames - 1));
  for (const t of times) {
    const f = (t / c.length) * (c.frames - 1);
    const i = Math.min(Math.floor(f), c.frames - 2);
    const a = f - i;
    const truth = src.evalAt(t);
    const A = fk((n) => truth.get(n) ?? ID);
    const B = fk((n) => {
      const b = c.bones[n];
      if (!b) return ID;
      const q = b.r.length === 4 ? b.r : qslerp(b.r.slice(i * 4, i * 4 + 4), b.r.slice(i * 4 + 4, i * 4 + 8), a);
      const tt = !b.t ? [0, 0, 0] : b.t.length === 3 ? b.t : [0, 1, 2].map((m) => b.t[i * 3 + m] + (b.t[i * 3 + 3 + m] - b.t[i * 3 + m]) * a);
      return { q: qnorm(q), t: tt };
    });
    for (const j of joints) {
      const e = vlen(vsub(A[j.index].P, B[j.index].P));
      if (e > worst) {
        worst = e;
        worstJoint = j.name;
        worstTime = t;
      }
    }
  }
  return { error: worst, joint: worstJoint, time: worstTime };
}
const clipError = (skel, src, fps) => clipErrorDetail(skel, src, fps).error;

// Builds every source and, while the module is over budget, lowers one clip's fps a step: with a
// skeleton, the clip whose next step adds the least joint error (so slow clips like a 15 s idle go
// first and fast strikes keep their keys); without one, the biggest clip.
export function fitAndWrite(kit, sources, meta, { out, write = true, budget = MAX_MODULE_BYTES, skel = null } = {}) {
  const fpsOf = new Map(sources.map((s) => [s.name, s.fps]));
  const built = new Map();
  const lowered = [];
  const errors = new Map();
  const errorAt = (s, fps) => {
    const k = `${s.name}@${fps}`;
    if (!errors.has(k)) errors.set(k, clipError(skel, s, fps));
    return errors.get(k);
  };
  const build = (s) => {
    const c = buildClip(s, fpsOf.get(s.name));
    built.set(s.name, c);
    return c;
  };
  sources.forEach(build);
  for (;;) {
    const clips = sources.map((s) => built.get(s.name));
    const { source, perClip } = moduleSource(kit, clips, meta);
    const bytes = Buffer.byteLength(source);
    if (bytes <= budget) {
      if (write) {
        fs.mkdirSync(path.dirname(out), { recursive: true });
        fs.writeFileSync(out, source);
      }
      const finalErrors = skel ? new Map(sources.map((s) => [s.name, clipErrorDetail(skel, s, fpsOf.get(s.name))])) : null;
      return { clips, bytes, perClip, lowered, errors: finalErrors };
    }
    const nextFps = (name) => FPS_STEPS.find((f) => f < fpsOf.get(name) - 1e-6);
    let name = null;
    if (skel) {
      let best = Infinity;
      for (const s of sources) {
        const f = nextFps(s.name);
        if (f === undefined) continue;
        const e = errorAt(s, f);
        if (e < best) {
          best = e;
          name = s.name;
        }
      }
    } else {
      const order = perClip.slice().sort((a, b) => b[1] - a[1]);
      name = order.find(([n]) => nextFps(n) !== undefined)?.[0] ?? null;
    }
    if (!name) throw new Error(`${kit}: ${bytes} bytes even at the lowest fps; drop bones (--bones) or clips`);
    const next = nextFps(name);
    const src = sources.find((s) => s.name === name);
    lowered.push(`${name} ${num(fpsOf.get(name))} -> ${next} fps${skel ? ` (max joint error ${errorAt(src, next).toFixed(4)} units)` : ''}`);
    fpsOf.set(name, next);
    build(src);
  }
}

export function report(kit, result, { check = false } = {}) {
  console.log(`${kit}: ${result.clips.length} clip(s), ${result.bytes} bytes${result.bytes > MAX_MODULE_BYTES ? ' (OVER BUDGET)' : ''}`);
  const sizes = new Map(result.perClip);
  for (const c of result.clips) {
    const bones = Object.keys(c.bones);
    console.log(`  ${c.name.padEnd(8)} ${c.length.toFixed(3)} s  ${c.loop ? 'loop' : c.hold ? 'hold' : 'once'}  ${num(c.fps)} fps x ${c.frames}  ${bones.length} bones  ${sizes.get(c.name)} bytes${c.from ? `  (from ${c.from})` : ''}`);
    const e = result.errors?.get(c.name);
    if (e) console.log(`    max joint error vs source at ${ERROR_HZ} Hz: ${e.error.toFixed(4)} units (${e.joint} at ${e.time.toFixed(2)} s)`);
    if (c.loop) {
      // stored first vs last frame (the player wraps from the last straight to the first)
      let deg = 0;
      let pos = 0;
      for (const b of Object.values(c.bones)) {
        if (b.r.length > 4) {
          const n = b.r.length / 4;
          deg = Math.max(deg, qangleDeg(qmul(qconj(b.r.slice(0, 4)), b.r.slice((n - 1) * 4))));
        }
        if (b.t && b.t.length > 3) {
          const n = b.t.length / 3;
          pos = Math.max(pos, vlen(vsub(b.t.slice(0, 3), b.t.slice((n - 1) * 3))));
        }
      }
      console.log(`    loop seam (stored first vs last frame): ${deg.toFixed(3)} deg, ${pos.toFixed(5)} units`);
    }
    for (const n of c.notes) console.log(`    note: ${n}`);
    if (check) {
      for (const b of bones.sort((x, y) => c.bones[y].maxDeg - c.bones[x].maxDeg)) {
        const e = c.bones[b];
        console.log(`    ${b.padEnd(26)} max ${e.maxDeg.toFixed(1).padStart(6)} deg${e.t ? `  move ${e.maxPos.toFixed(4)}` : ''}${e.r.length === 4 ? '  (constant)' : ''}`);
      }
      if (c.dropped.length) console.log(`    dropped (below ${ROT_TOL_DEG} deg / ${POS_TOL}): ${c.dropped.join(', ')}`);
    }
  }
  for (const l of result.lowered) console.log(`  over ${MAX_MODULE_BYTES} bytes, lowered: ${l}`);
}

// Skeleton facts worth knowing before trusting a conversion.
export function skeletonReport(gltf, skel, anims) {
  const animated = new Set();
  for (const a of anims) for (const i of a.channels.keys()) animated.add(i);
  const weighted = skel.joints.filter((n) => n.weighted).length;
  const kept = skel.joints.filter((n) => n.kept);
  console.log(`  joints ${skel.joints.length}, weighted ${weighted}, expected Roblox Bones ${kept.length} (weighted + their ancestors)`);
  const lost = skel.joints.filter((n) => !n.kept && animated.has(n.index));
  if (lost.length) console.log(`  animated but dropped by Roblox (no weight at or below; motion has no effect): ${lost.map((n) => n.name).join(', ')}`);
  const carriers = kept.filter((n) => !n.weighted && animated.has(n.index));
  if (carriers.length) console.log(`  animated unweighted joints Roblox keeps (they carry their children): ${carriers.map((n) => n.name).join(', ')}`);
  const dev = bindPoseDeviation(gltf, skel);
  console.log(`  bind pose vs node rest pose: max matrix deviation ${dev.toExponential(2)}${dev > 1e-3 ? '  (WARNING: rest != bind)' : ''}`);
  if (skel.nonUnitScale.length) console.log(`  WARNING: joints with non-unit scale: ${skel.nonUnitScale.map((n) => n.name).join(', ')}`);
}

export function loadKit(glbPath) {
  const gltf = readGlb(glbPath);
  const skel = loadSkeleton(gltf);
  const anims = loadAnimations(gltf);
  return { gltf, skel, anims };
}

export function relPath(p) {
  return path.relative(root, p).split(path.sep).join('/');
}

export function parseArgs(argv) {
  const opts = { positional: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--check') opts.check = true;
    else if (a === '--keep-fingers') opts.keepFingers = true;
    else if (a === '--force') opts.force = true;
    else if (a === '--fps') opts.fps = Number(argv[++i]);
    else if (a === '--bones') opts.bones = argv[++i].split(',').map((s) => s.trim()).filter(Boolean);
    else if (a === '--out') opts.out = path.resolve(argv[++i]);
    else if (a.startsWith('--')) throw new Error(`unknown option ${a}`);
    else opts.positional.push(a);
  }
  if (opts.fps !== undefined && !(opts.fps > 0)) throw new Error('--fps needs a positive number');
  return opts;
}

// ---------------------------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------------------------

function main() {
  const opts = parseArgs(process.argv.slice(2));
  const [first, second] = opts.positional;
  if (!first) {
    console.log('usage: node tools/blackline/glbanim2luau.mjs <kit | file.glb kit> [--check] [--fps n] [--bones a,b] [--keep-fingers] [--out f] [--force]');
    console.log(`registered kits: ${Object.keys(KITS).join(', ')}`);
    process.exitCode = 1;
    return;
  }
  let glb;
  let kit;
  if (first.toLowerCase().endsWith('.glb')) {
    glb = path.resolve(first);
    kit = second ?? path.basename(first, path.extname(first));
  } else {
    kit = first;
    if (!KITS[kit]) throw new Error(`unknown kit ${kit} (registered: ${Object.keys(KITS).join(', ')}); pass a .glb path instead`);
    glb = path.join(root, KITS[kit].glb);
  }
  if (!IDENT.test(kit)) throw new Error(`kit name "${kit}" must be a plain identifier`);
  const out = opts.out ?? path.join(outDir, `${kit}.luau`);
  if (!opts.check && !opts.force && fs.existsSync(out) && fs.readFileSync(out, 'utf8').includes('dragonclips.mjs')) {
    throw new Error(`${relPath(out)} also holds procedural clips; regenerate it with node tools/blackline/dragonclips.mjs ${kit} (or pass --force to drop them)`);
  }
  const { gltf, skel, anims } = loadKit(glb);
  console.log(`${kit}: ${relPath(glb)}`);
  skeletonReport(gltf, skel, anims);
  const sources = convertedSources(gltf, skel, anims, { fps: opts.fps ?? 20, bones: opts.bones, keepFingers: opts.keepFingers });
  const cmd = `node tools/blackline/glbanim2luau.mjs ${KITS[kit] && !first.endsWith('.glb') ? kit : `${relPath(glb)} ${kit}`}${opts.fps ? ` --fps ${opts.fps}` : ''}${opts.bones ? ` --bones ${opts.bones.join(',')}` : ''}${opts.keepFingers ? ' --keep-fingers' : ''}`;
  const result = fitAndWrite(kit, sources, {
    generator: 'tools/blackline/glbanim2luau.mjs',
    glb: relPath(glb),
    regenerate: cmd,
    fps: opts.fps ?? 20,
    restLengths: restLengths(skel),
  }, { out, write: !opts.check, skel });
  report(kit, result, { check: opts.check });
  if (!opts.check) console.log(`wrote ${relPath(out)}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    main();
  } catch (err) {
    console.error(`glbanim2luau: ${err.message}`);
    process.exitCode = 1;
  }
}
