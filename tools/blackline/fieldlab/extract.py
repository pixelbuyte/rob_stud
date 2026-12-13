"""Bake the two Blender models into local demo meshes without uploading assets."""
import bpy, json, struct, sys
import numpy as np
from pathlib import Path
from mathutils import Vector
root=Path(__file__).resolve().parents[3]/"blackline"/"assets"
out=Path(sys.argv[-1])
for folder,asset in [('gadgets','smart_recon_goggles'),('destruction','b01_facade')]:
 bpy.ops.wm.open_mainfile(filepath=str(root/folder/asset/(asset+'.blend')),load_ui=False)
 for name in (['Body','Glow'] if folder=='gadgets' else ['Body']):
  obj=bpy.context.scene.objects[name]
  m=obj.data
  tex={}
  for i,mat in enumerate(m.materials):
   imgs=[n.image for n in mat.node_tree.nodes if n.type=="TEX_IMAGE" and n.image and n.image.colorspace_settings.name=='sRGB']
   if imgs:
    im=imgs[0]
    w,h=im.size
    raw=np.empty(w*h*4,dtype=np.float32)
    im.pixels.foreach_get(raw)
    tex[i]=(w,h,raw)
  points=[]
  for v in m.vertices:
   x,y,z=obj.matrix_world@v.co
   points.append((-x,z,y))
  center=(np.min(points,0)+np.max(points,0))/2
  result=bytearray(struct.pack("<Hfff",len(points),*center))
  for p in points:result.extend(struct.pack('<hhh',*[round(a*1000) for a in p-center]))
  for tri in m.loop_triangles:
   color=(.03,.9,.94) if name=='Glow' else (.13,.18,.24)
   if tri.material_index in tex:
    w,h,raw=tex[tri.material_index]
    uv=sum((m.uv_layers.active.data[i].uv for i in tri.loops),Vector((0,0)))/3
    ix=((int(uv.y*h)%h)*w+int(uv.x*w)%w)*4
    color=raw[ix:ix+3]
   result.extend(struct.pack("<HHHBBB",*tri.vertices,*[round(max(0,min(1,x))**.55*255) for x in color]))
  print(asset,name,len(result),center,tex.keys(),len(m.loop_triangles))
  (out/(folder+name+'.bin')).write_bytes(result)
