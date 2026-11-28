"""District 09 - block assembly from the kit. Origin = intersection centre, +Y north, ground (sidewalk) at z = 0.5.

Roads: main street (E-W) y in [-14, 14], cross street (N-S) x in [-12, 12], road surface z = 0.
Sidewalks 8 wide, curb 0.5. Buildings start at |y| >= 22 / |x| >= 20. Hero alley x in [56, 68] north of main street.
"""
import math
import random

from mathutils import Matrix, Vector

import d09_kit as K
from d09_lib import MB, T, collection, log, mat, obj, override_mats, rotz

BASE = 0.5
ROT = {'S': 0, 'E': 90, 'N': 180, 'W': 270}

# ---------------------------------------------------------------------------------------------- building specs
# gf tokens: 'shop' (takes 2 slots), 'door', 'mdoor' (metal), 'win', 'blank', 'garage', 'shutter' (2 slots)
SHOPS = {
    'ramen': dict(text='RAMEN-YA', board='sign_yellow', ink='sign_text_dark', awning='awning_red'),
    'general': dict(text='GENERAL STORE', board='sign_cream', ink='sign_text_dark', awning=None, box_awning=True, size=1.3),
    'laundry': dict(text='LAUNDROMAT', board='sign_blue', ink='sign_text_white', awning='awning_teal', size=1.5),
    'deli': dict(text='DELI', board='sign_green', ink='sign_text_white', awning='awning_green'),
    'liquor': dict(text='LIQUOR', board='sign_red', ink='sign_text_white', awning=None, box_awning=True, blade='OPEN'),
    'pawn': dict(text='PAWN & LOAN', board='sign_yellow', ink='sign_text_red', awning=None, shutter=True, size=1.4),
    'market': dict(text='24H MARKET', board='sign_cream', ink='sign_text_red', awning='awning_red', size=1.5),
    'cafe': dict(text='CAFE', board='sign_green', ink='sign_text_white', awning='awning_teal'),
    'noodle': dict(text='NOODLE BAR', board='sign_red', ink='sign_text_white', awning='awning_red', size=1.5),
    'tailor': dict(text='TAILOR', board='sign_cream', ink='sign_text_dark', awning=None, shutter=True),
    'pharm': dict(text='PHARMACY', board='sign_green', ink='sign_text_white', awning=None, box_awning=True, size=1.5,
                  blade='RX'),
}

BUILDINGS = [
    dict(name='A_Tenement', box=(-64, 22, -20, 66), floors=5, facade='brick_red', cornice='heavy', quoin=True, par=3.0,
         faces={'S': dict(gf=['shop:laundry', 'door', 'shop:deli'], fe=[0]),
                'E': dict(gf=['win', 'win', 'shop:pharm', 'mdoor'], fe=[3]),
                'N': dict(gf=['mdoor', 'blank', 'win', 'blank', 'mdoor'], ac=0.3),
                'W': dict(skip=True)},
         roof=[('Roof_Bulkhead', 0.3, 0.6, 0), ('Roof_AC', -0.25, -0.2, 0), ('Roof_AC', 0.25, -0.3, 90),
               ('Roof_Vent', -0.3, 0.3, 0), ('Roof_Pipe', 0.0, -0.05, 0), ('Roof_Vent', 0.1, 0.25, 0)],
         apartment=True),
    dict(name='B_Walkup', box=(-100, 22, -64, 62), floors=3, facade='brick_brown', cornice='simple', quoin=False, par=2.5,
         faces={'S': dict(gf=['win', 'door', 'win', 'win'], fe=[1]),
                'E': dict(skip=True), 'W': dict(gf=['blank'] * 5), 'N': dict(gf=['mdoor', 'blank', 'win', 'blank'])},
         roof=[('Roof_WaterTank', -0.15, 0.1, 0), ('Roof_AC', 0.25, -0.2, 0), ('Roof_Pipe', 0.3, 0.3, 0)]),
    dict(name='C_Backblock', box=(-100, 74, -20, 102), floors=4, facade='brick_dark', cornice='simple', quoin=True, par=2.5,
         faces={'S': dict(gf=['mdoor', 'blank', 'win', 'garage', 'blank', 'mdoor', 'win', 'blank', 'win'], fe=[2, 6], ac=0.35,
                          ducts=True),
                'E': dict(gf=['win', 'door', 'win']), 'N': dict(skip=True), 'W': dict(skip=True)},
         roof=[('Roof_Bulkhead', -0.3, 0.0, 0), ('Roof_AC', 0.1, 0.1, 0), ('Roof_AC', 0.3, -0.1, 0), ('Roof_Vent', -0.1, -0.2, 0)]),
    dict(name='D_RamenRow', box=(20, 22, 56, 50), floors=2, facade='stucco_tan', cornice='simple', quoin=False, par=3.5,
         faces={'S': dict(gf=['shop:ramen', 'shop:general']),
                'E': dict(gf=['blank', 'mdoor', 'blank'], ac=0.4),
                'W': dict(gf=['blank', 'win', 'blank']), 'N': dict(gf=['blank', 'mdoor', 'blank', 'blank'])},
         roof=[('Roof_AC', -0.3, 0.0, 0), ('Roof_AC', 0.0, 0.15, 90), ('Roof_AC', 0.3, -0.1, 0), ('Roof_Vent', 0.2, 0.3, 0)]),
    dict(name='E_Corner', box=(76, 22, 108, 50), floors=2, facade='stucco_grey', cornice='simple', quoin=False, par=3.0,
         faces={'S': dict(gf=['shop:liquor', 'door', 'blank']),
                'W': dict(gf=['mdoor', 'blank', 'win'], ac=0.4), 'E': dict(gf=['blank'] * 3), 'N': dict(gf=['blank'] * 4)},
         roof=[('Billboard', 0.0, 0.25, 0), ('Roof_AC', -0.3, -0.2, 0), ('Roof_Vent', 0.3, -0.25, 0)]),
    dict(name='F_AlleyWest', box=(20, 56, 56, 100), floors=5, facade='brick_red', cornice='heavy', quoin=True, par=3.0,
         faces={'E': dict(gf=['mdoor', 'blank', 'win', 'blank', 'mdoor'], fe=[1], ac=0.6, acwin=0.5, ducts=True, laundry=True),
                'W': dict(gf=['win', 'door', 'win', 'win', 'win']), 'S': dict(gf=['blank', 'mdoor', 'blank', 'blank']),
                'N': dict(skip=True)},
         roof=[('Roof_WaterTank', -0.2, 0.2, 0), ('Roof_Bulkhead', 0.25, -0.3, 0), ('Roof_AC', 0.25, 0.25, 0)]),
    dict(name='G_AlleyEast', box=(76, 56, 108, 100), floors=4, facade='brick_orange', cornice='simple', quoin=True, par=2.5,
         faces={'W': dict(gf=['door', 'blank', 'win', 'blank', 'mdoor'], fe=[2], ac=0.6, acwin=0.5, ducts=True),
                'S': dict(gf=['win', 'blank', 'win', 'blank']), 'E': dict(skip=True), 'N': dict(skip=True)},
         roof=[('Roof_AC', -0.2, -0.2, 0), ('Roof_AC', 0.2, 0.1, 90), ('Roof_Vent', -0.2, 0.3, 0), ('Roof_Pipe', 0.3, -0.3, 0)]),
    dict(name='J_Stucco', box=(20, -66, 68, -22), floors=4, facade='stucco_cream', cornice='heavy', quoin=False, par=3.0,
         faces={'N': dict(gf=['shop:pawn', 'shop:market', 'door', 'blank']),
                'W': dict(gf=['shop:cafe', 'win', 'door', 'win'], fe=[3]),
                'E': dict(gf=['mdoor', 'blank', 'blank', 'win', 'blank'], ac=0.3), 'S': dict(gf=['blank'] * 6)},
         roof=[('Roof_Bulkhead', 0.3, 0.3, 0), ('Roof_AC', -0.3, 0.2, 0), ('Roof_AC', -0.1, -0.25, 0), ('Roof_AC', 0.2, -0.2, 90),
               ('Skylight', -0.25, -0.1, 0)]),
    dict(name='K_Rear', box=(20, -104, 68, -72), floors=3, facade='brick_brown', cornice='simple', quoin=True, par=2.5,
         faces={'W': dict(gf=['win', 'door', 'win', 'win'], fe=[1]), 'N': dict(gf=['blank', 'mdoor', 'blank', 'blank', 'garage', 'blank']),
                'E': dict(gf=['blank'] * 4), 'S': dict(skip=True)},
         roof=[('Roof_WaterTank', 0.2, 0.0, 0), ('Roof_AC', -0.2, 0.2, 0)]),
    dict(name='I_Garage', box=(-84, -82, -20, -22), floors=3, facade='brick_red', cornice='simple', quoin=True, par=2.5,
         faces={'N': dict(gf=['shop:noodle', 'door', 'win', 'shop:tailor', 'win'], fe=[3]),
                'E': dict(gf=['garage', 'win', 'door', 'garage', 'win', 'garage', 'mdoor'], fe=[2], ac=0.3),
                'W': dict(skip=True), 'S': dict(gf=['blank'] * 8)},
         roof=[('Roof_WaterTank', -0.25, 0.2, 0), ('Skylight', 0.15, 0.1, 0), ('Skylight', 0.15, -0.2, 0), ('Roof_AC', 0.3, 0.3, 0),
               ('Roof_Vent', -0.3, -0.3, 0)]),
    dict(name='L_Narrow', box=(-100, -62, -84, -22), floors=4, facade='stucco_grey', cornice='simple', quoin=False, par=2.0,
         faces={'N': dict(gf=['door']), 'E': dict(skip=True), 'W': dict(gf=['blank'] * 5), 'S': dict(gf=['blank'])},
         roof=[('Roof_AC', 0.0, 0.0, 0)]),
]

WIN_WEIGHTS = [('Win_Std', 38), ('Win_AC', 22), ('Win_Blinds', 14), ('Win_Curtain', 12), ('Win_Boarded', 6), ('Win_Lit', 3)]


def _pick(rnd, weights):
    tot = sum(w for _, w in weights)
    r = rnd.uniform(0, tot)
    for k, w in weights:
        r -= w
        if r <= 0:
            return k
    return weights[-1][0]


def face_frame(box, side):
    """(origin of the face start corner, unit dir along face, length)."""
    x0, y0, x1, y1 = box
    if side == 'S':
        return Vector((x0, y0, 0)), Vector((1, 0, 0)), x1 - x0
    if side == 'E':
        return Vector((x1, y0, 0)), Vector((0, 1, 0)), y1 - y0
    if side == 'N':
        return Vector((x1, y1, 0)), Vector((-1, 0, 0)), x1 - x0
    return Vector((x0, y1, 0)), Vector((0, -1, 0)), y1 - y0


def slots_for(L):
    n8 = int((L - 4) // 8)
    rem = (L - 4) - 8 * n8
    out = []
    off = 2.0
    for i in range(n8):
        out.append((off + 4.0, 8))
        off += 8
    if rem >= 3.9:
        out.append((off + 2.0, 4))
    return out


class Ctx:
    def __init__(self):
        self.rnd = random.Random(909)
        self.root = collection('D09_Map')
        self.col = {}
        self.shop_signs = 0
        self.count = 0

    def coll(self, name):
        if name not in self.col:
            self.col[name] = collection(name, self.root)
        return self.col[name]

    def place(self, kit_name, coll, loc, rot_deg=0.0, mats=None, name=None, scale=None):
        me = __import__('bpy').data.meshes['KIT_' + kit_name]
        self.count += 1
        o = obj(name or f'{kit_name}.{self.count:05d}', me, coll, loc=loc, rot_z=math.radians(rot_deg), scale=scale)
        o['kit'] = kit_name
        if mats:
            override_mats(o, mats)
        return o


def _world(origin, d, t, out_off=0.0):
    """Point at distance t along a face; out_off moves outward (negative = inward)."""
    n = Vector((d.y, -d.x, 0))  # outward normal (face dir rotated -90)
    return origin + d * t + n * out_off


def build_building(ctx, spec):
    import bpy
    rnd = random.Random(hash(spec['name']) & 0xffff)
    name = spec['name']
    coll = ctx.coll('B_' + name)
    box = spec['box']
    fl = spec['floors']
    fac = spec['facade']
    mats = {'brick_red': fac} if fac != 'brick_red' else None
    top = BASE + K.H_GF + K.H_UP * (fl - 1)
    floor_z = [BASE] + [BASE + K.H_GF + K.H_UP * i for i in range(fl - 1)]
    apt = spec.get('apartment')
    for side in ('S', 'E', 'N', 'W'):
        fs = spec['faces'].get(side, {})
        origin, d, L = face_frame(box, side)
        rot = ROT[side]
        slots = slots_for(L)
        if fs.get('skip'):
            # party wall: plain slab so the volume is closed
            mb = MB()
            mb.wall(L, top - BASE, 1.0, fac, x0=0, z0=0)
            me = mb.to_mesh(f'{name}_Party{side}')
            obj(f'{name}_Party{side}', me, coll, loc=origin + Vector((0, 0, BASE)), rot_z=math.radians(rot))
            continue
        # ---- ground floor
        gf = list(fs.get('gf', []))
        tokens = []
        for tk in gf:
            if tk.startswith('shop'):
                tokens += [tk, '_cont']
            else:
                tokens.append(tk)
        while len(tokens) < len(slots):
            tokens.append('blank')
        i = 0
        while i < len(slots):
            t, w = slots[i]
            tk = tokens[i]
            loc = _world(origin, d, t) + Vector((0, 0, BASE))
            if w == 4:
                ctx.place('WallBayGF_Blank4', coll, loc, rot, mats)
                i += 1
                continue
            if tk.startswith('shop') and i + 1 < len(slots) and slots[i + 1][1] == 8:
                sh = SHOPS[tk.split(':')[1]]
                t2 = t + 4
                loc = _world(origin, d, t2) + Vector((0, 0, BASE))
                kit = 'Storefront_Shutter' if sh.get('shutter') else 'Storefront'
                ctx.place(kit, coll, loc, rot, mats)
                build_shop_dressing(ctx, coll, sh, loc, rot, f'{name}_{side}{i}')
                i += 2
                continue
            if tk == 'door':
                ctx.place('WallBayGF_Door', coll, loc, rot, mats)
                ctx.place('Door_Res', coll, loc, rot)
            elif tk == 'mdoor':
                ctx.place('WallBayGF_Door', coll, loc, rot, mats)
                ctx.place('Door_Metal', coll, loc, rot)
            elif tk == 'win':
                ctx.place('WallBayGF_Window', coll, loc, rot, mats)
                ctx.place('WinGF_Std', coll, loc, rot)
            elif tk == 'garage':
                ctx.place('GarageBay', coll, loc, rot, mats)
            else:
                ctx.place('WallBayGF_Blank', coll, loc, rot, mats)
            i += 1
        # ---- upper floors
        fe_slots = set()
        for s0 in fs.get('fe', []):
            fe_slots |= {s0, s0 + 1}
        for f in range(1, fl):
            z = floor_z[f]
            for si, (t, w) in enumerate(slots):
                loc = _world(origin, d, t) + Vector((0, 0, z))
                if w == 4:
                    ctx.place('WallBay_Blank4', coll, loc, rot, mats)
                    continue
                kind = 'win'
                if rnd.random() < 0.08 and si not in fe_slots:
                    kind = 'blank'
                wkit = _pick(rnd, WIN_WEIGHTS)
                if rnd.random() < fs.get('acwin', 0.0):
                    wkit = 'Win_AC'
                if si in fe_slots and wkit == 'Win_AC':
                    wkit = 'Win_Std'
                if apt and f == 1:
                    if side == 'S' and si == 4:
                        kind = 'blank'
                    elif (side == 'S' and si in (2, 3)) or (side == 'E' and si in (0, 1)):
                        kind, wkit = 'win', 'Win_Clear'
                if kind == 'blank':
                    ctx.place('WallBay_Blank', coll, loc, rot, mats)
                    if rnd.random() < fs.get('ac', 0.15) * 2 and si not in fe_slots:
                        ctx.place('AC_Wall', coll, loc + Vector((0, 0, 3.0)), rot)
                else:
                    ctx.place('WallBay_Window', coll, loc, rot, mats)
                    ctx.place(wkit, coll, loc, rot)
            # floor band
            for t, w in slots:
                loc = _world(origin, d, t) + Vector((0, 0, floor_z[f]))
                ctx.place('Band_8' if w == 8 else 'Band_4', coll, loc, rot)
        # ---- fire escapes
        for s0 in fs.get('fe', []):
            if s0 + 1 >= len(slots):
                continue
            t = (slots[s0][0] + slots[s0 + 1][0]) / 2
            for f in range(1, fl):
                z = floor_z[f]
                loc = _world(origin, d, t) + Vector((0, 0, z))
                if f == 1:
                    lk = 'FE_Landing_Top'
                else:
                    lk = 'FE_Landing_A' if (f % 2 == 0) else 'FE_Landing_B'
                ctx.place(lk, coll, loc, rot)
                if f < fl - 1:
                    ctx.place('FE_Stair_R' if f % 2 == 1 else 'FE_Stair_L', coll, loc, rot)
            loc = _world(origin, d, t + 5.4, out_off=3.0) + Vector((0, 0, floor_z[1] - 7.8))
            ctx.place('FE_Ladder', coll, loc, rot)
        # ---- wall services
        if fs.get('ducts') and fl >= 3:
            z = floor_z[1] + 9.6
            n = max(2, len(slots) // 2)
            t0 = slots[0][0] + 2
            for k in range(n):
                ctx.place('Duct_8', coll, _world(origin, d, t0 + k * 8) + Vector((0, 0, z)), rot)
            ctx.place('Duct_Elbow', coll, _world(origin, d, t0 + n * 8 - 3.2) + Vector((0, 0, z)), rot)
            ctx.place('ElecBox', coll, _world(origin, d, t0 + 1.0) + Vector((0, 0, BASE)), rot)
        if fs.get('laundry'):
            for f in range(1, fl - 1):
                ctx.place('LaundryLine', coll, _world(origin, d, slots[min(3, len(slots) - 1)][0], out_off=10.0)
                          + Vector((0, 0, floor_z[f] + 10.0)), rot + 90)
        # downpipe at the face end
        tdp = L - 2.6
        for f in range(fl):
            if f == 0:
                ctx.place('Downpipe_Shoe', coll, _world(origin, d, tdp) + Vector((0, 0, BASE)), rot)
                continue
            ctx.place('Downpipe_11', coll, _world(origin, d, tdp) + Vector((0, 0, floor_z[f])), rot)
        ctx.place('Downpipe_11', coll, _world(origin, d, tdp) + Vector((0, 0, BASE + 2.0)), rot,
                  scale=(1, 1, (K.H_GF - 2.0) / K.H_UP))
    # ---- corners
    x0, y0, x1, y1 = box
    corners = [((x0, y0), 0), ((x1, y0), 90), ((x1, y1), 180), ((x0, y1), 270)]
    if spec.get('quoin'):
        for (cx, cy), r in corners:
            ctx.place('Quoin_13', coll, (cx, cy, BASE), r)
            for f in range(1, fl):
                ctx.place('Quoin_11', coll, (cx, cy, floor_z[f]), r)
    else:
        mb = MB()
        for (cx, cy), r in corners:
            M = T(cx, cy, 0) @ rotz(r)
            mb.box((-0.2, -0.2, BASE), (2.0, 2.0, top), fac, bev=0.05, M=M)
            for f in range(1, fl):
                mb.box((-0.35, -0.35, floor_z[f] - 0.4), (2.0, 2.0, floor_z[f] + 0.45), 'trim', bev=0.05, M=M)
        obj(f'{name}_Corners', mb.to_mesh(f'{name}_Corners'), coll)
    # ---- cornice, parapet, roof (unique per building)
    mb = MB()
    par = spec.get('par', 3.0)
    heavy = spec.get('cornice') == 'heavy'
    W, D = x1 - x0, y1 - y0
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    def ring(out, z0, z1, m, bev=0.08):
        # four boxes around the outline, offset `out` beyond it (negative = inward)
        mb.box((x0 - out, y0 - out, z0), (x1 + out, y0 + 1.0, z1), m, bev)
        mb.box((x0 - out, y1 - 1.0, z0), (x1 + out, y1 + out, z1), m, bev)
        mb.box((x0 - out, y0 + 1.0, z0), (x0 + 1.0, y1 - 1.0, z1), m, bev)
        mb.box((x1 - 1.0, y0 + 1.0, z0), (x1 + out, y1 - 1.0, z1), m, bev)
    if heavy:
        ring(0.35, top - 1.6, top - 0.9, 'trim')
        # dentils
        for (ax, ay), r, Lf in (((x0, y0), 0, W), ((x1, y0), 90, D), ((x1, y1), 180, W), ((x0, y1), 270, D)):
            M = T(ax, ay, 0) @ rotz(r)
            k = 0.8
            while k < Lf - 0.6:
                mb.box((k, -0.75, top - 0.9), (k + 0.45, 0.0, top - 0.45), 'trim', bev=0.03, M=M)
                k += 1.1
        ring(1.2, top - 0.45, top + 0.35, 'trim', bev=0.12)
        ring(0.0, top + 0.35, top + par, fac, bev=0.0)
        ring(0.3, top + par, top + par + 0.45, 'trim', bev=0.1)
    else:
        ring(0.3, top - 0.6, top + 0.2, 'trim')
        ring(0.0, top + 0.2, top + par, fac, bev=0.0)
        ring(0.25, top + par, top + par + 0.4, 'trim', bev=0.08)
    # roof slab
    mb.box((x0 + 0.9, y0 + 0.9, top - 0.6), (x1 - 0.9, y1 - 0.9, top + 0.25), 'roof', bev=0.0)
    obj(f'{name}_RoofCornice', mb.to_mesh(f'{name}_RoofCornice'), coll)
    used = []
    for kit, rx, ry, r in spec.get('roof', []):
        p = (cx + rx * (W - 10), cy + ry * (D - 10))
        used.append(p)
        ctx.place(kit, coll, (p[0], p[1], top + 0.25), r)
    extra = ['Roof_Vent', 'Roof_Pipe', 'Roof_Vent', 'Roof_AC', 'Duct_8', 'Roof_Pipe', 'CardboardBox', 'Crate']
    for k in range(int(W * D / 170)):
        for _try in range(12):
            p = (rnd.uniform(x0 + 4, x1 - 4), rnd.uniform(y0 + 4, y1 - 4))
            if all((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 > 36 for q in used):
                used.append(p)
                kk = rnd.choice(extra)
                z = top + 0.25 + (0.8 if kk == 'Duct_8' else 0.0)
                ctx.place(kk, coll, (p[0], p[1], z), rnd.choice([0, 90, 180, 270]))
                break
    # ---- simple collision hull for Roblox
    hb = MB()
    hb.box((x0, y0, BASE), (x1, y1, top + par), 'concrete', bev=0.0)
    hull = obj(f'{name}_Collision', hb.to_mesh(f'{name}_Collision'), coll)
    hull.hide_render = True
    hull.display_type = 'WIRE'
    if apt:
        build_apartment(ctx, floor_z[1])
    return top


def build_shop_dressing(ctx, coll, sh, loc, rot, uid):
    """Sign board + awning on a 16-wide storefront at `loc` (module origin)."""
    R = rotz(rot)
    sb = K.sign_board(sh['text'], 13.2, 2.4, sh['board'], sh['ink'], size=sh.get('size'), lit=True)
    me = sb.to_mesh(f'Sign_{uid}')
    o = obj(f'Sign_{uid}', me, coll, loc=loc + R @ Vector((0, -0.35, 9.7)), rot_z=math.radians(rot))
    if sh.get('awning'):
        ctx.place('Awning_16', coll, loc + Vector((0, 0, 7.0)), rot, {'awning_red': sh['awning']})
    if sh.get('box_awning'):
        ctx.place('Awning_Box_8', coll, loc + R @ Vector((-4.0, 0, 9.0)), rot)
        ctx.place('Awning_Box_8', coll, loc + R @ Vector((4.0, 0, 9.0)), rot)
    if sh.get('blade'):
        bb = K.blade_sign(sh['blade'], 4.5, 'sign_red', 'sign_text_white')
        obj(f'Blade_{uid}', bb.to_mesh(f'Blade_{uid}'), coll, loc=loc + R @ Vector((8.6, 0, 13.6)), rot_z=math.radians(rot))


# ---------------------------------------------------------------------------------------------- apartment
APT = dict(x0=-47.0, x1=-21.0, y0=23.0, y1=41.0)


def build_apartment(ctx, fz):
    coll = ctx.coll('Apartment_Interior')
    x0, x1, y0, y1 = APT['x0'], APT['x1'], APT['y0'], APT['y1']
    H = K.H_UP
    mb = MB()
    mb.box((x0, y0, fz - 0.4), (x1, y1, fz), 'wood_floor', bev=0.0)
    mb.box((x0, y0, fz + H - 0.6), (x1, y1, fz + H - 0.3), 'ceiling', bev=0.0)
    # partitions (W and N), lining on S and E with window openings (relative to the face slots)
    mb.box((x0 - 0.4, y0, fz), (x0, y1, fz + H - 0.3), 'wall_paint', bev=0.0)
    mb.box((x0, y1, fz), (x1, y1 + 0.4, fz + H - 0.3), 'wall_paint', bev=0.0)
    wz0, wz1 = fz + K.WIN[1], fz + K.WIN[3]
    s_open = [(-44.0, wz0, -40.0, wz1), (-36.0, wz0, -32.0, wz1)]
    mb.wall(x1 - x0, H - 0.3, 0.1, 'wall_paint', openings=s_open, x0=x0, z0=fz, y0=y0)
    # E lining: build in a local frame then rotate (x along +y)
    eb = MB()
    e_open = [(28.0 - 2.0, wz0, 28.0 + 2.0, wz1), (36.0 - 2.0, wz0, 36.0 + 2.0, wz1)]
    eb.wall(y1 - y0, H - 0.3, 0.1, 'wall_paint', openings=e_open, x0=y0, z0=fz, y0=0.0)
    # map (x, y, z) -> (x1 - y, x, z): wall's x runs along world +y, its y goes into the room (-x)
    Me = Matrix(((0, -1, 0, x1), (1, 0, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1)))
    mb.merge_mb(eb, Me)
    # baseboard + crown
    for (a, b) in (((x0, y0 + 0.1), (x1 - 0.1, y0 + 0.35)), ((x0, y1 - 0.25), (x1, y1)),
                   ((x0, y0), (x0 + 0.25, y1)), ((x1 - 0.35, y0), (x1 - 0.1, y1))):
        mb.box((a[0], a[1], fz), (b[0], b[1], fz + 0.6), 'wood_dark', bev=0.03)
        mb.box((a[0], a[1], fz + H - 0.9), (b[0], b[1], fz + H - 0.6), 'wood_dark', bev=0.03)
    obj('Apartment_Shell', mb.to_mesh('Apartment_Shell'), coll)
    P = lambda k, x, y, z=0.0, r=0.0: ctx.place(k, coll, (x, y, fz + z), r)
    # bed against the S wall (headboard south), nightstand + lamp, shelves above
    P('Bed', -27.0, 25.6, 0, 180)
    P('Rug', -27.5, 30.5, 0, 0)
    P('Nightstand', -31.4, 24.0, 0, 180)
    P('TableLamp', -31.4, 24.0, 2.3)
    P('WallShelf', -26.0, 23.1, 5.4, 180)
    P('PictureFrame', -23.0, 23.1, 4.6, 180)
    P('WallClock', -34.0, 23.15, 9.5, 180)
    # dining table in front of the centre window
    P('DiningTable', -34.5, 28.5, 0, 0)
    P('Chair', -36.5, 28.5, 0, 90)
    P('Chair', -32.6, 29.5, 0, -100)
    # kitchen: fridge + sink + stove along the S wall, bases + uppers on the W partition
    P('Fridge', -45.2, 23.1, 0, 180)
    P('KitchenSink', -41.6, 23.1, 0, 180)
    P('KitchenBase', -37.6, 23.1, 0, 180)
    P('KitchenBase', -47.0, 30.0, 0, 90)
    P('Stove', -47.0, 34.2, 0, 90)
    P('RangeHood', -47.0, 34.2, 6.2, 90)
    P('KitchenUpper', -47.0, 29.5, 6.5, 90)
    P('KitchenUpper', -38.0, 23.0, 6.5, 180)
    P('Microwave', -45.6, 30.4, 3.65, 90)
    P('Island', -39.0, 32.5, 0, 90)
    P('Stool', -36.2, 31.5, 0, 0)
    P('Stool', -36.2, 33.8, 0, 0)
    P('Pendant', -39.0, 31.2, H - 0.6, 0)
    P('Pendant', -39.0, 34.0, H - 0.6, 0)
    P('Plant', -38.6, 24.2, 3.65)
    P('Basket', -41.8, 35.2, 0)
    # curtains at the E windows
    for yc in (28.0, 36.0):
        P('Curtain', -21.4, yc - 2.6, 0.6, 90)
        P('Curtain', -21.4, yc + 2.6, 0.6, 90)


# ---------------------------------------------------------------------------------------------- ground
def build_ground(ctx):
    coll = ctx.coll('Street_Ground')
    E = 112.0   # playable extent
    mb = MB()
    # roads (z 0) - main + cross, extended to the background
    mb.box((-200, -14, -0.4), (200, 14, 0.0), 'asphalt', bev=0.0)
    mb.box((-12, -200, -0.4), (12, -14, 0.0), 'asphalt', bev=0.0)
    mb.box((-12, 14, -0.4), (12, 200, 0.0), 'asphalt', bev=0.0)
    # sidewalk quadrants with curbs
    for sx in (-1, 1):
        for sy in (-1, 1):
            xa, xb = sorted((sx * 12, sx * 200))
            ya, yb = sorted((sy * 14, sy * 200))
            mb.box((xa, ya, -0.4), (xb, yb, BASE), 'sidewalk', bev=0.0)
            # curb strip (concrete) along the road edges
            cxa, cxb = (xa, xa + 0.7) if sx > 0 else (xb - 0.7, xb)
            cya, cyb = (ya, ya + 0.7) if sy > 0 else (yb - 0.7, yb)
            mb.box((cxa - 0.02 * sx, ya, -0.1), (cxb - 0.02 * sx, yb, BASE + 0.02), 'concrete', bev=0.08)
            mb.box((xa, cya - 0.02 * sy, -0.1), (xb, cyb - 0.02 * sy, BASE + 0.02), 'concrete', bev=0.08)
    obj('Ground_Base', mb.to_mesh('Ground_Base'), coll)
    # alleys + parking (asphalt overlay at sidewalk level)
    ab = MB()
    ab.box((56.2, 22, BASE), (75.8, 112, BASE + 0.04), 'asphalt', bev=0.0)
    ab.box((-100, 66.2, BASE), (-20, 73.8, BASE + 0.04), 'asphalt', bev=0.0)
    ab.box((72, -104, BASE), (112, -22, BASE + 0.04), 'asphalt', bev=0.0)
    ab.box((20, -71.8, BASE), (68, -66.2, BASE + 0.04), 'asphalt', bev=0.0)
    obj('Ground_Alleys', ab.to_mesh('Ground_Alleys'), coll)
    # road markings
    pm = MB()
    def dash_x(y, xa, xb, w=0.5, L=4.0, gap=4.0, m='paint_white'):
        x = xa
        while x + L <= xb:
            pm.box((x, y - w / 2, 0.0), (x + L, y + w / 2, 0.03), m, bev=0.0)
            x += L + gap
    def dash_y(x, ya, yb, w=0.5, L=4.0, gap=4.0, m='paint_white'):
        y = ya
        while y + L <= yb:
            pm.box((x - w / 2, y, 0.0), (x + w / 2, y + L, 0.03), m, bev=0.0)
            y += L + gap
    dash_x(0.0, -200, -24, m='paint_yellow')
    dash_x(0.0, 24, 200, m='paint_yellow')
    dash_y(0.0, -200, -26, m='paint_yellow')
    dash_y(0.0, 26, 200, m='paint_yellow')
    rnd = random.Random(4)
    # zebra crossings (worn: some stripes shortened)
    for k in range(9):
        y = -12.0 + k * 3.0
        for xa in (-22.0, 14.0):
            cut = rnd.uniform(0, 2.5)
            pm.box((xa + cut, y - 0.75, 0.0), (xa + 8.0, y + 0.75, 0.03), 'paint_white', bev=0.0)
    for k in range(8):
        x = -10.5 + k * 3.0
        for ya in (-24.0, 16.0):
            cut = rnd.uniform(0, 2.5)
            pm.box((x - 0.75, ya + cut, 0.0), (x + 0.75, ya + 8.0, 0.03), 'paint_white', bev=0.0)
    # stop lines
    pm.box((-23.5, -13, 0.0), (-22.8, 0, 0.03), 'paint_white', bev=0.0)
    pm.box((22.8, 0, 0.0), (23.5, 13, 0.03), 'paint_white', bev=0.0)
    pm.box((0, -25.5, 0.0), (11, -24.8, 0.03), 'paint_white', bev=0.0)
    pm.box((-11, 24.8, 0.0), (0, 25.5, 0.03), 'paint_white', bev=0.0)
    # parking bays
    for k in range(9):
        x = 74 + k * 4.4
        pm.box((x, -52, BASE + 0.04), (x + 0.3, -40, BASE + 0.07), 'paint_white', bev=0.0)
        pm.box((x, -86, BASE + 0.04), (x + 0.3, -74, BASE + 0.07), 'paint_white', bev=0.0)
    # alley centre dashes
    for k in range(10):
        y = 26 + k * 8
        pm.box((65.8, y, BASE + 0.04), (66.2, y + 3.0, BASE + 0.07), 'paint_white', bev=0.0)
    obj('Road_Markings', pm.to_mesh('Road_Markings'), coll)
    # potholes / tar patches / puddles as thin decals
    dm = MB()
    for i in range(26):
        if rnd.random() < 0.5:
            x, y = rnd.uniform(-100, 100), rnd.uniform(-12, 12)
        else:
            x, y = rnd.uniform(-10, 10), rnd.uniform(-100, 100)
        s = rnd.uniform(0.8, 2.2)
        M = T(x, y, 0.0) @ rotz(rnd.uniform(0, 180))
        dm.cyl((0, 0, -0.02), (0, 0, 0.035), s, 'rubber' if i % 3 else 'glass', seg=9, M=None) if False else None
        pts = [Vector((math.cos(a) * s * rnd.uniform(0.6, 1.2), math.sin(a) * s * rnd.uniform(0.5, 1.0), 0.035))
               for a in [k * 2 * math.pi / 9 for k in range(9)]]
        dm.poly([M @ p for p in pts], 'glass' if i % 4 == 0 else 'black', center=(x, y, -1))
    for (x, y) in ((-6, 6), (6, -30), (-5, 48), (40, -5), (-60, 4), (90, -6)):
        dm.cyl((x, y, -0.02), (x, y, 0.0), 0.1, 'black', seg=4) if False else None
    obj('Road_Decals', dm.to_mesh('Road_Decals'), coll)
    for (x, y, r) in ((-5.0, 6.0, 0), (6.0, -40.0, 0), (-4.0, 52.0, 0), (42.0, -5.0, 0), (-62.0, 5.0, 0), (88.0, -7.0, 0)):
        ctx.place('Manhole', coll, (x, y, 0.0), r)


# ---------------------------------------------------------------------------------------------- poles + wires
def catenary(a, b, sag, n=18):
    a, b = Vector(a), Vector(b)
    return [a.lerp(b, t) - Vector((0, 0, 4 * sag * t * (1 - t))) for t in [i / n for i in range(n + 1)]]


def build_utilities(ctx, tops):
    coll = ctx.coll('Street_Utilities')
    rnd = random.Random(21)
    wires = MB()
    def pole(x, y, rot, transformer=False):
        ctx.place('Pole_Wood', coll, (x, y, BASE), rot)
        if transformer:
            ctx.place('Transformer', coll, (x, y, BASE + 21.0), rot + 90)
        R = rotz(rot)
        pts = []
        for z, w in ((29.5, 9.0), (26.5, 7.0)):
            for lx in [-w / 2 + 0.5, -w / 4, w / 4, w / 2 - 0.5]:
                pts.append(Vector((x, y, BASE)) + R @ Vector((lx, 0, z + 1.05)))
        return pts
    # main street north sidewalk
    line_n = [(-96, 18.5), (-62, 18.5), (-30, 18.5), (36, 18.5), (66, 18.5), (98, 18.5)]
    P = [pole(x, y, 90, transformer=(i == 3)) for i, (x, y) in enumerate(line_n)]
    for A, B in zip(P, P[1:]):
        for k in range(len(A)):
            wires.sweep(catenary(A[k], B[k], rnd.uniform(2.4, 4.2)), 0.045, 'black', seg=4)
    # cross street east sidewalk
    line_e = [(16, -96), (16, -60), (16, -28), (16, 30), (16, 66), (16, 100)]
    Q = [pole(x, y, 0, transformer=(i == 1)) for i, (x, y) in enumerate(line_e)]
    for A, B in zip(Q, Q[1:]):
        for k in range(len(A)):
            wires.sweep(catenary(A[k], B[k], rnd.uniform(2.4, 4.2)), 0.045, 'black', seg=4)
    # alley poles
    R1 = [pole(57.4, 40, 0), pole(74.6, 74, 0), pole(57.6, 96, 0)]
    for A, B in zip(R1, R1[1:]):
        for k in (0, 2, 5, 7):
            wires.sweep(catenary(A[k], B[k], rnd.uniform(2.0, 3.5)), 0.045, 'black', seg=4)
    # web: street crossings + service drops to facades
    drops = [
        (P[1][2], (-58, -22, 24)), (P[2][1], (-30, -22, 22)), (P[2][5], (-24, 22, 25)), (P[3][0], (26, -22, 26)),
        (P[3][6], (40, 22, 13)), (P[4][2], (66, -22, 24)), (P[4][4], (56, 30, 14)), (P[0][6], (-90, 22, 14)),
        (P[3][3], (Q[3][2])), (P[2][2], (Q[2][1])), (P[4][1], (Q[3][6])), (P[1][5], (-70, 22, 15)),
        (Q[2][3], (20, -40, 25)), (Q[4][5], (20, 72, 30)), (Q[3][2], (-20, 34, 25)), (Q[1][1], (-20, -50, 18)),
        (R1[0][3], (56, 44, 20)), (R1[0][4], (76, 48, 22)), (R1[1][1], (56, 70, 27)), (R1[1][6], (76, 80, 28)),
        (R1[2][2], (76, 92, 30)), (P[4][7], R1[0][0]), (Q[0][2], (20, -90, 20)), (P[5][3], (100, 22, 14)),
    ]
    for a, b in drops:
        a, b = Vector(a), Vector(b)
        sag = (a - b).length * rnd.uniform(0.06, 0.11)
        wires.sweep(catenary(a, b, sag, n=14), 0.04, 'black', seg=4)
    obj('Power_Wires', wires.to_mesh('Power_Wires'), coll)
    # street lights on the south sidewalk + west sidewalk
    for x in (-72, -36, 34, 74):
        ctx.place('StreetLight', coll, (x, -18.6, BASE), 180)
    for y in (-60, 52):
        ctx.place('StreetLight', coll, (-16.5, y, BASE), 90)


# ---------------------------------------------------------------------------------------------- props
def build_props(ctx):
    coll = ctx.coll('Street_Props')
    vcoll = ctx.coll('Vehicles')
    rnd = random.Random(33)
    P = lambda k, x, y, r=0.0, z=BASE, c=coll: ctx.place(k, c, (x, y, z), r)
    # vehicles
    P('Car_Burned', 30.0, 10.0, 184, 0.0, vcoll)
    P('Car_Van', 80.0, 9.8, 177, 0.0, vcoll)
    P('Car_Sedan', -66.0, 10.2, 2, 0.0, vcoll)
    P('Car_Sedan_Blue', 8.2, -52.0, 90, 0.0, vcoll)
    P('Car_Sedan', 84.0, -46.0, 92, BASE, vcoll)
    P('Car_Sedan_Blue', 97.0, -80.0, 268, BASE, vcoll)
    P('Car_Van', -8.0, 62.0, 271, 0.0, vcoll)
    # scorch under the burned car
    sc = MB()
    sc.poly([(30 + 9 * math.cos(a) * (0.8 + 0.2 * math.sin(3 * a)), 10 + 5 * math.sin(a), 0.04)
             for a in [k * 2 * math.pi / 14 for k in range(14)]], 'black', center=(30, 10, -1))
    obj('Scorch_Decal', sc.to_mesh('Scorch_Decal'), vcoll)
    # dumpsters / bins / benches
    P('Dumpster', 52.0, 19.2, 0)
    P('Dumpster', 59.4, 60.0, 90)
    P('Dumpster', 86.0, -18.6, 184)
    P('Dumpster', -60.0, 70.0, 2)
    P('TrashCan', 46.0, 16.4)
    P('TrashCan', 36.2, 16.6)
    P('TrashCan', -26.0, -16.6)
    P('TrashCan', 17.0, -40.0)
    P('Bench', 40.0, 17.6, 180)
    P('Bench', 74.0, 17.6, 180)
    P('Bench', -48.0, -17.2, 0)
    P('Hydrant', 23.5, 16.5)
    P('Hydrant', -16.0, -26.0)
    P('NewsBox', -18.0, 17.0, 180)
    P('NewsBox', -15.8, 17.0, 180)
    P('Barrier', -13.0, -32.0, 90)
    P('Cone', -10.0, -34.0)
    P('Cone', -9.0, -30.5)
    # clutter clusters: (centre, radius, count)
    kinds = ['TrashBag', 'TrashBag', 'TrashBag', 'CardboardBox', 'Crate', 'Tire', 'Rubble', 'Pallet']
    clusters = [((55.5, 21.0), 3.0, 6), ((59.0, 54.0), 2.5, 6), ((60.0, 70.0), 3.0, 4), ((66.0, 88.0), 3.0, 5),
                ((24.0, 17.0), 2.5, 3), ((89.0, -21.0), 3.0, 5), ((-58.0, 68.5), 4.0, 5), ((-30.0, 69.0), 3.0, 4),
                ((-22.5, 50.0), 2.5, 3), ((22.5, -30.0), 2.0, 3), ((96.0, -30.0), 4.0, 4), ((-96.0, 30.0), 3.0, 3)]
    for (cx, cy), r, n in clusters:
        for i in range(n):
            k = rnd.choice(kinds)
            x = cx + rnd.uniform(-r, r)
            y = cy + rnd.uniform(-r * 0.6, r * 0.6)
            z = 0.0 if abs(y) < 14 and abs(x) > 12 or (abs(x) < 12 and abs(y) > 14) and False else BASE
            if abs(y) < 14 or abs(x) < 12:
                z = 0.0
            o = P(k, x, y, rnd.uniform(0, 360), z)
            if k == 'Tire' and rnd.random() < 0.5:
                o.rotation_euler = (math.radians(80), 0, rnd.uniform(0, 6.28))
                o.location.z += 1.1
    # loose paper / litter flakes
    lb = MB()
    for i in range(90):
        if rnd.random() < 0.55:
            x, y = rnd.uniform(-100, 100), rnd.choice([rnd.uniform(14.5, 21.5), rnd.uniform(-21.5, -14.5)])
            z = BASE + 0.02
        else:
            x, y = rnd.uniform(-60, 100), rnd.uniform(-13, 13)
            z = 0.04
        s = rnd.uniform(0.15, 0.32)
        M = T(x, y, z) @ rotz(rnd.uniform(0, 180))
        lb.poly([M @ Vector(p) for p in ((-s, -s * 0.7, 0), (s, -s * 0.7, 0), (s, s * 0.7, 0.05), (-s, s * 0.7, 0))],
                rnd.choice(['paint_white', 'cardboard', 'sign_cream']), center=(x, y, z - 1))
    obj('Litter', lb.to_mesh('Litter'), coll)


# ---------------------------------------------------------------------------------------------- background
def build_background(ctx):
    coll = ctx.coll('Background')
    rnd = random.Random(55)
    mb = MB()
    def blk(xa, ya, xb, yb):
        h = rnd.uniform(26, 70)
        m = rnd.choice(['bg_building', 'bg_brick', 'bg_brick'])
        mb.box((xa, ya, BASE), (xb, yb, h), m, bev=0.0)
        mb.box((xa - 0.6, ya - 0.6, h), (xb + 0.6, yb + 0.6, h + 1.2), 'concrete', bev=0.0)
        if rnd.random() < 0.5:
            cx, cy = (xa + xb) / 2, (ya + yb) / 2
            mb.box((cx - 3, cy - 3, h + 1.2), (cx + 3, cy + 3, h + 6), 'concrete', bev=0.0)
    # ring of blocks beyond the play space, leaving the road corridors open
    for a in range(-200, 200, 24):
        for (ya, yb) in ((116, 150), (-150, -116)):
            if -20 < a + 12 < 20 or -20 < a < 20 or (ya > 0 and 40 < a + 12 and a < 84):
                continue
            blk(a, ya, a + rnd.uniform(16, 22), yb - rnd.uniform(0, 10))
        for (xa, xb) in ((116, 150), (-150, -116)):
            if -22 < a + 12 < 22 or -22 < a < 22:
                continue
            blk(xa, a, xb - rnd.uniform(0, 10), a + rnd.uniform(16, 22))
    # skyline further out
    for i in range(60):
        ang = rnd.uniform(0, 2 * math.pi)
        r = rnd.uniform(230, 380)
        x, y = r * math.cos(ang), r * math.sin(ang)
        w = rnd.uniform(18, 40)
        h = rnd.uniform(40, 120)
        mb.box((x - w / 2, y - w / 2, 0), (x + w / 2, y + w / 2, h), 'bg_building', bev=0.0)
    obj('Background_Blocks', mb.to_mesh('Background_Blocks'), coll)


def build_all():
    ctx = Ctx()
    tops = {}
    for spec in BUILDINGS:
        tops[spec['name']] = build_building(ctx, spec)
    build_ground(ctx)
    build_utilities(ctx, tops)
    build_props(ctx)
    build_background(ctx)
    log('placed instances', ctx.count)
    return ctx
