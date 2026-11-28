"""Furniture and physics props: office_chair (physics prop), desk_office and crate_wood (breakable)."""
import math
import random

from mathutils import Matrix, Vector

import dst_lib as L


def rz(deg):
    return L.rot_xyz(0, 0, deg)


# ======================================================================================================================
# office_chair
# ======================================================================================================================
CHAIR_SEED = 5101


def build_office_chair():
    A = L.Atlas("office_chair", 512, seed=CHAIR_SEED)
    A.region("plastic", (0.0, 0.5, 0.5, 1.0), L.gen_plastic("#202226", 0.5), studs=2.0)
    A.region("fabric", (0.5, 0.5, 1.0, 1.0), L.gen_fabric("#2B2E33"), studs=2.0)
    A.region("chrome", (0.0, 0.0, 0.5, 0.5), L.gen_metal(base="#B9BCC0", rough=0.22, metal=1.0, scratches=0.15),
             studs=1.0)
    A.region("rubber", (0.5, 0.0, 1.0, 0.5), L.gen_plastic("#141516", 0.85), studs=1.0)
    idx = A.index()
    mod = L.Module("office_chair", "Office Chair", "prop", "plastic", A, "env_interaction_test_room.png", CHAIR_SEED)
    mod.paint()
    g = L.Geo(idx)
    for k in range(5):
        a = 90 + 72 * k
        ca, sa = math.cos(math.radians(a)), math.sin(math.radians(a))
        g.cbox((0.5 * ca, 0.5 * sa, 0.36), (1.0, 0.16, 0.12), "plastic", chamfer=0.03, rot=rz(a))
        g.cyl((0.95 * ca - 0.06 * sa, 0.95 * sa + 0.06 * ca, 0.14), (0.95 * ca + 0.06 * sa, 0.95 * sa - 0.06 * ca, 0.14),
              0.13, 6, "rubber")
        g.cbox((0.95 * ca, 0.95 * sa, 0.29), (0.1, 0.1, 0.12), "plastic")
    g.cyl((0, 0, 0.3), (0, 0, 0.9), 0.13, 8, "plastic")
    g.cyl((0, 0, 0.9), (0, 0, 1.55), 0.08, 8, "chrome")
    g.cbox((0, 0, 1.55), (0.7, 0.7, 0.14), "plastic", chamfer=0.03)
    g.cbox((0, 0, 1.75), (1.9, 1.85, 0.3), "fabric", chamfer=0.1)
    g.cbox((0, 0.92, 2.2), (0.26, 0.12, 0.75), "plastic", chamfer=0.03)
    g.cbox((0, 1.0, 3.05), (1.75, 0.28, 1.5), "fabric", chamfer=0.1, rot=L.rot_xyz(-8, 0, 0))
    for s in (-1, 1):
        g.cbox((s * 0.95, 0.1, 2.05), (0.12, 0.12, 0.5), "plastic")
        g.cbox((s * 0.95, 0.05, 2.33), (0.22, 0.9, 0.1), "plastic", chamfer=0.03)
    mod.add_part("State0_Intact", g, role="state")
    boxes = [
        L.box((0, 0, 0.25), (2.0, 2.0, 0.5), material="Plastic"),
        L.box((0, 0, 1.05), (0.4, 0.4, 1.1), material="Plastic"),
        L.box((0, 0, 1.75), (1.9, 1.85, 0.4), material="Fabric"),
        L.box((0, 1.0, 3.0), (1.75, 0.3, 1.6), rotation=(-8, 0, 0), material="Fabric"),
    ]
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 0, boxes, effect="none")
    mod.socket("Center", (0, 0, 1.75))
    mod.extra.update(dict(physics=dict(density=0.35, friction=0.4, elasticity=0.05, maxSpeed=40,
                                       note="server-owned, velocity clamped, re-anchored when asleep"),
                          size=[2.0, 2.0, 3.9]))
    return mod


def render_office_chair(mod):
    st = L.Stage(mod)
    L.default_studio(st, 5, (0, 0, 1.8))
    st.floor(0.0)
    st.place("State0_Intact")
    # tipped copy, as it lands in the reference
    st.place("State0_Intact", (3.4, 0.5, 0.9), rot=L.rot_xyz(0, 78, 20), about=(0, 0, 0))
    cam = st.label_cam("Cam_Hero", (-3.5, -8.5, 4.2), (1.6, 0, 1.4), lens=35)
    st.render(cam, "01_hero_upright_tipped.png")
    st.clear()
    st.place("State0_Intact")
    st.collision(mod.states[0]["collision"], (0, 0, 0))
    cam = st.label_cam("Cam_Side", (-20, 0, 1.9), (0, 0, 1.9), ortho=5)
    st.render(cam, "02_side_collision.png")
    cam = st.label_cam("Cam_Top", (0, 0, 20), (0, 0, 0), ortho=3)
    st.render(cam, "03_top_collision.png")
    st.dispose()


# ======================================================================================================================
# desk_office
# ======================================================================================================================
DESK_SEED = 5202
DW, DD, DH = 6.0, 3.0, 3.0


def build_desk_office():
    rng = random.Random(DESK_SEED)
    A = L.Atlas("desk_office", 1024, seed=DESK_SEED)
    A.region("top", (0.0, 0.5, 0.5, 1.0), L.gen_wood(base="#7A5236", dark="#4A2F1C", grain_dir="h", varnish=0.6),
             mode="planar", planar=(0, 1, -DW / 2, -DD / 2, DW / 2, DD / 2))
    A.region("body", (0.5, 0.5, 1.0, 1.0), L.gen_wood(base="#5C3A24", dark="#382214", grain_dir="v"), studs=3.0)
    A.region("drawer", (0.0, 0.0, 0.5, 0.5), L.gen_wood(base="#6E4A30", dark="#3F2818", grain_dir="h"), studs=2.0)
    A.region("splinter", (0.5, 0.25, 1.0, 0.5), L.gen_wood(base="#BE9862", dark="#8E6A3E", raw=True), studs=1.5)
    A.region("metal", (0.5, 0.0, 1.0, 0.25), L.gen_metal(base="#9A9892", rough=0.35), studs=1.0)
    idx = A.index()
    mod = L.Module("desk_office", "Office Desk", "furniture", "wood", A, "env_interaction_test_room.png", DESK_SEED)
    mod.paint()

    def pedestal(g, drawers_open=False):
        g.cbox((-2.1, 0, 1.4), (1.8, 2.8, 2.8), "body", chamfer=0.02)
        for k, (z0, z1) in enumerate(((0.15, 0.95), (1.0, 1.8), (1.85, 2.65))):
            y = -1.43 - (0.0 if not (drawers_open and k == 1) else 0.9)
            g.cbox((-2.1, y, (z0 + z1) / 2), (1.7, 0.06, z1 - z0 - 0.04), "drawer", chamfer=0.015)
            g.cbox((-2.1, y - 0.06, (z0 + z1) / 2 + 0.15), (0.55, 0.06, 0.07), "metal")
            if drawers_open and k == 1:
                g.cbox((-2.1, y + 0.45, z0 + 0.25), (1.6, 0.9, 0.5), "drawer")

    g = L.Geo(idx)
    g.cbox((0, 0, DH - 0.1), (DW, DD, 0.2), "top", chamfer=0.04, regions={"-z": "body"})
    pedestal(g)
    g.cbox((2.9, 0, 1.4), (0.15, 2.8, 2.8), "body", chamfer=0.02)
    g.cbox((0.85, 1.3, 1.9), (3.9, 0.08, 1.6), "body", chamfer=0.01)
    mod.add_part("State0_Intact", g, role="state")

    gb = L.Geo(idx)
    pedestal(gb, drawers_open=True)
    gb.cbox((-1.5, 0, DH - 0.1), (3.0, DD, 0.2), "top", chamfer=0.03, regions={"-z": "body", "+x": "splinter"})
    ang = math.degrees(math.atan2(2.4, 2.9))
    gb.cbox((1.45, 0, 1.6), (3.76, DD, 0.2), "top", rot=L.rot_xyz(0, ang, 0), regions={"-z": "body", "-x": "splinter"})
    gb.cbox((2.4, 0.2, 0.08), (0.15, 2.8, 2.8), "body", rot=L.rot_xyz(0, 88, 6))
    gb.cbox((0.9, 1.5, 0.55), (3.6, 0.08, 1.4), "body", rot=L.rot_xyz(-55, 0, 4))
    for k in range(5):
        c = Vector((rng.uniform(-0.25, 0.25), rng.uniform(-1.4, 1.4), DH - 0.1))
        pts = [c + Vector((rng.uniform(-0.25, 0.25), rng.uniform(-0.2, 0.2), rng.uniform(-0.12, 0.12)))
               for _ in range(7)]
        gb.hull(pts, "splinter")
    mod.add_part("State1_Broken", gb, role="state")

    debris = []
    for k in range(7):
        g = L.Geo(idx)
        L_, W_ = rng.uniform(0.6, 1.4), rng.uniform(0.2, 0.45)
        c = Vector((rng.uniform(-0.6, 2.4), rng.uniform(-1.2, 1.2), rng.uniform(1.6, 2.9)))
        a = math.radians(rng.uniform(0, 180))
        pts = []
        for along in (-0.5, 0.5):
            for across in (-0.5, 0.5):
                for t in (-0.08, 0.08):
                    jag = rng.uniform(-0.1, 0.1)
                    pts.append(c + Vector(((along * L_ + jag) * math.cos(a) - across * W_ * math.sin(a),
                                           (along * L_ + jag) * math.sin(a) + across * W_ * math.cos(a), t)))
        g.hull(pts, "splinter" if k % 2 else "top")
        name = f"Debris_{k + 1:02d}"
        mod.add_debris(name, g)
        debris.append(name)
    intact = [L.box((0, 0, DH - 0.1), (DW, DD, 0.2), material="Wood"),
              L.box((-2.1, 0, 1.4), (1.8, 2.8, 2.8), material="Wood"),
              L.box((2.9, 0, 1.4), (0.15, 2.8, 2.8), material="Wood")]
    broken = [L.box((-2.1, 0, 1.4), (1.8, 2.8, 2.8), material="Wood"),
              L.box((-1.5, 0, DH - 0.1), (3.0, DD, 0.2), material="Wood"),
              L.box((1.45, 0, 1.6), (3.76, DD, 0.2), rotation=(0, ang, 0), material="Wood")]
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 180, intact, effect="splinter")
    mod.add_state("State1_Broken", "Broken", ["State1_Broken"], 0, broken, debris=debris, effect="splinter_large")
    mod.socket("Center", (0, 0, 1.5))
    mod.extra.update(dict(size=[DW, DD, DH]))
    return mod


def render_desk_office(mod):
    st = L.Stage(mod)
    L.default_studio(st, 8, (3.5, 0, 1.5))
    st.floor(0.0)
    st.place("State0_Intact")
    st.place("State1_Broken", (7.5, 0, 0))
    cam = st.label_cam("Cam_Hero", (0.5, -13, 6.5), (3.8, 0, 1.2), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * 7.5, 0, 0))
    cam = st.label_cam("Cam_Front", (3.75, -30, 1.6), (3.75, 0, 1.6), ortho=15)
    st.render(cam, "02_states_front_collision.png")
    st.clear()
    st.place("State1_Broken")
    for d in mod.debris:
        st.place(d, (0, -2.6, -mod.objects[d].location.z + 0.12))
    cam = st.label_cam("Cam_Debris", (-6, -9, 5), (0.5, -1.5, 0.8), lens=32)
    st.render(cam, "03_broken_debris.png")
    st.dispose()


# ======================================================================================================================
# crate_wood
# ======================================================================================================================
CRATE_SEED = 5303
CS = 3.0


def build_crate_wood():
    rng = random.Random(CRATE_SEED)
    A = L.Atlas("crate_wood", 512, seed=CRATE_SEED)
    plank_gen = L.gen_wood(base="#9A7449", dark="#6B4C2C", grain_dir="h", plank=24, varnish=0.0)
    A.region("plank", (0.0, 0.5, 0.5, 1.0), plank_gen, studs=3.0)
    A.region("board", (0.5, 0.5, 1.0, 1.0), L.gen_wood(base="#6E5234", dark="#45321F", grain_dir="v"), studs=3.0)
    A.region("marked", (0.0, 0.0, 0.5, 0.5),
             L.gen_stencil(plank_gen, "#2B2D31", (("slash", 0.18, 0.52, 0.22), ("bar", 0.52, 0.44, 0.86, 0.6))),
             mode="planar", planar=(0, 2, -CS / 2, 0, CS / 2, CS))
    A.region("splinter", (0.5, 0.0, 1.0, 0.5), L.gen_wood(base="#C49B65", dark="#93703F", raw=True), studs=1.5)
    idx = A.index()
    mod = L.Module("crate_wood", "Wooden Crate", "furniture", "wood", A, "map_district_warehouse.png", CRATE_SEED)
    mod.paint()
    h = CS / 2
    e = 0.22

    def edge_boards(g, skip_top=False, heights=None):
        for sx in (-1, 1):
            for sy in (-1, 1):
                zt = CS if heights is None else heights[(sx, sy)]
                g.cbox((sx * (h - e / 2), sy * (h - e / 2), zt / 2), (e, e, zt), "board", chamfer=0.02)
        for sy in (-1, 1):
            for z in ((e / 2,) if skip_top else (e / 2, CS - e / 2)):
                g.cbox((0, sy * (h - e / 2), z), (CS - 2 * e, e, e), "board", chamfer=0.02)
        for sx in (-1, 1):
            for z in ((e / 2,) if skip_top else (e / 2, CS - e / 2)):
                g.cbox((sx * (h - e / 2), 0, z), (e, CS - 2 * e, e), "board", chamfer=0.02)

    g = L.Geo(idx)
    g.cbox((0, 0, h), (CS - 0.16, CS - 0.16, CS - 0.04), "plank", regions={"-y": "marked"})
    edge_boards(g)
    mod.add_part("State0_Intact", g, role="state")

    gb = L.Geo(idx)
    gb.cbox((0, 0, 0.1), (CS - 0.16, CS - 0.16, 0.2), "plank")
    edge_boards(gb, skip_top=True, heights={(-1, -1): 0.9, (1, -1): 0.45, (-1, 1): 1.3, (1, 1): 0.7})
    gb.cbox((0, -CS + 0.1, 0.06), (CS - 0.3, CS - 0.4, 0.1), "marked", rot=L.rot_xyz(0, 0, 7))
    gb.cbox((CS - 0.2, 0.3, 0.16), (CS - 0.5, CS - 0.6, 0.1), "plank", rot=L.rot_xyz(4, 0, -12))
    for k in range(4):
        c = Vector((rng.uniform(-1.0, 1.0), rng.uniform(-1.0, 1.0), 0.28))
        a = rng.uniform(0, math.pi)
        gb.cbox(c, (2.2, 0.45, 0.08), "plank", rot=L.rot_xyz(rng.uniform(-6, 6), rng.uniform(-6, 6), math.degrees(a)))
    for k in range(4):
        c = Vector((rng.choice((-1.3, 1.3)), rng.choice((-1.3, 1.3)), rng.uniform(0.4, 1.0)))
        pts = [c + Vector((rng.uniform(-0.15, 0.15), rng.uniform(-0.15, 0.15), rng.uniform(-0.1, 0.35)))
               for _ in range(6)]
        gb.hull(pts, "splinter")
    mod.add_part("State1_Broken", gb, role="state")

    debris = []
    for k in range(7):
        g = L.Geo(idx)
        c = Vector((rng.uniform(-1.0, 1.0), rng.uniform(-1.0, 1.0), rng.uniform(0.8, 2.6)))
        a = rng.uniform(0, math.pi)
        length = rng.uniform(1.2, 2.6)
        pts = []
        for along in (-0.5, 0.5):
            jag = rng.uniform(-0.15, 0.15)
            for across in (-0.22, 0.22):
                for t in (-0.04, 0.04):
                    pts.append(c + Vector(((along * length + jag) * math.cos(a) - across * math.sin(a),
                                           (along * length + jag) * math.sin(a) + across * math.cos(a), t)))
        g.hull(pts, "plank")
        name = f"Debris_{k + 1:02d}"
        mod.add_debris(name, g)
        debris.append(name)
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 90, [L.box((0, 0, h), (CS, CS, CS), material="Wood")],
                  effect="splinter")
    mod.add_state("State1_Broken", "Broken", ["State1_Broken"], 0,
                  [L.box((0, 0, 0.2), (CS, CS, 0.4), material="Wood")], debris=debris, effect="splinter_large")
    mod.socket("Center", (0, 0, h))
    mod.extra.update(dict(size=[CS, CS, CS]))
    return mod


def render_crate_wood(mod):
    st = L.Stage(mod)
    L.default_studio(st, 6, (2.5, 0, 1.2))
    st.floor(0.0)
    st.place("State0_Intact")
    st.place("State1_Broken", (5.5, 0, 0))
    cam = st.label_cam("Cam_Hero", (-1.0, -10.5, 5.5), (2.9, 0, 1.0), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * 5.5, 0, 0))
    cam = st.label_cam("Cam_Front", (2.75, -30, 1.5), (2.75, 0, 1.5), ortho=10)
    st.render(cam, "02_states_front_collision.png")
    st.clear()
    st.place("State1_Broken")
    for d in mod.debris:
        st.place(d, (0, -3.2, -mod.objects[d].location.z + 0.06))
    cam = st.label_cam("Cam_Debris", (-4.5, -9, 5), (0, -1.6, 0.5), lens=32)
    st.render(cam, "03_broken_debris.png")
    st.dispose()
