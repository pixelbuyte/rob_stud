"""Independent headless check of the CROSSWIRE station kit exports (second pass, does not reuse the builder).

For every module in assets/kit/kit_manifest.json it imports <Module>.glb into an emptied scene and checks:
  * the manifest lists exactly the 16 EXPECTED_MODULES, and every role is a known kit role
  * objects are exactly "<Module>_<Role>" for the manifest roles, nothing else (no cameras / lights)
  * every object has an identity transform and a single material "M_<Role>"; the plaza roles' base colors match
    ROLE_RGB (sRGB 0-255)
  * the combined bounding box equals the manifest size (W along X, H along Z, D along Y) within 0.01, with
    min Z = 0 and centered on X / Y (bottom-center origin)
  * the triangle count equals the manifest value
  * front asymmetry (front = Blender -Y) for the modules in FRONT_EXPECT: every detail role's bbox center lies
    toward -Y of every backing role's bbox center; the bbox Y center of every role is printed for these modules
  * StoneArch keeps its opening x in [-2.5, 2.5], z in [0, 7] clear (no face reaches into it)

Run from the repo root (exit code 1 on any failure):
    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup --python-exit-code 1 --python tools/blender/verify_station_kit.py

Like the builder it never calls read_factory_settings() (that resets preferences and makes Blender uninstall
extension wheels from the shared extensions folder); it clears scene data in-process instead.
"""

import json
import math
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
KIT_DIR = REPO_ROOT / "assets" / "kit"
MANIFEST_PATH = KIT_DIR / "kit_manifest.json"
TOLERANCE = 0.01

EXPECTED_MODULES = ["WallPanel", "FloorTrim", "Railing", "PipeBank", "BridgeDeckSkin", "ShutterSkin", "SignalLamp",
                    "SubwayCarShell", "StoneArch", "StonePanel", "PavingTile", "SignalBooth", "WarningLamp",
                    "Planter", "TicketKiosk", "Awning"]
KNOWN_ROLES = {"Concrete", "Enamel", "Sign", "Metal", "Grate", "Dark", "Neon", "Glass", "Water", "Paint", "Rust",
               "Stone", "Terracotta", "Blue", "Hazard", "Foliage"}
# Base colors (sRGB 0-255) the outdoor-plaza roles must have.
ROLE_RGB = {"Stone": (226, 214, 186), "Terracotta": (186, 98, 64), "Blue": (44, 92, 168), "Hazard": (250, 186, 30),
            "Foliage": (74, 128, 64)}
# Roles the updated modules must contain (catches a silent role swap).
REQUIRED_ROLES = {"Railing": {"Blue", "Neon"}, "BridgeDeckSkin": {"Hazard", "Dark", "Grate", "Neon"}}

# (backing roles, detail roles) per module; detail must sit toward -Y of the backing.
FRONT_EXPECT = {
    "WallPanel": (["Concrete"], ["Enamel", "Sign", "Neon", "Dark"]),
    "PipeBank": (["Dark", "Metal"], ["Neon", "Rust"]),
    "SignalLamp": (["Metal"], ["Neon", "Dark"]),
    "StonePanel": (["Stone"], ["Blue", "Enamel", "Neon"]),
    "TicketKiosk": (["Blue", "Stone"], ["Glass", "Neon", "Enamel"]),
    "Awning": (["Blue", "Terracotta"], ["Neon"]),
    "SignalBooth": (["Stone"], ["Neon", "Glass"]),
}
ARCH_CLEAR_OPENING = (-2.5, 2.5, 0.0, 7.0)  # x0, x1, z0, z1


def clear_scene():
    for attr in ("objects", "meshes", "materials", "cameras", "lights", "images", "textures", "node_groups",
                 "collections", "actions"):
        datablocks = getattr(bpy.data, attr)
        for block in list(datablocks):
            datablocks.remove(block)
    bpy.context.view_layer.update()


def bbox(objs):
    lo, hi = Vector((math.inf,) * 3), Vector((-math.inf,) * 3)
    for obj in objs:
        mw = obj.matrix_world
        for v in obj.data.vertices:
            co = mw @ v.co
            for i in range(3):
                lo[i], hi[i] = min(lo[i], co[i]), max(hi[i], co[i])
    return lo, hi


def srgb_to_linear(c8):
    c = c8 / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def base_color(material):
    if not material.node_tree:
        return None
    for node in material.node_tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            return tuple(node.inputs["Base Color"].default_value)[:3]
    return None


def opening_intrusions(objs, window):
    """Faces whose (x, z) bounding box reaches into the interior of the window."""
    x0, x1, z0, z1 = window
    tol = 1e-3
    bad = []
    for o in objs:
        mw, mesh = o.matrix_world, o.data
        for poly in mesh.polygons:
            cos = [mw @ mesh.vertices[i].co for i in poly.vertices]
            xs, zs = [c.x for c in cos], [c.z for c in cos]
            if min(xs) < x1 - tol and max(xs) > x0 + tol and min(zs) < z1 - tol and max(zs) > z0 + tol:
                bad.append(f"{o.name} face {poly.index}")
    return bad


def main():
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    failures = []
    for key, want in (("unit", "stud"), ("blender_up", "+Z"), ("front", "-Y (Blender front view)"),
                      ("origin", "bottom-center")):
        if manifest.get(key) != want:
            failures.append(f"manifest {key!r} = {manifest.get(key)!r}, expected {want!r}")
    if sorted(manifest["modules"]) != sorted(EXPECTED_MODULES):
        failures.append(f"manifest modules {sorted(manifest['modules'])} != expected {sorted(EXPECTED_MODULES)}")

    print("[verify] module            measured W x H x D       origin(cx, cy, minz)        tris   front")
    front_report = []
    for name, info in manifest["modules"].items():
        clear_scene()
        bpy.ops.import_scene.gltf(filepath=str(KIT_DIR / info["file"]))
        objs = [o for o in bpy.data.objects if o.type == "MESH"]
        others = [o.name for o in bpy.data.objects if o.type != "MESH"]
        problems = []
        if others:
            problems.append(f"non-mesh objects {others}")
        unknown = set(info["roles"]) - KNOWN_ROLES
        if unknown:
            problems.append(f"unknown roles {sorted(unknown)}")
        missing_roles = REQUIRED_ROLES.get(name, set()) - set(info["roles"])
        if missing_roles:
            problems.append(f"missing required roles {sorted(missing_roles)}")
        want_names = {f"{name}_{role}" for role in info["roles"]}
        got_names = {o.name for o in objs}
        if got_names != want_names:
            problems.append(f"names {sorted(got_names)} != {sorted(want_names)}")
        for o in objs:
            if any(abs(a - b) > 1e-6 for ra, rb in zip(o.matrix_world, Matrix.Identity(4)) for a, b in zip(ra, rb)):
                problems.append(f"{o.name} transform is not identity")
            role = o.name[len(name) + 1:]
            mats = [s.material for s in o.material_slots if s.material]
            if [m.name for m in mats] != [f"M_{role}"]:
                problems.append(f"{o.name} materials {[m.name for m in mats]}")
            elif role in ROLE_RGB:
                got = base_color(mats[0])
                want = tuple(srgb_to_linear(c) for c in ROLE_RGB[role])
                if got is None or any(abs(a - b) > 0.01 for a, b in zip(got, want)):
                    problems.append(f"{o.name} base color {got} != {want}")
        lo, hi = bbox(objs)
        W, H, D = info["size"]
        size = (hi.x - lo.x, hi.z - lo.z, hi.y - lo.y)
        origin = ((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z)
        if any(abs(a - b) > TOLERANCE for a, b in zip(size, (W, H, D))):
            problems.append(f"size {size} != {(W, H, D)}")
        if any(abs(c) > TOLERANCE for c in origin):
            problems.append(f"origin not bottom-center: {origin}")
        tris = 0
        for o in objs:
            o.data.calc_loop_triangles()
            tris += len(o.data.loop_triangles)
        if tris != info["triangles"]:
            problems.append(f"triangles {tris} != manifest {info['triangles']}")
        if name == "StoneArch":
            bad = opening_intrusions(objs, ARCH_CLEAR_OPENING)
            if bad:
                problems.append(f"clear opening blocked by {bad[:5]}")

        front = "-"
        if name in FRONT_EXPECT:
            centers = {}
            for o in objs:
                olo, ohi = bbox([o])
                centers[o.name[len(name) + 1:]] = (olo.y + ohi.y) / 2
            backing, detail = FRONT_EXPECT[name]
            back_min = min(centers[r] for r in backing)
            detail_max = max(centers[r] for r in detail)
            front = "ok" if detail_max < back_min else "FAIL"
            front += " (" + ", ".join(f"{r} {centers[r]:+.2f}" for r in backing + detail) + ")"
            if detail_max >= back_min:
                problems.append(f"front asymmetry wrong: detail max y {detail_max:+.3f} >= backing min y {back_min:+.3f}")
            front_report.append((name, centers))

        dims = " x ".join(f"{v:.4g}" for v in size)
        org = ", ".join(f"{v:+.4f}" for v in origin)
        print(f"[verify] {name:<17} {dims:<24} ({org})  {tris:5d}   {front}")
        failures += [f"{name}: {p}" for p in problems]

    print("[verify] bbox center along Y per role (front = -Y):")
    for name, centers in front_report:
        print(f"[verify]   {name:<13} " + ", ".join(f"{r} {y:+.3f}" for r, y in sorted(centers.items())))

    if failures:
        for f in failures:
            print("[verify] FAIL", f)
        raise RuntimeError(f"{len(failures)} kit check(s) failed")
    print(f"[verify] all {len(manifest['modules'])} modules pass")


if __name__ == "__main__":
    main()
