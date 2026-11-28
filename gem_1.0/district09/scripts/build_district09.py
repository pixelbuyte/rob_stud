r"""District 09 (gem 1.0 / MAP 02) - one-shot generator.

Run (Blender is not on PATH):
  "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --factory-startup --python-exit-code 1 ^
      --python scripts/build_district09.py -- [--render iso,top,street,interior,alley,eye] [--samples 64] [--export]
      [--retex] [--no-save] [--suffix _v2]

Outputs (all under gem_1.0/district09/):
  blend/district09.blend       editable scene: D09_Kit (module library, hidden from render) + D09_Map (assembled block)
  textures/*.png               tileable colour + normal maps (numpy, seeded)
  renders/<shot>.png           QC renders
  exports/...                  GLBs (with --export, see d09_export.py)
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy  # noqa: E402

import d09_lib as Lb  # noqa: E402
import d09_textures as Tx  # noqa: E402
import d09_kit as K  # noqa: E402
import d09_layout as Ly  # noqa: E402
import d09_render as R  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []


def arg(name, default=None):
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv) and not argv[i + 1].startswith('--'):
            return argv[i + 1]
        return True
    return default


def kit_library(meshes):
    """Every kit mesh gets one browsable object in D09_Kit (laid out in rows, excluded from renders)."""
    coll = Lb.collection('D09_Kit')
    groups = {}
    for name in meshes:
        groups.setdefault(K.META[name]['group'], []).append(name)
    y = -300.0
    for g, names in groups.items():
        x = -200.0
        for n in names:
            o = Lb.obj('KIT_' + n, meshes[n], coll, loc=(x, y, 0))
            o['kit'] = n
            o['group'] = g
            x += max(20.0, o.dimensions.x + 6) if o.dimensions.x else 20.0
        y -= 30.0
    coll.hide_render = True
    return coll


def main():
    t0 = time.time()
    scene = Lb.reset_scene()
    Tx.build_all(Lb.TEX_DIR, force=bool(arg('--retex')))
    Lb.make_materials()
    meshes = K.build_kit()
    kit_library(meshes)
    Ly.build_all()
    R.add_interior_lights()
    R.setup_world(scene)
    R.setup_sun(scene)
    R.setup_render(scene)
    for name, s in R.SHOTS.items():
        R.camera('CAM_' + name, **s['cam'])
    Lb.log('build %.1fs' % (time.time() - t0))
    if not arg('--no-save'):
        os.makedirs(os.path.join(Lb.ROOT, 'blend'), exist_ok=True)
        p = os.path.join(Lb.ROOT, 'blend', 'district09.blend')
        bpy.ops.wm.save_as_mainfile(filepath=p, compress=True)
        Lb.log('saved', p)
    shots = arg('--render')
    if shots:
        names = list(R.SHOTS) if shots is True or shots == 'all' else shots.split(',')
        for n in names:
            t = time.time()
            R.render_shot(scene, n, samples=int(arg('--samples', 64)), suffix=arg('--suffix', '') or '')
            Lb.log('  %s %.1fs' % (n, time.time() - t))
    if arg('--export'):
        import d09_export as X
        X.export_all()
    Lb.log('done %.1fs' % (time.time() - t0))


main()
