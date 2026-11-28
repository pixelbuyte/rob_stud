"""Blacksite QC render setup, shared by build_blacksite.py (creates the rig in the .blend) and render_blacksite.py
(renders ONE shot per Blender process - EEVEE's shadow pool and GPU memory do not survive many large renders in a
single background session, which produced black frames).

Shots: bs_layout.QC_SHOTS plus "06_kit" (the Blacksite_Kit scene). Lighting presets per shot:
    dusk   - overviews: soft overcast dusk so the layout reads, lamps on
    night  - ground level: dark sky, lamps carry the scene (the reference look)
    studio - kit sheet: neutral key light
"""

import math

import bpy

from gemkit import core, render as gr

import bs_layout

REFS = {  # shot -> (reference image in reference/, crop fractions x0, y0, x1, y1 of the captured panel)
    "01_isometric": ("ref_isometric.jpg", (0.0, 0.0, 1.0, 0.77)),
    "02_topdown": ("ref_topdown.jpg", (0.0, 0.0, 0.74, 0.83)),
    "03_loading_docks": ("ref_loading_dock.jpg", (0.0, 0.0, 0.92, 0.83)),
    "04_interior": ("ref_interior.jpg", (0.0, 0.0, 0.84, 0.69)),
    "05_eye_level_admin": ("ref_admin.jpg", (0.0, 0.0, 0.82, 0.86)),
    "06_kit": ("ref_kit.jpg", (0.0, 0.0, 1.0, 0.86)),
}
SHOT_LIGHT = {"01_isometric": "dusk", "02_topdown": "dusk", "03_loading_docks": "night", "04_interior": "night",
              "05_eye_level_admin": "night", "06_kit": "studio"}
KIT_SHOT = dict(kind="ortho", location=(-70.0, -330.0, 200.0), target=(120.0, -110.0, 0.0), ortho=300.0,
                res=(1600, 1000))
# Render-only 5.2-stud avatars for scale: (x, y, z, rot)
FIGURES = [(-84.5, -58.0, 0.0, 120.0), (-119.0, -68.0, 4.0, 160.0), (27.0, -24.0, 0.0, 200.0)]


def all_shots():
    return list(bs_layout.QC_SHOTS) + ["06_kit"]


def build_rig(map_scene, kit_scene, anchors, info, kit_shot=None):
    """Lamps for every light anchor, scale figures and one camera per shot, saved into the .blend."""
    rig = core.new_collection("QC_RIG", map_scene.collection)
    lamps = core.new_collection("QC_LampLights", rig)
    gr.anchor_lights(lamps, anchors)
    figs = core.new_collection("QC_ScaleFigures", rig)
    for i, (x, y, z, r) in enumerate(FIGURES):
        core.place_instance(figs, f"Figure_{i}", info["ScaleFigure"]["collection"], (x, y, z), r)
    for name, shot in bs_layout.QC_SHOTS.items():
        gr.make_camera(map_scene, f"CAM_{name}", shot, rig)
    rig_k = core.new_collection("QC_RIG_KIT", kit_scene.collection)
    gr.make_camera(kit_scene, "CAM_06_kit", kit_shot or KIT_SHOT, rig_k)
    for sc in (map_scene, kit_scene):
        gr.setup_eevee(sc, 64)
        ee = sc.eevee
        # a 1024 MB shadow pool made the full-map isometric frame come out black (GPU allocation); keep the
        # default 512 and halve the shadow resolution instead so the pool does not overflow
        for attr, val in (("shadow_pool_size", "512"), ("shadow_resolution_scale", 0.5)):
            if hasattr(ee, attr):
                try:
                    setattr(ee, attr, val)
                except (TypeError, AttributeError):
                    pass
    for lamp in lamps.objects:
        if lamp.type == "LIGHT" and lamp.data.type != "SPOT":
            lamp.data.use_shadow = False


# Exposure per shot on top of the preset (the interior is lit by its own fixtures and must stay dim and moody)
SHOT_EXPOSURE = {"04_interior": -0.4}


def setup_lighting(scene, preset, rig, shot=None):
    """Presets tuned against the reference: overviews on a charcoal backdrop under a warm-neutral overcast key;
    ground level at night with a near-black sky so the warm-neutral lamp pools carry the image."""
    for o in list(rig.objects):
        if o.type == "LIGHT" and o.data.type == "SUN":
            bpy.data.objects.remove(o)
    if preset == "dusk":
        gr.world_rig(scene, (0.030, 0.030, 0.032), (0.36, 0.34, 0.31), strength_cam=1.0, strength_light=0.55)
        gr.sun(rig, "Moon", (50.0, 0.0, -130.0), 2.4, (1.0, 0.95, 0.88), angle_deg=10.0)
        exposure = 0.2
    elif preset == "night":
        # near-black sky, but enough overcast fill that materials still read away from the lamp pools
        gr.world_rig(scene, (0.010, 0.011, 0.014), (0.085, 0.086, 0.092), strength_cam=1.0, strength_light=0.7)
        gr.sun(rig, "Moon", (58.0, 0.0, -140.0), 0.35, (0.80, 0.85, 1.0), angle_deg=6.0)
        exposure = 1.35
    else:  # studio (kit sheet on the reference's dark backdrop)
        gr.world_rig(scene, (0.035, 0.036, 0.04), (0.50, 0.50, 0.50), strength_cam=1.0, strength_light=0.8)
        gr.sun(rig, "Key", (50.0, 0.0, -35.0), 3.0, (1.0, 0.97, 0.92), angle_deg=10.0)
        exposure = 0.0
    scene.view_settings.exposure = exposure + SHOT_EXPOSURE.get(shot, 0.0)


def render_shot(name, out_path, samples=64):
    if name == "06_kit":
        scene = bpy.data.scenes["Blacksite_Kit"]
        rig = bpy.data.collections["QC_RIG_KIT"]
        res = KIT_SHOT["res"]
    else:
        scene = bpy.data.scenes["Blacksite_Map"]
        rig = bpy.data.collections["QC_RIG"]
        res = bs_layout.QC_SHOTS[name]["res"]
    setup_lighting(scene, SHOT_LIGHT[name], rig, shot=name)
    cam = bpy.data.objects[f"CAM_{name}"]
    gr.render(scene, cam, out_path, res, samples=samples)


def mean_brightness(path):
    px = gr.load_rgb(path)
    return float(px.mean())
