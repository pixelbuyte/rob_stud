"""Build one BLACKLINE HQ station per run, Blender 5.2.

blender -b --factory-startup --python-exit-code 1 -P build_stations.py -- training_gate
Use --common <gem_1.0/common> when the local gemkit is offline.
"""
import argparse
import hashlib
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE))
parser = argparse.ArgumentParser()
parser.add_argument("station", choices=["training_gate", "inspection_bay", "craft_station", "ember_showcase"])
parser.add_argument("--common", type=Path)
parser.add_argument("--export-only", action="store_true")
args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
if args.common:
    sys.path.insert(0, str(args.common))
    from gemkit import core, texgen

import hq_props as HQ
from hq_props import CT, L

CT.FONT.update({
    "F": ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#    "],
    "G": [" ####", "#    ", "#    ", "# ###", "#   #", "#   #", " ### "],
    "V": ["#   #", "#   #", "#   #", "#   #", "#   #", " # # ", "  #  "],
    "W": ["#   #", "#   #", "#   #", "# # #", "# # #", "## ##", "#   #"],
})


def station(display, title, sub, seed, extra=()):
    regions = [
        ("title", (0, .37, 1, .5), HQ.gen_tag(title, emblem=True, border=False)),
        ("sub", (.50, .13, .69 if sub == "01" else 1, .25), HQ.gen_tag(sub, border=False)),
        ("brand", (.50, 0, 1, .12), HQ.gen_tag("BLACKLINE", border=False)),
        *extra,
    ]
    atlas = HQ.hq_atlas(args.station, seed, regions)
    mod = HQ.new_module(args.station, display, "hq_prop", "metal", atlas, seed)
    return mod, L.Geo(atlas.index()), L.Geo(atlas.index())


def finish(mod, body, glow, boxes, **details):
    mod.add_part("Body", body)
    HQ.add_glow(mod, glow)
    bpy.context.view_layer.update()
    bounds = [L.world_bounds(obj) for obj in mod.objects.values()]
    lower = Vector([min(lo[i] for lo, hi in bounds) for i in range(3)])
    upper = Vector([max(hi[i] for lo, hi in bounds) for i in range(3)])
    if abs(lower.z) > .001:
        raise ValueError("Base must rest at floor level")
    mod.socket("Center", (0, 0, upper.z / 2))
    return HQ.finish(mod, list(mod.objects), boxes, dict(
        kind=mod.id, size=L.r4(upper - lower), fullDestructionAllowed=False, **details))


def plate(geo, location, width, height, text):
    geo.cbox(location, (width, .044, height), "dark", regions={"-y": text})


def metal_box(center, size):
    return L.box(center, size, material="Metal")


def training_gate():
    mod, body, glow = station("Training Entrance", "TRAINING RANGE", "01", 13210)
    boxes = []
    # Two armoured piers frame an open passage. No threshold at foot height.
    for sign in (-1, 1):
        x = 4.90 * sign
        body.cbox((x, 0, .26), (2.16, 2.94, .52), "dark", .09)
        body.cbox((x, 0, 4.35), (1.74, 2.12, 7.9), "panel", .12)
        body.cbox((x, 0, 1.47), (2, 2.52, 2.16), "graphite", .11)
        body.cbox((x, 0, 2.48), (2.02, 2.56, .21), "orange", .04)
        body.cbox((x, -.03, 7.78), (2.01, 2.42, 1.5), "orange", .11)
        for z in (.82, 1.1, 1.38, 1.66, 1.94):
            body.cbox((x, -1.27, z), (1.35, .09, .14), "dark", rot=L.rot_xyz(ry=sign * 9))
        body.cbox((x, -1.09, 4.95), (1.46, .18, 4.35), "dark", .054)
        body.cbox((x + sign * .51, -1.196, 4.91), (.13, .074, 3.94), "orange")
        glow.cbox((x - sign * .54, -1.195, 4.92), (.082, .07, 3.92), "dark")
        glow.cbox((sign * 4.011, -.73, 4.83), (.05, .21, 4.17), "dark")
        plate(body, (x, -1.251, 7.8), 1.48, .96, "sub")
        for level in range(3):
            z = 3.21 + level * .56
            points = [(x - .38, z), (x, z + .19), (x + .38, z),
                      (x + .38, z + .21), (x, z + .40), (x - .38, z + .21)]
            body.prism_xz(points, -1.24, -1.175, "orange", "orange", "orange")
        for z in (5.35, 5.65, 5.95, 6.25):
            body.cbox((x, -1.195, z), (.59, .07, .103), "metal")
        # Knee braces are above the 7-stud clearance line.
        corner = [(3.99, 7.07), (3.99, 8.39), (2.62, 8.39)]
        if sign < 0:
            corner = [(-px, pz) for px, pz in reversed(corner)]
        body.prism_xz(corner, -.88, .88, "graphite", "graphite", "dark")
        boxes.append(metal_box((x, 0, 4.32), (2.16, 2.94, 8.64)))
    body.cbox((0, 0, 8.85), (11.50, 2.24, 1.37), "graphite", .11)
    body.cbox((0, 0, 9.53), (11.13, 1.94, .19), "orange", .043)
    body.cbox((0, -.25, 8.81), (8.12, 2.22, 1.79), "dark", .10)
    plate(body, (0, -1.374, 8.88), 7.65, 1.23, "title")
    body.cbox((0, -1.37, 8.13), (7.72, .07, .09), "orange")
    for x in (-4.86, 4.86):
        for offset in (-.39, 0, .39):
            body.cbox((x + offset, -1.14, 8.94), (.2, .1, .65), "orange", rot=L.rot_xyz(ry=24))
    for x in (-1.6, 0, 1.6):
        glow.cbox((x, -.76, 7.895), (1.36, .38, .05), "dark")
    boxes.append(metal_box((0, 0, 8.3625), (7.64, 2.8, 2.685)))
    mod.socket("PromptTraining", (0, -4.5, CT.CHEST_Z))
    mod.socket("Entry", (0, -1.55, 0))
    mod.socket("Exit", (0, 1.55, 0))
    return finish(mod, body, glow, boxes, clearOpening=[7.64, 7.02])


def inspection_bay():
    mod, body, glow = station("Operator Inspection Bay", "OPERATOR", "PREVIEW", 13211)
    boxes = [metal_box((0, 0, .23), (5.4, 5.4, .46))]
    for z0, z1, r0, r1, surface in [
        (0, .24, 3.59, 3.59, "dark"), (.24, .34, 3.59, 3.46, "graphite"),
        (.34, .38, 3.46, 3.46, "orange"), (.38, .46, 3.46, 3.31, "graphite"),
    ]:
        body.cyl((0, 0, z0), (0, 0, z1), r0, 32, surface, r1=r1)
    # Segmented light ring with a dark radial notch at every eighth turn.
    for i in range(32):
        angle = math.tau * i / 32
        pos = (3.05 * math.sin(angle), -3.05 * math.cos(angle), .474)
        dest = body if i % 4 == 0 else glow
        dest.cbox(pos, (.54, .084, .028), "orange", rot=L.rot_xyz(rz=360 * i / 32))
    pivot = (0, 0, .46)
    disk = L.Geo(mod.atlas.index())
    disk.cyl(pivot, (0, 0, .55), 2.84, 32, "dark", r1=2.79)
    disk.cyl((0, 0, .55), (0, 0, .568), 2.54, 32, "panel")
    for sign in (-1, 1):
        for step in range(3):
            disk.cbox((sign * (1.81 + step * .19), 0, .581), (.092, .60, .026), "orange",
                      rot=L.rot_xyz(rz=-24))
    disk.cbox((0, -2.01, .578), (2.18, .53, .018), "dark", regions={"+z": "brand"})
    mod.add_part("Turntable", disk, pivot=pivot, role="moving", attach="Turntable")
    # Rear pylons leave the front and sides open for a full-length preview.
    for sign in (-1, 1):
        x = sign * 3.17
        body.cbox((x, 2.18, .33), (1.19, 1.68, .66), "dark", .10)
        body.cbox((x, 1.86, 3.58), (.92, 1.14, 6.22), "graphite", .09)
        body.cbox((x, 1.27, 3.72), (.59, .16, 5.11), "dark", .05)
        glow.cbox((x, 1.177, 3.86), (.18, .052, 4.35), "dark")
        body.cbox((x + sign * .46, 1.86, 3.7), (.075, .76, 5.21), "orange")
        for z in (.9, 6.41):
            body.cbox((x, 1.86, z), (1.02, 1.3, .39), "orange", .063)
        body.cbox((sign * 2.77, 1.86, 6.98), (1.98, 1.05, .68), "graphite", .08,
                  rot=L.rot_xyz(ry=sign * 39))
        boxes.append(metal_box((x, 1.86, 3.37), (1.1, 1.56, 6.74)))
    body.cbox((0, 1.86, 7.58), (4.82, 1.36, .96), "graphite", .088)
    plate(body, (0, 1.166, 7.58), 4.42, .68, "title")
    glow.cbox((0, 1.47, 7.07), (3.91, .38, .08), "dark")
    # Foot-scale illuminated centre mark on the back wall.
    body.cbox((0, 2.39, 3.91), (5.55, .34, 6.48), "panel", .055)
    for sign in (-1, 1):
        body.cbox((sign * 2.34, 2.21, 3.73), (.044, .046, 5.54), "metal")
        for level in range(12):
            width = .35 if level % 3 == 0 else .18
            body.cbox((sign * (2.34 - width / 2), 2.19, 1.12 + .469 * level),
                      (width, .04, .038), "orange")
    plate(body, (0, 2.189, 6.57), 2.48, .54, "sub")
    boxes.extend([metal_box((0, 2.39, 3.72), (5.55, .34, 6.86)),
                  metal_box((0, 1.86, 7.58), (4.82, 1.36, .96))])
    mod.socket("AvatarFeet", (0, 0, .568))
    mod.socket("CameraInspect", (0, -11, 3.55))
    mod.socket("PromptInspect", (0, -5.3, CT.CHEST_Z))
    return finish(mod, body, glow, boxes, turntable=dict(
        part="Turntable", pivot=list(pivot), axis=[0, 0, 1], socket="AvatarFeet", travelDegrees=360))



def craft_screen():
    """Standby at the work surface, with a separate screen for live recipes."""
    image = np.full((512, 1024, 3), L.hexc("#041822"), dtype=np.float32)
    cyan, ice, orange = map(L.hexc, ["#2DD5FF", "#DCF8FF", "#FF8C2D"])
    image[::32, :512] += .074
    image[:, :512:32] += .074
    image[:, 509:515] = cyan
    CT.paint_text(image, "CRAFT", 42, 33, 8, ice)
    for i, title in enumerate(("METAL", "CLOTH", "DYE")):
        row = 52 + i * 111
        CT.paint_text(image, title, 562, row, 6, ice)
        for j in range(10):
            color = cyan if j < (8, 4, 6)[i] else L.hexc("#104457")
            image[row + 53:row + 75, 562 + 41 * j:599 + 41 * j] = color
    image[402:480, 560:963] = orange
    CT.paint_text(image, "RECIPES", 620, 415, 7, L.hexc("#082339"))
    # A wireframe textile patch with an orange BLACKLINE chevron.
    for radius in (163, 153):
        diamond = [(250, 284 - radius), (250 + radius, 284), (250, 284 + radius), (250 - radius, 284)]
        image[CT.poly_mask(512, 1024, diamond)] = cyan if radius == 163 else L.hexc("#0A334B")
    outer, inner, bars = CT.emblem_pts(250, 284, 110)
    image[CT.poly_mask(512, 1024, outer) & ~CT.poly_mask(512, 1024, inner)] = orange
    for bar in bars:
        image[CT.poly_mask(512, 1024, bar)] = orange
    return image


def display_surface(mod, spec, pixels):
    path = mod.out / "textures" / (mod.id + "_standby.png")
    L.tg.save_png(pixels, path)
    material = L.make_material("M_" + spec[0], None, flat=("#030914", .48, 0))
    tree = material.node_tree
    texture = tree.nodes.new("ShaderNodeTexImage")
    texture.image = L.load_image(path)
    texture.location = (-155, 0)
    shader = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
    tree.links.new(texture.outputs["Color"], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = 1.4
    info = CT.screen_quad(mod, spec, material)
    mod.part_meta[spec[0]]["textured"] = True
    return {spec[0]: info}


def craft_station():
    mod, body, glow = station("Crafting Workshop", "WORKSHOP", "MATERIALS", 13212)
    boxes = []
    # Twin drawer banks, one recessed footwell and a full-width worktop.
    for sign in (-1, 1):
        x = sign * 3.21
        body.cbox((x, 0, .17), (2.05, 3.12, .34), "dark", .06)
        body.cbox((x, 0, 1.63), (2.25, 3.31, 2.68), "graphite", .08,
                  regions={"+x": "side_emblem", "-x": "side_emblem"})
        for i in range(3):
            z = .81 + .83 * i
            body.cbox((x, -1.68, z), (2.00, .11, .76), "panel", .04)
            body.cbox((x, -1.77, z + .14), (1.24, .10, .17), "dark")
            body.cbox((x, -1.83, z + .17), (.99, .05, .055), "metal")
            body.cbox((x - .72, -1.75, z - .18), (.31, .05, .095), "orange")
        boxes.append(metal_box((x, -.09, 1.5), (2.25, 3.51, 3)))
    body.cbox((0, 1.38, 1.89), (4.21, .34, 2.18), "panel")
    body.cbox((0, 0, 3.16), (9.22, 3.83, .46), "graphite", .083)
    body.cbox((0, -1.928, 3.13), (8.95, .06, .12), "orange")
    glow.cbox((0, -1.72, 2.91), (3.98, .09, .06), "dark")
    body.cbox((0, -.52, 3.411), (4.36, 2.51, .042), "dark", regions={"+z": "panel"})
    for x in (-1.93, 1.93):
        for y in (-1.51, .48):
            body.cbox((x, y, 3.443), (.38, .046, .022), "orange")
    body.cbox((0, 1.59, 4.96), (8.74, .44, 3.39), "panel", .07)
    body.cbox((0, 1.18, 6.68), (8.99, 1.47, .4), "graphite", .072)
    body.cbox((0, .428, 6.65), (8.77, .05, .077), "orange")
    glow.cbox((0, .72, 6.45), (7.82, .18, .07), "dark")
    body.cbox((0, .95, 6.99), (4.51, 1.24, .78), "graphite", .06)
    plate(body, (0, .31, 7), 4.22, .55, "title")
    spec = ("Screen_Craft", (0, .73, 5.06), 0, -10, 3.94, 1.97)
    CT.boxM(body, CT.frame(*spec[1:4]), (0, .19, 0), (4.24, .35, 2.27), "dark", .053)
    body.cbox((0, 1.15, 5.08), (1.4, .53, 1.4), "metal")
    screens = display_surface(mod, spec, craft_screen())
    # Colour spools on transverse display pins. Their open ends face the aisle.
    for x in (-3.66, -2.74):
        for i, color in enumerate(("metal", "orange", "graphite")):
            z = 3.97 + i * .90
            body.cyl((x, 1.39, z), (x, .72, z), .31, 12, color)
            body.cyl((x, .72, z), (x, .63, z), .386, 12, color)
            body.cyl((x, .63, z), (x, .60, z), .136, 10, "dark")
    for z in (3.98, 4.87):
        body.cbox((3.24, .84, z), (1.99, 1.09, .73), "dark", .047)
        body.cbox((3.24, .28, z + .17), (1.92, .068, .154), "orange")
        body.cbox((3.24, .28, z - .09), (.88, .048, .12), "metal")
    plate(body, (3.24, 1.335, 5.76), 1.95, .54, "sub")
    # A stack of sheet stock and a raised selector with an independent top dial.
    for i in range(3):
        body.cbox((-3.25, -.71, 3.47 + i * .165), (1.59, 1.32, .159), "metal",
                  rot=L.rot_xyz(rz=7 * i - 6))
    body.cbox((3.2, -.81, 3.55), (1.96, 1.59, .32), "graphite", .053)
    body.cyl((3.45, -.84, 3.71), (3.45, -.84, 3.78), .52, 20, "orange")
    dial = L.Geo(mod.atlas.index())
    dial.cyl((3.45, -.84, 3.78), (3.45, -.84, 3.98), .426, 20, "dark")
    dial.cbox((3.45, -1.12, 3.995), (.075, .22, .03), "orange")
    pivot = (3.45, -.84, 3.78)
    mod.add_part("Dial", dial, pivot=pivot, role="moving", attach="Dial")
    for y in (-1.24, -.87, -.50):
        glow.cbox((2.59, y, 3.74), (.28, .133, .06), "dark")
    boxes.extend([metal_box((0, 0, 3.16), (9.22, 3.85, .46)),
                  metal_box((0, 1.39, 3.67), (8.74, .89, 5.84)),
                  metal_box((0, 1.16, 6.90), (9, 1.58, .96))])
    mod.socket("PromptCraft", (0, -4.91, CT.CHEST_Z))
    mod.socket("PreviewItem", (0, -.52, 3.44))
    mod.socket("CameraCraft", (0, -6.74, 6.38))
    return finish(mod, body, glow, boxes, screens=screens,
                  selector=dict(part="Dial", pivot=list(pivot), axis=[0, 0, 1], travelDegrees=360))



def island_sky():
    """A sunset over receding volcanic ridges for the rear light box."""
    y, x = np.mgrid[:512, :1024]
    rows = np.array([0, 130, 280, 512])
    colors = np.array([L.hexc(c) for c in ("#271335", "#B43642", "#FF7734", "#301132")])
    sky = np.stack([np.interp(y, rows, channel) for channel in colors.T], axis=-1)
    disc = np.hypot(x - 512, y - 206) < 136
    sky[disc & ((y < 205) | (y % 21 > 5))] = L.hexc("#FFCC62")
    rng = np.random.default_rng(182)
    for i, color in enumerate(("#9C2944", "#5F2240", "#331936", "#110F24")):
        peaks = rng.uniform(-52, 52, 22)
        ridge = 238 + 48 * i + np.interp(x[0], np.linspace(0, 1024, len(peaks)), peaks)
        ridge -= np.maximum(0, np.abs(x[0] - 512) - 252) * .43
        sky[y > ridge] = L.hexc(color)
    for i in range(85):
        px = rng.integers(20, 999)
        py = rng.integers(50, 476)
        if not disc[py, px]:
            sky[py:py + rng.integers(2, 7), px:px + 2] = L.hexc("#FFB146")
    return sky


def lava_peak(geo, position):
    """Faceted irregular volcano with tapered orange seams between basalt faces."""
    x, y, z = position
    rings = []
    sides = 18
    for level, (radius, height) in enumerate(((1.39, 0), (1.32, .24), (.81, .84),
                                              (.48, 1.53), (.32, 1.5), (.215, 1.24))):
        row = []
        for k in range(sides):
            angle = math.tau * k / sides + .1 * math.sin(level * 3 + k)
            r = radius * (1 + .074 * math.cos(k * 7 + level))
            h = height + (.074 * math.sin(k * 5.1) if level in (2, 3, 4) else 0)
            row.append((x + r * math.cos(angle), y + r * math.sin(angle), z + h))
        rings.append(row)
    geo.face(list(reversed(rings[0])), "dark")
    for i, (bottom, top) in enumerate(zip(rings, rings[1:])):
        for k in range(sides):
            j = (k + 1) % sides
            surface = "orange" if k in (1, 5, 8, 12, 15) or i >= 3 else ("graphite" if k % 3 else "dark")
            geo.face([bottom[k], bottom[j], top[j], top[k]], surface)
    geo.face(rings[-1], "orange")


def ember_showcase():
    mod, body, glow = station("Ember Island Showcase", "EMBER ISLAND", "FEATURED", 13213)
    mod.glow_mat = L.make_material("M_Ember_Light", None, flat=("#FF6221", .35, 0),
                                   emission="#FF5915", emission_strength=4)
    body.cbox((0, 0, .22), (10.14, 4.18, .44), "dark", .095)
    body.cbox((0, 0, 1.19), (9.8, 3.81, 1.52), "panel", .11)
    body.cbox((0, 0, 2.02), (10.06, 4.09, .32), "graphite", .055)
    glow.cbox((0, -1.915, 1.76), (9.56, .048, .072), "dark")
    body.cbox((0, -1.936, 1.10), (4.16, .22, .92), "graphite", .061)
    plate(body, (0, -2.056, 1.11), 3.94, .74, "sub")
    body.cbox((0, 1.80, 4.37), (9.72, .53, 4.78), "dark", .085)
    screens = display_surface(mod, ("Screen_Island", (0, 1.51, 4.42), 0, 0, 8.8, 4.4), island_sky())
    body.cbox((0, 1.39, 6.94), (9.9, 1.33, .51), "graphite", .078)
    body.cbox((0, 1.03, 7.19), (6.71, 1.39, 1.04), "graphite", .07)
    plate(body, (0, .322, 7.18), 6.31, .81, "title")
    body.cbox((0, .308, 6.77), (6.04, .065, .071), "orange")
    for sign in (-1, 1):
        x = sign * 4.68
        body.cbox((x, 1.43, 4.43), (.57, 1.08, 4.65), "panel", .064)
        glow.cbox((x, .87, 4.57), (.106, .078, 3.65), "dark")
        for i in range(7):
            body.cbox((sign * (2.61 + .288 * i), -1.94, 1.11), (.137, .14, .66),
                      "orange" if i < 3 else "dark", rot=L.rot_xyz(ry=26 * sign))
        for i, height in enumerate((.4, .72, 1.25, 1.68, 2.26)):
            px = sign * (2.42 + .475 * i)
            body.cyl((px, 1.01, 2.17), (px, 1.01, 2.17 + height), .34, 6, "graphite")
            glow.cyl((px, 1.01, 2.17 + height), (px, 1.01, 2.21 + height), .33, 6, "dark")
    pieces = {}
    for name, x, radius, height in (("West", -3.08, 1.06, 2.96), ("Peak", 0, 1.64, 3.62),
                                     ("East", 3.08, 1.06, 2.96)):
        y = -.32
        body.cyl((x, y, 2.15), (x, y, height - .19), radius, 12, "panel", r1=radius * .91)
        glow.cyl((x, y, height - .19), (x, y, height - .12), radius * .93, 12, "dark")
        body.cyl((x, y, height - .12), (x, y, height), radius, 12, "dark")
        origin = (x, y, height)
        display = L.Geo(mod.atlas.index())
        if name == "Peak":
            lava_peak(display, origin)
        else:
            for dx, dy, length, size in ((0, .22, 1.99, .42), (-.49, -.07, 1.16, .27),
                                         (.43, -.26, .83, .28), (-.17, -.43, .64, .24)):
                base = Vector((x + dx, y + dy, height))
                tip = base + Vector((dx * .33, 0, length))
                shoulder = base.lerp(tip, .78)
                display.cyl(base, shoulder, size, 6, "graphite", r1=size * .78)
                display.cyl(shoulder, tip, size * .78, 6, "orange", r1=.026)
            # Cut each angled crystal's foot level with the socket plane.
            for vertex in display.bm.verts:
                if vertex.co.z < height + .08:
                    vertex.co.z = height
        part = "Display_" + name
        mod.add_part(part, display, pivot=origin, role="static")
        socket = "Item_" + name
        mod.socket(socket, origin)
        pieces[part] = dict(socket=socket, radius=round(radius - .12, 2), maxHeight=2.65)
    mod.socket("PromptFeatured", (0, -5.17, CT.CHEST_Z))
    mod.socket("CameraFeatured", (0, -12.5, 5.42))
    boxes = [metal_box((0, 0, 1.09), (10.14, 4.18, 2.18)), metal_box((0, 1.47, 4.52), (9.91, 1.2, 4.68)),
             metal_box((0, -.32, 2.58), (8.28, 2.14, .80)), metal_box((0, 1.19, 7.17), (6.71, 1.8, 1.08))]
    result = finish(mod, body, glow, boxes, screens=screens, displayPieces=pieces)
    result.part_meta["Glow"]["glowColor"] = [255, 89, 21]
    result.extra["palette"]["glow"] = [255, 89, 21]
    return result



def animate(mod):
    """Store editable preview actions in the blend. Contract GLBs stay at rest."""
    if mod.id == "inspection_bay":
        part = mod.objects["Turntable"]
        keys = [(1, 0), (241, 360)]
        interpolation = "LINEAR"
    elif mod.id == "craft_station":
        part = mod.objects["Dial"]
        keys = [(1, 0), (6, 101), (9, 95), (20, 95), (27, -4), (31, 0)]
        interpolation = "BEZIER"
    else:
        return
    mod.scene.render.fps = 30
    mod.scene.frame_start = 1
    mod.scene.frame_end = keys[-1][0] - 1
    for frame, angle in keys:
        part.rotation_euler.z = math.radians(angle)
        part.keyframe_insert(data_path="rotation_euler", index=2, frame=frame)
    action = part.animation_data.action
    action.name = mod.id + "_preview"
    for curve in action.layers[0].strips[0].channelbags[0].fcurves:
        for point in curve.keyframe_points:
            point.interpolation = interpolation
        curve.update()
    if part.name == "Turntable":
        for frame in range(1, 242):
            mod.scene.frame_set(frame)
            if abs(math.degrees(part.rotation_euler.z) - (frame - 1) * 1.5) > .01:
                raise RuntimeError(f"Unexpected platform angle at frame {frame}")
    mod.extra["previewAction"] = dict(part=part.name, fps=30, rotationZDegrees=keys, interpolation=interpolation)
    mod.scene.frame_set(1)


def render(mod):
    stage = L.Stage(mod, samples=48, res=(1280, 720), threads=10)
    stage.scene.cycles.use_denoising = True
    stage.scene.cycles.adaptive_threshold = .075
    stage.scene.cycles.adaptive_min_samples = 4
    stage.scene.cycles.max_bounces = 3
    w, d, h = mod.extra["size"]
    focus = Vector((0, 0, h / 2))
    span = max(w * 1.10, h * 1.98)
    stage.world("#8598B6", .55)
    stage.floor(size=500, color="#303B4A")
    stage.light("Key", (-7, -10, 12), 4200, 7, "#FFF1E1", focus)
    stage.light("Fill", (8, -7, 7), 2200, 5, "#BADBFF", focus)
    stage.light("Edge", (4, 4, 11), 4800, 4, "#91D6FF", focus)
    stage.light("Warm", (-6, 3, 5), 1200, 3, "#FF8C42", focus)
    for name in mod.objects:
        stage.place(name)
    lens = {"training_gate": 47, "craft_station": 43}.get(mod.id, 40)
    cam = stage.label_cam("Cam_Hero", focus + Vector((.51, -1.31, .34)) * span, focus, lens=lens)
    stage.render(cam, "01_hero.png")
    for name, pos, target, scale in [
        ("02_front", focus + Vector((0, -35, 0)), focus, span),
        ("03_side", focus + Vector((35, 0, 0)), focus, max(d * 1.1, h * 1.95)),
        ("04_top", (0, 0, 35), (0, 0, 0), max(w * 1.11, d * 1.97)),
    ]:
        stage.render(stage.label_cam("Cam_" + name, pos, target, ortho=scale), name + ".png")
    stage.clear()
    for name in mod.objects:
        stage.place(name)
    stage.collision(mod.states[0]["collision"])
    prompt = next(p for name, p in mod.sockets.items() if name.startswith("Prompt"))
    CT.r15_proxy(stage, (*prompt[:2], 0), 180)
    if mod.id == "training_gate":
        for x, y in ((-1.72, -.81), (1.72, .81)):
            CT.r15_proxy(stage, (x, y, 0), 180)
    center = Vector((0, prompt[1] * .27, h * .44))
    camera = stage.label_cam("Cam_Clearance", center + Vector((.9, -1.05, .47)) * span, center, lens=39)
    stage.render(camera, "05_clearance.png")
    if mod.id == "inspection_bay":
        stage.clear()
        for name in mod.objects:
            stage.place(name)
        stage.scene.frame_set(35)
        CT.r15_proxy(stage, mod.sockets["AvatarFeet"], 51)
        cam = stage.label_cam("Cam_Preview", mod.sockets["CameraInspect"], (0, 0, 3.55), lens=25)
        stage.render(cam, "06_turned.png")
    if mod.id == "craft_station":
        stage.clear()
        for name in mod.objects:
            stage.place(name)
        stage.scene.frame_set(9)
        cam = stage.label_cam("Cam_Work", mod.sockets["CameraCraft"], (0, 0, 4.81), lens=22)
        stage.render(cam, "06_selector.png")
    if mod.id == "ember_showcase":
        stage.clear()
        for name in mod.objects:
            if name not in mod.extra["displayPieces"]:
                stage.place(name)
        cam = stage.label_cam("Cam_Empty", (-7.4, -15.8, 8.4), focus, lens=40)
        stage.render(cam, "06_empty.png")
    stage.dispose()


def main():
    bpy.context.preferences.filepaths.save_version = 0
    mod = globals()[args.station]()
    animate(mod)
    mod.extra["sourceHash"] = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:16]
    for image in bpy.data.images:
        if image.source == "FILE" and image.users and not image.packed_file:
            image.pack()
    glb = mod.export()
    mod.verify(glb)
    if not args.export_only:
        render(mod)


if __name__ == "__main__":
    main()
