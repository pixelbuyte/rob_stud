"""wall_concrete: 8 wide x 11 tall x 1 thick board-formed concrete over a CMU core, four states.

Fracture: a seeded 2D Voronoi of the wall face (exact convex cells, clipped to the 8 x 11 rectangle), extruded
through the thickness. Every state is built from the SAME cells, so all states share the outline, origin and UVs:
  State0_Intact     one bevelled slab
  State1_Damaged    cells intact except a few front/back chips (CMU core shows), bullet pocks, hairline cracks
  State2_Fractured  a diagonal band: front skin cracked loose (gaps) or gone (exposed blocks), pocks, rubble.
                    Still blocks: the core is complete.
  State3_Breached   every cell touching the 4.9 x 7.4 clear rectangle is gone; ragged edge, rebar stubs,
                    rubble both sides. Collision boxes trace the hole column by column.
Adjacent cells never emit the shared side faces they cover, so each state is closed with no interior faces.
"""
import math
import random

from mathutils import Vector

import dk_lib as L

ID = 'wall_concrete'
W, H, T = 8.0, 11.0, 1.0
Y0, Y1 = -0.5, 0.5
SKIN = 0.2                       # front skin depth over the core in the cracked band
CLEAR = (-2.45, 0.0, 2.45, 7.4)  # must be completely open in the breached state (x0, z0, x1, z1)
NEED = (-2.25, 0.0, 2.25, 7.0)   # brief: traversable hole >= 4.5 x 7
DURABILITY = [600, 450, 240, 0]  # state k is active while durability <= DURABILITY[k]


# ------------------------------------------------------------------------------------------------ fracture
def make_cells(seed):
    """Sites in pairs straddling the clear-rectangle outline (inside / outside, jittered) so the breach edge is
    ragged but hugs the rectangle; a column of sites in each pillar and a few above keep the hole off the edges."""
    rnd = random.Random(seed)
    x0, z0, x1, z1 = CLEAR
    sites = []

    def pair(px, pz, nx, nz):
        tx, tz = -nz, nx
        j = rnd.uniform(-0.2, 0.2)
        di, do = rnd.uniform(0.3, 0.7), rnd.uniform(0.35, 0.85)
        sites.append((px - nx * di + tx * j, pz - nz * di + tz * j))
        sites.append((px + nx * do + tx * j * 0.5, pz + nz * do + tz * j * 0.5))
    z = 0.45
    while z < z1 - 0.2:
        pair(x0, z, -1, 0)
        pair(x1, z + rnd.uniform(-0.2, 0.2), 1, 0)
        z += rnd.uniform(0.8, 1.05)
    x = x0 + 0.45
    while x < x1 - 0.2:
        pair(x, z1, 0, 1)
        x += rnd.uniform(0.8, 1.05)
    for _ in range(4):
        sites.append((rnd.uniform(x0 + 1.0, x1 - 1.0), rnd.uniform(1.2, z1 - 1.2)))
    for sx in (-1, 1):
        z = rnd.uniform(0.4, 1.0)
        while z < H - 0.3:
            sites.append((sx * rnd.uniform(3.35, 3.7), z))
            z += rnd.uniform(1.3, 1.9)
    for _ in range(6):
        sites.append((rnd.uniform(-3.0, 3.0), rnd.uniform(z1 + 1.6, H - 0.3)))
    return L.voronoi_rect(-W / 2, 0.0, W / 2, H, sites)


def _inside(pt, rect, pad=0.0):
    return rect[0] - pad <= pt[0] <= rect[2] + pad and rect[1] - pad <= pt[1] <= rect[3] + pad


def pick_layout(base_seed=4242):
    """Deterministic search for a seed whose breach stays inside the wall (pillars + lintel survive)."""
    for s in range(base_seed, base_seed + 400):
        cells = make_cells(s)
        gone = {c['index'] for c in cells if _inside(c['site'], CLEAR, 0.02) or L.poly_hits_rect(c['poly'], *CLEAR)}
        xs = [p[0] for c in cells if c['index'] in gone for p in c['poly']]
        zs = [p[1] for c in cells if c['index'] in gone for p in c['poly']]
        if min(xs) >= -W / 2 + 0.45 and max(xs) <= W / 2 - 0.45 and max(zs) <= H - 1.4 and 12 <= len(gone) <= 40:
            return s, cells, gone
    raise RuntimeError('no breach layout found')


# ------------------------------------------------------------------------------------------------ state geometry
def _interval(kind):
    """Solid y-interval touching the cell's outline (what a neighbour's side face is hidden by)."""
    k = kind['k']
    if k == 'gone':
        return None
    if k == 'crack':
        return (Y0 + SKIN, Y1 - kind.get('db', 0.0))
    return (Y0 + kind.get('df', 0.0), Y1 - kind.get('db', 0.0))


def _subtract(a, b):
    if b is None or b[1] <= a[0] + 1e-6 or b[0] >= a[1] - 1e-6:
        return [a]
    out = []
    if b[0] > a[0] + 1e-6:
        out.append((a[0], b[0]))
    if b[1] < a[1] - 1e-6:
        out.append((b[1], a[1]))
    return out


def build_cells(mb, cells, kinds):
    by = {c['index']: c for c in cells}
    for c in cells:
        kd = kinds[c['index']]
        if kd['k'] == 'gone':
            continue
        P = c['poly']
        n = len(P)
        cx, cz = L.poly_centroid(P)
        iv = _interval(kd)
        if kd['k'] == 'crack':
            # loose front skin: inset prism (all sides visible), its hidden back face skipped
            mb.prism_y(L.inset_poly(P, kd.get('gap', 0.05)), Y0 + kd.get('sag', 0.0), Y0 + SKIN, 'M_Concrete',
                       mat_side='M_ConcreteCore', caps=(True, False))
        front_mat = 'M_Concrete' if iv[0] <= Y0 + 1e-6 else 'M_ConcreteCore'
        back_mat = 'M_Concrete' if iv[1] >= Y1 - 1e-6 else 'M_ConcreteCore'
        F = Vector((0, -1, 0))
        mb.face_out([(x, iv[0], z) for x, z in P], front_mat, F)
        mb.face_out([(x, iv[1], z) for x, z in P], back_mat, -F)
        for i in range(n):
            j = (i + 1) % n
            (ax, az), (bx, bz) = P[i], P[j]
            nb = c['tags'][i]
            if nb == -1:
                parts, mat = [iv], 'M_Concrete'
            else:
                parts, mat = _subtract(iv, _interval(kinds[nb])), 'M_ConcreteCore'
            out = ((ax + bx) / 2 - cx, 0, (az + bz) / 2 - cz)
            for ya, yb in parts:
                mb.face_out([(ax, ya, az), (bx, ya, bz), (bx, yb, bz), (ax, yb, az)], mat, out)


def pocks(mb, rnd, n, cells, kinds, side=-1, zone=None):
    """Bullet pocks: dark crater core + pale chipped jagged ring, a hair in front of an intact skin."""
    placed = 0
    tries = 0
    while placed < n and tries < 400:
        tries += 1
        if zone:
            x, z = rnd.uniform(zone[0], zone[2]), rnd.uniform(zone[1], zone[3])
        else:
            x, z = rnd.uniform(-3.6, 3.6), rnd.uniform(0.8, 10.2)
        host = next((c for c in cells if L.point_in_poly((x, z), c['poly'])), None)
        if host is None:
            continue
        kd = kinds[host['index']]
        if kd['k'] == 'gone' or (side < 0 and (kd.get('df', 0) > 0 or kd['k'] == 'crack')) or \
                (side > 0 and kd.get('db', 0) > 0):
            continue
        poly = host['poly'] if kd['k'] != 'crack' else L.inset_poly(host['poly'], kd.get('gap', 0.05))
        r = rnd.uniform(0.08, 0.14)
        if not all(L.point_in_poly((x + r * 2.6 * math.cos(a), z + r * 2.6 * math.sin(a)), poly)
                   for a in (0, 1.6, 3.2, 4.7)):
            continue
        y = (Y0 - 0.012) if side < 0 else (Y1 + 0.012)
        nrm = (0, side, 0)
        k = 7
        inner = [(x + r * math.cos(2 * math.pi * i / k), y, z + r * math.sin(2 * math.pi * i / k)) for i in range(k)]
        outer = [(x + r * rnd.uniform(1.8, 2.7) * math.cos(2 * math.pi * i / k), y + 0.002 * side,
                  z + r * rnd.uniform(1.8, 2.7) * math.sin(2 * math.pi * i / k)) for i in range(k)]
        mb.face_out(inner, 'M_Pock', nrm)
        for i in range(k):
            j = (i + 1) % k
            mb.face_out([inner[i], inner[j], outer[j], outer[i]], 'M_Chip', nrm)
        placed += 1


def hairlines(mb, rnd, cells, kinds, count):
    """Thin dark crack strips along shared Voronoi edges between intact cells (front face)."""
    edges = []
    for c in cells:
        if kinds[c['index']]['k'] != 'full':
            continue
        P = c['poly']
        for i, nb in enumerate(c['tags']):
            if nb > c['index'] and kinds[nb]['k'] == 'full':
                edges.append((P[i], P[(i + 1) % len(P)]))
    rnd.shuffle(edges)
    for (ax, az), (bx, bz) in edges[:count]:
        dx, dz = bx - ax, bz - az
        Ln = math.hypot(dx, dz)
        if Ln < 0.3:
            continue
        nx, nz = -dz / Ln * 0.02, dx / Ln * 0.02
        y = Y0 - 0.01
        mb.face_out([(ax - nx, y, az - nz), (bx - nx, y, bz - nz), (bx + nx, y, bz + nz), (ax + nx, y, az + nz)],
                    'M_Pock', (0, -1, 0))


def rubble(mb, rnd, n, x0, x1, ys, scale=1.0):
    for i in range(n):
        cx, cy = rnd.uniform(x0, x1), rnd.uniform(*ys)
        r = rnd.uniform(0.18, 0.5) * scale
        pts = [(cx + rnd.uniform(-r, r), cy + rnd.uniform(-r, r), rnd.uniform(0.0, r * 1.3)) for _ in range(8)]
        pts.append((cx, cy, 0.0))
        mb.hull(pts, 'M_Concrete' if i % 3 else 'M_ConcreteCore')


def rebar(mb, rnd, cells, gone):
    """Bar grid in the core plane; where a bar crosses the hole, leave bent stubs at both edges."""
    holes = [c['poly'] for c in cells if c['index'] in gone]

    def in_hole(x, z):
        return any(L.point_in_poly((x, z), p) for p in holes)

    def stubs(line):
        pts = list(line)
        inside = [in_hole(x, z) for x, z in pts]
        out = []
        for k in range(1, len(pts)):
            if inside[k] != inside[k - 1]:
                edge = pts[k - 1] if not inside[k - 1] else pts[k]
                into = pts[k] if inside[k] else pts[k - 1]
                out.append((edge, into))
        return out
    n = 0
    for z in (1.3, 2.7, 4.1, 5.5, 6.9, 8.3):
        line = [(-W / 2 + 0.05 * i, z) for i in range(int(W / 0.05) + 1)]
        for (ex, ez), (ix, iz) in stubs(line):
            d = 1 if ix > ex else -1
            Ln = rnd.uniform(0.25, 0.55)
            sag = rnd.uniform(0.05, 0.25)
            mb.sweep([(ex - d * 0.15, 0.0, ez), (ex + d * Ln * 0.5, rnd.uniform(-0.1, 0.1), ez - sag * 0.3),
                      (ex + d * Ln, rnd.uniform(-0.25, 0.25), ez - sag)], 0.055, 'M_Rebar', seg=5)
            n += 1
    for x in (-3.0, -1.8, -0.6, 0.6, 1.8, 3.0):
        line = [(x, 0.05 * i) for i in range(int(H / 0.05) + 1)]
        for (ex, ez), (ix, iz) in stubs(line):
            if iz > ez:      # bottom edge of the hole is the floor
                continue
            Ln = rnd.uniform(0.3, 0.6)
            mb.sweep([(ex, 0.0, ez + 0.15), (ex + rnd.uniform(-0.1, 0.1), rnd.uniform(-0.12, 0.12), ez - Ln * 0.5),
                      (ex + rnd.uniform(-0.25, 0.25), rnd.uniform(-0.3, 0.3), ez - Ln)], 0.055, 'M_Rebar', seg=5)
            n += 1
    return n


# ------------------------------------------------------------------------------------------------ collision
def breach_boxes(cells, kinds, res=0.25):
    """Raster the remaining cells; one column of boxes per 0.5-wide strip, merged across equal neighbours."""
    solid = [c['poly'] for c in cells if kinds[c['index']]['k'] != 'gone']
    nx, nz = int(W / res), int(H / res)
    occ = [[False] * nz for _ in range(nx)]
    for i in range(nx):
        for k in range(nz):
            x = -W / 2 + (i + 0.5) * res
            z = (k + 0.5) * res
            occ[i][k] = any(L.point_in_poly((x, z), p) for p in solid)
    cols = []
    step = 2
    for i0 in range(0, nx, step):
        runs = []
        k = 0
        while k < nz:
            if all(occ[i][k] for i in range(i0, min(nx, i0 + step))) or \
                    sum(occ[i][k] for i in range(i0, min(nx, i0 + step))) * 2 > step:
                k0 = k
                while k < nz and sum(occ[i][k] for i in range(i0, min(nx, i0 + step))) * 2 > step:
                    k += 1
                runs.append((k0 * res, k * res))
            else:
                k += 1
        cols.append((i0, runs))
    boxes = []
    j = 0
    while j < len(cols):
        i0, runs = cols[j]
        j2 = j
        while j2 + 1 < len(cols) and cols[j2 + 1][1] == runs:
            j2 += 1
        x0 = -W / 2 + i0 * res
        x1 = -W / 2 + min(nx, cols[j2][0] + step) * res
        for z0, z1 in runs:
            boxes.append(L.box_mm((x0, Y0, z0), (x1, Y1, z1)))
        j = j2 + 1
    return boxes


def boxes_block(boxes, rect):
    x0, z0, x1, z1 = rect
    for b in boxes:
        c, s = b['center'], b['size']
        if c[0] - s[0] / 2 < x1 - 1e-6 and c[0] + s[0] / 2 > x0 + 1e-6 and c[2] - s[2] / 2 < z1 - 1e-6 and \
                c[2] + s[2] / 2 > z0 + 1e-6:
            return True
    return False


# ------------------------------------------------------------------------------------------------ build
def build(coll):
    seed, cells, gone = pick_layout()
    rnd = random.Random(seed)
    L.log('wall seed', seed, 'cells', len(cells), 'breach cells', len(gone))
    area = {c['index']: abs(L.poly_area(c['poly'])) for c in cells}
    boundary = {c['index'] for c in cells if -1 in c['tags']}
    objs = []

    # State0: one slab
    mb = L.MB()
    mb.box((-W / 2, Y0, 0), (W / 2, Y1, H), 'M_Concrete', bev=0.04)
    s0 = mb.to_object('State0_Intact', coll)

    # State1: chips + pocks + hairlines
    kinds = {c['index']: dict(k='full') for c in cells}
    inner = [c for c in cells if c['index'] not in boundary and area[c['index']] < 2.6]
    rnd.shuffle(inner)
    for c in inner[:4]:
        kinds[c['index']] = dict(k='chip', df=rnd.uniform(0.14, 0.26))
    for c in inner[4:6]:
        kinds[c['index']] = dict(k='chip', db=rnd.uniform(0.12, 0.2))
    mb = L.MB()
    build_cells(mb, cells, kinds)
    pocks(mb, rnd, 11, cells, kinds, -1)
    pocks(mb, rnd, 4, cells, kinds, +1)
    hairlines(mb, rnd, cells, kinds, 7)
    s1 = mb.to_object('State1_Damaged', coll)

    # State2: diagonal band (top right -> bottom left, like the reference) cracked loose / spalled to the blocks
    kinds = {c['index']: dict(k='full') for c in cells}
    band = []
    for c in cells:
        cx, cz = L.poly_centroid(c['poly'])
        d = abs(0.8 * cx - 0.6 * (cz - 5.2))        # distance to the line through (0, 5.2), slope ~53 deg
        if d < 1.5:
            band.append(c)
    chips_debris = []
    for c in band:
        if rnd.random() < 0.45 and c['index'] not in boundary:
            kinds[c['index']] = dict(k='chip', df=SKIN + rnd.uniform(0.0, 0.12))
            chips_debris.append(c)
        else:
            kinds[c['index']] = dict(k='crack', gap=rnd.uniform(0.035, 0.07), sag=rnd.uniform(-0.04, 0.0))
    for c in cells:
        if kinds[c['index']]['k'] == 'full' and rnd.random() < 0.25:
            kinds[c['index']] = dict(k='crack', gap=0.03)
    mb = L.MB()
    build_cells(mb, cells, kinds)
    pocks(mb, rnd, 14, cells, kinds, -1)
    pocks(mb, rnd, 5, cells, kinds, +1)
    rubble(mb, rnd, 9, -2.8, 1.6, (-2.0, -0.7))
    s2 = mb.to_object('State2_Fractured', coll)

    # State3: breach
    kinds = {c['index']: dict(k='full') for c in cells}
    ring = set()
    for c in cells:
        if c['index'] in gone:
            kinds[c['index']] = dict(k='gone')
            continue
        if any(nb in gone for nb in c['tags'] if nb >= 0):
            ring.add(c['index'])
    for i in ring:
        r = rnd.random()
        if r < 0.45:
            kinds[i] = dict(k='chip', df=rnd.uniform(0.15, 0.3), db=rnd.uniform(0.0, 0.2))
        elif r < 0.8:
            kinds[i] = dict(k='crack', gap=rnd.uniform(0.04, 0.08), db=rnd.uniform(0.0, 0.15))
    for c in cells:
        if kinds[c['index']]['k'] == 'full' and rnd.random() < 0.3:
            kinds[c['index']] = dict(k='crack', gap=0.03)
    mb = L.MB()
    build_cells(mb, cells, kinds)
    nbar = rebar(mb, rnd, cells, gone)
    pocks(mb, rnd, 10, cells, kinds, -1)
    pocks(mb, rnd, 5, cells, kinds, +1)
    rubble(mb, rnd, 8, -3.6, -2.3, (-1.8, -0.6))
    rubble(mb, rnd, 6, 2.3, 3.6, (-1.8, -0.6))
    rubble(mb, rnd, 6, -3.4, 3.4, (0.7, 1.8), 0.8)
    s3 = mb.to_object('State3_Breached', coll)
    breach_kinds = kinds
    objs += [s0, s1, s2, s3]

    # debris: the largest breach cells + the spalled skin plates of the fractured band
    debris = []
    big = sorted(gone, key=lambda i: -area[i])[:10]
    by = {c['index']: c for c in cells}
    for n, i in enumerate(big, 1):
        P = L.inset_poly(by[i]['poly'], 0.04)
        cx, cz = L.poly_centroid(P)
        mb = L.MB()
        jit = random.Random(seed * 31 + i)
        Pf = [(x + jit.uniform(-0.05, 0.05), z + jit.uniform(-0.05, 0.05)) for x, z in P]
        mb.prism_y(Pf, Y0 + jit.uniform(0, 0.08), Y1 - jit.uniform(0, 0.08), 'M_Concrete', mat_side='M_ConcreteCore')
        o = mb.to_object(f'Debris_{n:02d}', coll, pivot=(cx, 0.0, cz))
        debris.append((o, 'State3_Breached', abs(L.poly_area(P)) * T))
    for c in chips_debris[:3]:
        n = len(debris) + 1
        P = L.inset_poly(c['poly'], 0.06)
        cx, cz = L.poly_centroid(P)
        mb = L.MB()
        mb.prism_y(P, Y0, Y0 + SKIN, 'M_Concrete', mat_side='M_ConcreteCore')
        o = mb.to_object(f'Debris_{n:02d}', coll, pivot=(cx, Y0 + SKIN / 2, cz))
        debris.append((o, 'State2_Fractured', abs(L.poly_area(P)) * SKIN))
    objs += [d[0] for d in debris]

    full = [L.box_mm((-W / 2, Y0, 0), (W / 2, Y1, H))]
    bboxes = breach_boxes(cells, breach_kinds)
    if boxes_block(bboxes, NEED):
        raise RuntimeError('breach collision blocks the 4.5 x 7 opening')
    opening = _opening(cells, gone)
    states = [
        dict(name='State0_Intact', part='State0_Intact', durability=DURABILITY[0], collision=full, traversable=False),
        dict(name='State1_Damaged', part='State1_Damaged', durability=DURABILITY[1], collision=full, traversable=False,
             effects=dict(dust=True, chips=True)),
        dict(name='State2_Fractured', part='State2_Fractured', durability=DURABILITY[2], collision=full,
             traversable=False, effects=dict(dust=True, chips=True, debris=True)),
        dict(name='State3_Breached', part='State3_Breached', durability=DURABILITY[3], collision=bboxes,
             traversable=True, opening=opening, effects=dict(dust=True, debris=True, bigDust=True)),
    ]
    rig = dict(id=ID, displayName='Concrete wall section', kind='wall', materialCategory='concrete',
               origin='bottom-centre on the floor; wall face at y = -0.5 (front, -Y) .. +0.5',
               size=[W, T, H], maxDurability=DURABILITY[0], fullDestructionAllowed=True, structural=False,
               resetState='State0_Intact', fractureSeed=seed, states=states,
               debris=[dict(part=o.name, offset=L.r3(o.location), spawnOnState=s, volume=round(v, 3),
                            lifetime=8.0) for o, s, v in debris],
               sockets=dict(Center=[0.0, 0.0, H / 2]),
               notes=f'Voronoi cells {len(cells)}, breach cells {len(gone)}, rebar stubs {nbar}. State3 clear '
                     f'rectangle x {CLEAR[0]}..{CLEAR[2]}, z 0..{CLEAR[3]} has no collision.')
    return objs, rig


def _opening(cells, gone):
    xs = [p[0] for c in cells if c['index'] in gone for p in c['poly']]
    zs = [p[1] for c in cells if c['index'] in gone for p in c['poly']]
    return dict(clearMin=[CLEAR[0], 0.0], clearMax=[CLEAR[2], CLEAR[3]],
                raggedMin=[round(min(xs), 3), round(min(zs), 3)], raggedMax=[round(max(xs), 3), round(max(zs), 3)])


def render(scene, coll, objs, rig, out):
    """States in a row (left to right), then the breach with an R15 proxy in the hole and the collision boxes."""
    import bpy
    states = [o for o in objs if o.name.startswith('State')]
    debris = [o for o in objs if o.name.startswith('Debris')]
    for o in debris:
        o.hide_render = True
    for k, o in enumerate(states):
        o.location.x += (k - 1.5) * 10.0
    L.studio(scene)
    L.camera(scene, (-6.0, -36.0, 9.0), (0.0, 0.0, 5.0), lens=35)
    L.render(scene, f'{out}/renders/{ID}_states.png')
    for k, o in enumerate(states):
        o.location.x -= (k - 1.5) * 10.0
        o.hide_render = o.name != 'State3_Breached'
    fig = L.r15_proxy(coll, (0.6, 0.6, 0.0), math.radians(-20))
    viz = L.collision_viz(coll, rig['states'][3]['collision'], '_ColViz')
    L.camera(scene, (-9.0, -15.0, 6.5), (0.0, 0.0, 4.2), lens=32)
    L.render(scene, f'{out}/renders/{ID}_breach_traversal.png')
    for o in (fig, viz):
        bpy.data.objects.remove(o)
    for o in states:
        o.hide_render = False
