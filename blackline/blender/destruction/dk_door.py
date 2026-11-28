"""door_wood: 4 x 7.5 opening, wooden frame + panelled leaf hinged on the left jamb (opens toward +Y).

  Frame             jambs, head and casings (static; collision: 3 boxes)
  State0_Intact     leaf: four raised panels each side, lever handles, three brass hinge knuckles
  State1_Damaged    leaf with a chunk torn out by the lock, splinters, bullet holes, split panel
  State2_Broken     only the top of the leaf still hangs from the upper hinge, ragged lower edge;
                    the rest is thrown as Debris_ pieces. No leaf collision: the doorway is open.
Every leaf state has its object origin ON THE HINGE LINE (x = -1.97, y = 0, z = 0), so the Roblox side rotates
the active state about local Z for open / close, and swaps states without moving the pivot.
Origin of the asset: bottom-centre of the doorway on the floor; the frame fills a 1-stud wall.
"""
import math
import random

from mathutils import Vector

import dk_lib as L

ID = 'door_wood'
REFERENCE = 'docs/blackline/reference/env_interaction_test_room.png'
LX0, LX1, LZ0, LZ1 = -1.97, 1.97, 0.05, 7.45
LT = 0.09                     # half leaf thickness
HINGE = (LX0, 0.0, 0.0)
DURABILITY = [220, 120, 0]


def frame(coll):
    mb = L.MB()
    for x0, x1 in ((-2.3, -2.0), (2.0, 2.3)):
        mb.box((x0, -0.5, 0.0), (x1, 0.5, 7.8), 'M_FrameWood', bev=0.03)
    mb.box((-2.3, -0.5, 7.5), (2.3, 0.5, 7.8), 'M_FrameWood', bev=0.03)
    for y0, y1 in ((-0.62, -0.5), (0.5, 0.62)):                      # casings both faces
        mb.box((-2.75, y0, 0.0), (-2.0, y1, 8.25), 'M_FrameWood', bev=0.03)
        mb.box((2.0, y0, 0.0), (2.75, y1, 8.25), 'M_FrameWood', bev=0.03)
        mb.box((-2.75, y0, 7.5), (2.75, y1, 8.25), 'M_FrameWood', bev=0.03)
    mb.box((-2.0, -0.12, 0.0), (-1.98, 0.12, 7.5), 'M_FrameWood')      # stop beads
    mb.box((1.98, -0.12, 0.0), (2.0, 0.12, 7.5), 'M_FrameWood')
    mb.box((-2.0, -0.12, 7.48), (2.0, 0.12, 7.5), 'M_FrameWood')
    return mb.to_object('Frame', coll)


def frame_boxes():
    return [L.box_mm((-2.75, -0.62, 0.0), (-2.0, 0.62, 8.25)), L.box_mm((2.0, -0.62, 0.0), (2.75, 0.62, 8.25)),
            L.box_mm((-2.0, -0.62, 7.5), (2.0, 0.62, 8.25))]


PANELS = [(-1.6, 4.3, -0.15, 7.05), (0.15, 4.3, 1.6, 7.05), (-1.6, 0.45, -0.15, 3.75), (0.15, 0.45, 1.6, 3.75)]


def panel_trim(mb, x0, z0, x1, z1, keep=lambda x, z: True):
    """Raised panel: a moulding ring and a raised field on both faces."""
    for s in (-1, 1):
        y_in, y_out = s * LT, s * (LT + 0.035)
        y_f = s * (LT + 0.02)
        for a, b in (((x0, z0), (x1, z0 + 0.12)), ((x0, z1 - 0.12), (x1, z1)), ((x0, z0 + 0.12), (x0 + 0.12, z1 - 0.12)),
                     ((x1 - 0.12, z0 + 0.12), (x1, z1 - 0.12))):
            if keep((a[0] + b[0]) / 2, (a[1] + b[1]) / 2):
                mb.box((a[0], min(y_in, y_out), a[1]), (b[0], max(y_in, y_out), b[1]), 'M_DoorWood')
        if keep((x0 + x1) / 2, (z0 + z1) / 2):
            mb.box((x0 + 0.25, min(y_in, y_f), z0 + 0.25), (x1 - 0.25, max(y_in, y_f), z1 - 0.25), 'M_DoorWood', bev=0.015)


def hardware(mb, hinge_side=True, handle=True):
    if hinge_side:
        for z in (0.9, 3.75, 6.6):
            mb.cyl((LX0 - 0.04, 0.0, z - 0.3), (LX0 - 0.04, 0.0, z + 0.3), 0.07, 'M_MetalBrass', seg=8)
    if handle:
        for s in (-1, 1):
            y = s * (LT + 0.01)
            mb.cyl((1.55, y, 3.4), (1.55, y + s * 0.06, 3.4), 0.13, 'M_MetalBrass', seg=10)
            mb.cyl((1.55, y + s * 0.06, 3.4), (1.55, y + s * 0.2, 3.4), 0.04, 'M_MetalBrass', seg=6)
            mb.sweep([(1.55, y + s * 0.2, 3.4), (1.3, y + s * 0.22, 3.4), (1.05, y + s * 0.24, 3.38)], 0.04,
                     'M_MetalBrass', seg=6)


def leaf_intact(coll):
    mb = L.MB()
    mb.box((LX0, -LT, LZ0), (LX1, LT, LZ1), 'M_DoorWood', bev=0.02)
    for p in PANELS:
        panel_trim(mb, *p)
    hardware(mb)
    return mb.to_object('State0_Intact', coll, pivot=HINGE)


def holes(mb, rnd, n, region):
    for _ in range(n):
        x, z = rnd.uniform(region[0], region[2]), rnd.uniform(region[1], region[3])
        for s in (-1, 1):
            y = s * (LT + 0.045)
            r = rnd.uniform(0.05, 0.08)
            k = 6
            inner = [(x + r * math.cos(2 * math.pi * i / k), y, z + r * math.sin(2 * math.pi * i / k)) for i in range(k)]
            mb.face_out(inner, 'M_Pock', (0, s, 0))
            for i in range(k):
                a = 2 * math.pi * (i + 0.5) / k
                tip = (x + r * rnd.uniform(2.2, 3.6) * math.cos(a), y + s * 0.002, z + r * rnd.uniform(2.2, 3.6) * math.sin(a))
                mb.face_out([inner[i], inner[(i + 1) % k], tip], 'M_Splinter', (0, s, 0))


def leaf_damaged(coll, rnd):
    """Leaf outline with a torn notch at the lock edge (concave polygon), splinters along the tear."""
    notch = [(LX1, 2.35), (1.05, 2.6), (0.55, 3.1), (0.8, 3.55), (0.35, 4.0), (0.95, 4.45), (LX1, 4.7)]
    outline = [(LX0, LZ0), (LX1, LZ0)] + notch + [(LX1, LZ1), (LX0, LZ1)]
    mb = L.MB()
    mb.prism_y(outline, -LT, LT, 'M_DoorWood', mat_side='M_Splinter')
    def keep(x, z):
        return not (x > 0.2 and 2.3 < z < 4.8)
    for p in PANELS:
        panel_trim(mb, *p, keep=keep)
    hardware(mb, handle=False)
    # splinters sticking out of the tear
    for (ax, az), (bx, bz) in zip(notch, notch[1:]):
        for k in range(3):
            t = rnd.uniform(0.1, 0.9)
            x, z = ax + (bx - ax) * t, az + (bz - az) * t
            Ln = rnd.uniform(0.15, 0.45)
            dx, dz = -(bz - az), (bx - ax)
            dl = math.hypot(dx, dz) or 1
            tip = (x - dx / dl * Ln, rnd.uniform(-LT, LT), z - dz / dl * Ln + rnd.uniform(-0.1, 0.1))
            mb.hull([(x, -0.04, z - 0.05), (x, 0.04, z + 0.05), (x + 0.03, 0.0, z), tip], 'M_Splinter')
    # split down the lower-left panel + bullet holes
    mb.box((-1.0, -LT - 0.04, 0.6), (-0.97, LT + 0.04, 3.6), 'M_Pock')
    holes(mb, rnd, 6, (-1.6, 4.6, 1.6, 7.0))
    return mb.to_object('State1_Damaged', coll, pivot=HINGE)


def leaf_broken(coll, rnd):
    """Top of the leaf left on the upper hinge with a jagged lower edge; the rest becomes debris."""
    jag = [(LX0, 4.6)]
    x = LX0
    while x < LX1 - 0.3:
        x = min(LX1, x + rnd.uniform(0.3, 0.6))
        jag.append((x, rnd.uniform(4.3, 5.3) + (0.6 if x > 1.0 else 0.0)))
    jag[-1] = (LX1, jag[-1][1])
    outline = list(reversed(jag)) + [(LX0, LZ1), (LX1, LZ1)][::-1]
    outline = jag[::-1]
    outline = [(LX1, LZ1), (LX0, LZ1)] + jag
    mb = L.MB()
    mb.prism_y(outline, -LT, LT, 'M_DoorWood', mat_side='M_Splinter')
    for p in PANELS[:2]:
        panel_trim(mb, *p, keep=lambda x, z: z > 5.4)
    mb.cyl((LX0 - 0.04, 0.0, 6.3), (LX0 - 0.04, 0.0, 6.9), 0.07, 'M_MetalBrass', seg=8)
    holes(mb, rnd, 4, (-1.5, 5.4, 1.5, 7.0))
    o = mb.to_object('State2_Broken', coll, pivot=HINGE)
    return o, jag


def debris(coll, rnd, jag):
    out = []
    # lower leaf split into planks/slabs
    cuts = [(LX0, -0.6), (-0.6, 0.7), (0.7, LX1)]
    n = 0
    for (x0, x1) in cuts:
        ztop = min(z for x, z in jag if x0 - 0.3 <= x <= x1 + 0.3)
        for z0, z1 in ((LZ0, 2.2), (2.2, ztop - 0.1)):
            if z1 - z0 < 0.4:
                continue
            n += 1
            mb = L.MB()
            pts = [(x0 + rnd.uniform(0, 0.1), z0 + rnd.uniform(0, 0.15)), (x1 - rnd.uniform(0, 0.1), z0 + rnd.uniform(0, 0.15)),
                   (x1 - rnd.uniform(0, 0.15), z1 - rnd.uniform(0, 0.3)), (x0 + rnd.uniform(0, 0.15), z1 - rnd.uniform(0, 0.3))]
            mb.prism_y(pts, -LT, LT, 'M_DoorWood', mat_side='M_Splinter')
            cx, cz = L.poly_centroid(pts)
            out.append(mb.to_object(f'Debris_{n:02d}', coll, pivot=(cx, 0.0, cz)))
    # the handle with its rose
    n += 1
    mb = L.MB()
    mb.box((1.2, -LT, 3.0), (1.9, LT, 3.8), 'M_DoorWood')
    hardware(mb, hinge_side=False)
    out.append(mb.to_object(f'Debris_{n:02d}', coll, pivot=(1.55, 0.0, 3.4)))
    return out


def build(coll):
    rnd = random.Random(77)
    fr = frame(coll)
    s0 = leaf_intact(coll)
    s1 = leaf_damaged(coll, rnd)
    s2, jag = leaf_broken(coll, rnd)
    deb = debris(coll, rnd, jag)
    leaf = [L.box_mm((LX0, -LT, LZ0), (LX1, LT, LZ1))]
    states = [
        dict(name='State0_Intact', part='State0_Intact', durability=DURABILITY[0], collision=leaf, attach='hinge'),
        dict(name='State1_Damaged', part='State1_Damaged', durability=DURABILITY[1], collision=leaf, attach='hinge',
             effects=dict(splinters=True)),
        dict(name='State2_Broken', part='State2_Broken', durability=DURABILITY[2], collision=[], attach='hinge',
             traversable=True, effects=dict(splinters=True, debris=True)),
    ]
    rig = dict(id=ID, displayName='Wooden door 4x7.5', kind='door', materialCategory='wood',
               origin='bottom-centre of the doorway on the floor; leaf states pivot on the hinge line',
               size=[5.5, 1.24, 8.25], maxDurability=DURABILITY[0], fullDestructionAllowed=True, structural=False,
               resetState='State0_Intact', staticParts=['Frame'], staticCollision=frame_boxes(), states=states,
               hinge=dict(pivot=list(HINGE), axis=[0, 0, 1], openAngle=100, openToward=[0, 1, 0],
                          openSeconds=0.45, closeSeconds=0.4),
               debris=[dict(part=o.name, offset=L.r3(o.location), spawnOnState='State2_Broken', volume=0.3,
                            lifetime=8.0) for o in deb],
               sockets=dict(HingeTop=[LX0, 0.0, 6.6], HingeBottom=[LX0, 0.0, 0.9], Center=[0.0, 0.0, 3.75],
                            HandleFront=[1.55, -0.35, 3.4], HandleBack=[1.55, 0.35, 3.4]),
               notes='Leaf collision boxes are given in the closed pose; rotate them with the leaf about the hinge.')
    return [fr, s0, s1, s2] + deb, rig


def render(scene, coll, objs, rig, out):
    import bpy
    fr = next(o for o in objs if o.name == 'Frame')
    states = [o for o in objs if o.name.startswith('State')]
    for o in objs:
        if o.name.startswith('Debris'):
            o.hide_render = True
    copies = []
    for k, x in enumerate((-7.0, 0.0, 7.0)):
        c = fr.copy()
        c.location = (x, 0, 0)
        coll.objects.link(c)
        copies.append(c)
        states[k].location = (x + L.HINGE_X if False else x + HINGE[0], 0, 0)
    states[0].rotation_euler.z = math.radians(-35)   # show the hinge swing on the intact leaf
    fr.hide_render = True
    L.studio(scene)
    L.camera(scene, (-5.0, -20.0, 6.0), (0.0, 0.0, 3.8), lens=35)
    L.render(scene, f'{out}/renders/{ID}_states.png')
    for c in copies:
        bpy.data.objects.remove(c)
    fr.hide_render = False
    for o in states:
        o.location = HINGE
        o.rotation_euler.z = 0
