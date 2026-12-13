"""Bake partner rigs for StoreArt and CompanionRig, without replacing the base models.

Run in the repository root with Blender 5.2 and Node with Zstandard support.
blender -b --factory-startup --disable-autoexec --python-exit-code 1 \
    --python tools/blackline/partner-export.py -- /path/to/creatures/cinematic_clips
"""
from base64 import b64encode
from pathlib import Path
from struct import pack
import subprocess
import sys

import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector


# Blender forward -Y to Roblox forward -Z. Keep the original winding.
AXES = Matrix(((-1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
PARTNERS = {"CairnDusk": "cairn", "AerieStorm": "aerie"}
UI = Path("src/client/UI")


def compress(raw):
    command = "const z = require('node:zlib'); const b = require('node:fs').readFileSync(0);" \
        "const c = z.zstdCompressSync(b,{params:{[z.constants.ZSTD_c_compressionLevel]:19}}); if (!z.zstdDecompressSync(c).equals(b)) throw Error();" \
        "process.stdout.write(c)"
    result = subprocess.run(["node", "-e", command], input=raw, stdout=subprocess.PIPE, check=True)
    return b64encode(result.stdout).decode("ascii")


def colors(obj, storm):
    mesh = obj.data
    mat = mesh.materials[0]
    img = next((node.image for node in mat.node_tree.nodes if node.type == "TEX_IMAGE"), None)
    if img:
        width, height = img.size
        assert width > 0 and height > 0, img.filepath
        pixels = np.empty(width * height * 4, dtype=np.float32)
        img.pixels.foreach_get(pixels)
    for face in mesh.loop_triangles:
        if obj.name.startswith("Ring_"):
            # Separate coloured facets keep both rings legible in an unlit viewport.
            rgb = ((34, 214, 255), (33, 144, 251), (146, 253, 255), (8, 107, 215))[min(face.vertices) // 8]
        elif obj.name == "Glow":
            rgb = (200, 136, 255)
        else:
            color = mat.diffuse_color[:3]
            if img:
                uv = sum((mesh.uv_layers.active.data[i].uv for i in face.loops), Vector((0, 0))) / 3
                k = ((int(uv.y * height) % height) * width + int(uv.x * width) % width) * 4
                color = pixels[k:k + 3]
            rgb = tuple(round(255 * min(max(float(c), 0), 1) ** (1/2.2)) for c in color)
            if img and storm:
                # Strong amber primaries and deeper shadows, retaining the white head.
                r, g, b = rgb
                if r - b > 12:
                    rgb = (min(255, round(1.24*r)), round(1.025*g), round(.78*b))
            elif img:
                r, g, b = rgb
                if g > b * 1.24:
                    rgb = (round(.83*r), min(255, round(g*1.08)), b)
                elif max(rgb) < 140:
                    rgb = (round(.79*r), round(.83*g), min(255, round(1.12*b)))
        yield face.vertices, rgb


def ring_skin(points, joint, controls):
    # Roblox Bone.Transform only represents rigid transforms. Four enclosing
    # control points reproduce the rings' changing size via blended offsets.
    basis = [Vector(v) for v in [(1, 1, 1), (1, -1, -1), (-1, 1, -1), (-1, -1, 1)]]
    center = sum(points, Vector()) / len(points)
    radius = max(sum(abs(c) for c in v - center) for v in points) + .04
    first = len(controls)
    controls.extend((joint, center + d * radius) for d in basis)
    return [[((1 + d.dot(v-center)/radius)/4, first+i) for i, d in enumerate(basis)] for v in points]


def validate_points(geometry, weights, count, controls):
    # Decode the quantized coordinates and weight bytes used by CompanionRig.bind.
    xyz = np.frombuffer(geometry, dtype="<i2").reshape((-1, 3)) / 2000
    center = (xyz.max(axis=0) + xyz.min(axis=0)) * .5
    points = np.column_stack((xyz - center, np.ones(count)))
    influences = np.zeros((count, controls))
    cursor = 0
    for row in influences:
        n = weights[cursor]
        cursor += 1
        for _ in range(n):
            row[weights[cursor]] = weights[cursor+1]
            cursor += 2
        row /= row.sum()
    assert cursor == len(weights)
    return points, center, influences


def verify_frame(scene, data, travel, points, center, influences):
    # Compare a skinned Roblox keyframe against Blender's evaluated mesh.
    count = influences.shape[1]
    packed = np.frombuffer(data, dtype="<i2", offset=len(data)-count*14).reshape((-1, 7))
    poses = []
    for x, y, z, i, j, k, w in packed:
        q = Quaternion(tuple(map(float, (w, i, j, k)))).normalized()
        pose = q.to_matrix().to_4x4()
        pose.translation = Vector(tuple(map(float, (x, y, z)))) / 3000
        poses.append(np.asarray(pose)[:3])
    blended = (influences @ np.asarray(poses).reshape((count, 12))).reshape((-1, 3, 4))
    actual = np.einsum("ijk,ik->ij", blended, points) + center
    deps = bpy.context.evaluated_depsgraph_get()
    expected = []
    for obj in scene.objects:
        if obj.type == "MESH" and obj.name != "Perch":
            ev = obj.evaluated_get(deps)
            mat = AXES @ ev.matrix_world
            expected.extend(mat @ v.co for v in ev.data.vertices)
    errors = np.linalg.norm(actual - (np.asarray(expected) - np.asarray(travel)), axis=1)
    assert errors.max() < .01, f"Unexpected skin drift {errors.max()} studs"
    return errors.max()


def bake(path, kind):
    bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False)
    scene = bpy.context.scene
    arm = next(obj for obj in scene.objects if obj.type == "ARMATURE")
    arm.animation_data.use_nla = False
    bones = list(arm.pose.bones)
    names = [b.name for b in bones]
    controls = [(index, None) for index in range(len(bones))]
    geometry, triangles, weights = bytearray(), bytearray(), bytearray()
    verts = []
    for obj in scene.objects:
        if obj.type != "MESH" or obj.name == "Perch":
            continue
        points = [AXES @ obj.matrix_world @ v.co for v in obj.data.vertices]
        if obj.name.startswith("Ring_"):
            skin = ring_skin(points, names.index(obj.vertex_groups[0].name), controls)
        else:
            skin = []
            for v in obj.data.vertices:
                w = [(g.weight, names.index(obj.vertex_groups[g.group].name))
                     for g in v.groups if g.weight > .002 and obj.vertex_groups[g.group].name in names]
                skin.append(sorted(w, reverse=True)[:4])
        for point, influences in zip(points, skin):
            geometry.extend(pack("<hhh", *(round(c*2000) for c in point)))
            assert 0 < len(influences) <= 4
            weights.append(len(influences))
            for weight, joint in influences:
                weights.extend([joint, max(1, round(weight*255))])
        for indices, rgb in colors(obj, kind == "aerie"):
            triangles.extend(pack("<HHHBBB", *(len(verts)+i for i in indices), *rgb))
        verts.extend(points)
    mesh = pack("<H", len(verts)) + geometry + triangles
    center = Vector((min(v[i] for v in verts)+max(v[i] for v in verts))/2 for i in range(3))
    # Sample the bind pose from undeformed geometry, not the saved display frame.
    base = Matrix.Translation(-center) @ AXES @ arm.matrix_world
    bind = [(base @ b.bone.matrix_local).inverted() for b in bones]
    result = bytearray([len(controls)]) + weights
    check = validate_points(geometry, weights, len(verts), len(controls))
    for action in bpy.data.actions:
        if action.name == "LungeBite":
            continue  # The jaw version below replaces the closed-mouth take.
        name = "LungeBite" if action.name == "LungeBite_Jaw" else action.name
        arm.animation_data.action = action
        arm.animation_data.action_slot = action.slots[0]
        start, end = map(int, action.frame_range)
        count = end-start
        assert 0 < count < 256
        ms = round(count * 1000 * scene.render.fps_base / scene.render.fps)
        result.extend(name.encode() + b"\0" + pack("<BH", count, ms))
        errors = []
        for frame in range(start, end+1):
            scene.frame_set(frame)
            matrices = [base @ bone.matrix @ bind[i] for i, bone in enumerate(bones)]
            root = bones[names.index("Root")]
            travel = Vector()
            if name.startswith(("Aerie_", "Cairn_")):
                # Cinematic staging controls the path. Retain the root's rotation.
                travel = base.to_3x3() @ (root.matrix.translation - root.bone.matrix_local.translation)
            for index, point in controls:
                pose = matrices[index]
                q = pose.to_quaternion()
                tr = pose.translation - travel
                if point is not None:
                    v = point - center
                    tr = (pose @ v) - (q @ v) - travel
                assert max(abs(c) for c in tr) < 10.922, (name, frame, index, tr)
                result.extend(pack("<7h", *(round(c*3000) for c in tr),
                                   *(round(c*32000) for c in (q.x, q.y, q.z, q.w))))
            if frame-start in (0, count//3, count//2, count*2//3, count-1):
                errors.append(verify_frame(scene, result, travel, *check))
        print(f"{name}: max drift {max(errors):.5f} studs over {len(errors)} samples")
    print(kind, len(verts), "vertices", len(triangles)//9, "faces", len(controls), "controls",
          len(mesh), "mesh bytes", len(result), "rig bytes")
    return mesh, result


root = Path(sys.argv[sys.argv.index("--")+1]).resolve()
products = {key: bake(root / kind / f"{kind}_cinematic_v1.blend", kind) for key, kind in PARTNERS.items()}
for i, name in enumerate(("PartnerGeometry", "PartnerClips")):
    file = UI / f"{name}.luau"
    src = "--!strict\n-- Generated by tools/blackline/partner-export.py\nreturn {\n"
    for key, pair in products.items():
        src += f'\t{key} = "{compress(pair[i])}",\n'
    src += "}\n"
    assert len(src) < 195000, "Split large ModuleScripts before deploying to Studio"
    if not file.exists() or file.read_text(encoding="utf8") != src:
        file.write_text(src, encoding="utf8", newline="\n")
    print(file, len(src))
