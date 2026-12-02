#!/usr/bin/env node
// Project numbers for the BLACKLINE progress page, in one cheap command instead of an exploration pass.
//
//   node tools/report/stats.mjs            -> prints a summary and writes docs/blackline/progress/stats.json
//   node tools/report/stats.mjs --json     -> prints the JSON only
//
// Counts: commits, Luau files/lines, weapons by category (Registry), gadgets, melee powers, arenas,
// asset tracker progress (☑ per 12-step TRACKER.md), installed Claude skills, last commit.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..', '..');
const rel = (...p) => path.join(ROOT, ...p);
const read = (p) => (fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : '');
const git = (args) => {
  try { return execSync(`git ${args}`, { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return ''; }
};

function walk(dir, test, out = []) {
  if (!fs.existsSync(dir)) return out;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, test, out);
    else if (test(p)) out.push(p);
  }
  return out;
}

// Code
const luau = walk(rel('src'), (p) => p.endsWith('.luau'));
const luauLines = luau.reduce((n, p) => n + read(p).split('\n').length, 0);
const generated = luau.filter((p) => p.includes(`${path.sep}RigData${path.sep}`));

// Weapons: count `category = "X"` entries in the Registry
const registry = read(rel('src', 'shared', 'Weapons', 'Registry.luau'));
const categories = {};
for (const m of registry.matchAll(/category\s*=\s*"([^"]+)"/g)) categories[m[1]] = (categories[m[1]] ?? 0) + 1;
// Firearms carry slot Primary/Secondary; every other registry id is melee (extra blades come from a helper).
const firearms = (registry.match(/slot\s*=\s*"(Primary|Secondary)"/g) ?? []).length;
const melee = (registry.match(/^\s*id\s*=\s*"/gm) ?? []).length - firearms;

const gadgets = [...read(rel('src', 'shared', 'Weapons', 'Gadgets.luau')).matchAll(/^\s*id\s*=\s*"([^"]+)"/gm)].map((m) => m[1]);
const powers = [...read(rel('src', 'shared', 'Weapons', 'Powers.luau')).matchAll(/^\s*id\s*=\s*"([^"]+)"/gm)].map((m) => m[1]);

// Arenas: ids listed in Config.Arenas (fallback: map modules)
const config = read(rel('src', 'shared', 'Config.luau'));
const rotation = config.match(/Config\.Arenas\s*=\s*\{[\s\S]*?Rotation\s*=\s*\{([^}]*)\}/);
const arenas = rotation ? [...rotation[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]) : [];

// Asset trackers: ☑ count per file
const trackers = walk(rel('blackline', 'assets'), (p) => path.basename(p) === 'TRACKER.md').map((p) => {
  const t = read(p);
  const done = (t.match(/\|\s*☑\s*\|/g) ?? []).length;
  const total = (t.match(/\|\s*[☑☐]\s*\|/g) ?? []).length || 12;
  return { asset: path.relative(rel('blackline', 'assets'), path.dirname(p)).replaceAll('\\', '/'), done, total };
});
const trackerAvg = trackers.length ? trackers.reduce((n, t) => n + t.done / t.total, 0) / trackers.length : 0;
const byStep = {};
for (const t of trackers) byStep[`${t.done}/${t.total}`] = (byStep[`${t.done}/${t.total}`] ?? 0) + 1;

// Skills installed for this repo
const skillsDir = rel('.claude', 'skills');
const skills = fs.existsSync(skillsDir) ? fs.readdirSync(skillsDir).filter((d) => fs.existsSync(path.join(skillsDir, d, 'SKILL.md'))) : [];

const stats = {
  generatedAt: new Date().toISOString(),
  git: {
    commits: Number(git('rev-list --count HEAD')) || 0,
    head: git('log -1 --format=%h'),
    headSubject: git('log -1 --format=%s'),
    firstCommit: git('log --reverse --format=%ad --date=short | head -1') || git('log --format=%ad --date=short').split('\n').pop(),
    uncommittedFiles: git('status --porcelain').split('\n').filter(Boolean).length,
  },
  code: { luauFiles: luau.length, luauLines, generatedRigDataFiles: generated.length },
  content: { firearms, melee, categories, gadgets, meleePowers: powers, arenas },
  assets: { trackers: trackers.length, averageCompletion: Math.round(trackerAvg * 100), byStep, list: trackers },
  skills: { count: skills.length },
};

if (process.argv.includes('--json')) {
  console.log(JSON.stringify(stats, null, 2));
} else {
  const outDir = rel('docs', 'blackline', 'progress');
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(path.join(outDir, 'stats.json'), JSON.stringify(stats, null, 2));
  const c = stats.content;
  console.log(`commits ${stats.git.commits} (head ${stats.git.head}: ${stats.git.headSubject}), uncommitted files ${stats.git.uncommittedFiles}`);
  console.log(`luau ${stats.code.luauFiles} files / ${stats.code.luauLines.toLocaleString('en-US')} lines (${stats.code.generatedRigDataFiles} generated RigData)`);
  console.log(`firearms ${c.firearms}, melee ${c.melee}, gadgets ${c.gadgets.length} (${c.gadgets.join(', ')}), powers ${c.meleePowers.length}`);
  console.log(`categories ${JSON.stringify(c.categories)}`);
  console.log(`arenas ${c.arenas.length ? c.arenas.join(', ') : '(not parsed)'}`);
  console.log(`asset trackers ${stats.assets.trackers}, average ${stats.assets.averageCompletion}% , by step ${JSON.stringify(stats.assets.byStep)}`);
  console.log(`claude skills installed ${stats.skills.count}`);
  console.log(`wrote ${path.relative(ROOT, path.join(outDir, 'stats.json'))}`);
}
