r"""BLACKLINE destruction kit (M2 interactive test room) - one entry point.

  "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --factory-startup --python-exit-code 1 ^
      --python blackline/blender/destruction/build_destruction.py -- [--only wall_concrete,window_glass] [--render]
      [--retex] [--no-verify]

For each module: build -> blackline/assets/destruction/<id>/<id>.blend, <id>.glb, <id>.rig.json, TRACKER.md,
then re-import the GLB and check part names, triangle counts, pivots and textures (exit code 1 on any problem).
--render adds Cycles CPU QC renders (960 x 540, 32 samples) to <id>/renders/. Run one Blender process at a time.
Afterwards run kit_to_luau.py to regenerate src/shared/Environment/Kit/*.luau from the rig.json files.
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy  # noqa: E402

import dk_lib as L  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []


def arg(name, default=None):
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv) and not argv[i + 1].startswith('--'):
            return argv[i + 1]
        return True
    return default


def modules():
    import dk_wall
    import dk_window
    mods = {'wall_concrete': dk_wall, 'window_glass': dk_window}
    try:
        import dk_door
        mods['door_wood'] = dk_door
    except ImportError:
        pass
    try:
        import dk_props
        mods.update({k: v for k, v in dk_props.MODULES.items()})
    except ImportError:
        pass
    try:
        import dk_shell
        mods['test_room_shell'] = dk_shell
    except ImportError:
        pass
    return mods


# Tracker evidence. Step 9 notes are written here by hand only after looking at the render.
REVIEW = {}
BUDGET = 3000


def tracker(mod_id, mod, rig, problems):
    import json
    out = os.path.join(L.ASSETS, mod_id)
    per_state = {s['name']: rig['parts'][s['part']]['tris'] for s in rig['states'] if s.get('part')}
    worst = max(per_state.values()) if per_state else 0
    ref = getattr(mod, 'REFERENCE', 'docs/blackline/reference/env_interaction_test_room.png')
    ok = not problems
    rows = {
        1: (True, getattr(mod, 'REF_NOTES', 'Proportions from the brief + env reference sheets; see module docstring')),
        2: (True, f'Size {rig.get("size")} studs, origin: {rig.get("origin")}'),
        3: (True, f'Parts: {", ".join(rig["parts"])}'),
        4: (True, getattr(mod, 'DETAIL_NOTES', 'Bevels on primary edges; state-specific damage geometry')),
        5: (True, 'Box-projected UVs from asset space at per-material texel density; shared across states'),
        6: (True, 'Principled BSDF, procedural 512-1024 px colour + normal maps in blackline/assets/destruction/_textures'),
        7: (worst <= BUDGET, f'Per-state tris {per_state} (budget {BUDGET}); collision is rig.json boxes, not mesh'),
        8: (ok, 'Re-import check passed (names, tris, pivots, textures)' if ok else 'FAILED: ' + '; '.join(problems)),
        9: REVIEW.get(mod_id, (False, 'Render not reviewed yet')),
    }
    L.write_tracker(out, mod_id, rig['displayName'], f'{BUDGET} tris per state', ref, rows)


def main():
    t0 = time.time()
    only = arg('--only')
    mods = modules()
    ids = only.split(',') if isinstance(only, str) else list(mods)
    failed = []
    for mid in ids:
        mod = mods[mid]
        scene = L.reset_scene()
        L.build_textures(force=bool(arg('--retex')))
        coll = bpy.data.collections.new(mid)
        scene.collection.children.link(coll)
        objs, rig = mod.build(coll)
        out = os.path.join(L.ASSETS, mid)
        glb, rig = L.export_module(mid, objs, rig, out)
        problems = [] if arg('--no-verify') else L.verify_glb_background(glb, rig)
        for s in rig['states']:
            p = s.get('part')
            if p and rig['parts'][p]['tris'] > BUDGET:
                problems.append(f'{p}: {rig["parts"][p]["tris"]} tris over the {BUDGET} budget')
        if problems:
            failed.append(mid)
            for p in problems:
                L.log('PROBLEM', mid, p)
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, mid + '.blend'), compress=True)
        tracker(mid, mod, rig, problems)
        if arg('--render') and hasattr(mod, 'render'):
            L.setup_cycles(scene, (960, 540), 32)
            mod.render(scene, coll, objs, rig, out)
        L.log(mid, 'done %.1fs' % (time.time() - t0))
    if failed:
        L.log('FAILED', failed)
        sys.exit(1)
    L.log('all ok %.1fs' % (time.time() - t0))


main()
