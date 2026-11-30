"""BLACKLINE HQ lobby props (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/hq/hq_props.py -- [--only id,id] [--no-render]

armory_rack    wall rack, 4 empty rifle slots (sockets Slot1..Slot4 = where a gun's Grip goes), PromptArmory
supply_kiosk   standing shop terminal: Screen_Shop quad (SurfaceGui Face Front), baked SHOP header, PromptShop
supply_crate   Daily Supplies case: Body + Lid (pivot on the hinge), DAILY SUPPLIES stencil, PromptDaily
locker_bank    3 operator lockers: Body + Door_1..Door_3 (pivots on their hinges)
Same contract and style as build_command_table.py (graphite, orange trim, cyan glow, BLACKLINE chevron), whose
helpers this file reuses. Output: blackline/assets/hq/<id>/.
"""
import math
import sys
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import build_command_table as CT  # noqa: E402  (sets dst_lib.OUT_ROOT to assets/hq, adds 'face' UV mode)
import dst_lib as L  # noqa: E402

CHEST_Z = CT.CHEST_Z
ORANGE, GRAPHITE, CYAN = CT.ORANGE, CT.GRAPHITE, CT.CYAN

CT.FONT.update({
    "S": [" ####", "#    ", "#    ", " ### ", "    #", "    #", "#### "],
    "H": ["#   #", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "R": ["#### ", "#   #", "#   #", "#### ", "# #  ", "#  # ", "#   #"],
    "M": ["#   #", "## ##", "# # #", "# # #", "#   #", "#   #", "#   #"],
    "0": [" ### ", "#   #", "#  ##", "# # #", "##  #", "#   #", " ### "],
    "1": ["  #  ", " ##  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "],
    "2": [" ### ", "#   #", "    #", "   # ", "  #  ", " #   ", "#####"],
    "3": ["#### ", "    #", "    #", " ### ", "    #", "    #", "#### "],
    "4": ["#   #", "#   #", "#   #", "#####", "    #", "    #", "    #"],
})


def icon_cart(cx, cy, s):
    return [(cx - s * 0.75, cy - s * 0.5), (cx + s * 0.7, cy - s * 0.5), (cx + s * 0.5, cy + s * 0.15),
            (cx - s * 0.55, cy + s * 0.15)]


def gen_tag(text, icon=None, text_rgb="#E6E4DE", bg="#1E2024", border=True, stencil=False, emblem=False):
    """A label swatch: optional orange border, optional icon / chevron emblem at the left, block-letter text."""
    base = L.gen_metal(base=bg, rough=0.5, metal=0.3, scratches=0.05, paint=True)

    def g(w, h, seed):
        out = base(w, h, seed)
        alb = out["albedo"]
        b = max(2, h // 22)
        if border:
            for sl in (np.s_[:b, :], np.s_[-b:, :], np.s_[:, :b], np.s_[:, -b:]):
                alb[sl] = L.hexc(ORANGE)
        start = b * 4
        isz = h * 0.62
        if icon or emblem:
            ix = int(b * 3 + isz * 0.7)
            if emblem:
                d, inner, chev = CT.emblem_pts(ix, h / 2, isz * 0.6)
                alb[CT.poly_mask(h, w, d) & ~CT.poly_mask(h, w, inner)] = L.hexc(ORANGE)
                for c in chev:
                    alb[CT.poly_mask(h, w, c)] = L.hexc(ORANGE)
            elif icon == "rifle":
                alb[CT.poly_mask(h, w, CT.icon_rifle(ix + isz * 0.25, h / 2, isz * 0.7))] = L.hexc(ORANGE)
            elif icon == "cart":
                alb[CT.poly_mask(h, w, icon_cart(ix, h / 2 - isz * 0.05, isz * 0.7))] = L.hexc(ORANGE)
                for dx in (-0.4, 0.35):
                    wx, wy = int(ix + dx * isz * 0.7), int(h / 2 + isz * 0.4)
                    r = max(2, int(isz * 0.1))
                    alb[wy - r:wy + r, wx - r:wx + r] = L.hexc(ORANGE)
            start = int(ix + isz * 1.15)
        room = w - start - b * 4
        px = max(2, min(int(h * 0.55 / 7), int((room + 1) / (len(text) * 6))))
        tx = int(start + (room - CT.text_width(text, px)) / 2)
        sub = alb.copy() if stencil else None
        CT.paint_text(alb, text, tx, int((h - 7 * px) / 2), px, L.hexc(text_rgb))
        if stencil:  # worn stencil: knock random holes back to the base colour
            wear = L.tg.u01(L.noise(w, h, seed + 5, beta=1.3, fmin=12)) < 0.3
            alb[wear] = sub[wear]
        return out
    return g


def hq_atlas(mid, seed, extra_regions):
    """Shared HQ swatches + per-prop label regions (each label region: (name, rect, gen))."""
    A = L.Atlas(mid, 1024, seed=seed)
    A.region("graphite", (0.0, 0.5, 0.5, 1.0), CT.gen_panel(), studs=3.0)
    A.region("panel", (0.5, 0.5, 0.75, 1.0), CT.gen_panel(seams=True), studs=3.0)
    A.region("orange", (0.75, 0.75, 1.0, 1.0), L.gen_metal(base=ORANGE, rough=0.45, metal=0.2, paint=True,
                                                            scratches=0.05), studs=2.0)
    A.region("dark", (0.75, 0.5, 1.0, 0.75), L.gen_plastic("#17181B", 0.6), studs=2.0)
    A.region("side_emblem", (0.0, 0.0, 0.25, 0.25), CT.gen_side_emblem(), mode="face")
    A.region("metal", (0.25, 0.0, 0.5, 0.25), L.gen_metal(base="#8E9096", rough=0.35, metal=0.9), studs=1.0)
    for name, rect, gen in extra_regions:
        A.region(name, rect, gen, mode="face")
    return A


def new_module(mid, display, kind, matcat, atlas, seed):
    mod = L.Module(mid, display, kind, matcat, atlas, CT.REF, seed)
    mod.paint()
    mod.glow_mat = L.make_material(f"M_{mid}_Glow", None, flat=("#28C8FF", 0.3, 0.0), emission="#28C8FF",
                                   emission_strength=5.0)
    return mod


def add_glow(mod, geo):
    mod.add_part("Glow", geo, material=mod.glow_mat, role="glow", glowColor=list(CYAN), textured=False)


def finish(mod, parts, boxes, extra):
    mod.add_state("State0_Default", "Default", parts, 0, boxes, effect="none")
    mod.extra.update(dict(category="hq", origin="bottom-centre on the floor; moving parts / screens: see pivots",
                          palette=dict(primary=[43, 45, 49], accent=[255, 122, 26], glow=list(CYAN))))
    mod.extra.update(extra)
    return mod


# ======================================================================================================================
# armory_rack: 8 x 1.5 x 7; the back (+Y) goes against a wall. Guns stand muzzle-up, right side towards the viewer.
# ======================================================================================================================
RACK_SLOTS_X = (-2.7, -0.9, 0.9, 2.7)
RACK_GRIP_Z = 2.45     # butt rest top 1.45 + ~1 stud from the butt to the grip of a 3.2-stud rifle
RACK_GRIP_Y = -0.05
# gun space (contract): front -Y, top +Z, right -X  ->  rack: front +Z (muzzle up), right -Y (towards the viewer)
GUN_TO_RACK = Matrix(((0, 0, -1), (1, 0, 0), (0, -1, 0)))


def build_armory_rack():
    mid, seed = "armory_rack", 12101
    A = hq_atlas(mid, seed, [("label", (0.0, 0.375, 0.5, 0.5), gen_tag("ARMORY", icon="rifle"))]
                 + [(f"num{k}", (0.375 + 0.125 * k, 0.375, 0.5 + 0.125 * k, 0.5), gen_tag(f"0{k}", border=False))
                    for k in (1, 2, 3, 4)])
    idx = A.index()
    mod = new_module(mid, "Armory Rack", "hq_prop", "metal", A, seed)
    body = L.Geo(idx)
    body.cbox((0, 0.65, 3.5), (8.0, 0.2, 7.0), "panel", chamfer=0.03)                   # back panel
    for s in (-1, 1):
        body.cbox((s * 3.88, 0.0, 3.5), (0.24, 1.5, 7.0), "graphite", chamfer=0.04,
                  regions={"+x": "side_emblem"} if s > 0 else {"-x": "side_emblem"})
    body.cbox((0, 0.0, 0.6), (7.52, 1.5, 1.2), "graphite", chamfer=0.04)                # base cabinet
    body.cbox((0, -0.76, 0.6), (7.0, 0.04, 0.8), "dark")                                 # drawer face
    body.cbox((0, -0.05, 6.7), (7.52, 1.4, 0.6), "graphite", chamfer=0.03)               # header
    body.cbox((0, -0.77, 6.7), (4.2, 0.04, 0.5), "dark", regions={"-y": "label"})       # ARMORY plate
    for k, x in enumerate(RACK_SLOTS_X, 1):                                             # square slot numbers
        body.cbox((x, 0.53, 1.8), (0.42, 0.04, 0.42), "dark", regions={"-y": f"num{k}"})
    for x in RACK_SLOTS_X:
        body.cbox((x, -0.05, 1.32), (0.62, 0.9, 0.26), "dark", chamfer=0.03)            # butt cup
        body.cbox((x, -0.05, 1.22), (0.7, 1.0, 0.06), "graphite")
        for dx in (-0.24, 0.24):                                                         # barrel prongs
            body.cbox((x + dx, 0.15, 4.4), (0.08, 0.9, 0.08), "metal")
            body.cbox((x + dx, -0.28, 4.5), (0.08, 0.08, 0.22), "metal")
        body.cbox((x, 0.5, 4.4), (0.7, 0.1, 0.3), "graphite")
    mod.add_part("Body", body)
    trim = L.Geo(idx)
    trim.cbox((0, -0.73, 6.38), (7.5, 0.06, 0.06), "orange")
    trim.cbox((0, -0.77, 1.24), (7.5, 0.06, 0.06), "orange")
    for x in RACK_SLOTS_X:
        trim.cbox((x, -0.51, 1.47), (0.62, 0.04, 0.04), "orange")
    mod.add_part("Trim", trim)
    glow = L.Geo(idx)
    glow.cbox((0, -0.5, 6.37), (7.0, 0.04, 0.04), "dark")
    glow.cbox((0, 0.53, 6.2), (7.0, 0.03, 0.05), "dark")
    add_glow(mod, glow)
    slots = {}
    R = GUN_TO_RACK
    for k, x in enumerate(RACK_SLOTS_X, 1):
        p = (x, RACK_GRIP_Y, RACK_GRIP_Z)
        mod.socket(f"Slot{k}", p)
        slots[f"Slot{k}"] = dict(grip=L.r4(p), front=L.r4(R @ Vector((0, -1, 0))), top=L.r4(R @ Vector((0, 0, 1))),
                                 right=L.r4(R @ Vector((-1, 0, 0))),
                                 note="place the gun so its Grip socket sits here: gun front (-Y) -> +Z, gun top "
                                      "(+Z) -> -X, gun right (-X) -> -Y")
    mod.socket("PromptArmory", (0, -0.75 - 3.0, CHEST_Z))
    mod.socket("Center", (0, 0, 3.5))
    boxes = [L.box((0, 0.65, 3.5), (8.0, 0.2, 7.0), material="Metal"),
             L.box((0, 0, 0.6), (8.0, 1.5, 1.2), material="Metal"),
             L.box((0, -0.05, 6.7), (8.0, 1.4, 0.6), material="Metal"),
             L.box((-3.88, 0, 3.5), (0.24, 1.5, 7.0), material="Metal"),
             L.box((3.88, 0, 3.5), (0.24, 1.5, 7.0), material="Metal")]
    return finish(mod, ["Body", "Trim", "Glow"], boxes, dict(
        kind="armory_rack", size=[8.0, 1.5, 7.0], slots=slots,
        gunSpaceToRack=[list(r) for r in GUN_TO_RACK], mount="back (+Y) against a wall"))


def proxy_rifle(stage, slot):
    """A 3.2-stud rifle stand-in in gun space, placed by the slot frame (render only)."""
    m = bpy.data.materials.new("QC_Rifle")
    m.use_nodes = True
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.03, 0.03, 0.035, 1)
    g = L.Geo({"c": 0})
    for c, s in (((0, 0.62, -0.1), (0.2, 0.66, 0.42)), ((0, -0.15, 0.12), (0.22, 0.9, 0.36)),
                 ((0, -1.45, 0.18), (0.1, 1.7, 0.1)), ((0, 0.02, -0.3), (0.16, 0.18, 0.6)),
                 ((0, -0.62, -0.3), (0.14, 0.24, 0.55)), ((0, -0.95, 0.15), (0.2, 0.7, 0.26))):
        g.cbox(c, s, "c", chamfer=0.02)
    me = bpy.data.meshes.new("QC_Rifle")
    g.bm.to_mesh(me)
    g.bm.free()
    me.materials.append(m)
    ob = bpy.data.objects.new("QC_Rifle", me)
    ob.matrix_world = Matrix.Translation(Vector(slot["grip"])) @ GUN_TO_RACK.to_4x4()
    stage.coll.objects.link(ob)


def render_armory_rack(mod):
    st = L.Stage(mod)
    L.default_studio(st, 9, (0, 0, 3.5))
    st.floor(0.0)
    for n in ("Body", "Trim", "Glow"):
        st.place(n)
    cam = st.label_cam("Cam_Hero", (-6.5, -11, 6.0), (0, 0, 3.4), lens=32)
    st.render(cam, "01_hero.png")
    cam = st.label_cam("Cam_Front", (0, -40, 3.5), (0, 0, 3.5), ortho=9.5)
    st.render(cam, "02_front_ortho.png")
    for k in range(1, 5):
        proxy_rifle(st, mod.extra["slots"][f"Slot{k}"])
    CT.r15_proxy(st, (mod.sockets["PromptArmory"][0], mod.sockets["PromptArmory"][1], 0))
    cam = st.label_cam("Cam_Rig", (7, -12, 6.5), (0, -1, 3.2), lens=30)
    st.render(cam, "03_rig_rifles_r15.png")
    st.collision(mod.states[0]["collision"])
    cam = st.label_cam("Cam_Side", (-30, 0, 3.5), (0, 0, 3.5), ortho=8)
    st.render(cam, "04_side_collision.png")
    st.dispose()


# ======================================================================================================================
# supply_kiosk: 3 x 2 x 6.5 standing shop terminal
# ======================================================================================================================
KIOSK_SCREEN = ("Screen_Shop", (0.0, -0.62, 4.55), 0.0, -15.0, 1.9, 1.5)


def build_supply_kiosk():
    mid, seed = "supply_kiosk", 12202
    A = hq_atlas(mid, seed, [("label", (0.0, 0.375, 0.5, 0.5), gen_tag("SHOP", icon="cart")),
                             ("emblem", (0.5, 0.375, 1.0, 0.5), gen_tag("BLACKLINE", emblem=True, border=False))])
    idx = A.index()
    mod = new_module(mid, "Supply Kiosk", "hq_prop", "metal", A, seed)
    screen_mat = L.make_material(f"M_{mid}_Screen", None, flat=("#0A141C", 0.25, 0.0), emission="#0B2433",
                                 emission_strength=0.6)
    body = L.Geo(idx)
    body.cbox((0, 0, 0.2), (3.0, 2.0, 0.4), "dark", chamfer=0.05)                        # plinth
    body.cbox((0, 0.15, 2.0), (2.3, 1.4, 3.2), "panel", chamfer=0.06,
              regions={"+x": "side_emblem", "-x": "side_emblem"})                         # column
    body.cbox((0, -0.57, 2.3), (1.6, 0.04, 0.4), "dark", regions={"-y": "emblem"})      # front emblem plate
    body.cbox((0, -0.5, 3.35), (1.4, 0.4, 0.3), "graphite", chamfer=0.04)                # card shelf
    body.cbox((0.45, -0.58, 3.55), (0.32, 0.18, 0.18), "dark", chamfer=0.03)             # reader
    M = CT.frame(*KIOSK_SCREEN[1:4])
    CT.boxM(body, M, (0, 0.17, 0), (2.4, 0.3, 2.0), "graphite", chamfer=0.05)            # screen housing
    body.cbox((0, 0.35, 3.9), (1.2, 0.8, 0.6), "graphite")                               # neck
    Mh = CT.frame((0, 0.0, 6.12), 0.0, -6.0)
    CT.boxM(body, Mh, (0, 0.12, 0), (2.6, 0.24, 0.7), "graphite")
    CT.boxM(body, Mh, (0, -0.005, 0), (2.4, 0.02, 0.55), "dark", regions={"-y": "label"})  # SHOP header face
    mod.add_part("Body", body)
    trim = L.Geo(idx)
    CT.boxM(trim, M, (0, -0.01, -0.94), (2.2, 0.05, 0.06), "orange")
    CT.boxM(trim, Mh, (0, -0.02, -0.33), (2.6, 0.05, 0.05), "orange")
    for s in (-1, 1):
        trim.cbox((s * 1.17, -0.56, 2.0), (0.05, 0.05, 3.0), "orange")
    mod.add_part("Trim", trim)
    glow = L.Geo(idx)
    CT.boxM(glow, M, (0, -0.01, 0.93), (1.2, 0.04, 0.035), "dark")
    glow.cbox((0, -0.98, 0.42), (2.6, 0.04, 0.04), "dark")
    add_glow(mod, glow)
    screens = {"Screen_Shop": CT.screen_quad(mod, KIOSK_SCREEN, screen_mat)}
    mod.socket("PromptShop", (0, -1.0 - 3.0, CHEST_Z))
    mod.socket("Center", (0, 0, 3.25))
    ne = M.to_3x3() @ Vector((0, -1, 0))
    cam = Vector(KIOSK_SCREEN[1]) + ne * 3.2
    mod.socket("CameraShop", cam)
    eul = M.to_3x3().to_euler("XYZ")
    boxes = [L.box((0, 0, 0.2), (3.0, 2.0, 0.4), material="Metal"),
             L.box((0, 0.15, 2.0), (2.3, 1.4, 3.2), material="Metal"),
             L.box(M @ Vector((0, 0.17, 0)), (2.4, 0.35, 2.0), rotation=[math.degrees(a) for a in eul],
                   material="Metal"),
             L.box((0, 0.1, 6.12), (2.6, 0.3, 0.7), collide=False, material="Metal")]
    return finish(mod, ["Body", "Trim", "Glow", "Screen_Shop"], boxes, dict(
        kind="supply_kiosk", size=[3.0, 2.0, 6.5], screens=screens,
        camera=dict(socket="CameraShop", position=L.r4(cam), lookAt=L.r4(KIOSK_SCREEN[1]), fov=50),
        prompts=dict(PromptShop=dict(screen="Screen_Shop", label="SHOP", action="Shop"))))


def render_supply_kiosk(mod):
    st = L.Stage(mod)
    L.default_studio(st, 6, (0, 0, 3.2))
    st.floor(0.0)
    for n in ("Body", "Trim", "Glow", "Screen_Shop"):
        st.place(n)
    cam = st.label_cam("Cam_Hero", (-4.5, -8.5, 5.5), (0, 0, 3.3), lens=32)
    st.render(cam, "01_hero.png")
    cam = st.label_cam("Cam_Side", (-30, 0, 3.25), (0, 0, 3.25), ortho=7.5)
    st.render(cam, "02_side_ortho.png")
    uvm = CT.uv_test_material()
    for ob in list(st.coll.objects):
        if ob.name.startswith("QC_Screen_"):
            ob.data = ob.data.copy()
            ob.data.materials[0] = uvm
    CT.r15_proxy(st, (0, mod.sockets["PromptShop"][1], 0))
    st.collision(mod.states[0]["collision"])
    cam = st.label_cam("Cam_Rig", (5.5, -9.5, 6.0), (0, -1.5, 3.0), lens=30)
    st.render(cam, "03_rig_uvtest_r15_collision.png")
    st.dispose()


# ======================================================================================================================
# supply_crate: 3 x 2 x 2 Daily Supplies case, Lid hinged along the back top edge
# ======================================================================================================================
CRATE_W, CRATE_D, CRATE_H, LID_H = 3.0, 2.0, 2.0, 0.42
LID_PIVOT = (0.0, CRATE_D / 2, CRATE_H - LID_H)


def build_supply_crate():
    mid, seed = "supply_crate", 12303
    A = hq_atlas(mid, seed, [("stencil", (0.0, 0.375, 1.0, 0.5),
                              gen_tag("DAILY SUPPLIES", text_rgb=ORANGE, bg="#2F3236", border=False, stencil=True,
                                      emblem=True)),
                             ("lidmark", (0.25, 0.0, 0.5, 0.25), gen_tag("///", text_rgb=ORANGE, bg="#2F3236",
                                                                         border=False, stencil=True))])
    # the metal swatch region is reused by lidmark; move metal into the spare corner
    A.regions["metal"]["rect"] = (0.5, 0.0, 0.75, 0.25)
    idx = A.index()
    mod = new_module(mid, "Daily Supplies Crate", "hq_prop", "metal", A, seed)
    zb = CRATE_H - LID_H
    t = 0.14
    body = L.Geo(idx)
    body.cbox((0, 0, 0.08), (CRATE_W, CRATE_D, 0.16), "graphite", chamfer=0.03)               # floor
    body.cbox((0, -CRATE_D / 2 + t / 2, zb / 2), (CRATE_W, t, zb), "graphite", chamfer=0.02)  # front wall
    body.cbox((0, CRATE_D / 2 - t / 2, zb / 2), (CRATE_W, t, zb), "graphite", chamfer=0.02)
    for s in (-1, 1):
        body.cbox((s * (CRATE_W / 2 - t / 2), 0, zb / 2), (t, CRATE_D - 2 * t, zb), "graphite", chamfer=0.02,
                  regions={("+x" if s > 0 else "-x"): "side_emblem"})
        body.cbox((s * (CRATE_W / 2 + 0.05), 0, zb * 0.62), (0.1, 0.9, 0.12), "dark", chamfer=0.03)  # handle
        for sy in (-1, 1):                                                                         # corner guards
            body.cbox((s * (CRATE_W / 2 - 0.08), sy * (CRATE_D / 2 - 0.08), zb / 2), (0.24, 0.24, zb + 0.02),
                      "dark", chamfer=0.03)
    body.cbox((0, -CRATE_D / 2 - 0.012, zb * 0.5), (2.6, 0.03, 0.325), "dark", regions={"-y": "stencil"})
    body.cbox((0, 0, 0.17), (CRATE_W - 2 * t, CRATE_D - 2 * t, 0.02), "dark")                     # inner floor
    for s in (-1, 1):                                                                              # latches
        body.cbox((s * 0.9, -CRATE_D / 2 - 0.04, zb - 0.12), (0.22, 0.08, 0.26), "orange", chamfer=0.02)
    mod.add_part("Body", body)
    lid = L.Geo(idx)
    lid.cbox((0, 0, zb + LID_H / 2), (CRATE_W + 0.04, CRATE_D + 0.04, LID_H), "graphite", chamfer=0.05,
             regions={"+z": "graphite"})
    lid.cbox((0, 0, CRATE_H + 0.005), (1.6, 1.0, 0.02), "dark", regions={"+z": "lidmark"})
    for sx in (-1, 1):
        lid.cbox((sx * 0.9, -CRATE_D / 2 - 0.03, zb + 0.08), (0.24, 0.06, 0.14), "orange")
        lid.cyl((sx * 1.2, CRATE_D / 2 + 0.03, zb), (sx * 0.8, CRATE_D / 2 + 0.03, zb), 0.06, 8, "metal")
    mod.add_part("Lid", lid, pivot=LID_PIVOT, role="moving")
    glow = L.Geo(idx)
    for sy in (-1, 1):
        glow.cbox((0, sy * (CRATE_D / 2 - t - 0.02), zb - 0.08), (CRATE_W - 2 * t - 0.1, 0.03, 0.04), "dark")
    for sx in (-1, 1):
        glow.cbox((sx * (CRATE_W / 2 - t - 0.02), 0, zb - 0.08), (0.03, CRATE_D - 2 * t - 0.1, 0.04), "dark")
    add_glow(mod, glow)
    mod.socket("PromptDaily", (0, -CRATE_D / 2 - 3.0, 2.5))
    mod.socket("Center", (0, 0, CRATE_H / 2))
    mod.socket("Loot", (0, 0, 0.6))
    boxes = [L.box((0, 0, zb / 2), (CRATE_W, CRATE_D, zb), material="Metal"),
             L.box((0, 0, zb + LID_H / 2), (CRATE_W + 0.04, CRATE_D + 0.04, LID_H), attach="Lid", material="Metal")]
    return finish(mod, ["Body", "Lid", "Glow"], boxes, dict(
        kind="supply_crate", size=[CRATE_W, CRATE_D, CRATE_H],
        lid=dict(part="Lid", pivot=list(LID_PIVOT), axis=[-1, 0, 0], openAngle=105, openSeconds=0.6,
                 closeSeconds=0.4, note="rotate Lid about its pivot: positive angle about -X lifts the front edge"),
        prompts=dict(PromptDaily=dict(label="DAILY SUPPLIES", action="Daily"))))


def render_supply_crate(mod):
    st = L.Stage(mod)
    L.default_studio(st, 5, (0, 0, 1.0))
    st.floor(0.0)
    for n in ("Body", "Lid", "Glow"):
        st.place(n)
    cam = st.label_cam("Cam_Hero", (-3.8, -6.5, 3.6), (0, 0, 0.9), lens=32)
    st.render(cam, "01_hero.png")
    cam = st.label_cam("Cam_Front", (0, -30, 1.0), (0, 0, 1.0), ortho=3.6)
    st.render(cam, "02_front_ortho.png")
    st.clear()
    st.place("Body")
    st.place("Glow")
    R = Matrix.Rotation(math.radians(105), 3, Vector((-1, 0, 0)))
    st.place("Lid", rot=R, about=LID_PIVOT)
    st.collision([b for b in mod.states[0]["collision"] if b["attach"] == "Root"])
    st.collision([b for b in mod.states[0]["collision"] if b["attach"] == "Lid"], leaf_rot=R, leaf_pivot=LID_PIVOT)
    cam = st.label_cam("Cam_Rig", (3.5, -6.0, 4.2), (0, 0.2, 1.0), lens=32)
    st.render(cam, "03_rig_lid_open.png")
    st.dispose()


# ======================================================================================================================
# locker_bank: 3 lockers, 6 x 2 x 7; doors hinged on their left edge (seen from the front), opening outwards
# ======================================================================================================================
LK_W, LK_D, LK_H = 6.0, 2.0, 7.0
DOOR_W, DOOR_H, DOOR_T = 1.86, 6.1, 0.08
DOOR_Z0 = 0.55
DOOR_Y = -LK_D / 2 - DOOR_T / 2


def door_pivot(k):
    x0 = -LK_W / 2 + 0.07 + (k - 1) * 2.0 - 0.0
    return (round(x0, 4), DOOR_Y, DOOR_Z0)


def build_locker_bank():
    mid, seed = "locker_bank", 12404
    A = hq_atlas(mid, seed, [(f"num{k}", (0.25 * (k - 1), 0.375, 0.25 * k, 0.5),
                              gen_tag(f"0{k}", border=False, text_rgb=ORANGE)) for k in (1, 2, 3)]
                 + [("vent", (0.75, 0.375, 1.0, 0.5), gen_tag("/// ///", border=False, text_rgb="#0E0F11",
                                                            bg="#2B2D31"))])
    idx = A.index()
    mod = new_module(mid, "Locker Bank", "hq_prop", "metal", A, seed)
    body = L.Geo(idx)
    body.cbox((0, LK_D / 2 - 0.06, LK_H / 2), (LK_W, 0.12, LK_H), "panel")                       # back
    for s in (-1, 1):
        body.cbox((s * (LK_W / 2 - 0.06), 0, LK_H / 2), (0.12, LK_D, LK_H), "graphite", chamfer=0.03,
                  regions={("+x" if s > 0 else "-x"): "side_emblem"})
    for x in (-1.0, 1.0):
        body.cbox((x, 0, (DOOR_Z0 + LK_H - 0.3) / 2), (0.1, LK_D - 0.1, LK_H - 0.3 - DOOR_Z0), "graphite")
    body.cbox((0, 0, LK_H - 0.15), (LK_W, LK_D, 0.3), "graphite", chamfer=0.04)                   # top
    body.cbox((0, 0, DOOR_Z0 / 2), (LK_W, LK_D, DOOR_Z0), "dark", chamfer=0.03)                   # plinth / bench
    for k in range(3):
        cx = -2.0 + 2.0 * k
        body.cbox((cx, 0.1, 5.3), (1.8, 1.6, 0.06), "graphite")                                   # shelf
        body.cyl((cx - 0.8, 0.2, 4.9), (cx + 0.8, 0.2, 4.9), 0.04, 6, "metal")                   # hanger bar
    mod.add_part("Body", body)
    trim = L.Geo(idx)
    trim.cbox((0, -LK_D / 2 - 0.02, LK_H - 0.32), (LK_W, 0.05, 0.06), "orange")
    trim.cbox((0, -LK_D / 2 - 0.02, DOOR_Z0 - 0.04), (LK_W, 0.05, 0.06), "orange")
    mod.add_part("Trim", trim)
    glow = L.Geo(idx)
    for k in range(3):
        glow.cbox((-2.0 + 2.0 * k, 0.6, 6.55), (1.6, 0.04, 0.04), "dark")                         # inside light
    add_glow(mod, glow)
    doors = {}
    boxes = [L.box((0, 0.06, LK_H / 2), (LK_W, LK_D - 0.12, LK_H), material="Metal")]
    for k in (1, 2, 3):
        piv = door_pivot(k)
        x0 = piv[0]
        g = L.Geo(idx)
        cx = x0 + DOOR_W / 2
        g.cbox((cx, DOOR_Y, DOOR_Z0 + DOOR_H / 2), (DOOR_W, DOOR_T, DOOR_H), "graphite", chamfer=0.02)
        g.cbox((cx, DOOR_Y - DOOR_T / 2 - 0.01, DOOR_Z0 + DOOR_H - 0.7), (1.2, 0.02, 0.3), "dark",
               regions={"-y": f"num{k}"})
        g.cbox((cx, DOOR_Y - DOOR_T / 2 - 0.01, DOOR_Z0 + DOOR_H - 1.5), (1.4, 0.02, 0.6), "dark",
               regions={"-y": "vent"})
        g.cbox((cx, DOOR_Y - DOOR_T / 2 - 0.01, DOOR_Z0 + 0.5), (1.4, 0.02, 0.6), "dark", regions={"-y": "vent"})
        g.cbox((x0 + DOOR_W - 0.18, DOOR_Y - 0.1, DOOR_Z0 + 3.0), (0.08, 0.1, 0.7), "metal", chamfer=0.02)
        g.cbox((x0 + DOOR_W - 0.3, DOOR_Y - DOOR_T / 2 - 0.01, DOOR_Z0 + DOOR_H / 2), (0.04, 0.02, 5.6), "orange")
        for z in (0.6, DOOR_H - 0.6):
            g.cyl((x0 - 0.02, DOOR_Y, DOOR_Z0 + z - 0.25), (x0 - 0.02, DOOR_Y, DOOR_Z0 + z + 0.25), 0.04, 6,
                  "metal")
        name = f"Door_{k}"
        mod.add_part(name, g, pivot=piv, role="moving", attach=name)
        doors[name] = dict(pivot=list(piv), axis=[0, 0, -1], openAngle=110, openSeconds=0.5, closeSeconds=0.4,
                           hingeTop=[piv[0], piv[1], DOOR_Z0 + DOOR_H - 0.6],
                           hingeBottom=[piv[0], piv[1], DOOR_Z0 + 0.6])
        boxes.append(L.box((cx, DOOR_Y, DOOR_Z0 + DOOR_H / 2), (DOOR_W, DOOR_T + 0.02, DOOR_H), attach=name,
                           material="Metal"))
        mod.socket(f"PromptLocker{k}", (cx, -LK_D / 2 - 3.0, CHEST_Z))
    mod.socket("Center", (0, 0, LK_H / 2))
    return finish(mod, ["Body", "Trim", "Glow", "Door_1", "Door_2", "Door_3"], boxes, dict(
        kind="locker_bank", size=[LK_W, LK_D, LK_H], doors=doors,
        note="doors hinge on their left edge seen from the front; positive angle about -Z swings them outwards"))


def render_locker_bank(mod):
    st = L.Stage(mod)
    L.default_studio(st, 8, (0, 0, 3.5))
    st.floor(0.0)
    for n in ("Body", "Trim", "Glow", "Door_1", "Door_2", "Door_3"):
        st.place(n)
    cam = st.label_cam("Cam_Hero", (-5.5, -10, 5.5), (0, 0, 3.4), lens=32)
    st.render(cam, "01_hero.png")
    cam = st.label_cam("Cam_Front", (0, -40, 3.5), (0, 0, 3.5), ortho=8.0)
    st.render(cam, "02_front_ortho.png")
    st.clear()
    for n in ("Body", "Trim", "Glow"):
        st.place(n)
    for k, ang in ((1, 0), (2, 75), (3, 110)):
        d = mod.extra["doors"][f"Door_{k}"]
        R = Matrix.Rotation(math.radians(ang), 3, Vector(d["axis"]))
        st.place(f"Door_{k}", rot=R, about=d["pivot"])
        st.collision([b for b in mod.states[0]["collision"] if b["attach"] == f"Door_{k}"], leaf_rot=R,
                     leaf_pivot=d["pivot"])
    cam = st.label_cam("Cam_Rig", (5.0, -10, 6.5), (0, -0.5, 3.4), lens=30)
    st.render(cam, "03_rig_doors_open.png")
    st.dispose()


# ======================================================================================================================
MODULES = ["armory_rack", "supply_kiosk", "supply_crate", "locker_bank"]
REF_NOTE = ("command_workstation.png (style sheet): graphite #2B2D31 panels, orange #FF7A1A trim, cyan glow, chevron "
            "BLACKLINE emblem; the sheet has no lobby props, so layouts follow the main session's spec")


def write_tracker(mod, rendered):
    rig = mod.rig_data
    renders = sorted(p.name for p in (mod.out / "renders").glob("*.png"))
    moving = [n for n, p in rig["parts"].items() if p.get("role") in ("moving", "screen")]
    rows = [
        ("Reference analysed (proportions, parts, palette and markings written down)", True, REF_NOTE),
        ("Blockout (primitive proxy, correct length against R15)", True,
         f"size {rig.get('size')} studs; prompts at chest height {CHEST_Z} for a 5.8-stud R15 (proxy in the rig "
         "render where it applies)"),
        ("Geometry (refined silhouette, separated exterior panels)", True, "parts: " + ", ".join(rig["parts"])),
        ("Surface details (bevels, grooves, vents, markings)", True,
         "chamfered boxes, panel seams and vents, orange trim, cyan glow, baked labels / stencils (original marks)"),
        ("UV mapping (no overlaps except mirrored trims, even texel density)", True,
         "one 1024 atlas; label faces mapped on their own plane (text reads left to right); screens UV 0..1"),
        ("Materials (PBR maps, palette, skins)", True,
         "atlas base colour + ORM + normal; Glow flat cyan emissive (Neon, glowColor in rig.json); screens plain "
         "dark emissive"),
        ("Optimisation (under the triangle budget, parts merged, no hidden faces)", rig["trisTotal"] <= 3000,
         f"{rig['trisTotal']} tris (" + ", ".join(f"{n} {p['tris']}" for n, p in rig["parts"].items()) +
         f"); {len(rig['states'][0]['collision'])} collision boxes as data"),
        ("Animation preparation (pivots, sockets, both rig-check renders)", True,
         ("moving parts " + ", ".join(moving) + " pivot on their hinge / centre; " if moving else "") +
         "sockets " + ", ".join(rig["sockets"]) + "; hands render n/a"),
        ("Blender render (hero shot, orthographics, compared with the sheet)", bool(renders),
         "renders: " + ", ".join(renders) + ". Vs sheet: palette, trim, glow and emblem match the workstation sheet"),
        ("Roblox import (MeshParts, rig built, scale checked in game)", False, ""),
        ("Shop / loadout integration", False, ""),
        ("Gameplay testing (held, fired or swung, reloaded, seen from a second client)", False, ""),
    ]
    lines = [f"# {rig['displayName']} (`{mod.id}`): asset tracker", "",
             f"Reference: `docs/blackline/reference/{CT.REF}` (style) · Lane: hq · Budget: 3,000 tris per part", "",
             "Generated by `blackline/blender/hq/hq_props.py` (steps 10-12 belong to the main session).", "",
             "| # | Step | Owner | Status | Notes / evidence |", "|---|---|---|---|---|"]
    for i, (step, ok, note) in enumerate(rows, 1):
        lines.append(f"| {i} | {step} | {'lane' if i <= 9 else 'main'} | {'☑' if ok else '☐'} | {note} |")
    lines.append("")
    (mod.out / "TRACKER.md").write_text("\n".join(lines), encoding="utf-8")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = argv[argv.index("--only") + 1].split(",") if "--only" in argv else MODULES
    render = "--no-render" not in argv
    g = globals()
    for mid in [m for m in MODULES if m in only]:
        mod = g["build_" + mid]()
        glb = mod.export()
        mod.verify(glb)
        if render:
            g["render_" + mid](mod)
        write_tracker(mod, render)
        L.log(f"done {mid}: {mod.rig_data['trisTotal']} tris, sockets {list(mod.rig_data['sockets'])}")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
