"""Re-import exported GLBs into an empty scene and check scale / axis / pivot / names / materials, then write
side-by-side comparison sheets (reference panel | final render) to renders/compare_<shot>.png."""
import json, os, sys
import bpy, numpy as np
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EX = os.path.join(ROOT, 'exports')

def clear():
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)
    for m in list(bpy.data.meshes): bpy.data.meshes.remove(m)

def imp(path):
    clear(); bpy.ops.import_scene.gltf(filepath=path)
    obs = [o for o in bpy.data.objects if o.type == 'MESH']
    mn = [min((o.matrix_world @ v.co)[i] for o in obs for v in o.data.vertices) for i in range(3)]
    mx = [max((o.matrix_world @ v.co)[i] for o in obs for v in o.data.vertices) for i in range(3)]
    return obs, mn, mx

report = []
ok = True
# 1) door module: opening 4 x 7.5, origin bottom-centre, +Z up after the Y-up round trip
obs, mn, mx = imp(os.path.join(EX, 'kit', 'WallBayGF_Door.glb'))
size = [round(mx[i] - mn[i], 3) for i in range(3)]
names = sorted(o.name for o in obs)
mats = {o.name: [m.name for m in o.data.materials] for o in obs}
good = abs(size[0] - 8) < 0.01 and abs(size[2] - 13) < 0.01 and abs(mn[2]) < 0.01 and abs((mn[0] + mx[0]) / 2) < 0.01
ok &= good
report.append(dict(file='kit/WallBayGF_Door.glb', size_xyz=size, min=mn, names=names, one_mat_each=all(len(v) <= 1 for v in mats.values()), pass_=good))
obs, mn, mx = imp(os.path.join(EX, 'kit', 'Door_Res.glb'))
report.append(dict(file='kit/Door_Res.glb', size_xyz=[round(mx[i] - mn[i], 3) for i in range(3)], names=sorted(o.name for o in obs)))
# 2) a building + the alley-side street group
for f in ('groups/B_A_Tenement.glb', 'groups/Street_Utilities.glb'):
    obs, mn, mx = imp(os.path.join(EX, f))
    tris = {o.name: sum(len(p.vertices) - 2 for p in o.data.polygons) for o in obs}
    one = all(len(o.data.materials) <= 1 for o in obs)
    report.append(dict(file=f, meshes=len(obs), max_tris=max(tris.values()), one_mat_each=one,
                       has_collision=any(n.endswith('_Collision') for n in tris), size_xyz=[round(mx[i] - mn[i], 1) for i in range(3)]))
    ok &= one and max(tris.values()) <= 20000
with open(os.path.join(EX, 'verify_report.json'), 'w') as fh:
    json.dump(dict(passed=bool(ok), checks=report), fh, indent=1)
print('VERIFY', 'PASS' if ok else 'FAIL'); print(json.dumps(report, indent=1)[:2500])

# 3) comparison sheets (reference panel crop from the 800x600 sheet screenshot | render)
def load(p):
    im = bpy.data.images.load(p); w, h = im.size
    a = np.array(im.pixels[:], np.float32).reshape(h, w, 4); bpy.data.images.remove(im); return a  # rows bottom-up

def resize(a, H):
    h, w = a.shape[:2]; W = int(round(w * H / h))
    ys = (np.arange(H) * h / H).astype(int); xs = (np.arange(W) * w / W).astype(int)
    return a[ys][:, xs]

sheet = load(os.path.join(ROOT, 'reference', 'sheet_full.jpg'))
SH = sheet.shape[0]
panels = {'iso': (5, 22, 399, 160), 'top': (402, 22, 796, 160), 'street': (5, 164, 399, 302),
          'interior': (402, 164, 796, 302), 'alley': (5, 306, 399, 444), 'eye': (5, 164, 399, 302)}
for shot, (x0, y0, x1, y1) in panels.items():
    rp = os.path.join(ROOT, 'renders', shot + '_r3.png')
    if not os.path.exists(rp): continue
    ref = sheet[SH - y1:SH - y0, x0:x1]
    H = 720
    A = resize(ref, H); B = resize(load(rp), H)
    gap = np.ones((H, 16, 4), np.float32) * np.array([0.08, 0.08, 0.09, 1])
    out = np.ascontiguousarray(np.concatenate([A, gap, B], 1), dtype=np.float32)
    im = bpy.data.images.new('cmp_' + shot, out.shape[1], out.shape[0], alpha=False)
    im.pixels.foreach_set(out.ravel()); im.filepath_raw = os.path.join(ROOT, 'renders', f'compare_{shot}.png')
    im.file_format = 'PNG'; im.save(); print('CMP', shot)
sys.exit(0 if ok else 1)
