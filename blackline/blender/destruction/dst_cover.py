"""barrier_cover (modular concrete cover, orange hazard stripes) and security_camera (wall mount + pan head).

Reference: the user's BLACKLINE production sheet, panels "Destructible Cover (Modular)" and "Security Camera".
barrier_cover    State0_Intact / State1_Damaged / State2_Destroyed, 5 debris chunks. Physics per the sheet: anchored
                 while standing; on Destroyed the game spawns the Debris_NN chunks as dynamic parts (rig "physics").
security_camera  Mount (static) + head states State0_Intact / State1_Broken with their pivot on the pan joint; one
                 material; sockets LED, Lens, PanPivot; rig "pan" drives the sweep.
"""
import math
import random

from mathutils import Matrix, Vector

import dst_lib as L
import dst_industrial as I

# ======================================================================================================================
# barrier_cover
# ======================================================================================================================
CL, CH = 5.5, 2.4
CPROF = [(-0.82, 0.0), (0.82, 0.0), (0.84, 0.05), (0.84, 0.22), (0.62, 0.62), (0.5, 0.8), (0.34, CH - 0.08),
         (0.28, CH), (-0.28, CH), (-0.34, CH - 0.08), (-0.5, 0.8), (-0.62, 0.62), (-0.84, 0.22), (-0.84, 0.05)]


def gen_cover():
    pl = (-CL / 2, 0.0, CL / 2, CH)

    def g(w, h, seed):
        out = L.gen_concrete(base="#9C9890", streaks=0.6, pits=0.014, stain=0.5)(w, h, seed)
        alb = out["albedo"]
        import numpy as np
        uu = np.linspace(pl[0], pl[2], w)[None, :].repeat(h, 0)
        vv = np.linspace(pl[3], pl[1], h)[:, None].repeat(w, 1)
        band = (vv > 0.95) & (vv < 1.55)
        stripe = (np.floor((uu - vv * 0.9) / 0.45) % 2) == 0
        wear = L.tg.u01(L.noise(w, h, seed + 7, beta=1.4, fmin=10)) > 0.22
        m = band & stripe & wear
        alb[m] = L.hexc("#E4661C") * (0.9 + 0.1 * L.tg.u01(L.noise(w, h, seed + 8, beta=2.0, fmin=4))[m][:, None])
        alb *= (1 - 0.3 * np.clip(1 - vv / 0.5, 0, 1))[..., None]
        return out
    return g


def segmented_prism(g, x0, x1, segs, rng, noise=0.025, jag_top=None):
    """CPROF extruded along X in `segs` slices with worn, slightly uneven faces (closed for the booleans).
    jag_top=(z_cut, amp): truncate the profile at z_cut with a jagged top (the destroyed stub)."""
    prof = CPROF
    if jag_top:
        zc = jag_top[0]
        prof = [(y, min(z, zc)) for y, z in CPROF if z <= zc] + [(0.5, zc), (-0.5, zc)]
        prof = [(-0.82, 0.0), (0.82, 0.0), (0.84, 0.22), (0.62, min(0.62, zc)), (0.56, zc), (-0.56, zc),
                (-0.62, min(0.62, zc)), (-0.84, 0.22)]
    rings = []
    for i in range(segs + 1):
        x = x0 + (x1 - x0) * i / segs
        end = i in (0, segs)
        ring = []
        for k, (y, z) in enumerate(prof):
            dy = 0.0 if end or z < 0.01 else rng.uniform(-noise, noise) * (1 if y > 0 else -1)
            dz = 0.0
            if jag_top and z >= jag_top[0] - 1e-6:
                dz = rng.uniform(-jag_top[1], jag_top[1] * 0.4) if not end else -jag_top[1] * 0.3
            ring.append(g.bm.verts.new((x, y + dy, z + dz)))
        rings.append(ring)
    faces = []
    n = len(prof)
    for a, b in zip(rings, rings[1:]):
        for k in range(n):
            j = (k + 1) % n
            faces.append(g.bm.faces.new((a[k], a[j], b[j], b[k])))
    g.tag(faces, "side")
    caps = [g.bm.faces.new(list(reversed(rings[0]))), g.bm.faces.new(rings[-1])]
    g.tag(caps, "end")
    import bmesh
    bmesh.ops.recalc_face_normals(g.bm, faces=faces + caps)


def cut_chunks(idx, base, clouds, x0, x1):
    """Per-chunk exact booleans (skip any cut that guts the piece), cut faces -> 'core'."""
    out = base
    for pts in clouds:
        keep = out.bm.copy()
        cut = L.Geo(idx)
        cut.hull(pts, "core")
        res = L.boolean_subtract(out, cut)
        xs = [v.co.x for v in res.bm.verts]
        if len(xs) >= 8 and (max(xs) - min(xs)) > 0.9 * (x1 - x0):
            out = res
        else:
            res.bm.free()
            out = L.Geo(idx)
            out.bm.free()
            out.bm = keep
            out.rl = keep.faces.layers.int.get("rgn")
    rl = out.bm.faces.layers.int.get("rgn")
    for f in out.bm.faces:  # faces the cutters made are not on the slice grid's outer skin: mark as broken core
        if f[rl] == idx["side"] and all(abs(v.co.x - x0) > 1e-4 and abs(v.co.x - x1) > 1e-4 for v in f.verts):
            c = f.calc_center_median()
            inside = abs(c.y) < 0.2 and 0.05 < c.z < CH - 0.05
            if inside:
                f[rl] = idx["core"]
    return out


def build_barrier_cover():
    seed = 9101
    rng = random.Random(seed)
    A = L.Atlas("barrier_cover", 1024, seed=seed)
    A.region("side", (0.0, 0.5, 1.0, 1.0), gen_cover(), mode="planar", planar=(0, 2, -CL / 2, 0.0, CL / 2, CH))
    A.region("end", (0.0, 0.25, 0.25, 0.5), L.gen_concrete(base="#938F87"), studs=2.0)
    A.region("core", (0.25, 0.25, 0.5, 0.5), L.gen_core(), studs=1.5)
    A.region("rebar", (0.5, 0.25, 0.75, 0.5), L.gen_metal(base="#5A3B2A", rust=0.85, rough=0.7, metal=0.6), studs=1.0)
    A.region("steel", (0.75, 0.25, 1.0, 0.5), L.gen_metal(base="#55585C", rust=0.35, rough=0.5), studs=1.0)
    idx = A.index()
    mod = L.Module("barrier_cover", "Destructible Cover (Modular)", "cover", "concrete", A,
                   "user sheet: Destructible Cover (Modular)", seed)
    mod.paint()

    def hardware(g, broken=False):
        for x in (() if broken else (-1.6, 1.6)):                                # lifting loops (gone when destroyed)
            g.cyl((x - 0.2, 0, CH), (x - 0.2, 0, CH + 0.2), 0.045, 8, "steel")
            g.cyl((x - 0.2, 0, CH + 0.2), (x + 0.2, 0, CH + 0.2), 0.045, 8, "steel")
            g.cyl((x + 0.2, 0, CH + 0.2), (x + 0.2, 0, CH), 0.045, 8, "steel")
        for s in (-1, 1):                                                        # modular joint pins at the ends
            if not broken:                                                        # upper pin sits above the stub
                g.cyl((s * CL / 2, 0, 1.2), (s * (CL / 2 + 0.14), 0, 1.2), 0.09, 10, "steel")
            g.cyl((s * CL / 2, 0, 0.45), (s * (CL / 2 + 0.14), 0, 0.45), 0.09, 10, "steel")

    def chips(n, x0, x1):
        out = []
        for k in range(n):
            x = rng.uniform(x0 + 0.3, x1 - 0.3)
            e = rng.choice(((0.28, CH), (-0.28, CH), (0.84, 0.22), (-0.84, 0.22), (0.56, 0.75), (-0.56, 0.75)))
            c = Vector((x, e[0], e[1]))
            s = rng.uniform(0.2, 0.38)
            out.append([c + Vector((rng.uniform(-s, s) * 1.5, rng.uniform(-s, s), rng.uniform(-s, s)))
                        for _ in range(8)])
        return out

    g0 = L.Geo(idx)
    segmented_prism(g0, -CL / 2, CL / 2, 40, rng)
    hardware(g0)
    mod.add_part("State0_Intact", g0, role="state")

    g1 = L.Geo(idx)
    segmented_prism(g1, -CL / 2, CL / 2, 40, rng)
    g1 = cut_chunks(idx, g1, chips(9, -CL / 2, CL / 2), -CL / 2, CL / 2)
    hardware(g1)
    mod.add_part("State1_Damaged", g1, role="state")

    g2 = L.Geo(idx)
    segmented_prism(g2, -CL / 2, CL / 2, 24, rng, jag_top=(0.7, 0.28))
    for k in range(7):                                                           # exposed rebar
        x = -2.2 + 0.72 * k
        y = rng.choice((-0.3, 0.3))
        p0 = Vector((x, y, 0.5))
        p1 = p0 + Vector((rng.uniform(-0.3, 0.3), rng.uniform(-0.25, 0.25), rng.uniform(0.6, 1.1)))
        g2.cyl(p0, p1, 0.04, 4, "rebar")
    for k in range(9):                                                           # rubble on the floor
        I.chunk(g2, rng, (rng.uniform(-2.6, 2.6), rng.choice((-1, 1)) * rng.uniform(0.9, 1.6), 0.1),
                (rng.uniform(0.15, 0.32), rng.uniform(0.12, 0.28), 0.1), "core")
    hardware(g2, broken=True)
    mod.add_part("State2_Destroyed", g2, role="state")

    debris = []
    for k in range(5):
        g = L.Geo(idx)
        I.chunk(g, rng, (-2.2 + 1.1 * k, rng.uniform(-0.3, 0.3), rng.uniform(1.0, 1.9)),
                (rng.uniform(0.3, 0.5), rng.uniform(0.25, 0.4), rng.uniform(0.25, 0.4)), "core")
        name = f"Debris_{k + 1:02d}"
        mod.add_debris(name, g)
        debris.append(name)
    full = [L.box((0, 0, 0.4), (CL, 1.68, 0.8), material="Concrete"),
            L.box((0, 0, 1.6), (CL, 0.9, 1.6), material="Concrete")]
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 320, full, effect="dust_small")
    mod.add_state("State1_Damaged", "Damaged", ["State1_Damaged"], 420, [dict(b) for b in full], debris=debris[:2],
                  effect="dust")
    mod.add_state("State2_Destroyed", "Destroyed", ["State2_Destroyed"], 0,
                  [L.box((0, 0, 0.35), (CL, 1.68, 0.7), material="Concrete")], debris=debris[2:],
                  effect="dust_large")
    mod.socket("Center", (0, 0, CH / 2))
    mod.socket("JointL", (-CL / 2 - 0.14, 0, 1.2))
    mod.socket("JointR", (CL / 2 + 0.14, 0, 1.2))
    mod.extra.update(dict(size=[CL, 1.68, CH], cover=dict(height=CH, destroyedHeight=0.7),
                          physics=dict(anchored=True, onDestroy="spawn every Debris_NN listed by the state as dynamic "
                                       "parts (server-owned, CanCollide on, cleaned up after ~8 s)",
                                       chunkMassPerStud3=0.6),
                          modular=dict(length=CL, joints=["JointL", "JointR"],
                                       note="place end to end every 5.5 studs; the pins interlock")))
    return mod


def render_barrier_cover(mod):
    def extra(st):
        st.place("State2_Destroyed")
        for k, d in enumerate(mod.debris):
            st.place(d, (-1.5 + 0.8 * k - mod.objects[d].location.x, -2.0, -mod.objects[d].location.z + 0.25))
        cam = st.label_cam("Cam_Destroyed", (-3.5, -7.5, 4.0), (0, -0.8, 0.6), lens=32)
        st.render(cam, "03_destroyed_debris.png")
    I.render_states(mod, 6.5, 1.3, 6.5, extra, cam_dist=1.6)


# ======================================================================================================================
# security_camera: origin = centre of the back plate on the wall surface (front -Y); the head pans about the joint
# ======================================================================================================================
JOINT = (0.0, -0.62, 0.0)


def build_security_camera():
    seed = 9202
    rng = random.Random(seed)
    A = L.Atlas("security_camera", 512, seed=seed)
    A.region("housing", (0.0, 0.5, 0.5, 1.0), L.gen_metal(base="#3B3E44", rough=0.45, metal=0.5, paint=True,
                                                           scratches=0.25), studs=1.0)
    A.region("dark", (0.5, 0.5, 1.0, 1.0), L.gen_plastic("#141518", 0.4), studs=1.0)
    A.region("dome", (0.0, 0.0, 0.5, 0.5), L.gen_plastic("#0B0C0E", 0.12), studs=0.6)
    A.region("metal", (0.5, 0.0, 1.0, 0.5), L.gen_metal(base="#8A8D92", rough=0.35, metal=0.9), studs=0.6)
    idx = A.index()
    mod = L.Module("security_camera", "Security Camera", "electrical", "metal", A, "user sheet: Security Camera",
                   seed, origin_note="centre of the back plate on the wall surface; head states pivot on the pan joint")
    mod.paint()

    gm = L.Geo(idx)
    gm.cbox((0, -0.03, 0), (0.5, 0.06, 0.62), "housing", chamfer=0.02)
    for x in (-0.17, 0.17):
        for z in (-0.22, 0.22):
            gm.cyl((x, -0.06, z), (x, -0.075, z), 0.025, 6, "metal")
    gm.cbox((0, -0.33, 0.08), (0.14, 0.56, 0.12), "housing", chamfer=0.025)      # arm
    gm.cyl((0, JOINT[1], 0.02), (0, JOINT[1], 0.14), 0.09, 12, "metal")          # joint collar
    mod.add_part("Mount", gm, role="static")

    def head(g, broken=False):
        R = Matrix.Identity(3)
        g.cyl((0, JOINT[1], -0.0), (0, JOINT[1], -0.08), 0.07, 10, "metal")      # swivel
        g.cbox((0, JOINT[1] - 0.25, -0.24), (0.42, 0.8, 0.32), "housing", chamfer=0.04)
        g.cbox((0, JOINT[1] - 0.3, -0.06), (0.48, 0.9, 0.04), "housing", chamfer=0.01)   # sun shade
        g.cbox((0, JOINT[1] - 0.66, -0.24), (0.36, 0.04, 0.26), "dark")          # front bezel
        g.cyl((0, JOINT[1] - 0.66, -0.24), (0, JOINT[1] - 0.72, -0.24), 0.1, 14, "dark")
        g.cyl((0, JOINT[1] - 0.72, -0.24), (0, JOINT[1] - 0.73, -0.24), 0.075, 14, "dome")   # lens glass
        # dome under the housing (low-poly hemisphere)
        c = Vector((0, JOINT[1] - 0.2, -0.4))
        rings = []
        for i in range(5):
            phi = math.pi / 2 * i / 4
            r = 0.17 * math.cos(phi)
            z = -0.17 * math.sin(phi)
            if broken and i >= 3:
                r *= 0.8
            rings.append([g.bm.verts.new(c + Vector((r * math.cos(2 * math.pi * k / 12),
                                                    r * math.sin(2 * math.pi * k / 12), z))) for k in range(12)])
        fs = []
        for a, b in zip(rings, rings[1:]):
            for k in range(12):
                j = (k + 1) % 12
                fs.append(g.bm.faces.new((a[k], a[j], b[j], b[k])))
        fs.append(g.bm.faces.new(list(reversed(rings[0]))))
        fs.append(g.bm.faces.new(rings[-1]))
        g.tag(fs, "dome")
        import bmesh
        bmesh.ops.recalc_face_normals(g.bm, faces=fs)

    gi = L.Geo(idx)
    head(gi)
    mod.add_part("State0_Intact", gi, pivot=JOINT, role="moving", attach="Head")
    gb = L.Geo(idx)
    head(gb, broken=True)
    for k in range(4):                                                            # cracked shell fragments
        I.chunk(gb, rng, (rng.uniform(-0.15, 0.15), JOINT[1] - 0.2 + rng.uniform(-0.1, 0.1), -0.42),
                (0.05, 0.05, 0.04), "dome")
    gb.cyl((0.05, JOINT[1] - 0.2, -0.56), (0.12, JOINT[1] - 0.3, -0.85), 0.012, 4, "metal")   # dangling wire
    M = (Matrix.Translation(JOINT) @ Matrix.Rotation(math.radians(18), 4, "Z") @
         Matrix.Rotation(math.radians(-32), 4, "X") @ Matrix.Translation(-Vector(JOINT)))
    gb.transform(M)
    mod.add_part("State1_Broken", gb, pivot=JOINT, role="moving", attach="Head")
    debris = []
    for k in range(3):
        g = L.Geo(idx)
        I.shard(g, rng, (rng.uniform(-0.12, 0.12), JOINT[1] - 0.2, -0.45), 0.07, 0.02, "dome")
        mod.add_debris(f"Debris_{k + 1:02d}", g)
        debris.append(f"Debris_{k + 1:02d}")
    mount_box = L.box((0, -0.3, 0.05), (0.5, 0.6, 0.62), material="Metal")
    head_box = L.box((0, JOINT[1] - 0.3, -0.27), (0.5, 0.95, 0.5), attach="Head", collide=False, material="Metal")
    mod.add_state("State0_Intact", "Intact", ["Mount", "State0_Intact"], 25, [mount_box, head_box], effect="sparks")
    mod.add_state("State1_Broken", "Broken", ["Mount", "State1_Broken"], 0, [dict(mount_box)], debris=debris,
                  effect="sparks")
    mod.socket("PanPivot", JOINT)
    mod.socket("Lens", (0, JOINT[1] - 0.74, -0.24))
    mod.socket("LED", (0.13, JOINT[1] - 0.69, -0.14))
    mod.extra.update(dict(
        size=[0.5, 1.4, 1.0],
        pan=dict(part="State0_Intact", pivot=list(JOINT), axis=[0, 0, 1], minAngle=-60, maxAngle=60,
                 degreesPerSecond=25, pauseSeconds=1.5, note="sweep the head about PanPivot; stops when Broken"),
        led=dict(socket="LED", color=[255, 40, 40], blinkSeconds=1.0, offWhen="State1_Broken"),
    ))
    return mod


def render_security_camera(mod):
    def extra(st):
        for ang in (-45, 0, 45):
            st.place("Mount", (ang / 30.0, 0, 1.5))
            st.place("State0_Intact", (ang / 30.0, 0, 1.5), rot=L.rot_xyz(0, 0, ang), about=JOINT)
        cam = st.label_cam("Cam_Pan", (-0.4, -4.2, 0.3), (0, -0.6, 1.3), lens=35)
        st.render(cam, "03_rig_pan_sweep.png")
    I.render_states(mod, 1.4, 1.4, 2.4, extra, cam_dist=2.2, lift=1.5)
