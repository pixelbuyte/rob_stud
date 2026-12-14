// Illustrated cel compositor for the BLACKLINE title scene. Node 24, pngjs 7, gifenc 1.
const fs=require('fs'),z=require('zlib'),path=require('path'),{PNG}=require('pngjs')
const out=process.argv[2],tau=2*Math.PI,{sin,cos,max,min,round,floor}=Math
const add=(a,b)=>a.map((v,i)=>v+b[i]),sub=(a,b)=>a.map((v,i)=>v-b[i]),mul=(a,k)=>a.map(v=>v*k)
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
 paint(329,177,18+49*burst,16+57*burst,[255,84,14],.32+burst*.36)
 for(let i=0;i<64;i++){
  let p=(t*3/tau+i*.618)%1,amp=(.5+.5*cos(t-p*tau/3-2))**6
  let x=329+sin(i*4.33)*p*(12+amp*34),y=177-4*p*(1-p)*(10+amp*(29+i%36))+13*p*p
  for(let j=0;j<5;j++){
   const q=max(0,p-.012*j),sx=329+sin(i*4.33)*q*(12+amp*34),sy=177-4*q*(1-q)*(10+amp*(29+i%36))+13*q*q
   paint(sx,sy,2.8-j*.32,3.5,[255,82,9],.78-.13*j)
  }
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
 for(let i=0;i<24;i++){
  let p=(t/tau+i*.617)%1,x=235+p*450,y=218+82*p+22*sin(i+p*12)
  tri([x,y,-5],[x+8,y+5*sin(p*16),-5],[x+4,y+4,-5],[131,165,74])
 }
 paint(563,376,100,19,[10,8,23],.94)
 paint(720,358,98,16,[10,8,23],.94)
 return img
}
const {GIFEncoder,quantize,applyPalette}=require('gifenc')
const pack=b=>z.zstdCompressSync(b,{params:{[z.constants.ZSTD_c_compressionLevel]:10}}).toString('base64')
const save=(id,body)=>fs.writeFileSync('src/client/UI/Flight'+id+'.luau','--!strict\n-- Rendered by illustrated.cjs\nreturn '+JSON.stringify(body).replace(/^\[/,'{').replace(/\]$/,'}')+'\n')
// Sprite runs use the same format as the environment. Keep repeated poses out of the video data.
function runs(b,ref){
 const bytes=Buffer.alloc(W*H*8)
 let p=0,start=-1,last=-1
 for(let i=0;i<=W*H+6;i++){
  const changed=i<W*H&&(ref?b.readUInt32LE(i*4)!==ref.readUInt32LE(i*4):b[4*i+3]>127)
  if(changed){if(start<0)start=i;last=i}
  if(start>=0&&(i-last>=(ref?6:1)||last-start>60000)){
   bytes.writeUInt32LE(start*4,p);bytes.writeUInt16LE(last-start+1,p+4)
   p+=6+b.copy(bytes,p+6,start*4,(last+1)*4);start=-1
  }
 }
 return bytes.subarray(0,p)
}
function apply(canvas,b,shift){
 for(let p=0;p<b.length;){
  const dst=b.readUInt32LE(p)+shift,len=b.readUInt16LE(p+4)*4
  if(dst<0||dst+len>canvas.length)throw Error("offscreen")
  b.copy(canvas,dst,p+6,p+6+len);p+=6+len
 }
}
function inspect(name){
 const {width:w,height:h,data}=PNG.sync.read(fs.readFileSync(path.join(__dirname,name+'.png')))
 const cells=[]
 for(let n=0;n<9;n++){
  let l=w,r=0,t=h,b=0
  for(let y=round(floor(n/3)*h/3);y<round((floor(n/3)+1)*h/3);y++)
   for(let x=round(n%3*w/3);x<round((n%3+1)*w/3);x++){
    if(data[(y*w+x)*4+3]<120)continue
    l=min(l,x);r=max(x,r);t=min(t,y);b=max(b,y)
   }
  cells.push([l,t,r,b])
 }
 console.log(name,w,h,JSON.stringify(cells))
 return {w,h,data,cells}
}
const eagle=inspect('eagle'),hero=inspect('hero'),wolf=inspect('wolf')
if(process.argv.includes('--inspect'))process.exit()

function cel(sheet,n){
 const {w,data}=sheet
 const isBird=sheet===eagle,isWolf=sheet===wolf
 const scale=isBird?.465:isWolf?.64:.69
 const ox=isBird?[212,607,1026,212,607,1027,212,607,1027][n]:isWolf?209+n%3*418:[229,637,1048,229,637,1051,229,637,1051][n]
 const oy=isBird?[250,250,250,572,572,572,1049,1049,1049][n]:isWolf?394+418*floor(n/3):397+418*floor(n/3)
 const x0=isBird?400:isWolf?729:563,y0=isBird?140:isWolf?365:379
 const raw=Buffer.alloc(base.length)
 const L=isBird&&n===2?818:n%3*418,R=isBird&&n===1?817:L+417
 for(let y=0;y<418;y++)for(let x=L;x<=min(1253,R);x++){
  const sy=floor(n/3)*418+y,p=(sy*w+x)*4
  if(data[p+3]<(isWolf?249:145))continue
  if(isWolf&&data[p]>245&&data[p+1]>243&&data[p+2]>241)continue
  const X=round((x-ox)*scale)+x0,Y=round((sy-oy)*scale)+y0
  const j=(Y*W+X)*4
  data.copy(raw,j,p,p+3);raw[j+3]=255
  if(!isBird&&Y<y0-1&&Y>y0-100){
   const k=((y0*2-Y+1)*W+X)*4
   const strength=.31*(1-(y0-Y)/100)
   for(let c=0;c<3;c++)raw[k+c]=round(base[k+c]+(data[p+c]-base[k+c])*strength)
   raw[k+3]=255
  }
 }
 return runs(raw)
}
const poses=[eagle,wolf,hero].flatMap(s=>Array.from({length:9},(_,n)=>cel(s,n)))
function cues(f){
 const t=f*tau/N
 const wings=[0,1,2,3,4,5,6,7,8,0,1,2,2,3,4,5,6,7,8,0,1,2,3,4,5,6,7,8,0,1,2,1]
 const wolfPose=[0,0,0,0,0,1,1,2,2,3,4,4,5,5,6,5,5,5,6,6,4,3,2,7,1,8,8,8,8,8,0,0]
 const scout=[0,0,1,2,3,4,5,5,6,6,5,5,5,6,6,6,5,4,3,7,2,1,8,8,8,0,0,0,0,0,0,0]
 const shift=4*(round(34*sin(t))+W*round(15*cos(t*2)+6*cos(t*4)))
 return [wings[f%32],shift,9+wolfPose[f>>1],18+scout[f>>1]]
}
function compose(f){
 const b=frame(tau*f/N),[bird,offset,howl,salute]=cues(f)
 apply(b,poses[bird],offset);apply(b,poses[howl],0);apply(b,poses[salute],0)
 return b
}
for(const i of [0,12,24,42])fs.writeFileSync(path.join(out,'poster'+i+'.png'),PNG.sync.write({width:W,height:H,data:compose(i)}))
if(process.argv.includes('--proof'))process.exit()

const gif=GIFEncoder(),palette=quantize(Buffer.concat([compose(0),compose(24),compose(42)]),256)
const scene=[],schedule=[],hashes=[]
for(let f=0;f<N;f++){
 const b=frame(tau*f/N),data=pack(runs(b,base))
 const check=Buffer.from(base)
 apply(check,z.zstdDecompressSync(Buffer.from(data,'base64')),0)
 if(!check.equals(b))throw Error('frame '+f)
 scene.push(data);schedule.push(...cues(f))
 const rgba=compose(f)
 hashes.push(require("crypto").createHash("sha256").update(rgba).digest("hex"))
 gif.writeFrame(applyPalette(rgba,palette),W,H,{palette:f?undefined:palette,delay:f%4===0?70:60,repeat:0})
}
gif.finish()
fs.writeFileSync('tools/blackline/checks/illustrated.sha256',hashes.join('\n')+'\n')
fs.writeFileSync(path.join(out,'BLACKLINE-Dawn.gif'),gif.bytes())
save('Base',pack(base))
for(let i=0;i<8;i++)save(i,scene.slice(i*8,i*8+8))
save('Timing',schedule)
for(let i=0;i<9;i++)save('Pose'+i,poses.slice(3*i,3*i+3).map(pack))
