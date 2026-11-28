"""Canal Ward - new kit modules, registered into District 09's kit table (d09_kit.KIT) so one build_kit() call makes
every module (the ~90 District 09 modules plus these). Same contract: 1 unit = 1 stud, origin bottom-centre, front -Y.

Also holds the per-instance builders that are not kit modules (neon signs, lantern strings), because their text or
length differs per placement.
"""
import math
import random

from mathutils import Matrix, Vector

import d09_kit as K
from d09_lib import MB, T, rotz
from d09_kit import module

# light anchor points per module (local coords): used by the layout to put real lights where the emissive parts are
LIGHT_ANCHORS = {
    'CanalLamp': [((0.0, -2.35, 10.6), 'lamp')],
    'StreetLight': [((0.0, -5.6, 21.0), 'lamp')],
    'MarketLantern': [((0.0, 0.0, -1.6), 'lantern')],
}


# ============================================================================================ quay & canal
@module('Quay_Railing_8', 'quay', '8-long cast-iron quay railing, posts every 4, 3.4 tall')
def quay_railing():
    b = MB()
    for x in (-4.0, 0.0):
        b.box((x - 0.22, -0.22, 0), (x + 0.22, 0.22, 3.6), 'iron_green', bev=0.06)
        b.cyl((x, 0, 3.6), (x, 0, 4.0), 0.26, 'iron_green', seg=8, r1=0.08)
    for z in (0.5, 3.1):
        b.box((-4.0, -0.1, z), (4.0, 0.1, z + 0.22), 'iron_green', bev=0.03)
    b.box((-4.0, -0.16, 3.3), (4.0, 0.16, 3.5), 'iron_green', bev=0.05)
    x = -3.5
    while x < 3.9:
        if abs(x) > 0.3:
            b.box((x - 0.05, -0.05, 0.72), (x + 0.05, 0.05, 3.1), 'iron_green', bev=0.0)
        x += 0.5
    # small rings at mid-rail
    for x in (-2.0, 2.0):
        b.cyl((x, -0.06, 1.95), (x, 0.06, 1.95), 0.45, 'iron_green', seg=12, cap=False)
    return b


@module('Bollard', 'quay', 'cast-iron mooring bollard')
def bollard():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.3), 1.0, 'metal_dark', seg=14)
    b.cyl((0, 0, 0.3), (0, 0, 1.6), 0.62, 'metal_dark', seg=14, r1=0.5)
    b.cyl((0, 0, 1.6), (0, 0, 2.0), 0.78, 'metal_dark', seg=14, bev=0.1)
    return b


@module('CanalLamp', 'quay', 'heritage lamp post with hanging lantern (12 tall)')
def canal_lamp():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.5), 0.8, 'iron_green', seg=8, bev=0.08)
    b.cyl((0, 0, 0.5), (0, 0, 1.8), 0.55, 'iron_green', seg=8, r1=0.38)
    b.cyl((0, 0, 1.8), (0, 0, 11.6), 0.26, 'iron_green', seg=8, r1=0.2)
    b.cyl((0, 0, 11.6), (0, 0, 12.2), 0.34, 'iron_green', seg=8, r1=0.08)
    # crook arm + scroll
    b.sweep([(0, 0, 11.0), (0, -0.8, 11.8), (0, -1.8, 12.0), (0, -2.35, 11.7)], 0.1, 'iron_green', seg=6)
    b.sweep([(0, 0, 9.6), (0, -0.7, 10.0), (0, -1.2, 10.8), (0, -1.7, 11.9)], 0.06, 'iron_green', seg=5)
    # lantern: roof cone, glass body (emissive), base
    L = Vector((0, -2.35, 0))
    b.cyl(L + Vector((0, 0, 11.7)), L + Vector((0, 0, 11.45)), 0.08, 'iron_green', seg=6)
    b.cyl(L + Vector((0, 0, 11.45)), L + Vector((0, 0, 11.0)), 0.25, 'iron_green', seg=6, r1=0.75, cap=True)
    b.cyl(L + Vector((0, 0, 11.0)), L + Vector((0, 0, 10.0)), 0.55, 'lantern', seg=6, r1=0.48)
    b.cyl(L + Vector((0, 0, 10.0)), L + Vector((0, 0, 9.8)), 0.5, 'iron_green', seg=6, r1=0.2)
    for i in range(6):
        a = 2 * math.pi * i / 6
        p0 = L + Vector((0.56 * math.cos(a), 0.56 * math.sin(a), 11.0))
        p1 = L + Vector((0.49 * math.cos(a), 0.49 * math.sin(a), 10.0))
        b.cyl(p0, p1, 0.04, 'iron_green', seg=4)
    return b


@module('QuayLadder', 'quay', 'iron ladder fixed to the quay wall, 9 tall (top at origin z)')
def quay_ladder():
    b = MB()
    for x in (-0.9, 0.9):
        b.box((x - 0.1, -0.5, -9.0), (x + 0.1, -0.3, 1.4), 'iron_green', bev=0.03)
        b.sweep([(x, -0.4, 1.4), (x, -0.4, 2.0), (x, 0.4, 2.0), (x, 0.6, 0.6)], 0.09, 'iron_green', seg=5)
    z = -8.5
    while z < 0.4:
        b.cyl((-0.9, -0.4, z), (0.9, -0.4, z), 0.07, 'iron_green', seg=5)
        z += 1.0
    return b


@module('StormDrain', 'street', 'kerb inlet with grating')
def storm_drain():
    b = MB()
    b.box((-1.6, -1.2, -0.05), (1.6, 0.0, 0.03), 'metal_dark', bev=0.02)
    for i in range(9):
        x = -1.4 + i * 0.35
        b.box((x, -1.1, 0.02), (x + 0.15, -0.1, 0.05), 'rust', bev=0.0)
    return b


@module('SteamVent', 'street', 'square street vent grate (steam is a render effect / particle)')
def steam_vent():
    b = MB()
    b.box((-1.4, -1.4, -0.02), (1.4, 1.4, 0.06), 'metal_dark', bev=0.03)
    for i in range(7):
        y = -1.2 + i * 0.4
        b.box((-1.2, y, 0.06), (1.2, y + 0.18, 0.1), 'grate', bev=0.0)
    return b


def _puddle(seed, r):
    b = MB()
    rnd = random.Random(seed)
    n = 22
    ph = [rnd.uniform(0, 6.28) for _ in range(3)]
    pts = []
    for k in range(n):
        a = 2 * math.pi * k / n
        rr = r * (1 + 0.22 * math.sin(2 * a + ph[0]) + 0.12 * math.sin(3 * a + ph[1]) + 0.07 * math.sin(5 * a + ph[2]))
        pts.append((rr * math.cos(a) * 1.25, rr * math.sin(a) * 0.8, 0.025))
    b.poly(pts, 'puddle', center=(0, 0, -1))
    return b


@module('Puddle_S', 'weather', 'small rain puddle decal (2.5 wide)')
def puddle_s():
    return _puddle(1, 1.2)


@module('Puddle_M', 'weather', 'medium rain puddle decal (5 wide)')
def puddle_m():
    return _puddle(2, 2.2)


@module('Puddle_L', 'weather', 'large rain puddle decal (9 wide)')
def puddle_l():
    return _puddle(3, 3.8)


# ============================================================================================ dock
@module('Container_20', 'dock', '20 ft shipping container (17.3 x 7 x 7.4), doors on +X')
def container20():
    b = MB()
    L, W, H = 17.3, 7.0, 7.4
    b.box((-L / 2, -W / 2, 0.25), (L / 2, W / 2, H - 0.2), 'container_red', bev=0.08)
    # top/bottom rails and corner posts
    for z0, z1 in ((0.0, 0.45), (H - 0.35, H)):
        b.box((-L / 2 - 0.05, -W / 2 - 0.08, z0), (L / 2 + 0.05, W / 2 + 0.08, z1), 'container_red', bev=0.04)
    for sx in (-1, 1):
        for sy in (-1, 1):
            x, y = sx * (L / 2 - 0.25), sy * (W / 2 - 0.25)
            b.box((x - 0.35, y - 0.35, 0), (x + 0.35, y + 0.35, H), 'container_red', bev=0.04)
            for z in (0.0, H - 0.45):
                b.box((x - 0.4, y - 0.4, z), (x + 0.4, y + 0.4, z + 0.45), 'metal_dark', bev=0.03)
    # door end (+X): two leaves, four lock rods with handles
    x = L / 2 + 0.06
    b.box((x - 0.05, -W / 2 + 0.4, 0.5), (x + 0.04, -0.04, H - 0.4), 'container_red', bev=0.03)
    b.box((x - 0.05, 0.04, 0.5), (x + 0.04, W / 2 - 0.4, H - 0.4), 'container_red', bev=0.03)
    for y in (-2.6, -1.0, 1.0, 2.6):
        b.cyl((x + 0.12, y, 0.4), (x + 0.12, y, H - 0.3), 0.07, 'galv', seg=6)
        b.box((x + 0.05, y - 0.05, 2.6), (x + 0.3, y + 0.6, 2.75), 'galv', bev=0.0)
    return b


@module('JibCrane', 'dock', 'quayside jib crane (24 tall, jib reaching -Y over the water)')
def jib_crane():
    b = MB()
    b.box((-2.4, -2.4, 0), (2.4, 2.4, 1.2), 'concrete', bev=0.1)
    b.cyl((0, 0, 1.2), (0, 0, 4.0), 1.5, 'crane_yellow', seg=12, r1=1.1)
    b.cyl((0, 0, 4.0), (0, 0, 19.0), 0.85, 'crane_yellow', seg=12, r1=0.7)
    b.box((-1.6, -1.2, 15.0), (1.6, 2.2, 18.5), 'crane_yellow', bev=0.12)          # cab
    b.box((-1.5, -1.25, 16.4), (1.5, -1.15, 18.0), 'glass', bev=0.02)
    b.box((-1.2, 2.2, 15.5), (1.2, 5.6, 18.0), 'concrete', bev=0.08)               # counterweight
    # lattice jib
    y0, y1 = -1.0, -16.0
    for x in (-0.7, 0.7):
        b.box((x - 0.18, y1, 18.6), (x + 0.18, y0, 18.95), 'crane_yellow', bev=0.03)
        b.box((x - 0.18, y1 + 1.0, 21.4), (x + 0.18, y0, 21.75), 'crane_yellow', bev=0.03)
    k = 0
    y = y0
    while y > y1 + 1.0:
        yn = y - 1.5
        for x in (-0.7, 0.7):
            b.cyl((x, y, 18.9), (x, yn, 21.5 if k % 2 == 0 else 18.9), 0.08, 'crane_yellow', seg=4)
            b.cyl((x, y, 18.9), (x, y, 21.5), 0.07, 'crane_yellow', seg=4)
        b.cyl((-0.7, y, 21.5), (0.7, y, 21.5), 0.07, 'crane_yellow', seg=4)
        y = yn
        k += 1
    b.cyl((0, 0, 19.0), (0, 0, 24.0), 0.3, 'crane_yellow', seg=8)                  # king post
    for x in (-0.7, 0.7):
        b.cyl((0, 0, 24.0), (x, y1 + 1.0, 21.6), 0.06, 'metal_dark', seg=4)        # stays
    b.cyl((0, y1 + 0.5, 18.6), (0, y1 + 0.5, 8.0), 0.05, 'metal_dark', seg=4)      # hoist rope
    b.box((-0.5, y1 + 0.1, 6.8), (0.5, y1 + 0.9, 8.0), 'crane_yellow', bev=0.1)    # hook block
    b.sweep([(0, y1 + 0.5, 6.8), (0, y1 + 0.5, 6.0), (0, y1 + 0.9, 5.6), (0, y1 + 1.1, 6.0)], 0.12, 'metal_dark', seg=5)
    return b


@module('Boat_Skiff', 'dock', 'moored work skiff with tarp and outboard (16 long). Waterline at z 0.8')
def boat_skiff():
    b = MB()
    secs = []
    n = 12
    for i in range(n + 1):
        t = i / n
        x = -8.0 + 16.0 * t
        w = max(0.06, 2.7 * (1 - t ** 3) ** 0.5)
        sheer = 2.1 + 0.6 * t * t
        keel = 0.15 * (1 - t) + 0.9 * t ** 4
        secs.append([(x, -w, sheer), (x, -w * 0.82, 0.7 + keel * 0.5), (x, 0, keel),
                     (x, w * 0.82, 0.7 + keel * 0.5), (x, w, sheer)])
    for A, B in zip(secs, secs[1:]):
        for k in range(4):
            b.poly([A[k], B[k], B[k + 1], A[k + 1]], 'boat_hull', center=(A[k][0] + 0.5, 0, 6.0))
    b.poly([secs[0][k] for k in range(5)], 'boat_hull', center=(0, 0, 1.0))   # transom
    # gunwale rub rail
    for side in (0, 4):
        b.sweep([Vector(s[side]) + Vector((0, 0, 0.05)) for s in secs], 0.12, 'wood_bench', seg=5)
    # floor + thwarts
    b.box((-7.6, -1.6, 0.55), (5.0, 1.6, 0.7), 'wood_bench', bev=0.02)
    for x in (-5.5, -1.5, 2.0):
        w = 2.7 * (1 - ((x + 8) / 16) ** 3) ** 0.5 - 0.2
        b.box((x - 0.5, -w, 1.4), (x + 0.5, w, 1.6), 'wood_bench', bev=0.03)
    # tarp over the bow half
    b.prism([(-2.4, 2.4), (0.0, 3.4), (2.4, 2.4), (2.0, 2.2), (0.0, 3.1), (-2.0, 2.2)], 0.8, 6.4, 'tarp_blue', axis='x')
    # outboard
    b.box((-9.2, -0.5, 1.6), (-8.0, 0.5, 3.2), 'black', bev=0.15)
    b.box((-8.9, -0.18, -0.6), (-8.5, 0.18, 1.6), 'metal_dark', bev=0.05)
    return b


@module('Barrel', 'dock', 'steel drum')
def barrel():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 3.0), 0.95, 'plastic_blue', seg=14, bev=0.06)
    for z in (1.0, 2.0):
        b.cyl((0, 0, z - 0.06), (0, 0, z + 0.06), 0.99, 'plastic_blue', seg=14)
    return b


# ============================================================================================ market
@module('MarketStall', 'market', 'market stall: trestle, crates of produce, striped tarp (8 x 5)')
def market_stall():
    b = MB()
    rnd = random.Random(12)
    for x in (-3.6, 3.6):
        for y in (-2.2, 2.2):
            b.box((x - 0.12, y - 0.12, 0), (x + 0.12, y + 0.12, 7.0 if y > 0 else 6.0), 'wood_bench', bev=0.02)
    b.box((-4.0, -2.5, 2.6), (4.0, 0.6, 2.85), 'wood_bench', bev=0.04)
    b.box((-4.0, -2.55, 0.8), (4.0, -2.4, 2.6), 'tarp_stripe', bev=0.0)
    produce = ['produce_orange', 'produce_green', 'sign_red', 'sign_yellow', 'plant']
    x = -3.6
    while x < 3.0:
        b.box((x, -2.3, 2.85), (x + 1.5, -0.2, 3.5), 'crate_wood', bev=0.04)
        p = rnd.choice(produce)
        for k in range(6):
            cx, cy = x + 0.3 + (k % 3) * 0.45, -1.9 + (k // 3) * 0.9
            b.cyl((cx, cy, 3.3), (cx, cy, 3.75), 0.24, p, seg=6, r1=0.12)
        x += 1.75
    # tarp roof sloping to the front
    b.prism([(-3.0, 6.0), (2.8, 7.1), (2.8, 7.2), (-3.0, 6.1)], -4.4, 4.4, 'tarp_stripe', axis='x')
    b.box((-4.4, -3.1, 5.5), (4.4, -2.95, 6.1), 'tarp_stripe', bev=0.0)
    # crates under the table
    b.box((-3.4, -1.6, 0), (-1.8, 0.0, 1.4), 'crate_wood', bev=0.05)
    b.box((1.0, -1.4, 0), (2.8, 0.4, 1.2), 'crate_wood', bev=0.05)
    return b


@module('MarketLantern', 'market', 'hanging lantern for the market canopy (hangs 1.2 below origin)')
def market_lantern():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, -1.0), 0.04, 'metal_dark', seg=4)
    b.cyl((0, 0, -1.0), (0, 0, -1.25), 0.15, 'metal_dark', seg=8, r1=0.55)
    b.cyl((0, 0, -1.25), (0, 0, -2.1), 0.5, 'lantern', seg=10, r1=0.35)
    return b


@module('Umbrella_Patio', 'market', 'patio umbrella on a weighted base (radius 3.2)')
def umbrella_patio():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.3), 0.8, 'concrete', seg=10)
    b.cyl((0, 0, 0.3), (0, 0, 7.4), 0.08, 'metal_grey', seg=6)
    n = 8
    rim = [Vector((3.2 * math.cos(2 * math.pi * k / n), 3.2 * math.sin(2 * math.pi * k / n), 5.6)) for k in range(n)]
    top = Vector((0, 0, 7.0))
    for k in range(n):
        a, c = rim[k], rim[(k + 1) % n]
        mid = (a + c) / 2 + Vector((0, 0, 0.18))
        b.poly([top, a, mid], 'umbrella_red', center=(0, 0, 0))
        b.poly([top, mid, c], 'umbrella_red', center=(0, 0, 0))
        lo = Vector((0, 0, -0.06))
        b.poly([top + lo, mid + lo, a + lo], 'umbrella_red', center=(0, 0, 20))
        b.poly([top + lo, c + lo, mid + lo], 'umbrella_red', center=(0, 0, 20))
        b.box(a - Vector((0.05, 0.05, 0.4)), a + Vector((0.05, 0.05, 0.0)), 'umbrella_red', bev=0.0)
    return b


@module('CafeTable', 'market', 'round bistro table with two chairs')
def cafe_table():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.1), 0.7, 'metal_dark', seg=10)
    b.cyl((0, 0, 0.1), (0, 0, 2.6), 0.08, 'metal_dark', seg=6)
    b.cyl((0, 0, 2.6), (0, 0, 2.75), 1.3, 'metal_grey', seg=16)
    for sx in (-1, 1):
        cx = sx * 2.0
        for dx in (-0.55, 0.55):
            for dy in (-0.55, 0.55):
                b.cyl((cx + dx, dy, 0), (cx + dx, dy, 1.7), 0.05, 'metal_dark', seg=4)
        b.box((cx - 0.7, -0.7, 1.6), (cx + 0.7, 0.7, 1.75), 'metal_grey', bev=0.03)
        bx = cx + sx * 0.65
        b.box((bx - 0.08, -0.65, 1.75), (bx + 0.08, 0.65, 3.4), 'metal_grey', bev=0.03)
    return b


@module('Shelter', 'street', 'glass rain shelter with bench (10 x 4 x 8)')
def shelter():
    b = MB()
    for x in (-5.0, 5.0):
        for y in (-1.8, 1.8):
            b.box((x - 0.15, y - 0.15, 0), (x + 0.15, y + 0.15, 8.0), 'metal_grey', bev=0.04)
    b.box((-5.4, -2.6, 8.0), (5.4, 2.2, 8.4), 'metal_grey', bev=0.08)
    b.box((-5.2, -2.4, 8.4), (5.2, 2.0, 8.5), 'glass', bev=0.0)
    b.box((-4.9, 1.75, 0.6), (4.9, 1.85, 7.8), 'glass_clear', bev=0.0)
    for x in (-5.0, 5.0):
        b.box((x - 0.05, -1.6, 0.6), (x + 0.05, 1.7, 7.8), 'glass_clear', bev=0.0)
    b.box((-4.0, 0.8, 1.6), (4.0, 1.7, 1.8), 'wood_bench', bev=0.04)
    for x in (-3.0, 3.0):
        b.box((x - 0.1, 1.0, 0), (x + 0.1, 1.5, 1.6), 'metal_dark', bev=0.0)
    # lit advert panel on the end
    b.box((4.7, -1.4, 1.2), (4.95, 1.2, 6.6), 'metal_dark', bev=0.04)
    b.box((4.66, -1.2, 1.4), (4.7, 1.0, 6.4), 'window_lit', bev=0.0)
    return b


# ============================================================================================ people (render life)
def _figure(coat, brolly, pose=0.0):
    b = MB()
    for x in (-0.32, 0.32):
        b.box((x - 0.25, -0.25, 0), (x + 0.25, 0.25, 2.3), 'black', bev=0.08)
    b.box((-0.75, -0.42, 2.1), (0.75, 0.42, 4.2), coat, bev=0.22)
    b.box((-0.82, -0.5, 1.4), (0.82, 0.5, 2.5), coat, bev=0.18)        # coat skirt
    b.cyl((0, 0, 4.2), (0, 0, 4.5), 0.2, 'skin', seg=8)
    b.cyl((0, 0, 4.45), (0, 0, 5.2), 0.36, 'skin', seg=10, bev=0.15)
    b.cyl((0, 0, 5.05), (0, 0, 5.35), 0.38, 'coat_dark', seg=10, bev=0.12)
    # arm up to the umbrella
    b.sweep([(0.7, 0, 3.9), (0.95, -0.25, 3.3), (0.5, -0.55, 3.9), (0.25, -0.3, 4.5)], 0.17, coat, seg=6)
    b.cyl((0.25, -0.3, 3.3), (0.25, -0.3, 6.6), 0.04, 'metal_dark', seg=4)
    n = 8
    top = Vector((0.25, -0.3, 6.85))
    rim = [Vector((0.25 + 2.1 * math.cos(2 * math.pi * k / n + pose), -0.3 + 2.1 * math.sin(2 * math.pi * k / n + pose),
                   5.75)) for k in range(n)]
    for k in range(n):
        a, c = rim[k], rim[(k + 1) % n]
        mid = (a + c) / 2 + Vector((0, 0, 0.12))
        for tri in ((top, a, mid), (top, mid, c)):
            b.poly(list(tri), brolly, center=(0.25, -0.3, 0))
            b.poly([v - Vector((0, 0, 0.05)) for v in tri], brolly, center=(0.25, -0.3, 20))
    return b


@module('Figure_Umbrella_A', 'decor', 'pedestrian with black umbrella (render life, optional in Roblox)')
def fig_a():
    return _figure('coat_dark', 'umbrella_black')


@module('Figure_Umbrella_B', 'decor', 'pedestrian with red umbrella')
def fig_b():
    return _figure('coat_tan', 'umbrella_red', 0.3)


@module('Figure_Umbrella_C', 'decor', 'pedestrian with yellow umbrella')
def fig_c():
    return _figure('coat_dark', 'umbrella_yellow', 0.15)


# ============================================================================================ neon (per instance)
def _tube_rect(b, x0, z0, x1, z1, y, m, r=0.07):
    pts = [(x0, y, z0), (x1, y, z0), (x1, y, z1), (x0, y, z1), (x0, y, z0)]
    b.sweep(pts, r, m, seg=5)


def neon_blade(text, neon, h=None, depth=3.4, board='sign_black'):
    """Vertical projecting blade sign, letters stacked, neon on both faces, tube border. Origin = wall mount bottom."""
    b = MB()
    n = len(text)
    step = 1.35
    h = h or (n * step + 0.9)
    y0, y1 = -depth - 0.5, -0.5
    b.box((-0.28, y0, 0), (0.28, y1, h), board, bev=0.08)
    for z in (h * 0.15, h * 0.85):
        b.box((-0.1, -0.5, z - 0.15), (0.1, 0.0, z + 0.15), 'metal_dark', bev=0.02)
    yc = (y0 + y1) / 2
    for i, ch in enumerate(text):
        z = h - 0.45 - step * (i + 0.5)
        b.text(ch, step * 0.86, neon, T(-0.3, yc, z) @ rotz(-90), extrude=0.05)
        b.text(ch, step * 0.86, neon, T(0.3, yc, z) @ rotz(90), extrude=0.05)
    for sx in (-0.33, 0.33):
        pts = [(sx, y0 + 0.2, 0.2), (sx, y1 - 0.2, 0.2), (sx, y1 - 0.2, h - 0.2), (sx, y0 + 0.2, h - 0.2), (sx, y0 + 0.2, 0.2)]
        b.sweep(pts, 0.06, neon, seg=5)
    return b


def neon_box(text, neon, w, h=2.6, board='sign_black', size=None, border=None):
    """Flat wall sign with neon lettering and a tube border in a second colour. Origin = bottom centre on the wall."""
    b = MB()
    b.box((-w / 2, -0.45, 0), (w / 2, 0, h), board, bev=0.08)
    b.text(text, size or h * 0.58, neon, T(0, -0.47, h / 2), extrude=0.06)
    _tube_rect(b, -w / 2 + 0.25, 0.25, w / 2 - 0.25, h - 0.25, -0.5, border or neon, r=0.06)
    return b


def lantern_string(a, b_, n, sag, rnd):
    """Wire between two wall points with n red paper lanterns hanging from it."""
    b = MB()
    a, b_ = Vector(a), Vector(b_)
    pts = [a.lerp(b_, t) - Vector((0, 0, 4 * sag * t * (1 - t))) for t in [i / 20 for i in range(21)]]
    b.sweep(pts, 0.035, 'black', seg=4)
    for k in range(n):
        t = (k + 0.5) / n
        p = a.lerp(b_, t) - Vector((0, 0, 4 * sag * t * (1 - t)))
        drop = rnd.uniform(0.3, 0.8)
        b.cyl(p, p - Vector((0, 0, drop)), 0.02, 'black', seg=4)
        c = p - Vector((0, 0, drop))
        b.cyl(c, c - Vector((0, 0, 0.15)), 0.12, 'metal_dark', seg=6)
        b.cyl(c - Vector((0, 0, 0.15)), c - Vector((0, 0, 0.55)), 0.3, 'paper_lantern', seg=10, r1=0.5)
        b.cyl(c - Vector((0, 0, 0.55)), c - Vector((0, 0, 1.25)), 0.5, 'paper_lantern', seg=10, r1=0.3)
        b.cyl(c - Vector((0, 0, 1.25)), c - Vector((0, 0, 1.4)), 0.12, 'metal_dark', seg=6)
    return b, [a.lerp(b_, (k + 0.5) / n) - Vector((0, 0, 4 * sag * ((k + 0.5) / n) * (1 - (k + 0.5) / n) + 1.2))
               for k in range(n)]
