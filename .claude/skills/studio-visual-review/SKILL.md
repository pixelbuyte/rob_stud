---
name: studio-visual-review
description: Use when judging how a Roblox build in this repo looks from owner screenshots or a reference image - runs a fixed visual checklist, compares to the reference region by region, and returns keep / fix / reject with exact fixes.
---

# Visual review

Judge pictures, not code. `studio-art` holds the rules, `studio-environment` the craft; this skill
is the review. The active game's Theme and `GAME.md` define what "right" looks like.

## Honesty rule

- Never claim to have seen Studio output unless the owner supplied a screenshot or capture. With
  no screenshot, say "visual review pending" and list the shots to take (below). Code-level checks
  (Theme keys, materials, Neon) can still run, labelled as code checks.
- AI-generated reference images are mood only: never shipped as thumbnails, icons, store art or
  footage, and never described as the game (CLAUDE.md rule 6).
- Review only what is in the picture. If a region is cropped, dark or blurred, say so.

## Shots to ask for

Spawn view (default camera), each landmark, the goal, the busiest moment (four players, effects
on), a phone-emulator view, and a top-down overview. Same camera for a before/after pair.

## Prepare (local helper)

Pillow, if installed, makes three files from a screenshot. Open them with the Read tool.

```python
import sys
from PIL import Image, ImageDraw, ImageOps, ImageStat
src = Image.open(sys.argv[1]).convert("RGB"); w, h = src.size
thumb = src.copy(); thumb.thumbnail((256, 256)); thumb.save("thumb.png")        # silhouette
gray = ImageOps.grayscale(src)
gray.point(lambda v: 0 if v < 85 else 128 if v < 170 else 255).save("values3.png")  # value masses
cells = [round(ImageStat.Stat(gray.crop((c * w // 3, r * h // 3, (c + 1) * w // 3,
         (r + 1) * h // 3))).mean[0]) for r in range(3) for c in range(3)]
print("mean value per cell:", cells, f"pure black: {sum(gray.histogram()[:8]) / (w * h):.1%}")
grid = src.copy(); d = ImageDraw.Draw(grid)
for i in (1, 2):
    d.line([(w * i // 3, 0), (w * i // 3, h)], fill="white", width=2)
    d.line([(0, h * i // 3), (w, h * i // 3)], fill="white", width=2)
grid.save("grid.png")                                                            # 3 x 3 regions
```

## Checklist (every review, in this order)

| # | Check | Passes when | Usual fix |
|---|---|---|---|
| 1 | Silhouette at thumbnail size | At 256 px wide each landmark is still nameable | Raise or simplify the landmark; clear clutter around its outline |
| 2 | Value read | Three clear masses in `values3.png`; almost no pure black | Lift Ambient/OutdoorAmbient; separate floor and wall values |
| 3 | One focal point | The goal is the brightest, highest-contrast area; nothing competes | Dim or desaturate the competitor; light the goal |
| 4 | Palette | Every colour maps to a Theme key; one saturated colour per view; signals only where they mean something | Swap to the Theme key; remove decorative signal colours |
| 5 | Materials | Same role, same material; matte; 3–4 per view | Reassign by role (`studio-environment`) |
| 6 | Light direction | One key direction; shadows ground objects; shadows not black | Fix ClockTime or key light; turn CastShadow back on for grounded props |
| 7 | Scale | Doors, rails, steps and props sit right against a 5-stud R15 | Resize in the map data, not by eye |
| 8 | Repetition | No long rows of identical pieces; no obvious tiling on big flats | Break with trim, a landmark, a light pool or a gap |
| 9 | Signage | Readable at phone size, Builder Sans, short words, strong contrast, faces the approach | Bigger board, fewer words, Theme `Text` on `BaseDark` |
| 10 | Readable without colour | Every state also has shape, text or icon (grayscale view) | Add the shape or label |
| 11 | AI-look smells | None of: gradients, neon floors, rainbow strokes, random saturated colours, glossy everything, floating props, detail noise with no story, gibberish text, bloom haze | Remove it; `studio-art` banned list |

## Compare to a reference, region by region

1. Match framing first: same camera height and direction, or say the comparison is loose.
2. Overlay the 3 × 3 grid on both images. For each region compare shape, value, colour, detail
   density and light direction.
3. Note which differences are intentional (our palette, our readability rules beat the reference)
   and which are misses.

| Region | Reference | Build | Gap | Fix |
|---|---|---|---|---|
| Top-centre (example) | Crane silhouette against bright sky | Crane lost against grey haze | Value too close | Atmosphere Density 0.3 → 0.2, or darker crane trim |

## Scoring

- **Keep**: passes the checklist; differences from the reference are intentional.
- **Fix**: up to five fixes, each exact: map data field, Theme key, Lighting property or
  material, with old and new values. Most visible fix first.
- **Reject**: the silhouette or focal point fails at thumbnail size, or the build breaks a
  `studio-art` ban everywhere. Say what to go back to (usually the graybox).

## Output

```
Verdict: Keep / Fix / Reject
Source: <screenshots the owner supplied, or "none - code checks only">
Checklist: <# and pass/fail, one line each>
Fixes: <numbered, exact>
Still needs: <shots to take, or a re-review after fixes>
```
