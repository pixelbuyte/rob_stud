// Rojo-free fallback for `rojo build`: writes build/Crosswire.rbxlx from default.project.json.
//   node tools/build-place.mjs [output.rbxlx]
// The place contains only the Rojo-owned scripts; the server builds the Floodline graybox at
// runtime when Workspace.FloodlineStation is missing. Bake the map with the command in README.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { countScripts, loadProject, ownedNodes } from './lib/project.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const output = path.resolve(root, process.argv[2] ?? 'build/Crosswire.rbxlx');

let referent = 0;
const nextRef = () => `RBX${(++referent).toString(16).toUpperCase().padStart(8, '0')}`;
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const cdata = (s) => `<![CDATA[${s.replace(/]]>/g, ']]]]><![CDATA[>')}]]>`;

function itemXml(node, indent) {
  let xml = `${indent}<Item class="${node.className}" referent="${nextRef()}">\n`;
  xml += `${indent}  <Properties>\n`;
  xml += `${indent}    <string name="Name">${esc(node.name)}</string>\n`;
  if (node.source !== undefined) {
    xml += `${indent}    <ProtectedString name="Source">${cdata(node.source)}</ProtectedString>\n`;
  }
  xml += `${indent}  </Properties>\n`;
  for (const child of node.children) xml += itemXml(child, indent + '  ');
  xml += `${indent}</Item>\n`;
  return xml;
}

// Merge owned nodes into a container tree: service -> (nested containers) -> owned node
const project = loadProject(root);
const tree = { children: new Map() };
let scripts = 0;
for (const { containerPath, node } of ownedNodes(root, project)) {
  let cursor = tree;
  for (const container of containerPath) {
    if (!cursor.children.has(container.name)) {
      cursor.children.set(container.name, { name: container.name, className: container.className, children: new Map(), owned: [] });
    }
    cursor = cursor.children.get(container.name);
  }
  cursor.owned.push(node);
  scripts += countScripts(node);
}

function containerXml(container, indent) {
  let xml = `${indent}<Item class="${container.className}" referent="${nextRef()}">\n`;
  xml += `${indent}  <Properties>\n${indent}    <string name="Name">${esc(container.name)}</string>\n${indent}  </Properties>\n`;
  for (const child of container.children.values()) xml += containerXml(child, indent + '  ');
  for (const node of container.owned) xml += itemXml(node, indent + '  ');
  xml += `${indent}</Item>\n`;
  return xml;
}

let body = '';
for (const service of tree.children.values()) body += containerXml(service, '  ');
const xml =
  '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" ' +
  'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">\n' +
  '  <External>null</External>\n  <External>nil</External>\n' +
  body +
  '</roblox>\n';

fs.mkdirSync(path.dirname(output), { recursive: true });
fs.writeFileSync(output, xml, 'utf8');
console.log(`Wrote ${path.relative(root, output)} (${scripts} scripts, ${(xml.length / 1024).toFixed(1)} KB)`);
