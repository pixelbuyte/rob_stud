"""Crop every tile of the Ember Isle asset sheet into its own image for Tripo image-to-model.

    py -3 tools/emberisle_crop_sheet.py            # writes docs/blackline/maps/emberisle/crops/*.png
    py -3 tools/emberisle_crop_sheet.py --sheet    # also writes crops/_contact_sheet.png

Boxes are in source pixels of ref/asset_sheet.png (1672 x 941). Each crop:
  * removes neighbouring items that fall inside its box (ERASE rectangles, filled with background);
  * is placed centred on a square canvas with a margin of the sheet's own light-grey background;
  * is upscaled with LANCZOS so the long side is at least MIN_SIDE px (Tripo wants >= 512).
Needs Pillow and numpy only.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
SHEET = ROOT / "docs/blackline/maps/emberisle/ref/asset_sheet.png"
OUT = ROOT / "docs/blackline/maps/emberisle/crops"
MARGIN = 0.12  # share of the long side added on every edge
MIN_SIDE = 1024

# id: (box x0, y0, x1, y1), [erase rectangles in source pixels], lane
TILES: dict[str, tuple[tuple[int, int, int, int], list[tuple[int, int, int, int]], str]] = {
    # row 1
    "volcano":          ((4, 0, 456, 238), [], "emberisle"),
    "cable_winch":      ((470, 8, 762, 216), [], "emberisle"),
    "patrol_boat":      ((790, 4, 1176, 222), [], "shared"),
    "warehouse":        ((1188, 4, 1654, 212), [], "emberisle"),
    # row 2
    "container_stack":  ((6, 238, 440, 456), [], "shared"),
    "harbor_crane":     ((446, 216, 772, 486), [(754, 300, 772, 486)], "shared"),
    "arched_bridge":    ((752, 256, 1196, 462), [(752, 256, 778, 300)], "emberisle"),
    "resort_villa":     ((1204, 240, 1652, 452), [], "emberisle"),
    # row 3
    "town_house":       ((8, 480, 372, 696), [], "emberisle"),
    "red_base":         ((384, 478, 846, 678), [], "emberisle"),
    "blue_base":        ((860, 458, 1322, 678), [], "emberisle"),
    "armored_truck":    ((1344, 468, 1666, 672), [], "emberisle"),
    # row 4
    "tunnel_portal":    ((4, 700, 402, 906), [], "emberisle"),
    "jersey_barrier":   ((404, 800, 532, 892), [(525, 800, 532, 892)], "shared"),
    "sandbags_crates":  ((524, 762, 698, 888), [], "shared"),
    "fuel_tank":        ((696, 772, 862, 886), [], "shared"),
    "generator":        ((868, 762, 1028, 886), [], "shared"),
    "floodlight_tower": ((1040, 704, 1128, 898), [(1040, 704, 1050, 898)], "shared"),
    "street_lamp":      ((1128, 704, 1188, 896), [(1178, 704, 1188, 896)], "shared"),
    "planter":          ((1180, 814, 1292, 892), [(1288, 700, 1300, 892)], "emberisle"),
    "palm":             ((1220, 698, 1350, 892), [(1180, 818, 1290, 892), (1334, 790, 1350, 892), (1220, 698, 1228, 892)], "shared"),
    "hydrant_cone":     ((1338, 816, 1422, 888), [], "emberisle"),
    "road_barrier":     ((1420, 806, 1502, 892), [], "emberisle"),
    "chain_fence":      ((1500, 734, 1670, 892), [], "shared"),
}


def background_at(img: np.ndarray, x0: int, y0: int, x1: int, y1: int) -> tuple[int, int, int]:
    """Median colour of the box's border ring: the sheet's local background."""
    ring = np.concatenate([img[y0, x0:x1], img[y1 - 1, x0:x1], img[y0:y1, x0], img[y0:y1, x1 - 1]])
    return tuple(int(v) for v in np.median(ring, axis=0))


def crop_tile(sheet: Image.Image, arr: np.ndarray, box, erase) -> Image.Image:
    x0, y0, x1, y1 = box
    bg = background_at(arr, x0, y0, x1, y1)
    work = sheet.copy()
    draw = ImageDraw.Draw(work)
    for ex in erase:
        draw.rectangle(ex, fill=bg)
    tile = work.crop(box)
    w, h = tile.size
    side = int(max(w, h) * (1 + 2 * MARGIN))
    canvas = Image.new("RGB", (side, side), bg)
    canvas.paste(tile, ((side - w) // 2, (side - h) // 2))
    # Feather the pasted edge into the flat background so no hard seam reads as geometry.
    mask = Image.new("L", (side, side), 0)
    ImageDraw.Draw(mask).rectangle(((side - w) // 2 + 3, (side - h) // 2 + 3, (side + w) // 2 - 3, (side + h) // 2 - 3), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(3))
    flat = Image.new("RGB", (side, side), bg)
    canvas = Image.composite(canvas, flat, mask)
    if side < MIN_SIDE:
        canvas = canvas.resize((MIN_SIDE, MIN_SIDE), Image.LANCZOS)
    return canvas


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sheet", action="store_true", help="also write a contact sheet of all crops")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    sheet = Image.open(SHEET).convert("RGB")
    arr = np.asarray(sheet).astype(int)
    manifest = {}
    thumbs = []
    for tid, (box, erase, lane) in TILES.items():
        img = crop_tile(sheet, arr, box, erase)
        path = OUT / f"{tid}.png"
        img.save(path, optimize=True)
        manifest[tid] = {"box": box, "lane": lane, "file": path.name, "px": img.size[0], "source_px": [box[2] - box[0], box[3] - box[1]]}
        thumbs.append((tid, img.resize((256, 256), Image.LANCZOS)))
        print(f"{tid:18s} {box}  -> {path.name} ({img.size[0]} px)")
    (OUT / "crops_manifest.json").write_text(json.dumps(manifest, indent=2))
    if args.sheet:
        cols = 6
        rows = (len(thumbs) + cols - 1) // cols
        cs = Image.new("RGB", (cols * 256, rows * 276), (40, 40, 40))
        d = ImageDraw.Draw(cs)
        for i, (tid, th) in enumerate(thumbs):
            x, y = (i % cols) * 256, (i // cols) * 276
            cs.paste(th, (x, y))
            d.text((x + 4, y + 259), tid, fill=(255, 255, 255))
        cs.save(OUT / "_contact_sheet.png")


if __name__ == "__main__":
    main()
