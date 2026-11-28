// Reads default.project.json and turns the Rojo-owned paths into instance trees.
// Supports the subset this repo uses: directories -> Folder (or Script/LocalScript/ModuleScript
// when they contain init.server/init.client/init files), *.server.luau -> Script,
// *.client.luau -> LocalScript, *.luau -> ModuleScript.
import fs from 'node:fs';
import path from 'node:path';

const INIT_FILES = [
  'init.server.luau', 'init.server.lua',
  'init.client.luau', 'init.client.lua',
  'init.luau', 'init.lua',
];

function fileNode(file, nameOverride) {
  const base = path.basename(file);
  let className = 'ModuleScript';
  let name = base.replace(/\.(luau|lua)$/, '');
  if (/\.server\.(luau|lua)$/.test(base)) {
    className = 'Script';
    name = base.replace(/\.server\.(luau|lua)$/, '');
  } else if (/\.client\.(luau|lua)$/.test(base)) {
    className = 'LocalScript';
    name = base.replace(/\.client\.(luau|lua)$/, '');
  }
  const source = fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
  return { name: nameOverride ?? name, className, source, children: [] };
}

export function nodeFromPath(absPath, nameOverride) {
  const stat = fs.statSync(absPath);
  if (!stat.isDirectory()) return fileNode(absPath, nameOverride);
  const entries = fs.readdirSync(absPath).sort();
  const initFile = INIT_FILES.find((f) => entries.includes(f));
  const node = initFile
    ? fileNode(path.join(absPath, initFile), nameOverride ?? path.basename(absPath))
    : { name: nameOverride ?? path.basename(absPath), className: 'Folder', children: [] };
  for (const entry of entries) {
    if (entry === initFile) continue;
    const child = path.join(absPath, entry);
    if (fs.statSync(child).isDirectory()) node.children.push(nodeFromPath(child));
    else if (/\.(luau|lua)$/.test(entry)) node.children.push(fileNode(child));
  }
  return node;
}

export function loadProject(root) {
  return JSON.parse(fs.readFileSync(path.join(root, 'default.project.json'), 'utf8'));
}

// Every node with a $path, plus the chain of container names leading to it.
export function ownedNodes(root, project = loadProject(root)) {
  const out = [];
  const walk = (treeNode, containerPath) => {
    for (const [key, value] of Object.entries(treeNode)) {
      if (key.startsWith('$') || typeof value !== 'object') continue;
      if (value.$path) {
        out.push({ containerPath, node: nodeFromPath(path.join(root, value.$path), key) });
      } else {
        walk(value, [...containerPath, { name: key, className: value.$className ?? key }]);
      }
    }
  };
  walk(project.tree, []);
  return out;
}

export function countScripts(node) {
  let n = node.source !== undefined ? 1 : 0;
  for (const child of node.children) n += countScripts(child);
  return n;
}
