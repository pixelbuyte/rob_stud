// Emits Luau that builds box stand-ins for every exported kit module inside
// ServerStorage.CrosswireKitProxy (or CrosswireKit with --as-kit), one Part per mesh node,
// using the exact glTF bounds. Lets SkinBinder/KitCheck be exercised before a real import.
//   node tools/studio/kit-proxies.mjs [--as-kit] > proxies.luau
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { glbBounds } from '../lib/glb-bounds.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const kitDir = path.join(root, 'assets', 'kit');
const folderName = process.argv.includes('--as-kit') ? 'CrosswireKit' : 'CrosswireKitProxy';
const modules = fs.readdirSync(kitDir).filter((f) => f.endsWith('.glb')).map((f) => glbBounds(path.join(kitDir, f)));

const lines = [
  'local SS = game:GetService("ServerStorage")',
  `local old = SS:FindFirstChild("${folderName}") if old then old:Destroy() end`,
  `local kit = Instance.new("Folder") kit.Name = "${folderName}"`,
];
for (const m of modules) {
  lines.push(`do local model = Instance.new("Model") model.Name = "${m.module}"`);
  for (const n of m.nodes) {
    const c = n.min.map((v, i) => (v + n.max[i]) / 2);
    const s = n.min.map((v, i) => Math.max(0.05, n.max[i] - v));
    lines.push(
      `local p = Instance.new("Part") p.Name = "${n.name}" p.Anchored = true p.Size = Vector3.new(${s.join(',')}) p.CFrame = CFrame.new(${c.join(',')}) p.Parent = model`,
    );
  }
  lines.push('model.Parent = kit end');
}
lines.push('kit.Parent = SS', `return "built ${modules.length} proxy modules in ServerStorage.${folderName}"`);
process.stdout.write(lines.join('\n'));
