"""BLACKLINE mobile HUD sprite generator.

Draws every HUD sprite procedurally with Pillow at 4x and downsamples with
LANCZOS, so edges are anti-aliased and the set can be rebuilt at any time.

    py -3 tools/ui/make_blackline_sprites.py

Outputs PNGs, manifest.json (sizes + 9-slice SliceCenter rects) and a 1x
contact sheet (_contact.png) to assets/ui/blackline/.

Conventions
  * Geometry is written in final (1x) pixel units; Canvas scales it by S.
  * Sprites meant to be tinted in game (ImageColor3) are pure white.
  * Baked colours: graphite fill, light-grey border, orange accent.
"""

from __future__ import annotations

import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

S = 4  # supersampling factor

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "ui" / "blackline"

GRAPHITE = (0x18, 0x1B, 0x22)
GRAPHITE_A = 217  # ~85 %
BORDER = (0xC9, 0xCD, 0xD4)
BORDER_A = 153  # ~60 %
ORANGE = (0xFF, 0x7A, 0x1A)
WHITE = (255, 255, 255)

ICON_STROKE = 10  # px at 128

MANIFEST: list[dict] = []


# ---------------------------------------------------------------------------
# geometry helpers (1x units)
# ---------------------------------------------------------------------------

def signed_area(pts):
    a = 0.0
    for i in range(len(pts)):
        x0, y0 = pts[i]
        x1, y1 = pts[(i + 1) % len(pts)]
        a += x0 * y1 - x1 * y0
    return a / 2


def dedupe(pts, eps=1e-6):
    out = []
    for p in pts:
        if not out or math.hypot(p[0] - out[-1][0], p[1] - out[-1][1]) > eps:
            out.append(p)
    if len(out) > 1 and math.hypot(out[0][0] - out[-1][0], out[0][1] - out[-1][1]) <= eps:
        out.pop()
    return out


def offset_convex(pts, d):
    """Inset a convex polygon by distance d (positive = inward)."""
    n = len(pts)
    ccw = signed_area(pts) > 0  # in y-down coords, >0 means clockwise visually
    lines = []
    for i in range(n):
        (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % n]
        ex, ey = x1 - x0, y1 - y0
        ln = math.hypot(ex, ey)
        ex, ey = ex / ln, ey / ln
        # inward normal
        nx, ny = (-ey, ex) if ccw else (ey, -ex)
        lines.append(((x0 + nx * d, y0 + ny * d), (ex, ey)))
    out = []
    for i in range(n):
        (p1, d1), (p2, d2) = lines[i - 1], lines[i]
        den = d1[0] * d2[1] - d1[1] * d2[0]
        t = ((p2[0] - p1[0]) * d2[1] - (p2[1] - p1[1]) * d2[0]) / den
        out.append((p1[0] + d1[0] * t, p1[1] + d1[1] * t))
    return out


def rounded(pts, r, seg=24):
    """Replace every corner of a convex polygon with a tangent arc of radius r."""
    if r <= 0:
        return list(pts)
    n = len(pts)
    out = []
    for i in range(n):
        p = pts[i]
        a = pts[i - 1]
        b = pts[(i + 1) % n]
        u1 = (a[0] - p[0], a[1] - p[1])
        u2 = (b[0] - p[0], b[1] - p[1])
        l1, l2 = math.hypot(*u1), math.hypot(*u2)
        u1 = (u1[0] / l1, u1[1] / l1)
        u2 = (u2[0] / l2, u2[1] / l2)
        cos_t = max(-1.0, min(1.0, u1[0] * u2[0] + u1[1] * u2[1]))
        theta = math.acos(cos_t)
        t = r / math.tan(theta / 2)
        bis = (u1[0] + u2[0], u1[1] + u2[1])
        bl = math.hypot(*bis)
        bis = (bis[0] / bl, bis[1] / bl)
        h = r / math.sin(theta / 2)
        c = (p[0] + bis[0] * h, p[1] + bis[1] * h)
        t1 = (p[0] + u1[0] * t, p[1] + u1[1] * t)
        t2 = (p[0] + u2[0] * t, p[1] + u2[1] * t)
        a1 = math.atan2(t1[1] - c[1], t1[0] - c[0])
        a2 = math.atan2(t2[1] - c[1], t2[0] - c[0])
        da = a2 - a1
        while da > math.pi:
            da -= 2 * math.pi
        while da < -math.pi:
            da += 2 * math.pi
        for k in range(seg + 1):
            aa = a1 + da * k / seg
            out.append((c[0] + r * math.cos(aa), c[1] + r * math.sin(aa)))
    return out


def regular(cx, cy, R, n, start_deg):
    return [
        (cx + R * math.cos(math.radians(start_deg + 360 * k / n)),
         cy + R * math.sin(math.radians(start_deg + 360 * k / n)))
        for k in range(n)
    ]


def frame(base, angle_deg):
    """Local frame: t along angle (y-down degrees), s perpendicular (to the right of travel)."""
    a = math.radians(angle_deg)
    dx, dy = math.cos(a), math.sin(a)
    px, py = -dy, dx

    def f(t, s=0.0):
        return (base[0] + dx * t + px * s, base[1] + dy * t + py * s)

    return f


def arc_pts(c, r, a0, a1, n=64):
    return [
        (c[0] + r * math.cos(math.radians(a0 + (a1 - a0) * k / n)),
         c[1] + r * math.sin(math.radians(a0 + (a1 - a0) * k / n)))
        for k in range(n + 1)
    ]


# ---------------------------------------------------------------------------
# supersampled mask canvas
# ---------------------------------------------------------------------------

class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.m = Image.new("L", (w * S, h * S), 0)
        self.d = ImageDraw.Draw(self.m)

    @staticmethod
    def _p(pt):
        return (pt[0] * S - 0.5, pt[1] * S - 0.5)

    def poly(self, pts, v=255):
        self.d.polygon([self._p(p) for p in pts], fill=v)
        return self

    def poly_exact(self, pts, v=255):
        """Convex polygon with exact pixel coverage: Pillow fills boundary pixels
        inclusively, so inset by half a sub-pixel and skip the centre shift."""
        inset = offset_convex(dedupe(pts), 0.5 / S)
        self.d.polygon([(x * S, y * S) for x, y in inset], fill=v)
        return self

    def circle(self, c, r, v=255):
        self.d.ellipse(
            ((c[0] - r) * S, (c[1] - r) * S, (c[0] + r) * S - 1, (c[1] + r) * S - 1), fill=v
        )
        return self

    def ring(self, c, r, width, v=255):
        """Ring whose OUTER radius is r."""
        self.d.ellipse(
            ((c[0] - r) * S, (c[1] - r) * S, (c[0] + r) * S - 1, (c[1] + r) * S - 1),
            outline=v,
            width=int(round(width * S)),
        )
        return self

    def rect(self, x0, y0, x1, y1, r=0, v=255):
        self.d.rounded_rectangle(
            (x0 * S, y0 * S, x1 * S - 1, y1 * S - 1), radius=int(r * S), fill=v
        )
        return self

    def stroke(self, pts, w, v=255, caps=True):
        sp = [self._p(p) for p in pts]
        ws = int(round(w * S))
        self.d.line(sp, fill=v, width=ws, joint="curve")
        if caps:
            for p in (pts[0], pts[-1]):
                self.circle(p, w / 2, v)
        # round joints on sharp corners too
        for p in pts[1:-1]:
            self.circle(p, w / 2, v)
        return self

    def small(self):
        return self.m.resize((self.w, self.h), Image.LANCZOS)


def solid(size4x, color, mask, alpha):
    """color is an (r, g, b) tuple or a 4x-sized RGB image (gradient fills)."""
    if isinstance(color, Image.Image):
        img = color.convert("RGBA")
    else:
        img = Image.new("RGBA", size4x, color + (0,))
    img.putalpha(mask.point(lambda v: v * alpha // 255))
    return img


def compose(w, h, layers):
    """layers: list of (mask4x, rgb, alpha). Composited in order, then downsampled."""
    base = Image.new("RGBA", (w * S, h * S), (0, 0, 0, 0))
    for mask, rgb, a in layers:
        base.alpha_composite(solid(base.size, rgb, mask, a))
    return base.resize((w, h), Image.LANCZOS)


def white_from_mask(mask_small):
    img = Image.new("RGBA", mask_small.size, WHITE + (0,))
    img.putalpha(mask_small)
    return img


def ring_mask(outer, inner):
    return ImageChops.subtract(outer, inner)


def save(img, name, slice_center=None, note=None):
    path = OUT / name
    img.save(path, optimize=True)
    entry = {"file": name, "size": list(img.size)}
    if slice_center:
        entry["SliceCenter"] = list(slice_center)
    if note:
        entry["note"] = note
    MANIFEST.append(entry)
    print(f"  {name:28s} {img.size[0]}x{img.size[1]}" + (f"  slice {slice_center}" if slice_center else ""))


def poly_mask(w, h, pts):
    return Canvas(w, h).poly_exact(pts).m


# ---------------------------------------------------------------------------
# frames / plates
# ---------------------------------------------------------------------------

def framed(w, h, pts, border, radius=0):
    outer = poly_mask(w, h, rounded(pts, radius))
    inner_pts = offset_convex(dedupe(pts), border)
    inner = poly_mask(w, h, rounded(inner_pts, max(radius - border, 0)))
    return outer, inner


def hex_points():
    # flat-top hexagon: flat edges top & bottom, vertices left & right
    return regular(128, 128, 124, 6, 0)


def make_hex():
    w = h = 256
    outer, inner = framed(w, h, hex_points(), border=6, radius=16)
    ring = ring_mask(outer, inner)
    save(compose(w, h, [(outer, GRAPHITE, GRAPHITE_A), (ring, BORDER, BORDER_A)]), "hex_button.png",
         note="flat-top hexagon, content 248x215 centred")
    save(compose(w, h, [(outer, WHITE, 255)]), "hex_fill.png", note="tint via ImageColor3")
    save(compose(w, h, [(ring, WHITE, 255)]), "hex_border.png", note="tint via ImageColor3")


def make_circles():
    w = h = 256
    c = (128, 128)
    disc = Canvas(w, h).circle(c, 124).m
    ring = Canvas(w, h).ring(c, 124, 6).m
    save(compose(w, h, [(disc, WHITE, 255)]), "circle_fill.png")
    save(compose(w, h, [(ring, WHITE, 255)]), "circle_border.png", note="6px ring")


def make_fire():
    w = h = 512
    c = (256, 256)
    outer_ring = Canvas(w, h).ring(c, 252, 4).m
    disc = Canvas(w, h).circle(c, 238).m
    rim = Canvas(w, h).ring(c, 238, 10).m
    inner_fine = Canvas(w, h).ring(c, 218, 2).m
    save(
        compose(w, h, [
            (outer_ring, BORDER, 90),
            (disc, GRAPHITE, GRAPHITE_A),
            (rim, BORDER, BORDER_A),
            (inner_fine, BORDER, 40),
        ]),
        "fire_button.png",
    )


def make_panel():
    w, h, ch, bw = 96, 48, 12, 2
    pts = [(ch, 0), (w, 0), (w, h - ch), (w - ch, h), (0, h), (0, ch)]
    outer, inner = framed(w, h, pts, bw)
    ring = ring_mask(outer, inner)
    sc = [16, 16, 80, 32]
    save(compose(w, h, [(outer, GRAPHITE, GRAPHITE_A), (ring, BORDER, BORDER_A)]),
         "panel_chamfer.png", slice_center=sc)
    save(compose(w, h, [(outer, WHITE, 255)]), "panel_chamfer_fill.png", slice_center=sc)


def make_score_plate():
    w, h, ch, bw = 160, 64, 14, 2
    pts = [(0, 0), (w, 0), (w, h - ch), (w - ch, h), (ch, h), (0, h - ch)]
    outer, inner = framed(w, h, pts, bw)
    ring = ring_mask(outer, inner)
    save(compose(w, h, [(outer, GRAPHITE, GRAPHITE_A), (ring, BORDER, BORDER_A)]),
         "score_plate.png", slice_center=[18, 6, 142, 46])


def make_slash():
    w = h = 64
    cv = Canvas(w, h)
    lean = 14  # horizontal lean over the bar height
    bar_w = 10
    top, bot = 10, 54
    for x in (16, 32):
        cv.poly([(x + lean, top), (x + lean + bar_w, top), (x + bar_w, bot), (x, bot)])
    save(compose(w, h, [(cv.m, ORANGE, 255)]), "slash.png", note="orange baked in")


def make_bar_fill():
    w, h = 64, 16
    cut = h / math.tan(math.radians(60))  # ~9.2px
    cv = Canvas(w, h).poly([(0, 0), (w, 0), (w - cut, h), (0, h)])
    save(compose(w, h, [(cv.m, WHITE, 255)]), "bar_fill.png", slice_center=[4, 0, 48, 16],
         note="right end cut at 60 deg; stretch the middle")


def make_joystick():
    w = h = 512
    c = (256, 256)
    disc = Canvas(w, h).circle(c, 250).m
    rim = Canvas(w, h).ring(c, 250, 6).m
    inner = Canvas(w, h).ring(c, 232, 2).m
    tri = Canvas(w, h)
    for ang in (0, 90, 180, 270):
        f = frame(c, ang)
        tip, base = 212, 190
        tri.poly([f(tip, 0), f(base, -13), f(base, 13)])
    save(compose(w, h, [
        (disc, GRAPHITE, 140),
        (inner, BORDER, 45),
        (rim, BORDER, BORDER_A),
        (tri.m, BORDER, 200),
    ]), "joystick_base.png")

    # knob: radial shading, lighter centre -> darker edge
    w = h = 256
    c = (128, 128)
    R = 120
    size = w * S
    grad = Image.new("RGB", (size, size))
    gp = grad.load()
    cx = cy = c[0] * S
    hi = (0xDA, 0xDD, 0xE2)
    lo = (0x8C, 0x91, 0x99)
    for y in range(size):
        for x in range(0, size):
            r = math.hypot(x - cx + 0.12 * R * S, y - cy + 0.18 * R * S) / (R * S)  # light from top-left
            t = max(0.0, min(1.0, r)) ** 1.6
            gp[x, y] = tuple(int(hi[i] + (lo[i] - hi[i]) * t) for i in range(3))
    disc = Canvas(w, h).circle(c, R).m
    rim = Canvas(w, h).ring(c, R, 3).m
    knob = grad.convert("RGBA")
    knob.putalpha(disc)
    base = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    base.alpha_composite(knob)
    base.alpha_composite(solid(base.size, (0xF2, 0xF3, 0xF5), rim, 110))
    save(base.resize((w, h), Image.LANCZOS), "joystick_knob.png")


def make_diamond():
    w = h = 128
    pts = [(64, 6), (122, 64), (64, 122), (6, 64)]
    outer, inner = framed(w, h, pts, border=8, radius=6)
    ring = ring_mask(outer, inner)
    save(compose(w, h, [(outer, GRAPHITE, GRAPHITE_A), (ring, WHITE, 255)]), "objective_diamond.png")


def make_tick():
    w, h = 32, 8
    cv = Canvas(w, h).rect(1, 1, 31, 7, r=3)
    save(compose(w, h, [(cv.m, WHITE, 255)]), "crosshair_tick.png")


# ---------------------------------------------------------------------------
# icons (white masks)
# ---------------------------------------------------------------------------

def centred(cv: Canvas, pad=12):
    """Translate the drawn mask so its bbox is centred; warn if it overflows the padding."""
    m = cv.m
    bb = m.getbbox()
    W, H = m.size
    bw, bh = bb[2] - bb[0], bb[3] - bb[1]
    out = Image.new("L", m.size, 0)
    dx = (W - bw) // 2 - bb[0]
    dy = (H - bh) // 2 - bb[1]
    out.paste(m, (dx, dy))
    lim_w = (cv.w - 2 * pad) * S
    lim_h = (cv.h - 2 * pad) * S
    if bw > lim_w + S or bh > lim_h + S:
        print(f"    ! icon content {bw / S:.1f}x{bh / S:.1f} exceeds padded box {cv.w - 2 * pad}x{cv.h - 2 * pad}")
    cv.m = out
    cv.d = ImageDraw.Draw(out)
    return cv


def save_icon(cv: Canvas, name, pad=12, note=None):
    centred(cv, pad)
    save(white_from_mask(cv.small()), name, note=note)


def icon_bullet():
    cv = Canvas(128, 128)
    ang = -45  # pointing up-right
    f = frame((28, 100), ang)
    hw = 15  # case half width
    # rim, then a narrow extractor groove that reads as a notch
    cv.poly([f(0, -hw - 1), f(8, -hw - 1), f(8, hw + 1), f(0, hw + 1)])
    cv.poly([f(7, -hw + 5), f(13, -hw + 5), f(13, hw - 5), f(7, hw - 5)])
    # case body
    cv.poly([f(12, -hw), f(55, -hw), f(55, hw), f(12, hw)])
    # projectile (ogive), separated from case mouth by a gap
    t0, L, pw = 59, 32, 13
    side_a, side_b = [], []
    for k in range(25):
        u = k / 24
        wv = pw * (1 - u ** 2.2) ** 0.55
        side_a.append(f(t0 + L * u, -wv))
        side_b.append(f(t0 + L * u, wv))
    cv.poly(side_a + side_b[::-1])
    # sparks off the tip
    tip = f(t0 + L)
    for da, ln in ((-52, 11), (0, 13), (52, 11)):
        g = frame(tip, ang + da)
        cv.stroke([g(10), g(10 + ln)], 6)
    save_icon(cv, "icon_bullet.png")


def icon_crosshair():
    cv = Canvas(128, 128)
    c = (64, 64)
    cv.ring(c, 36, 9)
    for ang in (0, 90, 180, 270):
        f = frame(c, ang)
        cv.stroke([f(22), f(47)], 9)
    cv.circle(c, 6)
    save_icon(cv, "icon_crosshair.png")


def arrow_arc(cv, c, r, a0, a1, w, head_len=20, head_w=28):
    """Arc from a0 to a1 (degrees, y-down) with an arrowhead at a1 pointing along travel."""
    sign = 1 if a1 > a0 else -1
    # stop the stroke short so the head sits on the arc end
    back = math.degrees(head_len * 0.55 / r) * sign
    cv.stroke(arc_pts(c, r, a0, a1 - back), w)
    ea = math.radians(a1 - back)
    end = (c[0] + r * math.cos(ea), c[1] + r * math.sin(ea))
    tang = math.degrees(ea) + 90 * sign
    f = frame(end, tang)
    cv.poly([f(head_len, 0), f(-head_len * 0.25, -head_w / 2), f(-head_len * 0.25, head_w / 2)])


def icon_reload():
    cv = Canvas(128, 128)
    c = (64, 64)
    arrow_arc(cv, c, 38, 195, 330, ICON_STROKE)
    arrow_arc(cv, c, 38, 15, 150, ICON_STROKE)
    save_icon(cv, "icon_reload.png")


def icon_grenade():
    cv = Canvas(128, 128)
    body_c, body_r = (60, 76), 34
    cv.circle(body_c, body_r)
    # fuse body / neck
    cv.rect(46, 30, 74, 48, r=3)
    # gap around neck so it reads as a separate part
    cv.rect(42, 46, 78, 50, v=0)
    cv.rect(48, 22, 72, 31, r=2)  # cap
    # frag segmentation cuts
    cv.stroke([(26, 72), (94, 72)], 5, v=0, caps=False)
    cv.stroke([(30, 90), (90, 90)], 5, v=0, caps=False)
    cv.stroke([(60, 50), (60, 112)], 5, v=0, caps=False)
    # lever (spoon): gap then strip down the right side
    lever = [(70, 27), (90, 30), (98, 46), (100, 72)]
    cv.stroke(lever, 15, v=0)
    cv.stroke(lever, 8)
    # pull ring
    cv.ring((36, 28), 11, 6)
    save_icon(cv, "icon_grenade.png")


def icon_drone():
    cv = Canvas(128, 128)
    c = (64, 64)
    d = 31
    rotors = [(c[0] + sx * d, c[1] + sy * d) for sx in (-1, 1) for sy in (-1, 1)]
    for p in rotors:
        cv.stroke([c, p], 10)
    for p in rotors:
        cv.ring(p, 18, 6)
        cv.circle(p, 5)
    cv.rect(50, 50, 78, 78, r=6)
    # camera notch on the nose
    cv.circle((64, 56), 4, v=0)
    save_icon(cv, "icon_drone.png")


def icon_charge():
    cv = Canvas(128, 128)
    # explosive slab with hazard stripes cut through it
    cv.rect(12, 62, 116, 108, r=7)
    for x in (22, 46, 70, 94):
        cv.stroke([(x - 4, 112), (x + 14, 58)], 6, v=0, caps=False)
    # detonator block sitting on top, separated by a gap
    cv.rect(44, 40, 84, 58, r=4)
    cv.rect(50, 46, 64, 51, v=0)        # display slot
    cv.circle((74, 49), 3.5, v=0)       # arm button
    # beacon light with blink rays
    cv.rect(60, 30, 68, 40, r=1)
    cv.circle((64, 27), 7)
    for da in (-50, 0, 50):
        g = frame((64, 27), -90 + da)
        cv.stroke([g(12), g(21)], 6)
    save_icon(cv, "icon_charge.png")


def figure(cv, head, limbs, torso_w=14, limb_w=11, head_r=10):
    for pts, w in limbs:
        cv.stroke(pts, w)
    cv.circle(head, head_r)


def chevron(cv, cx, cy, half_w, h, w, up=True):
    s = -1 if up else 1
    cv.stroke([(cx - half_w, cy - s * h / 2), (cx, cy + s * h / 2), (cx + half_w, cy - s * h / 2)], w)


def icon_sprint():
    cv = Canvas(128, 128)
    figure(cv, (80, 24), [
        ([(72, 38), (60, 60)], 14),                    # torso
        ([(72, 40), (86, 50), (98, 44)], 10),          # front arm
        ([(70, 40), (56, 36), (46, 44)], 10),          # back arm
        ([(60, 60), (78, 66), (76, 82)], 11),          # front leg
        ([(60, 60), (50, 76), (34, 74)], 11),          # back leg, heel kicked up
    ])
    chevron(cv, 64, 94, 17, 8, 7, up=True)
    chevron(cv, 64, 105, 17, 8, 7, up=True)
    save_icon(cv, "icon_sprint.png")


def icon_jump():
    cv = Canvas(128, 128)
    figure(cv, (64, 20), [
        ([(64, 36), (64, 60)], 14),                    # torso
        ([(61, 38), (48, 31), (42, 20)], 10),          # arm L up
        ([(67, 38), (80, 31), (86, 20)], 10),          # arm R up
        ([(64, 60), (50, 68), (54, 82)], 11),          # leg L tucked
        ([(64, 60), (78, 68), (74, 82)], 11),          # leg R tucked
    ])
    cv.stroke([(38, 110), (90, 110)], 8)               # ground
    chevron(cv, 64, 96, 15, 8, 7, up=True)
    save_icon(cv, "icon_jump.png")


def icon_crouch():
    cv = Canvas(128, 128)
    figure(cv, (74, 30), [
        ([(66, 46), (54, 70)], 14),                    # torso bent forward
        ([(66, 48), (80, 58), (92, 54)], 10),          # arm forward
        ([(54, 70), (76, 74), (74, 96)], 11),          # front leg (foot planted)
        ([(54, 70), (44, 96), (26, 96)], 11),          # back leg (knee down)
    ])
    cv.stroke([(18, 110), (100, 110)], 8)              # ground
    save_icon(cv, "icon_crouch.png")


def icon_scope():
    cv = Canvas(128, 128)
    c = (64, 64)
    cv.ring(c, 50, 11)
    for ang in (0, 90, 180, 270):
        f = frame(c, ang)
        cv.stroke([f(18), f(42)], 9, caps=False)     # thick duplex posts
        cv.stroke([f(7), f(20)], 4, caps=False)      # thin inner crosshair
    cv.circle(c, 3.5)
    save_icon(cv, "icon_scope.png")


def icon_knife():
    cv = Canvas(128, 128)
    f = frame((24, 104), -45)
    # pommel + handle
    cv.poly(rounded([f(0, -9), f(7, -9), f(7, 9), f(0, 9)], 3))
    cv.poly(rounded([f(5, -7.5), f(34, -7.5), f(34, 7.5), f(5, 7.5)], 2))
    for t in (13, 20, 27):
        cv.stroke([f(t, -9), f(t, 9)], 3, v=0, caps=False)
    # guard
    cv.poly(rounded([f(34, -16), f(41, -16), f(41, 16), f(34, 16)], 3))
    # blade: spine on the -s side, clip point, curved belly
    blade = [f(43, -8), f(78, -8), f(104, -1.5)]
    belly = []
    for k in range(13):
        u = k / 12
        t = 104 - u * 34
        s = -1.5 + (9.5 - -1.5) * (1 - (1 - u) ** 2.2)
        belly.append(f(t, s))
    blade += belly + [f(43, 9.5)]
    cv.poly(blade)
    cv.stroke([f(48, -2), f(74, -2)], 3, v=0)  # fuller
    save_icon(cv, "icon_knife.png")


def icon_up():
    cv = Canvas(128, 128)
    chevron(cv, 64, 46, 34, 26, 12, up=True)
    chevron(cv, 64, 80, 34, 26, 12, up=True)
    save_icon(cv, "icon_up.png")


def icon_down():
    cv = Canvas(128, 128)
    chevron(cv, 64, 48, 34, 26, 12, up=False)
    chevron(cv, 64, 82, 34, 26, 12, up=False)
    save_icon(cv, "icon_down.png")


def icon_exit():
    cv = Canvas(128, 128)
    cv.stroke([(30, 30), (98, 98)], 14)
    cv.stroke([(98, 30), (30, 98)], 14)
    save_icon(cv, "icon_exit.png")


def icon_rifle():
    cv = Canvas(128, 64)
    # stock
    cv.poly([(4, 22), (12, 21), (32, 24), (32, 34), (12, 38), (6, 42), (4, 42)])
    # receiver + top rail + rear sight
    cv.rect(30, 20, 78, 34, r=1)
    cv.rect(38, 16, 74, 20)
    cv.poly([(42, 16), (44, 11), (50, 11), (52, 16)])
    # handguard + gas block / front sight
    cv.rect(76, 21, 104, 32, r=1)
    cv.poly([(95, 21), (97, 13), (101, 13), (102, 21)])
    # barrel + muzzle brake
    cv.rect(102, 24, 117, 28)
    cv.rect(116, 22.5, 124, 29.5, r=1)
    # pistol grip
    cv.poly([(43, 34), (53, 34), (50, 50), (40, 49)])
    # trigger guard
    cv.stroke([(52, 34), (54, 39), (61, 39)], 2.5, caps=False)
    # magazine (curved forward)
    cv.poly([(58, 34), (68, 34), (73, 48), (72, 54), (63, 56), (60, 46)])
    # handguard vents
    for x in (82, 88):
        cv.rect(x, 25, x + 4, 28, v=0)
    save_icon(cv, "icon_rifle.png", pad=4, note="side view, muzzle right")


def icon_pistol():
    cv = Canvas(128, 64)
    # slide with rear sight and front sight
    cv.poly([(34, 14), (98, 14), (100, 17), (100, 27), (34, 27)])
    cv.rect(36, 11, 41, 14)
    cv.rect(92, 11.5, 96, 14)
    # serrations
    for x in (40, 44, 48):
        cv.rect(x, 16, x + 2, 24, v=0)
    # frame / dust cover
    cv.rect(36, 27, 96, 34)
    # grip (raked back)
    cv.poly(rounded([(38, 30), (58, 30), (54, 58), (34, 58), (32, 54)], 2))
    # trigger guard
    cv.stroke([(58, 33), (60, 42), (72, 42), (76, 34)], 4, caps=False)
    cv.stroke([(62, 33), (63, 38)], 2.5)  # trigger
    save_icon(cv, "icon_pistol.png", pad=4, note="side view, muzzle right")


def emblem_amber():
    cv = Canvas(128, 128)
    # central shield/head pointing down
    cv.poly(rounded([(52, 30), (76, 30), (76, 66), (64, 92), (52, 66)], 2))
    cv.poly([(57, 30), (64, 20), (71, 30)])  # crest
    # three feathers per wing, longest on top, angled up-outward
    for side in (-1, 1):
        for i in range(3):
            y0 = 40 + i * 15
            inner_x = 64 + side * 16
            length = 40 - i * 9
            rise = 14 - i * 3
            th = 10
            outer_x = inner_x + side * length
            cv.poly([
                (inner_x, y0 + th + 2 * i),
                (inner_x, y0 + 2 * i),
                (outer_x, y0 - rise),
                (outer_x - side * 6, y0 - rise + th),
            ])
    # cut the head away from wings
    for side in (-1, 1):
        x = 64 + side * 14
        cv.stroke([(x, 34), (x, 86)], 3, v=0, caps=False)
    # V chevron below
    cv.stroke([(38, 92), (64, 110), (90, 92)], 9)
    save_icon(cv, "emblem_amber.png", pad=8, note="white, tint amber in game")


def emblem_teal():
    cv = Canvas(128, 128)
    # centre spearhead
    cv.poly([(64, 8), (76, 30), (71, 76), (64, 86), (57, 76), (52, 30)])
    cv.stroke([(64, 30), (64, 70)], 3, v=0, caps=False)  # blade ridge
    # side prongs curving outward to points
    for side in (-1, 1):
        sx = lambda x: 64 + side * (x - 64)  # noqa: E731
        cv.poly([
            (sx(38), 22),           # tip
            (sx(48), 38),
            (sx(47), 64),
            (sx(58), 82),
            (sx(56), 92),
            (sx(38), 76),
            (sx(36), 56),
        ])
    # collar + shaft
    cv.rect(46, 88, 82, 96, r=2)
    cv.rect(59, 96, 69, 116, r=2)
    save_icon(cv, "emblem_teal.png", pad=8, note="white, tint teal in game")


# ---------------------------------------------------------------------------
# equipment flow (EQUIPMENT_SPEC.md): buttons, power diamonds, cards, chip
# ---------------------------------------------------------------------------
#
# "Tintable" sprites with a dark body bake the body as graphite and the
# accent parts as white: ImageColor3 multiplies, so the white turns the tint
# colour while the graphite stays near-black.

def vgrad(w, h, top, bottom, y0=0.0, y1=None):
    """4x RGB image with a vertical gradient from top (at y0) to bottom (at y1), 1x units."""
    y1 = h if y1 is None else y1
    W, H = w * S, h * S
    col = Image.new("RGB", (1, H))
    px = col.load()
    for y in range(H):
        t = max(0.0, min(1.0, (y / S - y0) / max(1e-6, y1 - y0)))
        px[0, y] = tuple(int(round(top[i] + (bottom[i] - top[i]) * t)) for i in range(3))
    return col.resize((W, H), Image.NEAREST)


def blurred(mask4x, radius_1x):
    return mask4x.filter(ImageFilter.GaussianBlur(radius_1x * S))


def gain(mask, k):
    return mask.point(lambda v: min(255, int(v * k)))


def make_round_button():
    w = h = 256
    c = (128, 128)
    disc = Canvas(w, h).circle(c, 124).m
    edge = Canvas(w, h).ring(c, 124, 2.5).m
    rim = Canvas(w, h).ring(c, 120, 4).m
    save(compose(w, h, [
        (disc, GRAPHITE, 190),
        (edge, (0, 0, 0), 110),
        (rim, BORDER, 190),
    ]), "round_button.png", note="dark translucent disc, thin light rim (r 116-120 of 128); icon ~45%, label below")
    ring = Canvas(w, h).ring(c, 124, 10).m
    save(compose(w, h, [(ring, WHITE, 255)]), "round_button_ring.png",
         note="white ring r 114-124, covers round_button's rim; tint orange (active) or white (pressed)")


def make_fire_ring():
    w = h = 512
    c = (256, 256)
    glow = gain(blurred(Canvas(w, h).ring(c, 240, 18).m, 7), 0.55)
    disc = Canvas(w, h).circle(c, 232).m
    ring = Canvas(w, h).ring(c, 240, 22).m
    fine = Canvas(w, h).ring(c, 206, 2.5).m
    save(compose(w, h, [
        (glow, WHITE, 255),
        (disc, GRAPHITE, 205),
        (ring, WHITE, 255),
        (fine, WHITE, 45),
    ]), "fire_ring.png",
        note="graphite disc + bold white ring (r 218-240) + soft glow; ImageColor3 #FF7A1A tints the ring, disc stays dark")


def diamond_pts(c, half):
    return [(c[0], c[1] - half), (c[0] + half, c[1]), (c[0], c[1] + half), (c[0] - half, c[1])]


POWER_DIAMOND_HALF = 98  # vertices 30 px in from each edge of the 256 canvas


def make_power_diamond():
    w = h = 256
    c = (128, 128)
    pts = diamond_pts(c, POWER_DIAMOND_HALF)
    outer, inner = framed(w, h, pts, border=9, radius=14)
    band = ring_mask(outer, inner)
    edge_o, edge_i = framed(w, h, diamond_pts(c, POWER_DIAMOND_HALF + 2.5), border=2.5, radius=15)
    edge = ring_mask(edge_o, edge_i)
    hi_o, hi_i = framed(w, h, offset_convex(pts, 15), border=1.5, radius=6)
    hi = ring_mask(hi_o, hi_i)
    fill = vgrad(w, h, (0x2A, 0x2E, 0x36), (0x12, 0x14, 0x19), 30, 226)
    save(compose(w, h, [
        (edge, (0, 0, 0), 130),
        (inner, fill, 240),
        (hi, WHITE, 38),
        (band, WHITE, 255),
    ]), "power_diamond.png",
        note="dark fill + white 9px border; tint per power (Pulse amber, Slam cyan, Dash violet, Erupt orange); "
             "diamond spans 28-228")
    glow_src = Canvas(w, h).poly(rounded(diamond_pts(c, POWER_DIAMOND_HALF + 2), 14)).m
    glow = gain(blurred(glow_src, 9), 1.35)
    hole = Canvas(w, h).poly(rounded(diamond_pts(c, POWER_DIAMOND_HALF - 12), 8)).m
    glow = ImageChops.subtract(glow, hole)
    save(compose(w, h, [(glow, WHITE, 255)]), "power_diamond_glow.png",
         note="soft white glow; same size/position as power_diamond, layer behind it; tint per power (ACTIVE)")


def make_power_ring():
    """WINDUP / COOLDOWN progress ring (ITEM_BUILD_GUIDE.md 3.4): a white band that hugs the power
    diamond's outline, in the same 256 frame as power_diamond.png. It sits 2 px past the diamond's
    vertices and 13 px deep, so it covers the 9 px border with a little to spare. ControlsController
    lays two copies over the diamond, each clipped to one half of the holder, and sweeps them clockwise
    from the top with a hard-edged UIGradient transparency."""
    w = h = 256
    c = (128, 128)
    outer, inner = framed(w, h, diamond_pts(c, POWER_DIAMOND_HALF + 2), border=13, radius=15)
    save(compose(w, h, [(ring_mask(outer, inner), WHITE, 255)]), "power_ring.png",
         note="white ring hugging power_diamond's outline (same frame, vertices at 28/228, 13px deep); "
              "tint per power; two half-clipped copies swept clockwise from the top by UIGradient (WINDUP / COOLDOWN)")


def make_slot_cards():
    w, h, ch = 96, 72, 9
    pts = [(ch, 0), (w - ch, 0), (w, ch), (w, h - ch), (w - ch, h), (ch, h), (0, h - ch), (0, ch)]
    sc = [14, 14, 82, 58]
    outer, inner = framed(w, h, pts, border=2, radius=3)
    band = ring_mask(outer, inner)
    fill = vgrad(w, h, (0x22, 0x25, 0x2C), (0x16, 0x18, 0x1E))
    save(compose(w, h, [(outer, fill, 225), (band, BORDER, 120)]), "slot_card.png", slice_center=sc,
         note="quickbar slot, 9-slice")
    outer_a, inner_a = framed(w, h, pts, border=3, radius=3)
    band_a = ring_mask(outer_a, inner_a)
    glow_o, glow_i = framed(w, h, offset_convex(pts, 3), border=3, radius=1)
    glow = ring_mask(glow_o, glow_i)
    save(compose(w, h, [(outer_a, fill, 235), (glow, ORANGE, 55), (band_a, ORANGE, 255)]),
         "slot_card_active.png", slice_center=sc, note="active slot, orange 3px border baked, 9-slice")


def make_team_card():
    w, h, ch = 256, 192, 16
    m, mb = 10, 14  # margins: sides/top, bottom (room for the drop shadow)
    pts = [(m + ch, m), (w - m - ch, m), (w - m, m + ch), (w - m, h - mb - ch), (w - m - ch, h - mb),
           (m + ch, h - mb), (m, h - mb - ch), (m, m + ch)]
    shadow_pts = [(x, y + 4) for x, y in pts]
    shadow = gain(blurred(Canvas(w, h).poly(rounded(shadow_pts, 3)).m, 4), 1.0)
    outer, inner = framed(w, h, pts, border=4, radius=3)
    band = ring_mask(outer, inner)
    sep_o, sep_i = framed(w, h, offset_convex(pts, 4), border=2, radius=2)
    sep = ring_mask(sep_o, sep_i)
    hi_o, hi_i = framed(w, h, offset_convex(pts, 10), border=1.5, radius=1)
    hi = ring_mask(hi_o, hi_i)
    fill = vgrad(w, h, (0xF4, 0xF4, 0xF4), (0xB4, 0xB4, 0xB4), m, h - mb)
    sheen = Canvas(w, h).poly(offset_convex(pts, 6)).m
    sheen = ImageChops.multiply(sheen, Canvas(w, h).rect(0, 0, w, m + 44).m)
    sheen = blurred(sheen, 6)
    save(compose(w, h, [
        (shadow, (0, 0, 0), 120),
        (outer, fill, 255),
        (sheen, WHITE, 70),
        (sep, (0x80, 0x80, 0x80), 150),
        (hi, WHITE, 120),
        (band, WHITE, 255),
    ]), "team_card.png", slice_center=[32, 32, 224, 156],
        note="white, clipped corners, baked drop shadow; tint red/blue via ImageColor3; 9-slice, "
             "use SliceScale ~0.5 for cards under ~160 px wide")


def make_credit_chip():
    w = h = 128
    c = (64, 64)
    oct_pts = lambda R: regular(c[0], c[1], R, 8, 22.5)  # noqa: E731  flat top/bottom
    brass = vgrad(w, h, (0xF6, 0xD4, 0x7E), (0x9C, 0x67, 0x22), 6, 122)
    brass_txt = vgrad(w, h, (0xFF, 0xE0, 0x92), (0xC0, 0x84, 0x30), 40, 88)
    face_col = vgrad(w, h, (0x33, 0x36, 0x3D), (0x15, 0x17, 0x1B), 18, 110)
    edge = Canvas(w, h).poly_exact(rounded(oct_pts(63), 2)).m
    rim = Canvas(w, h).poly_exact(rounded(oct_pts(61), 2)).m
    groove = Canvas(w, h).poly_exact(oct_pts(50)).m
    face = Canvas(w, h).poly_exact(oct_pts(47.5)).m
    # rim bevel: a light line just inside the outer edge, top half brighter
    bev_o = Canvas(w, h).poly_exact(rounded(oct_pts(59.5), 2)).m
    bev_i = Canvas(w, h).poly_exact(rounded(oct_pts(57.5), 2)).m
    bevel = ImageChops.multiply(ring_mask(bev_o, bev_i), Canvas(w, h).rect(0, 0, w, 64).m)

    # "CR" in chamfered block letters
    t = Canvas(w, h)
    top, bot, sw = 45, 83, 9.5
    # C
    cx0, cx1, cc = 30, 61, 9
    cpts = lambda x0, y0, x1, y1, k: [(x0 + k, y0), (x1 - k, y0), (x1, y0 + k), (x1, y1 - k),  # noqa: E731
                                      (x1 - k, y1), (x0 + k, y1), (x0, y1 - k), (x0, y0 + k)]
    t.poly_exact(cpts(cx0, top, cx1, bot, cc))
    t.poly_exact(cpts(cx0 + sw, top + sw, cx1 - sw * 0.2, bot - sw, cc * 0.45), v=0)
    t.rect(cx1 - sw - 1, top + sw + 3, cx1 + 1, bot - sw - 3, v=0)
    # R
    rx0, rx1 = 67, 98
    bowl_b = 69
    hs = 8  # bowl's horizontal strokes: a little thinner than the stems so the counter stays open
    t.rect(rx0, top, rx0 + sw, bot)
    t.poly_exact([(rx0, top), (rx1 - 8, top), (rx1, top + 8), (rx1, bowl_b - 8), (rx1 - 8, bowl_b), (rx0, bowl_b)])
    t.poly_exact([(rx0 + sw, top + hs), (rx1 - sw - 3, top + hs), (rx1 - sw, top + hs + 3),
                  (rx1 - sw, bowl_b - hs - 2), (rx1 - sw - 2, bowl_b - hs), (rx0 + sw, bowl_b - hs)], v=0)
    t.poly_exact([(rx1 - 19, bowl_b - 1), (rx1 - 9.5, bowl_b - 1), (rx1 + 0.5, bot), (rx1 - 9.5, bot)])

    # triple notch cut into the bottom rim
    notch = Canvas(w, h)
    for x in (58.5, 64, 69.5):
        notch.rect(x - 1.4, 111, x + 1.4, 119.5, r=0.6)

    save(compose(w, h, [
        (edge, (0x14, 0x10, 0x0A), 255),
        (rim, brass, 255),
        (bevel, (0xFF, 0xF0, 0xC0), 110),
        (groove, (0x4A, 0x31, 0x10), 255),
        (face, face_col, 255),
        (t.m, brass_txt, 255),
        (notch.m, (0x3A, 0x26, 0x0C), 230),
    ]), "credit_chip.png", note="octagonal brass CR token, graphite face, colours baked (do not tint)")


# power icons ---------------------------------------------------------------

def taper(cv, a, b, w0, w1):
    """Filled quad from a (width w0) to b (width w1)."""
    ang = math.degrees(math.atan2(b[1] - a[1], b[0] - a[0]))
    f = frame(a, ang)
    L = math.hypot(b[0] - a[0], b[1] - a[1])
    cv.poly([f(0, -w0 / 2), f(L, -w1 / 2), f(L, w1 / 2), f(0, w0 / 2)])
    if w1 > 0:
        cv.circle(b, w1 / 2)


def icon_power_pulse():
    cv = Canvas(128, 128)
    pts = [(36, 64), (44, 52), (52, 80), (61, 20), (70, 108), (79, 38), (87, 74), (93, 58), (98, 64)]
    cv.stroke(pts, 8.5)
    taper(cv, (6, 64), (36, 64), 0, 8.5)
    taper(cv, (122, 64), (98, 64), 0, 8.5)
    save_icon(cv, "icon_power_pulse.png", pad=4, note="Kinetic Pulse waveform, white")


def crystal(cv, base, ang, L, hw, facet=True, v=255, grow=0.0):
    f = frame(base, ang)
    g = grow
    cv.poly([f(-g, 0), f(L * 0.16, -hw - g), f(L * 0.68, -hw - g), f(L + g * 1.6, 0), f(L * 0.68, hw + g),
             f(L * 0.16, hw + g)], v=v)
    if facet and v:
        cv.stroke([f(L * 0.2, hw * 0.12), f(L * 0.86, hw * 0.12)], max(2.2, hw * 0.22), v=0, caps=False)


def icon_power_slam():
    cv = Canvas(128, 128)
    # side crystals first, then a cut-out gap so the centre spike stays separate at 40 px
    crystal(cv, (50, 110), -90 - 40, 66, 11)
    crystal(cv, (78, 110), -90 + 40, 66, 11)
    crystal(cv, (64, 114), -90, 102, 14.5, v=0, grow=4.5)
    crystal(cv, (64, 114), -90, 102, 14.5)
    for p, r in (((16, 44), 5.5), ((112, 44), 5.5), ((10, 90), 4), ((118, 90), 4)):
        cv.poly(diamond_pts(p, r))
    save_icon(cv, "icon_power_slam.png", pad=6, note="Glacial Slam ice crystals, white")


def icon_power_dash():
    cv = Canvas(128, 128)
    d, wdt, y0, y1 = 32, 24, 24, 104
    for x in (14, 60):
        cv.poly_exact([(x, y0), (x + wdt, y0), (x + wdt + d, 64), (x + wdt, y1), (x, y1), (x + d, 64)])
    save_icon(cv, "icon_power_dash.png", note="Shadow Dash double chevron, white")


def icon_power_erupt():
    cv = Canvas(128, 128)
    # three rock spikes: (left, right, base y, tip, shoulder-left y, shoulder-right y)
    # jagged spikes: wide base, leaning shoulders, off-centre point (reads as rock, not a tower)
    rocks = [
        [(14, 97), (18, 70), (26, 58), (31, 40), (40, 60), (46, 97)],
        [(44, 97), (48, 50), (56, 30), (63, 8), (72, 28), (80, 46), (84, 97)],
        [(82, 97), (88, 64), (98, 44), (104, 62), (112, 72), (114, 97)],
    ]
    # centre spike last, with a cut-out outline so neighbours stay separated at 40 px
    for pts in (rocks[0], rocks[2], rocks[1]):
        cv.stroke(pts + [pts[0]], 7, v=0, caps=False)
        cv.poly(pts)
    # glowing fissures in the rocks
    cv.stroke([(63, 24), (59, 42), (67, 56), (61, 74), (65, 88)], 4, v=0, caps=False)
    cv.stroke([(31, 56), (27, 70), (33, 84)], 3.5, v=0, caps=False)
    cv.stroke([(99, 58), (103, 72), (97, 86)], 3.5, v=0, caps=False)
    # cracked ground slab
    cv.rect(10, 97, 118, 103, r=1)
    cv.stroke([(10, 112), (22, 106), (33, 114)], 4.5)
    cv.stroke([(44, 108), (56, 116), (66, 108), (78, 114)], 4.5)
    cv.stroke([(91, 114), (104, 106), (118, 112)], 4.5)
    save_icon(cv, "icon_power_erupt.png", pad=6, note="Magma Eruption rock spikes, white")


# general icons ---------------------------------------------------------------

def icon_cart():
    cv = Canvas(128, 128)
    cv.stroke([(14, 26), (28, 26), (41, 82), (96, 82)], 9)
    cv.poly(rounded([(32, 37), (112, 37), (101, 71), (40, 71)], 3))
    for x in (56, 72, 88):
        cv.stroke([(x, 44), (x - 1, 64)], 4, v=0, caps=False)
    cv.circle((48, 99), 9)
    cv.circle((92, 99), 9)
    save_icon(cv, "icon_cart.png", note="shop cart, white")


def icon_podium():
    cv = Canvas(128, 128)
    cv.rect(47, 30, 81, 104, r=2)          # 1st
    cv.rect(13, 56, 45, 104, r=2)          # 2nd
    cv.rect(83, 70, 115, 104, r=2)         # 3rd
    # digits cut out
    cv.stroke([(59, 48), (66, 42), (66, 72)], 6, v=0)
    cv.stroke(arc_pts((29, 74), 6.5, 195, 375, 24) + [(22.5, 94), (35.5, 94)], 5, v=0)
    cv.stroke(arc_pts((99, 85), 5.5, 200, 450, 24), 5, v=0)
    cv.stroke(arc_pts((99, 96), 5.5, 270, 520, 24), 5, v=0)
    save_icon(cv, "icon_podium.png", note="scoreboard (hold to peek), white")


def icon_wallet():
    cv = Canvas(128, 128)
    # bill peeking out of the top
    cv.poly([(30, 34), (82, 14), (92, 34)])
    cv.stroke([(26, 37), (100, 37)], 7, v=0, caps=False)
    cv.rect(12, 38, 106, 108, r=11)
    # clasp tab
    cv.rect(62, 56, 122, 92, r=11, v=0)
    cv.rect(68, 61, 116, 87, r=8)
    cv.circle((84, 74), 6, v=0)
    save_icon(cv, "icon_wallet.png", note="wallet, white")


def icon_check():
    cv = Canvas(128, 128)
    cv.stroke([(22, 66), (52, 96), (106, 34)], 17)
    save_icon(cv, "icon_check.png", note="white")


def icon_lock():
    cv = Canvas(128, 128)
    cv.stroke([(40, 62)] + arc_pts((64, 44), 24, 180, 360, 32) + [(88, 62)], 11, caps=False)
    cv.rect(26, 58, 102, 114, r=10)
    cv.circle((64, 80), 8.5, v=0)
    cv.poly([(60, 82), (68, 82), (70, 100), (58, 100)], v=0)
    save_icon(cv, "icon_lock.png", note="white")


def icon_melee():
    cv = Canvas(128, 128)
    f = frame((18, 110), -45)
    cv.circle(f(3), 9.5)                                        # pommel
    cv.poly(rounded([f(4, -8), f(36, -8), f(36, 8), f(4, 8)], 3))  # grip
    for t in (14, 21, 28):
        cv.stroke([f(t, -9), f(t, 9)], 3, v=0, caps=False)
    cv.poly(rounded([f(37, -17), f(44, -17), f(44, 17), f(37, 17)], 3))  # guard
    # blade: straight spine (-s side) with a clip, edge (+s) sweeping up to the point
    blade = [f(46, -9), f(84, -9), f(92, -12), f(116, 0)]
    for k in range(1, 13):
        u = k / 12
        t = 116 - u * 38
        s = 0 + 11 * (1 - (1 - u) ** 2.4)
        blade.append(f(t, s))
    blade.append(f(46, 11))
    cv.poly(blade)
    # spine serrations near the guard
    for t in (52, 60, 68):
        cv.poly([f(t - 3, -10), f(t + 3, -10), f(t, -5.5)], v=0)
    cv.stroke([f(52, 2), f(84, 2)], 3, v=0)                    # fuller
    save_icon(cv, "icon_melee.png", note="combat knife, diagonal, white")


def icon_fire_bolt():
    cv = Canvas(128, 128)
    # main spear: long thin tail widening into a barbed head pointing right
    cv.poly([(6, 62.5), (68, 57.5), (72, 49), (120, 64), (72, 79), (68, 70.5), (6, 65.5)])
    # swept fins above and below: blades with a barb, tips pointing forward
    for sy in (1, -1):
        y = lambda v: 64 + sy * (v - 64)  # noqa: E731
        cv.poly([(40, y(51)), (72, y(36)), (69, y(28)), (98, y(17)), (84, y(42)), (48, y(56))])
    save_icon(cv, "icon_fire_bolt.png", pad=6, note="FIRE glyph, white")


def icon_gadget():
    cv = Canvas(128, 128)
    cv.rect(24, 24, 104, 104, r=12)
    cv.rect(35, 35, 93, 93, r=6, v=0)
    cv.rect(47, 47, 81, 81, r=4)
    for k in (46, 64, 82):
        cv.rect(k - 4, 10, k + 4, 22, r=2)
        cv.rect(k - 4, 106, k + 4, 118, r=2)
        cv.rect(10, k - 4, 22, k + 4, r=2)
        cv.rect(106, k - 4, 118, k + 4, r=2)
    save_icon(cv, "icon_gadget.png", pad=8, note="gadget slot, white")


def icon_plus():
    cv = Canvas(128, 128)
    cv.stroke([(26, 64), (102, 64)], 18)
    cv.stroke([(64, 26), (64, 102)], 18)
    save_icon(cv, "icon_plus.png", note="health / add, white")


def ellipse_pts(c, rx, ry, a0, a1, n=72):
    return [(c[0] + rx * math.cos(math.radians(a0 + (a1 - a0) * k / n)),
             c[1] + ry * math.sin(math.radians(a0 + (a1 - a0) * k / n))) for k in range(n + 1)]


def icon_rotate():
    cv = Canvas(128, 128)
    # a solid isometric cube on a turntable orbit with an arrow
    c = (64, 44)
    e = 30  # cube edge (screen)
    top = [(c[0], c[1] - e * 0.5), (c[0] + e * 0.87, c[1]), (c[0], c[1] + e * 0.5), (c[0] - e * 0.87, c[1])]
    cube = [top[0], top[1], (top[1][0], top[1][1] + e), (top[2][0], top[2][1] + e),
            (top[3][0], top[3][1] + e), top[3]]
    cv.poly(cube)
    cv.stroke([top[3], top[2], top[1]], 3.5, v=0, caps=False)
    cv.stroke([top[2], (top[2][0], top[2][1] + e)], 3.5, v=0, caps=False)
    oc = (64, 88)
    rx, ry = 50, 17
    a0, a1 = 150, 434  # front-left, round the back (behind the cube), ending front-right
    pts = ellipse_pts(oc, rx, ry, a0, a1 - 14)
    # the back of the orbit passes behind the cube: skip points hidden by it
    vis = [p for p in pts if not (p[1] < oc[1] and abs(p[0] - 64) < e * 0.87 + 5)]
    # split at the hidden gap
    segs, cur = [], []
    for p in pts:
        if p in vis:
            cur.append(p)
        elif cur:
            segs.append(cur)
            cur = []
    if cur:
        segs.append(cur)
    for sgm in segs:
        if len(sgm) > 1:
            cv.stroke(sgm, 8)
    ea = math.radians(a1 - 14)
    end = (oc[0] + rx * math.cos(ea), oc[1] + ry * math.sin(ea))
    tx, ty = -rx * math.sin(ea), ry * math.cos(ea)
    f = frame(end, math.degrees(math.atan2(ty, tx)))
    cv.poly([f(20, 0), f(-3, -13), f(-3, 13)])
    save_icon(cv, "icon_rotate.png", pad=8, note="armory preview rotate, white")


def icon_zoom():
    cv = Canvas(128, 128)
    c = (54, 54)
    cv.ring(c, 38, 11)
    cv.stroke([(84, 84), (108, 108)], 16)
    cv.stroke([(38, 54), (70, 54)], 9)
    cv.stroke([(54, 38), (54, 70)], 9)
    save_icon(cv, "icon_zoom.png", note="white")


def icon_reset():
    cv = Canvas(128, 128)
    c = (64, 68)
    # one counter-clockwise arc (y-down: decreasing angle), gap upper-left, head at the top pointing left
    arrow_arc(cv, c, 40, 565, 282, ICON_STROKE, head_len=26, head_w=34)
    save_icon(cv, "icon_reset.png", note="counter-clockwise restart, white")


# ---------------------------------------------------------------------------
# contact sheet
# ---------------------------------------------------------------------------

def tinted(im, rgb):
    """ImageColor3-style multiply tint."""
    r, g, b, a = im.split()
    r = r.point(lambda v: v * rgb[0] // 255)
    g = g.point(lambda v: v * rgb[1] // 255)
    b = b.point(lambda v: v * rgb[2] // 255)
    return Image.merge("RGBA", (r, g, b, a))


def sized(im, w, h=None):
    h = w if h is None else h
    return im.resize((w, h), Image.LANCZOS)


def nine_slice(im, sc, w, h):
    """Roblox ScaleType.Slice at SliceScale 1: corners fixed, edges and centre stretched."""
    x0, y0, x1, y1 = sc
    W, H = im.size
    xs_src = [0, x0, x1, W]
    ys_src = [0, y0, y1, H]
    xs_dst = [0, x0, w - (W - x1), w]
    ys_dst = [0, y0, h - (H - y1), h]
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    for i in range(3):
        for j in range(3):
            box = (xs_src[i], ys_src[j], xs_src[i + 1], ys_src[j + 1])
            dw, dh = xs_dst[i + 1] - xs_dst[i], ys_dst[j + 1] - ys_dst[j]
            if dw > 0 and dh > 0 and box[2] > box[0] and box[3] > box[1]:
                out.paste(im.crop(box).resize((dw, dh), Image.BILINEAR), (xs_dst[i], ys_dst[j]))
    return out


def assembled_preview(lib):
    """One row showing the new equipment sprites assembled at phone sizes."""
    get = lambda n: lib[n]  # noqa: E731
    row = Image.new("RGBA", (1370, 150), (0, 0, 0, 0))
    x = 0

    def put(im, px, py):
        row.alpha_composite(im, (int(px), int(py)))

    # round buttons: normal, active (orange ring), with icons
    for icon, active in (("icon_crosshair.png", False), ("icon_reload.png", False), ("icon_melee.png", True)):
        put(sized(get("round_button.png"), 64), x, 20)
        if active:
            put(tinted(sized(get("round_button_ring.png"), 64), ORANGE), x, 20)
        put(sized(get(icon), 28), x + 18, 31)
        x += 72
    # fire
    put(tinted(sized(get("fire_ring.png"), 104), ORANGE), x, 0)
    put(sized(get("icon_fire_bolt.png"), 40), x + 32, 26)
    x += 112
    # power diamonds, one with glow (ACTIVE)
    powers = (("icon_power_pulse.png", (0xFF, 0xB0, 0x2E)), ("icon_power_slam.png", (0x4C, 0xE4, 0xF0)),
              ("icon_power_dash.png", (0xB0, 0x6C, 0xFF)), ("icon_power_erupt.png", (0xFF, 0x6A, 0x24)))
    for k, (icon, col) in enumerate(powers):
        if k == 2:
            put(tinted(sized(get("power_diamond_glow.png"), 96), col), x, 8)
        put(tinted(sized(get("power_diamond.png"), 96), col), x, 8)
        put(tinted(sized(get(icon), 36), (min(255, col[0] + 60), min(255, col[1] + 60), min(255, col[2] + 60))),
            x + 30, 38)
        x += 92
    x += 8
    # quickbar slot cards
    sc = [14, 14, 82, 58]
    for k, icon in enumerate(("icon_rifle.png", "icon_pistol.png", "icon_melee.png", "icon_gadget.png")):
        card = nine_slice(get("slot_card_active.png" if k == 0 else "slot_card.png"), sc, 72, 56)
        put(card, x, 36)
        ic = get(icon)
        s = 26 / ic.size[1]
        ic = ic.resize((max(1, round(ic.size[0] * s)), 26), Image.LANCZOS)
        if ic.size[0] > 60:
            ic = ic.resize((60, round(26 * 60 / ic.size[0])), Image.LANCZOS)
        put(ic, x + (72 - ic.size[0]) // 2, 36 + (56 - ic.size[1]) // 2)
        if k == 0:
            put(sized(get("icon_check.png"), 14), x + 54, 40)
        x += 76
    x += 6
    # team cards
    for col in ((0xD3, 0x2A, 0x2A), (0x1F, 0x5F, 0xE0)):
        put(tinted(nine_slice(get("team_card.png"), [32, 32, 224, 156], 140, 112), col), x, 18)
        x += 144
    # credit chip at HUD sizes
    put(sized(get("credit_chip.png"), 40), x, 4)
    put(sized(get("credit_chip.png"), 24), x + 44, 12)
    put(sized(get("credit_chip.png"), 64), x, 70)
    return row


def contact_sheet():
    files = [e["file"] for e in MANIFEST]
    imgs = [(f, Image.open(OUT / f).convert("RGBA")) for f in files]
    imgs.sort(key=lambda t: -t[1].size[1])
    try:
        font = ImageFont.load_default(size=12)
    except TypeError:
        font = ImageFont.load_default()
    bg = (0x3A, 0x3D, 0x42, 255)
    W = 1400
    pad = 14
    x = y = pad
    row_h = 0
    placements = []
    for name, im in imgs:
        tw, th = im.size
        cell_w = max(tw, 110)
        if x + cell_w > W - pad:
            x = pad
            y += row_h + 22 + pad
            row_h = 0
        placements.append((name, im, x, y))
        x += cell_w + pad
        row_h = max(row_h, th)
    y += row_h + 22 + pad
    # 40px icon readability row
    icons = [(n, im) for n, im in imgs if n.startswith(("icon_", "emblem_", "credit_"))]
    row40_y = y + 18
    rows40 = [[]]
    rx = pad
    for name, im in icons:
        wv = round(im.size[0] * 40 / im.size[1])
        if rx + wv > W - pad:
            rows40.append([])
            rx = pad
        rows40[-1].append((name, im))
        rx += wv + 12
    asm = assembled_preview(dict(imgs))
    asm_y = row40_y + len(rows40) * 52 + 28
    H = asm_y + asm.size[1] + pad
    sheet = Image.new("RGBA", (W, H), bg)
    sheet.alpha_composite(asm, (pad, asm_y + 18))
    d = ImageDraw.Draw(sheet)
    for name, im, px, py in placements:
        sheet.alpha_composite(im, (px, py))
        d.text((px, py + im.size[1] + 4), name.replace(".png", ""), fill=(200, 204, 210, 255), font=font)
    d.text((pad, y), "icons at 40px tall:", fill=(200, 204, 210, 255), font=font)
    for r, line in enumerate(rows40):
        px = pad
        for name, im in line:
            s = 40 / im.size[1]
            small = im.resize((max(1, round(im.size[0] * s)), 40), Image.LANCZOS)
            sheet.alpha_composite(small, (px, row40_y + r * 52))
            px += small.size[0] + 12
    d.text((pad, asm_y), "assembled as in game (tinted, 9-sliced, phone sizes):", fill=(200, 204, 210, 255),
           font=font)
    sheet.save(OUT / "_contact.png")
    print("  _contact.png")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    MANIFEST.clear()
    make_hex()
    make_fire()
    make_circles()
    make_panel()
    make_score_plate()
    make_slash()
    make_bar_fill()
    for fn in (icon_bullet, icon_crosshair, icon_reload, icon_grenade, icon_drone, icon_charge,
               icon_sprint, icon_jump, icon_crouch, icon_scope, icon_knife, icon_up, icon_down,
               icon_exit, icon_rifle, icon_pistol):
        fn()
    make_joystick()
    emblem_amber()
    emblem_teal()
    make_diamond()
    make_tick()
    # equipment flow (EQUIPMENT_SPEC.md)
    make_round_button()
    make_fire_ring()
    make_power_diamond()
    make_power_ring()
    make_slot_cards()
    make_team_card()
    make_credit_chip()
    for fn in (icon_power_pulse, icon_power_slam, icon_power_dash, icon_power_erupt,
               icon_cart, icon_podium, icon_wallet, icon_check, icon_lock, icon_melee, icon_fire_bolt,
               icon_gadget, icon_plus, icon_rotate, icon_zoom, icon_reset):
        fn()
    manifest = {
        "generator": "tools/ui/make_blackline_sprites.py",
        "supersample": S,
        "colors": {
            "graphite": "#181B22 @ 85%",
            "border": "#C9CDD4 @ 60%",
            "accent": "#FF7A1A",
        },
        "sliceCenterFormat": "[x0, y0, x1, y1] pixels (Rect.new(x0, y0, x1, y1))",
        "files": MANIFEST,
    }
    # one file entry per line keeps the manifest readable and diff-friendly
    head = json.dumps({k: v for k, v in manifest.items() if k != "files"}, indent=2)[:-2]
    rows = ",\n".join("    " + json.dumps(e) for e in MANIFEST)
    (OUT / "manifest.json").write_text(head + ',\n  "files": [\n' + rows + "\n  ]\n}\n", encoding="utf-8")
    print("  manifest.json")
    contact_sheet()


if __name__ == "__main__":
    main()
