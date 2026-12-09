"""Crop the volcano kit inputs for Tripo image-to-model (the owner-approved volcano batch, 2026-12-09).

    py -3 tools/emberisle_crop_volcano.py           # writes docs/blackline/maps/emberisle/crops/volcano/*.png
    py -3 tools/emberisle_crop_volcano.py --sheet   # also writes crops/volcano/_contact_sheet.png

Sources (ref/):
  volcano_kit.jpg      the owner's clean 5 x 4 prop sheet (1120 x 895). The stairs tile becomes Studio parts and
                       the crate already exists, so 18 of its 20 tiles are used.
  volcano_outside.jpg  the outside view (1344 x 756): the geothermal plant and the summit cable station.
                       Both are small in the picture; the crops are upscaled and say so in the manifest.
Tier per asset (P2 = Smart Mesh P2 + 2K + PBR, 115 credits; P1 = P1 + 2K, 45 credits) is in the manifest;
TRIPO_LEDGER.md has the job list. Uses crop_tile() from emberisle_crop_sheet.py.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
from emberisle_crop_sheet import crop_tile  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT / "docs/blackline/maps/emberisle/ref"
OUT = ROOT / "docs/blackline/maps/emberisle/crops/volcano"

COL = 224  # kit sheet column width
ROWS = [(0, 225), (225, 440), (440, 680), (680, 895)]


def kit(col: int, row: int, pad: int = 0) -> tuple[int, int, int, int]:
    y0, y1 = ROWS[row]
    return (max(0, col * COL - pad), y0, min(1120, (col + 1) * COL + pad), y1)


# id: (source, box, erase rectangles, tier)
TILES = {
    # big pieces: P2 + 2K + PBR
    "geo_plant":       ("volcano_outside.jpg", (500, 380, 840, 505), [], "P2"),
    "summit_station":  ("volcano_outside.jpg", (735, 150, 870, 205), [], "P2"),
    "mine_entrance":   ("volcano_kit.jpg", kit(0, 1), [], "P2"),
    "watchtower":      ("volcano_kit.jpg", kit(0, 2), [], "P2"),
    "freight_lift":    ("volcano_kit.jpg", kit(1, 2), [], "P2"),
    "cable_car":       ("volcano_kit.jpg", kit(2, 2), [], "P2"),
    "pipe_manifold":   ("volcano_kit.jpg", kit(0, 3), [], "P2"),
    "fan_generator":   ("volcano_kit.jpg", kit(1, 3), [], "P2"),
    # small props: P1 + 2K
    "boulder":         ("volcano_kit.jpg", kit(0, 0), [], "P1"),
    "cliff_chunk":     ("volcano_kit.jpg", kit(1, 0), [], "P1"),
    "lava_slab":       ("volcano_kit.jpg", kit(2, 0), [], "P1"),
    "sulfur_rock":     ("volcano_kit.jpg", kit(3, 0), [], "P1"),
    "lava_channel":    ("volcano_kit.jpg", kit(4, 0), [], "P1"),
    "tunnel_segment":  ("volcano_kit.jpg", kit(1, 1), [], "P1"),
    "blast_door":      ("volcano_kit.jpg", kit(2, 1), [], "P1"),
    "vault_door":      ("volcano_kit.jpg", kit(3, 1), [], "P1"),
    "wellhead":        ("volcano_kit.jpg", kit(4, 1), [], "P1"),
    "pylon_top":       ("volcano_kit.jpg", kit(3, 2), [], "P1"),
    "console":         ("volcano_kit.jpg", kit(2, 3), [], "P1"),
    "beacon":          ("volcano_kit.jpg", kit(4, 3), [], "P1"),
}
CREDITS = {"P2": 115, "P1": 45}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sheet", action="store_true")
    args = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    sources = {}
    manifest, thumbs, total = {}, [], 0
    for tid, (src, box, erase, tier) in TILES.items():
        if src not in sources:
            im = Image.open(REF / src).convert("RGB")
            sources[src] = (im, np.asarray(im).astype(int))
        sheet, arr = sources[src]
        img = crop_tile(sheet, arr, box, erase)
        img.save(OUT / f"{tid}.png", optimize=True)
        sw, sh = box[2] - box[0], box[3] - box[1]
        manifest[tid] = {"source": src, "box": box, "tier": tier, "credits": CREDITS[tier], "file": f"{tid}.png",
                         "source_px": [sw, sh], "low_res": max(sw, sh) < 200}
        total += CREDITS[tier]
        thumbs.append((tid, img.resize((256, 256), Image.LANCZOS)))
        print(f"{tid:16s} {tier} {src:20s} {box} source {sw}x{sh}")
    (OUT / "crops_manifest.json").write_text(json.dumps(manifest, indent=2))
    print(f"{len(TILES)} crops, {total} credits")
    if args.sheet:
        cols = 5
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
