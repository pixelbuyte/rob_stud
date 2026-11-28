// Push the Rojo-owned source into the place open in Roblox Studio through Studio's MCP server.
// A Rojo-free alternative to `rojo serve` for one-off syncs. Only the three Crosswire
// containers from default.project.json are replaced; everything else in the place is untouched.
//
//   node tools/studio/sync.mjs                 # sync scripts into the only open Studio
//   node tools/studio/sync.mjs --bake          # also (re)build Workspace.FloodlineStation in edit mode
//   node tools/studio/sync.mjs --studio Place1 # pick a Studio window by name when several are open
//   node tools/studio/sync.mjs --no-streaming  # set Workspace.StreamingEnabled = false (small arena)
//
// Studio must be open with its MCP server enabled. Save the place afterwards (Ctrl+S).
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { countScripts, ownedNodes } from '../lib/project.mjs';
import { StudioMcp } from './mcp.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const option = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};

function longString(s) {
  let level = 0;
  while (s.includes(`]${'='.repeat(level)}]`)) level++;
  const eq = '='.repeat(level);
  return `[${eq}[\n${s}]${eq}]`;
}

function nodeLua(node) {
  const parts = [`name=${JSON.stringify(node.name)}`, `className=${JSON.stringify(node.className)}`];
  if (node.source !== undefined) parts.push(`source=${longString(node.source)}`);
  parts.push(`children={${node.children.map(nodeLua).join(',')}}`);
  return `{${parts.join(',')}}`;
}

function installerLua(containerPath, node) {
  return `
local path = ${JSON.stringify(containerPath.map((c) => c.name)).replace('[', '{').replace(/]$/, '}')}
local parent = game:GetService(path[1])
for i = 2, #path do
	parent = parent:FindFirstChild(path[i]) or error("missing container " .. path[i])
end
local spec = ${nodeLua(node)}
local function build(s, into)
	local inst = Instance.new(s.className)
	inst.Name = s.name
	if s.source then inst.Source = s.source end
	for _, child in s.children do build(child, inst) end
	inst.Parent = into
	return inst
end
local old = parent:FindFirstChild(spec.name)
if old then old:Destroy() end
build(spec, parent)
return "synced " .. parent:GetFullName() .. "." .. spec.name
`;
}

const BAKE_LUA = `
local module = game:GetService("ServerScriptService"):WaitForChild("CrosswireServer"):WaitForChild("Map"):WaitForChild("FloodlineGraybox")
local map = require(module).build(workspace, { replace = true })
return "baked " .. map:GetFullName() .. " with " .. #map:GetDescendants() .. " instances"
`;

const mcp = await new StudioMcp().init();
try {
  const listing = JSON.parse(await mcp.call('list_roblox_studios'));
  const wanted = option('--studio');
  const studios = listing.studios ?? [];
  const studio = wanted ? studios.find((s) => s.name === wanted || s.id === wanted) : studios.length === 1 ? studios[0] : null;
  if (!studio) {
    console.error('Pick a Studio with --studio <name>. Connected:', studios.map((s) => s.name).join(', ') || '(none)');
    process.exit(1);
  }
  if (studio.mode !== 'Edit') {
    console.error(`Studio "${studio.name}" is in ${studio.mode} mode; stop the playtest first.`);
    process.exit(1);
  }
  for (const { containerPath, node } of ownedNodes(root)) {
    const out = await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code: installerLua(containerPath, node) });
    console.log(`${out} (${countScripts(node)} scripts)`);
  }
  if (flag('--no-streaming')) {
    console.log(await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code: 'workspace.StreamingEnabled = false return "StreamingEnabled = false"' }));
  }
  if (flag('--bake')) {
    console.log(await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: 'Edit', code: BAKE_LUA }));
  }
  console.log(`Done. Save the place in Studio (Ctrl+S) to keep the changes.`);
} finally {
  mcp.close();
}
