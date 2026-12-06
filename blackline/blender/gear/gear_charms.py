"""Weapon-mastery charms: Obsidian Tag, Arctic Fang, Desert Compass, Crimson Skull. Fictional cosmetic props.

Shared layout, matching the parts-built `charm_signal_tag` in src/client/Screens/Armory/Preview.luau (a metal ring
at the top, the tag hanging below):
  * Origin = Grip = Charm = the centre of the top attach ring. That point goes on the weapon's `Charm` socket, and
    the charm swings about it.
  * A small attach ring (hole along Y) links to a bail ring (hole along X) on a metal cap at the top of the pendant.
  * The pendant lies in the YZ plane, so its faces point ±X and its emblem shows from both sides of the gun. It
    hangs down (-Z).
  * Parts: Body (graphite plate, metal rings and cap, painted details) and Glow (the collection's accent, emissive
    and proud of both faces).
About 0.2 wide and 0.3 tall, a charm-sized pendant (the Signal Tag preview model is built larger, for the armory
turntable).
Palette: BLACKLINE graphite with restrained orange, plus each collection's accent:
  Obsidian lava orange, Arctic ice cyan, Desert tan, Crimson red.
"""
import math

from gear_lib import Decal, Part, Sheet, hexc

X2 = [(0, 1), (0, -1)]           # both pendant faces


def bez(p0, p1, p2, n):
    out = []
    for k in range(n + 1):
        t = k / n
        a, b, c = (1 - t) ** 2, 2 * (1 - t) * t, t * t
        out.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))
    return out


def rings(body, cap_z=-0.072):
    """Attach ring at the origin (hole along Y), bail ring below it (hole along X), metal cap on the pendant top."""
    body.bevel_on = False
    body.ring_solid((0.0, 0.0, 0.0), 0.030, 0.019, 0.006, "metal", segs=10, plane="XZ")
    body.ring_solid((0.0, 0.0, -0.045), 0.024, 0.015, 0.005, "metal", segs=10, plane="YZ")
    body.cbox((0.0, 0.0, cap_z), (0.026, 0.034, 0.02), "metal")
    body.bevel_on = True


def slab(part, path, half_fn, w, region="glow"):
    """Glow slabs along a (y, z) path on both faces, sitting just proud of a surface whose half thickness is
    half_fn(y, z)."""
    for s in (1, -1):
        for a, b in zip(path[:-1], path[1:]):
            dy, dz = b[0] - a[0], b[1] - a[1]
            ln = math.hypot(dy, dz) or 1.0
            ny, nz = -dz / ln * w / 2, dy / ln * w / 2
            pts = []
            for p in (a, b):
                for sg in (-1, 1):
                    y, z = p[0] + sg * ny, p[1] + sg * nz
                    for off in (-0.002, 0.0012):
                        pts.append((s * (half_fn(y, z) + off), y, z))
            part.hull(pts, region)


def skin(pal, glow):
    return [{"tier": "standard", "palette": {k: hexc(v) for k, v in pal.items()}, "glow": glow}]


REGION_MATS = {
    "plate": {"color": "plate", "rough": 0.45, "metal": 0.5},
    "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
    "accent": {"color": "accent", "rough": 0.45, "metal": 0.3},
    "crystal": {"color": "crystal", "rough": 0.15, "metal": 0.1},
}


def base_spec(cid, name, build, decals, pal, glow, budget=600):
    return {
        "id": cid, "displayName": name, "category": "gadgets", "kind": "charm", "reference": None,
        "budget": budget, "mat_prefix": "Charm", "atlas": 512, "build": build, "region_mats": REGION_MATS,
        "decals": decals, "skins": skin(pal, glow),
        "palette_keys": {"primary": "plate", "secondary": "metal", "accent": "accent"},
        "hand_sockets": [], "skip_hands": True,
        "hero_dir": (1.0, -0.35, 0.25), "hero_dist": 2.6,
        "icon": True, "icon_size": 512, "icon_dir": (1.0, -0.22, 0.12), "icon_roll": 0.0,
        "glow_strength": 3.0,
        "rig_extra": {"charm": {"attachSocket": "Charm", "weaponSocket": "Charm",
                                "swing": "rotate the whole charm about its origin (the attach ring centre)"}},
        "notes": f"{name}: weapon-mastery charm, fictional cosmetic. Origin = Grip = Charm = centre of the top attach "
                 "ring; put it on the weapon's Charm socket and let the charm swing about it. Pendant faces +-X "
                 "(emblem on both sides). Body + Glow.",
    }


# ======================================================================================================================
# 1. Obsidian Tag: a chamfered graphite dog tag with a glowing lava crack (obsidian / Magma collection)
OT_HALF = 0.013


def build_obsidian():
    body = Part("Body", bevel=0.004, bevel_segments=1, smooth_angle=30)
    glow = Part("Glow", glow=True, smooth_angle=60)
    rings(body)
    tag = [(0.065, -0.068), (0.078, -0.082), (0.078, -0.27), (0.05, -0.30), (-0.05, -0.30), (-0.078, -0.27),
           (-0.078, -0.082), (-0.065, -0.068)]
    body.poly_solid(tag, "YZ", OT_HALF, "plate")
    # raised faceted border rail on both faces
    sh = Sheet()
    inner = [(0.056, -0.082), (0.064, -0.09), (0.064, -0.262), (0.042, -0.286), (-0.042, -0.286), (-0.064, -0.262),
             (-0.064, -0.09), (-0.056, -0.082)]
    sh.ring(tag, inner, "accent")
    body.bevel_on = False   # border rail unbevelled (budget)
    body.solid(sh, "YZ", OT_HALF + 0.003)
    body.bevel_on = True
    crack = [(-0.02, -0.095), (0.012, -0.135), (-0.018, -0.17), (0.02, -0.21), (-0.006, -0.25), (0.01, -0.275)]
    slab(glow, crack, lambda y, z: OT_HALF, 0.007)
    slab(glow, [(0.012, -0.135), (0.04, -0.15)], lambda y, z: OT_HALF, 0.005)
    slab(glow, [(0.02, -0.21), (-0.03, -0.225)], lambda y, z: OT_HALF, 0.005)
    return {"Body": body, "Glow": glow}, {"Grip": (0.0, 0.0, 0.0), "Charm": (0.0, 0.0, 0.0),
                                          "Tip": (0.0, 0.0, -0.30)}


OBSIDIAN = base_spec(
    "charm_obsidian_tag", "Obsidian Tag", build_obsidian,
    [Decal([(0, -0.05, -0.105), (0, -0.03, -0.105), (0, -0.045, -0.20), (0, -0.06, -0.20)], X2, "vein", height=-0.6,
           regions=["plate"]),
     Decal([(0, 0.03, -0.235), (0, 0.055, -0.235), (0, 0.045, -0.27), (0, 0.025, -0.27)], X2, "vein", height=-0.6,
           regions=["plate"])],
    {"plate": "#1E1C22", "metal": "#8A9098", "accent": "#2E2B33", "crystal": "#1E1C22", "vein": "#121114"},
    [255, 110, 30])


# ======================================================================================================================
# 2. Arctic Fang: a curved ice-crystal fang in a graphite-and-orange cap (Arctic / Glacial collection)
FANG_TOP, FANG_TIP = -0.088, (0.03, -0.33)
OUTER = bez((-0.048, FANG_TOP), (-0.062, -0.25), FANG_TIP, 8)
INNER = bez((0.048, FANG_TOP), (0.03, -0.22), FANG_TIP, 8)


def fang_half(y, z):
    t = max(0.0, min(1.0, (FANG_TOP - z) / (FANG_TOP - FANG_TIP[1])))
    return 0.022 * (1 - t) + 0.004 * t


def build_fang():
    body = Part("Body", bevel=0.003, bevel_segments=1, smooth_angle=25)
    glow = Part("Glow", glow=True, smooth_angle=60)
    rings(body)
    sh = Sheet()
    sh.poly(OUTER + INNER[-2::-1], "crystal")
    body.solid(sh, "YZ", fang_half)
    # graphite cap band over the root, thin orange ring painted on it
    body.hull([(x, y, z) for x in (-0.028, 0.028) for y in (-0.058, 0.058) for z in (-0.082, -0.108)], "plate")
    # icy core streak down the middle of the fang, proud of both faces
    core = [((o[0] + i[0]) / 2, (o[1] + i[1]) / 2) for o, i in zip(OUTER[1:-1], INNER[1:-1])]
    slab(glow, core, fang_half, 0.012)
    return {"Body": body, "Glow": glow}, {"Grip": (0.0, 0.0, 0.0), "Charm": (0.0, 0.0, 0.0),
                                          "Tip": (0.0, FANG_TIP[0], FANG_TIP[1])}


ARCTIC = base_spec(
    "charm_arctic_fang", "Arctic Fang", build_fang,
    [Decal([(0, -0.06, -0.093), (0, 0.06, -0.093), (0, 0.06, -0.098), (0, -0.06, -0.098)], X2, "accent2",
           regions=["plate"])],
    {"plate": "#2B2D31", "metal": "#9AA0A8", "accent": "#2B2D31", "crystal": "#9FD8F5", "accent2": "#FF7A1A"},
    [122, 216, 255])


# ======================================================================================================================
# 3. Desert Compass: a graphite compass case with a desert-tan bezel and a glowing needle (Desert collection)
CZ, CR, CH = -0.18, 0.095, 0.016


def build_compass():
    body = Part("Body", bevel=0.003, bevel_segments=1, smooth_angle=35)
    glow = Part("Glow", glow=True, smooth_angle=60)
    rings(body, cap_z=-0.074)
    body.cyl((-CH, 0.0, CZ), (CH, 0.0, CZ), CR, "plate", segs=16)
    body.bevel_on = False   # bezel ring unbevelled (budget)
    body.ring_solid((0.0, 0.0, CZ), CR + 0.008, CR - 0.012, CH + 0.004, "accent", segs=16, plane="YZ")
    body.bevel_on = True
    body.cyl((0.0, 0.0, CZ + CR - 0.004), (0.0, 0.0, CZ + CR + 0.018), 0.012, "metal", segs=8)   # crown
    for s in (1, -1):
        needle = [(0.0, CZ + 0.072), (0.011, CZ), (0.0, CZ - 0.05), (-0.011, CZ)]
        glow.poly_solid(needle, "YZ", 0.0012, "glow", center=s * (CH + 0.0012))
    return {"Body": body, "Glow": glow}, {"Grip": (0.0, 0.0, 0.0), "Charm": (0.0, 0.0, 0.0),
                                          "Tip": (0.0, 0.0, CZ - CR - 0.008)}


def compass_decals():
    d = []
    for k in range(16):
        a = 2 * math.pi * k / 16
        r0, r1 = (CR - 0.03, CR - 0.012) if k % 4 == 0 else (CR - 0.02, CR - 0.012)
        w = 0.004 if k % 4 == 0 else 0.0025
        ca, sa, ny, nz = math.sin(a), math.cos(a), math.cos(a) * w, -math.sin(a) * w
        pts = [(0, ca * r0 + ny, CZ + sa * r0 + nz), (0, ca * r1 + ny, CZ + sa * r1 + nz),
               (0, ca * r1 - ny, CZ + sa * r1 - nz), (0, ca * r0 - ny, CZ + sa * r0 - nz)]
        d.append(Decal(pts, X2, "tick", regions=["plate"]))
    d.append(Decal([(0, 0.0, CZ + CR - 0.034), (0, 0.012, CZ + CR - 0.052), (0, -0.012, CZ + CR - 0.052)], X2,
                   "accent2", regions=["plate"]))      # orange north marker
    return d


DESERT = base_spec(
    "charm_desert_compass", "Desert Compass", build_compass, compass_decals(),
    {"plate": "#2B2D31", "metal": "#9AA0A8", "accent": "#C8A97A", "crystal": "#2B2D31", "tick": "#C8A97A",
     "accent2": "#FF7A1A"},
    [255, 122, 26])


# ======================================================================================================================
# 4. Crimson Skull: a domed graphite skull plate with glowing crimson eyes (Crimson collection)
SK_R = [(0.0, -0.07), (0.045, -0.076), (0.075, -0.095), (0.088, -0.125), (0.088, -0.16), (0.075, -0.19),
        (0.06, -0.205), (0.058, -0.232), (0.045, -0.26), (0.02, -0.27), (0.0, -0.272)]
SKULL = SK_R + [(-y, z) for (y, z) in reversed(SK_R[1:-1])]


def skull_half(y, z):
    return 0.010 + 0.014 * max(0.0, 1 - (abs(y) / 0.09) ** 2)


def build_skull():
    body = Part("Body", bevel=0.003, bevel_segments=1, smooth_angle=35)
    glow = Part("Glow", glow=True, smooth_angle=60)
    rings(body)
    sh = Sheet()
    sh.poly(SKULL, "plate")
    body.solid(sh, "YZ", skull_half)
    for sy in (1, -1):
        eye = [(sy * 0.014, -0.138), (sy * 0.056, -0.128), (sy * 0.058, -0.152), (sy * 0.022, -0.166)]
        if sy < 0:
            eye = eye[::-1]
        es = Sheet()
        es.poly(eye, "glow")
        glow.solid(es, "YZ", lambda y, z: skull_half(y, z) + 0.002)
    return {"Body": body, "Glow": glow}, {"Grip": (0.0, 0.0, 0.0), "Charm": (0.0, 0.0, 0.0),
                                          "Tip": (0.0, 0.0, -0.272)}


def skull_decals():
    d = [Decal([(0, 0.0, -0.178), (0, 0.012, -0.198), (0, -0.012, -0.198)], X2, "socket", height=-1.0,
               regions=["plate"])]
    for k in range(5):
        y = -0.032 + k * 0.016
        d.append(Decal([(0, y - 0.002, -0.228), (0, y + 0.002, -0.228), (0, y + 0.002, -0.255),
                        (0, y - 0.002, -0.255)], X2, "socket", height=-1.0, regions=["plate"]))
    d.append(Decal([(0, -0.03, -0.074), (0, 0.03, -0.074), (0, 0.03, -0.079), (0, -0.03, -0.079)], X2, "accent2",
                   regions=["plate"]))      # restrained orange band under the cap
    return d


CRIMSON = base_spec(
    "charm_crimson_skull", "Crimson Skull", build_skull, skull_decals(),
    {"plate": "#2B2D31", "metal": "#9AA0A8", "accent": "#3A1E22", "crystal": "#2B2D31", "socket": "#141516",
     "accent2": "#FF7A1A"},
    [255, 40, 60])
