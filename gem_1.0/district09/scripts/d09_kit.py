"""District 09 - modular kit. Every builder returns an MB; build_kit() turns each into a shared mesh 'KIT_<Name>'.

Grid: bay = 8 studs, upper storey = 11, ground storey = 13, wall thickness 1. Origin bottom-centre, front = -Y.
Wall modules occupy y in [0, 1]; windows/doors/trim protrude toward -Y from y = 0.
"""
import math
import random

from mathutils import Matrix, Vector

from d09_lib import MB, T, rotz, log

BAY = 8.0
H_UP = 11.0
H_GF = 13.0
WT = 1.0
WIN = (-2.0, 2.6, 2.0, 8.6)        # window opening in an upper bay (x0, z0, x1, z1)
GF_WIN = (-2.2, 3.2, 2.2, 9.6)
DOOR = (-2.0, 0.0, 2.0, 7.5)

KIT = {}          # name -> builder
META = {}         # name -> dict(group=..., desc=...)


def module(name, group, desc=''):
    def deco(fn):
        KIT[name] = fn
        META[name] = dict(group=group, desc=desc)
        return fn
    return deco


# ============================================================================================ walls
def _wall_bay(m, h, w=BAY, openings=()):
    b = MB()
    b.wall(w, h, WT, m, openings=openings)
    return b


@module('WallBay_Blank', 'structure', '8x11 brick bay')
def wall_blank():
    return _wall_bay('brick_red', H_UP)


@module('WallBay_Blank4', 'structure', '4x11 filler bay')
def wall_blank4():
    return _wall_bay('brick_red', H_UP, w=4)


@module('WallBay_Window', 'structure', '8x11 bay with 4x6 window opening')
def wall_window():
    return _wall_bay('brick_red', H_UP, openings=[WIN])


@module('WallBayGF_Blank', 'structure', '8x13 ground bay')
def wall_gf_blank():
    return _wall_bay('brick_red', H_GF)


@module('WallBayGF_Blank4', 'structure', '4x13 ground filler')
def wall_gf_blank4():
    return _wall_bay('brick_red', H_GF, w=4)


@module('WallBayGF_Window', 'structure', '8x13 ground bay with window')
def wall_gf_window():
    return _wall_bay('brick_red', H_GF, openings=[GF_WIN])


@module('WallBayGF_Door', 'structure', '8x13 ground bay with 4x7.5 door')
def wall_gf_door():
    return _wall_bay('brick_red', H_GF, openings=[DOOR])


@module('Storefront', 'structure', '16x13 shop bay: piers, display glass, door, bulkhead, fascia')
def storefront(shutter=False):
    b = MB()
    W = 16.0
    op = (-7.0, 0.0, 7.0, 9.4)
    b.wall(W, H_GF, WT, 'brick_red', openings=[op])
    fr = 'frame_dark'
    # fascia board (sign band) across the top of the opening
    b.box((-7.6, -0.35, 9.4), (7.6, 0.05, 12.2), 'trim', bev=0.08)
    b.box((-7.8, -0.55, 12.2), (7.8, 0.05, 12.6), 'trim', bev=0.08)
    # bulkhead + display glass + door
    b.box((-7.0, 0.05, 0.0), (-2.2, 0.75, 2.2), 'concrete', bev=0.06)
    b.box((2.2, 0.05, 0.0), (7.0, 0.75, 2.2), 'concrete', bev=0.06)
    for x0, x1 in ((-7.0, -2.2), (2.2, 7.0)):
        b.box((x0, 0.2, 2.2), (x1, 0.45, 9.4), 'glass_shop', bev=0.0)
        b.box((x0, 0.0, 2.2), (x1, 0.5, 2.55), fr, bev=0.04)
        b.box((x0, 0.0, 9.0), (x1, 0.5, 9.4), fr, bev=0.04)
        for xm in (x0, (x0 + x1) / 2, x1):
            b.box((xm - 0.18, 0.0, 2.2), (xm + 0.18, 0.5, 9.4), fr, bev=0.04)
    # door
    b.box((-2.2, 0.0, 0.0), (2.2, 0.5, 9.4), fr, bev=0.04, faces=('-y',))
    b.box((-1.9, 0.35, 0.0), (1.9, 0.6, 7.6), 'glass_shop', bev=0.0)
    b.box((-2.2, 0.1, 7.6), (2.2, 0.55, 8.0), fr, bev=0.04)
    b.box((-2.2, 0.1, 0.0), (-1.85, 0.55, 9.4), fr, bev=0.03)
    b.box((1.85, 0.1, 0.0), (2.2, 0.55, 9.4), fr, bev=0.03)
    b.box((-0.08, 0.1, 0.0), (0.08, 0.5, 7.6), fr, bev=0.0)
    b.box((-1.6, 0.0, 3.4), (-0.4, 0.3, 3.6), 'chrome', bev=0.03)
    b.box((0.4, 0.0, 3.4), (1.6, 0.3, 3.6), 'chrome', bev=0.03)
    # step
    b.box((-2.6, -0.8, 0.0), (2.6, 0.2, 0.35), 'concrete', bev=0.06)
    # shop interior seen through the glass: back wall, floor, shelving with stock, counter
    b.box((-7.0, 3.2, 0.0), (7.0, 3.4, 9.4), 'shop_back', bev=0.0)
    b.box((-7.0, 1.0, 0.0), (7.0, 3.2, 0.05), 'wood_dark', bev=0.0)
    b.box((-7.0, 1.0, 9.2), (7.0, 3.2, 9.4), 'shop_back', bev=0.0)
    rs = random.Random(17)
    for x0, x1 in ((-6.8, -2.6), (2.6, 6.8)):
        for z in (1.2, 3.0, 4.8, 6.6):
            b.box((x0, 2.2, z), (x1, 3.2, z + 0.15), 'wood_light', bev=0.0)
            x = x0 + 0.1
            while x < x1 - 0.5:
                w = rs.uniform(0.3, 0.7)
                b.box((x, 2.4, z + 0.15), (x + w, 3.1, z + 0.15 + rs.uniform(0.5, 1.2)),
                      rs.choice(['sign_red', 'sign_yellow', 'cardboard', 'sign_cream', 'book_b', 'plastic_blue']), bev=0.0)
                x += w + rs.uniform(0.05, 0.3)
    b.box((-1.8, 1.4, 0.0), (1.8, 2.2, 3.4), 'wood_dark', bev=0.05)
    if shutter:
        # roll shutter half/fully down over the display windows + housing
        b.box((-7.2, -0.6, 9.4), (7.2, 0.0, 10.4), 'metal_grey', bev=0.1)
        for i in range(30):
            z = 9.4 - (i + 1) * 0.3
            if z < 0.2:
                break
            b.box((-7.0, -0.35, z), (7.0, -0.1, z + 0.27), 'metal_grey', bev=0.04)
    return b


@module('Storefront_Shutter', 'structure', 'storefront with roll shutter down')
def storefront_shutter():
    return storefront(shutter=True)


@module('GarageBay', 'structure', '8x13 bay with roll-up garage shutter')
def garage_bay():
    b = MB()
    op = (-3.2, 0.0, 3.2, 8.0)
    b.wall(BAY, H_GF, WT, 'brick_red', openings=[op])
    b.box((-3.6, -0.6, 8.0), (3.6, 0.1, 9.0), 'metal_grey', bev=0.1)
    for i in range(26):
        z = i * 0.31
        b.box((-3.2, 0.2, z), (3.2, 0.45, z + 0.29), 'metal_grey', bev=0.04)
    b.box((-3.5, -0.2, 0), (-3.2, 0.5, 8.0), 'metal_dark', bev=0.03)
    b.box((3.2, -0.2, 0), (3.5, 0.5, 8.0), 'metal_dark', bev=0.03)
    return b


# ============================================================================================ windows
def _window(kind='std', w=4.0, z0=2.6, z1=8.6, frame='frame_dark'):
    b = MB()
    x0, x1 = -w / 2, w / 2
    # stone sill + lintel (protruding)
    b.box((x0 - 0.45, -0.5, z0 - 0.45), (x1 + 0.45, 0.25, z0), 'trim', bev=0.08)
    b.box((x0 - 0.4, -0.3, z1), (x1 + 0.4, 0.15, z1 + 0.75), 'trim', bev=0.08)
    b.box((-0.35, -0.38, z1 + 0.05), (0.35, 0.15, z1 + 0.85), 'trim', bev=0.06)  # keystone
    fd = 0.35  # frame recess
    t = 0.28
    b.box((x0, fd, z0), (x0 + t, fd + 0.3, z1), frame, bev=0.03)
    b.box((x1 - t, fd, z0), (x1, fd + 0.3, z1), frame, bev=0.03)
    b.box((x0, fd, z0), (x1, fd + 0.3, z0 + t), frame, bev=0.03)
    b.box((x0, fd, z1 - t), (x1, fd + 0.3, z1), frame, bev=0.03)
    zm = (z0 + z1) / 2
    gl = 'glass_clear' if kind == 'clear' else ('window_lit' if kind == 'lit' else 'glass')
    if kind == 'boarded':
        for i, (a, c) in enumerate(((z0 + 0.2, z0 + 1.6), (z0 + 1.8, z0 + 3.1), (z0 + 3.3, z0 + 4.6), (z0 + 4.8, z1 - 0.2))):
            b.box((x0 + 0.1, fd - 0.25 - 0.02 * i, a), (x1 - 0.1, fd - 0.02 * i, c), 'wood_light', bev=0.05)
        b.box((x0 + 0.3, fd - 0.05, z0 + 0.3), (x1 - 0.3, fd + 0.1, z1 - 0.3), 'black', bev=0.0)
        return b
    # sashes: lower + upper with meeting rail and muntin
    b.box((x0 + t, fd + 0.12, zm - 0.12), (x1 - t, fd + 0.3, zm + 0.12), frame, bev=0.03)
    b.box((-0.08, fd + 0.12, z0 + t), (0.08, fd + 0.3, z1 - t), frame, bev=0.0)
    if kind == 'blinds':
        b.box((x0 + t, fd + 0.33, zm - 0.6), (x1 - t, fd + 0.38, z1 - t), 'blinds', bev=0.0)
        b.box((x0 + t, fd + 0.4, z0 + t), (x1 - t, fd + 0.45, zm), gl, bev=0.0)
        b.box((x0 + t, fd + 0.3, z0 + t), (x1 - t, fd + 0.32, z1 - t), 'glass_clear', bev=0.0)
    elif kind == 'curtain':
        b.box((x0 + t, fd + 0.4, z0 + t), (x1 - t, fd + 0.45, z1 - t), gl, bev=0.0)
        for i, xx in enumerate((x0 + t, x1 - t - 1.1)):
            pts = []
            b.box((xx, fd + 0.32, z0 + t + 0.3), (xx + 1.1, fd + 0.38, z1 - t), 'curtain', bev=0.02)
    else:
        b.box((x0 + t, fd + 0.25, z0 + t), (x1 - t, fd + 0.3, z1 - t), gl, bev=0.0)
        if kind == 'clear':
            b.box((x0 + t, fd + 0.22, z0 + t), (x1 - t, fd + 0.24, z1 - t), 'glass_clear', bev=0.0)
    if kind == 'ac':
        # window AC unit sitting on the lower sash, sticking out
        b.box((-1.5, -1.0, z0 + 0.05), (1.5, fd + 0.3, z0 + 1.9), 'galv', bev=0.1)
        for i in range(6):
            x = -1.2 + i * 0.48
            b.box((x, -1.05, z0 + 0.4), (x + 0.25, -0.95, z0 + 1.6), 'metal_grey', bev=0.0)
        b.box((-1.6, -0.2, z0 + 1.9), (1.6, fd + 0.3, z0 + 2.2), frame, bev=0.03)
        b.box((-1.2, -0.9, z0 - 0.4), (-1.0, -0.2, z0 + 0.1), 'rust', bev=0.0)
        b.box((1.0, -0.9, z0 - 0.4), (1.2, -0.2, z0 + 0.1), 'rust', bev=0.0)
    return b


@module('Win_Std', 'window', 'double-hung window, stone sill+lintel')
def win_std():
    return _window('std')


@module('Win_AC', 'window', 'window with AC unit')
def win_ac():
    return _window('ac')


@module('Win_Blinds', 'window', 'window with half-drawn blinds')
def win_blinds():
    return _window('blinds')


@module('Win_Curtain', 'window', 'window with curtains')
def win_curtain():
    return _window('curtain')


@module('Win_Boarded', 'window', 'boarded-up window')
def win_boarded():
    return _window('boarded')


@module('Win_Lit', 'window', 'window with warm interior light')
def win_lit():
    return _window('lit')


@module('Win_Clear', 'window', 'see-through window (apartment interior)')
def win_clear():
    return _window('clear')


@module('WinGF_Std', 'window', 'ground-floor window with bars')
def win_gf():
    b = _window('std', w=4.4, z0=GF_WIN[1], z1=GF_WIN[3])
    for i in range(7):
        x = -1.8 + i * 0.6
        b.cyl((x, -0.15, GF_WIN[1]), (x, -0.15, GF_WIN[3]), 0.06, 'metal_dark', seg=6)
    for z in (GF_WIN[1] + 0.4, GF_WIN[3] - 0.4):
        b.box((-2.2, -0.25, z - 0.08), (2.2, -0.05, z + 0.08), 'metal_dark', bev=0.0)
    return b


@module('Door_Res', 'door', 'residential entry: panel door, transom, frame, stoop')
def door_res():
    b = MB()
    x0, x1, z1 = DOOR[0], DOOR[2], DOOR[3]
    b.box((x0 - 0.5, -0.25, 0.4), (x0, 0.4, z1 + 0.6), 'trim', bev=0.06)
    b.box((x1, -0.25, 0.4), (x1 + 0.5, 0.4, z1 + 0.6), 'trim', bev=0.06)
    b.box((x0 - 0.7, -0.45, z1 + 0.6), (x1 + 0.7, 0.4, z1 + 1.3), 'trim', bev=0.08)
    b.box((x0, 0.4, 0.4), (x1, 0.7, z1 - 1.3), 'wood_dark', bev=0.04)
    for zz in (1.0, 3.6):
        b.box((x0 + 0.5, 0.3, zz), (-0.25, 0.42, zz + 2.2), 'wood_dark', bev=0.06)
        b.box((0.25, 0.3, zz), (x1 - 0.5, 0.42, zz + 2.2), 'wood_dark', bev=0.06)
    b.box((x0, 0.4, z1 - 1.3), (x1, 0.6, z1 - 1.1), 'frame_dark', bev=0.02)
    b.box((x0 + 0.2, 0.55, z1 - 1.1), (x1 - 0.2, 0.6, z1 - 0.1), 'glass', bev=0.0)
    b.box((1.2, 0.2, 3.4), (1.5, 0.4, 3.9), 'chrome', bev=0.04)
    # stoop: 2 steps
    b.box((x0 - 1.0, -2.2, 0.0), (x1 + 1.0, 0.4, 0.2), 'concrete', bev=0.06)
    b.box((x0 - 0.8, -1.2, 0.2), (x1 + 0.8, 0.4, 0.4), 'concrete', bev=0.06)
    return b


@module('Door_Metal', 'door', 'steel service door with frame and wall lamp')
def door_metal():
    b = MB()
    x0, x1, z1 = DOOR[0], DOOR[2], DOOR[3]
    b.box((x0 - 0.3, -0.15, 0), (x0, 0.5, z1 + 0.3), 'metal_dark', bev=0.03)
    b.box((x1, -0.15, 0), (x1 + 0.3, 0.5, z1 + 0.3), 'metal_dark', bev=0.03)
    b.box((x0 - 0.3, -0.15, z1), (x1 + 0.3, 0.5, z1 + 0.3), 'metal_dark', bev=0.03)
    b.box((x0, 0.35, 0), (x1, 0.6, z1), 'metal_grey', bev=0.03)
    b.box((x0 + 0.4, 0.3, 0.5), (x1 - 0.4, 0.38, 2.0), 'metal_grey', bev=0.02)
    b.box((1.3, 0.1, 3.5), (1.6, 0.35, 3.9), 'chrome', bev=0.03)
    b.box((-0.5, -0.6, z1 + 0.6), (0.5, 0.0, z1 + 1.2), 'metal_dark', bev=0.08)
    b.box((-0.35, -0.65, z1 + 0.5), (0.35, -0.1, z1 + 0.65), 'lamp_cool', bev=0.03)
    return b


# ============================================================================================ trim
@module('Band_8', 'trim', '8-wide stone floor band')
def band8():
    b = MB()
    b.box((-4, -0.35, -0.4), (4, 0.2, 0.4), 'trim', bev=0.0, faces=('-y', '+z', '-z'))
    b.box((-4, -0.5, 0.2), (4, -0.2, 0.45), 'trim', bev=0.0, faces=('-y', '+z', '-z'))
    return b


@module('Band_4', 'trim', '4-wide stone floor band')
def band4():
    b = MB()
    b.box((-2, -0.35, -0.4), (2, 0.2, 0.4), 'trim', bev=0.0, faces=('-y', '+z', '-z'))
    b.box((-2, -0.5, 0.2), (2, -0.2, 0.45), 'trim', bev=0.0, faces=('-y', '+z', '-z'))
    return b


def _quoin(h):
    b = MB()
    # column wrapping the corner: occupies x,y in [-0.4, 2.2] relative to the corner (outside = negative)
    b.box((-0.35, -0.35, 0), (2.0, 0.95, h), 'trim', bev=0.05)
    b.box((-0.35, 0.95, 0), (0.95, 2.0, h), 'trim', bev=0.05)
    z = 0.3
    i = 0
    while z + 1.0 < h:
        L = 2.6 if i % 2 == 0 else 1.8
        b.box((-0.5, -0.5, z), (L - 0.4, 0.4, z + 0.85), 'trim', bev=0.1)
        b.box((-0.5, -0.5, z), (0.4, L - 0.4, z + 0.85), 'trim', bev=0.1)
        z += 1.15
        i += 1
    return b


@module('Quoin_11', 'trim', 'corner quoin column, upper storey')
def quoin11():
    return _quoin(H_UP)


@module('Quoin_13', 'trim', 'corner quoin column, ground storey')
def quoin13():
    return _quoin(H_GF)


# ============================================================================================ fire escape
FE_W = 16.0
FE_D = 4.2


def _fe_landing(open_x):
    """Landing at z=0 (top of grate at 0.25). Outer band y in [-FE_D, -1.9] is open over open_x=(a, b)."""
    b = MB()
    a, c = open_x
    m = 'fe_metal'
    b.box((-FE_W / 2, -1.9, 0.0), (FE_W / 2, -0.1, 0.25), 'grate', bev=0.0)
    if a > -FE_W / 2:
        b.box((-FE_W / 2, -FE_D, 0.0), (a, -1.9, 0.25), 'grate', bev=0.0)
    if c < FE_W / 2:
        b.box((c, -FE_D, 0.0), (FE_W / 2, -1.9, 0.25), 'grate', bev=0.0)
    # perimeter angle
    b.box((-FE_W / 2, -FE_D - 0.1, -0.3), (FE_W / 2, -FE_D + 0.15, 0.3), m, bev=0.03)
    for x in (-FE_W / 2, FE_W / 2):
        b.box((x - 0.12, -FE_D, -0.3), (x + 0.12, 0, 0.3), m, bev=0.03)
    # brackets to wall
    for x in (-FE_W / 2 + 1, 0, FE_W / 2 - 1):
        b.prism([(0.0, -0.25), (0.0, 0.25), (-FE_D + 0.4, 0.25), (-0.4, -2.6)], x - 0.1, x + 0.1, m, axis='x')
    # railing: posts, top rail, mid rail, balusters
    H = 3.4
    for x in (-FE_W / 2, -FE_W / 4, 0, FE_W / 4, FE_W / 2):
        b.box((x - 0.1, -FE_D - 0.1, 0.25), (x + 0.1, -FE_D + 0.1, H), m, bev=0.02)
    b.box((-FE_W / 2, -FE_D - 0.12, H - 0.15), (FE_W / 2, -FE_D + 0.12, H + 0.05), m, bev=0.03)
    b.box((-FE_W / 2, -FE_D - 0.08, 1.7), (FE_W / 2, -FE_D + 0.08, 1.85), m, bev=0.0)
    n = int(FE_W / 0.55)
    for i in range(n + 1):
        x = -FE_W / 2 + i * FE_W / n
        b.box((x - 0.04, -FE_D - 0.04, 0.25), (x + 0.04, -FE_D + 0.04, H - 0.1), m, bev=0.0)
    for x in (-FE_W / 2, FE_W / 2):
        b.box((x - 0.12, -FE_D, H - 0.15), (x + 0.12, -0.1, H + 0.05), m, bev=0.02)
        b.box((x - 0.08, -FE_D, 1.7), (x + 0.08, -0.1, 1.85), m, bev=0.0)
        for k in range(1, 7):
            y = -FE_D + k * (FE_D - 0.2) / 7
            b.box((x - 0.04, y - 0.04, 0.25), (x + 0.04, y + 0.04, H - 0.1), m, bev=0.0)
    return b


@module('FE_Landing_A', 'fire_escape', 'fire-escape landing, stair opening on the left')
def fe_landing_a():
    return _fe_landing((-6.8, 3.2))


@module('FE_Landing_B', 'fire_escape', 'fire-escape landing, stair opening on the right')
def fe_landing_b():
    return _fe_landing((-3.2, 6.8))


@module('FE_Landing_Top', 'fire_escape', 'top landing (no opening)')
def fe_landing_top():
    return _fe_landing((0, 0))


def _fe_stair(direction):
    """Flight from (x=-6*d, z=0.25) up to (x=+3*d, z=11.25) in band y in [-3.9, -1.95]."""
    b = MB()
    m = 'fe_metal'
    d = direction
    xa, xb = -6.3 * d, 3.0 * d
    za, zb = 0.25, H_UP + 0.25
    y0, y1 = -3.95, -1.95
    L = Vector((xb - xa, 0, zb - za))
    for y in (y0, y1 - 0.15):
        # stringer: thin slanted plate
        p = [Vector((xa, y, za)), Vector((xb, y, zb))]
        dirv = (p[1] - p[0]).normalized()
        nrm = Vector((-dirv.z, 0, dirv.x)) * 0.45
        pts = [p[0] - nrm * 0.0, p[1], p[1] - nrm, p[0] - nrm]
        prof = [(q.x, q.z) for q in pts]
        if d > 0:
            prof = list(reversed(prof))
        b.prism(prof, y, y + 0.15, m, axis='y')
    steps = 14
    for i in range(1, steps):
        t = i / steps
        x = xa + (xb - xa) * t
        z = za + (zb - za) * t - 0.15
        b.box((x - 0.45, y0 + 0.15, z - 0.12), (x + 0.45, y1 - 0.15, z), 'grate', bev=0.0)
    # handrails (outer + inner)
    for y in (y0 - 0.05, y1 - 0.05):
        pts = [Vector((xa, y, za + 3.2)), Vector((xb, y, zb + 3.2))]
        b.sweep(pts, 0.08, m, seg=5)
        for t in (0.0, 0.33, 0.66, 1.0):
            px = xa + (xb - xa) * t
            pz = za + (zb - za) * t
            b.box((px - 0.07, y - 0.07, pz), (px + 0.07, y + 0.07, pz + 3.2), m, bev=0.0)
    return b


@module('FE_Stair_R', 'fire_escape', 'fire-escape stair flight rising to +X')
def fe_stair_r():
    return _fe_stair(1)


@module('FE_Stair_L', 'fire_escape', 'fire-escape stair flight rising to -X')
def fe_stair_l():
    return _fe_stair(-1)


@module('FE_Ladder', 'fire_escape', 'drop ladder under the lowest landing')
def fe_ladder():
    b = MB()
    m = 'fe_metal'
    for x in (-0.9, 0.9):
        b.box((x - 0.08, -0.08, 0), (x + 0.08, 0.08, 8.0), m, bev=0.02)
    for i in range(12):
        z = 0.5 + i * 0.62
        b.cyl((-0.9, 0, z), (0.9, 0, z), 0.05, m, seg=6)
    return b


# ============================================================================================ awnings & signs
@module('Awning_16', 'shop', '16-wide striped canvas awning (material swapped per shop)')
def awning16():
    b = MB()
    W, P, H = 16.4, 3.6, 2.2
    # slope: from wall (y=0, z=H) to front (y=-P, z=0) + valance
    prof = [(0.0, H), (0.0, H + 0.12), (-P, 0.12), (-P, 0.0)]
    b.prism([(y, z) for y, z in prof], -W / 2, W / 2, 'awning_red', axis='x')
    # valance with scallops
    n = 16
    for i in range(n):
        x0 = -W / 2 + i * W / n
        b.box((x0 + 0.03, -P - 0.06, -0.9), (x0 + W / n - 0.03, -P + 0.04, 0.12), 'awning_red', bev=0.0)
    # frame rods
    b.cyl((-W / 2, -P + 0.1, 0.0), (W / 2, -P + 0.1, 0.0), 0.08, 'metal_dark', seg=6)
    for x in (-W / 2 + 0.2, 0, W / 2 - 0.2):
        b.cyl((x, 0.0, H - 0.2), (x, -P + 0.1, 0.0), 0.06, 'metal_dark', seg=6)
    return b


@module('Awning_Box_8', 'shop', '8-wide flat metal box awning')
def awning_box8():
    b = MB()
    b.box((-4.2, -2.6, 0), (4.2, 0, 0.6), 'metal_grey', bev=0.1)
    b.box((-4.2, -2.7, -0.2), (4.2, -2.5, 0.7), 'metal_grey', bev=0.05)
    b.prism([(0.0, 0.6), (0.0, 1.8), (-0.2, 1.8), (-2.4, 0.6)], -3.8, -3.6, 'metal_dark', axis='x')
    b.prism([(0.0, 0.6), (0.0, 1.8), (-0.2, 1.8), (-2.4, 0.6)], 3.6, 3.8, 'metal_dark', axis='x')
    return b


def sign_board(text, w, h, board, ink, depth=0.35, frame='metal_dark', size=None, lit=False):
    b = MB()
    b.box((-w / 2, -depth, 0), (w / 2, 0, h), board, bev=0.08)
    b.box((-w / 2 - 0.12, -depth - 0.05, -0.12), (w / 2 + 0.12, -depth + 0.1, 0.05), frame, bev=0.02)
    b.box((-w / 2 - 0.12, -depth - 0.05, h - 0.05), (w / 2 + 0.12, -depth + 0.1, h + 0.12), frame, bev=0.02)
    sz = size or h * 0.62
    b.text(text, sz, ink, T(0, -depth - 0.01, h / 2), extrude=0.05)
    if lit:
        for x in (-w / 3, 0, w / 3):
            b.cyl((x, -depth, h + 0.1), (x, -depth - 0.9, h + 0.7), 0.06, 'metal_dark', seg=5)
            b.cyl((x, -depth - 0.9, h + 0.55), (x, -depth - 0.9, h + 0.85), 0.25, 'metal_dark', seg=8, r1=0.12)
    return b


def blade_sign(text, h, board, ink):
    b = MB()
    b.box((-0.25, -3.2, 0), (0.25, -0.6, h), board, bev=0.1)
    b.box((-0.12, -0.6, h * 0.2), (0.12, 0.0, h * 0.28), 'metal_dark', bev=0.02)
    b.box((-0.12, -0.6, h * 0.72), (0.12, 0.0, h * 0.8), 'metal_dark', bev=0.02)
    step = h / (len(text) + 1)
    for i, ch in enumerate(text):
        z = h - step * (i + 1)
        b.text(ch, step * 0.8, ink, T(-0.26, -1.9, z) @ rotz(90), extrude=0.04)
        b.text(ch, step * 0.8, ink, T(0.26, -1.9, z) @ rotz(-90), extrude=0.04)
    return b


# ============================================================================================ roof
@module('Roof_AC', 'roof', 'rooftop condenser unit')
def roof_ac():
    b = MB()
    b.box((-2.2, -1.6, 0.3), (2.2, 1.6, 3.0), 'galv', bev=0.12)
    b.box((-2.4, -1.8, 0), (2.4, 1.8, 0.3), 'metal_dark', bev=0.05)
    for x in (-1.0, 1.0):
        b.cyl((x, 0, 3.0), (x, 0, 3.15), 0.85, 'metal_dark', seg=16)
        b.cyl((x, 0, 3.15), (x, 0, 3.2), 0.2, 'metal_grey', seg=8)
    for i in range(8):
        z = 0.6 + i * 0.28
        b.box((-2.0, -1.65, z), (2.0, -1.6, z + 0.12), 'metal_grey', bev=0.0)
    return b


@module('Roof_Vent', 'roof', 'mushroom vent')
def roof_vent():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 1.8), 0.35, 'galv', seg=10)
    b.cyl((0, 0, 1.8), (0, 0, 2.3), 0.75, 'galv', seg=12, r1=0.2)
    b.cyl((0, 0, 0), (0, 0, 0.2), 0.6, 'metal_dark', seg=10)
    return b


@module('Roof_Pipe', 'roof', 'vent stack pipe pair')
def roof_pipe():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 3.5), 0.22, 'metal_dark', seg=8)
    b.cyl((0.8, 0.3, 0), (0.8, 0.3, 2.6), 0.18, 'metal_dark', seg=8)
    b.cyl((0, 0, 3.5), (0, 0, 3.7), 0.3, 'metal_dark', seg=8)
    return b


@module('Roof_Bulkhead', 'roof', 'stair bulkhead with door')
def roof_bulkhead():
    b = MB()
    b.box((-4.5, -3.5, 0), (4.5, 3.5, 8.5), 'brick_brown', bev=0.05)
    b.box((-4.8, -3.8, 8.5), (4.8, 3.8, 9.1), 'trim', bev=0.1)
    b.box((-1.6, -3.7, 0), (1.6, -3.4, 7.0), 'metal_grey', bev=0.04)
    b.box((-1.9, -3.75, 7.0), (1.9, -3.4, 7.3), 'metal_dark', bev=0.03)
    return b


@module('Roof_WaterTank', 'roof', 'timber water tank on steel legs')
def roof_tank():
    b = MB()
    for x in (-2.6, 2.6):
        for y in (-2.6, 2.6):
            b.box((x - 0.2, y - 0.2, 0), (x + 0.2, y + 0.2, 5.0), 'metal_dark', bev=0.03)
    b.box((-3.2, -3.2, 5.0), (3.2, 3.2, 5.4), 'metal_dark', bev=0.05)
    b.cyl((0, 0, 5.4), (0, 0, 11.0), 3.6, 'wood_pole', seg=20, bev=0.1)
    for z in (6.2, 8.0, 9.8):
        b.cyl((0, 0, z), (0, 0, z + 0.18), 3.68, 'metal_dark', seg=20)
    b.cyl((0, 0, 11.0), (0, 0, 13.2), 3.8, 'metal_dark', seg=20, r1=0.25)
    for i in range(3):
        a = i * 2.1
        b.box((-0.1, -0.1, 5.4), (0.1, 0.1, 11.0), 'metal_dark', bev=0.0,
              M=rotz(math.degrees(a)) @ T(3.62, 0, 0))
    return b


@module('Billboard', 'roof', 'rooftop billboard frame + faded board')
def billboard():
    b = MB()
    for x in (-6, 0, 6):
        b.box((x - 0.2, 0.6, 0), (x + 0.2, 1.0, 9.0), 'metal_dark', bev=0.03)
        b.prism([(0.6, 0.0), (3.2, 0.0), (1.0, 6.0), (0.6, 6.0)], x - 0.1, x + 0.1, 'metal_dark', axis='x')
    b.box((-8, -0.1, 4.0), (8, 0.5, 11.0), 'sign_red', bev=0.1)
    b.box((-7.5, -0.15, 4.4), (7.5, -0.05, 10.6), 'sign_cream', bev=0.0)
    b.text('FRESH', 2.4, 'sign_text_red', T(-2.5, -0.17, 8.6), extrude=0.04)
    b.text('COLA', 2.4, 'sign_text_dark', T(-2.5, -0.17, 6.0), extrude=0.04)
    b.cyl((4.2, -0.2, 7.5), (4.2, -0.2, 7.55), 2.2, 'sign_red', seg=20)
    b.box((-8, -1.6, 3.6), (8, 0.5, 3.9), 'grate', bev=0.0)
    return b


@module('Skylight', 'roof', 'roof skylight box')
def skylight():
    b = MB()
    b.box((-3, -2.2, 0), (3, 2.2, 1.0), 'metal_grey', bev=0.08)
    b.prism([(-2.0, 1.0), (2.0, 1.0), (0.0, 2.6)], -2.8, 2.8, 'glass', axis='x')
    return b


# ============================================================================================ services
@module('AC_Wall', 'services', 'wall-mounted condenser on a bracket')
def ac_wall():
    b = MB()
    b.box((-1.6, -1.6, 0.25), (1.6, -0.15, 2.5), 'galv', bev=0.12)
    b.cyl((-0.3, -1.6, 1.35), (-0.3, -1.68, 1.35), 0.85, 'metal_dark', seg=16)
    b.cyl((-0.3, -1.68, 1.35), (-0.3, -1.72, 1.35), 0.15, 'metal_grey', seg=8)
    for i in range(5):
        b.box((-1.15, -1.7, 0.55 + i * 0.4), (0.55, -1.65, 0.6 + i * 0.4), 'metal_grey', bev=0.0)
    b.box((0.9, -1.62, 0.6), (1.4, -1.55, 2.2), 'metal_grey', bev=0.0)
    for x in (-1.3, 1.3):
        b.prism([(0.0, 0.0), (0.0, 0.25), (-1.7, 0.25), (-0.3, -1.2), (0.0, -1.2)], x - 0.08, x + 0.08, 'metal_dark', axis='x')
    b.sweep([(0.9, -0.2, 1.0), (0.9, -0.1, 0.2), (0.9, -0.05, -3.0)], 0.06, 'metal_dark', seg=5)
    return b


@module('Downpipe_11', 'services', 'downpipe segment, one storey')
def downpipe():
    b = MB()
    b.cyl((0, -0.55, 0), (0, -0.55, H_UP), 0.3, 'metal_grey', seg=8)
    for z in (1.0, H_UP - 1.0):
        b.box((-0.4, -0.6, z), (0.4, 0.0, z + 0.25), 'metal_dark', bev=0.02)
    return b


@module('Downpipe_Shoe', 'services', 'downpipe outlet shoe')
def downpipe_shoe():
    b = MB()
    b.sweep([(0, -0.55, 2.0), (0, -0.55, 0.8), (0, -1.0, 0.35), (0, -1.6, 0.3)], 0.3, 'metal_grey', seg=8)
    return b


@module('Duct_8', 'services', '8-long galvanised duct with straps')
def duct8():
    b = MB()
    b.box((-4, -2.0, -0.8), (4, -0.5, 0.8), 'galv', bev=0.1)
    for x in (-3.0, 0.0, 3.0):
        b.box((x - 0.12, -2.05, -0.85), (x + 0.12, -0.45, 0.85), 'galv', bev=0.03)
        b.box((x - 0.06, -0.5, -0.1), (x + 0.06, 0.0, 0.1), 'metal_dark', bev=0.0)
    return b


@module('Duct_Elbow', 'services', 'duct elbow turning down')
def duct_elbow():
    b = MB()
    b.box((-0.8, -2.0, -0.8), (0.8, -0.5, 0.8), 'galv', bev=0.1)
    b.box((-0.8, -2.0, -4.0), (0.8, -0.5, -0.8), 'galv', bev=0.1)
    b.box((-0.85, -2.05, -3.0), (0.85, -0.45, -2.8), 'galv', bev=0.03)
    b.box((-0.9, -2.3, -4.6), (0.9, -0.3, -4.0), 'metal_grey', bev=0.05)
    return b


@module('ElecBox', 'services', 'electrical box with meter and conduit')
def elec_box():
    b = MB()
    b.box((-1.0, -0.8, 0), (1.0, 0, 2.8), 'metal_grey', bev=0.08)
    b.box((-0.9, -0.85, 0.1), (0.9, -0.78, 2.7), 'metal_grey', bev=0.02)
    b.box((-0.1, -0.9, 1.3), (0.1, -0.84, 1.6), 'metal_dark', bev=0.0)
    b.cyl((0.4, -0.4, 2.8), (0.4, -0.4, 6.0), 0.1, 'metal_dark', seg=6)
    b.cyl((-0.4, -0.4, 0), (-0.4, -0.4, -0.01), 0.1, 'metal_dark', seg=6)
    b.box((1.4, -0.6, 1.2), (2.4, 0, 2.4), 'metal_grey', bev=0.08)
    b.cyl((1.9, -0.6, 1.9), (1.9, -0.75, 1.9), 0.35, 'glass', seg=12)
    return b


@module('LaundryLine', 'decor', 'laundry line with hanging clothes (8 long)')
def laundry():
    b = MB()
    rnd = random.Random(7)
    pts = [(x, 0, -0.6 * (1 - (x / 4) ** 2)) for x in [i * 0.5 - 4 for i in range(17)]]
    b.sweep(pts, 0.03, 'metal_dark', seg=4)
    cols = ['fabric', 'awning_teal', 'sign_cream', 'fabric_brown', 'sign_red', 'sign_blue']
    x = -3.4
    while x < 3.2:
        w = rnd.uniform(0.8, 1.4)
        h = rnd.uniform(1.2, 2.4)
        zc = -0.6 * (1 - ((x + w / 2) / 4) ** 2)
        b.box((x, -0.04, zc - h), (x + w, 0.04, zc), rnd.choice(cols), bev=0.0)
        x += w + rnd.uniform(0.2, 0.6)
    return b


# ============================================================================================ street
@module('Pole_Wood', 'street', 'timber utility pole with two crossarms and insulators (32 tall)')
def pole_wood():
    b = MB()
    b.cyl((0, 0, -0.5), (0, 0, 32.0), 0.48, 'wood_pole', seg=10, r1=0.36)
    for z, w in ((29.5, 9.0), (26.5, 7.0)):
        b.box((-w / 2, -0.35, z - 0.35), (w / 2, 0.35, z + 0.35), 'wood_pole', bev=0.08)
        for x in [-w / 2 + 0.5, -w / 4, w / 4, w / 2 - 0.5]:
            b.cyl((x, 0, z + 0.35), (x, 0, z + 1.05), 0.17, 'ceramic', seg=8, r1=0.12)
        b.cyl((-w / 3, 0, z - 0.35), (0, 0, z - 2.2), 0.06, 'metal_dark', seg=4)
        b.cyl((w / 3, 0, z - 0.35), (0, 0, z - 2.2), 0.06, 'metal_dark', seg=4)
    for z in range(4, 22, 2):
        b.box((-0.06, -0.8, z), (0.06, 0.0, z + 0.1), 'metal_dark', bev=0.0,
              M=rotz(90 if (z // 2) % 2 else 0))
    b.box((-0.66, -0.66, 7.0), (0.66, 0.66, 7.2), 'metal_dark', bev=0.0)
    return b


@module('Transformer', 'street', 'pole-top transformer can with bracket')
def transformer():
    b = MB()
    b.cyl((0, -1.4, 0), (0, -1.4, 3.4), 1.05, 'metal_grey', seg=16, bev=0.08)
    b.cyl((0, -1.4, 3.4), (0, -1.4, 3.6), 1.12, 'metal_dark', seg=16)
    for x in (-0.5, 0.5):
        b.cyl((x, -1.4, 3.6), (x, -1.4, 4.4), 0.15, 'ceramic', seg=8)
    b.box((-0.3, -0.7, 0.6), (0.3, 0.0, 0.9), 'metal_dark', bev=0.02)
    b.box((-0.3, -0.7, 2.6), (0.3, 0.0, 2.9), 'metal_dark', bev=0.02)
    return b


@module('StreetLight', 'street', 'cobra-head street light (22 tall)')
def street_light():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.8), 0.55, 'metal_grey', seg=10, r1=0.4)
    b.cyl((0, 0, 0.8), (0, 0, 21.0), 0.3, 'metal_grey', seg=10, r1=0.2)
    b.sweep([(0, 0, 20.0), (0, -1.0, 21.4), (0, -3.0, 21.8), (0, -5.0, 21.8)], 0.14, 'metal_grey', seg=6)
    b.box((-0.6, -6.6, 21.3), (0.6, -4.6, 22.1), 'metal_grey', bev=0.2)
    b.box((-0.45, -6.4, 21.2), (0.45, -4.8, 21.35), 'lamp_cool', bev=0.05)
    return b


@module('Hydrant', 'street', 'fire hydrant')
def hydrant():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.3), 0.55, 'sign_red', seg=12)
    b.cyl((0, 0, 0.3), (0, 0, 2.0), 0.4, 'sign_red', seg=12)
    b.cyl((0, 0, 2.0), (0, 0, 2.5), 0.45, 'sign_red', seg=12, r1=0.15)
    for d in ((1, 0), (-1, 0), (0, -1)):
        b.cyl((0, 0, 1.4), (d[0] * 0.65, d[1] * 0.65, 1.4), 0.18, 'sign_red', seg=8)
    return b


@module('Manhole', 'street', 'manhole cover')
def manhole():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.06), 1.9, 'metal_dark', seg=20)
    for i in range(-3, 4):
        b.box((-1.5, i * 0.42 - 0.08, 0.06), (1.5, i * 0.42 + 0.08, 0.1), 'rust', bev=0.0)
    return b


@module('Bench', 'street', 'wood slat bench with steel frame')
def bench():
    b = MB()
    for i in range(3):
        y = -0.7 + i * 0.55
        b.box((-3.4, y, 1.5), (3.4, y + 0.42, 1.68), 'wood_bench', bev=0.05)
    for i in range(2):
        z = 2.2 + i * 0.6
        b.box((-3.4, 0.75, z), (3.4, 0.9, z + 0.42), 'wood_bench', bev=0.05)
    for x in (-2.9, 2.9):
        b.box((x - 0.1, -0.7, 0), (x + 0.1, -0.5, 1.5), 'metal_dark', bev=0.02)
        b.box((x - 0.1, 0.6, 0), (x + 0.1, 0.8, 3.3), 'metal_dark', bev=0.02)
        b.box((x - 0.1, -0.7, 1.35), (x + 0.1, 0.8, 1.5), 'metal_dark', bev=0.02)
        b.box((x - 0.1, -0.7, 2.2), (x + 0.1, -0.5, 2.3), 'metal_dark', bev=0.02)
    return b


@module('TrashCan', 'street', 'wire mesh street bin')
def trash_can():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 3.0), 0.95, 'metal_dark', seg=14, cap=False)
    b.cyl((0, 0, 0.05), (0, 0, 2.6), 0.88, 'trashbag', seg=12)
    b.cyl((0, 0, 2.9), (0, 0, 3.1), 1.0, 'metal_dark', seg=14)
    b.cyl((0, 0, 0), (0, 0, 0.15), 1.0, 'metal_dark', seg=14)
    return b


@module('Barrier', 'street', 'striped road barrier')
def barrier():
    b = MB()
    b.box((-4, -0.12, 2.0), (4, 0.12, 3.0), 'hazard', bev=0.05)
    b.box((-4, -0.12, 0.8), (4, 0.12, 1.5), 'hazard', bev=0.05)
    for x in (-3.4, 3.4):
        b.prism([(-0.9, 0), (0.9, 0), (0.1, 3.2), (-0.1, 3.2)], x - 0.12, x + 0.12, 'metal_grey', axis='x')
    return b


@module('Dumpster', 'street', 'green steel dumpster with lids')
def dumpster():
    b = MB()
    prof = [(-2.6, 0.5), (2.6, 0.5), (2.9, 4.6), (-2.6, 4.6)]
    b.prism(prof, -4.5, 4.5, 'dumpster', axis='x')
    b.box((-4.6, -2.7, 4.4), (4.6, 3.0, 4.8), 'dumpster', bev=0.1)
    # lids (one open, one closed)
    b.box((-4.4, -2.6, 4.8), (0.0, 3.0, 5.1), 'plastic_grey', bev=0.1, M=None)
    b.box((0.0, -2.6, 4.8), (4.4, 3.0, 5.1), 'plastic_grey', bev=0.1,
          M=T(0, 3.0, 4.9) @ Matrix.Rotation(math.radians(-35), 4, 'X') @ T(0, -3.0, -4.9))
    for x in (-4.6, 4.6):
        b.box((x - 0.2, -1.5, 1.5), (x + 0.2, 1.5, 2.2), 'dumpster', bev=0.05)
    for x in (-3.8, 3.8):
        for y in (-2.0, 2.0):
            b.cyl((x, y, 0.0), (x, y, 0.55), 0.35, 'rubber', seg=8)
    b.box((-4.5, -2.75, 1.0), (4.5, -2.6, 1.4), 'metal_dark', bev=0.02)
    b.box((-4.5, -2.85, 3.6), (4.5, -2.7, 4.0), 'metal_dark', bev=0.02)
    return b


@module('TrashBag', 'street', 'lumpy trash bag')
def trash_bag():
    b = MB()
    rnd = random.Random(3)
    seg, rings = 10, 7
    rows = []
    for k in range(rings + 1):
        t = k / rings
        z = 0.05 + t * 2.0
        r = 1.1 * math.sin(math.pi * min(t * 1.1, 1.0)) ** 0.7 + 0.05
        if t > 0.85:
            r = 0.25
        rows.append([Vector(((r + rnd.uniform(-0.12, 0.12)) * math.cos(2 * math.pi * i / seg),
                             (r * 0.85 + rnd.uniform(-0.12, 0.12)) * math.sin(2 * math.pi * i / seg), z))
                     for i in range(seg)])
    for a, c in zip(rows, rows[1:]):
        for i in range(seg):
            j = (i + 1) % seg
            b.poly([a[i], a[j], c[j], c[i]], 'trashbag', center=(0, 0, 1.0), smooth=True)
    b.poly(list(reversed(rows[0])), 'trashbag', center=(0, 0, 1.0))
    b.poly(rows[-1], 'trashbag', center=(0, 0, 1.0))
    b.cyl((0, 0, 2.05), (0, 0, 2.5), 0.2, 'trashbag', seg=6, r1=0.05)
    return b


@module('Crate', 'street', 'wooden crate')
def crate():
    b = MB()
    b.box((-1.4, -1.4, 0), (1.4, 1.4, 2.6), 'wood_light', bev=0.1)
    for s in (-1, 1):
        b.box((-1.5, s * 1.4 - 0.1, 0.0), (1.5, s * 1.4 + 0.1, 0.35), 'wood_bench', bev=0.03)
        b.box((-1.5, s * 1.4 - 0.1, 2.25), (1.5, s * 1.4 + 0.1, 2.6), 'wood_bench', bev=0.03)
    return b


@module('Pallet', 'street', 'shipping pallet')
def pallet():
    b = MB()
    for i in range(5):
        x = -1.8 + i * 0.9
        b.box((x - 0.35, -2.0, 0.55), (x + 0.35, 2.0, 0.75), 'wood_light', bev=0.03)
    for y in (-1.7, 0, 1.7):
        b.box((-2.0, y - 0.3, 0.0), (2.0, y + 0.3, 0.55), 'wood_light', bev=0.03)
    return b


@module('Tire', 'street', 'loose tyre')
def tire():
    b = MB()
    seg, sides = 16, 6
    R, r = 1.15, 0.42
    rings = []
    for i in range(seg):
        a = 2 * math.pi * i / seg
        ring = []
        for k in range(sides):
            c = 2 * math.pi * k / sides
            rr = R + r * math.cos(c)
            ring.append(Vector((rr * math.cos(a), rr * math.sin(a), r + r * math.sin(c) * 0.9)))
        rings.append(ring)
    for i in range(seg):
        A, B = rings[i], rings[(i + 1) % seg]
        for k in range(sides):
            j = (k + 1) % sides
            b.poly([A[k], B[k], B[j], A[j]], 'rubber', smooth=True)
    return b


@module('Rubble', 'street', 'broken concrete chunks')
def rubble():
    b = MB()
    rnd = random.Random(11)
    for i in range(9):
        x, y = rnd.uniform(-2.2, 2.2), rnd.uniform(-1.6, 1.6)
        s = rnd.uniform(0.35, 0.9)
        M = T(x, y, s * 0.4) @ rotz(rnd.uniform(0, 90)) @ Matrix.Rotation(rnd.uniform(-0.4, 0.4), 4, 'X')
        b.boxc((0, 0, 0), (s * 1.4, s, s * 0.8), rnd.choice(['concrete', 'trim', 'brick_red']), bev=0.08, M=M)
    return b


@module('CardboardBox', 'street', 'cardboard box')
def cardboard():
    b = MB()
    b.box((-1.1, -0.8, 0), (1.1, 0.8, 1.4), 'cardboard', bev=0.05)
    b.box((-1.1, -0.8, 1.4), (1.1, -0.7, 2.0), 'cardboard', bev=0.0,
          M=T(0, -0.8, 1.4) @ Matrix.Rotation(math.radians(40), 4, 'X') @ T(0, 0.8, -1.4))
    return b


@module('Cone', 'street', 'traffic cone')
def cone():
    b = MB()
    b.box((-0.7, -0.7, 0), (0.7, 0.7, 0.15), 'sign_red', bev=0.04)
    b.cyl((0, 0, 0.15), (0, 0, 2.2), 0.5, 'sign_red', seg=12, r1=0.08)
    b.cyl((0, 0, 1.0), (0, 0, 1.35), 0.37, 'sign_text_white', seg=12, r1=0.31)
    return b


@module('NewsBox', 'street', 'newspaper vending box')
def newsbox():
    b = MB()
    b.box((-0.9, -0.8, 1.0), (0.9, 0.8, 3.6), 'plastic_blue', bev=0.1)
    b.box((-0.7, -0.85, 2.3), (0.7, -0.78, 3.3), 'glass', bev=0.0)
    for x in (-0.6, 0.6):
        b.box((x - 0.1, -0.6, 0), (x + 0.1, 0.6, 1.0), 'metal_dark', bev=0.02)
    return b


# ============================================================================================ vehicles
def _car(paint, kind='sedan', burned=False):
    b = MB()
    if kind == 'sedan':
        L, W = 15.0, 6.4
        body = [(-7.5, 1.0), (7.3, 1.0), (7.5, 1.6), (7.4, 2.5), (3.4, 2.9), (-6.8, 2.9), (-7.5, 2.4)]
        cabin = [(-4.6, 2.9), (2.6, 2.9), (0.9, 4.6), (-3.6, 4.6)]
        wheel_x = (-4.6, 4.6)
        r = 1.15
    else:
        L, W = 17.0, 6.8
        body = [(-8.5, 1.0), (8.3, 1.0), (8.5, 1.6), (8.4, 3.0), (6.2, 3.7), (-8.3, 3.7), (-8.5, 3.2)]
        cabin = [(-8.3, 3.7), (6.2, 3.7), (4.5, 6.6), (-8.2, 7.0)]
        wheel_x = (-5.4, 5.4)
        r = 1.2
    hw = W / 2
    pm = 'burnt' if burned else paint
    # body as two stacked prisms along Y (profile in x,z, CCW)
    b.prism(body, -hw, hw, pm, axis='y')
    inset = 0.45
    if kind == 'sedan':
        b.prism(cabin, -hw + inset, hw - inset, pm, axis='y')
    else:
        b.prism(cabin, -hw + 0.1, hw - 0.1, pm, axis='y')
    glass = 'black' if burned else 'glass'
    # windows on the cabin sides (slightly proud) + windshield + rear
    if kind == 'sedan':
        for s in (-1, 1):
            y = s * (hw - inset + 0.02)
            pts = [(-4.2, 3.05), (-0.8, 3.05), (-0.8, 4.4), (-3.4, 4.4)]
            pts2 = [(-0.5, 3.05), (2.2, 3.05), (0.8, 4.4), (-0.5, 4.4)]
            for P in (pts, pts2):
                b.prism(P if s > 0 else P, y - 0.03 * s, y + 0.04 * s, glass, axis='y')
        b.prism([(2.45, 3.0), (2.6, 3.0), (1.0, 4.55), (0.85, 4.55)], -hw + inset + 0.3, hw - inset - 0.3, glass, axis='y')
        b.prism([(-4.45, 3.0), (-4.6, 3.0), (-3.7, 4.55), (-3.55, 4.55)][::-1], -hw + inset + 0.3, hw - inset - 0.3, glass, axis='y')
    else:
        for s in (-1, 1):
            y = s * (hw - 0.08)
            b.prism([(2.0, 4.0), (5.6, 4.0), (4.3, 6.3), (2.0, 6.3)], y - 0.03 * s, y + 0.04 * s, glass, axis='y')
        b.prism([(6.05, 3.9), (6.2, 3.9), (4.6, 6.5), (4.45, 6.5)], -hw + 0.4, hw - 0.4, glass, axis='y')
        b.box((-6.0, -hw - 0.04, 4.0), (1.0, -hw + 0.1, 6.0), 'metal_grey' if not burned else 'burnt', bev=0.05)
    # bumpers, lights, grille
    xf = (L / 2)
    bm = 'rust' if burned else 'chrome'
    b.box((xf - 0.3, -hw + 0.1, 1.0), (xf + 0.25, hw - 0.1, 1.6), bm, bev=0.12)
    b.box((-xf - 0.25, -hw + 0.1, 1.0), (-xf + 0.3, hw - 0.1, 1.6), bm, bev=0.12)
    if not burned:
        for s in (-1, 1):
            b.box((xf - 0.2, s * (hw - 1.2) - 0.55, 1.9), (xf + 0.05, s * (hw - 1.2) + 0.55, 2.4), 'lamp_cool', bev=0.05)
            b.box((-xf - 0.05, s * (hw - 1.0) - 0.5, 1.9), (-xf + 0.2, s * (hw - 1.0) + 0.5, 2.5), 'sign_red', bev=0.05)
        b.box((xf - 0.1, -1.6, 1.75), (xf + 0.08, 1.6, 2.4), 'metal_dark', bev=0.04)
        # door seams + handles
        for s in (-1, 1):
            y = s * (hw + 0.01)
            b.box((-0.85, y - 0.02, 1.2), (-0.75, y + 0.02, 2.9), 'metal_dark', bev=0.0)
            b.box((-1.6, y - 0.05 * s, 2.3), (-1.0, y + 0.05 * s, 2.45), 'chrome', bev=0.0)
    # wheel wells (dark) + wheels
    for x in wheel_x:
        for s in (-1, 1):
            y = s * (hw - 0.65)
            b.cyl((x, s * (hw + 0.02), r), (x, s * (hw - 1.3), r), r + 0.25, 'black', seg=16, cap=True)
            if burned:
                b.cyl((x, y + s * 0.35, r * 0.75), (x, y - s * 0.5, r * 0.75), r * 0.75, 'rust', seg=14, bev=0.08)
            else:
                b.cyl((x, y + s * 0.6, r), (x, y - s * 0.5, r), r, 'rubber', seg=16, bev=0.15)
                b.cyl((x, y + s * 0.62, r), (x, y + s * 0.55, r), r * 0.55, 'chrome', seg=12)
    if burned:
        # sagging, gutted roof edge debris + no lights; scorch on the ground handled by layout decal
        b.box((-2.0, -1.5, 2.95), (1.0, 1.5, 3.15), 'black', bev=0.0)
    return b


@module('Car_Sedan', 'vehicle', 'parked sedan (beige, rusty)')
def car_sedan():
    return _car('car_beige')


@module('Car_Sedan_Blue', 'vehicle', 'parked sedan (blue)')
def car_sedan_blue():
    return _car('car_blue')


@module('Car_Van', 'vehicle', 'abandoned panel van')
def car_van():
    return _car('car_white', 'van')


@module('Car_Burned', 'vehicle', 'burned-out sedan shell')
def car_burned():
    return _car('car_beige', burned=True)


# ============================================================================================ interior
@module('Bed', 'interior', 'double bed with headboard, duvet, pillows')
def bed():
    b = MB()
    b.box((-3.3, -5.2, 0.4), (3.3, 2.0, 1.4), 'wood_light', bev=0.1)
    for x in (-3.1, 3.1):
        for y in (-5.0, 1.8):
            b.box((x - 0.2, y - 0.2, 0), (x + 0.2, y + 0.2, 0.5), 'wood_light', bev=0.04)
    b.box((-3.4, 2.0, 0.4), (3.4, 2.5, 4.2), 'wood_dark', bev=0.12)
    b.box((-3.0, 1.95, 2.0), (3.0, 2.05, 3.8), 'wood_light', bev=0.06)
    b.box((-3.15, -5.05, 1.4), (3.15, 1.9, 2.4), 'fabric', bev=0.3)
    b.box((-3.3, -5.3, 1.9), (3.3, -0.6, 2.65), 'fabric_brown', bev=0.3)
    b.box((-3.35, -5.35, 1.0), (3.35, -0.6, 2.0), 'fabric_brown', bev=0.15)
    for x in (-1.6, 1.6):
        b.box((x - 1.3, 0.3, 2.3), (x + 1.3, 1.8, 3.1), 'fabric', bev=0.35)
    return b


@module('Nightstand', 'interior', 'nightstand with drawer')
def nightstand():
    b = MB()
    b.box((-1.1, -0.9, 0), (1.1, 0.9, 2.3), 'wood_light', bev=0.06)
    b.box((-0.95, -0.95, 1.3), (0.95, -0.88, 2.1), 'wood_dark', bev=0.02)
    b.box((-0.2, -1.05, 1.6), (0.2, -0.95, 1.75), 'chrome', bev=0.0)
    return b


@module('TableLamp', 'interior', 'bedside lamp')
def table_lamp():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.25), 0.4, 'ceramic', seg=10)
    b.cyl((0, 0, 0.25), (0, 0, 1.3), 0.12, 'ceramic', seg=8)
    b.cyl((0, 0, 1.1), (0, 0, 2.0), 0.7, 'lamp_warm', seg=14, r1=0.5, cap=True)
    return b


@module('WallShelf', 'interior', 'floating wall shelf with books and jars (6 wide)')
def wall_shelf():
    b = MB()
    rnd = random.Random(5)
    for z in (0.0, 1.8, 3.6):
        b.box((-3, -1.0, z), (3, 0, z + 0.2), 'wood_dark', bev=0.04)
        x = -2.8
        while x < 2.4:
            w = rnd.uniform(0.12, 0.22)
            h = rnd.uniform(0.55, 0.85)
            if rnd.random() < 0.2:
                b.cyl((x + 0.3, -0.5, z + 0.2), (x + 0.3, -0.5, z + 0.9), 0.28, 'ceramic', seg=10)
                x += 0.8
                continue
            b.box((x, -0.85, z + 0.2), (x + w, -0.15, z + 0.2 + h), rnd.choice(['book_a', 'book_b', 'book_c', 'fabric_brown']), bev=0.02)
            x += w + 0.02
            if rnd.random() < 0.15:
                x += 0.6
    return b


@module('KitchenBase', 'interior', 'kitchen base cabinet run 4 wide with counter')
def kitchen_base():
    b = MB()
    b.box((-2, -2.4, 0.4), (2, 0, 3.4), 'cabinet', bev=0.04)
    b.box((-2, -2.2, 0), (2, -0.2, 0.4), 'black', bev=0.0)
    b.box((-2.05, -2.6, 3.4), (2.05, 0, 3.65), 'wood_light', bev=0.04)
    for x in (-1.0, 1.0):
        b.box((x - 0.95, -2.45, 0.5), (x + 0.95, -2.38, 2.6), 'cabinet', bev=0.03)
        b.box((x - 0.95, -2.45, 2.7), (x + 0.95, -2.38, 3.3), 'cabinet', bev=0.03)
        b.box((x - 0.25, -2.55, 2.95), (x + 0.25, -2.45, 3.05), 'chrome', bev=0.0)
    return b


@module('KitchenSink', 'interior', 'base cabinet with sink and tap')
def kitchen_sink():
    b = kitchen_base()
    b.box((-1.3, -2.0, 3.4), (1.3, -0.5, 3.7), 'chrome', bev=0.04)
    b.sweep([(0, -0.3, 3.65), (0, -0.3, 4.9), (0, -0.9, 5.1), (0, -1.2, 4.7)], 0.08, 'chrome', seg=6)
    return b


@module('KitchenUpper', 'interior', 'upper cabinet 4 wide')
def kitchen_upper():
    b = MB()
    b.box((-2, -1.4, 0), (2, 0, 2.6), 'cabinet', bev=0.04)
    for x in (-1.0, 1.0):
        b.box((x - 0.95, -1.45, 0.05), (x + 0.95, -1.38, 2.55), 'cabinet', bev=0.03)
        b.box((x - 0.05, -1.55, 0.2), (x + 0.05, -1.45, 0.7), 'chrome', bev=0.0)
    return b


@module('Fridge', 'interior', 'fridge')
def fridge():
    b = MB()
    b.box((-1.6, -2.6, 0), (1.6, 0, 7.0), 'cabinet', bev=0.2)
    b.box((-1.55, -2.65, 4.6), (1.55, -2.6, 4.65), 'black', bev=0.0)
    b.box((1.0, -2.8, 2.5), (1.15, -2.65, 4.2), 'chrome', bev=0.03)
    b.box((1.0, -2.8, 5.0), (1.15, -2.65, 6.0), 'chrome', bev=0.03)
    return b


@module('Stove', 'interior', 'stove with oven')
def stove():
    b = MB()
    b.box((-1.5, -2.4, 0), (1.5, 0, 3.5), 'chrome', bev=0.05)
    b.box((-1.3, -2.45, 0.6), (1.3, -2.4, 2.5), 'black', bev=0.0)
    b.box((-1.1, -2.6, 2.6), (1.1, -2.45, 2.7), 'chrome', bev=0.0)
    b.box((-1.5, -0.4, 3.5), (1.5, 0, 4.4), 'chrome', bev=0.04)
    for x in (-0.7, 0.7):
        for y in (-1.6, -0.8):
            b.cyl((x, y, 3.5), (x, y, 3.6), 0.4, 'black', seg=10)
    return b


@module('RangeHood', 'interior', 'range hood')
def range_hood():
    b = MB()
    b.prism([(0, 1.2), (-0.6, 1.2), (-2.2, 0.3), (-2.2, 0), (0, 0)], -1.6, 1.6, 'chrome', axis='x')
    b.box((-0.5, -0.6, 1.2), (0.5, 0, 3.5), 'chrome', bev=0.03)
    return b


@module('Microwave', 'interior', 'microwave')
def microwave():
    b = MB()
    b.box((-1.0, -1.2, 0), (1.0, 0, 1.1), 'paint_white', bev=0.06)
    b.box((-0.85, -1.25, 0.15), (0.4, -1.2, 0.95), 'black', bev=0.0)
    return b


@module('Island', 'interior', 'kitchen island with overhang')
def island():
    b = MB()
    b.box((-2.5, -1.3, 0), (2.5, 1.3, 3.4), 'cabinet', bev=0.05)
    b.box((-2.8, -2.2, 3.4), (2.8, 1.5, 3.65), 'wood_light', bev=0.05)
    return b


@module('Stool', 'interior', 'bar stool')
def stool():
    b = MB()
    b.cyl((0, 0, 3.2), (0, 0, 3.45), 0.65, 'wood_dark', seg=12)
    for a in range(4):
        ang = a * math.pi / 2 + math.pi / 4
        b.cyl((0.4 * math.cos(ang), 0.4 * math.sin(ang), 3.2), (0.65 * math.cos(ang), 0.65 * math.sin(ang), 0), 0.06, 'wood_dark', seg=5)
    b.cyl((0, 0, 1.2), (0, 0, 1.25), 0.55, 'wood_dark', seg=10, cap=False)
    return b


@module('DiningTable', 'interior', 'small dining table')
def dining_table():
    b = MB()
    b.box((-2.0, -1.5, 2.6), (2.0, 1.5, 2.85), 'wood_light', bev=0.06)
    for x in (-1.7, 1.7):
        for y in (-1.2, 1.2):
            b.box((x - 0.12, y - 0.12, 0), (x + 0.12, y + 0.12, 2.6), 'wood_dark', bev=0.03)
    return b


@module('Chair', 'interior', 'wood chair')
def chair():
    b = MB()
    b.box((-0.9, -0.9, 1.5), (0.9, 0.9, 1.7), 'wood_dark', bev=0.05)
    for x in (-0.75, 0.75):
        for y in (-0.75, 0.75):
            b.box((x - 0.08, y - 0.08, 0), (x + 0.08, y + 0.08, 1.5), 'wood_dark', bev=0.02)
        b.box((x - 0.08, 0.67, 1.7), (x + 0.08, 0.83, 3.6), 'wood_dark', bev=0.02)
    b.box((-0.85, 0.65, 2.6), (0.85, 0.85, 3.5), 'wood_dark', bev=0.04)
    return b


@module('Rug', 'interior', 'area rug')
def rug():
    b = MB()
    b.box((-4, -3, 0), (4, 3, 0.06), 'rug', bev=0.02)
    b.box((-3.5, -2.5, 0.06), (3.5, 2.5, 0.08), 'fabric_brown', bev=0.0)
    return b


@module('Pendant', 'interior', 'pendant lamp')
def pendant():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, -3.0), 0.03, 'black', seg=4)
    b.cyl((0, 0, -3.0), (0, 0, -3.9), 0.18, 'metal_dark', seg=12, r1=0.85, cap=False)
    b.cyl((0, 0, -3.85), (0, 0, -3.9), 0.6, 'lamp_warm', seg=12)
    return b


@module('WallClock', 'interior', 'wall clock')
def wall_clock():
    b = MB()
    b.cyl((0, 0, 0), (0, -0.15, 0), 0.9, 'wood_dark', seg=20)
    b.cyl((0, -0.15, 0), (0, -0.17, 0), 0.8, 'ceramic', seg=20)
    b.box((-0.03, -0.2, 0), (0.03, -0.17, 0.6), 'black', bev=0.0)
    b.box((0, -0.2, -0.03), (0.45, -0.17, 0.03), 'black', bev=0.0)
    return b


@module('PictureFrame', 'interior', 'framed picture')
def picture():
    b = MB()
    b.box((-1.3, -0.12, 0), (1.3, 0, 3.2), 'wood_dark', bev=0.04)
    b.box((-1.05, -0.14, 0.25), (1.05, -0.11, 2.95), 'sign_cream', bev=0.0)
    b.box((-0.6, -0.15, 0.8), (0.5, -0.13, 2.0), 'fabric_brown', bev=0.0)
    return b


@module('Curtain', 'interior', 'sheer curtain panel (folded)')
def curtain():
    b = MB()
    n = 8
    pts = []
    for i in range(n + 1):
        x = -1.0 + 2.0 * i / n
        y = -0.15 * math.sin(i * math.pi / 1.0)
        pts.append((x, y))
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        b.poly([(x0, y0, 0), (x1, y1, 0), (x1, y1, 8.5), (x0, y0, 8.5)], 'curtain')
    b.cyl((-1.6, 0.2, 8.6), (1.6, 0.2, 8.6), 0.08, 'wood_dark', seg=6)
    return b


@module('Plant', 'interior', 'potted plant')
def plant():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 0.8), 0.45, 'ceramic', seg=10, r1=0.55)
    rnd = random.Random(9)
    for i in range(7):
        a = i * 2 * math.pi / 7
        tip = Vector((0.9 * math.cos(a), 0.9 * math.sin(a), 1.9 + rnd.uniform(-0.3, 0.3)))
        b.poly([(0, 0, 0.8), (tip.x * 0.4 - 0.15 * math.sin(a), tip.y * 0.4 + 0.15 * math.cos(a), 1.5), tip,
                (tip.x * 0.4 + 0.15 * math.sin(a), tip.y * 0.4 - 0.15 * math.cos(a), 1.5)], 'plant')
    return b


@module('Sofa', 'interior', 'two-seat sofa')
def sofa():
    b = MB()
    b.box((-3.5, -1.6, 0.4), (3.5, 1.6, 1.9), 'fabric_brown', bev=0.25)
    b.box((-3.5, 0.6, 1.9), (3.5, 1.6, 3.6), 'fabric_brown', bev=0.3)
    for x in (-3.5, 3.5):
        b.box((x - 0.5, -1.6, 0.4), (x + 0.5, 1.6, 2.7), 'fabric_brown', bev=0.3)
    for x in (-1.5, 1.5):
        b.box((x - 1.4, -1.5, 1.9), (x + 1.4, 0.6, 2.4), 'fabric', bev=0.2)
    return b


@module('Basket', 'interior', 'wire laundry basket / bin')
def basket():
    b = MB()
    b.cyl((0, 0, 0), (0, 0, 2.2), 0.8, 'metal_dark', seg=14, cap=False, r1=0.95)
    b.cyl((0, 0, 0.02), (0, 0, 1.8), 0.75, 'fabric', seg=10, r1=0.85)
    return b


# ============================================================================================ build
def build_kit():
    import bpy
    meshes = {}
    for name, fn in KIT.items():
        mb = fn()
        meshes[name] = mb.to_mesh('KIT_' + name)
    log('kit modules', len(meshes))
    return meshes


def build_unique(name, mb):
    return mb.to_mesh(name)
