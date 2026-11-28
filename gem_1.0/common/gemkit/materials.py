"""Blender materials laid out the way the glTF exporter (and Roblox's importer -> SurfaceAppearance) understands:

    T_<tex>_Color.png  (sRGB, optional alpha)  -> Base Color (+ Alpha through a Round node = alpha clip / MASK)
    T_<tex>_ORM.png    (Non-Color) Separate Color: G -> Roughness, B -> Metallic   (glTF metallicRoughness)
    T_<tex>_Normal.png (Non-Color) -> Normal Map node -> Normal

Constant materials (glass, lamps, paint lines) have no textures: base color / roughness / emission factors only.
Spec keys: tex, tile (studs per UV unit), uv ("box" | "explicit"), uv_rot, rgb (0-255 sRGB), rough, metal,
emission (strength), alpha (constant 0..1) or alpha_tex=True, roblox (suggested Roblox Material for the setup script).
"""

import bpy


def _srgb_to_linear(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _img(path, non_color):
    img = bpy.data.images.load(str(path), check_existing=True)
    img.colorspace_settings.name = "Non-Color" if non_color else "sRGB"
    return img


def build_material(name, spec, tex_dir):
    mat = bpy.data.materials.new(f"M_{name}")
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (600, 0)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (250, 0)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    rgb = spec.get("rgb", (200, 200, 200))
    base = tuple(_srgb_to_linear(c) for c in rgb) + (1.0,)
    bsdf.inputs["Base Color"].default_value = base
    bsdf.inputs["Roughness"].default_value = spec.get("rough", 0.8)
    bsdf.inputs["Metallic"].default_value = spec.get("metal", 0.0)
    mat.diffuse_color = base
    tex = spec.get("tex")
    if tex:
        col = nt.nodes.new("ShaderNodeTexImage")
        col.location = (-400, 250)
        col.image = _img(tex_dir / f"T_{tex}_Color.png", False)
        nt.links.new(col.outputs["Color"], bsdf.inputs["Base Color"])
        if spec.get("alpha_tex"):
            rnd = nt.nodes.new("ShaderNodeMath")
            rnd.operation = "ROUND"
            rnd.location = (-50, 150)
            nt.links.new(col.outputs["Alpha"], rnd.inputs[0])
            nt.links.new(rnd.outputs[0], bsdf.inputs["Alpha"])
            mat.surface_render_method = "DITHERED"
            try:
                mat.use_backface_culling = False
            except AttributeError:
                pass
        orm = nt.nodes.new("ShaderNodeTexImage")
        orm.location = (-400, -50)
        orm.image = _img(tex_dir / f"T_{tex}_ORM.png", True)
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        sep.location = (-100, -50)
        nt.links.new(orm.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
        nrm = nt.nodes.new("ShaderNodeTexImage")
        nrm.location = (-400, -350)
        nrm.image = _img(tex_dir / f"T_{tex}_Normal.png", True)
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.location = (-100, -350)
        nm.inputs["Strength"].default_value = spec.get("normal_strength", 1.0)
        nt.links.new(nrm.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    if spec.get("emission"):
        bsdf.inputs["Emission Color"].default_value = base
        bsdf.inputs["Emission Strength"].default_value = spec["emission"]
    if "alpha" in spec:
        bsdf.inputs["Alpha"].default_value = spec["alpha"]
        mat.surface_render_method = "BLENDED" if spec["alpha"] < 0.99 else "DITHERED"
    mat["roblox_material"] = spec.get("roblox", "SmoothPlastic")
    return mat


def build_materials(specs, tex_dir):
    mats = {name: build_material(name, spec, tex_dir) for name, spec in specs.items()}
    col = bpy.data.materials.new("M_Collision")
    col.diffuse_color = (1.0, 0.0, 1.0, 0.3)
    col["roblox_material"] = "Collision"
    return mats, col
