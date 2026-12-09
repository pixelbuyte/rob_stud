"""Shadow Dash / Phase Dash (shadow_tanto; crimson_fang uses the same clip) - the owner's "Phase Blade / Dimensional
Dash" timeline.

The owner's sheet: Windup 0-0.3, Dash 0.3-0.5, Slash ~0.5-0.6 (damage marker), Recovery 0.6-1.2, markers
Activate / DashStart / Hit / DashEnd / Deactivate. The game's server windup for shadow_dash is 0.3 s
(Powers.shadow_dash.windup): at that instant the server moves the root along the lane and resolves the hits, so
DashStart = 0.3 s, matching the sheet exactly:
  Activate   0.00  the blade energises: a small rise, the tanto brought up in front to show it (counter-motion)
  (coil)     0.23  sink low, turn right, the knife drawn back to the right hip, left hand forward on guard
  DashStart  0.30  the launch: low explosive lunge, knife out front-right (the root teleports here in game)
  (glide)    0.40  both feet off the floor, body flat and low, knife cocked wide right
  Hit        0.50  the front foot lands in a long lunge as the knife sweeps right-to-left across the lane
  DashEnd    0.60  the rear foot lands, the slash follows through to the left side (movement is restored)
  Recovery   0.60-1.20  hold, then the rear foot and the front foot each step back into the ready stance
  Deactivate 1.20  end
The feet only move while in the air or stepping; each planted span is checked for drift.
Coordinates: studs, Blender axes (facing -Y, right side -X, floor z = 0). Root offsets are from the rest pose.
"""

import math

from anim_lib import Pose

POWER = "shadow_dash"
WEAPON = "shadow_tanto"
ACTION = "ShadowDash"
TIP_SOCKET = "Tip"
CONTACT_SECONDS = 0.3           # = Powers.shadow_dash.windup: DashStart, the server's dash and hit instant
CONTACT_KIND = "launch"         # at the launch the blade is thrust forward, clear of the floor
LAUNCH_REACH = 1.5              # studs ahead of the root the tip must be at the launch
END_FRAME = 36
F_COIL, F_LAUNCH, F_GLIDE, F_HIT, F_END = 7, 9, 12, 15, 18
PLANTED_FEET = ("LeftFoot", "RightFoot")
PLANTED = {
    "LeftFoot": [(0.0, F_LAUNCH / 30), (F_HIT / 30, 29 / 30), (34 / 30, END_FRAME / 30)],
    "RightFoot": [(0.0, F_LAUNCH / 30), (F_END / 30, 23 / 30), (29 / 30, END_FRAME / 30)],
}
CUES = {"Activate": 0.0, "DashStart": CONTACT_SECONDS, "Hit": F_HIT / 30, "DashEnd": F_END / 30,
        "Deactivate": END_FRAME / 30, "End": END_FRAME / 30}
KEY_STILLS = (0.0, 3 / 30, F_COIL / 30, CONTACT_SECONDS, F_GLIDE / 30, F_HIT / 30, F_END / 30, 26 / 30, 32 / 30,
              END_FRAME / 30)
OBSERVER_TARGET = (0.0, -1.0, 1.6)

FOOT_L = (0.6, -0.55, 15.0)     # ready stance
FOOT_R = (-0.62, 0.3, -20.0)
LAND_L = (0.68, -1.35, 8.0)     # the lunge the dash lands in
LAND_R = (-0.6, 0.95, -28.0)


def foot(base, heel=0.0, lift=0.0, x=None, y=None):
    return (base[0] if x is None else x, base[1] if y is None else y, base[2], heel, lift)


def knife(beta, tilt=0.0):
    """The tanto flat in a horizontal slash: beta = degrees to the right of straight ahead (the slash runs from + to
    -), tilt = degrees the point dips. The cutting edge faces the way the slash travels (to the left)."""
    b, t = math.radians(beta), math.radians(tilt)
    blade = (-math.sin(b) * math.cos(t), -math.cos(b) * math.cos(t), -math.sin(t))
    up = (-math.cos(b), math.sin(b), 0.0)
    return blade, up


def pose(frame, root, chest, head, fl, fr, grip, beta, tilt=0.0, hand_l=(0.95, -0.9, 3.0)):
    blade, up = knife(beta, tilt)
    return Pose(frame, root=root, chest=chest, head=head, foot_l=fl, foot_r=fr, grip=grip, blade=blade, up=up,
                hand_l=hand_l)


READY = dict(root=((0, 0, -0.3), (8, 0, -12)), chest=(6, 0, -6), head=(-8, 0, 16), fl=foot(FOOT_L), fr=foot(FOOT_R),
             grip=(-1.1, -0.85, 2.35), beta=8, tilt=18, hand_l=(0.95, -0.9, 3.0))

POSES = [
    # Activate: ready, the blade energises
    pose(0, **READY),
    # show the blade: a small rise (the counter-motion before the coil), the tanto up in front, point raised
    pose(3, root=((0, 0.05, -0.18), (2, 0, -6)), chest=(0, 0, -4), head=(-4, 0, 10), fl=foot(FOOT_L),
         fr=foot(FOOT_R), grip=(-0.95, -1.05, 2.6), beta=18, tilt=-18, hand_l=(0.85, -1.0, 3.05)),
    # coil: sink, turn right, the knife drawn back to the right hip, left hand forward on guard
    pose(F_COIL, root=((0, 0.15, -0.74), (18, 0, -30)), chest=(10, 0, -20), head=(-16, 0, 48), fl=foot(FOOT_L),
         fr=foot(FOOT_R, 15), grip=(-1.35, 0.4, 1.9), beta=12, tilt=4, hand_l=(0.55, -1.35, 2.7)),
    # DashStart (0.3 s): explode forward and low, both heels up, the knife out front-right
    pose(F_LAUNCH, root=((0, -0.45, -0.82), (34, 0, -20)), chest=(14, 0, -10), head=(-34, 0, 28),
         fl=foot(FOOT_L, 30), fr=foot(FOOT_R, 55), grip=(-1.25, -1.25, 2.0), beta=10, tilt=-3,
         hand_l=(1.35, -0.75, 2.35)),
    # glide: off the floor, flat and low, the knife cocked wide right
    pose(F_GLIDE, root=((0, -0.4, -0.7), (30, 0, -28)), chest=(10, 0, -14), head=(-30, 0, 34),
         fl=foot(FOOT_L, -8, 0.35, x=0.66, y=-1.1), fr=foot(FOOT_R, 60, 0.4, x=-0.6, y=0.9),
         grip=(-1.7, -0.75, 2.2), beta=55, tilt=0, hand_l=(1.25, -0.75, 2.55)),
    # Hit (0.5 s): the front foot lands in the lunge, the knife sweeps across the lane at full reach
    pose(F_HIT, root=((0, -0.4, -0.72), (26, 0, 20)), chest=(8, 0, 14), head=(-26, 0, -40), fl=foot(LAND_L),
         fr=foot(LAND_R, 62, 0.15), grip=(0.3, -2.85, 2.2), beta=-22, tilt=2, hand_l=(1.4, 0.6, 2.6)),
    # DashEnd (0.6 s): the rear foot lands, the slash follows through to the left
    pose(F_END, root=((0, -0.35, -0.8), (24, 0, 28)), chest=(6, 0, 16), head=(-24, 0, -52), fl=foot(LAND_L),
         fr=foot(LAND_R, 66), grip=(1.2, -1.9, 2.1), beta=-78, tilt=6, hand_l=(1.2, 0.9, 2.4)),
    # hold the finish
    pose(23, root=((0, -0.3, -0.74), (20, 0, 22)), chest=(4, 0, 12), head=(-20, 0, -40), fl=foot(LAND_L),
         fr=foot(LAND_R, 62), grip=(0.8, -1.5, 2.1), beta=-74, tilt=10, hand_l=(1.15, 0.7, 2.35)),
    # the rear foot steps up
    pose(26, root=((0, -0.15, -0.6), (14, 0, 10)), chest=(6, 0, 4), head=(-12, 0, -12), fl=foot(LAND_L),
         fr=foot(FOOT_R, 20, 0.4, y=0.6), grip=(-0.5, -1.4, 2.2), beta=0, tilt=12, hand_l=(1.0, -0.4, 2.7)),
    pose(29, root=((0, -0.38, -0.4), (10, 0, -4)), chest=(6, 0, -4), head=(-8, 0, 10), fl=foot(LAND_L),
         fr=foot(FOOT_R, 30), grip=(-0.95, -1.05, 2.3), beta=6, tilt=16, hand_l=(0.95, -0.85, 2.9)),
    # the front foot steps back
    pose(32, root=((0, -0.05, -0.35), (8, 0, -10)), chest=(6, 0, -6), head=(-8, 0, 14),
         fl=foot(FOOT_L, 10, 0.35, y=-0.95), fr=foot(FOOT_R, 8), grip=(-1.05, -0.9, 2.35), beta=8, tilt=18),
    pose(34, **READY),
    # Deactivate (1.2 s)
    pose(36, **READY),
]
# The launch is linear from the coil into DashStart; everything else is smoothed.
LINEAR_INTO_CONTACT = (F_COIL, F_LAUNCH)

# First person, Roblox camera space (x right, y up, -z forward), studs before Config.Viewmodel.Scale; rest =
# Registry hipOffset (0.68, -0.6, -1.75). Euler (pitch, yaw, roll) degrees: +yaw turns the point left, -90 roll lays
# the blade flat with its edge to the left. The knife thrusts out on DashStart and sweeps right to left on the Hit.
FP_REST = ((0.68, -0.6, -1.75), (-10, 0, 0))
FP_KEYS = [
    (0.0,) + FP_REST + (None,),
    (3 / 30, (0.6, -0.42, -1.85), (14, 6, -10), None),
    (F_COIL / 30, (0.95, -0.85, -1.35), (0, -10, -80), None),
    (CONTACT_SECONDS, (0.75, -0.55, -2.0), (4, -18, -86), None),
    (F_GLIDE / 30, (1.1, -0.5, -1.6), (0, -45, -88), None),
    (F_HIT / 30, (0.0, -0.45, -2.1), (2, 40, -90), None),
    (F_END / 30, (-0.9, -0.6, -1.6), (0, 75, -90), None),
    (23 / 30, (-0.85, -0.7, -1.6), (-5, 70, -85), None),
    (1.0, (0.5, -0.7, -1.7), (-10, 10, -20), None),
    (END_FRAME / 30,) + FP_REST + (None,),
]
