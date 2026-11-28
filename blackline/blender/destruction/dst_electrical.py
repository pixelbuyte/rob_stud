"""Electrical: light_switch (plate + rocker Toggle) and ceiling_lamp (hanging fluorescent fixture)."""
import math
import random

from mathutils import Vector

import dst_lib as L


# ======================================================================================================================
# light_switch: origin at the bottom-centre of the plate's back face (the wall surface); the plate faces -Y.
# ======================================================================================================================
SW_SEED = 7101
PLATE_W, PLATE_H, PLATE_T = 0.45, 0.7, 0.06
TOGGLE_PIVOT = (0.0, -PLATE_T, PLATE_H / 2)


def build_light_switch():
    A = L.Atlas("light_switch", 256, seed=SW_SEED)
    A.region("plate", (0.0, 0.5, 1.0, 1.0), L.gen_plastic("#E2DFD6", 0.45, speck=0.002), studs=0.8)
    A.region("toggle", (0.0, 0.0, 0.5, 0.5), L.gen_plastic("#D9D5CA", 0.35), studs=0.4)
    A.region("screw", (0.5, 0.0, 1.0, 0.5), L.gen_metal(base="#A9A69E", rough=0.3), studs=0.2)
    idx = A.index()
    mod = L.Module("light_switch", "Light Switch", "switch", "plastic", A, "env_interaction_test_room.png", SW_SEED,
                   origin_note="bottom-centre of the plate's back face, on the wall surface")
    mod.paint()
    g = L.Geo(idx)
    g.cbox((0, -PLATE_T / 2, PLATE_H / 2), (PLATE_W, PLATE_T, PLATE_H), "plate", chamfer=0.015)
    g.cbox((0, -PLATE_T - 0.01, PLATE_H / 2), (0.2, 0.02, 0.32), "plate")  # rocker surround
    for z in (0.1, PLATE_H - 0.1):
        g.cyl((0, -PLATE_T, z), (0, -PLATE_T - 0.012, z), 0.025, 6, "screw")
    mod.add_part("Plate", g, role="static")
    t = L.Geo(idx)
    t.cbox((0, -PLATE_T - 0.045, PLATE_H / 2), (0.15, 0.07, 0.27), "toggle", chamfer=0.02)
    mod.add_part("Toggle", t, pivot=TOGGLE_PIVOT, role="moving")
    mod.add_state("State0_Default", "Default", ["Plate", "Toggle"], 0,
                  [L.box((0, -0.05, PLATE_H / 2), (0.55, 0.1, 0.8), collide=False, material="SmoothPlastic")],
                  effect="none")
    mod.socket("Center", (0, -PLATE_T, PLATE_H / 2))
    mod.socket("Prompt", (0, -0.35, PLATE_H / 2))
    mod.extra.update(dict(toggle=dict(part="Toggle", pivot=list(TOGGLE_PIVOT), axis=[1, 0, 0], onAngle=14,
                                      offAngle=-14, time=0.08),
                          size=[PLATE_W, PLATE_T, PLATE_H]))
    return mod


def render_light_switch(mod):
    st = L.Stage(mod)
    L.default_studio(st, 1.2, (0.4, 0, 0.35))
    wall = st.floor(0.0, size=20, color="#7E7C77")
    wall.rotation_euler = (math.radians(90), 0, 0)
    rot_on = L.rot_xyz(14, 0, 0)
    rot_off = L.rot_xyz(-14, 0, 0)
    st.place("Plate")
    st.place("Toggle", rot=rot_off, about=TOGGLE_PIVOT)
    st.place("Plate", (0.8, 0, 0))
    st.place("Toggle", (0.8, 0, 0), rot=rot_on, about=TOGGLE_PIVOT)
    cam = st.label_cam("Cam_Hero", (-0.6, -2.4, 1.0), (0.4, 0, 0.35), lens=50)
    st.render(cam, "01_hero_off_on.png")
    cam = st.label_cam("Cam_Side", (-6, -0.06, 0.35), (0, -0.06, 0.35), ortho=1.2)
    st.render(cam, "02_rig_toggle_side.png")
    st.dispose()


# ======================================================================================================================
# ceiling_lamp: origin at the ceiling mount (top centre, z = 0); the fixture hangs below it.
# ======================================================================================================================
LAMP_SEED = 7202
LL, LWD = 4.2, 0.8
HZ = -1.0  # housing centre height below the mount
TUBE_Z = HZ - 0.2
ROD_X = 1.6


def housing(g, broken=False):
    from mathutils import Matrix
    start = len(g.bm.faces)
    g.cbox((0, 0, HZ + 0.06), (LL, 0.35, 0.12), "housing", chamfer=0.02)
    for s in (-1, 1):
        g.cbox((0, s * 0.3, HZ - 0.04), (LL, 0.36, 0.04), "reflector", rot=L.rot_xyz(s * 38, 0, 0))
    for sx in (-1, 1):
        g.cbox((sx * (LL / 2 - 0.05), 0, HZ - 0.06), (0.1, 0.75, 0.3), "housing", chamfer=0.015)
    if broken:
        for sx in (-1, 1):
            for sy in (-1, 1):
                g.cyl((sx * (LL / 2 - 0.12), sy * 0.17, TUBE_Z), (sx * (LL / 2 - 0.42), sy * 0.17, TUBE_Z + 0.03 * sy),
                      0.07, 6, "tube_dead")
    return start


def build_ceiling_lamp():
    from mathutils import Matrix
    rng = random.Random(LAMP_SEED)
    A = L.Atlas("ceiling_lamp", 512, seed=LAMP_SEED)
    A.region("housing", (0.0, 0.5, 0.5, 1.0), L.gen_metal(base="#C9C8C2", rough=0.45, metal=0.3, paint=True),
             studs=2.0)
    A.region("reflector", (0.5, 0.5, 1.0, 1.0), L.gen_metal(base="#E8E8E4", rough=0.2, metal=0.8), studs=2.0)
    A.region("rod", (0.0, 0.0, 0.5, 0.5), L.gen_metal(base="#55585D", rough=0.5), studs=1.0)
    A.region("tube_dead", (0.5, 0.0, 1.0, 0.5), L.gen_glass(tint="#D8DCE0", alpha=1.0), studs=1.0)
    idx = A.index()
    mod = L.Module("ceiling_lamp", "Ceiling Lamp", "lamp", "glass", A, "env_interaction_test_room.png", LAMP_SEED,
                   origin_note="ceiling mount, top centre (z = 0 is the ceiling plane)")
    mod.paint()
    g = L.Geo(idx)
    housing(g)
    for sx in (-1, 1):
        g.cyl((sx * ROD_X, 0, 0), (sx * ROD_X, 0, HZ + 0.12), 0.03, 6, "rod")
        g.cyl((sx * ROD_X, 0, 0), (sx * ROD_X, 0, -0.05), 0.14, 8, "rod")
    mod.add_part("State0_Intact", g, role="state")

    tube = L.Geo(idx)
    for sy in (-1, 1):
        tube.cyl((-(LL / 2 - 0.12), sy * 0.17, TUBE_Z), (LL / 2 - 0.12, sy * 0.17, TUBE_Z), 0.07, 8, "tube_dead")
    glow = L.make_material("M_ceiling_lamp_Glow", None, flat=("#EEF4FF", 0.3, 0.0), emission="#EEF4FF",
                           emission_strength=6.0)
    mod.add_part("Tube", tube, material=glow, role="glow", glowColor=[236, 244, 255], textured=False)

    # broken: the right-hand rod snapped, the housing swings down about the left rod's foot
    gb = L.Geo(idx)
    housing(gb, broken=True)
    hinge = Vector((-ROD_X, 0, HZ + 0.12))
    M = Matrix.Translation(hinge) @ Matrix.Rotation(math.radians(24), 4, "Y") @ Matrix.Translation(-hinge)
    gb.transform(M)
    gb.cyl((-ROD_X, 0, 0), (-ROD_X, 0, HZ + 0.12), 0.03, 6, "rod")
    gb.cyl((ROD_X, 0, 0), (ROD_X + 0.05, 0, -0.32), 0.03, 6, "rod")
    for sx in (-1, 1):
        gb.cyl((sx * ROD_X, 0, 0), (sx * ROD_X, 0, -0.05), 0.14, 8, "rod")
    mod.add_part("State1_Broken", gb, role="state")
    debris = []
    for k in range(5):
        g = L.Geo(idx)
        x = rng.uniform(-1.6, 1.6)
        sy = rng.choice((-1, 1))
        g.cyl((x, sy * 0.17, TUBE_Z), (x + rng.uniform(0.2, 0.5), sy * 0.17, TUBE_Z), 0.07, 6, "tube_dead")
        name = f"Debris_{k + 1:02d}"
        mod.add_debris(name, g)
        debris.append(name)
    mod.add_state("State0_Intact", "Intact", ["State0_Intact", "Tube"], 20,
                  [L.box((0, 0, HZ - 0.08), (LL + 0.1, 0.9, 0.5), collide=False, material="Glass")],
                  effect="glass_shatter")
    mod.add_state("State1_Broken", "Broken", ["State1_Broken"], 0, [], debris=debris, effect="sparks")
    mod.socket("Mount", (0, 0, 0))
    mod.socket("Light", (0, 0, TUBE_Z - 0.15))
    mod.extra.update(dict(light=dict(socket="Light", position=[0, 0, round(TUBE_Z - 0.15, 4)], kind="SurfaceLight", range=26, brightness=2.2,
                                     color=[236, 244, 255], face="Bottom"),
                          size=[LL, LWD, 1.3]))
    return mod


def render_ceiling_lamp(mod):
    st = L.Stage(mod)
    L.default_studio(st, 6, (2.8, 0, -1.0))
    st.floor(-6.0)
    st.place("State0_Intact")
    st.place("Tube")
    st.place("State1_Broken", (6.0, 0, 0))
    cam = st.label_cam("Cam_Hero", (0.5, -9.5, -3.2), (3.0, 0, -1.0), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * 6.0, 0, 0))
    cam = st.label_cam("Cam_Front", (3.0, -30, -0.8), (3.0, 0, -0.8), ortho=11)
    st.render(cam, "02_states_front_collision.png")
    st.dispose()
