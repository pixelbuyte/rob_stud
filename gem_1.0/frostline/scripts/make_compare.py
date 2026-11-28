"""Side-by-side QC sheets: reference panel crop (left) | Blender render (right) -> renders/compare_<shot>.png.

    blender --background --factory-startup --python-exit-code 1 --python scripts/make_compare.py
Crop boxes are pixel rects (x0, y0, x1, y1, top-left origin) in the zoomed reference captures under reference/.
"""
import os

import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
REF = os.path.join(ROOT, "reference")
REN = os.path.join(ROOT, "renders")
H = 540

PAIRS = {
    "iso": ("ref_iso_ortho.jpg", (0, 0, 625, 262), "qc_iso.png"),
    "top": ("ref_iso_ortho.jpg", (35, 292, 452, 552), "qc_top.png"),
    "interior": ("ref_room_garage_kit.jpg", (0, 0, 622, 208), "qc_interior.png"),
    "garage": ("ref_room_garage_kit.jpg", (0, 233, 622, 438), "qc_garage.png"),
    "ext": ("ref_research_ext.jpg", (5, 8, 622, 228), "qc_ext.png"),
    "eye": ("ref_research_ext.jpg", (5, 8, 622, 228), "qc_eye.png"),
    "kit": ("ref_room_garage_kit.jpg", (0, 448, 622, 600), "qc_kit.png"),
}


def load(path):
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    a = np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4)[::-1]  # top-down
    bpy.data.images.remove(img)
    return a


def resize(a, nh):
    h, w = a.shape[:2]
    nw = max(1, int(round(w * nh / h)))
    ys = np.clip((np.arange(nh) + 0.5) * h / nh - 0.5, 0, h - 1)
    xs = np.clip((np.arange(nw) + 0.5) * w / nw - 0.5, 0, w - 1)
    y0, x0 = np.floor(ys).astype(int), np.floor(xs).astype(int)
    y1, x1 = np.minimum(y0 + 1, h - 1), np.minimum(x0 + 1, w - 1)
    fy, fx = (ys - y0)[:, None, None], (xs - x0)[None, :, None]
    top = a[y0][:, x0] * (1 - fx) + a[y0][:, x1] * fx
    bot = a[y1][:, x0] * (1 - fx) + a[y1][:, x1] * fx
    return top * (1 - fy) + bot * fy


def save(a, path):
    h, w = a.shape[:2]
    img = bpy.data.images.new("cmp", w, h, alpha=True)
    img.pixels.foreach_set(np.ascontiguousarray(a[::-1], dtype=np.float32).ravel())
    img.filepath_raw = path
    img.file_format = 'PNG'
    img.save()
    bpy.data.images.remove(img)


for name, (rf, (x0, y0, x1, y1), rn) in PAIRS.items():
    rp = os.path.join(REN, rn)
    if not os.path.exists(rp):
        continue
    ref = load(os.path.join(REF, rf))[y0:y1, x0:x1]
    ren = load(rp)
    L, R = resize(ref, H), resize(ren, H)
    gap = np.ones((H, 12, 4), np.float32)
    out = np.concatenate([L, gap, R], axis=1)
    out[..., 3] = 1.0
    save(out, os.path.join(REN, f"compare_{name}.png"))
    print("COMPARE", name)
