"""Blacksite texture library: weathered industrial PBR sets, all procedural and seamlessly tiling.

Each recipe returns (albedo rgb, height in studs, roughness, metalness[, alpha]) and is written as
textures/T_<Name>_{Color,Normal,ORM}.png. STUDS = how many studs one texture repeat covers (must match the
material's "tile" in bs_materials.MATERIALS so texel density and physical detail sizes are right).
"""

import numpy as np

from gemkit import texgen as tg

N = 1024


def _streaks(n, seed, strength=1.0):
    """Vertical rain/drip streaks (std-1)."""
    return tg.fbm(n, seed, beta=2.2, fmin=2, aniso=(1.0, 7.0)) * strength


def concrete_wall(n=N):
    """Tilt-up concrete panel: mottled grey, drip streaks, pits, form-tie holes; 8 studs per repeat."""
    studs = 8
    u, v = tg.grid(n)
    mott = tg.fbm(n, 11, beta=2.4, fmin=1)
    fine = tg.fbm(n, 12, beta=1.2, fmin=40)
    streak = _streaks(n, 13)
    stains = tg.smoothstep(0.6, 1.8, tg.fbm(n, 14, beta=3.0, fmin=1))
    pits = tg.speckle(n, 15, 0.004, 2)
    ties = (tg.lines_mask(u, 0.25, 0.012) * tg.lines_mask(v, 0.25, 0.012))   # form ties every 2 studs
    alb = tg.tint((0.56, 0.555, 0.53), mott, 0.07)
    alb = tg.mix(alb, alb * 0.88, tg.u01(streak, -1, 2.5) * 0.7)
    alb = tg.mix(alb, alb * np.array([0.78, 0.76, 0.70]), stains * 0.8)
    alb = alb * (1 + 0.04 * fine[..., None])
    alb = tg.mix(alb, alb * 0.45, np.clip(pits + ties, 0, 1))
    height = 0.006 * fine - 0.05 * pits - 0.06 * ties + 0.01 * mott
    rough = np.clip(0.88 + 0.06 * fine - 0.12 * stains, 0, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def concrete_ground(n=N, seed=20, dark=False, polished=False):
    """Yard slab / warehouse floor: faint saw-cut joints on the 16-stud repeat, cracks, broad grime variation and
    small oil stains. Warm grey-beige like the reference; joints kept subtle so the grid does not dominate."""
    studs = 16
    u, v = tg.grid(n)
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    broad = tg.fbm(n, seed + 5, beta=3.4, fmin=1)          # large soft grime zones
    fine = tg.fbm(n, seed + 1, beta=1.1, fmin=60)
    crk = tg.cracks(n, seed + 2, count=18, width=1.4, coverage=0.55 if not polished else 0.75)
    oil = tg.smoothstep(1.5, 2.6, tg.fbm(n, seed + 3, beta=3.2, fmin=1)) * 0.7
    oil2 = tg.smoothstep(2.0, 2.9, tg.fbm(n, seed + 4, beta=2.2, fmin=3)) * 0.7
    joint = np.clip(tg.lines_mask(u, 0.5, 0.0028) + tg.lines_mask(v, 0.5, 0.0028), 0, 1)  # every 8 studs
    # neutral grey concrete with only a hint of warmth (a full beige read as dirt); grime varies broadly but softly
    base = (0.43, 0.42, 0.40) if not dark else (0.34, 0.33, 0.31)
    if polished:
        base = (0.38, 0.37, 0.35)
    alb = tg.tint(base, mott, 0.06)
    alb = alb * (1 + 0.07 * broad[..., None]) * (1 + 0.05 * fine[..., None])
    alb = tg.mix(alb, alb * np.array([0.86, 0.84, 0.80]), tg.smoothstep(0.6, 2.0, broad) * 0.4)
    alb = tg.mix(alb, alb * 0.62, np.clip(oil * 0.6 + oil2 * 0.4, 0, 1))
    alb = tg.mix(alb, alb * 0.45, np.clip(crk, 0, 1))
    alb = tg.mix(alb, alb * 0.62, joint)
    height = 0.004 * fine - 0.05 * crk - 0.04 * joint + 0.008 * mott
    rough = np.clip((0.86 if not polished else 0.6) + 0.05 * fine - 0.35 * oil, 0.15, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def asphalt(n=N):
    """Worn asphalt: aggregate, patched repairs, cracks, damp patches (lower roughness)."""
    studs = 16
    mott = tg.fbm(n, 31, beta=2.4, fmin=1)
    agg = tg.fbm(n, 32, beta=0.4, fmin=120)
    crk = tg.cracks(n, 33, count=14, width=1.8, coverage=0.5)
    patch = tg.smoothstep(0.9, 1.1, tg.fbm(n, 34, beta=3.4, fmin=1))
    damp = tg.smoothstep(0.4, 1.6, tg.fbm(n, 35, beta=3.0, fmin=1))
    alb = tg.tint((0.20, 0.20, 0.205), mott, 0.10)
    alb = alb * (1 + 0.12 * agg[..., None])
    alb = tg.mix(alb, alb * 0.72, patch)
    alb = tg.mix(alb, alb * 0.8, damp * 0.6)
    alb = tg.mix(alb, alb * 0.4, crk)
    height = 0.01 * agg - 0.05 * crk + 0.01 * patch
    rough = np.clip(0.9 - 0.45 * damp + 0.04 * agg, 0.25, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def _paint_wear(n, seed):
    scratches = tg.fbm(n, seed, beta=1.0, fmin=30, aniso=(1.0, 12.0))
    sc = tg.smoothstep(2.3, 3.2, scratches)
    rust = tg.smoothstep(1.9, 2.8, tg.fbm(n, seed + 1, beta=2.4, fmin=2) + 0.6 * tg.fbm(n, seed + 2, beta=1.2, fmin=30))
    return sc, rust


RUST = np.array([0.36, 0.20, 0.11], np.float32)


def painted_metal(n=N, rgb=(0.33, 0.35, 0.25), seed=40):
    """Painted structural steel (olive frame, door leaves): mottled paint, scratches, rust spots."""
    studs = 8
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    fine = tg.fbm(n, seed + 3, beta=1.0, fmin=80)
    streak = _streaks(n, seed + 4)
    sc, rust = _paint_wear(n, seed + 5)
    alb = tg.tint(rgb, mott, 0.06) * (1 + 0.025 * fine[..., None])
    alb = tg.mix(alb, alb * 0.85, tg.u01(streak, 0, 3))
    alb = tg.mix(alb, np.clip(alb * 1.35, 0, 1), sc * 0.6)
    alb = tg.mix(alb, RUST * (1 + 0.15 * mott[..., None]), rust)
    height = 0.003 * fine - 0.01 * sc + 0.006 * rust
    rough = np.clip(0.55 + 0.08 * fine + 0.3 * rust, 0, 1)
    metal = np.clip(sc * 0.6, 0, 1)
    return alb, height, rough, metal, studs


def corrugated(n=N, rgb=(0.34, 0.37, 0.26), seed=50, ribs=12, depth=0.09, studs=8, dirt=0.6, horizontal=False):
    """Corrugated sheet cladding / roofing: sinusoidal ribs along U (vertical ribs on walls, down-slope on roofs),
    groove dirt, vertical streaks, rust bleed. horizontal=True runs the ribs across V (roller-door slats)."""
    u, v = tg.grid(n)
    prof = np.sin((v if horizontal else u) * 2 * np.pi * ribs)
    height = depth * 0.5 * prof
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    streak = _streaks(n, seed + 1)
    fine = tg.fbm(n, seed + 2, beta=1.0, fmin=80)
    sc, rust = _paint_wear(n, seed + 3)
    groove = np.clip(-prof, 0, 1) ** 2
    alb = tg.tint(rgb, mott, 0.07) * (1 + 0.03 * fine[..., None])
    alb = alb * (1 - 0.18 * dirt * groove[..., None])
    alb = tg.mix(alb, alb * 0.78, tg.u01(streak, -0.5, 2.8) * dirt)
    alb = tg.mix(alb, RUST * (1 + 0.2 * mott[..., None]), rust * 0.85)
    alb = tg.mix(alb, np.clip(alb * 1.3, 0, 1), sc * 0.4)
    height = height + 0.004 * rust
    rough = np.clip(0.55 + 0.1 * fine + 0.3 * rust + 0.1 * groove, 0, 1)
    metal = np.clip(0.15 + 0.4 * sc - 0.15 * rust, 0, 1)
    return alb, height, rough, metal, studs


def container(n=N, rgb=(0.62, 0.26, 0.11), seed=60):
    """ISO container side: trapezoidal corrugation (8 per repeat of 8 studs), paint fade, rust streaks."""
    studs = 8
    u, v = tg.grid(n)
    ph = (u * 8) % 1.0
    trap = np.clip(np.minimum(ph, 1 - ph) * 5.0 - 0.6, 0, 1)   # flat crest / slope / flat trough
    height = 0.12 * trap
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    fine = tg.fbm(n, seed + 1, beta=1.0, fmin=80)
    streak = _streaks(n, seed + 2)
    sc, rust = _paint_wear(n, seed + 3)
    rust_streak = tg.smoothstep(1.2, 2.6, streak + 0.8 * tg.fbm(n, seed + 4, beta=2.0, fmin=4))
    alb = tg.tint(rgb, mott, 0.08) * (1 + 0.03 * fine[..., None])
    alb = alb * (0.9 + 0.1 * trap[..., None])
    alb = tg.mix(alb, RUST * 0.9, np.clip(rust * 0.9 + rust_streak * 0.5, 0, 1))
    alb = tg.mix(alb, np.clip(alb * 1.25 + 0.05, 0, 1), sc * 0.5)
    rough = np.clip(0.5 + 0.08 * fine + 0.35 * rust, 0, 1)
    return alb, height, rough, np.clip(sc * 0.4, 0, 1), studs


def wood_crate(n=512, seed=70):
    """Weathered pine boards running along U, 6 boards per 4-stud repeat."""
    studs = 4
    u, v = tg.grid(n)
    boards = 6
    bidx = np.floor(v * boards)
    gap = tg.lines_mask(v, 1.0 / boards, 0.006)
    grain = tg.fbm(n, seed, beta=1.6, fmin=4, aniso=(0.08, 1.0))
    knots = tg.smoothstep(2.4, 3.2, tg.fbm(n, seed + 1, beta=1.8, fmin=10))
    rng = np.random.default_rng(seed + 2)
    shade = rng.uniform(0.85, 1.12, boards)[bidx.astype(int) % boards]
    grey = tg.u01(tg.fbm(n, seed + 3, beta=2.8, fmin=1), -1.0, 2.0)
    alb = tg.tint((0.58, 0.44, 0.28), grain, 0.10) * shade[..., None]
    alb = tg.mix(alb, np.array([0.45, 0.43, 0.40]) * (1 + 0.1 * grain[..., None]), grey * 0.55)  # silvered
    alb = tg.mix(alb, alb * 0.5, knots)
    alb = tg.mix(alb, alb * 0.3, gap)
    height = 0.01 * grain - 0.05 * gap
    rough = np.clip(0.78 + 0.08 * grain, 0, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def dark_metal(n=512, seed=80):
    """Machinery / pipe / railing steel: dark grey, worn edges simulated with scratches, oily patches."""
    studs = 4
    mott = tg.fbm(n, seed, beta=2.4, fmin=1)
    fine = tg.fbm(n, seed + 1, beta=1.0, fmin=40)
    sc, rust = _paint_wear(n, seed + 2)
    alb = tg.tint((0.20, 0.21, 0.22), mott, 0.12) * (1 + 0.04 * fine[..., None])
    alb = tg.mix(alb, np.array([0.42, 0.42, 0.42]), sc * 0.7)
    alb = tg.mix(alb, RUST * 0.8, rust * 0.6)
    height = 0.002 * fine - 0.005 * sc
    rough = np.clip(0.45 + 0.1 * fine + 0.3 * rust - 0.15 * sc, 0, 1)
    metal = np.clip(0.55 + 0.35 * sc - 0.4 * rust, 0, 1)
    return alb, height, rough, metal, studs


def galvanized(n=512, seed=90):
    """Galvanised steel (fence posts, railings, ducts, HVAC housings): spangle, white rust."""
    studs = 4
    mott = tg.fbm(n, seed, beta=2.2, fmin=1)
    spangle = tg.fbm(n, seed + 1, beta=0.6, fmin=20)
    stain = tg.smoothstep(1.0, 2.2, tg.fbm(n, seed + 2, beta=2.6, fmin=2))
    streak = _streaks(n, seed + 3)
    alb = tg.tint((0.56, 0.57, 0.58), mott, 0.06) * (1 + 0.04 * spangle[..., None])
    alb = tg.mix(alb, alb * 0.7, tg.u01(streak, 0, 3) * 0.6)
    alb = tg.mix(alb, np.array([0.42, 0.36, 0.30]), stain * 0.6)
    height = 0.002 * spangle
    rough = np.clip(0.42 + 0.08 * spangle + 0.3 * stain, 0, 1)
    metal = np.clip(0.8 - 0.4 * stain, 0, 1)
    return alb, height, rough, metal, studs


def roof_membrane(n=N, seed=100):
    """Flat-roof bitumen membrane: lap seams every 4 studs, patches, ponding stains."""
    studs = 16
    u, v = tg.grid(n)
    mott = tg.fbm(n, seed, beta=2.4, fmin=1)
    fine = tg.fbm(n, seed + 1, beta=0.8, fmin=100)
    seam = tg.lines_mask(v, 0.25, 0.006)
    patch = tg.smoothstep(1.4, 1.5, tg.fbm(n, seed + 2, beta=3.4, fmin=2))
    pond = tg.smoothstep(0.8, 2.0, tg.fbm(n, seed + 3, beta=3.2, fmin=1))
    alb = tg.tint((0.25, 0.25, 0.25), mott, 0.12) * (1 + 0.1 * fine[..., None])
    alb = tg.mix(alb, alb * 0.7, patch)
    alb = tg.mix(alb, alb * np.array([0.9, 0.88, 0.8]) * 1.4, pond * 0.4)
    alb = tg.mix(alb, alb * 0.6, seam)
    height = 0.01 * fine + 0.02 * seam + 0.01 * patch
    rough = np.clip(0.85 - 0.3 * pond + 0.05 * fine, 0, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def stripes(n=512, c1=(0.85, 0.62, 0.08), c2=(0.06, 0.06, 0.06), studs=4, count=4, seed=110):
    """Diagonal hazard stripes (45 deg, tile-safe), chipped and dirty."""
    u, v = tg.grid(n)
    t = ((u + v) * count) % 1.0
    band = (t < 0.5).astype(np.float32)
    mott = tg.fbm(n, seed, beta=2.4, fmin=1)
    sc, rust = _paint_wear(n, seed + 1)
    chips = tg.smoothstep(1.9, 2.4, tg.fbm(n, seed + 2, beta=1.4, fmin=12))
    alb = tg.mix(np.array(c2, np.float32) * np.ones((n, n, 3), np.float32), np.array(c1, np.float32), band)
    alb = alb * (1 + 0.08 * mott[..., None])
    alb = tg.mix(alb, np.array([0.30, 0.30, 0.29]), chips * 0.8)
    alb = tg.mix(alb, alb * 0.7, tg.u01(_streaks(n, seed + 3), 0, 3) * 0.5)
    height = -0.004 * chips
    rough = np.clip(0.6 + 0.2 * chips, 0, 1)
    return alb, height, rough, np.zeros_like(rough), studs


def chainlink(n=512, seed=120):
    """Chain-link mesh with alpha: diamond wires, 1-stud diamonds over a 2-stud repeat."""
    studs = 2
    u, v = tg.grid(n)
    k = 2.0
    a = ((u + v) * k) % 1.0
    b = ((u - v) * k) % 1.0
    w = 0.045
    wire = np.maximum(tg.lines_mask(a, 1.0, w), tg.lines_mask(b, 1.0, w))
    mott = tg.fbm(n, seed, beta=2.4, fmin=1)
    alb = tg.tint((0.55, 0.56, 0.57), mott, 0.12)
    alpha = (wire > 0.35).astype(np.float32)
    height = 0.01 * wire
    rough = np.full((n, n), 0.5, np.float32)
    metal = np.full((n, n), 0.7, np.float32)
    return alb, height, rough, metal, studs, alpha


def rubber(n=256, seed=130):
    studs = 2
    mott = tg.fbm(n, seed, beta=2.0, fmin=1)
    alb = tg.tint((0.09, 0.09, 0.09), mott, 0.15)
    rough = np.clip(0.85 + 0.05 * mott, 0, 1)
    return alb, 0.003 * mott, rough, np.zeros_like(rough), studs


def plaster_interior(n=512, seed=140):
    """Painted block / plaster interior wall (admin office), two-tone with scuffs."""
    studs = 8
    u, v = tg.grid(n)
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    block = np.clip(tg.lines_mask(v, 1 / 12, 0.004) + tg.lines_mask((u + 0.5 * (np.floor(v * 12) % 2)) % 1.0, 1 / 6,
                                                                       0.004), 0, 1)
    scuff = tg.smoothstep(1.8, 2.6, tg.fbm(n, seed + 1, beta=1.6, fmin=6))
    alb = tg.tint((0.70, 0.70, 0.64), mott, 0.04)
    alb = tg.mix(alb, alb * 0.85, block)
    alb = tg.mix(alb, alb * 0.6, scuff)
    height = -0.01 * block
    rough = np.full((n, n), 0.8, np.float32)
    return alb, height, rough, np.zeros_like(rough), studs


def gravel(n=N, seed=150):
    """Packed dirt and gravel outside the site fence."""
    studs = 16
    mott = tg.fbm(n, seed, beta=2.6, fmin=1)
    stones = tg.fbm(n, seed + 1, beta=0.2, fmin=200)
    pebbles = tg.smoothstep(1.2, 2.0, stones)
    wet = tg.smoothstep(0.6, 1.8, tg.fbm(n, seed + 2, beta=3.0, fmin=1))
    # dark and low-contrast: the out-of-bounds ring should recede, not compete with the yard
    alb = tg.tint((0.20, 0.19, 0.175), mott, 0.08)
    alb = tg.mix(alb, np.array([0.28, 0.27, 0.26]) * (1 + 0.1 * stones[..., None]), pebbles * 0.45)
    alb = tg.mix(alb, alb * 0.75, wet * 0.5)
    height = 0.03 * pebbles + 0.01 * mott
    rough = np.clip(0.92 - 0.4 * wet, 0, 1)
    return alb, height, rough, np.zeros_like(rough), studs


TEXTURES = {
    "Gravel": gravel,
    "ConcreteWall": concrete_wall,
    "ConcreteGround": lambda: concrete_ground(seed=20),
    "ConcreteFloor": lambda: concrete_ground(seed=25, polished=True),
    "Asphalt": asphalt,
    # olive kept slightly greyer than pure army green (reference trim is a dusty grey-olive)
    "OliveMetal": lambda: painted_metal(rgb=(0.31, 0.325, 0.255), seed=40),
    "OliveCladding": lambda: corrugated(rgb=(0.32, 0.34, 0.265), seed=50),
    "RoofSheet": lambda: corrugated(rgb=(0.40, 0.43, 0.36), seed=55, ribs=8, depth=0.12, dirt=1.0),
    "RoofBlue": lambda: corrugated(rgb=(0.34, 0.40, 0.46), seed=57, ribs=8, depth=0.12, dirt=1.0),
    "Shutter": lambda: corrugated(rgb=(0.43, 0.445, 0.45), seed=58, ribs=10, depth=0.07, dirt=0.9, horizontal=True),
    # weathered, sun-faded container paints (the saturated originals read as toys next to the reference)
    "ContainerOrange": lambda: container(rgb=(0.54, 0.27, 0.15), seed=60),
    "ContainerGreen": lambda: container(rgb=(0.25, 0.31, 0.26), seed=61),
    "ContainerBlue": lambda: container(rgb=(0.21, 0.29, 0.37), seed=62),
    "ContainerGrey": lambda: container(rgb=(0.48, 0.49, 0.47), seed=63),
    "Wood": wood_crate,
    "DarkMetal": dark_metal,
    "Galvanized": galvanized,
    "RoofMembrane": roof_membrane,
    "Hazard": stripes,
    "BarrierStripe": lambda: stripes(c1=(0.80, 0.30, 0.08), c2=(0.86, 0.86, 0.84), studs=4, count=3, seed=115),
    "ChainLink": chainlink,
    "Rubber": rubber,
    "Plaster": plaster_interior,
}


def generate_all(tex_dir, only=None, log=print):
    for name, fn in TEXTURES.items():
        if only and name not in only:
            continue
        res = fn()
        alpha = res[5] if len(res) > 5 else None
        alb, height, rough, metal, studs = res[:5]
        tg.write_set(tex_dir, name, alb, height, rough, metal, studs, alpha=alpha)
        log(f"  texture {name} ({alb.shape[0]}px, {studs} studs/repeat)")
