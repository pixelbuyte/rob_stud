"""Canal Ward (gem 1.0 / MAP 04) - shared paths and the bridge to the District 09 toolkit.

Canal Ward reuses District 09's MeshBuilder, material system and ~90 kit modules (walls, windows, fire escapes, signs,
street furniture) by importing them from ../district09/scripts. Nothing in district09/ is modified: this module only
extends the material table and teaches the texture loader to look in canalward/textures first.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                                   # gem_1.0/canalward
D09_SCRIPTS = os.path.join(os.path.dirname(ROOT), 'district09', 'scripts')
for p in (HERE, D09_SCRIPTS):
    if p not in sys.path:
        sys.path.insert(0, p)

import bpy  # noqa: E402

import d09_lib as Lb  # noqa: E402

TEX_DIR = os.path.join(ROOT, 'textures')


def log(*a):
    print('[cw]', *a, flush=True)


# ------------------------------------------------------------------------------------------------ texture lookup
_d09_img = Lb._img


def _img(stem, kind):
    """canalward/textures first, then district09/textures (shared kit textures)."""
    p = os.path.join(TEX_DIR, f'{stem}_{kind}.png')
    if os.path.exists(p):
        name = 'cw_' + os.path.basename(p)
        img = bpy.data.images.get(name)
        if img is None:
            img = bpy.data.images.load(p)
            img.name = name
        if kind == 'nrm':
            img.colorspace_settings.name = 'Non-Color'
        return img
    return _d09_img(stem, kind)


Lb._img = _img

# ------------------------------------------------------------------------------------------------ new materials
# Same schema as d09_lib.MATS. 'wet' tags drive the render-only rain shading in cw_weather.wetify():
#   ground = puddle-mottled gloss + darkening, wall = run-off streaks, metal = beads/gloss, none = untouched.
CW_MATS = {
    'quay_stone': dict(tex='quay_stone', col='#7d7a72', rough=0.85, tile=9, nrm=0.9, weather=True),
    'cobble': dict(tex='cobble', col='#6f6a63', rough=0.8, tile=6, nrm=1.0),
    'paving': dict(tex='paving', col='#8a857c', rough=0.85, tile=12, nrm=0.6),
    'iron_green': dict(tex='iron_green', col='#2f4a3e', rough=0.45, tile=4, nrm=0.2, metal=0.4),
    'corrugated': dict(tex='corrugated', col='#8d9094', rough=0.4, tile=4, nrm=1.0, metal=0.5),
    'container_red': dict(tex='container_red', col='#8a3a2c', rough=0.55, tile=5, nrm=0.9),
    'container_blue': dict(tex='container_blue', col='#2f5873', rough=0.55, tile=5, nrm=0.9),
    'container_teal': dict(tex='container_teal', col='#3d6e68', rough=0.55, tile=5, nrm=0.9),
    'tarp_stripe': dict(tex='tarp_stripe', col='#b03a32', rough=0.5, tile=6),
    'tarp_blue': dict(col='#2e5c8a', rough=0.45),
    'boat_hull': dict(tex='boat_hull', col='#3d5a6c', rough=0.5, tile=6, nrm=0.5),
    'water': dict(col='#16201f', rough=0.04, spec=0.7),
    'puddle': dict(col='#15181b', rough=0.03, spec=0.8),
    'neon_pink': dict(col='#ff3d9a', rough=0.3, emit=14.0),
    'neon_cyan': dict(col='#33e6ff', rough=0.3, emit=12.0),
    'neon_amber': dict(col='#ffb238', rough=0.3, emit=12.0),
    'neon_green': dict(col='#5dff7a', rough=0.3, emit=10.0),
    'neon_red': dict(col='#ff3b30', rough=0.3, emit=12.0),
    'neon_white': dict(col='#eaf3ff', rough=0.3, emit=9.0),
    'lantern': dict(col='#ffc777', rough=0.4, emit=10.0),
    'paper_lantern': dict(col='#e0503a', rough=0.7, emit=4.0),
    'sign_black': dict(col='#16171a', rough=0.35),
    'umbrella_red': dict(col='#a3262c', rough=0.35),
    'umbrella_black': dict(col='#1c1d21', rough=0.3),
    'umbrella_yellow': dict(col='#d8a521', rough=0.35),
    'crate_wood': dict(tex='wood_light', col='#8a6a48', rough=0.8, tile=3, nrm=0.3),
    'crane_yellow': dict(tex='crane_yellow', col='#c99a2a', rough=0.5, tile=4, nrm=0.2),
    'coat_dark': dict(col='#2a2c31', rough=0.6),
    'coat_tan': dict(col='#7a6046', rough=0.6),
    'skin': dict(col='#c8a07e', rough=0.6),
    'produce_orange': dict(col='#c8641e', rough=0.6),
    'produce_green': dict(col='#4f7a2a', rough=0.6),
}
Lb.MATS.update(CW_MATS)
# warmer, brighter shop interiors and lit windows for blue hour
Lb.MATS['shop_back'] = dict(col='#6a4a2a', rough=0.8, emit=1.6)
Lb.MATS['window_lit'] = dict(col='#f2c27e', rough=0.3, emit=3.2)
Lb.MATS['lamp_cool'] = dict(col='#ffd59a', rough=0.5, emit=9.0)        # street-light heads read as sodium at night

WET = {
    'ground': {'asphalt', 'sidewalk', 'cobble', 'paving', 'concrete', 'roof', 'quay_stone', 'grate', 'rubber',
               'metal_dark', 'corrugated'},
    'wall': {'brick_red', 'brick_brown', 'brick_dark', 'brick_orange', 'stucco_cream', 'stucco_tan', 'stucco_grey',
             'trim', 'bg_building', 'bg_brick'},
    'gloss': {'iron_green', 'fe_metal', 'metal_grey', 'galv', 'dumpster', 'container_red', 'container_blue',
              'container_teal', 'car_beige', 'car_white', 'car_blue', 'tarp_stripe', 'tarp_blue', 'boat_hull',
              'awning_red', 'awning_teal', 'awning_green', 'umbrella_red', 'umbrella_black', 'umbrella_yellow',
              'trashbag', 'wood_pole', 'wood_bench', 'crate_wood', 'cardboard', 'sign_yellow', 'sign_red',
              'sign_cream', 'sign_green', 'sign_blue', 'sign_black', 'plastic_blue', 'plastic_grey', 'burnt', 'rust',
              'crane_yellow', 'coat_dark', 'coat_tan', 'paint_white', 'paint_yellow', 'hazard'},
}
