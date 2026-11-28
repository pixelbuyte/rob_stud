// Writes GemFreeDrive.rbxlx (scripts only; FreeDrive builds a drive lot at runtime).
//   node gem_1.0/car/roblox/build-place.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ownedNodes } from '../../../tools/lib/project.mjs';
const root = path.dirname(fileURLToPath(import.meta.url));
let ref = 0;
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const item = (n, ind) => `${ind}<Item class="${n.className}" referent="RBX${++ref}">\n${ind} <Properties><string name="Name">${esc(n.name)}</string>${n.source !== undefined ? `<ProtectedString name="Source"><![CDATA[${n.source.replace(/]]>/g, ']]]]><![CDATA[>')}]]></ProtectedString>` : ''}</Properties>\n${n.children.map((c) => item(c, ind + ' ')).join('')}${ind}</Item>\n`;
let body = '';
for (const { containerPath, node } of ownedNodes(root)) {
  body += `<Item class="${containerPath[0].className}" referent="RBX${++ref}"><Properties><string name="Name">${containerPath[0].name}</string></Properties>\n${item(node, ' ')}</Item>\n`;
}
const out = path.join(root, 'GemFreeDrive.rbxlx');
fs.writeFileSync(out, `<roblox version="4">\n${body}</roblox>\n`);
console.log('wrote', out);
