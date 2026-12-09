"""Glacial Slam (frost_axe) - jump, two-handed overhead swing, ground slam (the Gravity-Collapse style slam).

30 fps. The axe head's ImpactPoint socket (the slam socket in frost_axe.rig.json) meets the floor at 0.70 s, which is
Powers.glacial_slam.windup, so the server's impact, the ring and both views land on the same beat.
  01 Ready         f0     combat stance, the axe two-handed across the body, head up by the right shoulder
  02 Load          f5     deep squat on the balls of the feet, the axe dropped low in front of the right knee
  03 Takeoff       f8     legs drive, up on the toes, the axe sweeps up in front
  04 Rise          f11    off the floor, the axe passing over the head
  05 Apex          f14    knees tucked, back arched, the axe cocked behind the head (the held tension)
  06 Swing         f18    dropping, the axe coming over the top, chest crunching forward
  07 Land          f19.5  the left foot lands where it left, the right foot lands a long step back (a lunge)
  08 Contact       f21    0.70 s: low lunge, the head bites into the floor 0.87 m ahead, rear heel up
  09 Settle        f27    sink a little further into the slam while the ice ring spreads (follow-through)
  10 Recover       f31-f36 pull the axe out, the rear foot steps back up; f39 the ready stance (end, 1.3 s)
The jump happens under a still HumanoidRootPart (the game does not move the root). Feet move only in the air and in
the recovery step; every planted span is checked for drift. The axe's cutting edge sinks about 0.3 studs below the
floor at contact while the ImpactPoint (the head's centre) sits on it: the bite is the look the ice-crack decal covers.
Coordinates: studs, Blender axes (facing -Y, right side -X, floor z = 0). Root offsets are from the rest pose.
"""

import math

from anim_lib import Pose, fp_hand

POWER = "glacial_slam"
WEAPON = "frost_axe"
ACTION = "GlacialSlam"
TIP_SOCKET = "ImpactPoint"      # the checked point: the slam socket meets the floor
CONTACT_SECONDS = 0.70          # = Powers.glacial_slam.windup
CONTACT_KIND = "floor"
IMPACT_AHEAD_M = 0.9            # Powers.glacial_slam.impactAhead (3.21 studs; the check allows 0.7 either way)
END_FRAME = 39
PLANTED_FEET = ("LeftFoot", "RightFoot")
TAKEOFF, LAND = 8 / 30, 19.5 / 30
PLANTED = {"LeftFoot": [(0.0, TAKEOFF), (LAND, END_FRAME / 30)],
           "RightFoot": [(0.0, TAKEOFF), (LAND, 31 / 30), (36 / 30, END_FRAME / 30)]}
LEFT_HAND_STRICT = True         # two-handed: the left fist must reach the haft
CUES = {"Windup": 0.0, "Takeoff": TAKEOFF, "Apex": 14 / 30, "Land": LAND, "Impact": CONTACT_SECONDS,
        "Recover": 27 / 30, "End": END_FRAME / 30}
KEY_STILLS = (0.0, 5 / 30, 8 / 30, 11 / 30, 14 / 30, 18 / 30, LAND, CONTACT_SECONDS, 27 / 30, 34 / 30)
OBSERVER_TARGET = (-0.2, -1.2, 2.2)

FOOT_L = (0.72, -0.7, 14.0)     # ready stance: left foot forward, toe out
FOOT_R = (-0.66, 0.28, -18.0)   # right foot back
LAND_R = (-0.62, 1.02, -14.0)   # the right foot lands a long step back: the slam is a lunge
HAND_L = (0.0, 0.42, 0.0)       # the left fist on the haft, below the right (asset space, unscaled)


def foot(base, heel=0.0, lift=0.0, y=None):
    return (base[0], base[1] if y is None else y, base[2], heel, lift)


def axe(alpha, lean=-0.2):
    """The axe swung in the body's front plane: alpha = the head's angle up from straight ahead (degrees; 90 = up,
    180 = straight back). Returns (blade, up): blade = the head direction, up = the back of the head, so the cutting
    edge always faces the forward swing and leads into the floor."""
    a = math.radians(alpha)
    return (lean, -math.cos(a), math.sin(a)), (0.0, math.sin(a), math.cos(a))


def pose(frame, root, chest, head, fl, fr, alpha, lean=-0.2, grip=None, tip=None):
    blade, up = axe(alpha, lean)
    kw = dict(root=root, chest=chest, head=head, foot_l=fl, foot_r=fr, blade=blade, up=up, hand_l_weapon=HAND_L)
    if tip is not None:
        kw["tip"] = tip
    else:
        kw["grip"] = grip
    return Pose(frame, **kw)


READY = dict(root=((0, 0, -0.22), (6, 0, -10)), chest=(4, 0, -6), head=(-6, 0, 14), fl=foot(FOOT_L),
             fr=foot(FOOT_R), alpha=58, lean=-0.35, grip=(-0.42, -1.15, 2.75))
IMPACT = (-0.12, -3.1, 0.0)

POSES = [
    pose(0, **READY),
    # 02 load: drop into the squat on the balls of the feet, the axe low in front of the right knee
    pose(5, root=((0, 0.15, -0.72), (24, 0, -16)), chest=(10, 0, -14), head=(-26, 0, 28), fl=foot(FOOT_L, 22),
         fr=foot(FOOT_R, 34), alpha=-28, lean=-0.3, grip=(-0.75, -1.35, 1.7)),
    # 03 takeoff: legs extend, up on the toes, the axe sweeping up in front
    pose(8, root=((0, -0.05, 0.02), (-4, 0, -6)), chest=(-10, 0, -4), head=(-6, 0, 8), fl=foot(FOOT_L, 42),
         fr=foot(FOOT_R, 46), alpha=78, lean=-0.2, grip=(-0.5, -1.15, 3.95)),
    # 04 rise: off the floor, the axe over the head
    pose(11, root=((0, 0.05, 0.78), (-8, 0, -2)), chest=(-14, 0, 0), head=(4, 0, 2), fl=foot(FOOT_L, 30, 0.75),
         fr=foot(FOOT_R, 34, 0.7, y=0.45), alpha=128, lean=-0.05, grip=(-0.2, -0.45, 5.45)),
    # 05 apex: knees tucked, back arched, axe cocked behind the head
    pose(14, root=((0, 0.1, 1.08), (-10, 0, 0)), chest=(-16, 0, 2), head=(20, 0, 0), fl=foot(FOOT_L, 14, 1.45),
         fr=foot(FOOT_R, 18, 1.35, y=0.62), alpha=190, lean=0.0, grip=(0.05, 0.3, 5.4)),
    # 06 swing: dropping, the axe over the top, the chest crunching forward, the right leg reaching back
    pose(18, root=((0, -0.15, 0.25), (12, 0, 2)), chest=(16, 0, 2), head=(-10, 0, 0), fl=foot(FOOT_L, 12, 0.3),
         fr=foot(LAND_R, 30, 0.3), alpha=72, lean=-0.1, grip=(-0.3, -1.35, 4.5)),
    # 07 land
    pose(19.5, root=((0, -0.4, -0.4), (22, 0, 4)), chest=(24, 0, 4), head=(-26, 0, -4), fl=foot(FOOT_L),
         fr=foot(LAND_R, 36), alpha=18, lean=-0.08, grip=(-0.25, -2.05, 3.0)),
    # 08 contact (0.70 s): the lunge, the head in the floor
    pose(21, root=((0, -0.62, -0.79), (32, 0, 6)), chest=(35, 0, 6), head=(-38, 0, -8), fl=foot(FOOT_L, 10),
         fr=foot(LAND_R, 62), alpha=-40, lean=-0.05, tip=IMPACT),
    # 09 settle: sink into the slam, the axe stays bitten in
    pose(27, root=((0, -0.64, -0.82), (34, 0, 6)), chest=(36, 0, 6), head=(-40, 0, -8), fl=foot(FOOT_L, 12),
         fr=foot(LAND_R, 64), alpha=-40, lean=-0.05, tip=IMPACT),
    # 10 recover: pull the axe out and rise, then the rear foot steps up
    pose(31, root=((0, -0.35, -0.6), (16, 0, -2)), chest=(10, 0, -4), head=(-16, 0, 8), fl=foot(FOOT_L),
         fr=foot(LAND_R, 40), alpha=30, lean=-0.3, grip=(-0.5, -1.5, 2.45)),
    pose(34, root=((0, -0.15, -0.38), (10, 0, -8)), chest=(6, 0, -6), head=(-8, 0, 12), fl=foot(FOOT_L),
         fr=foot(FOOT_R, 20, 0.35, y=0.55), alpha=50, lean=-0.35, grip=(-0.45, -1.2, 2.65)),
    pose(36, **dict(READY, fr=foot(FOOT_R, 8))),
    pose(39, **READY),
]
# Smooth everywhere except the drop: the swing accelerates linearly from f18 through the landing into the contact.
LINEAR_INTO_CONTACT = (18, 21)

# First person, Roblox camera space (x right, y up, -z forward), studs before Config.Viewmodel.Scale; rest =
# Registry hipOffset (0.7, -0.66, -1.8). Euler (pitch, yaw, roll) degrees: +pitch tips the head up. The axe dips low
# right on the load, rises out of the top of the view at the apex, and slams down through the centre bottom.
FP_REST = ((0.7, -0.66, -1.8), (-10, 0, 0))
_fp = [
    (0.0,) + FP_REST,
    (5 / 30, (0.88, -1.0, -1.6), (-38, 10, -10)),
    (8 / 30, (0.75, -0.1, -1.6), (42, -5, -14)),
    (14 / 30, (0.5, 0.95, -1.05), (118, -4, -10)),
    (18 / 30, (0.35, 0.55, -1.7), (58, 0, -4)),
    (CONTACT_SECONDS, (0.14, -0.95, -2.0), (-62, 2, 4)),
    (27 / 30, (0.14, -1.0, -2.0), (-64, 2, 4)),
    (33 / 30, (0.6, -0.78, -1.8), (-26, 0, 0)),
    (END_FRAME / 30,) + FP_REST,
]
FP_KEYS = [(t, pos, e, fp_hand(pos, e, HAND_L[1] * 1.25)) for t, pos, e in _fp]
