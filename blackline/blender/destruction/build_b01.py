"""Generate B-01. Run with Blender 5.2 -b --factory-startup -t 3 --python-exit-code 1 -P build_b01.py"""
from pathlib import Path
import bpy as B, numpy as np, json, math, sys
from mathutils import Vector, Matrix
from math import sin,cos,pi
A='b01_facade'
out=Path(__file__).resolve().parents[2]/'assets'/'destruction'/A
(out/'renders').mkdir(exist_ok=True,parents=True)
B.ops.object.select_all(action='SELECT'); B.ops.object.delete()
s=B.context.scene
s.render.engine='CYCLES'; s.cycles.device='CPU';s.cycles.samples=48;s.cycles.use_adaptive_sampling=True;s.cycles.adaptive_threshold=.18;s.cycles.adaptive_min_samples=4;s.cycles.max_bounces=2;s.cycles.use_denoising=True
s.render.resolution_percentage=100;s.render.resolution_x=1280;s.render.resolution_y=720
s.render.image_settings.file_format='PNG'; s.render.threads_mode='FIXED';s.render.threads=3
s.view_settings.view_transform='AgX';s.view_settings.look='AgX - Medium High Contrast'
B.context.preferences.filepaths.save_version=0
palette=['242A36','454F61','BBC1C7','AAB3BE','737D8B','FF7A1A','142337','4A728D','83AAC1','F6B34F','ECE7DB','D55C1A','353D4B','576375','141921','7B8992']
def atlas(n):
 mat=B.data.materials.new("M_B01_"+str(n));mat.use_nodes=True
 nodes=mat.node_tree.nodes;links=mat.node_tree.links
 bs=nodes.get("Principled BSDF")
 rng=np.random.default_rng(87)
 noise=rng.normal(0,.019,(n,n)).astype(np.float32)
 color=np.zeros((n,n,4),np.float32);color[:,:,3]=1
 orm=color.copy();normal=color.copy()
 normal[:,:,:3]=[.5,.5,1];normal[:,:,:2]+=noise[:,:,None]*.44
 for j,h in enumerate(palette):
  sl=np.s_[(j//4)*(n//4):(1+j//4)*(n//4),(j%4)*(n//4):(1+j%4)*(n//4),:3]
  color[sl]=(np.array(list(bytes.fromhex(h)))/255)**2.2
  orm[sl]=[1,.26 if j in [6,7,8] else .48,.03 if j in (2,3,4) else .45]
 color[:,:,:3]*=np.clip(1+noise[:,:,None]*1.65,0,1.15)
 orm[:,:,1]+=noise
 for mode,pixels in [('Base',color),('ORM',orm),('Normal',normal)]:
  name=f'{A}_{n}_{mode}'
  image=B.data.images.new(name,width=n,height=n,alpha=False)
  if mode!='Base':image.colorspace_settings.name='Non-Color'
  image.pixels.foreach_set(pixels.flatten());image.filepath_raw=str(out/(name+'.png'));image.file_format='PNG';image.save();image.pack()
  tex=nodes.new('ShaderNodeTexImage');tex.image=image;tex.location=(-720, {'Base':380,'Normal':-350,'ORM':0}[mode])
  if mode=='Base':links.new(tex.outputs[0],bs.inputs['Base Color'])
  if mode=='Normal':
   normal_node=nodes.new('ShaderNodeNormalMap');normal_node.location=(-365,-325)
   links.new(tex.outputs[0],normal_node.inputs[1]);links.new(normal_node.outputs[0],bs.inputs['Normal'])
  if mode=='ORM':
   sep=nodes.new('ShaderNodeSeparateColor');sep.location=(-370,40)
   links.new(tex.outputs[0],sep.inputs[0]);links.new(sep.outputs[1],bs.inputs['Roughness']);links.new(sep.outputs[2],bs.inputs['Metallic'])
 return mat
large,small=atlas(1024),atlas(512)
parts={};records={};pivots={};desc={}
def box(key,c,d,col,angle=0,axis="Y"):
 v,f,cols=records.setdefault(key,([],[],[]))
 k=len(v);M=Matrix.Rotation(angle,3,axis)
 for x,y,z in [(-1,-1,-1),(1,-1,-1),(1,1,-1),(-1,1,-1),(-1,-1,1),(1,-1,1),(1,1,1),(-1,1,1)]:
  v.append(Vector(c)+M@Vector((x*d[0]/2,y*d[1]/2,z*d[2]/2)))
 for face in [(0,3,2,1),(4,5,6,7),(0,1,5,4),(2,3,7,6),(3,0,4,7),(1,2,6,5)]:
  f.append(tuple(i+k for i in face));cols.append(col)
def beam(k,x,y,z,w,d,h,col,angle=0,axis='Y'):box(k,(x,y,z),(w,d,h),col,angle,axis)
def build(k):
 v,f,cols=records[k];pv=Vector(pivots.get(k,(0,0,0)))
 m=B.data.meshes.new(k);m.from_pydata([p-pv for p in v],[],f)
 uv=m.uv_layers.new(name='UVMap')
 for p,j in zip(m.polygons,cols):
  for i,(u,t) in zip(p.loop_indices,[(0,0),(1,0),(1,1),(0,1)]):
   uv.data[i].uv=((j%4+.04+.92*u)*.25,(j//4+.04+.92*t)*.25)
 m.materials.append(large if k=='Body' else small)
 obj=B.data.objects.new(k,m);s.collection.objects.link(obj);obj.location=pv
 if k.startswith(('State','Debris')):
  mod=obj.modifiers.new("Chamfer","BEVEL");mod.width=.016;mod.segments=1;mod.limit_method='ANGLE'
  B.context.view_layer.objects.active=obj;B.ops.object.modifier_apply(modifier=mod.name)
 parts[k]=obj
# Fixed skeleton, back shell and zinc fascia.
K='Body'
def frame(*a):beam(K,*a)
frame(0,9,.5,32,18,1,4);frame(0,17.74,11.1,30,.5,20.2,4)
frame(0,9,21.55,32.6,18.85,.9,1)
frame(0,9,22.07,31.9,18,.14,13)
frame(0,0,.5,24,.65,1,1)
for side in [-1,1]:
 for y in [0,9,17.6]:
  frame(side*15.51,y,10.55,.94,1,21.1,0)
  frame(side*15.97,y,10.5,.14,1.36,21,1)
 for y in [4.5,13.3]:
  for z in [5.48,15.49]:
   frame(15.44*side,y,z,.6,7.93,9.93,3)
   for rot in [-1,1]:
    frame(15.84*side,y,z,.21,12.05,.43,1,rot*.9,'X')
  frame(15.99*side,y,10.48,.5,8,.63,0)
 for x in [12.35,15.49]:
  frame(side*x,-.45,10.5,.68,.57,21,1)
  frame(side*x,-.78,10.5,.86,.16,21,0)
  frame(side*x,-.89,1,.90,.2,2,13)
  frame(side*x,-1,1.6,.91,.03,.29,5)
 for z in [3.4,10.3,17.35]:
  frame(side*13.87,0,z,2.29,.76,6.84,3)
 for z in [2,8,16]:
  frame(side*13.9,-.49,z,1.82,.24,1.65,0)
  for i in range(5): frame(side*13.9,-.66,z-.56+i*.27,1.62,.18,.1,13)
 for y in [0,17.65]:
  if side==1:
   for z in [23.21,24.28]:frame(0,y,z,31,.14,.15,5)
  if side==1:
   for x in range(-15,16,5):frame(x,y,23.18,.17,.18,2.2,5)
 for z in [23.21,24.28]:frame(side*15,8.83,z,.15,17.6,.15,5)
 for y in [4.42,8.83,13.25]:frame(side*15,y,23.18,.17,.18,2.2,5)
frame(0,0,17.25,24,.95,.5,0)
frame(0,0,20.8,24,.95,.6,0)
for x in [-8,8]:
 frame(x,0,19,7.96,.35,3,6)
 for i in range(5):
  for j in range(2):
   frame(x-3.15+1.58*i,-.19,18.26+1.48*j,1.46,.08,1.33,7+(i+j)%2)
 frame(x,-.5,17.31,7.9,.35,.11,5)
frame(0,0,19,8,.63,3,2)
# Graphic block stencil on the sign, geometry for sharp readability at glancing angles.
letters=["1110/1001/1110/1001/1110","0000/0000/1111/0000/0000","1111/1001/1001/1001/1111","0010/0110/0010/0010/0111"]
for i,letter in enumerate(letters):
 for r,row in enumerate(letter.split('/')):
  for c,bit in enumerate(row):
   if bit=='1': frame((i-1.5)*1.65+(c-1.5)*.336,-.347,19+(2-r)*.37,.34,.052,.374,0)
for i in range(3):frame(-13.94+i*.42,-.48,19.07,.25,.22,1.2,5,.38)
# Removable painted modules and four equivalent mesh states.
states=['State0_Intact','State1_Damaged','State2_Fractured','State3_Breached']
tiles=[]
for row in range(4):
 for col in range(6):
  x=4*col-10;z=4*row+3
  key=f'Debris_{1+row*6+col:02d}'
  pivots[key]=(x,0,z)
  tiles.append(dict(name=key,column=col,row=row,pivot=pivots[key],size=[3.95,.6,3.95]))
  def tile(k,color):
   frame_color=color
   beam(k,x,0,z,3.95,.6,3.95,frame_color)
   if row==1:beam(k,x,-.329,z+1.35,3.95,.065,.45,5)
  tile(key,2 if (col+row)%3 else 3)
  for i,k in enumerate(states):
   void={(2,1),(3,1),(2,2)} if i==2 else ({(c,r) for c in range(1,5) for r in range(3)} if i==3 else set())
   if (col,row) in void:continue
   tile(k,4 if i and (col,row) in {(2,1),(3,1),(2,2),(3,2)} else (2 if (col+row)%3 else 3))
   beam('Col_'+k,x,0,z,3.95,.6,3.95,1)
for i,k in enumerate(states):
 if i in (1,2):
  for side in [-1,1]:
   for j in range(4):
    beam(k,side*(2+j*.89),-.352,9.24+side*(j*.44-.72),1.18,.045,.085,0,-.45+(-1)**j*.3)
for k in records:build(k)
for name,v in [('Center',(0,0,9)),('Grip',(0,0,0))]:
 o=B.data.objects.new('S_'+name,None);s.collection.objects.link(o);o.location=v
B.context.view_layer.update()
def data(o):
 m=o.data;m.calc_loop_triangles()
 assert all(p.area>1e-9 for p in m.polygons),o.name
 q=np.array([tuple(o.matrix_world@v.co) for v in m.vertices])
 return dict(tris=len(m.loop_triangles),bboxMin=q.min(0).round(4).tolist(),bboxMax=q.max(0).round(4).tolist(),pivot=list(o.location),material=m.materials[0].name)
summary={k:data(o) for k,o in parts.items()}
print('BUDGET',summary['Body']['tris'],[summary[k]['tris'] for k in states],flush=True)
assert all(p['tris']<=3000 for p in summary.values())
manifest=dict(id=A,category="destruction",displayName="B-01 Assembly Hall",contract=1,kind='facade',parts=summary,tiles=tiles,states=states,sockets={'Grip':[0,0,0],'Center':[0,0,9]},trisTotal=sum(p['tris'] for p in summary.values()),bboxMin=np.array([p['bboxMin'] for p in summary.values()]).min(0).tolist(),bboxMax=np.array([p['bboxMax'] for p in summary.values()]).max(0).tolist(),palette=dict(primary=[43,45,49],secondary=[230,228,222],accent=[255,122,26]),skins=[],notes="Keep Body fixed. Display either one State or the 24 Debris tile objects. Collision proxies are hidden. Do not display all states together.")
(out/(A+'.rig.json')).write_text(json.dumps(manifest,indent=2))
def export(name,keys):
 B.ops.object.select_all(action='DESELECT')
 for k in keys:parts[k].select_set(True)
 B.ops.export_scene.gltf(filepath=str(out/(name+'.glb')),use_selection=True,export_format='GLB',export_yup=True,export_animations=False,export_apply=True,export_extras=False,export_cameras=False,export_lights=False)
export(A,parts)
export(A+'_assembled',['Body']+[t['name'] for t in tiles])
for k,o in parts.items():o.hide_render=o.hide_viewport=(k not in ['Body',states[0]])
B.ops.object.select_all(action='DESELECT')
B.ops.mesh.primitive_plane_add(size=500,location=(0,0,-.018));ground=B.context.object;ground.name='QC_Ground'
gm=B.data.materials.new('QC Concrete');gm.diffuse_color=(.19,.23,.29,1);ground.data.materials.append(gm)
s.world.color=(.46,.55,.73);s.world.use_nodes=True;s.world.node_tree.nodes.get('Background').inputs[0].default_value=(.57,.7,1,1)
s.world.node_tree.nodes.get('Background').inputs[1].default_value=.74
B.ops.object.light_add(type='SUN',location=(-28,-37,52))
sun=B.context.object;sun.rotation_euler=(Vector((0,8,8))-sun.location).to_track_quat('-Z','Y').to_euler();sun.data.energy=3.6;sun.data.angle=.12;sun.data.color=(1,.88,.75)
B.ops.object.camera_add();cam=s.camera=B.context.object
def camera(p,aim,size):
 cam.location=p;cam.rotation_euler=(Vector(aim)-Vector(p)).to_track_quat('-Z','Y').to_euler();cam.data.type='ORTHO';cam.data.ortho_scale=size
def render(n):
 s.render.filepath=str(out/'renders'/(n+'.png'));B.ops.render.render(write_still=True)
camera((42,-71,36),(0,8,12),66)
B.ops.wm.save_as_mainfile(filepath=str(out/(A+'.blend')))
# Verify the GLB in a separate scene with fresh data blocks.
fresh=B.data.scenes.new('ImportQC')
B.context.window.scene=fresh
for k,o in parts.items():o.name='SRC_'+k
B.ops.import_scene.gltf(filepath=str(out/(A+'.glb')))
imported={o.name:o for o in fresh.objects if o.type=='MESH'}
assert set(imported)==set(parts),list(imported)
for key,o in imported.items():
 o.data.calc_loop_triangles()
 assert len(o.data.loop_triangles)==summary[key]['tris'],key
 assert (o.matrix_world.translation-Vector(summary[key]['pivot'])).length<.001,key
 assert len([n for n in o.data.materials[0].node_tree.nodes if n.type=='TEX_IMAGE' and n.image and n.image.size[0]])>=3,key
print('Fresh import passed',len(imported),flush=True)
B.context.window.scene=s
for o in imported.values():o.name='QC_'+o.name
for k,o in parts.items():o.name=k
render('hero_wide')
parts[states[0]].hide_render=True
for target in [1,2,3]:
 parts[states[target]].hide_render=False
 if target in [1,3]:render('state'+str(target))
 parts[states[target]].hide_render=True
for i,t in enumerate(tiles):
 o=parts[t['name']];o.hide_render=False
 if i in (7,8,9,10,14,15):
  o.location.y-=3+(i%3);o.rotation_euler.x=.35
render('moved')
for t in tiles:parts[t['name']].hide_render=True
parts[states[0]].hide_render=False
camera((100,9,12),(0,9,12),48);render('side')
camera((0,9,100),(0,9,0),42);render('top')
print('All checks passed')

