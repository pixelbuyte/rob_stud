"""Magma Eruption (obsidian_blade) - knee-up stomp with a two-handed point-down plunge of the greatsword.

Eight poses at 30 fps. The blade's Tip meets the floor 0.6 m ahead at 0.40 s, which is Powers.magma_eruption.windup,
on the same beat as the left foot stomps down; the three eruption pulses then run 0.40 / 0.58 / 0.76 s
(Powers.magma_eruption.pulseGap 0.18) while the sword stays planted.
  01 Ready      f0     greatsword in the right hand, blade up and forward, left hand on guard
  02 Raise      f4     both hands lift the sword overhead, point down; the left knee starts to rise, up on the right toes
  03 Coil       f9     the peak: hands highest, left knee high, chest arched back (anticipation)
  04 Contact    f12    0.40 s: the left foot stamps, the body drops, the point is driven into the floor
  05 Pulse 2    f17    sink further over the hilt (0.58 s pulse)
  06 Pulse 3    f23    hold through the 0.76 s pulse
  07 Pull       f27    rise and pull the blade out
  08 Ready      f32 / f36 (end, 1.2 s)
The right foot never leaves the floor; the left foot lifts and lands on the same spot (checked from the stomp on).
Coordinates: studs, Blender axes (facing -Y, right side -X, floor z = 0). Root offsets are from the rest pose.
"""

from anim_lib import Pose, fp_hand

POWER = "magma_eruption"
WEAPON = "obsidian_blade"
ACTION = "MagmaEruption"
TIP_SOCKET = "Tip"
CONTACT_SECONDS = 0.4           # = Powers.magma_eruption.windup
CONTACT_KIND = "floor"
IMPACT_AHEAD_M = 0.6            # Powers.magma_eruption.impactAhead
END_FRAME = 36
PLANTED_FEET = ("LeftFoot", "RightFoot")
PLANTED = {"LeftFoot": [(CONTACT_SECONDS, END_FRAME / 30)], "RightFoot": [(0.0, END_FRAME / 30)]}
LEFT_HAND_STRICT = True
PULSE_GAP = 0.18                # Powers.magma_eruption.pulseGap
CUES = {"Windup": 0.0, "Impact": CONTACT_SECONDS, "Pulse2": round(CONTACT_SECONDS + PULSE_GAP, 3),
        "Pulse3": round(CONTACT_SECONDS + 2 * PULSE_GAP, 3), "Recover": 0.9, "End": END_FRAME / 30}
KEY_STILLS = (0.0, 4 / 30, 9 / 30, CONTACT_SECONDS, 17 / 30, 23 / 30, 27 / 30, END_FRAME / 30)
OBSERVER_TARGET = (-0.2, -1.0, 2.2)

FOOT_L = (0.7, -0.65, 14.0)
FOOT_R = (-0.65, 0.35, -20.0)
HAND_L = (0.0, 0.35, 0.0)       # the left fist on the hilt toward the pommel (asset space, unscaled)

TIP = (0.05, -2.14, 0.0)        # 0.6 m ahead
PLUNGE = (0.02, -0.34, -0.94)   # the blade at contact: point down, 20 degrees off vertical
FLAT = (-1.0, 0.0, 0.0)         # the blade's flat faces forward


def foot(base, heel=0.0, lift=0.0):
    return base + (heel, lift)


READY = dict(root=((0, 0, -0.22), (6, 0, -10)), chest=(4, 0, -6), head=(-4, 0, 14), foot_l=foot(FOOT_L),
             foot_r=foot(FOOT_R), grip=(-1.1, -0.7, 2.35), blade=(-0.15, -0.5, 0.85), up=FLAT,
             hand_l=(0.95, -0.85, 2.8))
TWO = dict(hand_l_weapon=HAND_L, up=FLAT)

POSES = [
    Pose(0, **READY),
    # raise: both hands lift the sword overhead point down, the left knee comes up, up on the right toes
    Pose(4, root=((0, 0.05, 0.0), (-6, 0, 2)), chest=(-10, 0, 2), head=(6, 0, 0), foot_l=foot(FOOT_L, 20, 0.5),
         foot_r=foot(FOOT_R, 22), grip=(0.2, -0.7, 4.15), blade=(0.0, -0.25, -0.97), **TWO),
    # coil: the peak, knee high, chest arched back
    Pose(9, root=((0, 0.06, 0.12), (-4, 0, 4)), chest=(-6, 0, 2), head=(16, 0, 0), foot_l=foot(FOOT_L, 28, 1.05),
         foot_r=foot(FOOT_R, 34), grip=(0.22, -0.65, 4.3), blade=(0.0, -0.1, -0.995), **TWO),
    # CONTACT (0.4 s): stamp and plunge
    Pose(12, root=((0, -0.25, -0.78), (18, 0, 4)), chest=(12, 0, -10), head=(-22, 0, 10), foot_l=foot(FOOT_L),
         foot_r=foot(FOOT_R, 44), tip=TIP, blade=PLUNGE, **TWO),
    # pulse 2 (0.58 s): sink over the hilt
    Pose(17,root=((0, -0.3, -0.88), (22, 0, 4)), chest=(14, 0, -10), head=(-26, 0, 10), foot_l=foot(FOOT_L),
         foot_r=foot(FOOT_R, 48), tip=TIP, blade=PLUNGE, **TWO),
    # pulse 3 (0.76 s): hold
    Pose(23,root=((0, -0.28, -0.84), (20, 0, 4)), chest=(13, 0, -10), head=(-24, 0, 10), foot_l=foot(FOOT_L),
         foot_r=foot(FOOT_R, 46), tip=TIP, blade=PLUNGE, **TWO),
    # pull the blade out and rise
    Pose(27, root=((0, -0.12, -0.5), (10, 0, -2)), chest=(6, 0, -2), head=(-10, 0, 6), foot_l=foot(FOOT_L),
         foot_r=foot(FOOT_R, 30), grip=(-0.2, -1.1, 3.5), blade=(-0.05, -0.45, -0.89), **TWO),
    Pose(32, **READY),
    Pose(36, **READY),
]
# The plunge accelerates linearly from the coil (f9) into the contact (f12).
LINEAR_INTO_CONTACT = (9, 12)

# First person, Roblox camera space (x right, y up, -z forward), studs before Config.Viewmodel.Scale; rest =
# Registry hipOffset (0.7, -0.64, -1.8). Euler (pitch, yaw, roll) degrees: -90 pitch points the blade straight down.
# The sword rises point-down at the right of the view and is driven down out of the bottom on the impact.
FP_REST = ((0.7, -0.64, -1.8), (-10, 0, 0))
_two = [
    (4 / 30, (0.45, 0.7, -1.7), (-95, 0, 0)),
    (9 / 30, (0.45, 0.95, -1.6), (-92, 0, 4)),
    (CONTACT_SECONDS, (0.32, -0.35, -2.1), (-80, 0, 0)),
    (0.76, (0.32, -0.42, -2.1), (-82, 0, 0)),
    (0.9, (0.6, -0.6, -1.9), (-40, 0, 0)),
]
FP_KEYS = ([(0.0,) + FP_REST + (None,)] + [(t, p, e, fp_hand(p, e, HAND_L[1] * 1.2)) for t, p, e in _two] +
           [(32 / 30,) + FP_REST + (None,), (END_FRAME / 30,) + FP_REST + (None,)])
