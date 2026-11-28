"""window_glass: 6 x 4 framed window (frame fills a 1-stud wall reveal), four glass states.

  Frame             dark aluminium frame + glazing stops, always present (static collision: 4 member boxes)
  State0_Intact     one clear pane
  State1_Cracked    radial spider-web: the pane cut into sectors x rings around a seeded impact point, tiny gaps,
                    a frosted crush zone in the centre. Still blocks.
  State2_Shattered  jagged teeth left along the frame edges; the opening is clear (no pane collision)
  State3_Empty      no glass at all (no mesh); reached by clearing the remnants
Debris_01..10 are glass shards (origin at their centroid) thrown when the pane shatters.
Origin: bottom-centre of the frame (the sill underside); mount it on the wall opening's sill.
"""
import math
import random

from mathutils import Vector

import dk_lib as L

ID = 'window_glass'
W, H = 6.0, 4.0
PX0, PX1, PZ0, PZ1 = -2.7, 2.7, 0.35, 3.7       # visible glass
GT = 0.04                                         # half glass thickness
DURABILITY = [40, 25, 0, -15]                     # Empty after a further 15 damage (melee / shots clear the teeth)


def frame(coll):
    mb = L.MB()
    mb.box((-W / 2, -0.5, 0.0), (W / 2, 0.5, 0.35), 'M_FrameAlu', bev=0.04)                    # sill
    mb.box((-W / 2 - 0.05, -0.58, 0.18), (W / 2 + 0.05, -0.5, 0.35), 'M_FrameAlu', bev=0.02)  # drip lip
    mb.box((-W / 2, -0.3, 3.7), (W / 2, 0.3, 4.0), 'M_FrameAlu', bev=0.04)                    # head
    for x0, x1 in ((-W / 2, -2.7), (2.7, W / 2)):
        mb.box((x0, -0.3, 0.35), (x1, 0.3, 3.7), 'M_FrameAlu', bev=0.04)                      # jambs
    for y0, y1 in ((-0.13, -GT - 0.005), (GT + 0.005, 0.13)):                                 # glazing stops
        mb.box((PX0, y0, PZ0), (PX1, y1, PZ0 + 0.07), 'M_MetalDark')
        mb.box((PX0, y0, PZ1 - 0.07), (PX1, y1, PZ1), 'M_MetalDark')
        mb.box((PX0, y0, PZ0 + 0.07), (PX0 + 0.07, y1, PZ1 - 0.07), 'M_MetalDark')
        mb.box((PX1 - 0.07, y0, PZ0 + 0.07), (PX1, y1, PZ1 - 0.07), 'M_MetalDark')
    return mb.to_object('Frame', coll)


def frame_boxes():
    return [L.box_mm((-W / 2, -0.5, 0.0), (W / 2, 0.5, 0.35)), L.box_mm((-W / 2, -0.3, 3.7), (W / 2, 0.3, 4.0)),
            L.box_mm((-W / 2, -0.3, 0.35), (-2.7, 0.3, 3.7)), L.box_mm((2.7, -0.3, 0.35), (W / 2, 0.3, 3.7))]


def clip_rect(poly):
    tags = [0] * len(poly)
    for n, c in (((1, 0), PX1), ((-1, 0), -PX0), ((0, 1), PZ1), ((0, -1), -PZ0)):
        poly, tags = L.clip_poly(poly, tags, n, c, 0)
        if len(poly) < 3:
            return []
    return poly


def shard_prism(mb, poly, mat, y=0.0):
    mb.prism_y(poly, y - GT, y + GT, mat)


def cracked(coll, rnd):
    px, pz = 0.7, 2.25
    rays = sorted(rnd.uniform(0, 2 * math.pi) for _ in range(15))
    rings = [0.0, 0.32, 0.85, 1.7, 9.0]
    mb = L.MB()
    for k in range(len(rays)):
        a0, a1 = rays[k], rays[(k + 1) % len(rays)] + (2 * math.pi if k == len(rays) - 1 else 0)
        for m in range(len(rings) - 1):
            r0, r1 = rings[m], rings[m + 1]
            j0, j1 = rnd.uniform(0.9, 1.1), rnd.uniform(0.9, 1.1)
            if r0 == 0.0:
                poly = [(px, pz), (px + r1 * j1 * math.cos(a0), pz + r1 * j1 * math.sin(a0)),
                        (px + r1 * j0 * math.cos(a1), pz + r1 * j0 * math.sin(a1))]
            else:
                poly = [(px + r0 * math.cos(a0), pz + r0 * math.sin(a0)), (px + r1 * j1 * math.cos(a0), pz + r1 * j1 * math.sin(a0)),
                        (px + r1 * j0 * math.cos(a1), pz + r1 * j0 * math.sin(a1)), (px + r0 * math.cos(a1), pz + r0 * math.sin(a1))]
            if L.poly_area(poly) < 0:
                poly.reverse()
            poly = clip_rect(poly)
            if len(poly) < 3 or abs(L.poly_area(poly)) < 1e-3:
                continue
            poly = L.inset_poly(poly, 0.012 if m else 0.006)
            shard_prism(mb, poly, 'M_GlassCracked' if m < 2 else 'M_Glass', y=rnd.uniform(-0.006, 0.006))
    return mb.to_object('State1_Cracked', coll)


def shattered(coll, rnd):
    mb = L.MB()
    edges = [((PX0, PZ0), (PX1, PZ0), (0, 1)), ((PX1, PZ0), (PX1, PZ1), (-1, 0)),
             ((PX1, PZ1), (PX0, PZ1), (0, -1)), ((PX0, PZ1), (PX0, PZ0), (1, 0))]
    n = 0
    for (ax, az), (bx, bz), (nx, nz) in edges:
        Ln = math.hypot(bx - ax, bz - az)
        t = 0.0
        while t < Ln - 0.1:
            w = rnd.uniform(0.25, 0.7)
            t1 = min(Ln, t + w)
            ux, uz = (bx - ax) / Ln, (bz - az) / Ln
            p0 = (ax + ux * t, az + uz * t)
            p1 = (ax + ux * t1, az + uz * t1)
            near_corner = t < 0.8 or t1 > Ln - 0.8
            h = rnd.uniform(0.15, 0.55) * (1.8 if near_corner else 1.0)
            if rnd.random() < 0.18:
                t = t1
                continue
            tip_t = rnd.uniform(0.25, 0.75)
            tip = (p0[0] + (p1[0] - p0[0]) * tip_t + nx * h, p0[1] + (p1[1] - p0[1]) * tip_t + nz * h)
            poly = [p0, p1, tip]
            if L.poly_area(poly) < 0:
                poly.reverse()
            shard_prism(mb, poly, 'M_Glass', y=rnd.uniform(-0.01, 0.01))
            n += 1
            t = t1
    return mb.to_object('State2_Shattered', coll), n


def build(coll):
    rnd = random.Random(606)
    fr = frame(coll)
    mb = L.MB()
    mb.box((PX0 - 0.05, -GT, PZ0 - 0.05), (PX1 + 0.05, GT, PZ1 + 0.05), 'M_Glass')
    s0 = mb.to_object('State0_Intact', coll)
    s1 = cracked(coll, rnd)
    s2, teeth = shattered(coll, rnd)
    debris = []
    for k in range(10):
        cx, cz = rnd.uniform(PX0 + 0.6, PX1 - 0.6), rnd.uniform(PZ0 + 0.5, PZ1 - 0.5)
        s = rnd.uniform(0.25, 0.6)
        a = rnd.uniform(0, 2 * math.pi)
        poly = [(cx + s * math.cos(a + d) * rnd.uniform(0.6, 1.0), cz + s * math.sin(a + d) * rnd.uniform(0.6, 1.0))
                for d in (0.0, 2.2, 4.1)]
        if L.poly_area(poly) < 0:
            poly.reverse()
        mb = L.MB()
        shard_prism(mb, poly, 'M_Glass')
        ccx, ccz = L.poly_centroid(poly)
        debris.append(mb.to_object(f'Debris_{k + 1:02d}', coll, pivot=(ccx, 0.0, ccz)))
    pane = [L.box_mm((PX0, -0.1, PZ0), (PX1, 0.1, PZ1))]
    states = [
        dict(name='State0_Intact', part='State0_Intact', durability=DURABILITY[0], collision=pane, traversable=False),
        dict(name='State1_Cracked', part='State1_Cracked', durability=DURABILITY[1], collision=pane, traversable=False,
             effects=dict(crack=True)),
        dict(name='State2_Shattered', part='State2_Shattered', durability=DURABILITY[2], collision=[],
             traversable=True, effects=dict(shatter=True, debris=True)),
        dict(name='State3_Empty', part=None, durability=DURABILITY[3], collision=[], traversable=True),
    ]
    rig = dict(id=ID, displayName='Glass window 6x4', kind='window', materialCategory='glass',
               origin='bottom-centre of the frame (sill underside); place on the wall opening sill',
               size=[W, 1.0, H], mountSill=3.0, maxDurability=DURABILITY[0], minDurability=DURABILITY[3],
               fullDestructionAllowed=True, structural=False, resetState='State0_Intact',
               staticParts=['Frame'], staticCollision=frame_boxes(), states=states,
               debris=[dict(part=o.name, offset=L.r3(o.location), spawnOnState='State2_Shattered', volume=0.02,
                            lifetime=4.0) for o in debris],
               opening=dict(min=[PX0, PZ0], max=[PX1, PZ1]),
               sockets=dict(Center=[0.0, 0.0, (PZ0 + PZ1) / 2]),
               notes=f'Shattered state keeps {teeth} jagged teeth on the frame (cosmetic, no collision). '
                     'State3_Empty has no mesh: hide all glass parts.')
    return [fr, s0, s1, s2] + debris, rig


def render(scene, coll, objs, rig, out):
    import bpy
    fr = next(o for o in objs if o.name == 'Frame')
    states = [o for o in objs if o.name.startswith('State')]
    for o in objs:
        if o.name.startswith('Debris'):
            o.hide_render = True
    copies = []
    xs = [-10.5, -3.5, 3.5, 10.5]
    for k, x in enumerate(xs):
        c = fr.copy()
        c.location = (x, 0, 3.0)
        coll.objects.link(c)
        copies.append(c)
        if k < len(states):
            states[k].location = (x, 0, 3.0)
    fr.hide_render = True
    # a backdrop wall strip so the glass reads
    mb = L.MB()
    mb.box((-15, 6, 0), (15, 7, 10), 'M_WallPaint')
    back = mb.to_object('_Back', coll)
    L.studio(scene)
    L.camera(scene, (-4.0, -24.0, 7.0), (0.0, 0.0, 4.8), lens=40)
    L.render(scene, f'{out}/renders/{ID}_states.png')
    for c in copies + [back]:
        bpy.data.objects.remove(c)
    fr.hide_render = False
    for o in states:
        o.location = (0, 0, 0)
