// Run with node and three arguments: creature export folder, extracted @google/model-viewer 4.1.0 package, output HTML.
import fs from "node:fs";
import path from "node:path";
const [folder, lib, out] = process.argv.slice(2);
const read = file => fs.readFileSync(path.join(lib,file),"utf8");
const catalog = fs.readFileSync("src/shared/Progression.luau","utf8");
const names=["Aerie","Buoy","Brineback","Cairn"];
const colors=["#f5bb60","#ff8750","#4fe0d1","#bb9aff"];
const creatures=names.map((name,i)=>{
  const id=name.toLowerCase();
  const dir=path.join(folder,id);
  const line=catalog.split("\n").find(s=>s.includes("pet_"+name+" ="));
  const price=Number(line.match(/price = (\d+)/)[1]).toLocaleString("en-US");
  const abilities=line.match(/description = "([^"]+)"/)[1].replace(/\.$/,"").split(" / ");
  const files=fs.existsSync(dir)?fs.readdirSync(dir).filter(f=>f.toLowerCase().endsWith(".glb")).sort((a,b)=>a.length-b.length):[];
  const models=[];
  for(const f of files){
    const data=fs.readFileSync(path.join(dir,f));
    if(data.toString("ascii",0,4)!=="glTF"||data.length!==data.readUInt32LE(8))continue;
    const meta=JSON.parse(data.toString("utf8",20,20+data.readUInt32LE(12)));
    if(!meta.skins?.length||meta.images?.some(img=>img.uri)||!meta.animations?.length)continue;
    const clips=meta.animations.map(a=>a.name);
    console.log(name,f,clips);
    models.push({clips,src:"data:model/gltf-binary;base64,"+data.toString("base64")});
  }
  const hero=path.join(dir,'renders',id+'_hero.png');
  const poster=fs.existsSync(hero)?'data:image/png;base64,'+fs.readFileSync(hero).toString('base64'):'';
  return {name,price,abilities,models,poster,color:colors[i]};
});
const style=`
*{box-sizing:border-box}body{margin:0;color:#f4f4ee;background:#0d1014;font-family:Segoe UI,Arial,sans-serif;--ink:#f5bb60}main{width:min(1240px,95vw);margin:3vh auto}header,footer,nav,.price,.strip{display:flex;align-items:center;justify-content:space-between;gap:10px}header,footer{padding:16px 0}b{font:italic 900 27px Arial;letter-spacing:-1px}b i{color:#f98235}small,nav,button,.chip,footer{font:700 12px Consolas,monospace;letter-spacing:1.25px;text-transform:uppercase}small,footer{color:#a6b1ba}section{display:grid;grid-template-columns:2.1fr 1fr;border:1px solid #373e46;background:#191e24}
.stage{position:relative;min-height:490px;background:radial-gradient(ellipse at 48% 42%,#536471 0%,#283640 52%,#111820 93%);overflow:hidden}
.stage:before{content:'';position:absolute;inset:0;background:repeating-linear-gradient(90deg,#ffffff06 0 1px,transparent 1px 55px),repeating-linear-gradient(#ffffff06 0 1px,transparent 1px 55px)}
model-viewer{height:100%;width:100%;position:absolute;inset:0;--progress-bar-color:var(--ink)}
.strip{position:absolute;top:18px;left:20px;right:20px;pointer-events:none}.chip{color:var(--ink)}.clips{display:flex;flex-wrap:wrap;gap:6px;position:absolute;bottom:15px;left:18px;right:16px}
aside{padding:30px;display:flex;flex-direction:column;justify-content:center}h1{margin:8px 0 22px;font:italic 900 clamp(32px,4vw,64px)/1 Arial;letter-spacing:-2px;text-transform:uppercase}ul{padding:0;margin:10px 0 24px;list-style:none}li{border-top:1px solid #39414a;font-size:17px;font-weight:600;padding:15px 0}li em{font:13px Consolas;color:var(--ink);margin-right:16px}.price{border-left:3px solid var(--ink);background:#0e1318;padding:16px}.price strong{font:700 22px Consolas;color:var(--ink)}p{color:#aeb7c0;font-size:14px;line-height:1.5;margin-bottom:0}nav{margin-top:10px}
button{color:#e6ebef;border:1px solid #444d55;background:#151b21;padding:12px 16px;cursor:pointer}button:hover{border-color:var(--ink)}button:focus-visible{outline:2px solid white}button[aria-pressed=true]{background:var(--ink);color:#101820;border-color:var(--ink)}nav button{flex:1;font-size:16px;text-align:left;padding:20px}#message{position:absolute;inset:42% 8% auto;text-align:center;pointer-events:none;color:white}
@media(max-width:800px){section{grid-template-columns:1fr}.stage{min-height:380px}aside{padding:20px}h1{margin-bottom:10px}nav{display:grid;grid-template-columns:repeat(2,1fr)}nav button{padding:14px;font-size:13px}b{font-size:20px}header small,footer{font-size:10px}li{padding:10px 0}}
`;
fs.writeFileSync(out,`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>BLACKLINE • Breakwater companions</title>
<style>${style}</style>
<main><header><b>BLACKLINE <i>//</i></b><small>Breakwater &nbsp; / &nbsp; Companion preview</small></header>
<section><div class="stage"><img id="still" alt="" hidden style="position:absolute;width:100%;height:100%;object-fit:contain"><model-viewer id="view" camera-controls autoplay camera-orbit="28deg 76deg auto" shadow-intensity="1" exposure="1.14" interaction-prompt="none" animation-crossfade-duration="140"></model-viewer>
<div class="strip"><span class="chip" id="index"></span><small>Drag to rotate</small></div><div id="message"></div><div class="clips" id="clips"></div></div>
<aside><small>Companion &nbsp; / &nbsp; Breakwater</small><h1 id="name"></h1><small>Match skills</small><ul id="skills"></ul><div class="price"><small>Shop price</small><strong id="price"></strong></div><p>Three lives per companion each match. Level up at 30 and 90 XP.</p></aside></section>
<nav id="roster"></nav><footer><span>Local 3D review &nbsp; • &nbsp; No purchases</span><span id="status"></span></footer></main>
<script>${read("dist/model-viewer-umd.min.js").replace(/<\\\/script/gi,"<\\/script").replace(/\/\/# sourceMappingURL=.*/g,"")}
</script>
<script>
const data=${JSON.stringify(creatures).replaceAll("<","\\u003c")};
const el=id=>document.getElementById(id),v=el('view')
function button(parent,label,callback){
 const b=document.createElement('button');b.textContent=label;
 b.onclick=()=>{for(const c of parent.children)c.setAttribute('aria-pressed',String(c===b));callback()}
 parent.append(b);return b
}
v.addEventListener('load',()=>{if(v.hidden)return;el('still').hidden=true;el('message').textContent='';v.play()})
v.addEventListener('error',()=>{el('still').hidden=false;el('message').textContent='';el('status').textContent='Still render • WebGL unavailable'})
data.forEach((d,i)=>button(el('roster'),"0"+(i+1)+"   "+d.name,()=>{
 document.body.style.setProperty('--ink',d.color)
 el('index').textContent='BW / 0'+(i+1);el('name').textContent=d.name;el('price').textContent=d.price+' CR'
 el('skills').replaceChildren()
 d.abilities.forEach((a,k)=>{let li=document.createElement('li');let n=document.createElement('em');n.textContent='0'+(k+1);li.append(n,a);el('skills').append(li)})
 el('clips').replaceChildren();el('still').src=d.poster;el('still').hidden=true;v.alt=d.name+' animated model';v.hidden=!d.models.length
 el('message').textContent=d.models.length?'':'Rig pending • model not yet exported'
 let seen=new Set()
 for(const model of d.models)for(const clip of model.clips){
   if(seen.has(clip.toLowerCase()))continue
   seen.add(clip.toLowerCase())
   button(el('clips'),clip.replaceAll("_"," ").replace(/([a-z])([A-Z])/g,'$1 $2'),()=>{
     v.hidden=false;el('still').hidden=true; if(v.getAttribute('src')!==model.src){el('message').textContent='Loading rig…';v.src=model.src}
     v.animationName=clip;v.play()
   })
 }
 el('status').textContent=seen.size+' animation clips'
 el('clips').firstChild?.click()
 if(d.poster)button(el('clips'),'Render',()=>{v.pause();v.hidden=true;el('message').textContent='';el('still').hidden=false})
}))
el('roster').firstChild.click()
</script>
<!-- Google model-viewer v4.1.0
${read("LICENSE").replaceAll("-->","-- >")} -->
</html>`);
