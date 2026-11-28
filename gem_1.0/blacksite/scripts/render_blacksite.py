"""Render ONE Blacksite QC shot from the saved .blend (build_blacksite.py calls this once per shot).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background gem_1.0/blacksite/blend/blacksite.blend ^
        --python-exit-code 1 --python gem_1.0/blacksite/scripts/render_blacksite.py -- --shot 03_loading_docks [--samples 64]

Writes renders/<shot>.png and fails if the frame comes out black.
"""

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAP_DIR = HERE.parent
for p in (MAP_DIR.parent / "common", HERE):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

import bs_render  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else default


def main():
    shot = arg("--shot")
    if shot not in bs_render.all_shots():
        raise SystemExit(f"unknown shot {shot!r}; choose from {bs_render.all_shots()}")
    out = MAP_DIR / "renders" / f"{shot}.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    bs_render.render_shot(shot, out, int(arg("--samples", "64")))
    m = bs_render.mean_brightness(out)
    print(f"[render] {shot}: mean {m:.3f}", flush=True)
    if m < 0.01:
        raise SystemExit(f"{shot}: black frame (mean {m:.4f})")


main()
