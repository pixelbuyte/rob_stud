// Offline orthographic renderer for the BLACKLINE title scene. Node 24, pngjs 7, gifenc 1.
const fs=require('fs'),z=require('zlib'),path=require('path'),{PNG}=require('pngjs')
const out=process.argv[2],tau=2*Math.PI,{sin,cos,max,min,round,floor}=Math
const add=(a,b)=>a.map((v,i)=>v+b[i]),sub=(a,b)=>a.map((v,i)=>v-b[i]),mul=(a,k)=>a.map(v=>v*k)
function rig(name){
 const get=file=>z.zstdDecompressSync(Buffer.from(fs.readFileSync('src/client/UI/'+file+'.luau','utf8').split(name)[1].split('"')[1],'base64'))
 const g=get('WolfGeometry'),m=get('WolfClips')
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
const bird=rig('CairnFrost'),wolf=rig('CairnVolt')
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
const {GIFEncoder,applyPalette,quantize}=require("gifenc")
const gif=GIFEncoder()
let pal
for(let f=0;f<72;f++){
 img=Buffer.from(base);depth=new Float32Array(W*H).fill(-500)
 const clip=['Idle','cairn_run_loop','LungeBite'][floor(f/24)]
 for(let [x,actor] of [[232,bird],[630,wolf]]){
  paint(x,366,185,22,[12,15,30],.95)
  mesh(actor(clip,(f%24)/24),x,240,54,2.38+.18*sin(tau*f/72),100)
 }
 if(!f)fs.writeFileSync(path.join(out,'Wolf-Duo.png'),PNG.sync.write({width:W,height:H,data:img}))
 pal??=quantize(img,256)
 gif.writeFrame(applyPalette(img,pal),W,H,{palette:f?undefined:pal,delay:f<24?100:40,repeat:0})
}
gif.finish()
fs.writeFileSync(path.join(out,'Wolf-Duo.gif'),gif.bytes())
