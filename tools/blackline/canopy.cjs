// Illustrated cel compositor for the BLACKLINE four companion environments. Node 24, pngjs 7, gifenc 1.
const fs=require('fs'),z=require('zlib'),path=require('path'),{PNG}=require('pngjs')
const out=process.argv[2],tau=2*Math.PI,{sin,cos,max,min,round,floor}=Math
const add=(a,b)=>a.map((v,i)=>v+b[i]),sub=(a,b)=>a.map((v,i)=>v-b[i]),mul=(a,k)=>a.map(v=>v*k)
const W=800,H=450,N=48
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
function paint(x,y,w,h,color,opacity=1,power=1){
 for(let i=max(0,floor(y-h));i<=min(H-1,y+h);i++)for(let j=max(0,floor(x-w));j<=min(W-1,x+w);j++){
  let k=1-((j-x)/w)**2-((i-y)/h)**2
  if(k>0)for(let c=0;c<3;c++){
   let p=(i*W+j)*4+c;img[p]+=opacity*k**power*(color[c]-img[p])
  }
 }
}
const {GIFEncoder,quantize,applyPalette}=require('gifenc')
const pack=b=>z.zstdCompressSync(b,{params:{[z.constants.ZSTD_c_compressionLevel]:10}}).toString('base64')
const save=(id,body)=>fs.writeFileSync('src/client/UI/Breeze'+id+'.luau','--!strict\n-- Rendered by canopy.cjs\nreturn '+JSON.stringify(body).replace(/^\[/,'{').replace(/\]$/,'}')+'\n')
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
const names=['Cairn','Aerie','Buoy','Brineback']
const sheet=PNG.sync.read(fs.readFileSync(path.join(__dirname,'canopy-plates.png')))
const rgb=h=>[h>>16,h>>8&255,h&255]
function line(a,b,w,c){
 const d=sub(b,a),k=w/(Math.hypot(d[0],d[1])||1),v=[-k*d[1],k*d[0],0]
 tri(add(a,v),sub(a,v),add(b,v),c)
 tri(sub(a,v),sub(b,v),add(b,v),c)
}
const point=(p,a,r,z=1)=>add(p,[r*cos(a),r*sin(a),z])
function leaf(p,a,r,w,c,shade){
 let tip=point(p,a,r),mid=point(p,a,r*.44)
 tri(p,point(mid,a+1.45,w),tip,rgb(c))
 tri(p,point(mid,a-1.45,w),tip,rgb(shade))
}
// Accumulate rotations along each stem. Smaller tips respond later to a gust.
function branch(x,y,dir,length,theta,t,kind){
 let p=[x,y,2],a=theta
 const colors=[[0x241033,0x3a1c50,0x55286b],[0x60701a,0x93a721,0xe0ca37],[0x073e31,0x0d7044,0x469c40]][kind]
 for(let i=0;i<12;i++){
  let u=i/12,g=sin(t*2-u*2+x)+.53*sin(t*3-3*u)
  a+=.027+g*.026
  let q=add(p,[dir*cos(a)*length/12,sin(a)*length/12,1])
  line(p,q,6-5*u,rgb(kind===0?0x1b0e25:0x433220))
  if(i%2===0||i===11){
   let twig=q,angle=a+(i%4===0?.89:-.56)+.13*g
   for(let j=0;j<5;j++){
    let end=add(twig,[dir*cos(angle)*(14-4*u),sin(angle)*(14-4*u),2])
    line(twig,end,2-j*.31,rgb(colors[0]))
    for(let sign of [-1,1]){
     let d=angle+sign*(.74+.2*sin(t*3+i-j))+.19
     if(dir<0)d=Math.PI-d
     const size=(kind===2?33:kind===0?24:17)*(1-.07*j)*(1+.2*cos(i*j))
     leaf(end,d,size,size*(kind===0?.19:.34),colors[sign>0?0:1],colors[sign>0?1:2])
    }
    angle+=.11+.04*sin(t*2-j*.46)
    twig=end
   }
  }
  p=q
 }
}
function falls(x,y,w,h,t){
 for(let i=0;i<18;i++){
  const p=(t*3/tau+i*.618)%1
  const X=x+w*(i*.382%1)
  paint(X,y+p*h,1.3+i%3,4+8*p,[239,255,255],.76*sin(p*Math.PI))
  paint(X+sin(t*2+i)*6,y+h+3*sin(i+t*3),9,6,[211,255,255],.23)
 }
}
function birds(t,x,y,s){
 for(let i=0;i<5;i++){
  const p=(t/tau+i*.035)%1
  const a=[x+p*536,y+21*sin(p*tau)+i*6,30],r=s*sin(p*Math.PI)
  for(let d of [-1,1]){
   let b=add(a,[r*d,-r*(.38+.42*cos(t*6+i)),1])
   tri(a,b,add(b,[d*r,r*(.27-.86*cos(t*6+i-.9)),1]),[52,53,79])
   tri(a,add(a,[-2,2,0]),b,[52,53,79])
  }
 }
}
const original=PNG.sync.read(fs.readFileSync(path.join(__dirname,'bond-realms.png')))
function plate(n){
 const b=Buffer.alloc(W*H*4)
 for(let i=0;i<W*H;i++){
  let x=floor((n%2+(i%W+.5)/W)*sheet.width/2),y=floor(((n>>1)+(floor(i/W)+.5)/H)*sheet.height/2)
  sheet.data.copy(b,i*4,4*(y*sheet.width+x),4*(y*sheet.width+x)+4)
 }
 return b
}
function scene(n,t,base){
 img=Buffer.from(base);depth=new Float32Array(W*H).fill(-500)
 if(n===0){
  let x=round(597+49*sin(t)),y=round(74-16*cos(t))
  paint(x,y,86,86,[254,200,255],.6,2)
  for(let j=-51;j<=51;j++)for(let i=-51;i<=51;i++){
   if(i*i+j*j>51*51)continue
   const offset=((73+j)*original.width+682+i)*4
   original.data.copy(img,((y+j)*W+x+i)*4,offset,offset+4)
  }
  for(let [u,v] of [[118,219],[69,324],[723,283]])paint(u,v,33,40,[253,168,255],.35+.32*cos(t*2+u))
  branch(50,58,1,219,-.34,t,0);branch(69,0,1,155,-.08,t+.6,0);branch(761,112,-1,76,.05,t,0)
  for(let i=0;i<66;i++){
   let a=(i*.618+t/tau)%1
   paint((i*147+44*sin(t+i)+90)%800,410*a,2+i%3,2+i%3,[255,247,255],.88*sin(a*Math.PI))
  }
 }else if(n===1){
  falls(501,156,20,77,t);falls(619,125,11,66,t+.5)
  birds(t,118,112,7)
  branch(-8,7,1,252,-.17,t,1);branch(808,14,-1,121,.17,t,1)
  for(let i=0;i<14;i++){
   const p=(t/tau+i*.619)%1
   leaf([96+499*p,25+303*p+22*sin(t*3+i),90],t*3+i,13,4,0xb3cb19,0x718d16)
  }
 }else if(n===2){
  const a=.24*sin(t),p=[307,46,10],q=point(p,Math.PI/2+a,90+14*cos(t*2))
  for(let i of [-6,0,6])line(add(p,[i,0,0]),add(q,[i,0,0]),1,[44,29,49])
  line(add(q,[0,-12,1]),add(q,[0,13,1]),12,[41,33,43])
  for(let i=-1;i<=1;i++)line(add(q,[-10,i*8+4,3]),add(q,[10,i*8-5,3]),2.2,[246,159,33])
  for(let i=0;i<12;i++)line(point(add(q,[0,20,4]),-1.6+i*.4,7),point(add(q,[0,20,4]),-1.2+i*.4,7),2.2,[32,27,43])
  birds(t,120,145,5)
  for(let x of [77,234,572,748]){
   const flash=.55+.42*sin(t*3+x)
   paint(x,300,29,19,[255,139,19],flash)
   paint(x,357,9,44,[255,161,51],flash*.58)
  }
  paint(520,179,13,13,[255,65,19],max(0,sin(t*4))**4)
 }else{
  branch(79,32,1,238,-.28,t,2);branch(775,36,-1,137,-.23,t,2)
  for(let i=0;i<3;i++){
   let p=[118+i*41,1,33]
   for(let j=0;j<16;j++){
    let q=point(p,1.55+.27*sin(t*2-j*.19+i),13-i*2)
    line(p,q,1.8,[22,66,30])
    if(j%2===0)leaf(q,j%4===0?.85:2.3,14,4,0x317b24,0x799b26)
    p=q
   }
  }
  for(let [x,y,w,h] of [[245,79,35,77],[278,175,30,96],[583,135,24,132],[557,143,11,129],[429,232,15,39],[615,41,22,68]])falls(x,y,w,h,t+x*.1)
  for(let i=0;i<28;i++)paint(121+i*83%592+14*sin(t+i),178+99*cos(i+t),5,5,[209,255,112],.55+.44*sin(i+t*3))
 }
 if(n>=2)for(let i=0;i<47;i++){
  const x=(n===2?251:178)+(n===2?220:434)*(i*.618%1)+8*cos(t+i)
  paint(x,(n===2?269:278)+i%(n===2?30:44),6+5*sin(t*3+i),2,[255,252,215],.45+.42*cos(t*2+i))
 }
 return img
}
const all=[],hashes=[]
for(let n=0;n<4;n++){
 const base=plate(n),frames=[],key=names[n]
 save(key+'Base',pack(base))
 let gif=GIFEncoder(),pal
 for(let f=0;f<N;f++){
  const b=scene(n,tau*f/N,base)
  const data=pack(runs(b,base))
  const check=Buffer.from(base)
  apply(check,z.zstdDecompressSync(Buffer.from(data,'base64')),0)
  if(!b.equals(check))throw Error(key+f)
  hashes.push(require('crypto').createHash('sha256').update(b).digest('hex'))
  frames.push(data)
  if(!all[f])all[f]=Buffer.alloc(W*H*4)
  for(let y=0;y<H/2;y++)for(let x=0;x<W/2;x++){
   const k=(2*y*W+2*x)*4,j=((y+(n>>1)*H/2)*W+x+(n%2)*W/2)*4
   for(let c=0;c<4;c++)all[f][j+c]=(b[k+c]+b[k+c+4]+b[k+c+4*W]+b[k+c+4*W+4])>>2
  }
  pal??=quantize(b,256)
  gif.writeFrame(applyPalette(b,pal),W,H,{palette:f?undefined:pal,delay:f%3===0?90:80,repeat:0})
 }
 gif.finish();fs.writeFileSync(path.join(out,key+'-Wind.gif'),gif.bytes())
 for(let i=0;i<6;i++)save(key+i,frames.slice(i*8,i*8+8))
 console.log(key,frames.join('').length)
}
const gif=GIFEncoder(),pal=quantize(Buffer.concat([all[0],all[12]]),256)
all.forEach((b,f)=>gif.writeFrame(applyPalette(b,pal),W,H,{palette:f?undefined:pal,delay:f%3===0?90:80,repeat:0}))
gif.finish()
fs.writeFileSync(path.join(out,'Four-Winds.gif'),gif.bytes())
fs.writeFileSync('tools/blackline/checks/canopy.sha256',hashes.join('\n')+'\n')
for(let i of [0,12,27])fs.writeFileSync(path.join(out,'Canopy'+i+'.png'),PNG.sync.write({width:W,height:H,data:all[i]}))
