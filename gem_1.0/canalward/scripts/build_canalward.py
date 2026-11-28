r"""Canal Ward (gem 1.0 / MAP 04) - one-shot generator for a rainy blue-hour canal district.

Run (Blender is not on PATH):
  "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --factory-startup --python-exit-code 1 ^
      --python scripts/build_canalward.py -- [--render quay] [--samples 48] [--suffix _r1] [--export] [--retex]
      [--no-save] [--no-fx]

  * One shot per process on this machine's shared iGPU (loop over --render <shot>).
  * --render adds the render-only weather (wet shading, fog, rain FX) AFTER the .blend is saved, so the saved
    scene and the exports stay clean. Use --no-save for render-only runs.

Outputs (all under gem_1.0/canalward/):
  blend/canalward.blend        editable scene: CW_Kit (module library, hidden) + CW_Map/* + CW_Lights + CW_Cameras
  textures/*.png               Canal Ward textures (District 09's shared ones stay in district09/textures)
  renders/<shot><suffix>.png   QC renders
  exports/...                  GLBs, manifest, Luau layout, particle sprites (with --export)
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cw_common as C  # noqa: E402  (sets up sys.path for the District 09 toolkit)
import bpy  # noqa: E402

import d09_lib as Lb  # noqa: E402
import d09_textures as D9T  # noqa: E402
import d09_kit as K  # noqa: E402
import cw_kit as CK  # noqa: E402,F401  (registers the new modules into K.KIT)
import cw_textures as Tx  # noqa: E402
import cw_layout as Ly  # noqa: E402
import cw_render as R  # noqa: E402
import cw_weather as W  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []


def arg(name, default=None):
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv) and not argv[i + 1].startswith('--'):
            return argv[i + 1]
        return True
    return default


def kit_library(meshes):
    coll = Lb.collection('CW_Kit')
    groups = {}
    for name in meshes:
        groups.setdefault(K.META[name]['group'], []).append(name)
    y = -400.0
    for g, names in groups.items():
        x = -260.0
        for n in names:
            o = Lb.obj('KIT_' + n, meshes[n], coll, loc=(x, y, -200.0))
            o['kit'] = n
            o['group'] = g
            x += max(20.0, o.dimensions.x + 6) if o.dimensions.x else 20.0
        y -= 30.0
    coll.hide_render = True
    return coll


def hide_helpers():
    """Keep collision hulls and the kit library out of the FX ray casts (viewport) and out of renders."""
    for o in bpy.data.objects:
        if o.name.endswith('_Collision'):
            o.hide_viewport = True
            o.hide_render = True
    kc = bpy.data.collections.get('CW_Kit')
    if kc:
        kc.hide_viewport = True


def main():
    t0 = time.time()
    scene = Lb.reset_scene()
    scene.name = 'CanalWard'
    D9T.build_all(os.path.join(os.path.dirname(C.ROOT), 'district09', 'textures'))   # no-op when they exist
    Tx.build_all(C.TEX_DIR, force=bool(arg('--retex')))
    Lb.make_materials()
    meshes = K.build_kit()
    kit_library(meshes)
    Ly.build_all()
    R.setup_world(scene)
    R.setup_moon(scene)
    R.setup_render(scene)
    R.add_probes()
    for name, s in R.SHOTS.items():
        R.camera('CAM_' + name, **s['cam'])
    C.log('build %.1fs' % (time.time() - t0))
    if not arg('--no-save'):
        os.makedirs(os.path.join(C.ROOT, 'blend'), exist_ok=True)
        p = os.path.join(C.ROOT, 'blend', 'canalward.blend')
        bpy.ops.wm.save_as_mainfile(filepath=p, compress=True)
        C.log('saved', p)
    if arg('--export'):
        import cw_export as X
        X.export_all()
    shots = arg('--render')
    if shots:
        hide_helpers()
        names = list(R.SHOTS) if shots is True or shots == 'all' else shots.split(',')
        if not arg('--no-fx'):
            if not arg('--no-wet'):
                W.wetify()
            if not arg('--no-fog'):
                W.add_fog(R.FOG, density=R.SHOTS[names[0]].get('fog', 0.0055), strength=1.0)
        for n in names:
            t = time.time()
            R.render_shot(scene, n, samples=int(arg('--samples', 48)), suffix=arg('--suffix', '') or '',
                          fx=not arg('--no-fx'), res=tuple(int(v) for v in arg('--res').split('x')) if arg('--res') else None,
                          parts=arg('--fx-parts').split(',') if arg('--fx-parts') else None)
            C.log('  %s %.1fs' % (n, time.time() - t))
    C.log('done %.1fs' % (time.time() - t0))


main()
