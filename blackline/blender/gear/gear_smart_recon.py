"""Smart Recon Goggles. Run with Blender -b --factory-startup -t 3 --python-exit-code 1 -P <file>.
For a sparse checkout set BLACKLINE_GEAR_ROOT to the full checkout with gear_lib and gemkit.
"""
import os, sys, math
from pathlib import Path
import bpy
from mathutils import Vector
sys.dont_write_bytecode = True
root = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(Path(os.getenv("BLACKLINE_GEAR_ROOT", root)) / "blackline/blender/gear"))
import gear_lib as g
g.REPO = root
g.gk.reset_scene()
ID="smart_recon_goggles"
offset=Vector((.91,.12,0))
def point(x,y,z): return tuple(Vector((x,y,z))+offset)
def build():
    b=g.Part("Body",bevel=.009)
    l=g.Part("Glow",glow=True)
    def mirror(half): return half+[(-x,z) for x,z in reversed(half)]
    def face(pts,y,thick,color,obj=b):
        obj.poly_solid(pts,"XZ",thick/2,color,center=y)
    outer=[(.786,.272),(.949,.125),(.949,-.128),(.76,-.328),(.209,-.328),(.105,-.143)]
    glass=[(.755,.204),(.888,.096),(.888,-.096),(.728,-.248),(.245,-.248),(.139,-.075)]
    face(mirror(outer),-.617,.165,'rubber')
    face(mirror([(x*.984,z*.966) for x,z in outer]),-.708,.04,'rim')
    face(mirror(glass),-.746,.036,'glass')
    face(mirror([(.355,.325),(.246,.132),(.191,.108)]),-.73,.165,'plate')
    for sign in (-1,1):
        def side(points):return [(x*sign,z) for x,z in points]
        face(side([(.285,.242),(.397,.351),(.73,.351),(.891,.208),(.801,.173),(.694,.264),(.418,.264),(.349,.212)]),-.634,.216,'plate')
        face(side([(.309,-.317),(.421,-.189),(.667,-.189),(.899,-.085),(.785,-.263),(.71,-.328)]),-.754,.053,'plate')
        b.cbox((sign*.954,-.517,0),(.153,.394,.38),'housing')
        b.cbox((sign*1.021,-.328,.009),(.208,.491,.445),'rim')
        b.cbox((sign*1.026,-.286,.002),(.236,.398,.378),'housing')
        b.cbox((sign*1.016,.038,0),(.184,.254,.322),'plate')
        # segmented rear band with overlapping retention sleeve
        b.cbox((sign*1.002,.271,0),(.109,.312,.234),'rubber')
        b.cbox((sign*1.005,.215,0),(.136,.029,.26),'housing')
        b.cbox((sign*1.012,.044,0),(.204,.127,.188),'rubber')
        for j in range(7):
            a0=j*math.pi/14+.004
            a1=(j+1)*math.pi/14-.004
            def strap(a):return (sign*math.cos(a),.425+.343*math.sin(a),0)
            b.beam(strap(a0),strap(a1),.087,.226,"rubber" if j%3 else "housing")
        b.bevel_on=False
        def dial(x0,x1,r,c,n=20):
            b.cyl((sign*x0,-.292,0),(sign*x1,-.292,0),r,c,segs=n)
        dial(1.143,1.16,.175,'rubber')
        dial(1.16,1.177,.146,'red')
        dial(1.177,1.184,.12,'housing')
        dial(1.184,1.187,.095,'rubber')
        for x,z in [(.763,-.201),(.722,.3),(.412,.302)]:
            y=-.788 if z<0 else -.743
            b.cyl((sign*x,y,z),(sign*x,y+.01,z),.013,'steel',segs=6)
        for j in range(3):
            x=.425+.081*j
            face(side([(x,-.288),(x+.038,-.288),(x+.086,-.221),(x+.048,-.221)]),-.783,.007,'rubber')
        # connected cyan traces inlaid on the face
        for trace in [[(.312,.17),(.744,.17),(.858,.081)],[(.225,-.165),(.272,-.222),(.335,-.222),(.402,-.154),(.671,-.154),(.848,-.069)]]:
            width=.014 if trace[0][1]>0 else .006
            for (x,z),(u,v) in zip(trace,trace[1:]):
                l.beam((sign*x,-.769,z),(sign*u,-.769,v),.006,width,"light",up=(0,1,0))
        for j in range(3):
            x=.73+j*.046
            l.beam((sign*x,-.77,-.088+j*.018),(sign*(x+.021),-.77,-.043+j*.018),.009,.006,'light',up=(0,1,0))
        b.bevel_on=True
    for p in (b,l):
        p.shift(offset)
        p.pivot=Vector((0,0,0))
    return {"Body":b,"Glow":l},{"Grip":(0,0,0),"Support":point(.91,-.12,0),"Head":point(0,0,0),"FaceFront":point(0,-.5,0)}
colors={"rubber":"14171F","housing":"292D39","rim":"414554","plate":"535967","steel":"8F9CAB","red":"FE3D3B","glass":"074859","cyan":"28FFFA"}
pal={k:g.hexc('#'+v) for k,v in colors.items()}
mats={k:dict(color=k,rough=.45,metal=.42) for k in colors}
mats['glass'].update(rough=.19,metal=.67)
mats['rubber'].update(rough=.76,metal=.04)
decals=[]
for x in [-.17,-.075,.02]:
    decals.append(g.Decal([point(u,-.813,v) for u,v in [(x,.166),(x+.056,.166),(x+.152,.267),(x+.096,.267)]],[(1,-1)],"red",regions=["plate"]))
a=g.Asset(dict(id=ID,displayName="Smart Recon Goggles",kind="wearable",category="gadgets",mat_prefix="ReconGoggles",build=build,skins=[dict(tier="standard",palette=pal,glow=[18,243,245])],region_mats=mats,decals=decals,palette_keys=dict(primary="housing",secondary="plate",accent="cyan"),budget=5000,glow_strength=1.55,notes="Wearable. Align Head socket with R15 Head centre. Grip and Support are carry sockets. Fixed, no hinge."))
a.build()
a.texture()
bpy.context.view_layer.update()
a.write_rig()
bpy.ops.file.pack_all()
a.save_blend()
scene=bpy.context.scene
g.setup_cycles(scene,threads=3)
scene.cycles.max_bounces=3
scene.cycles.adaptive_threshold=.075
rc=g.gk.new_collection("QC")
floor=g.studio(scene,rc,1.35,-.364)
def render(name,direction,scale,target=(0,0,0),up=(0,0,1)):
    center=offset+Vector(target)
    cam=g.cam_look(scene,rc,name,center+Vector(direction),center,ortho=scale,up=up)
    g.do_render(scene,cam,a.out/"renders"/(name+".png"))
render("hero",(2.65,-5.7,2.09),3.14)
render("side",(5,0,0),2.24)
render("top",(0,0,5),3.41,up=(0,1,0))
floor.hide_render=True
def proxy(name,loc,dims,color):
    bpy.ops.mesh.primitive_cube_add(size=1,location=loc)
    ob=bpy.context.object
    ob.name=name
    ob.dimensions=dims
    mat=bpy.data.materials.new(name)
    mat.diffuse_color=(*g.srgb_to_lin(g.hexc(color)),1)
    ob.data.materials.append(mat)
    return ob
head=proxy("Head proxy",point(0,0,-.035),(1.84,1.0,1.0),"#EDB777")
render("worn",(3,-6,1.4),3.17)
head.hide_render=True
for n in ["Grip","Support"]:
    pos=Vector(a.sockets[n]); pos.x+=(-.69 if n=="Grip" else .69)
    proxy(n,pos,(.9,.9,.9),"#EDB777")
    proxy(n+" sleeve",pos+Vector((0,-1.75,0)),(1,2.6,1),"#343B49")
render("hands",(2,-6,5),6.0,(0,-1.09,0))
a.verify(a.export())

