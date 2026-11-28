"""Canal Ward - map assembly. Origin = centre of the road bridge, +Y north, sidewalk level z = 0.5, road z = 0.

Cross-section (north -> south):
  y >= 48        north blocks (neon shops, hotel, the alley at x 48..64)
  40 .. 48       north sidewalk
  24 .. 40       Quay Road (asphalt, z 0)
  12 .. 24       canal promenade (paving), cast-iron railing on the quay edge at y 12.4
   8 .. 12       towpath ledge at z -7 (stairs down at x -105..-90 and 90..105, passes under both bridges)
 -12 ..  8       canal, water surface z -8.6
 -40 .. -12      dock apron (granite setts): market canopy (west), containers + jib crane (east)
 y <= -40        warehouses
Cross street x in [-12, 12] (sidewalks to |x| 20) runs N-S over the road bridge. Footbridge at x 67..73.
"""
import math
import random

import bpy
from mathutils import Vector

import cw_kit as CK
import d09_kit as K
import d09_layout as Ly
from cw_common import log
from d09_lib import MB, T, collection, obj, rotz

BASE = 0.5
WATER_Z = -8.6
TOW_Z = -7.0
BED_Z = -13.0
FOOT_X = 70.0
MARKET = dict(x0=-84.0, x1=-36.0, y0=-36.0, y1=-18.0, eave=BASE + 9.5, ridge=BASE + 12.0)
LIGHTS = []          # dicts consumed by build_lights() and by the rain FX (streak lighting)
FX_ANCHORS = dict(steam=[], drips=[], gush=[])

# ------------------------------------------------------------------------------------------------ shops (night)
Ly.SHOPS.update({
    'karaoke': dict(text='KARAOKE', board='sign_black', ink='neon_pink', awning=None, box_awning=True, size=1.4,
                    glow='#ff3d9a'),
    'noodle': dict(text='NOODLE BAR', board='sign_black', ink='neon_amber', awning='awning_red', size=1.4, glow='#ffb238'),
    'pharm': dict(text='PHARMACY', board='sign_black', ink='neon_green', awning=None, box_awning=True, size=1.4,
                  glow='#5dff7a'),
    'market': dict(text='24H MARKET', board='sign_cream', ink='sign_text_red', awning='awning_teal', size=1.4,
                   glow='#fff0d0'),
    'ramen': dict(text='RAMEN-YA', board='sign_black', ink='neon_red', awning='awning_red', glow='#ff3b30'),
    'cafe': dict(text='CAFE', board='sign_green', ink='sign_text_white', awning='awning_teal', glow='#ffe0b0'),
    'bar': dict(text='BAR 99', board='sign_black', ink='neon_cyan', awning=None, box_awning=True, glow='#33e6ff'),
    'laundry': dict(text='LAUNDROMAT', board='sign_blue', ink='neon_white', awning='awning_teal', size=1.3,
                    glow='#eaf3ff'),
    'tailor': dict(text='TAILOR', board='sign_black', ink='neon_amber', awning=None, shutter=True, glow='#ffb238'),
})
# blue hour: a quarter of the windows are lit
Ly.WIN_WEIGHTS = [('Win_Std', 30), ('Win_AC', 16), ('Win_Blinds', 14), ('Win_Curtain', 12), ('Win_Boarded', 4),
                  ('Win_Lit', 24)]

BUILDINGS = [
    # ---- north front (faces S onto Quay Road)
    dict(name='N1_Hotel', box=(-104, 48, -60, 92), floors=5, facade='brick_dark', cornice='heavy', quoin=True, par=3.0,
         faces={'S': dict(gf=['shop:karaoke', 'door', 'shop:noodle'], fe=[1]),
                'W': dict(gf=['blank'] * 5, ac=0.3), 'E': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_WaterTank', -0.2, 0.2, 0), ('Roof_Bulkhead', 0.25, -0.2, 0), ('Roof_AC', 0.25, 0.3, 90)]),
    dict(name='N2_Pharmacy', box=(-60, 48, -20, 86), floors=4, facade='stucco_grey', cornice='simple', quoin=False,
         par=2.5, faces={'S': dict(gf=['shop:pharm', 'shop:market']),
                         'E': dict(gf=['win', 'door', 'win', 'mdoor'], fe=[1]),
                         'W': dict(skip=True), 'N': dict(gf=['blank'] * 4)},
         roof=[('Roof_AC', -0.3, 0.0, 0), ('Roof_AC', 0.1, 0.2, 90), ('Roof_Vent', 0.3, -0.25, 0)]),
    dict(name='N3_Ramen', box=(20, 48, 48, 84), floors=3, facade='brick_red', cornice='simple', quoin=True, par=2.5,
         faces={'S': dict(gf=['shop:ramen', 'door']), 'W': dict(gf=['shop:cafe', 'door', 'win']),
                'E': dict(gf=['mdoor', 'blank', 'blank', 'mdoor'], ac=0.5, acwin=0.4, ducts=True),
                'N': dict(gf=['blank'] * 3)},
         roof=[('Roof_AC', -0.2, -0.2, 0), ('Roof_Vent', 0.25, 0.25, 0)]),
    dict(name='N4_BarBlock', box=(64, 48, 108, 96), floors=5, facade='brick_brown', cornice='heavy', quoin=True, par=3.0,
         faces={'S': dict(gf=['shop:bar', 'door', 'shop:laundry'], fe=[3]),
                'W': dict(gf=['door', 'blank', 'mdoor', 'blank', 'win'], fe=[1], ac=0.6, acwin=0.5, ducts=True,
                          laundry=True),
                'E': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_WaterTank', 0.2, 0.1, 0), ('Billboard', -0.1, 0.3, 0), ('Roof_AC', -0.3, -0.3, 0)]),
    # ---- north rear
    dict(name='N5_AlleyWest', box=(20, 88, 48, 128), floors=4, facade='stucco_tan', cornice='simple', quoin=False,
         par=2.5, faces={'W': dict(gf=['win', 'door', 'win', 'win']),
                         'E': dict(gf=['blank', 'mdoor', 'blank', 'win'], fe=[1], ac=0.5, acwin=0.5, laundry=True),
                         'S': dict(gf=['blank'] * 3), 'N': dict(gf=['blank'] * 3)},
         roof=[('Roof_AC', 0.0, 0.0, 0), ('Roof_Pipe', 0.3, 0.3, 0)]),
    dict(name='N6_AlleyEast', box=(64, 100, 108, 140), floors=4, facade='brick_orange', cornice='simple', quoin=True,
         par=2.5, faces={'W': dict(gf=['mdoor', 'blank', 'win', 'blank'], fe=[2], ac=0.5, acwin=0.4, ducts=True),
                         'S': dict(gf=['blank'] * 5), 'E': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_AC', -0.2, -0.2, 0), ('Roof_Vent', 0.2, 0.2, 0)]),
    dict(name='N7_RearTall', box=(-104, 96, -60, 132), floors=6, facade='brick_red', cornice='heavy', quoin=True,
         par=3.0, faces={'S': dict(gf=['blank'] * 5), 'E': dict(gf=['win', 'door', 'win', 'win']),
                         'W': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_WaterTank', 0.0, 0.0, 0), ('Roof_Bulkhead', -0.3, 0.3, 0)]),
    dict(name='N8_Rear', box=(-56, 90, -20, 130), floors=5, facade='stucco_cream', cornice='heavy', quoin=False,
         par=3.0, faces={'E': dict(gf=['shop:tailor', 'win', 'door'], fe=[2]), 'S': dict(gf=['blank'] * 4),
                         'W': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_AC', 0.2, 0.2, 0), ('Skylight', -0.2, -0.2, 0)]),
    # ---- south warehouses (face N onto the dock apron)
    dict(name='S1_ColdStore', box=(-104, -84, -20, -40), floors=3, facade='brick_dark', cornice='simple', quoin=True,
         par=3.0, faces={'N': dict(gf=['garage', 'garage', 'mdoor', 'garage', 'win', 'door', 'garage', 'blank', 'garage',
                                      'garage'], ac=0.2),
                         'E': dict(gf=['win', 'mdoor', 'win', 'blank', 'win'], fe=[2]),
                         'W': dict(skip=True), 'S': dict(skip=True)},
         roof=[('Roof_Vent', -0.3, 0.0, 0), ('Roof_AC', 0.0, 0.2, 0), ('Roof_Vent', 0.3, -0.2, 0)]),
    dict(name='S2_Warehouse', box=(20, -80, 104, -40), floors=2, facade='brick_brown', cornice='simple', quoin=True,
         par=2.5, faces={'N': dict(gf=['garage', 'blank', 'garage', 'mdoor', 'garage', 'garage', 'blank', 'garage',
                                      'door', 'garage']),
                         'W': dict(gf=['mdoor', 'blank', 'win', 'blank']),
                         'E': dict(skip=True), 'S': dict(skip=True)},
         roof=[('Skylight', -0.3, 0.0, 0), ('Skylight', 0.0, 0.0, 0), ('Skylight', 0.3, 0.0, 0), ('Roof_AC', 0.2, 0.3, 0)]),
]


class Ctx(Ly.Ctx):
    def __init__(self):
        self.rnd = random.Random(404)
        self.root = collection('CW_Map')
        self.col = {}
        self.shop_signs = 0
        self.count = 0


def add_light(kind, loc, color, energy, size=0.4, direction=None, shadow=False, spot=None, tag=''):
    LIGHTS.append(dict(kind=kind, loc=Vector(loc), color=color, energy=energy, size=size,
                       dir=Vector(direction) if direction else None, shadow=shadow, spot=spot, tag=tag))


# ------------------------------------------------------------------------------------------------ shop lights
_d09_dress = Ly.build_shop_dressing


def _dress(ctx, coll, sh, loc, rot, uid):
    _d09_dress(ctx, coll, sh, loc, rot, uid)
    R = rotz(rot)
    loc = Vector(loc)
    add_light('AREA', loc + R @ Vector((0, 1.0, 7.5)), '#ffcf96', 700, size=(12.0, 5.0),
              direction=R @ Vector((0, -1, -0.45)), tag='shop')
    if sh.get('glow'):
        add_light('AREA', loc + R @ Vector((0, -2.2, 12.6)), sh['glow'], 520, size=(10.0, 1.5),
                  direction=R @ Vector((0, -0.25, -1)), tag='neon')


Ly.build_shop_dressing = _dress


# ------------------------------------------------------------------------------------------------ ground + canal
def build_ground(ctx):
    coll = ctx.coll('Street_Ground')
    E = 400.0
    g = MB()
    # canal walls, towpath ledge, copings
    g.box((-E, -16, BED_Z), (E, -12, BASE - 0.3), 'quay_stone', bev=0.0)
    g.box((-E, -13.2, BASE - 0.35), (E, -11.6, BASE + 0.05), 'trim', bev=0.06)
    g.box((-E, 8, BED_Z), (E, 12, TOW_Z), 'quay_stone', bev=0.0)
    g.box((-E, 7.6, TOW_Z - 0.3), (E, 9.0, TOW_Z + 0.02), 'trim', bev=0.05)
    g.box((-E, 12, TOW_Z), (E, 16, BASE - 0.3), 'quay_stone', bev=0.0)
    g.box((-E, 11.6, BASE - 0.35), (E, 13.0, BASE + 0.05), 'trim', bev=0.06)
    # towpath stairs (15 steps x 0.5 rise) at both ends
    for sgn in (-1, 1):
        for k in range(15):
            xa = sgn * (105 - k)
            xb = sgn * (104 - k)
            ztop = BASE - 0.5 * (k + 1)
            g.box((min(xa, xb), 8.6, TOW_Z), (max(xa, xb), 12.0, ztop), 'quay_stone', bev=0.02)
            g.box((min(xa, xb), 8.4, ztop - 0.12), (max(xa, xb), 12.0, ztop + 0.02), 'trim', bev=0.02)
    # promenade, roads, sidewalks, apron
    for xa, xb in ((-E, -12), (12, E)):
        g.box((xa, 12, -0.6), (xb, 24, BASE), 'paving', bev=0.0)
        g.box((xa, 40, -0.6), (xb, 48, BASE), 'sidewalk', bev=0.0)
        g.box((xa, -40, -0.6), (xb, -12, BASE), 'cobble', bev=0.0)
    g.box((-12, 12, -0.6), (12, 24, 0.0), 'asphalt', bev=0.0)
    g.box((-E, 24, -0.6), (E, 40, 0.0), 'asphalt', bev=0.0)
    g.box((-12, 40, -0.6), (12, E, 0.0), 'asphalt', bev=0.0)
    g.box((-12, -E, -0.6), (12, -12, 0.0), 'asphalt', bev=0.0)
    for xa, xb in ((-E, -12), (12, 48), (64, E)):
        g.box((xa, 48, -0.6), (xb, E, BASE), 'sidewalk', bev=0.0)
    g.box((48, 48, -0.6), (64, E, BASE), 'cobble', bev=0.0)
    for xa, xb in ((-E, -12), (12, E)):
        g.box((xa, -E, -0.6), (xb, -40, BASE), 'sidewalk', bev=0.0)
    # kerbs
    k = []
    for xa, xb in ((-E, -12), (12, E)):
        k += [((xa, 24.0, -0.1), (xb, 24.7, BASE + 0.02)), ((xa, 39.3, -0.1), (xb, 40.0, BASE + 0.02))]
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 12.0, sx * 12.7))
        k += [((x0, 40.0, -0.1), (x1, E, BASE + 0.02)), ((x0, -E, -0.1), (x1, -12.0, BASE + 0.02)),
              ((x0, 12.0, -0.1), (x1, 24.0, BASE + 0.02))]
    for a, b in k:
        g.box(a, b, 'concrete', bev=0.08)
    obj('Ground_Base', g.to_mesh('Ground_Base'), coll)

    # water (separate object: own material, ripple FX at render)
    w = MB()
    w.box((-E, -12, BED_Z), (E, 8, WATER_Z), 'water', bev=0.0, faces='all')
    obj('Canal_Water', w.to_mesh('Canal_Water'), coll)

    # markings
    pm = MB()
    x = -E
    while x < E - 4:
        if not (-20 < x < 16):
            pm.box((x, 31.75, 0.0), (x + 4, 32.25, 0.03), 'paint_yellow', bev=0.0)
        x += 8
    for xc in (-34.0, 56.0):
        for i in range(6):
            y = 25.5 + i * 2.5
            pm.box((xc - 4, y, 0.0), (xc + 4, y + 1.3, 0.03), 'paint_white', bev=0.0)
    for i in range(8):
        xx = -10.5 + i * 3.0
        for ya in (16.0, 41.5):
            pm.box((xx - 0.7, ya, 0.0), (xx + 0.7, ya + 6.0, 0.03), 'paint_white', bev=0.0)
    y = 44.0
    while y < E - 4:
        pm.box((-0.25, y, 0.0), (0.25, y + 4, 0.03), 'paint_yellow', bev=0.0)
        y += 8
    y = -E
    while y < -16:
        pm.box((-0.25, y, 0.0), (0.25, y + 4, 0.03), 'paint_yellow', bev=0.0)
        y += 8
    # dock apron: hatched loading bays + quay-edge warning line
    pm.box((-E, -14.2, BASE + 0.0), (-20, -13.6, BASE + 0.07), 'paint_yellow', bev=0.0)
    pm.box((20, -14.2, BASE + 0.0), (E, -13.6, BASE + 0.07), 'paint_yellow', bev=0.0)
    obj('Road_Markings', pm.to_mesh('Road_Markings'), coll)


# ------------------------------------------------------------------------------------------------ bridges
def build_road_bridge(ctx):
    coll = ctx.coll('Bridge_Road')
    b = MB()
    b.box((-12, -12, -1.2), (12, 12, 0.0), 'asphalt', bev=0.0)
    for sx in (-1, 1):
        xa, xb = sorted((sx * 12, sx * 19))
        b.box((xa, -12, -1.2), (xb, 12, BASE), 'paving', bev=0.0)
        xa, xb = sorted((sx * 12, sx * 12.7))
        b.box((xa, -12, -0.1), (xb, 12, BASE + 0.02), 'concrete', bev=0.08)
        xa, xb = sorted((sx * 19, sx * 20.4))
        b.box((xa, -13.5, -2.6), (xb, 13.5, BASE + 3.0), 'quay_stone', bev=0.05)
        xa, xb = sorted((sx * 18.8, sx * 20.6))
        b.box((xa, -13.7, BASE + 3.0), (xb, 13.7, BASE + 3.5), 'trim', bev=0.08)
        # end piers
        for sy in (-1, 1):
            ya, yb = sorted((sy * 11.6, sy * 13.9))
            b.box((xa - 0.2, ya, -2.6), (xb + 0.2, yb, BASE + 4.6), 'quay_stone', bev=0.08)
            b.box((xa - 0.4, ya - 0.2, BASE + 4.6), (xb + 0.4, yb + 0.2, BASE + 5.1), 'trim', bev=0.08)
        # decorative arch rib on the outer face
        xo = sx * 20.5
        pts = [(xo, y, -2.4 + 1.6 * (1 - (y / 12.0) ** 2)) for y in [-12 + i for i in range(25)]]
        b.sweep(pts, 0.35, 'iron_green', seg=6)
    for x in (-15.5, -8.0, 0.0, 8.0, 15.5):
        b.box((x - 0.5, -12, -2.6), (x + 0.5, 12, -1.2), 'iron_green', bev=0.05)
    for y in (-8.0, -4.0, 0.0, 4.0, 8.0):
        b.box((-19, y - 0.2, -2.2), (19, y + 0.2, -1.2), 'iron_green', bev=0.0)
    obj('RoadBridge', b.to_mesh('RoadBridge'), coll)
    for sx in (-1, 1):
        for sy in (-1, 1):
            ctx.place('CanalLamp', coll, (sx * 19.7, sy * 9.0, BASE + 3.5), 90 if sx > 0 else 270)
            _lamp_light(Vector((sx * 19.7, sy * 9.0, BASE + 3.5)), 90 if sx > 0 else 270, 'CanalLamp')


def foot_z(y):
    return BASE + 4.0 * max(0.0, 1 - (y / 14.5) ** 2)


def build_footbridge(ctx):
    coll = ctx.coll('Bridge_Foot')
    b = MB()
    x0, x1 = FOOT_X - 3.0, FOOT_X + 3.0
    ys = [-14.5 + i * 1.0 for i in range(30)]
    for ya, yb in zip(ys, ys[1:]):
        za, zb = foot_z(ya), foot_z(yb)
        b.poly([(x0, ya, za), (x1, ya, za), (x1, yb, zb), (x0, yb, zb)], 'wood_bench', center=(FOOT_X, (ya + yb) / 2, -20))
        b.poly([(x0, ya, za - 0.5), (x0, yb, zb - 0.5), (x1, yb, zb - 0.5), (x1, ya, za - 0.5)], 'iron_green',
               center=(FOOT_X, (ya + yb) / 2, 20))
    for x in (x0, x1):
        o = -0.15 if x == x0 else 0.15
        bottom = [(x + o, y, foot_z(y) - 0.25) for y in ys]
        top = [(x + o, y, foot_z(y) + 3.6) for y in ys]
        b.sweep(bottom, 0.28, 'iron_green', seg=6)
        b.sweep(top, 0.2, 'iron_green', seg=6)
        b.sweep([(x + o, y, foot_z(y) + 1.2) for y in ys], 0.08, 'iron_green', seg=5)
        # arch girder under the deck edge
        b.sweep([(x + o, y, foot_z(y) - 0.6 - 2.2 * (1 - abs(y) / 14.5) ** 0.5 * 0) for y in ys], 0.22, 'iron_green', seg=6)
        b.sweep([(x + o, y, -2.0 + 5.0 * max(0.0, 1 - (y / 13.0) ** 2) ** 0.5) for y in [-13 + i * 0.5 for i in range(53)]],
                0.3, 'iron_green', seg=6)
        for i, y in enumerate(ys[1:-1]):
            b.cyl((x + o, y, foot_z(y) - 0.2), (x + o, y, foot_z(y) + 3.5), 0.06, 'iron_green', seg=4)
            if i % 3 == 0:
                yn = y + 3.0
                if yn < 14.5:
                    b.cyl((x + o, y, foot_z(y)), (x + o, yn, foot_z(yn) + 3.5), 0.07, 'iron_green', seg=4)
    obj('Footbridge', b.to_mesh('Footbridge'), coll)
    for y, r in ((15.5, 90), (-15.5, 90)):
        ctx.place('CanalLamp', coll, (x1 + 1.2, y, BASE), r)
        _lamp_light(Vector((x1 + 1.2, y, BASE)), r, 'CanalLamp')


# ------------------------------------------------------------------------------------------------ quay furniture
def _lamp_light(loc, rot, kit):
    for p, kind in CK.LIGHT_ANCHORS.get(kit, []):
        w = loc + rotz(rot) @ Vector(p)
        if kind == 'lamp' and kit == 'StreetLight':
            add_light('SPOT', w, '#ffb060', 6000, size=0.6, direction=(0, 0, -1), shadow=True, spot=math.radians(125),
                      tag='street')
        elif kind == 'lamp':
            add_light('POINT', w, '#ffb46b', 1600, size=0.5, shadow=True, tag='lamp')
        else:
            add_light('POINT', w, '#ffc070', 160, size=0.4, tag='lantern')


def build_quay(ctx):
    coll = ctx.coll('Quay_Furniture')
    rnd = random.Random(8)
    gaps = [(-106, -89), (-21, 21), (66, 74), (89, 106)]

    def free(xa, xb):
        return all(xb <= g0 or xa >= g1 for g0, g1 in gaps)
    c = -196.0
    while c < 200:
        if free(c - 4, c + 4):
            ctx.place('Quay_Railing_8', coll, (c, 12.4, BASE), 0)
        c += 8
    # towpath railing only along the stair flights (water side)
    for sgn in (-1, 1):
        for k in range(0, 15, 1):
            x = sgn * (104.5 - k)
            if k % 4 == 0:
                z = BASE - 0.5 * (k + 1)
                ctx.place('Quay_Railing_8', coll, (x - sgn * 1.5, 8.8, z), 0, scale=(0.5, 1, 1))
    # lamps: promenade (lantern over the water) and apron
    for x in range(-104, 120, 16):
        if any(g0 - 2 < x < g1 + 2 for g0, g1 in gaps[:3]):
            continue
        ctx.place('CanalLamp', coll, (x, 14.0, BASE), 0)
        _lamp_light(Vector((x, 14.0, BASE)), 0, 'CanalLamp')
    for x in (-96, -72, -48, 32, 52, 88, 108):
        ctx.place('CanalLamp', coll, (x, -14.0, BASE), 180)
        _lamp_light(Vector((x, -14.0, BASE)), 180, 'CanalLamp')
    # street lights on the north sidewalk (heads over Quay Road)
    for x in (-92, -52, -24, 30, 76, 104):
        ctx.place('StreetLight', coll, (x, 44.2, BASE), 0)
        _lamp_light(Vector((x, 44.2, BASE)), 0, 'StreetLight')
    for y in (60, 96):
        ctx.place('StreetLight', coll, (16.6, y, BASE), 270)
        _lamp_light(Vector((16.6, y, BASE)), 270, 'StreetLight')
    # bollards, ladders
    for x in range(-100, 112, 14):
        if -24 < x < 24 or 24 < x < 36 or 64 < x < 76:
            continue
        ctx.place('Bollard', coll, (x, -13.0, BASE), 0)
    for x in (-100, -60, -30, 30, 50, 100):
        ctx.place('Bollard', coll, (x + 4, 9.6, TOW_Z), 0)
    for x in (-44.0, 46.0, 84.0):
        ctx.place('QuayLadder', coll, (x, -12.0, BASE), 180)
    # benches, shelter, cafe terrace
    for x in (-84, -60, 40, 92):
        ctx.place('Bench', coll, (x, 19.0, BASE), 180)
    ctx.place('Shelter', coll, (-40.0, 19.2, BASE), 180)
    for x in (26.0, 34.0, 42.0, 50.0):
        ctx.place('CafeTable', coll, (x, 18.6, BASE), rnd.uniform(-10, 10))
        ctx.place('Umbrella_Patio', coll, (x, 18.6, BASE), rnd.uniform(0, 45))


# ------------------------------------------------------------------------------------------------ dock + market
def build_dock(ctx):
    coll = ctx.coll('Dock')
    P = lambda k, x, y, r=0.0, z=BASE, **kw: ctx.place(k, coll, (x, y, z), r, **kw)
    # containers
    P('Container_20', 42.0, -33.5, 0)
    P('Container_20', 60.0, -33.5, 0, mats={'container_red': 'container_blue'})
    P('Container_20', 60.0, -33.5, 0, BASE + 7.4)
    P('Container_20', 90.0, -33.5, 180, mats={'container_red': 'container_teal'})
    P('Container_20', 100.0, -22.5, 90, mats={'container_red': 'container_blue'})
    P('JibCrane', 30.0, -16.5, 180)
    rnd = random.Random(31)
    for (cx, cy), n in (((76.0, -24.0), 7), ((50.0, -24.0), 5), ((-26.0, -32.0), 4), ((104.0, -36.0), 4)):
        for i in range(n):
            k = rnd.choice(['Crate', 'Crate', 'Pallet', 'Barrel', 'Barrel', 'TrashBag', 'CardboardBox'])
            o = P(k, cx + rnd.uniform(-4, 4), cy + rnd.uniform(-2.5, 2.5), rnd.uniform(0, 360))
            if k == 'Barrel' and rnd.random() < 0.4:
                o.material_slots[0].link = 'OBJECT'
                o.material_slots[0].material = bpy.data.materials['sign_red']
    # moored boats (waterline 0.8 above origin)
    for x, y, r in ((-62.0, -8.6, 0), (40.0, -8.4, 180), (-74.0, 4.4, 180), (118.0, -8.5, 0)):
        P('Boat_Skiff', x, y, r, WATER_Z - 0.8)
    # mooring ropes boat -> bollard
    rope = MB()
    for (bx, by), (qx, qy, qz) in (((-55.0, -10.6), (-58.0, -13.0, BASE + 1.8)), ((-69.0, -10.6), (-72.0, -13.0, BASE + 1.8)),
                                    ((47.0, -10.4), (44.0, -13.0, BASE + 1.8)), ((-68.0, 6.4), (-66.0, 9.6, TOW_Z + 1.8))):
        a, b = Vector((bx, by, WATER_Z + 2.4)), Vector((qx, qy, qz))
        pts = [a.lerp(b, t) - Vector((0, 0, 1.2 * 4 * t * (1 - t))) for t in [i / 10 for i in range(11)]]
        rope.sweep(pts, 0.08, 'wood_pole', seg=4)
    obj('Mooring_Ropes', rope.to_mesh('Mooring_Ropes'), coll)


def build_market(ctx):
    coll = ctx.coll('Market_Canopy')
    m = MARKET
    b = MB()
    xs = [m['x0'] + 8 * i for i in range(7)]
    yc = (m['y0'] + m['y1']) / 2
    for x in xs:
        for y in (m['y0'] + 0.5, m['y1'] - 0.5):
            b.box((x - 0.3, y - 0.3, BASE), (x + 0.3, y + 0.3, m['eave']), 'iron_green', bev=0.05)
            b.box((x - 0.6, y - 0.6, BASE), (x + 0.6, y + 0.6, BASE + 0.8), 'iron_green', bev=0.08)
        # trusses
        b.sweep([(x, m['y0'] + 0.5, m['eave']), (x, yc, m['ridge'] - 0.4), (x, m['y1'] - 0.5, m['eave'])], 0.18,
                'iron_green', seg=5)
        b.cyl((x, m['y0'] + 0.5, m['eave']), (x, m['y1'] - 0.5, m['eave']), 0.12, 'iron_green', seg=5)
        for t in (0.25, 0.5, 0.75):
            yy = m['y0'] + 0.5 + t * (m['y1'] - m['y0'] - 1)
            zz = m['eave'] + (m['ridge'] - 0.4 - m['eave']) * (1 - abs(2 * t - 1))
            b.cyl((x, yy, m['eave']), (x, yy, zz), 0.07, 'iron_green', seg=4)
    # double-pitch corrugated roof with 1-stud overhang, gutters
    ov = 1.2
    for ya, yb in ((m['y0'] - ov, yc), (yc, m['y1'] + ov)):
        za = m['eave'] - 0.35 if ya < yc else m['ridge']
        zb = m['ridge'] if ya < yc else m['eave'] - 0.35
        b.prism([(ya, za), (yb, zb), (yb, zb + 0.25), (ya, za + 0.25)], m['x0'] - 2, m['x1'] + 2, 'corrugated', axis='x')
    b.box((m['x0'] - 2, yc - 0.5, m['ridge'] + 0.1), (m['x1'] + 2, yc + 0.5, m['ridge'] + 0.55), 'metal_grey', bev=0.1)
    for y in (m['y0'] - ov, m['y1'] + ov):
        b.cyl((m['x0'] - 2, y, m['eave'] - 0.45), (m['x1'] + 2, y, m['eave'] - 0.45), 0.35, 'metal_grey', seg=8)
    obj('MarketCanopy', b.to_mesh('MarketCanopy'), coll)
    # stalls, lanterns
    for x in (-76.0, -60.0, -44.0):
        ctx.place('MarketStall', coll, (x, -22.5, BASE), 180)
        ctx.place('MarketStall', coll, (x + 4, -31.5, BASE), 0)
    for x in xs[:-1]:
        p = Vector((x + 4, yc, m['ridge'] - 0.6))
        ctx.place('MarketLantern', coll, p, 0)
        _lamp_light(p, 0, 'MarketLantern')
    for (x, y) in ((-66, -27), (-50, -26), (-80, -28)):
        ctx.place('Crate', coll, (x, y, BASE), 20)
    FX_ANCHORS['market_eaves'] = [(m['x0'] - 2, m['x1'] + 2, m['y0'] - ov, m['eave'] - 0.6),
                                  (m['x0'] - 2, m['x1'] + 2, m['y1'] + ov, m['eave'] - 0.6)]


# ------------------------------------------------------------------------------------------------ neon + alley
NEON = [
    # (text, neon material, glow colour, wall point, rotation, kind)
    ('HOTEL', 'neon_pink', '#ff3d9a', (-62.5, 48.0, BASE + 17.0), 0, 'blade'),
    ('TATTOO', 'neon_cyan', '#33e6ff', (48.0, 58.0, BASE + 9.5), 90, 'blade'),
    ('BAR', 'neon_pink', '#ff3d9a', (48.0, 79.0, BASE + 15.0), 90, 'blade'),
    ('HOSTEL', 'neon_amber', '#ffb238', (48.0, 106.0, BASE + 8.5), 90, 'blade'),
    ('RAMEN', 'neon_red', '#ff3b30', (64.0, 66.0, BASE + 12.0), 270, 'blade'),
    ('KARAOKE', 'neon_cyan', '#33e6ff', (64.0, 90.0, BASE + 15.5), 270, 'blade'),
    ('OPEN', 'neon_green', '#5dff7a', (64.0, 120.0, BASE + 7.5), 270, 'blade'),
    ('GAMES', 'neon_amber', '#ffb238', (48.0, 70.0, BASE + 8.0), 90, 'box'),
    ('NOODLE', 'neon_white', '#eaf3ff', (64.0, 110.0, BASE + 6.8), 270, 'box'),
    ('DOCK 4', 'neon_cyan', '#33e6ff', (62.0, -40.0, BASE + 16.0), 180, 'box'),
]


def build_neon(ctx):
    coll = ctx.coll('Neon_Signs')
    for i, (text, neon, glow, p, rot, kind) in enumerate(NEON):
        if kind == 'blade':
            mb = CK.neon_blade(text, neon)
            h = len(text) * 1.35 + 0.9
            centre = Vector((0, -2.2, h / 2))
        else:
            w = max(6.0, len(text) * 1.6 + 2.0)
            mb = CK.neon_box(text, neon, w, 2.6, border='neon_pink' if neon != 'neon_pink' else 'neon_cyan')
            centre = Vector((0, -1.5, 1.3))
        name = f'Neon_{i:02d}_{text.replace(" ", "")}'
        obj(name, mb.to_mesh(name), coll, loc=p, rot_z=math.radians(rot))
        c = Vector(p) + rotz(rot) @ centre
        add_light('POINT', c, glow, 900 if kind == 'blade' else 600, size=1.2, tag='neon')
    # painted warehouse lettering
    sb = K.sign_board('CANAL WARD COLD STORE', 46.0, 4.2, 'sign_cream', 'sign_text_red', size=2.7)
    o = obj('Sign_ColdStore', sb.to_mesh('Sign_ColdStore'), coll, loc=(-62.0, -40.0, BASE + 26.0), rot_z=math.radians(180))


def build_alley(ctx):
    coll = ctx.coll('Alley_Dressing')
    rnd = random.Random(77)
    wires = MB()
    for k, y in enumerate((60.0, 72.0, 84.0, 96.0, 108.0, 120.0)):
        z = BASE + rnd.uniform(15.5, 20.0)
        mb, pts = CK.lantern_string((48.6, y, z), (63.4, y + rnd.uniform(-3, 3), z + rnd.uniform(-1.5, 1.5)), 5,
                                    rnd.uniform(1.0, 1.8), rnd)
        name = f'LanternString_{k}'
        obj(name, mb.to_mesh(name), coll)
        add_light('POINT', pts[2], '#ff6a4a', 260, size=2.0, tag='lantern')
    for i in range(10):
        y0 = rnd.uniform(50, 136)
        a = Vector((48.5, y0, BASE + rnd.uniform(12, 34)))
        b = Vector((63.5, y0 + rnd.uniform(-6, 6), BASE + rnd.uniform(12, 34)))
        sag = (a - b).length * rnd.uniform(0.05, 0.1)
        pts = [a.lerp(b, t) - Vector((0, 0, 4 * sag * t * (1 - t))) for t in [j / 14 for j in range(15)]]
        wires.sweep(pts, 0.04, 'black', seg=4)
    obj('Alley_Cables', wires.to_mesh('Alley_Cables'), coll)
    P = lambda k, x, y, r=0.0, z=BASE: ctx.place(k, coll, (x, y, z), r)
    P('Dumpster', 50.2, 86.0, 270)
    P('Dumpster', 61.8, 100.0, 90)
    for i in range(14):
        P(rnd.choice(['TrashBag', 'TrashBag', 'CardboardBox', 'Crate', 'Pallet']), rnd.choice([49.6, 62.4]) +
          rnd.uniform(-0.6, 0.6), rnd.uniform(52, 136), rnd.uniform(0, 360))
    P('SteamVent', 56.0, 74.0)
    P('SteamVent', 55.0, 112.0)
    FX_ANCHORS['steam'] += [(56.0, 74.0, BASE), (55.0, 112.0, BASE)]


# ------------------------------------------------------------------------------------------------ street props
def build_street(ctx):
    coll = ctx.coll('Street_Props')
    vcoll = ctx.coll('Vehicles')
    rnd = random.Random(55)
    P = lambda k, x, y, r=0.0, z=BASE, c=coll: ctx.place(k, c, (x, y, z), r)
    P('Car_Sedan', -70.0, 36.6, 180, 0.0, vcoll)
    P('Car_Sedan_Blue', 84.0, 36.4, 182, 0.0, vcoll)
    P('Car_Van', 38.0, 28.0, 2, 0.0, vcoll)
    P('Car_Sedan', 8.0, 70.0, 270, 0.0, vcoll)
    P('Car_Van', -8.0, -60.0, 90, 0.0, vcoll)
    for x in (-80, -46, -2, 28, 68, 96):
        P('StormDrain', x, 40.0, 0, 0.0)
        P('StormDrain', x + 12, 24.0, 180, 0.0)
    for (x, y, z) in ((-28.0, 32.0, 0.0), (66.0, 30.0, 0.0), (0.0, 58.0, 0.0)):
        P('SteamVent', x, y, 0, z)
        FX_ANCHORS['steam'].append((x, y, z))
    for (x, y) in ((-6.0, 30.0), (40.0, 34.0), (-60.0, 28.0)):
        P('Manhole', x, y, 0, 0.0)
    P('Hydrant', -21.6, 41.4)
    P('TrashCan', -26.0, 42.0)
    P('TrashCan', 24.0, 42.0)
    P('NewsBox', -16.6, 43.0, 90)
    P('Dumpster', -18.0, -44.0, 0)
    P('Barrier', 14.0, -20.0, 90)
    P('Cone', 15.0, -24.0)
    P('Cone', 15.6, -26.5)
    # pedestrians with umbrellas
    for k, x, y, r, z in (('Figure_Umbrella_A', -18.0, 16.5, 80, BASE), ('Figure_Umbrella_B', 54.0, 20.0, 260, BASE),
                          ('Figure_Umbrella_C', FOOT_X - 1.0, 3.0, 180, foot_z(3.0)),
                          ('Figure_Umbrella_A', 57.0, 66.0, 0, BASE), ('Figure_Umbrella_B', -58.0, -27.0, 140, BASE),
                          ('Figure_Umbrella_C', -48.0, 43.0, 90, BASE), ('Figure_Umbrella_B', 6.0, -24.0, 10, BASE)):
        P(k, x, y, r, z)
    # puddles: road, promenade, apron, alley (biased to low spots: kerbs, setts, alley centre)
    regions = [((-120, 120), (24.8, 38.8), 0.0, 26), ((-120, 120), (12.8, 23.6), BASE, 14),
               ((-110, 110), (-39, -14), BASE, 22), ((49, 63), (50, 138), BASE, 10), ((-11, 11), (40, 140), 0.0, 8),
               ((-11, 11), (-120, -14), 0.0, 6)]
    for (xa, xb), (ya, yb), z, n in regions:
        for i in range(n):
            x, y = rnd.uniform(xa, xb), rnd.uniform(ya, yb)
            if MARKET['x0'] < x < MARKET['x1'] and MARKET['y0'] < y < MARKET['y1']:
                continue
            k = rnd.choice(['Puddle_S', 'Puddle_M', 'Puddle_M', 'Puddle_L'])
            P(k, x, y, rnd.uniform(0, 180), z + 0.005)
    # litter
    lb = MB()
    for i in range(70):
        x, y = rnd.uniform(-110, 110), rnd.choice([rnd.uniform(40.5, 47.5), rnd.uniform(-39, -14), rnd.uniform(13, 23)])
        s = rnd.uniform(0.15, 0.3)
        M = T(x, y, BASE + 0.02) @ rotz(rnd.uniform(0, 180))
        lb.poly([M @ Vector(p) for p in ((-s, -s * 0.7, 0), (s, -s * 0.7, 0), (s, s * 0.7, 0.03), (-s, s * 0.7, 0))],
                rnd.choice(['paint_white', 'cardboard', 'sign_cream']), center=(x, y, -1))
    obj('Litter', lb.to_mesh('Litter'), coll)


# ------------------------------------------------------------------------------------------------ background
def build_background(ctx):
    coll = ctx.coll('Background')
    rnd = random.Random(91)
    mb = MB()
    win = MB()

    def blk(xa, ya, xb, yb, face_y=None, face_x=None, hmin=26, hmax=72):
        h = rnd.uniform(hmin, hmax)
        mb.box((xa, ya, BASE), (xb, yb, h), rnd.choice(['bg_building', 'bg_brick', 'bg_brick']), bev=0.0)
        mb.box((xa - 0.6, ya - 0.6, h), (xb + 0.6, yb + 0.6, h + 1.0), 'concrete', bev=0.0)
        if rnd.random() < 0.5:
            cx, cy = (xa + xb) / 2, (ya + yb) / 2
            mb.box((cx - 2.5, cy - 2.5, h + 1.0), (cx + 2.5, cy + 2.5, h + 5.5), 'concrete', bev=0.0)
        # lit windows on the face toward the play space
        z = BASE + 6.0
        while z < h - 4:
            if face_y is not None:
                x = xa + 2.0
                while x < xb - 2.5:
                    if rnd.random() < 0.28:
                        win.box((x, face_y - 0.12, z), (x + 1.6, face_y + 0.05, z + 2.6), 'window_lit', bev=0.0)
                    x += 3.6
            if face_x is not None:
                y = ya + 2.0
                while y < yb - 2.5:
                    if rnd.random() < 0.28:
                        win.box((face_x - 0.12, y, z), (face_x + 0.05, y + 1.6, z + 2.6), 'window_lit', bev=0.0)
                    y += 3.6
            z += 6.0
    # along the canal beyond the play space (both banks, both directions)
    for sgn in (-1, 1):
        x = 112.0
        while x < 330:
            w = rnd.uniform(16, 26)
            xa, xb = sorted((sgn * x, sgn * (x + w)))
            blk(xa, 48, xb, 48 + rnd.uniform(24, 40), face_y=48.0)
            blk(xa, -40 - rnd.uniform(24, 40), xb, -40, face_y=-40.0, hmin=20, hmax=50)
            x += w + rnd.uniform(0, 3)
    # rear rings
    for a in range(-200, 200, 22):
        if -24 < a < 24 or 40 < a < 70:
            continue
        blk(a, 144, a + rnd.uniform(14, 20), 170, face_y=144.0, hmin=40, hmax=90)
        blk(a, -120, a + rnd.uniform(14, 20), -96, face_y=-96.0, hmin=24, hmax=60)
    # skyline
    for i in range(70):
        ang = rnd.uniform(0, 2 * math.pi)
        r = rnd.uniform(240, 420)
        x, y = r * math.cos(ang), r * math.sin(ang)
        if abs(y) < 30:
            continue
        w = rnd.uniform(18, 40)
        h = rnd.uniform(50, 150)
        mb.box((x - w / 2, y - w / 2, 0), (x + w / 2, y + w / 2, h), 'bg_building', bev=0.0)
    # a distant arched bridge over the canal to the west (vista)
    br = MB()
    xb = -190.0
    br.box((xb - 3, -14, BASE - 1.0), (xb + 3, 14, BASE + 0.4), 'quay_stone', bev=0.0)
    for x in (xb - 3, xb + 3):
        br.sweep([(x, y, -1.0 - 6.0 * (1 - (y / 12.0) ** 2) * 0 + 4.0 * (1 - (y / 12.0) ** 2) - 4.0)
                  for y in [-12 + i for i in range(25)]], 0.5, 'quay_stone', seg=6)
        br.box((x - 0.4, -14, BASE + 0.4), (x + 0.4, 14, BASE + 3.0), 'quay_stone', bev=0.0)
    obj('Background_Blocks', mb.to_mesh('Background_Blocks'), coll)
    obj('Background_Windows', win.to_mesh('Background_Windows'), coll)
    obj('Background_Bridge', br.to_mesh('Background_Bridge'), coll)


# ------------------------------------------------------------------------------------------------ lights
def build_lights():
    coll = collection('CW_Lights')
    from cw_common import Lb
    for i, L in enumerate(LIGHTS):
        ld = bpy.data.lights.new(f'L_{L["tag"]}_{i:03d}', L['kind'])
        ld.color = Lb.srgb(L['color'])[:3]
        ld.energy = L['energy']
        try:
            ld.use_shadow = L['shadow']
        except Exception:
            pass
        if L['kind'] == 'AREA':
            ld.shape = 'RECTANGLE'
            ld.size, ld.size_y = L['size']
        else:
            ld.shadow_soft_size = L['size']
        if L['kind'] == 'SPOT':
            ld.spot_size = L['spot']
            ld.spot_blend = 0.6
        o = bpy.data.objects.new(ld.name, ld)
        o.location = L['loc']
        if L['dir'] is not None:
            o.rotation_euler = L['dir'].normalized().to_track_quat('-Z', 'Y').to_euler()
        coll.objects.link(o)
    log('lights', len(LIGHTS))


def build_all():
    LIGHTS.clear()
    ctx = Ctx()
    tops = {}
    for spec in BUILDINGS:
        tops[spec['name']] = Ly.build_building(ctx, spec)
    build_ground(ctx)
    build_road_bridge(ctx)
    build_footbridge(ctx)
    build_quay(ctx)
    build_dock(ctx)
    build_market(ctx)
    build_neon(ctx)
    build_alley(ctx)
    build_street(ctx)
    build_background(ctx)
    build_lights()
    log('placed instances', ctx.count)
    return ctx


def _stable_hash(s):
    import zlib
    return zlib.crc32(str(s).encode())


Ly.hash = _stable_hash      # d09_layout.build_building seeds random.Random(hash(name)): make it the same every run
