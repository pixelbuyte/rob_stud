// Converts every authored power animation (blackline/assets/anim/<id>/<id>.anim.json) into a Luau
// data module at src/shared/Weapons/AnimData/<id>.luau, which the client's PowerAnimPlayer plays
// (docs/blackline/SKILLS_V2.md).
//
//   node tools/blackline/anim2luau.mjs                 # convert every clip that is present
//   node tools/blackline/anim2luau.mjs kinetic_pulse   # only these
//
// Input (Roblox axes, studs; see the clip's own "note"):
//   samples[i].t                    seconds
//   samples[i].joints[name]         Motor6D.Transform as [x, y, z, qX, qY, qZ, qW]
//   samples[i].weapon               weapon Grip relative to UpperTorso [x, y, z, qX, qY, qZ, qW]
//   samples[i].parts[name]          weapon sub-part offset from rest, weapon space [x, y, z]
//   samples[i].fp.grip / .hand_l    first person: Grip / left wrist in camera space, before
//                                   Config.Viewmodel.Scale (7 numbers, or 3 for a plain point)
//   cues                            { Windup, Impact, Recover, End, ... } seconds. Impact is the
//                                   moment the server's windup ends (fallbacks: contactSeconds,
//                                   cues.DashStart, cues.Hit)
// Output: flat number arrays per track (7 numbers per sample for CFrames, 3 for offsets), one entry
// per sample in `times`. A sample that misses a track repeats the previous value (the first present
// value before that); a track no sample has is left out. Quaternions are normalised and kept on one
// hemisphere so the player can lerp between neighbours.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const animDir = path.join(root, 'blackline', 'assets', 'anim');
const outDir = path.join(root, 'src', 'shared', 'Weapons', 'AnimData');
const only = new Set(process.argv.slice(2));

const R15_JOINTS = [
  'Root', 'Waist', 'Neck',
  'RightShoulder', 'RightElbow', 'RightWrist',
  'LeftShoulder', 'LeftElbow', 'LeftWrist',
  'RightHip', 'RightKnee', 'RightAnkle',
  'LeftHip', 'LeftKnee', 'LeftAnkle',
];
const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;
const IDENTITY7 = [0, 0, 0, 0, 0, 0, 1];
const MAX_MODULE_BYTES = 200 * 1024; // keep each generated ModuleScript comfortably small for Roblox
const written = new Map(); // id -> { cues, bytes } of every module converted this run

const num = (v) => {
  if (!Number.isFinite(v)) return '0';
  const r = Math.round(v * 1e4) / 1e4;
  return Object.is(r, -0) ? '0' : String(r);
};
const key = (k) => (IDENT.test(k) ? k : `[${JSON.stringify(k)}]`);
const flat = (arr) => `{ ${arr.map(num).join(', ')} }`;

function isVec(v, n) {
  return Array.isArray(v) && v.length === n && v.every((x) => typeof x === 'number' && Number.isFinite(x));
}

function normQuat(v, prev) {
  const out = v.slice();
  const len = Math.hypot(out[3], out[4], out[5], out[6]);
  if (len < 1e-6) {
    out[3] = 0; out[4] = 0; out[5] = 0; out[6] = 1;
  } else {
    for (let i = 3; i < 7; i++) out[i] /= len;
  }
  if (prev) {
    const dot = out[3] * prev[3] + out[4] * prev[4] + out[5] * prev[5] + out[6] * prev[6];
    if (dot < 0) for (let i = 3; i < 7; i++) out[i] = -out[i];
  }
  return out;
}

// Pulls one track out of every sample. get(sample) returns the raw value or undefined.
function track(samples, size, get, problems, label) {
  const raw = samples.map(get);
  const firstIndex = raw.findIndex((v) => v !== undefined);
  if (firstIndex < 0) return null;
  const values = [];
  let prev = null;
  for (let i = 0; i < raw.length; i++) {
    let v = raw[i];
    if (v !== undefined && !isVec(v, size)) {
      problems.push(`${label} at t=${samples[i].t} is not ${size} finite numbers`);
      v = undefined;
    }
    if (v === undefined) v = prev ?? raw[firstIndex];
    if (!isVec(v, size)) v = size === 7 ? IDENTITY7 : [0, 0, 0];
    if (size === 7) v = normQuat(v, prev);
    values.push(v);
    prev = v;
  }
  return values;
}

function convert(id, file) {
  const clip = JSON.parse(fs.readFileSync(file, 'utf8'));
  const problems = [];
  const samples = Array.isArray(clip.samples) ? clip.samples.filter((s) => s && typeof s.t === 'number' && Number.isFinite(s.t)) : [];
  if (samples.length < 2) throw new Error(`${path.relative(root, file)}: needs at least two samples with a numeric t`);
  samples.sort((a, b) => a.t - b.t);
  // Drop duplicate times (keep the last authored one).
  const unique = [];
  for (const s of samples) {
    if (unique.length && Math.abs(unique[unique.length - 1].t - s.t) < 1e-6) unique[unique.length - 1] = s;
    else unique.push(s);
  }
  const times = unique.map((s) => s.t);
  const duration = typeof clip.duration === 'number' && clip.duration > 0 ? clip.duration : times[times.length - 1];
  const cues = { ...(clip.cues ?? {}) };
  // The moment the server's windup ends: Impact, else the clip's contact time, else a dash start.
  const impact = [cues.Impact, clip.contactSeconds, cues.DashStart, cues.Hit].find((v) => typeof v === 'number' && Number.isFinite(v)) ?? null;
  if (impact === null) problems.push('no cues.Impact (the player then lands the clip end-relative)');
  else cues.Impact = impact;
  if (typeof cues.End !== 'number') cues.End = duration;

  const joints = {};
  const jointNames = new Set(R15_JOINTS);
  for (const s of unique) for (const name of Object.keys(s.joints ?? {})) jointNames.add(name);
  for (const name of jointNames) {
    const values = track(unique, 7, (s) => s.joints?.[name], problems, `joints.${name}`);
    if (values) joints[name] = values;
  }
  const weapon = track(unique, 7, (s) => s.weapon, problems, 'weapon');
  const partNames = new Set();
  for (const s of unique) for (const name of Object.keys(s.parts ?? {})) partNames.add(name);
  const parts = {};
  for (const name of partNames) {
    // Parts that a sample leaves out are at rest there (the clip only lists moved parts).
    parts[name] = unique.map((s) => (isVec(s.parts?.[name], 3) ? s.parts[name] : [0, 0, 0]));
  }
  const fpNames = new Set();
  for (const s of unique) for (const name of Object.keys(s.fp ?? {})) fpNames.add(name);
  const fp = {};
  for (const name of fpNames) {
    // A CFrame (grip) or a plain point (hand_l is a position target in some clips).
    const first = unique.map((s) => s.fp?.[name]).find((v) => v !== undefined);
    const size = isVec(first, 3) ? 3 : 7;
    const values = track(unique, size, (s) => s.fp?.[name], problems, `fp.${name}`);
    if (values) fp[name] = values;
  }

  const lines = [];
  lines.push('--!strict');
  lines.push(`-- GENERATED by tools/blackline/anim2luau.mjs from ${path.relative(root, file).split(path.sep).join('/')}. Do not edit; re-run the tool.`);
  lines.push('-- Roblox axes, studs. CFrame tracks: 7 numbers per sample (x, y, z, qX, qY, qZ, qW); part tracks: 3.');
  lines.push('-- joints = Motor6D.Transform; weapon = Grip relative to UpperTorso; fp = camera space before Config.Viewmodel.Scale.');
  lines.push('-- stylua: ignore');
  lines.push('return {');
  lines.push(`\tid = ${JSON.stringify(id)},`);
  lines.push(`\tpower = ${JSON.stringify(clip.power ?? id)},`);
  if (clip.weapon) lines.push(`\tweaponId = ${JSON.stringify(clip.weapon)},`);
  lines.push(`\tfps = ${num(clip.fps ?? 30)},`);
  lines.push(`\tduration = ${num(duration)},`);
  lines.push(`\tcues = { ${Object.entries(cues).filter(([, v]) => typeof v === 'number').map(([k, v]) => `${key(k)} = ${num(v)}`).join(', ')} },`);
  lines.push(`\ttimes = ${flat(times)},`);
  lines.push('\tjoints = {');
  for (const [name, values] of Object.entries(joints)) lines.push(`\t\t${key(name)} = ${flat(values.flat())},`);
  lines.push('\t},');
  if (weapon) lines.push(`\tweapon = ${flat(weapon.flat())},`);
  if (Object.keys(parts).length) {
    lines.push('\tparts = {');
    for (const [name, values] of Object.entries(parts)) lines.push(`\t\t${key(name)} = ${flat(values.flat())},`);
    lines.push('\t},');
  }
  if (Object.keys(fp).length) {
    lines.push('\tfp = {');
    for (const [name, values] of Object.entries(fp)) lines.push(`\t\t${key(name)} = ${flat(values.flat())},`);
    lines.push('\t},');
  }
  lines.push('} :: any');
  const source = lines.join('\n') + '\n';
  fs.writeFileSync(path.join(outDir, `${id}.luau`), source);
  const bytes = Buffer.byteLength(source);
  if (bytes > MAX_MODULE_BYTES) problems.push(`module is ${bytes} bytes (over ${MAX_MODULE_BYTES}); thin the samples or split the tracks`);
  written.set(id, { cues, bytes });
  const summary = `anim ${id}: ${times.length} samples, ${num(duration)} s, Impact ${impact === null ? '?' : num(impact)} s | joints ${Object.keys(joints).length}${weapon ? ' | weapon' : ''}${Object.keys(parts).length ? ` | parts ${Object.keys(parts).join(', ')}` : ''}${Object.keys(fp).length ? ` | fp ${Object.keys(fp).join(', ')}` : ''}`;
  console.log(summary);
  for (const p of problems) console.warn(`  warning (${id}): ${p}`);
}

fs.mkdirSync(outDir, { recursive: true });
let count = 0;
let failed = 0;
if (fs.existsSync(animDir)) {
  for (const id of fs.readdirSync(animDir)) {
    if (only.size && !only.has(id)) continue;
    const file = path.join(animDir, id, `${id}.anim.json`);
    if (!fs.existsSync(file)) continue;
    try {
      convert(id, file);
      count++;
    } catch (err) {
      failed++;
      console.error(`anim ${id}: FAILED: ${err.message}`);
    }
  }
}
for (const id of only) {
  if (!fs.existsSync(path.join(animDir, id, `${id}.anim.json`))) console.warn(`anim ${id}: no ${id}.anim.json yet`);
}
console.log(`${count} anim module(s) written to ${path.relative(root, outDir)}${failed ? `, ${failed} failed` : ''}`);

// Cross-check against the server timing in src/shared/Weapons/Powers.luau. PowerAnimPlayer looks a
// clip up by power id (AnimData.<powerId>) and lands cues.Impact on the server's windup end; Line
// powers resolve eruption k at windup + (k - 1) * pulseGap, which the clip marks as cues.Pulse<k>.
// The server timing is the truth: a mismatch is reported (exit code 1), never patched here.
let mismatches = 0;
const powersFile = path.join(root, 'src', 'shared', 'Weapons', 'Powers.luau');
if (fs.existsSync(powersFile)) {
  const powersSrc = fs.readFileSync(powersFile, 'utf8');
  const start = powersSrc.indexOf('local defs');
  const end = powersSrc.indexOf('\n}', start);
  const block = start >= 0 && end > start ? powersSrc.slice(start, end) : '';
  const field = (body, name) => {
    const m = new RegExp(`\\b${name}\\s*=\\s*(-?[\\d.]+)`).exec(body);
    return m ? Number(m[1]) : undefined;
  };
  const close = (a, b) => typeof a === 'number' && Math.abs(a - b) < 1e-3;
  const defIds = new Set();
  for (const m of block.matchAll(/\n\t([A-Za-z_]\w*) = \{([\s\S]*?)\n\t\},/g)) {
    const [, id, body] = m;
    defIds.add(id);
    const windup = field(body, 'windup');
    const moduleFile = path.join(outDir, `${id}.luau`);
    if (only.size && !only.has(id)) continue;
    if (!fs.existsSync(moduleFile)) {
      console.warn(`check ${id}: no clip module AnimData/${id}.luau (the power plays without an animation)`);
      continue;
    }
    const info = written.get(id);
    if (!info) continue; // module present but its .anim.json was not converted this run
    const issues = [];
    if (windup === undefined) issues.push('Powers.luau has no windup');
    else if (!close(info.cues.Impact, windup)) issues.push(`clip Impact ${info.cues.Impact} != server windup ${windup}`);
    const pulses = field(body, 'pulses');
    const gap = field(body, 'pulseGap');
    if (windup !== undefined && pulses && gap !== undefined) {
      for (let k = 2; k <= pulses; k++) {
        const want = Math.round((windup + (k - 1) * gap) * 1e4) / 1e4;
        const have = info.cues[`Pulse${k}`];
        if (have !== undefined && !close(have, want)) issues.push(`clip Pulse${k} ${have} != server ${want}`);
      }
    }
    mismatches += issues.length;
    console.log(`check ${id}: ${issues.length ? `MISMATCH ${issues.join('; ')}` : `Impact ${info.cues.Impact} = windup ${windup}`} (${info.bytes} bytes)`);
  }
  for (const id of written.keys()) {
    if (!defIds.has(id)) console.warn(`check ${id}: clip has no power def in Powers.luau (never played)`);
  }
}
if (failed || mismatches) process.exitCode = 1;
