"""Build one HQ display per Blender process.

blender -b --factory-startup --python-exit-code 1 -P build_hq_displays.py -- mission_board
Use trophy_gallery with --trophies <assets/hq> to preview the original four .blend files.
If the local gemkit is offline, pass --common <gem_1.0/common> from a complete checkout.
"""
import argparse
import hashlib
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("asset", choices=["mission_board", "trophy_gallery"])
parser.add_argument("--common", type=Path)
parser.add_argument("--trophies", type=Path, default=HERE.parents[1] / "assets" / "hq")
parser.add_argument("--export-only", action="store_true")
args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE))
if args.common:
    sys.path.insert(0, str(args.common))
    from gemkit import core, texgen  # Preload before dst_lib adds the default checkout.

import hq_props as HQ
from hq_props import CT, L

CT.FONT.update({
    "G": [" ####", "#    ", "#    ", "# ###", "#   #", "#   #", " ### "],
    "V": ["#   #", "#   #", "#   #", "#   #", "#   #", " # # ", "  #  "],
    "W": ["#   #", "#   #", "#   #", "# # #", "# # #", "## ##", "#   #"],
    "Z": ["#####", "    #", "   # ", "  #  ", " #   ", "#    ", "#####"],
})


def route_display(mod):
    """Original standby graphic, replaceable as a single Front SurfaceGui."""
    y, x = np.mgrid[:512, :1024]
    image = np.full((512, 1024, 3), L.hexc("#061624"), dtype=np.float32)
    sea = 0.86 - ((x - 343) / 298)**2 - ((y - 258) / 211)**2
    relief = sea + .18 * np.sin(x / 38 + y / 47) + .15 * np.sin(y / 18 - x / 69)
    relief += .056 * np.cos(x / 10 + y / 14) + .02 * np.sin(y / 4 - x / 5)
    land = relief > 0
    image[land] = L.hexc("#0A455E")
    image[land & (relief % .095 < .012)] = L.hexc("#147B97")
    image[np.abs(relief) < .016] = L.hexc("#53D5EC")
    image[(x % 48 == 0) | (y % 48 == 0)] += .075
    orange, ice, white = map(L.hexc, ("#FF8228", "#53DEFF", "#D6F9FF"))
    nodes = [(115, 341), (206, 246), (334, 277), (436, 154), (569, 207)]
    for (ax, ay), (bx, by) in zip(nodes, nodes[1:]):
        dx, dy = bx - ax, by - ay
        distance = np.hypot(dx, dy)
        along = ((x - ax) * dx + (y - ay) * dy) / distance
        cross = ((y - ay) * dx - (x - ax) * dy) / distance
        image[(abs(cross) < 2.6) & (along >= 0) & (along <= distance) & (along % 19 < 13)] = white
    for i, (cx, cy) in enumerate(nodes):
        radius = np.hypot(x - cx, y - cy)
        image[radius < 19] = L.hexc("#04131C")
        image[(radius < 10) | (abs(radius - 19) < 2)] = orange if i % 2 == 0 else ice
    image[:, 684:] = L.hexc("#091E30")
    image[:, 684:687] = ice
    CT.paint_text(image, "OPS / 01", 28, 28, 6, white)
    CT.paint_text(image, "MISSIONS", 727, 40, 5, ice)
    for i, title in enumerate(("RELAY", "GETAWAY", "COURIER")):
        row = 119 + i * 121
        image[row:row + 94, 716:997] = L.hexc("#10334C")
        image[row:row + 94, 716:724] = orange if i == 0 else ice
        CT.paint_text(image, title, 749, row + 29, 5, white)
    path = mod.out / "textures" / "mission_board_standby.png"
    L.tg.save_png(image, path)
    mat = L.make_material("M_Ops_Display", None, flat=("#030B13", .44, 0))
    tree = mat.node_tree
    tex = tree.nodes.new("ShaderNodeTexImage")
    tex.image = L.load_image(path)
    tex.location = (-140, 0)
    shader = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
    tree.links.new(tex.outputs["Color"], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = 1.7
    spec = ("Screen_Ops", (0, -.464, 4.22), 0, 0, 8.0, 4.0)
    screen = CT.screen_quad(mod, spec, mat)
    mod.part_meta["Screen_Ops"]["textured"] = True
    return {"Screen_Ops": screen}


def common_base(body, glow):
    body.cbox((0, 0, .16), (10.6, 2.6, .32), "dark", .07)
    body.cbox((0, 0, .39), (10.34, 2.36, .2), "graphite", .04)
    glow.cbox((0, -1.183, .395), (7.84, .024, .04), "dark")
    for sign in (-1, 1):
        body.cbox((sign * 4.52, -1.196, .395), (1.02, .05, .09), "orange")
        body.cbox((sign * 4.55, 0, .7), (1.12, 2.08, .45), "graphite", .075)


def build_board():
    atlas = HQ.hq_atlas("mission_board", 13151, [
        ("title", (.25, 0, 1, .15), HQ.gen_tag("OPERATIONS", emblem=True, border=False)),
        ("brand", (.25, .16, .75, .25), HQ.gen_tag("BLACKLINE", border=False)),
    ])
    mod = HQ.new_module("mission_board", "Operations Board", "hq_prop", "metal", atlas, 13151)
    body = L.Geo(atlas.index())
    glow = L.Geo(atlas.index())
    common_base(body, glow)
    body.cbox((0, .14, 1.15), (8.7, 1.16, 1.34), "panel", .08)
    body.cbox((0, 0, 4.22), (9.24, .90, 4.92), "graphite", .11)
    body.cbox((0, -.451, 4.22), (8.28, .018, 4.22), "dark")
    body.cbox((0, -.66, 1.81), (8.52, .86, .36), "graphite", .06)
    body.cbox((0, -1.09, 1.81), (7.6, .02, .055), "orange")
    body.cbox((0, -.456, 1.07), (3.4, .09, .57), "dark", regions={"-y": "brand"})
    body.cbox((0, .01, 6.95), (5.9, 1, .86), "graphite", .075)
    body.cbox((0, -.493, 6.95), (5.5, .03, .68), "dark", regions={"-y": "title"})
    for sign in (-1, 1):
        body.cbox((sign * 4.63, .02, 3.70), (.74, 1.34, 5.68), "panel", .1)
        body.cbox((sign * 4.63, -.664, 4.19), (.38, .075, 3.88), "dark", .025)
        glow.cbox((sign * 4.63, -.708, 4.55), (.077, .02, 2.81), "dark")
        for z in (1.24, 6.32):
            body.cbox((sign * 4.63, .02, z), (.88, 1.48, .54), "orange", .07)
            body.cyl((sign * 4.63, -.72, z), (sign * 4.63, -.76, z), .125, 8, "dark")
            body.cyl((sign * 4.63, -.76, z), (sign * 4.63, -.788, z), .073, 6, "metal")
        for i in range(5):
            body.cbox((sign * 4.63, -.708, 2.44 + i * .124), (.27, .04, .053), "metal")
        for i in range(8):
            body.cbox((sign * (2.22 + i * .212), -.46, 1.104), (.089, .1, .61), "dark",
                      rot=L.rot_xyz(ry=.35 * sign))
        glow.cbox((sign * 3.66, -.46, 6.48), (1.18, .05, .066), "dark")
        body.cbox((sign * 3.66, 0, 6.69), (1.35, .63, .10), "orange")
    mod.add_part("Body", body)
    HQ.add_glow(mod, glow)
    screens = route_display(mod)
    mod.socket("PromptOps", (0, -4.4, CT.CHEST_Z))
    mod.socket("CameraOps", (0, -10, 4.22))
    mod.socket("Center", (0, 0, 3.69))
    boxes = [L.box((0, 0, .46), (10.6, 2.6, .92), material="Metal"),
             L.box((0, -.14, 3.8), (10.12, 1.9, 5.76), material="Metal"),
             L.box((0, .01, 7.03), (5.9, 1, .7), material="Metal")]
    return HQ.finish(mod, list(mod.objects), boxes, dict(
        kind=mod.id, size=[10.6, 2.6, 7.38], screens=screens, fullDestructionAllowed=False))


# Socket X, floor height and plaque. The centre two bays have extra headroom.
BAYS = [
    ("bronze", -3.51, 2.37, "BRONZE"),
    ("gold", -1.17, 2.93, "GOLD"),
    ("season01", 1.17, 2.93, "S01"),
    ("silver", 3.51, 2.37, "SILVER"),
]


def build_gallery():
    regions = [("title", (.25, 0, 1, .15), HQ.gen_tag("HONOURS", emblem=True, border=False)),
               ("brand", (.25, .16, .75, .25), HQ.gen_tag("BLACKLINE", border=False))]
    for i, (tier, _, _, label) in enumerate(BAYS):
        regions.append((tier, (i / 4, .28, (i + 1) / 4, .37), HQ.gen_tag(label, border=False)))
    atlas = HQ.hq_atlas("trophy_gallery", 13152, regions)
    mod = HQ.new_module("trophy_gallery", "Honours Gallery", "hq_prop", "metal", atlas, 13152)
    body = L.Geo(atlas.index())
    glow = L.Geo(atlas.index())
    common_base(body, glow)
    body.cbox((0, 0, 1.04), (9.42, 2.04, 1.08), "panel", .08)
    body.cbox((0, -1.04, 1), (3.76, .065, .61), "dark", regions={"-y": "brand"})
    body.cbox((0, .985, 3.75), (9.5, .46, 4.64), "graphite", .07)
    body.cbox((0, .84, 6.21), (4.85, .68, .72), "graphite", .065)
    body.cbox((0, .24, 6.57), (5.12, 1.99, .24), "orange", .05)
    body.cbox((0, -.04, 6.98), (5.23, 1.72, .8), "graphite", .08)
    body.cbox((0, -.92, 6.96), (4.77, .08, .63), "dark", regions={"-y": "title"})
    glow.cbox((0, -.68, 6.44), (4.39, .06, .046), "dark")
    for sign in (-1, 1):
        body.cbox((sign * 4.82, 0, 3.32), (.46, 2.02, 4.97), "graphite", .07,
                  regions={"+x": "panel", "-x": "panel"})
        body.cbox((sign * 4.82, -1.033, 3.6), (.19, .065, 4.05), "orange", .025)
        body.cbox((sign * 3.68, .14, 5.94), (2.76, 2.16, .33), "graphite", .07)
        body.cbox((sign * 3.69, -.95, 5.95), (2.32, .06, .088), "orange")
        glow.cbox((sign * 3.51, -.72, 5.76), (1.78, .06, .06), "dark")
        for i in range(6):
            body.cbox((sign * (2.74 + i * .25), -1.046, 1.01), (.12, .07, .56), "dark",
                      rot=L.rot_xyz(ry=24 * sign))
    slots = {}
    for tier, x, z, label in BAYS:
        tall = z > 2.5
        ceiling = 6.43 if tall else 5.75
        height = ceiling - z
        body.cbox((x, -.035, (1.51 + z - .2) / 2), (2.28, 2.18, z - 1.71), "graphite", .065)
        body.cbox((x, -1.145, z - .53), (1.71, .07, .48), "dark", regions={"-y": tier})
        body.cbox((x, -.035, z - .17), (2.29, 2.19, .095), "orange")
        body.cbox((x, -.035, z - .064), (2.31, 2.20, .128), "dark", .03)
        body.cbox((x, .718, z + height / 2), (2.13, .11, height - .1), "panel", .04)
        for side in (-1, 1):
            glow.cbox((x + side * .94, .65, z + height / 2), (.038, .038, height - .41), "dark")
        # Orange inset chevrons at the rear of each niche.
        for step in range(2):
            top = ceiling - .22 - .24 * step
            poly = [(x - .52, top - .41), (x, top - .13), (x + .52, top - .41),
                    (x + .52, top - .28), (x, top), (x - .52, top - .28)]
            body.prism_xz(poly, .62, .674, "orange", "orange", "orange")
        name = "Slot_" + tier
        mod.socket(name, (x, -.105, z))
        slots[name] = dict(asset="trophy_" + tier, clearance=[2.1, 1.39, round(height, 3)])
    mod.socket("PromptHonours", (0, -4.4, CT.CHEST_Z))
    mod.socket("Center", (0, 0, 3.69))
    mod.add_part("Body", body)
    HQ.add_glow(mod, glow)
    boxes = [L.box((0, 0, 1.19), (10.6, 2.6, 2.38), material="Metal"),
             L.box((0, 0, 4.24), (10.12, 2.12, 3.72), material="Metal"),
             L.box((0, 0, 6.74), (5.23, 1.9, 1.28), material="Metal")]
    return HQ.finish(mod, list(mod.objects), boxes, dict(
        kind=mod.id, size=[10.6, 2.6, 7.38], slots=slots, fullDestructionAllowed=False))


def preview_trophies(stage):
    """Load only meshes into the QC scene after the empty gallery has been exported."""
    for name, slot in stage.mod.extra["slots"].items():
        asset = slot["asset"]
        path = args.trophies / asset / (asset + ".blend")
        with bpy.data.libraries.load(str(path), link=False) as (source, target):
            target.objects = ["Plinth", "Trophy", "Accent"]
        points = []
        for obj in target.objects:
            if obj is None or obj.type != "MESH":
                raise ValueError(f"Missing trophy mesh in {path}")
            stage.coll.objects.link(obj)
            points.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
            obj.location += Vector(stage.mod.sockets[name])
        width, depth, height = slot["clearance"]
        if abs(min(p.z for p in points)) > .001 or any(
                abs(p.x) > width / 2 or abs(p.y) > depth / 2 or p.z > height for p in points):
            raise ValueError(f"{asset} does not fit {name}")
        L.log(f"checked {name} against {asset}: {max(p.z for p in points):.3f} studs")



def render(mod):
    stage = L.Stage(mod, samples=48, res=(1280, 720), threads=10)
    stage.scene.cycles.use_denoising = True
    stage.scene.cycles.adaptive_threshold = .06
    stage.scene.cycles.adaptive_min_samples = 4
    stage.scene.cycles.max_bounces = 4
    focus = (0, 0, 3.58)
    stage.world("#8497AA", .48)
    stage.floor(color="#303B4A")
    stage.light("Key", (-6, -9, 11), 3400, 6, "#FFF0D8", focus)
    stage.light("Fill", (7, -7, 6), 1900, 5, "#BBCFFF", focus)
    stage.light("Edge", (4, 3, 10), 4500, 4, "#9FDAFF", focus)
    stage.light("Warm", (-7, 2, 5), 1200, 3, "#FF8C42", focus)
    for name in mod.objects:
        stage.place(name)
    if mod.id == "trophy_gallery":
        preview_trophies(stage)
    camera = stage.label_cam("Hero", (8.4, -21, 8.3), focus, lens=53)
    stage.render(camera, "01_hero.png")
    for name, pos, target, scale in [
        ("02_front", (0, -30, 3.62), (0, 0, 3.62), 14.4),
        ("03_side", (30, 0, 3.62), (0, 0, 3.62), 14.4),
        ("04_top", (0, 0, 30), (0, 0, 0), 12.2),
    ]:
        stage.render(stage.label_cam(name, pos, target, ortho=scale), name + ".png")
    if mod.id == "mission_board":
        cam = stage.label_cam("Ops", mod.sockets["CameraOps"], mod.extra["screens"]["Screen_Ops"]["center"], lens=40)
        stage.render(cam, "05_screen.png")
    else:
        cam = stage.label_cam("Slots", (-7, -13, 8), (0, 0, 4.3), lens=35)
        stage.render(cam, "05_slots.png")
    stage.collision(mod.states[0]["collision"])
    prompt = next(p for name, p in mod.sockets.items() if name.startswith("Prompt"))
    CT.r15_proxy(stage, (*prompt[:2], 0), 180)
    cam = stage.label_cam("Clearance", (14, -13, 9), (0, -1.6, 3.1), lens=40)
    stage.render(cam, "06_clearance.png")
    stage.dispose()


def main():
    bpy.context.preferences.filepaths.save_version = 0
    mod = build_board() if args.asset == "mission_board" else build_gallery()
    mod.extra["sourceHash"] = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:16]
    # Keep the editable project portable across the two BLACKLINE checkouts.
    for image in bpy.data.images:
        if image.source == "FILE" and image.users and not image.packed_file:
            image.pack()
    glb = mod.export()
    mod.verify(glb)
    if not args.export_only:
        render(mod)


if __name__ == "__main__":
    main()
