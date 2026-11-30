"""Shadow Tanto (melee_shadow_tanto.png). Front (tip) along -Y, spine up (+Z), origin = centre of the handle (Grip).

Proportions read from the sheet (stage 07 ortho views): blade ~55% of length, chisel (tanto) tip with a clipped
spine, short angled guard, rubberised handle with a raised /// panel and a hexagonal pommel loop.
Total length 1.18 studs (contract: knife 0.9-1.2).
"""
import math

from gear_lib import Decal, Part, Sheet, circle_pts, hexc

ID = "shadow_tanto"

# ----------------------------------------------------------------------------------------------------------------------
# profile (Y, Z) points
BLADE_ROOT = -0.205
FLAT = [(BLADE_ROOT, 0.062), (-0.640, 0.050), (-0.748, -0.036), (-0.700, -0.054), (BLADE_ROOT, -0.054)]
A = [(BLADE_ROOT, -0.054), (-0.700, -0.054), (-0.748, -0.036), (-0.640, 0.050)]          # grind line
B = [(BLADE_ROOT, -0.084), (-0.715, -0.082), (-0.822, -0.072), (-0.644, 0.057)]          # cutting edges
TIP = (0.0, -0.822, -0.072)
T_FLAT = 0.024
T_EDGE = 0.0045


def build():
    parts = {}
    body = Part("Body", bevel=0.006, bevel_segments=2, smooth_angle=32)

    # --- blade
    sh = Sheet()
    sh.poly(FLAT, "blade")
    sh.strip(A, B, "edge")
    edge_pts = {sh.v(p) for p in B}

    def half(u, v):
        for p in B:
            if abs(p[0] - u) < 1e-7 and abs(p[1] - v) < 1e-7:
                return T_EDGE
        return T_FLAT
    body.solid(sh, "YZ", half)

    # --- guard: angled block, slightly taller than the blade
    g = [(-0.175, 0.082), (-0.215, 0.090), (-0.232, 0.060), (-0.232, -0.090), (-0.205, -0.104), (-0.175, -0.090)]
    body.poly_solid(g, "YZ", 0.062, "guard")

    # --- handle core (rubber) with a slight swell and finger dip
    h = [(-0.178, 0.058), (0.040, 0.062), (0.175, 0.052), (0.215, 0.030), (0.215, -0.045), (0.160, -0.064),
         (0.080, -0.056), (0.010, -0.066), (-0.080, -0.060), (-0.178, -0.066)]
    body.poly_solid(h, "YZ", 0.044, "handle")
    # raised grip panel on both faces (separated exterior panel)
    pan = [(-0.150, 0.040), (0.140, 0.044), (0.170, 0.022), (0.150, -0.040), (-0.120, -0.044), (-0.150, -0.020)]
    body.poly_solid(pan, "YZ", 0.051, "panel")
    # spine cap strip over the handle top
    body.box((-0.030, -0.165, 0.052), (0.030, 0.170, 0.070), "guard")

    # --- hexagonal pommel loop (tilted upward like the sheet)
    cx, cz = 0.285, 0.020
    outer = [(cx + math.cos(a) * 0.098, cz + math.sin(a) * 0.082)
             for a in [math.radians(15 + 60 * k) for k in range(6)]]
    inner = [(cx + math.cos(a) * 0.052, cz + math.sin(a) * 0.040)
             for a in [math.radians(15 + 60 * k) for k in range(6)]]
    sh2 = Sheet()
    sh2.ring(outer, inner, "guard")
    body.solid(sh2, "YZ", 0.040)
    parts["Body"] = body

    # --- Glow: /// on both blade faces, outlined triangle, grind-line strips, /// on the handle panel
    glow = Part("Glow", glow=True, smooth_angle=60)
    for s in (1, -1):
        xb = s * (T_FLAT + 0.0012)
        for k in range(3):
            y0 = -0.520 + k * 0.040
            bar = [(y0, -0.030), (y0 + 0.022, -0.030), (y0 + 0.052, 0.034), (y0 + 0.030, 0.034)]
            glow.poly_solid(bar, "YZ", 0.0012, "glow", center=xb)
        to = [(-0.330, 0.040), (-0.270, 0.040), (-0.300, -0.005)]
        ti = [(-0.318, 0.033), (-0.282, 0.033), (-0.300, 0.007)]
        tsh = Sheet()
        tsh.ring(to, ti, "glow")
        glow.solid(tsh, "YZ", 0.0012, center=xb)
        # grind-line accent (stroke just above the grind line, on the flat)
        line = [(-0.230, -0.047), (-0.690, -0.047), (-0.684, -0.041), (-0.230, -0.041)]
        glow.poly_solid(line, "YZ", 0.0012, "glow", center=xb)
        xh = s * (0.051 + 0.0012)
        for k in range(3):
            y0 = 0.030 + k * 0.032
            bar = [(y0, -0.020), (y0 + 0.014, -0.020), (y0 + 0.034, 0.020), (y0 + 0.020, 0.020)]
            glow.poly_solid(bar, "YZ", 0.0012, "glow", center=xh)
    parts["Glow"] = glow

    # Shadow Dash trail: a Trail runs between these, across the blade at mid-length, as on crimson_fang
    y = (BLADE_ROOT + TIP[1]) / 2

    def at(p0, p1):  # z of the outline segment p0 -> p1 at station y
        t = (y - p0[0]) / (p1[0] - p0[0])
        return p0[1] + (p1[1] - p0[1]) * t
    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": TIP, "Back": (0.0, 0.060, 0.070),
               "TrailTop": (0.0, y, round(at(FLAT[0], FLAT[1]), 4)),      # on the spine
               "TrailBottom": (0.0, y, round(at(B[0], B[1]), 4))}         # on the cutting edge
    return parts, sockets


# ----------------------------------------------------------------------------------------------------------------------
def _decals():
    X = [(0, 1), (0, -1)]
    d = []
    # handle wrap grooves across the rubber core (visible above/below the panel)
    for k in range(9):
        y = -0.160 + k * 0.040
        for z0, z1 in ((0.044, 0.062), (-0.068, -0.046)):
            d.append(Decal([(0, y, z0), (0, y + 0.010, z0), (0, y + 0.010, z1), (0, y, z1)], X, "groove",
                           height=-1.0, regions=["handle"]))
    # panel border groove
    pan = [(-0.150, 0.040), (0.140, 0.044), (0.170, 0.022), (0.150, -0.040), (-0.120, -0.044), (-0.150, -0.020)]
    for i in range(len(pan)):
        a, b = pan[i], pan[(i + 1) % len(pan)]
        dy, dz = b[0] - a[0], b[1] - a[1]
        L = math.hypot(dy, dz)
        ny, nz = -dz / L * 0.006, dy / L * 0.006
        d.append(Decal([(0, a[0] + ny, a[1] + nz), (0, b[0] + ny, b[1] + nz), (0, b[0] - ny, b[1] - nz),
                        (0, a[0] - ny, a[1] - nz)], X, "groove", height=-1.0, regions=["panel"]))
    # blade: darker fuller band + panel seam along the spine, spine line, guard rivets
    d.append(Decal([(0, -0.250, 0.040), (0, -0.600, 0.032), (0, -0.600, 0.026), (0, -0.250, 0.034)], X, "seam",
                   height=-1.0, regions=["blade"]))
    d.append(Decal([(0, -0.250, 0.010), (0, -0.560, 0.004), (0, -0.600, -0.030), (0, -0.250, -0.030)], X,
                   "fuller", rough=0.45, regions=["blade"]))
    for (y, z) in ((-0.198, 0.060), (-0.198, -0.072)):
        pts = [(0, y + math.cos(a) * 0.008, z + math.sin(a) * 0.008) for a in [k * math.pi / 4 for k in range(8)]]
        d.append(Decal(pts, X, "rivet", metal=1.0, rough=0.3, height=1.0, regions=["guard"]))
    return d


def _skin(tier, blade, edge, handle, panel, guard, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "handle": hexc(handle), "panel": hexc(panel),
           "guard": hexc(guard), "groove": hexc("#111214"), "seam": hexc("#16171A"),
           "fuller": hexc(blade) * 0.82, "rivet": hexc("#9AA0A8")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Shadow Tanto",
    "category": "melee",
    "kind": "knife",
    "reference": "melee_shadow_tanto.png",
    "ref_crop": (0.42, 0.37, 0.76, 0.80),
    "budget": 2000,
    "mat_prefix": "Tanto",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.38, "metal": 0.85},
        "edge": {"color": "edge", "rough": 0.22, "metal": 1.0},
        "handle": {"color": "handle", "rough": 0.80, "metal": 0.0},
        "panel": {"color": "panel", "rough": 0.55, "metal": 0.2},
        "guard": {"color": "guard", "rough": 0.40, "metal": 0.8},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#2E3034", "#8F959D", "#1C1D20", "#2B2D31", "#3A3D42", "#E6E4DE"),
        _skin("rare", "#1E2633", "#4A86D6", "#1A1D24", "#23324A", "#2E3A4E", "#3C8CFF"),
        _skin("premium", "#2A2520", "#C98A35", "#1D1B19", "#3A2E22", "#5A4428", "#FF8A1E"),
        _skin("animated", "#251F33", "#9370DB", "#1B1822", "#2E2545", "#3D3157", "#A856FF", animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "edge", "accent": "panel"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.25, 0.50),
    "hero_up": (0.0, -0.45, 1.0),
    "rig_extra": {"shadowDash": {"ability": "Shadow Dash", "trail": ["TrailTop", "TrailBottom"], "glowPart": "Glow"}},
    "notes": "Melee: Body + Glow. Glow = /// marks, triangle and grind-line strips on both faces (Neon in Roblox, "
             "colour per skin). Animated skin uses a violet base colour as drawn on the sheet (contract says "
             "Standard texture + animated); the code should pulse the glow.",
}
