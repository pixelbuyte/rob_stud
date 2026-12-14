// Offline orthographic renderer for the BLACKLINE title scene. Node 24, pngjs 7, gifenc 1.
const fs=require('fs'),z=require('zlib'),path=require('path'),{PNG}=require('pngjs')
const out=process.argv[2],tau=2*Math.PI,{sin,cos,max,min,round,floor}=Math
const add=(a,b)=>a.map((v,i)=>v+b[i]),sub=(a,b)=>a.map((v,i)=>v-b[i]),mul=(a,k)=>a.map(v=>v*k)
function rig(name){
 const get=file=>z.zstdDecompressSync(Buffer.from(fs.readFileSync('src/client/UI/'+file+'.luau','utf8').split(name)[1].split('"')[1],'base64'))
 const g=get('StoreGeometry'),m=get('CompanionClips')
 const verts=[],faces=[],weights=[],clips={},bones=m[0]
 let p=2,q=1
 for(let i=0;i<g.readUInt16LE();i++){
  verts.push([0,2,4].map(j=>g.readInt16LE(p+j)/2000));p+=6
  let w=[],n=m[q++];while(n--)w.push([m[q++],m[q++]]);weights.push(w)
 }
 for(;p<g.length;p+=9)faces.push([[0,2,4].map(j=>g.readUInt16LE(p+j)),Array.from(g.subarray(p+6,p+9))])
 while(q<m.length){
  let end=m.indexOf(0,q),key=m.toString('utf8',q,end),n=m[end+1]
  clips[key]={n,start:end+4};q=end+4+(n+1)*bones*14
 }
 const mid=[0,1,2].map(j=>{let a=verts.map(v=>v[j]);return (min(...a)+max(...a))/2})
 console.log(name,mid,verts.length,clips)
 return (key,t)=>{
  const {n,start}=clips[key],f=(t%1)*n
  const transform=Array.from({length:bones},(_,k)=>{
   const off=start+14*(bones*floor(f)+k)
   const [a,b,c,x,y,z,w]=Array.from({length:7},(_,j)=>{
    let h=off+j*2,l=m.readInt16LE(h)
    return (l+(m.readInt16LE(h+14*bones)-l)*(f%1))/(j<3?3000:32000)
   })
   return ([i,j,k])=>[a+i+2*((x*y-z*w)*j+(x*z+y*w)*k-(y*y+z*z)*i),b+j+2*((y*z-x*w)*k+(x*y+z*w)*i-(x*x+z*z)*j),c+k+2*((x*z-y*w)*i+(y*z+x*w)*j-(x*x+y*y)*k)]
  })
  return [verts.map((v,i)=>{
   let sum=0,xyz=[0,0,0]
   for(const [b,w] of weights[i]){sum+=w;xyz=add(xyz,mul(transform[b](sub(v,mid)),w))}
   return mul(xyz,1/sum)
  }),faces]
 }
}
const bird=rig('Aerie'),wolf=rig('Cairn')
const W=864,H=486,N=64
let img,depth
function tri([x,y,a],[u,v,b],[i,j,c],col){
 const det=(u-x)*(j-y)-(v-y)*(i-x)
 if(Math.abs(det)<.01)return
 for(let Y=max(0,floor(min(y,v,j)));Y<=min(H-1,max(y,v,j));Y++){
  for(let X=max(0,floor(min(x,u,i)));X<=min(W-1,max(x,u,i));X++){
   const l=((X-x)*(j-y)-(Y-y)*(i-x))/det,m=((Y-y)*(u-x)-(X-x)*(v-y))/det
   if(l<0||m<0||l+m>1)continue
   let d=a+l*(b-a)+m*(c-a),k=Y*W+X
   if(d<depth[k])continue
   depth[k]=d;img[k*4]=col[0];img[k*4+1]=col[1];img[k*4+2]=col[2]
  }
 }
}
const yaw=([x,y,z],a)=>[x*cos(a)+z*sin(a),y,z*cos(a)-x*sin(a)]
const roll=([x,y,z],a)=>[x*cos(a)-y*sin(a),x*sin(a)+y*cos(a),z]
function mesh([verts,faces],x,y,k,angle,d){
 const pts=verts.map(p=>{const [a,b,c]=yaw(p,angle);return [x+a*k,y-b*k+c*k*.075,d+c*k]})
 for(let [idx,color] of faces){
  let [a,b,c]=idx.map(i=>pts[i]),[i,j,l]=sub(b,a),[u,v,w]=sub(c,a)
  let h=j*w-l*v,r=l*u-i*w,s=i*v-j*u
  let f=(-h*.56-r*.73+s*.38)*Math.sign(s)/(Math.hypot(h,r,s)||1)
  tri(a,b,c,color.map((n,j)=>min(255,n*(.66+f*.49)+[21,10,5][j]*max(0,f)+[4,6,15][j])))
 }
}
function player(t){
 const face=[246,169,98],dark=[27,33,53],navy=[47,55,76],fire=[255,113,12],ink=[10,13,22]
 const breathe=sin(t*2)*2,look=-.57+.49*sin(t),turn=-.22+.12*sin(t)
 function box(center,size,color,rot=0,angle=turn,base=[0,0,0]){
  let pts=Array.from({length:8},(_,i)=>add(base,yaw(add(center,roll(size.map((s,j)=>s*((i>>j&1)-.5)),rot)),angle)))
  let faces=[]
  for(let [a,b,c,d] of [[0,1,3,2],[4,5,7,6],[0,2,6,4],[1,5,7,3],[0,1,5,4],[2,3,7,6]])faces.push([[a,b,c],color],[[a,c,d],color])
  mesh([pts,faces],564,378,1,0,450)
 }
 for(let s of [-1,1]){
  box([s*24,43,0],[37,84,40],dark,s*-.095,-.22)
  box([s*27,12,6],[41,23,54],ink,0,-.22)
  box([s*25,36,21],[31,22,7],navy,0,-.22)
  box([s*25,48,21],[32,5,8],fire,0,-.22)
  const swing=s*(.17+.09*sin(t*2+s))
  let pivot=add(yaw([s*55,144+breathe,0],turn),[0,0,0])
  for(let [y,h,w,col] of [[0,30,34,navy],[-18,7,34,fire],[-39,35,31,dark],[-65,21,28,ink],[-52,5,32,fire]]){
   box(roll([0,y,0],swing),[w,h,39],col,swing,turn,pivot)
  }
 }
 box([0,120+breathe,0],[75,82,44],dark)
 box([0,122+breathe,24],[57,46,5],navy)
 box([0,125+breathe,28],[44,18,3],ink)
 for(let i=-1;i<=1;i++)box([i*8,125+breathe,30],[4,12,2],fire,-.45)
 for(let s of [-1,1]){
  box([s*28,130+breathe,26],[9,48,6],ink,s*-.08)
  box([s*28,141+breathe,30],[10,8,3],[108,118,137])
  box([s*28,141+breathe,32],[6,4,2],ink)
  box([s*30,91,30],[20,22,8],dark)
  box([s*30,96,36],[20,9,3],navy)
  box([s*30,94,38],[4,4,2],[146,139,118])
  box([s*24,57,26],[10,4,2],[160,154,135],0,-.22)
 }
 box([0,86,0],[83,15,52],ink,0,-.22)
 box([0,86,28],[17,12,4],[133,135,152],0,-.22)
 let head=[0,199+breathe,0]
 box([0,0,0],[62,59,57],face,0,look,head)
 for(let s of [-1,1]){
  box([s*13,0,29],[6,cos(t*3+.41)>.991?2:12,2],ink,0,look,head)
  box([s*13,10,29],[16,4,2],ink,s*.13,look,head)
 }
 box([0,-14,29],[14,2,2],ink,.08,look,head)
 box([0,30,-3],[72,24,69],ink,0,look,head)
 for(let i=-2;i<=2;i++)box([i*15,29+5*cos(i),25],[19,35,17],i%2?dark:ink,-.53,look,head)
 box([0,162+breathe,0],[85,21,64],fire,-.09)
 let pos=[-32,164+breathe,-32]
 for(let i=0;i<9;i++){
  let a=Math.PI+.39*sin(3*t-i*.57)+.05
  box(add(pos,roll([6,0,0],a)),[15,15,4],i%2?fire:[221,78,7],a,0)
  pos=add(pos,roll([12,0,0],a))
 }
}
const bg=PNG.sync.read(fs.readFileSync(path.join(__dirname,'empty-hangar.png')))
const base=Buffer.alloc(W*H*4)
for(let i=0;i<W*H;i++){
 let p=4*(floor(i%W*bg.width/W)+floor(floor(i/W)*bg.height/H)*bg.width)
 bg.data.copy(base,i*4,p,p+4)
}
function paint(x,y,w,h,color,opacity=1,power=1){
 for(let i=max(0,floor(y-h));i<=min(H-1,y+h);i++)for(let j=max(0,floor(x-w));j<=min(W-1,x+w);j++){
  let k=1-((j-x)/w)**2-((i-y)/h)**2
  if(k>0)for(let c=0;c<3;c++){
   let p=(i*W+j)*4+c;img[p]+=opacity*k**power*(color[c]-img[p])
  }
 }
}
function frame(t){
 img=Buffer.from(base);depth=new Float32Array(W*H).fill(-500)
 // Orbital moon, smoke plume, ballistic lava, surf glints and moving leaves.
 const moonX=603+72*sin(t),moonY=114-20*cos(t)
 paint(moonX,moonY,58,58,[210,222,255],.45,2)
 paint(moonX,moonY,18,18,[255,245,226],.92,.08)
 for(let i=1;i<10;i++)paint(moonX+cos(i*5)*11,moonY+sin(i*3)*10,1+i%5,2+i%4,[163,156,193],.24)
 const burst=(.5+.5*cos(t-2.15))**6
 for(let i=12;i>=0;i--){
  let u=(t/tau*2+i*.0769)%1
  paint(329-43*u+7*sin(8*u),178-71*u,8+24*u,11+14*u,[55,45,81],(.45+.35*burst)*(1-u),.63)
 }
 paint(329,177,18+49*burst,16+57*burst,[255,84,14],.52+burst*.45)
 for(let i=0;i<64;i++){
  let p=(t*3/tau+i*.618)%1,amp=(.5+.5*cos(t-p*tau/3-2))**6
  let x=329+sin(i*4.33)*p*(12+amp*34),y=177-4*p*(1-p)*(10+amp*(29+i%36))+13*p*p
  paint(x,y,3+amp*2,6,[255,78,9],.71)
  paint(x,y,1.1+amp,1.6+amp,[255,235,94],1,.2)
 }
 for(let i=0;i<36;i++)paint(426+i*4.3,258+i*5%30,3+cos(i+t)*2,1.1,[207,250,255],.42+.34*sin(i+t*3))
 for(let i=0;i<3;i++){
  let a=t+i*tau/3
  paint(375+140*cos(a),315+10*sin(a),27,6,[190,255,255],.9)
 }
 for(let [x,y,k] of [[254,233,1],[835,185,1.38],[383,276,.62]]){
  for(let j=0;j<9;j++){
   const sign=j%2?1:-1,r=(14+j*1.16)*k
   let a=[x,y,-70]
   for(let i=1;i<=8;i++){
    let u=i/8,wind=sin(t*2+u+j*.13)
    let b=[x+(r*sign+6*wind)*u,y-((32+j*5)*u*(1-u)+u*(13-j*3+wind*5))*k,-60+i]
    tri(a,b,add(b,[-sign*5,6*k*(1-u)+1,0]),[11+j*3,60+j*7,49])
    tri(a,b,add(b,[-sign*3,-2,0]),[68+j*5,121+j*6,48])
    a=b
   }
  }
 }
 for(let i=0;i<18;i++){
  let p=(t/tau+i*.617)%1,x=235+p*450,y=216+85*p+14*sin(i+p*12)
  tri([x,y,-5],[x+8,y+5*sin(p*16),-5],[x+4,y+4,-5],[131,165,74])
 }
 paint(563,376,100,19,[10,8,23],.94)
 paint(720,358,98,16,[10,8,23],.94)
 let [wv,wf]=wolf('Idle',t/tau)
 wv=wv.map(p=>{
  const k=min(1,max(0,(p[1]+.43)*.96))*min(1,max(0,-p[2]+.6))
  const offset=[0,.35,-1.02]
  return add(offset,yaw(sub(p,offset),k*.39*sin(t+.8)))
 })
 mesh([wv,wf],729,232,42,2.52,150)
 mesh(bird('aerie_flight_loop',t/tau*4),406+17*sin(t),115+10*cos(4*t),54,-2.67+.25*cos(t),100)
 player(t)
 for(let y=385;y<480;y++)for(let x=463;x<841;x++){
  let j=(y*W+x)*4,k=((758-y)*W+x+round(2*sin(y*.48+t*2)))*4
  if(depth[k/4]>0)for(let i=0;i<3;i++)img[j+i]=round((img[j+i]+(img[k+i]-img[j+i])*.37*(480-y)/95)/8)*8
 }
 return img
}
function still(i){fs.writeFileSync(path.join(out,'wind'+i+'.png'),PNG.sync.write({width:W,height:H,data:frame(tau*i/N)}))}
still(0);still(8)
// Each independently decodable frame is a set of changed pixel spans against the empty hangar.
const {GIFEncoder,quantize,applyPalette}=require('gifenc')
const gif=GIFEncoder(),first=base,palette=quantize(Buffer.concat([frame(0),frame(2.5)]),256)
const pack=b=>z.zstdCompressSync(b,{params:{[z.constants.ZSTD_c_compressionLevel]:10}}).toString('base64')
const modules=[]
for(let f=0;f<N;f++){
 const b=frame(tau*f/N)
 gif.writeFrame(applyPalette(b,palette),W,H,{palette:f?undefined:palette,delay:f%4===0?70:60,repeat:0})
 let p=0,spans=Buffer.alloc(W*H*8),start=-1,last=-1
 const a=new Uint32Array(first.buffer,first.byteOffset,W*H),v=new Uint32Array(b.buffer,b.byteOffset,W*H)
 for(let i=0;i<W*H+8;i++){
  if(a[i]!==v[i]){if(start<0)start=i;last=i}
  if(start>=0&&(i-last>=6||last-start>60000)){
   spans.writeUInt32LE(start*4,p);spans.writeUInt16LE(last-start+1,p+4)
   p+=6+b.copy(spans,p+6,start*4,(last+1)*4);start=-1
  }
 }
 const encoded=pack(spans.subarray(0,p))
 const decoded=z.zstdDecompressSync(Buffer.from(encoded,'base64')),check=Buffer.from(first)
 for(let n=0;n<decoded.length;){
  const i=decoded.readUInt32LE(n),len=decoded.readUInt16LE(n+4)*4
  decoded.copy(check,i,n+6,n+6+len);n+=6+len
 }
 if(!check.equals(b))throw Error('decode mismatch '+f)
 modules.push(encoded)
}
gif.finish()
fs.writeFileSync(path.join(out,'Living-Hangar.gif'),gif.bytes())
// Archive the previous prototype separately from the active illustrated film.
const save=(id,body)=>fs.writeFileSync(path.join(out,'PrototypeFlight'+id+'.luau'),'--!strict\n-- Rendered by living.cjs\nreturn '+JSON.stringify(body).replace(/^\[/,'{').replace(/\]$/,'}')+'\n')
save('Base',pack(first))
for(let i=0;i<8;i++)save(i,modules.slice(i*8,i*8+8))
console.log('packed',modules.join('').length)
