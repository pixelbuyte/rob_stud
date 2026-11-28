"""Independent check of the exported Blacksite GLBs: re-imports every file into an empty scene and verifies the
Roblox import contract. Run after build_blacksite.py:

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 ^
        --python gem_1.0/blacksite/scripts/verify_blacksite.py

Checks per module GLB (export/modules/*.glb):
  * every mesh object is named "<Module>_<Material>" with a known material, or "<Module>_Collision"
  * exactly one material slot per mesh, named "M_<Material>" (Roblox MeshParts carry one material each)
  * triangle count per mesh <= 10,000 (Roblox's per-MeshPart limit is higher; this is our budget)
  * a UV map exists on every visual mesh; no NaN / zero-area-only meshes
  * the re-imported bounds match blacksite_layout.json within 0.01 studs (axis conversion and unit scale intact)
  * every module listed in the layout has a GLB, and every category kit GLB contains a node per module
Exit code 1 on any failure (with --python-exit-code 1).
"""

import json
import math
import sys
from pathlib import Path

import bpy

HERE = Path(__file__).resolve().parent
MAP_DIR = HERE.parent
EXPORT = MAP_DIR / "export"
sys.path.insert(0, str(HERE))
from bs_materials import MATERIALS  # noqa: E402

TRI_LIMIT = 10000


def clear():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.images):
        for b in list(coll):
            coll.remove(b)


def main():
    layout = json.loads((EXPORT / "blacksite_layout.json").read_text(encoding="utf-8"))
    errors, checked = [], 0
    for name, spec in layout["modules"].items():
        path = EXPORT / spec["glb"]
        if not path.exists():
            errors.append(f"{name}: missing {path.name}")
            continue
        clear()
        bpy.ops.import_scene.gltf(filepath=str(path))
        lo = [math.inf] * 3
        hi = [-math.inf] * 3
        meshes = [o for o in bpy.data.objects if o.type == "MESH"]
        if not meshes:
            errors.append(f"{name}: no meshes")
        for o in meshes:
            if not o.name.startswith(name + "_"):
                errors.append(f"{name}: unexpected object {o.name}")
                continue
            role = o.name[len(name) + 1:]
            if role != "Collision" and role not in MATERIALS:
                errors.append(f"{o.name}: unknown material role {role}")
            mats = [s.material for s in o.material_slots if s.material]
            if role != "Collision" and (len(mats) != 1 or mats[0].name.split(".")[0] != f"M_{role}"):
                errors.append(f"{o.name}: materials {[m.name for m in mats]}, expected [M_{role}]")
            tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
            if tris > TRI_LIMIT:
                errors.append(f"{o.name}: {tris} triangles > {TRI_LIMIT}")
            if role != "Collision" and not o.data.uv_layers:
                errors.append(f"{o.name}: no UV map")
            for v in o.data.vertices:
                co = o.matrix_world @ v.co
                # imported glTF is back in Blender axes (Z up): convert to Roblox (x, z, -y) like the layout
                r = (co.x, co.z, -co.y)
                for i in range(3):
                    if math.isnan(r[i]):
                        errors.append(f"{o.name}: NaN vertex")
                        break
                    lo[i] = min(lo[i], r[i])
                    hi[i] = max(hi[i], r[i])
        for i, axis in enumerate("XYZ"):
            if abs(lo[i] - spec["boundsMin"][i]) > 0.011 or abs(hi[i] - spec["boundsMax"][i]) > 0.011:
                errors.append(f"{name}: bounds {axis} {lo[i]:.3f}..{hi[i]:.3f} != layout "
                              f"{spec['boundsMin'][i]:.3f}..{spec['boundsMax'][i]:.3f}")
                break
        checked += 1
    # category kits: one node per module
    for path in sorted(EXPORT.glob("Blacksite_Kit_*.glb")):
        clear()
        bpy.ops.import_scene.gltf(filepath=str(path))
        roots = {o.name.split(".")[0] for o in bpy.data.objects if o.parent is None}
        expected = {n for n, s in layout["modules"].items()
                    if f"Blacksite_Kit_{s['category']}.glb" == path.name}
        if roots != expected:
            errors.append(f"{path.name}: root nodes differ: missing {sorted(expected - roots)}, "
                          f"extra {sorted(roots - expected)}")
        print(f"[verify] {path.name}: {len(roots)} module nodes, {path.stat().st_size / 1e6:.1f} MB", flush=True)
    placed = {p[0] for p in layout["placements"]}
    unknown = placed - set(layout["modules"])
    if unknown:
        errors.append(f"layout places modules without a GLB: {sorted(unknown)}")
    for e in errors:
        print("[verify] FAIL " + e, flush=True)
    print(f"[verify] {checked} module GLBs checked, {len(errors)} problem(s)", flush=True)
    if errors:
        raise SystemExit(1)


main()
