"""Kinetic Pulse (tactical_baton) - the owner's animation sheet "KINETIC PULSE / TACTICAL BATON".

Six poses at 30 fps; the baton's extended tip meets the floor at 0.35 s, which is Powers.windup for kinetic_pulse,
so the server's impact, the SFX and both views land on the same beat.
  01 Ready         f0     wide stance, baton low at the right side; it flicks open on the way into the windup
  02 Windup        f4     pelvis and chest turn right, baton raised back over the right shoulder
  03 Anticipation  f8     sink into the crouch, baton cocked high behind the head
  04 Contact       f10.5  drive down: low wide squat, chest over the front knee with the head up on the target, the
                          striking arm long, the left arm thrown back; the tip strikes the floor 0.8 m ahead
  05 Effect        f13-16 the body keeps sinking into the strike (compression), then holds while the ring expands
  06 Recover       f21    lift the tip off the floor; f30 back in the ready stance; f36 is the end
Both feet stay planted the whole time (the sheet's stance never steps); the back heel lifts in the crouch, pivoting
on its toes, which stay put.
Coordinates: studs, Blender axes (facing -Y, right side -X, floor z = 0). Root offsets are from the rest pose.
"""

from anim_lib import Pose

POWER = "kinetic_pulse"
WEAPON = "tactical_baton"
ACTION = "KineticPulse"
TIP_SOCKET = "TipExtended"
CONTACT_SECONDS = 0.35          # = Powers.kinetic_pulse.windup
CONTACT_KIND = "floor"          # the tip meets the floor at the contact time
IMPACT_AHEAD_M = 0.8            # Powers.kinetic_pulse.impactAhead
END_FRAME = 36
PLANTED_FEET = ("LeftFoot", "RightFoot")
CUES = {"Windup": 0.0, "Impact": CONTACT_SECONDS, "Recover": 16 / 30, "End": END_FRAME / 30}
KEY_STILLS = (0.0, 4 / 30, 8 / 30, CONTACT_SECONDS, 13 / 30, 16 / 30, 21 / 30, END_FRAME / 30)
OBSERVER_TARGET = (-0.2, -1.0, 1.8)

FOOT_L = (0.75, -0.55, 18.0)    # left foot forward, toe out
FOOT_R = (-0.7, 0.3, -20.0)   # right foot back


def heel(foot, degrees):
    """A foot with its heel lifted; its toes stay planted."""
    return foot + (degrees,)

POSES = [
    Pose(0, root=((0, 0, -0.18), (4, 0, -8)), chest=(4, 0, -4), head=(-2, 0, 10), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.18, -0.42, 2.18), blade=(-0.2, -0.55, -0.8), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.2), shaft=0.0),
    Pose(4, root=((0, 0.05, -0.32), (-2, 0, -24)), chest=(-6, 0, -24), head=(4, 0, 40), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-0.9, 1.0, 3.45), blade=(-0.15, 0.45, 0.88), up=(0, -1, 0.3), hand_l=(1.05, -1.0, 2.55), shaft=1.0),
    Pose(8, root=((0, 0.02, -0.58), (10, 0, -28)), chest=(8, 0, -18), head=(-8, 0, 44), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 20), grip=(-0.62, 1.05, 3.4), blade=(0.05, 0.25, 0.97), up=(0, -1, 0.1), hand_l=(1.05, -1.15, 2.2),
         shaft=1.0),
    # 04 Contact: a low wide squat rather than a hunch - chest over the front knee but the head up on the target,
    # the striking arm long and straight down-forward, the left arm thrown back for the counterweight silhouette
    Pose(10.5, root=((0, -0.32, -0.74), (20, 0, 6)), chest=(16, 0, 4), head=(-22, 0, -4), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 38), tip=(-0.25, -2.86, 0.0), blade=(0.05, -0.45, -0.89), up=(0, -1, 0.0),
         hand_l=(1.45, 0.3, 2.45), shaft=1.0),
    # impact compression (hit-stop feel): the body keeps sinking into the strike while the tip stays put
    Pose(13, root=((0, -0.34, -0.79), (23, 0, 6)), chest=(19, 0, 4), head=(-25, 0, -4), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 40), tip=(-0.25, -2.86, 0.0), blade=(0.05, -0.42, -0.9), up=(0, -1, 0.0),
         hand_l=(1.42, 0.32, 2.38), shaft=1.0),
    Pose(16, root=((0, -0.32, -0.76), (21, 0, 6)), chest=(17, 0, 4), head=(-23, 0, -4), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 38), tip=(-0.25, -2.86, 0.0), blade=(0.05, -0.45, -0.89), up=(0, -1, 0.0),
         hand_l=(1.4, 0.25, 2.4), shaft=1.0),
    Pose(21, root=((0, -0.25, -0.7), (18, 0, 0)), chest=(16, 0, -2), head=(-18, 0, 4), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 40), tip=(-0.4, -2.35, 0.45), blade=(0.0, -0.55, -0.83), up=(0, -1, 0.0),
         hand_l=(1.0, -1.1, 1.75), shaft=1.0),
    Pose(30, root=((0, 0, -0.18), (4, 0, -8)), chest=(4, 0, -4), head=(-2, 0, 10), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.18, -0.42, 2.18), blade=(-0.2, -0.55, -0.8), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.2), shaft=1.0),
    Pose(36, root=((0, 0, -0.18), (4, 0, -8)), chest=(4, 0, -4), head=(-2, 0, 10), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.18, -0.42, 2.18), blade=(-0.2, -0.55, -0.8), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.2), shaft=1.0),
]
# Interpolation: blocked with stepped keys first; the final pass is smooth except the strike, which accelerates
# linearly from the anticipation (f8) into the contact (f10.5) and then holds the contact pose exactly.
LINEAR_INTO_CONTACT = (8, 10.5)

# First person, Roblox camera space (x right, y up, -z forward), studs before Config.Viewmodel.Scale; rest =
# Registry hipOffset (0.68, -0.6, -1.7). Euler (pitch, yaw, roll) degrees: +pitch tips the baton up.
# The windup keeps the baton in the right-hand third of the screen, so the crosshair and the forward view stay clear;
# it drops through the centre bottom on the impact beat.
FP_KEYS = [
    (0.0, (0.68, -0.6, -1.7), (-12, 0, 0), None),
    (4 / 30, (0.95, 0.05, -1.45), (62, -8, -18), None),
    (8 / 30, (1.02, 0.42, -1.3), (96, -10, -26), None),
    (CONTACT_SECONDS, (0.32, -0.82, -1.95), (-58, 4, 6), None),
    (16 / 30, (0.32, -0.82, -1.95), (-58, 4, 6), None),
    (30 / 30, (0.68, -0.6, -1.7), (-12, 0, 0), None),
    (END_FRAME / 30, (0.68, -0.6, -1.7), (-12, 0, 0), None),
]
