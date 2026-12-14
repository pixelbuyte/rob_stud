// node motion.cjs output-directory (pngjs 7, gifenc 1)
const {PNG}=require("pngjs"),{GIFEncoder,quantize,applyPalette}=require("gifenc")
const fs=require("fs"),path=require("path")
const W=864,H=486,tau=Math.PI*2
for(const name of ["island-hangar","bond-realms"]){
 const src=PNG.sync.read(fs.readFileSync(path.join(__dirname,name+".png")))
 const base=Buffer.alloc(W*H*4),gif=GIFEncoder()
 for(let i=0;i<W*H;i++){
  const x=i%W,y=Math.floor(i/W)
  for(let c=0;c<4;c++){
   let v=0
   for(let dx of [.25,.75])for(let dy of [.25,.75]){
    v+=src.data[4*(Math.floor((x+dx)*src.width/W)+src.width*Math.floor((y+dy)*src.height/H))+c]
   }
   base[4*i+c]=Math.round(v/4)
  }
 }
 let palette
 for(let f=0;f<64;f++){
  const data=Buffer.from(base),t=f/64
  function light(x,y,rx,ry,rgb,a){
   x*=W;y*=H
   for(let v=Math.max(0,Math.floor(y-ry));v<=Math.min(H-1,y+ry);v++)
    for(let u=Math.max(0,Math.floor(x-rx));u<=Math.min(W-1,x+rx);u++){
     let k=1-((u-x)/rx)**2-((v-y)/ry)**2
     if(k>0)for(let c=0;c<3;c++){
      const i=(v*W+u)*4+c
      data[i]=Math.min(255,data[i]+rgb[c]*k*k*a)
     }
    }
  }
  let cyan=[54,214,255],gold=[255,128,35],violet=[180,100,255]
  const lobby=name==="island-hangar"
  if(lobby){
   for(let j=0;j<3;j++)for(let i=0;i<28;i++){
    let a=tau*(t+j/3-i/490),x=.435+.161*Math.cos(a),y=.648+.019*Math.sin(a)
    light(x,y,7,3,cyan,.74*(1-i/28))
    if(i===0){light(x,y,46,13,cyan,.75);light(x,y+.067,11,48,cyan,.16)}
   }
   light(.379,.365,47,33,gold,.36+.21*Math.sin(tau*3*t))
   light(.825,.329,18,11,violet,.43+.34*Math.sin(tau*2*t))
  }
  for(let j=0;j<(lobby?1:4);j++){
   const rgb=lobby?gold:[violet,cyan,gold,[68,255,180]][j]
   for(let i=1;i<=55;i++){
    let p=(t*(i%2+1)+i*.618)%1,alpha=Math.sin(p*Math.PI),x=(i*.763)%1+.05*Math.sin(tau*p+i),y=.98-p*.9
    if(lobby){x=.379+(x-.5)*.055-p*.026;y=.366-p*.16}
    else{if(j===0)y=1-y;x=(x+j%2)/2;y=(y+(j>>1))/2}
    light(x,y,7,7,rgb,alpha*.33)
    light(x,y,1.5+i%3,2+i%3,rgb,alpha*1.6)
   }
  }
  palette??=quantize(data,256)
  gif.writeFrame(applyPalette(data,palette),W,H,{palette:f===0?palette:undefined,delay:f%4===0?70:60,repeat:0})
  if(f===16)fs.writeFileSync(path.join(process.argv[2],name+"-still.png"),PNG.sync.write({width:W,height:H,data}))
 }
 gif.finish()
 fs.writeFileSync(path.join(process.argv[2],name+".gif"),gif.bytes())
 console.log(name,gif.bytes().length)
}