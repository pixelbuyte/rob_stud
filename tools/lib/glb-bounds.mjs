// Reads a .glb and returns each mesh node's name and glTF-space bounds (Y up).
//   node tools/lib/glb-bounds.mjs assets/kit/BridgeDeckSkin.glb [...more.glb]
// Used to check the Blender -> glTF -> Roblox contract without uploading anything.
import fs from 'node:fs';
import path from 'node:path';

export function glbBounds(file) {
  const buf = fs.readFileSync(file);
  if (buf.readUInt32LE(0) !== 0x46546c67) throw new Error(`${file} is not a GLB`);
  const jsonLength = buf.readUInt32LE(12);
  const gltf = JSON.parse(buf.subarray(20, 20 + jsonLength).toString('utf8'));
  const nodes = [];
  for (const node of gltf.nodes ?? []) {
    if (node.mesh === undefined) continue;
    const min = [Infinity, Infinity, Infinity];
    const max = [-Infinity, -Infinity, -Infinity];
    let triangles = 0;
    for (const prim of gltf.meshes[node.mesh].primitives) {
      const acc = gltf.accessors[prim.attributes.POSITION];
      for (let i = 0; i < 3; i++) {
        min[i] = Math.min(min[i], acc.min[i]);
        max[i] = Math.max(max[i], acc.max[i]);
      }
      if (prim.indices !== undefined) triangles += gltf.accessors[prim.indices].count / 3;
    }
    nodes.push({
      name: node.name,
      min, max,
      translation: node.translation ?? [0, 0, 0],
      rotation: node.rotation ?? [0, 0, 0, 1],
      scale: node.scale ?? [1, 1, 1],
      triangles,
    });
  }
  return { module: path.basename(file, '.glb'), nodes };
}

if (process.argv[1] && import.meta.url.endsWith(path.basename(process.argv[1]))) {
  const out = process.argv.slice(2).map(glbBounds);
  console.log(JSON.stringify(out, null, 1));
}
