// Integration check in an isolated WorldModel in a running local Studio playtest.
// Run from repository root. No writes to Edit, live characters or real profiles.
import fs from 'node:fs';
import { StudioMcp } from './mcp.mjs';
const read = f => fs.readFileSync(f,'utf8').replaceAll('\r','');
const wrap = (variable, name) => {
  const src = read('src/shared/'+name+'.luau').replace(/^local cfg *= *require\(script.Parent.PortWildlife\)$/m,'');
  return 'local '+variable+' = (function()\n'+src+'\nend)()';
};
const modules = [wrap('cfg','PortWildlife'),wrap('Motion','PortMotion'),wrap('Models','PortFauna')].join('\n');
const system = read('src/server/Systems/PortWildlifeSystem.luau');
const from=system.indexOf('local System = {}'), to=system.indexOf('function System.init()');
if(from<0||to<=from||!system.includes('prompt.Triggered:Connect')) throw Error('Update the fixture for the changed module layout');
const body=system.slice(from,to).replace('prompt.Triggered:Connect','hooks[id]=bond\n\t\tprompt.Triggered:Connect');
const code=read('tools/studio/port-fixture.luau').replace('-- MODULES',()=>modules).replace('-- SERVER',()=>body);
if(process.argv.includes('--emit')) process.stdout.write(code);
else {
 const mcp=await new StudioMcp().init();
 try {
  const {studios}=JSON.parse(await mcp.call('list_roblox_studios'));
  const list=studios.filter(s=>s.mode==='Play' && s.persistedToCloud===false && s.file);
  if(list.length!==1) throw Error('Expected exactly one running local file playtest');
  const output=await mcp.call('execute_luau',{studio_id:list[0].id,datamodel_type:'Server',code});
  console.log(output);
  if(!JSON.parse(output).success) process.exitCode=1;
 } finally {mcp.close()}
}
