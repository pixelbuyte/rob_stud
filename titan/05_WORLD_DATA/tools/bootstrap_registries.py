"""One-shot bootstrap of the TITAN registries (v1.0, 2026-12-01). Canonical after the first run (DECISIONS D-005).

Writes: asset_registry, material_registry, interaction_registry, animation_registry, vegetation_config, lod_config,
collision_config, development_dependencies (export_config is written by bootstrap_export_config.py after the Blender
pipeline research). Run with --force to overwrite.
Budgets come from 01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md s.10 (research ids RBX-xxx).
"""
import json
import os
import re
import sys

OUT = os.path.normpath(os.path.join(os.path.dirname(__file__), ".."))
S = 3.57


def w(name, obj):
    path = os.path.join(OUT, name)
    if os.path.exists(path) and "--force" not in sys.argv:
        print("skip (exists):", name)
        return
    obj = {"_meta": {"file": name, "version": "1.0.0", "date": "2026-12-01", "units": "metres unless *_studs",
                     "canonical": True, "generator": "tools/bootstrap_registries.py (one-shot)"}, **obj}
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=1, ensure_ascii=False)
    print("wrote", name)


def load(name):
    with open(os.path.join(OUT, name), encoding="utf-8") as f:
        return json.load(f)


dm = load("district_manifest.json")
ic = load("interior_catalog.json")
bc = load("building_catalog.json")
tn = load("transportation_network.json")

# =====================================================================  MATERIALS
# base: (Roblox Enum.Material, hex, roughness, metalness, texture px, tiling m, description)
MAT_TABLE = {
    "GLASS_CURTAIN_BLUE": ("Glass", "#5C7E9B", 0.08, 0.6, 512, 4, "Blue-tinted curtain wall glass with mullion trim sheet"),
    "GLASS_CURTAIN_DARK": ("Glass", "#2A333B", 0.06, 0.7, 512, 4, "Dark reflective tower glass"),
    "GLASS_CURTAIN_GREEN": ("Glass", "#6E8F86", 0.1, 0.5, 512, 4, "Green-tinted terminal glazing"),
    "GLASS_CLEAR": ("Glass", "#BFD4DA", 0.05, 0.1, 256, 2, "Clear glazing, transparency 0.6 max"),
    "GLASS_SHED": ("Glass", "#AFC3C8", 0.15, 0.2, 512, 4, "Dirty train-shed roof glass"),
    "GLASS_SHOPFRONT": ("Glass", "#C9D8DC", 0.05, 0.1, 256, 2, "Shopfront glazing"),
    "STONE_PALE": ("Limestone", "#D9D2C5", 0.7, 0.0, 1024, 4, "Pale limestone cladding"),
    "STONE_WHITE": ("Marble", "#EEEAE2", 0.4, 0.0, 512, 4, "White stone"),
    "STONE_GREY": ("Slate", "#7D8487", 0.8, 0.0, 512, 3, "Grey rubble stone"),
    "STONE_FIELD": ("Cobblestone", "#9A9384", 0.85, 0.0, 512, 3, "Field-stone masonry"),
    "STONE_RETAINING": ("Rock", "#8C857A", 0.9, 0.0, 512, 4, "Retaining wall stone"),
    "GRANITE_DARK": ("Granite", "#3C3F42", 0.35, 0.0, 512, 4, "Polished dark granite base"),
    "STEEL_BRUSHED": ("Metal", "#A3A8AD", 0.35, 1.0, 256, 2, "Brushed stainless"),
    "STEEL_PAINTED_BLUE": ("Metal", "#2E5E8C", 0.5, 0.6, 256, 2, "Painted crane steel"),
    "STEEL_PAINTED_GREEN": ("Metal", "#4C6B5E", 0.55, 0.5, 256, 2, "Painted dam gates"),
    "BRONZE": ("Metal", "#8C6A3F", 0.4, 1.0, 256, 2, "Bronze fins and doors"),
    "BRICK_OCHRE": ("Brick", "#B5653A", 0.85, 0.0, 512, 3, "Ochre old-town brick"),
    "BRICK_RED": ("Brick", "#8E3B2F", 0.85, 0.0, 512, 3, "Red brick"),
    "BRICK_BROWN": ("Brick", "#7A5640", 0.85, 0.0, 512, 3, "Brown estate brick"),
    "BRICK_WET": ("Brick", "#5A3A30", 0.45, 0.0, 512, 3, "Water-darkened brick"),
    "PLASTER_CREAM": ("SmoothPlastic", "#E3CFA3", 0.85, 0.0, 512, 4, "Cream lime render"),
    "PLASTER_RED": ("SmoothPlastic", "#A8322D", 0.8, 0.0, 512, 4, "Lantern Quarter red render"),
    "STUCCO_WHITE": ("SmoothPlastic", "#F7F3E8", 0.85, 0.0, 512, 4, "Resort white stucco"),
    "STUCCO_COLOURED": ("SmoothPlastic", "#E2725B", 0.85, 0.0, 512, 4, "Hillside coloured stucco (tint per house)"),
    "SLATE_ROOF": ("Slate", "#4B5257", 0.7, 0.0, 512, 3, "Slate roof tiles"),
    "TERRACOTTA_ROOF": ("Brick", "#B5553A", 0.75, 0.0, 512, 3, "Clay roof tiles"),
    "TILE_ROOF_GREEN": ("Brick", "#2F5D50", 0.6, 0.0, 512, 3, "Glazed green roof tiles"),
    "ASPHALT_SHINGLE": ("Asphalt", "#4A4A48", 0.95, 0.0, 512, 3, "Shingles"),
    "COPPER_ROOF_GREEN": ("Metal", "#5E8F7A", 0.6, 0.6, 512, 3, "Patinated copper"),
    "COBBLE": ("Cobblestone", "#6E665C", 0.85, 0.0, 512, 3, "Cobbled lanes"),
    "TIMBER_LACQUER": ("Wood", "#7A2E22", 0.4, 0.0, 512, 2, "Lacquered timber"),
    "TIMBER_DARK": ("Wood", "#5B4636", 0.8, 0.0, 512, 2, "Dark stained timber"),
    "TIMBER_LIGHT": ("WoodPlanks", "#C8A574", 0.7, 0.0, 512, 2, "Light timber cladding"),
    "TIMBER_LOG": ("Wood", "#6B4E31", 0.9, 0.0, 512, 2, "Log cabin"),
    "TIMBER_PAINTED": ("WoodPlanks", "#A3442E", 0.8, 0.0, 512, 2, "Painted boards (tint per building)"),
    "TIMBER_WET": ("WoodPlanks", "#4F4033", 0.5, 0.0, 512, 2, "Wet pier timber"),
    "TIMBER_WEATHERED": ("WoodPlanks", "#8A7A66", 0.95, 0.0, 512, 2, "Weathered fairground timber"),
    "TIMBER_MINE": ("Wood", "#5C4A36", 0.95, 0.0, 256, 2, "Mine props"),
    "TEAK_DECK": ("WoodPlanks", "#B08456", 0.6, 0.0, 512, 2, "Teak decking"),
    "PAPER_LANTERN": ("Fabric", "#E0B04A", 0.9, 0.0, 256, 1, "Emissive lantern skin"),
    "SIDING_PAINTED": ("WoodPlanks", "#C9B79C", 0.8, 0.0, 512, 2, "Painted lap siding (tint per house)"),
    "SIDING_WATERDAMAGED": ("WoodPlanks", "#7E8A82", 0.7, 0.0, 512, 2, "Flood-stained siding with waterline"),
    "CONCRETE_PAINTED": ("Concrete", "#B7B3AA", 0.85, 0.0, 512, 4, "Painted concrete"),
    "CONCRETE_RAW": ("Concrete", "#9DA3A6", 0.9, 0.0, 512, 4, "Raw concrete"),
    "CONCRETE_PANEL": ("Concrete", "#C7C9C6", 0.8, 0.0, 512, 4, "Precast panels"),
    "CONCRETE_PRECAST": ("Concrete", "#B8B8B2", 0.85, 0.0, 512, 4, "Stadium precast"),
    "CONCRETE_DAM": ("Concrete", "#B8B5AC", 0.9, 0.0, 1024, 6, "Dam concrete with lift lines"),
    "CONCRETE_QUAY": ("Concrete", "#8F8C84", 0.9, 0.0, 512, 4, "Quay concrete with bollards trim"),
    "CONCRETE_WEATHERED": ("Concrete", "#7F8378", 0.95, 0.0, 512, 4, "Stained fort concrete"),
    "CONCRETE_TUNNEL": ("Concrete", "#6F6E6A", 0.9, 0.0, 512, 4, "Tunnel segments"),
    "CONCRETE_BRIDGE": ("Concrete", "#9EA3A8", 0.85, 0.0, 512, 6, "Bridge concrete"),
    "CORRUGATED_STEEL": ("CorrodedMetal", "#7B7F83", 0.6, 0.8, 512, 3, "Corrugated cladding"),
    "RUST": ("CorrodedMetal", "#8A4B2A", 0.9, 0.6, 512, 2, "Rusted steel"),
    "SAFETY_YELLOW": ("SmoothPlastic", "#E2B43A", 0.6, 0.2, 256, 2, "Safety paint with chevron trim"),
    "CONTAINER_PAINTED": ("CorrodedMetal", "#2E5E8C", 0.7, 0.6, 512, 6, "Container sides (tint: blue, red, amber, grey)"),
    "ASPHALT": ("Asphalt", "#3A3B3C", 0.9, 0.0, 1024, 8, "Road asphalt with lane-marking decals"),
    "ASPHALT_RUNWAY": ("Asphalt", "#4A4B4C", 0.9, 0.0, 1024, 10, "Runway asphalt"),
    "SIGN_GREEN": ("SmoothPlastic", "#2E7D32", 0.5, 0.2, 256, 1, "Highway sign"),
    "TILE_METRO": ("Ceramic", "#E8E2D0", 0.3, 0.0, 512, 2, "Metro wall tiles with line-colour band"),
    "TERRAZZO": ("Marble", "#EDE7DC", 0.3, 0.0, 512, 4, "Terrazzo floors"),
    "PANEL_WHITE": ("SmoothPlastic", "#F2F4F5", 0.4, 0.1, 512, 4, "White composite panels"),
    "PANEL_METAL": ("DiamondPlate", "#9AA0A6", 0.5, 0.8, 512, 4, "Metal panels"),
    "LINO_HOSPITAL": ("SmoothPlastic", "#CFE3DA", 0.4, 0.0, 256, 2, "Hospital lino"),
    "MEMBRANE_ROOF": ("Fabric", "#ECF0F1", 0.7, 0.0, 512, 6, "Tensile membrane"),
    "SEATING_RED": ("Plastic", "#C0392B", 0.5, 0.0, 256, 1, "Stadium seats"),
    "PAINT_PEELING": ("SmoothPlastic", "#D35454", 0.8, 0.0, 512, 2, "Peeling fairground paint"),
    "MARQUEE_LIGHTS": ("Neon", "#F7B538", 0.4, 0.0, 256, 1, "Marquee bulbs (warm)"),
    "TERRACOTTA_FACADE": ("Brick", "#C07A50", 0.7, 0.0, 512, 3, "Terracotta facade blocks"),
    "SCAFFOLD": ("Metal", "#8C9196", 0.5, 0.9, 256, 2, "Scaffold tubes"),
    "IRON_PAINTED": ("Metal", "#3B4C5A", 0.55, 0.7, 256, 2, "Painted ironwork"),
    "ADOBE": ("Sand", "#D8B07A", 0.95, 0.0, 512, 3, "Adobe render"),
    "SANDSTONE": ("Sandstone", "#C9A06B", 0.9, 0.0, 512, 4, "Sandstone"),
    "SHADE_CLOTH": ("Fabric", "#6E8A99", 0.9, 0.0, 256, 2, "Shade sails"),
    "ROCK_GRANITE": ("Rock", "#8C949B", 0.85, 0.0, 1024, 8, "Granite"),
    "ROCK_RED": ("Rock", "#A0522D", 0.9, 0.0, 1024, 8, "Red quarry rock"),
    "ROCK_MOSSY": ("Rock", "#5C6B4E", 0.9, 0.0, 512, 4, "Mossy rock"),
    "ROCK_LIMESTONE": ("Limestone", "#5A5148", 0.85, 0.0, 512, 4, "Cave limestone"),
    "CRYSTAL_EMISSIVE": ("Glass", "#9AD1D4", 0.1, 0.0, 256, 1, "Emissive crystals (cave)"),
    "SNOW": ("Snow", "#F2F5F7", 0.8, 0.0, 512, 6, "Snow"),
    "FOREST_FLOOR": ("Ground", "#4A3B2A", 0.95, 0.0, 512, 4, "Needles and leaf litter"),
    "CROP_FIELD": ("Grass", "#C9A64B", 0.95, 0.0, 512, 8, "Crop rows"),
    "METAL_RAILING": ("Metal", "#3E4A52", 0.5, 0.9, 256, 1, "Railings"),
}
mats = []
for k, (rbx, hexc, rough, metal, px, tile, desc) in MAT_TABLE.items():
    mats.append({"id": "MAT_" + k, "roblox_material": f"Enum.Material.{rbx}", "material_variant": f"TITAN_{k}",
                 "base_colour": hexc, "roughness": rough, "metalness": metal, "texture_px": px,
                 "texture_maps": ["ColorMap", "NormalMap (OpenGL)", "RoughnessMap"] + (["MetalnessMap"] if metal > 0.3 else []),
                 "tiling_m": tile, "tiling_studs": round(tile * S, 2), "description": desc,
                 "blender_material": f"M_{k}", "source": "procedural or CC0 (Poly Haven / ambientCG) per LEGAL_ASSET_RESOURCES.md"})
referenced = set()
for d in dm["districts"]:
    referenced.update(d["architecture"].get("materials", []))
missing = sorted(m for m in referenced if m[4:] not in MAT_TABLE)
material_registry = {
    "policy": {"texture_sizes": "512 default; 1024 only for surfaces >= 20 studs or hero assets; 256 for small props; no 4K "
                                "(RBX-057, research s.10.6 #23)",
               "reuse": "Prefer MaterialVariants (tileable, world-space) + trim sheets; tint with SurfaceAppearance.Color "
                        "or part Color; one texture set per kit family where possible.",
               "normal_maps": "OpenGL (Y+) convention", "transparency": "0 or 1 except glass/VFX (overdraw)",
               "texel_density": "about 64-128 px per stud near camera surfaces",
               "naming": "Blender M_<NAME>; Roblox MaterialVariant TITAN_<NAME>; registry id MAT_<NAME>"},
    "materials": mats, "unresolved_references": missing}

# =====================================================================  ASSETS
assets = []


def A(aid, name, cat, dims, desc, mats_, conn, origin, method, lod, coll, interactive=None, anim=None,
      reuse="high", prio=2, procedural=True, kit=None, blackline=None, tri=None):
    assets.append({"id": aid, "name": name, "category": cat, "dims_m": dims,
                   "dims_studs": [round(v * S, 2) for v in dims], "visual": desc, "materials": mats_,
                   "modular_connections": conn, "origin": origin, "construction": method,
                   "textures": "trim sheet / MaterialVariant per materials", "lod": lod, "collision": coll,
                   "interactive": interactive, "animation": anim, "reusability": reuse, "priority": prio,
                   "procedural": procedural, "kit_family": kit, "blackline_reuse": blackline,
                   "tri_budget_lod0": tri})


KITS = {
    "KIT_RESIDENTIAL_TIMBER": (["MAT_SIDING_PAINTED", "MAT_ASPHALT_SHINGLE"], 3.0),
    "KIT_RESIDENTIAL_MASONRY": (["MAT_BRICK_BROWN", "MAT_CONCRETE_PAINTED"], 3.1),
    "KIT_MASONRY_OLD": (["MAT_BRICK_OCHRE", "MAT_PLASTER_CREAM", "MAT_SLATE_ROOF"], 3.4),
    "KIT_OFFICE_CURTAIN": (["MAT_GLASS_CURTAIN_BLUE", "MAT_STEEL_BRUSHED", "MAT_STONE_PALE"], 3.9),
    "KIT_INDUSTRIAL_STEEL": (["MAT_CORRUGATED_STEEL", "MAT_CONCRETE_RAW"], 4.0),
    "KIT_SHOPHOUSE": (["MAT_PLASTER_RED", "MAT_TIMBER_LACQUER", "MAT_TILE_ROOF_GREEN"], 3.4),
    "KIT_ADOBE": (["MAT_ADOBE", "MAT_SANDSTONE"], 3.0),
    "KIT_TIMBER_ALPINE": (["MAT_TIMBER_DARK", "MAT_STONE_FIELD", "MAT_SLATE_ROOF"], 2.9),
    "KIT_TIMBER_LOG": (["MAT_TIMBER_LOG"], 2.8),
    "KIT_TIMBER_FARM": (["MAT_TIMBER_PAINTED", "MAT_CORRUGATED_STEEL"], 3.0),
    "KIT_PANEL_WHITE": (["MAT_PANEL_WHITE", "MAT_GLASS_CLEAR"], 4.0),
    "KIT_CIVIC_BRICK": (["MAT_BRICK_RED", "MAT_STONE_PALE"], 3.6),
    "KIT_COMMERCIAL_LIGHT": (["MAT_PANEL_METAL", "MAT_GLASS_SHOPFRONT"], 4.5),
    "KIT_TERRACOTTA": (["MAT_TERRACOTTA_FACADE", "MAT_GLASS_CLEAR"], 5.0),
    "KIT_COASTAL_TIMBER": (["MAT_TIMBER_PAINTED", "MAT_STONE_GREY"], 2.8),
    "KIT_PARKING": (["MAT_CONCRETE_RAW", "MAT_SAFETY_YELLOW"], 3.0),
    "KIT_FAIRGROUND": (["MAT_PAINT_PEELING", "MAT_TIMBER_WEATHERED"], 5.0),
}
MODULES = [("WALL_SOLID_1M", 1), ("WALL_SOLID_2M", 2), ("WALL_SOLID_4M", 4), ("WALL_WINDOW_2M", 2), ("WALL_WINDOW_4M", 4),
           ("WALL_DOOR_2M", 2), ("WALL_CORNER_OUT", 0.3), ("WALL_CORNER_IN", 0.3), ("WALL_GROUND_SHOPFRONT_4M", 4)]
for kit, (kmats, fh) in KITS.items():
    short = kit[4:]
    for mod, wdt in MODULES:
        if mod == "WALL_GROUND_SHOPFRONT_4M" and short in ("TIMBER_LOG", "TIMBER_FARM", "ADOBE", "PARKING", "TIMBER_ALPINE"):
            continue
        h = fh + (1.0 if "SHOPFRONT" in mod else 0)
        A(f"AS_{short}_{mod}", f"{short.title()} {mod.replace('_', ' ').lower()}", "building_module",
          [wdt, 0.3, h], f"{mod.lower()} module for {kit}, beveled edges (0.02 m), facade trim from the kit trim sheet",
          kmats, {"grid_m": 1, "snap": "left/right edges on 1 m grid; top/bottom at floor height", "sockets": ["S_Left", "S_Right", "S_Top"]},
          "bottom-centre on the floor line at the outer face (BLACKLINE convention)",
          "bmesh generator 07_generate_buildings.py (kit module factory)",
          {"lod0": "authored", "lod1": "openings kept, trim removed (40%)", "lod2": "merged into building shell box (SLIM)"},
          {"visual": "CanCollide off, Box", "proxy": "one Box part per wall run; door/window openings as gaps"},
          interactive=("IX_DOOR_HINGED" if "DOOR" in mod else ("IX_GLASS_BREAKABLE" if "WINDOW" in mod or "SHOPFRONT" in mod else None)),
          prio=1 if short in ("MASONRY_OLD", "OFFICE_CURTAIN", "RESIDENTIAL_MASONRY") else 2, kit=kit, tri=600 if "SOLID" in mod else 1400)
    for f_ in (("FLOOR_2X2", [2, 2, 0.25]), ("FLOOR_4X4", [4, 4, 0.25]), ("FLOOR_STAIR_OPENING_4X6", [4, 6, 0.25]),
               ("CEILING_4X4", [4, 4, 0.05]), ("ROOF_PARAPET_4M", [4, 0.3, 1.05])):
        A(f"AS_{short}_{f_[0]}", f"{short.title()} {f_[0].lower()}", "building_module", f_[1],
          f"{f_[0].lower()} for {kit}", kmats, {"grid_m": 2, "snap": "corners on 2 m grid"}, "bottom-centre",
          "bmesh generator", {"lod0": "authored", "lod1": "same", "lod2": "merged"},
          {"visual": "floors: CanCollide via proxy slab Box", "proxy": "Box"}, kit=kit, prio=2, tri=200)

GENERIC = [
    # id, name, cat, dims, desc, mats, interaction, anim, prio, tri, blackline
    ("AS_DOOR_INTERIOR", "Interior hinged door", "door", [1.0, 0.12, 2.1], "Panel door + frame, 3 damage states", ["MAT_TIMBER_LIGHT"], "IX_DOOR_HINGED", "hinge 0-100 deg", 1, 900, "src/shared/Environment/Kit/door_wood.luau (reuse as-is)"),
    ("AS_DOOR_EXTERIOR", "Exterior door", "door", [1.12, 0.15, 2.2], "Solid exterior door with glazed panel", ["MAT_TIMBER_DARK", "MAT_GLASS_CLEAR"], "IX_DOOR_HINGED", "hinge", 1, 1100, "door_wood (variant)"),
    ("AS_DOOR_DOUBLE_GLASS", "Double glass door", "door", [2.0, 0.1, 2.4], "Aluminium double glass doors", ["MAT_STEEL_BRUSHED", "MAT_GLASS_CLEAR"], "IX_DOOR_DOUBLE", "twin hinge", 1, 1200, None),
    ("AS_DOOR_REVOLVING", "Revolving door", "door", [2.4, 2.4, 2.6], "4-wing revolving door drum", ["MAT_STEEL_BRUSHED", "MAT_GLASS_CLEAR"], "IX_DOOR_REVOLVING", "continuous rotate", 3, 2500, None),
    ("AS_DOOR_SLIDING_AUTO", "Automatic sliding door", "door", [2.4, 0.15, 2.4], "Automatic sliding glass pair", ["MAT_STEEL_BRUSHED", "MAT_GLASS_CLEAR"], "IX_DOOR_SLIDING_AUTO", "slide 1.1 m each", 2, 900, None),
    ("AS_DOOR_FIRE", "Fire door", "door", [1.0, 0.1, 2.1], "Steel fire door with push bar and wired glass", ["MAT_PANEL_METAL"], "IX_DOOR_FIRE", "hinge + closer", 1, 700, None),
    ("AS_DOOR_GARAGE_SECTIONAL", "Sectional garage door", "door", [2.6, 0.1, 2.3], "Domestic sectional door on rails", ["MAT_PANEL_METAL"], "IX_GARAGE_DOOR", "rail roll-up", 2, 1100, "RollingDoor service"),
    ("AS_DOOR_ROLLER_INDUSTRIAL", "Industrial roller shutter", "door", [5.0, 0.3, 5.0], "Roller shutter with motor box", ["MAT_CORRUGATED_STEEL"], "IX_ROLLER_DOOR", "roll-up", 1, 1200, "RollingDoor service (reuse)"),
    ("AS_SHUTTER_SECURITY", "Security shutter", "door", [3.0, 0.2, 2.6], "Shopfront security grille", ["MAT_STEEL_BRUSHED"], "IX_SHUTTER_ROLLER", "roll-up", 2, 800, "RollingDoor service"),
    ("AS_DOOR_BARN", "Barn door", "door", [3.5, 0.15, 3.5], "Sliding barn door on top rail", ["MAT_TIMBER_PAINTED"], "IX_BARN_DOOR", "slide", 3, 700, None),
    ("AS_HANGAR_DOOR_LEAF", "Hangar door leaf", "door", [12, 0.6, 20], "Telescoping hangar door leaf (x6 per hangar)", ["MAT_CORRUGATED_STEEL"], "IX_HANGAR_DOOR", "slide on rail", 3, 1500, None),
    ("AS_WINDOW_CASEMENT", "Casement window", "window", [1.2, 0.15, 1.4], "Openable casement, breakable pane", ["MAT_TIMBER_LIGHT", "MAT_GLASS_CLEAR"], "IX_WINDOW_OPEN", "hinge 0-80", 2, 500, "window kits (destruction lane)"),
    ("AS_WINDOW_OFFICE_BAND", "Office band glazing", "window", [1.6, 0.1, 2.6], "Fixed glazing panel, breakable", ["MAT_GLASS_CURTAIN_BLUE"], "IX_GLASS_BREAKABLE", None, 1, 300, None),
    ("AS_GLASS_PANE_BREAKABLE", "Breakable glass pane", "window", [1.2, 0.02, 1.4], "Intact / cracked / broken states + shard debris", ["MAT_GLASS_CLEAR"], "IX_GLASS_BREAKABLE", "swap states", 1, 200, "Environment DestructionService states"),
    ("AS_SKYLIGHT", "Skylight", "window", [2, 2, 0.4], "Roof skylight frame", ["MAT_STEEL_BRUSHED", "MAT_GLASS_CLEAR"], None, None, 3, 300, None),
    ("AS_STAIR_FLIGHT_3M", "Stair flight (3.0 m rise)", "stair", [1.2, 4.8, 3.0], "17 risers x 0.175, 16 treads x 0.28, steel/concrete", ["MAT_CONCRETE_RAW", "MAT_METAL_RAILING"], None, None, 1, 1500, None),
    ("AS_STAIR_U_CORE", "U-return stair core", "stair", [3.0, 6.0, 3.0], "Two flights + landings, per floor height", ["MAT_CONCRETE_RAW", "MAT_METAL_RAILING"], None, None, 1, 2500, None),
    ("AS_STAIR_SPIRAL", "Spiral stair", "stair", [2.2, 2.2, 3.0], "Clock-tower spiral stair (old town)", ["MAT_IRON_PAINTED"], None, None, 2, 3000, None),
    ("AS_FIRE_ESCAPE_BAY", "Fire escape bay", "stair", [3.0, 1.4, 3.0], "External steel fire escape per floor + drop ladder", ["MAT_IRON_PAINTED"], "IX_LADDER_DROP", "ladder slide", 2, 1800, None),
    ("AS_LADDER_CAGE_4M", "Caged ladder 4 m", "stair", [0.7, 0.8, 4.0], "Cat ladder with cage", ["MAT_SAFETY_YELLOW"], "IX_LADDER", None, 1, 600, None),
    ("AS_ESCALATOR", "Escalator", "stair", [1.6, 12, 5.5], "Escalator with moving steps texture", ["MAT_STEEL_BRUSHED"], "IX_ESCALATOR", "texture scroll + conveyor velocity", 2, 4000, None),
    ("AS_ELEVATOR_CAR", "Elevator car", "elevator", [1.6, 1.6, 2.4], "Car with doors, panel, light", ["MAT_STEEL_BRUSHED"], "IX_ELEVATOR", "prismatic travel", 1, 2500, None),
    ("AS_ELEVATOR_LANDING_DOORS", "Elevator landing doors", "elevator", [1.8, 0.2, 2.2], "Centre-opening landing doors + call panel", ["MAT_STEEL_BRUSHED"], "IX_ELEVATOR", "slide", 1, 600, None),
    ("AS_RAILING_2M", "Railing 2 m", "railing", [2, 0.06, 1.05], "Steel balustrade", ["MAT_METAL_RAILING"], None, None, 1, 300, None),
    ("AS_BALCONY_3M", "Balcony 3 m", "balcony", [3, 1.6, 1.1], "Cantilever slab + railing", ["MAT_CONCRETE_PAINTED", "MAT_METAL_RAILING"], None, None, 2, 700, None),
    ("AS_COLUMN_ROUND", "Round column", "column", [0.6, 0.6, 4], "Plain round column", ["MAT_STONE_PALE"], None, None, 2, 400, None),
    ("AS_COLUMN_CLASSICAL", "Classical column", "column", [0.8, 0.8, 7], "Old-town classical column", ["MAT_STONE_PALE"], None, None, 3, 1800, None),
    ("AS_ROAD_HWY_20M", "Expressway segment 20 m", "road", [28, 20, 0.4], "6-lane carriageway with barrier, markings decal", ["MAT_ASPHALT"], None, None, 1, 400, None),
    ("AS_ROAD_ART_20M", "Arterial segment 20 m", "road", [30, 20, 0.3], "4 lanes + parking + sidewalks + curbs", ["MAT_ASPHALT", "MAT_CONCRETE_RAW"], None, None, 1, 600, None),
    ("AS_ROAD_LOC_10M", "Local street 10 m", "road", [12, 10, 0.3], "2 lanes + sidewalks", ["MAT_ASPHALT", "MAT_CONCRETE_RAW"], None, None, 1, 300, None),
    ("AS_ROAD_LANE_COBBLE_10M", "Cobbled lane 10 m", "road", [6, 10, 0.2], "Old-town lane with gutter", ["MAT_COBBLE"], None, None, 1, 300, None),
    ("AS_ROAD_INTERSECTION_4WAY", "4-way intersection", "road", [30, 30, 0.3], "Crosswalks, stop lines", ["MAT_ASPHALT"], None, None, 1, 800, None),
    ("AS_ROAD_INTERSECTION_T", "T intersection", "road", [30, 30, 0.3], "T junction", ["MAT_ASPHALT"], None, None, 1, 700, None),
    ("AS_ROAD_CURVE_30", "Curve segment (30 deg, R=60)", "road", [30, 32, 0.3], "Curve piece, any class via width param", ["MAT_ASPHALT"], None, None, 1, 900, None),
    ("AS_SIDEWALK_TILE_2M", "Sidewalk tile 2 m", "road", [2, 2, 0.15], "Paver tile", ["MAT_CONCRETE_RAW"], None, None, 1, 50, None),
    ("AS_CURB_2M", "Curb 2 m", "road", [2, 0.3, 0.15], "Granite curb", ["MAT_GRANITE_DARK"], None, None, 1, 60, None),
    ("AS_MANHOLE", "Manhole cover", "road", [0.8, 0.8, 0.05], "Cast iron cover (decal on road)", ["MAT_IRON_PAINTED"], "IX_HATCH_LADDER", None, 3, 100, None),
    ("AS_STREETLIGHT", "Streetlight", "street_furniture", [0.4, 2.2, 9], "Single-arm LED streetlight", ["MAT_STEEL_PAINTED_GREEN"], "IX_LIGHT_ZONE", None, 1, 500, None),
    ("AS_TRAFFIC_SIGNAL", "Traffic signal", "street_furniture", [0.5, 4, 6], "Mast arm signal, 3 aspects", ["MAT_IRON_PAINTED"], None, "aspect cycle", 2, 900, None),
    ("AS_BENCH", "Bench", "street_furniture", [1.8, 0.6, 0.85], "Timber/steel bench", ["MAT_TIMBER_LIGHT"], None, None, 2, 300, None),
    ("AS_BIN", "Litter bin", "street_furniture", [0.5, 0.5, 1.0], "Steel bin", ["MAT_STEEL_PAINTED_GREEN"], None, None, 2, 200, None),
    ("AS_BUS_SHELTER", "Bus shelter", "street_furniture", [4, 1.6, 2.6], "Glass shelter with ad panel", ["MAT_STEEL_BRUSHED", "MAT_GLASS_CLEAR"], "IX_GLASS_BREAKABLE", None, 2, 900, None),
    ("AS_HYDRANT", "Fire hydrant", "street_furniture", [0.4, 0.4, 0.8], "Hydrant", ["MAT_SAFETY_YELLOW"], "IX_HYDRANT_SPRAY", None, 3, 200, None),
    ("AS_BOLLARD", "Bollard", "street_furniture", [0.25, 0.25, 0.9], "Steel bollard", ["MAT_STEEL_BRUSHED"], None, None, 2, 60, None),
    ("AS_JERSEY_BARRIER", "Jersey barrier", "street_furniture", [3, 0.6, 0.8], "Concrete barrier", ["MAT_CONCRETE_RAW"], None, None, 1, 100, "src/shared/Environment/Kit/jersey_barrier.luau (reuse)"),
    ("AS_SIGN_GANTRY", "Highway sign gantry", "street_furniture", [30, 1, 8], "Overhead gantry with direction signs", ["MAT_SIGN_GREEN", "MAT_STEEL_BRUSHED"], None, None, 2, 1500, None),
    ("AS_BRIDGE_GIRDER_SPAN_30M", "Girder bridge span 30 m", "bridge", [30, 30, 2.5], "Box girder deck + barriers", ["MAT_CONCRETE_BRIDGE"], None, None, 1, 1200, None),
    ("AS_BRIDGE_PIER", "Bridge pier", "bridge", [6, 3, 12], "Hammerhead pier (height param)", ["MAT_CONCRETE_BRIDGE"], None, None, 1, 400, None),
    ("AS_SUSPENSION_DECK_20M", "Suspension deck 20 m", "bridge", [32, 20, 3], "Orthotropic deck, hangers, catwalk underneath", ["MAT_STEEL_PAINTED_BLUE"], None, None, 2, 2000, None),
    ("AS_SUSPENSION_TOWER", "Suspension tower", "bridge", [30, 12, 160], "Twin-leg tower with portal beams, internal ladder", ["MAT_CONCRETE_BRIDGE"], "IX_LADDER", None, 2, 8000, None),
    ("AS_STONE_ARCH_SPAN", "Stone arch span", "bridge", [12, 24, 14], "Masonry arch (old town / viaduct)", ["MAT_STONE_GREY"], None, None, 1, 1800, None),
    ("AS_TUNNEL_ROAD_20M", "Road tunnel 20 m", "tunnel", [14, 20, 8], "Horseshoe road tunnel with lights and walkway", ["MAT_CONCRETE_TUNNEL"], None, None, 2, 900, None),
    ("AS_TUNNEL_METRO_20M", "Metro twin box 20 m", "tunnel", [9.6, 20, 6.2], "Twin-track box with walkways, cable trays", ["MAT_CONCRETE_TUNNEL"], None, None, 1, 900, None),
    ("AS_TUNNEL_PORTAL", "Tunnel portal", "tunnel", [16, 6, 10], "Portal headwall with signage", ["MAT_CONCRETE_TUNNEL"], None, None, 2, 1200, None),
    ("AS_METRO_PLATFORM_20M", "Metro platform 20 m", "tunnel", [10, 20, 4.5], "Island platform section, tiles, benches, signage", ["MAT_TILE_METRO", "MAT_TERRAZZO"], None, None, 1, 2500, None),
    ("AS_RAIL_TRACK_20M", "Rail track 20 m", "rail", [3.0, 20, 0.5], "Rails, sleepers, ballast", ["MAT_STEEL_BRUSHED", "MAT_CONCRETE_RAW"], None, None, 1, 700, None),
    ("AS_RAIL_SWITCH", "Rail switch", "rail", [4, 30, 0.5], "Turnout", ["MAT_STEEL_BRUSHED"], None, "points throw", 2, 1500, None),
    ("AS_CATENARY_MAST", "Catenary mast", "rail", [0.4, 3.5, 7], "Overhead line mast + wires", ["MAT_STEEL_PAINTED_GREEN"], None, None, 2, 400, None),
    ("AS_CONTAINER_20FT", "Shipping container 20 ft", "container", [6.06, 2.44, 2.59], "Openable doors, 4 tints", ["MAT_CONTAINER_PAINTED"], "IX_CONTAINER_DOORS", "twin hinge", 1, 1200, None),
    ("AS_CONTAINER_40FT", "Shipping container 40 ft", "container", [12.19, 2.44, 2.59], "Openable doors, interior variants", ["MAT_CONTAINER_PAINTED"], "IX_CONTAINER_DOORS", "twin hinge", 1, 1500, None),
    ("AS_PIPE_RACK_10M", "Pipe rack 10 m", "industrial", [10, 4, 6], "Steel rack with pipe bundles", ["MAT_RUST", "MAT_STEEL_PAINTED_GREEN"], None, None, 2, 2000, None),
    ("AS_CONVEYOR_4M", "Conveyor 4 m", "industrial", [4, 1.2, 1.1], "Belt conveyor section", ["MAT_SAFETY_YELLOW", "MAT_STEEL_BRUSHED"], "IX_CONVEYOR", "texture scroll + AssemblyLinearVelocity", 2, 800, None),
    ("AS_GANTRY_CRANE", "Gantry crane", "industrial", [30, 12, 24], "Rail-mounted gantry with trolley and hook", ["MAT_SAFETY_YELLOW"], "IX_CRANE_CONTROL", "prismatic travel x/y + hook", 2, 9000, None),
    ("AS_OVERHEAD_CRANE", "Overhead crane", "industrial", [20, 3, 2], "Bridge crane in factory hall", ["MAT_SAFETY_YELLOW"], "IX_OVERHEAD_CRANE", "prismatic", 2, 3000, None),
    ("AS_CATWALK_4M", "Catwalk 4 m", "industrial", [4, 1.0, 1.1], "Grating catwalk with handrails", ["MAT_PANEL_METAL"], None, None, 1, 500, None),
    ("AS_STORAGE_TANK", "Storage tank", "industrial", [10, 10, 12], "Vertical tank with spiral stair", ["MAT_STEEL_BRUSHED"], "IX_LADDER", None, 2, 3000, None),
    ("AS_STS_CRANE", "Ship-to-shore crane", "industrial", [30, 120, 75], "Quay crane with stair tower and cab", ["MAT_STEEL_PAINTED_BLUE"], "IX_CRANE_CONTROL", "trolley + spreader", 2, 18000, None),
    ("AS_SCAFFOLD_BAY", "Scaffold bay", "construction", [2.5, 1.2, 2], "Tube scaffold bay with boards", ["MAT_SCAFFOLD"], "IX_LADDER", None, 2, 600, None),
    ("AS_TOWER_CRANE", "Tower crane", "construction", [6, 70, 190], "Tower crane, climbable mast ladder, cab", ["MAT_SAFETY_YELLOW"], "IX_CRANE_CONTROL", "slew + trolley", 2, 12000, None),
    ("AS_SITE_HOARDING_4M", "Site hoarding 4 m", "construction", [4, 0.1, 2.4], "Painted hoarding panel", ["MAT_TIMBER_PAINTED"], None, None, 3, 100, None),
    ("AS_TREE_CONIFER_L", "Conifer large", "vegetation", [6, 6, 24], "Spruce, 3 LODs + far card", ["MAT_FOREST_FLOOR"], None, "wind sway (client)", 1, 4000, None),
    ("AS_TREE_CONIFER_M", "Conifer medium", "vegetation", [4, 4, 14], "Spruce", ["MAT_FOREST_FLOOR"], None, "wind sway", 1, 2500, None),
    ("AS_TREE_BROADLEAF_L", "Broadleaf large", "vegetation", [10, 10, 16], "Plane/oak type street & park tree", ["MAT_FOREST_FLOOR"], None, "wind sway", 1, 5000, None),
    ("AS_TREE_BROADLEAF_S", "Broadleaf small", "vegetation", [5, 5, 7], "Street tree", ["MAT_FOREST_FLOOR"], None, "wind sway", 1, 2000, None),
    ("AS_TREE_PALM", "Palm", "vegetation", [5, 5, 12], "Resort palm", ["MAT_FOREST_FLOOR"], None, "wind sway", 2, 1800, None),
    ("AS_TREE_ALPINE_DEAD", "Dead alpine tree", "vegetation", [3, 3, 10], "Snag", ["MAT_TIMBER_WEATHERED"], None, None, 3, 900, None),
    ("AS_BUSH_M", "Bush", "vegetation", [2, 2, 1.5], "Shrub cluster", ["MAT_FOREST_FLOOR"], None, "wind sway", 1, 800, None),
    ("AS_HEDGE_4M", "Hedge 4 m", "vegetation", [4, 1, 1.6], "Garden hedge", ["MAT_FOREST_FLOOR"], None, None, 2, 400, None),
    ("AS_CROP_PATCH_10M", "Crop patch 10 m", "vegetation", [10, 10, 1.2], "Wheat/corn card rows", ["MAT_CROP_FIELD"], None, "wind sway", 3, 1200, None),
    ("AS_ROCK_BOULDER_S", "Boulder small", "rock", [1.5, 1.2, 1.0], "Granite boulder", ["MAT_ROCK_GRANITE"], None, None, 1, 400, None),
    ("AS_ROCK_BOULDER_L", "Boulder large", "rock", [6, 5, 4], "Granite boulder", ["MAT_ROCK_GRANITE"], None, None, 1, 1500, None),
    ("AS_CLIFF_CHUNK_20M", "Cliff chunk 20 m", "rock", [20, 10, 18], "Modular cliff face, Hull collision split", ["MAT_ROCK_GRANITE"], None, None, 1, 6000, None),
    ("AS_FURN_BED_DOUBLE", "Double bed", "furniture", [1.6, 2.1, 0.9], "Bed with bedding", ["MAT_TIMBER_LIGHT"], None, None, 2, 900, None),
    ("AS_FURN_SOFA", "Sofa", "furniture", [2.2, 0.9, 0.85], "3-seat sofa", ["MAT_TIMBER_DARK"], "IX_PHYSICS_PROP_HEAVY", None, 2, 900, None),
    ("AS_FURN_TABLE_DINING", "Dining table", "furniture", [1.6, 0.9, 0.75], "Table", ["MAT_TIMBER_LIGHT"], "IX_PHYSICS_PROP", None, 2, 300, None),
    ("AS_FURN_CHAIR", "Chair", "furniture", [0.45, 0.5, 0.9], "Chair", ["MAT_TIMBER_LIGHT"], "IX_PHYSICS_PROP", None, 2, 300, None),
    ("AS_FURN_DESK_OFFICE", "Office desk", "furniture", [1.6, 0.8, 0.75], "Desk + monitor", ["MAT_PANEL_WHITE"], "IX_TERMINAL", None, 1, 900, "src/shared/Environment/Kit/desk_office.luau (reuse)"),
    ("AS_FURN_OFFICE_CHAIR", "Office chair", "furniture", [0.6, 0.6, 1.1], "Swivel chair", ["MAT_PANEL_METAL"], "IX_PHYSICS_PROP", None, 2, 600, None),
    ("AS_FURN_SHELF", "Shelf unit", "furniture", [1.0, 0.4, 2.0], "Shelving", ["MAT_PANEL_METAL"], None, None, 2, 300, None),
    ("AS_FURN_KITCHEN_RUN_3M", "Kitchen run 3 m", "furniture", [3, 0.6, 0.9], "Base + wall units, sink, hob", ["MAT_PANEL_WHITE"], "IX_DRAWER", None, 2, 1500, None),
    ("AS_FURN_FRIDGE", "Fridge", "furniture", [0.7, 0.7, 1.8], "Fridge with opening door", ["MAT_PANEL_WHITE"], "IX_FRIDGE", "hinge", 2, 400, None),
    ("AS_FURN_WC", "WC", "furniture", [0.4, 0.7, 0.8], "Toilet", ["MAT_PANEL_WHITE"], None, None, 2, 400, None),
    ("AS_FURN_SINK", "Sink", "furniture", [0.6, 0.45, 0.9], "Basin + pedestal", ["MAT_PANEL_WHITE"], None, None, 2, 300, None),
    ("AS_FURN_BATH", "Bathtub", "furniture", [1.7, 0.75, 0.6], "Tub", ["MAT_PANEL_WHITE"], None, None, 3, 500, None),
    ("AS_FURN_LOCKER", "Locker bank", "furniture", [1.2, 0.5, 1.9], "4 lockers, opening doors", ["MAT_PANEL_METAL"], "IX_LOCKER", "hinge", 2, 700, None),
    ("AS_FURN_FILING", "Filing cabinet", "furniture", [0.5, 0.6, 1.3], "4-drawer cabinet", ["MAT_PANEL_METAL"], "IX_DRAWER", "slide", 2, 300, None),
    ("AS_FURN_VENDING", "Vending machine", "furniture", [1.0, 0.8, 1.9], "Lit vending machine", ["MAT_PANEL_METAL", "MAT_GLASS_CLEAR"], "IX_VENDING", None, 2, 900, None),
    ("AS_FURN_TERMINAL", "Computer terminal", "furniture", [0.6, 0.5, 0.5], "Monitor + keyboard, SurfaceGui screen", ["MAT_PANEL_WHITE"], "IX_TERMINAL", None, 1, 400, None),
    ("AS_LIGHT_CEILING_PANEL", "Ceiling light panel", "lighting", [0.6, 0.6, 0.05], "LED panel, SurfaceLight", ["MAT_PANEL_WHITE"], "IX_LIGHT_SWITCH", None, 1, 30, "src/shared/Environment/Kit/ceiling_lamp.luau (reuse)"),
    ("AS_LIGHT_PENDANT", "Pendant light", "lighting", [0.4, 0.4, 0.6], "Pendant", ["MAT_STEEL_BRUSHED"], "IX_LIGHT_SWITCH", "swing on impact", 2, 200, None),
    ("AS_LIGHT_WALL_SCONCE", "Wall sconce", "lighting", [0.2, 0.15, 0.3], "Sconce", ["MAT_BRONZE"], "IX_LIGHT_SWITCH", None, 2, 100, None),
    ("AS_LIGHT_FLOOD", "Floodlight", "lighting", [0.6, 0.4, 0.5], "Floodlight head", ["MAT_STEEL_BRUSHED"], None, None, 2, 200, None),
    ("AS_LIGHT_EMERGENCY", "Emergency light", "lighting", [0.3, 0.1, 0.15], "Exit sign / emergency bulkhead", ["MAT_PANEL_WHITE"], None, "blink in storms", 2, 60, None),
    ("AS_FUSE_BOX", "Breaker panel", "lighting", [0.6, 0.2, 0.8], "Breaker panel controlling a lighting circuit", ["MAT_PANEL_METAL"], "IX_BREAKER_PANEL", None, 1, 300, "src/shared/Environment/Kit/fuse_box.luau (reuse)"),
    ("AS_PROP_CRATE_WOOD", "Wooden crate", "prop", [1.0, 1.0, 1.0], "Crate, openable lid", ["MAT_TIMBER_WEATHERED"], "IX_CRATE_OPEN", None, 1, 300, "src/shared/Environment/Kit/crate_wood.luau (reuse)"),
    ("AS_PROP_PALLET", "Pallet", "prop", [1.2, 1.0, 0.15], "Pallet", ["MAT_TIMBER_WEATHERED"], "IX_PHYSICS_PROP", None, 2, 150, None),
    ("AS_PROP_BARREL_STEEL", "Steel drum (inert)", "prop", [0.6, 0.6, 0.9], "Inert drum (no explosive variant in TITAN)", ["MAT_RUST"], "IX_PHYSICS_PROP", None, 2, 300, None),
    ("AS_PROP_TRASH_BAGS", "Trash bags", "prop", [1.2, 0.8, 0.6], "Bag pile", ["MAT_PANEL_METAL"], None, None, 3, 300, None),
    ("AS_PROP_DUMPSTER", "Dumpster", "prop", [1.8, 1.2, 1.3], "Dumpster with opening lid", ["MAT_STEEL_PAINTED_GREEN"], "IX_CRATE_OPEN", "hinge", 2, 600, None),
    ("AS_PROP_MARKET_STALL", "Market stall", "prop", [3, 2, 2.6], "Canopy stall with produce", ["MAT_SHADE_CLOTH", "MAT_TIMBER_LIGHT"], None, None, 2, 1500, None),
    ("AS_PROP_LANTERN_STRING", "Lantern string", "prop", [10, 0.3, 0.5], "Paper lantern string (emissive)", ["MAT_PAPER_LANTERN"], None, "sway", 2, 600, None),
    ("AS_VEH_SEDAN", "Sedan", "vehicle", [4.7, 1.85, 1.45], "Original 4-door sedan, enterable, 4 seats", ["MAT_STEEL_PAINTED_BLUE", "MAT_GLASS_CLEAR"], "IX_VEHICLE_DRIVE", "wheels/doors", 1, 15000, "gem_1.0/car (CarBuilder.luau start point)"),
    ("AS_VEH_PICKUP", "Pickup", "vehicle", [5.3, 2.0, 1.9], "Original pickup", ["MAT_STEEL_PAINTED_GREEN"], "IX_VEHICLE_DRIVE", "wheels/doors", 2, 15000, None),
    ("AS_VEH_BOX_TRUCK", "Box truck", "vehicle", [7.5, 2.5, 3.4], "Box truck, openable rear", ["MAT_PANEL_WHITE"], "IX_VEHICLE_DRIVE", "wheels/roller", 2, 16000, None),
    ("AS_VEH_MOTORCYCLE", "Motorcycle", "vehicle", [2.1, 0.8, 1.2], "Road bike", ["MAT_STEEL_BRUSHED"], "IX_VEHICLE_DRIVE", "wheels", 2, 8000, None),
    ("AS_VEH_BUGGY", "Off-road buggy", "vehicle", [3.6, 1.9, 1.6], "Tube-frame buggy", ["MAT_SAFETY_YELLOW"], "IX_VEHICLE_DRIVE", "wheels/suspension", 2, 12000, None),
    ("AS_VEH_BUS", "City bus", "vehicle", [12, 2.55, 3.2], "Enterable bus", ["MAT_PANEL_WHITE"], "IX_VEHICLE_DRIVE", "doors", 3, 18000, None),
    ("AS_VEH_METRO_CAR", "Metro car", "vehicle", [18, 2.8, 3.6], "Enterable metro car, 4 doors per side", ["MAT_STEEL_BRUSHED"], "IX_TRAIN_RIDE", "doors slide", 1, 18000, None),
    ("AS_VEH_TRAIN_COACH", "Mainline coach", "vehicle", [24, 2.9, 4.0], "Enterable coach", ["MAT_STEEL_PAINTED_GREEN"], "IX_TRAIN_RIDE", "doors", 2, 18000, None),
    ("AS_VEH_RIB_BOAT", "RIB boat", "watercraft", [6, 2.4, 1.6], "Rigid inflatable", ["MAT_PANEL_METAL"], "IX_BOAT_DRIVE", "bob", 2, 8000, None),
    ("AS_VEH_FISHING_BOAT", "Fishing boat", "watercraft", [12, 4, 5], "Enterable wheelhouse", ["MAT_TIMBER_PAINTED"], "IX_BOAT_DRIVE", "bob", 3, 15000, None),
    ("AS_VEH_CABLE_CABIN", "Cable car cabin", "vehicle", [5, 3, 3], "12-person aerial tram cabin", ["MAT_STEEL_PAINTED_BLUE", "MAT_GLASS_CLEAR"], "IX_CABLE_CAR", "path follow", 2, 9000, None),
    ("AS_VEH_AIRLINER_STATIC", "Airliner (static, enterable)", "vehicle", [38, 36, 12], "Narrow-body cabin interior, cockpit", ["MAT_PANEL_WHITE"], None, "doors", 3, 20000, None),
]
for g in GENERIC:
    aid, name, cat, dims, desc, mats_, ix, anim, prio, tri, bl = g
    proc = cat in ("road", "rail", "tunnel", "bridge", "building_module", "street_furniture", "stair", "railing",
                   "balcony", "column", "container", "furniture", "lighting", "prop", "industrial", "construction")
    A(aid, name, cat, dims, desc, mats_, {"grid_m": 1 if cat not in ("road", "rail", "tunnel") else 10},
      "bottom-centre, front faces -Y (BLACKLINE contract)" if cat not in ("door",) else "frame bottom-centre; leaf pivot on hinge line",
      "bmesh/bpy procedural" if proc else "specialised modelling (hand/AI-assisted) + procedural details",
      {"lod0": "authored", "lod1": "50%", "lod2": "15% or SLIM / far card"},
      {"visual": "CanCollide off, Box" if cat not in ("vehicle", "watercraft") else "vehicle hull: Hull proxies",
       "proxy": "Box" if cat not in ("rock", "vegetation") else ("Hull" if cat == "rock" else "trunk cylinder->Box, foliage none")},
      interactive=ix, anim=anim, prio=prio, procedural=proc, blackline=bl, tri=tri)
cats = {}
for a in assets:
    cats[a["category"]] = cats.get(a["category"], 0) + 1
asset_registry = {
    "naming": {"asset_id": "AS_<FAMILY>_<NAME>", "blender_object": "<asset_id minus AS_>[_LOD1|_LOD2|_COL]",
               "collection": "COL_<chunk|kit>_<group>", "material": "M_<NAME>", "mesh": "ME_<object>",
               "script": "NN_verb_noun.py", "export": "<asset_id>.glb (studs)", "roblox": "Packages/TITAN/<category>/<asset_id>"},
    "fields": ["id", "name", "category", "dims_m", "dims_studs", "visual", "materials", "modular_connections", "origin",
               "construction", "textures", "lod", "collision", "interactive", "animation", "reusability", "priority",
               "procedural", "kit_family", "blackline_reuse", "tri_budget_lod0"],
    "priority_scale": "1 = needed for the validation district / Milestone D; 2 = district production; 3 = later",
    "expansion": "Add rows; ids are permanent. Kit modules are generated from KITS x MODULES in "
                 "tools/bootstrap_registries.py; add a kit family there or append JSON rows directly.",
    "counts_by_category": cats, "total": len(assets), "assets": assets}

# =====================================================================  INTERACTIONS
ix_ids = set()
for t in ic["templates"]:
    ix_ids.update(t["interactions"])
for a in assets:
    if a["interactive"]:
        ix_ids.add(a["interactive"])
ix_ids.update(["IX_BASCULE_BRIDGE", "IX_SPILLWAY_GATES", "IX_CANAL_LOCK", "IX_SWIM", "IX_DIVE", "IX_WADE",
               "IX_FUNICULAR", "IX_TRAFFIC_LIGHTS", "IX_HIDDEN_ROOM", "IX_MOVING_PLATFORM", "IX_SKYBRIDGE_DOORS"])

IX_SPEC = {  # prefix/keyword -> (category, moving parts, pivot, animation, server/client, blackline reuse, sound)
    "DOOR": ("door", "leaf", "hinge line (BLACKLINE door_wood)", "TweenService hinge 0->95 deg, 0.45 s", "server state, client tween",
             "InteractionService + EnvKit kind=door (as-is)", "door_open/close"),
    "WINDOW": ("window", "sash", "hinge line", "tween 0->80 deg", "server state", "EnvKit window kit", "window_creak"),
    "GLASS": ("destruction", "pane states", "pane centre", "state swap intact/cracked/broken + shard VFX", "server-owned durability",
              "DestructionService states (as-is)", "glass_break"),
    "GARAGE": ("door", "panels on rail", "top rail", "prismatic + rotation along rail curve (pre-baked path)", "server", "RollingDoor service", "garage_motor"),
    "ROLLER": ("door", "curtain", "drum axis", "scale/translate curtain, drum rotate", "server", "RollingDoor service (as-is)", "roller_motor"),
    "SHUTTER": ("door", "grille", "drum axis", "roll-up", "server", "RollingDoor service", "shutter_rattle"),
    "ELEVATOR": ("transport", "car + landing doors", "car floor centre", "PrismaticConstraint or CFrame tween between floor stops; doors slide", "server-authoritative position, client-smoothed",
                 "new (TITAN ElevatorService)", "elevator_hum/ding"),
    "ESCALATOR": ("transport", "steps texture", "n/a", "Texture OffsetStudsV scroll + AssemblyLinearVelocity on step parts", "client visual, static velocity", "new", "escalator_loop"),
    "LIGHT": ("lighting", "light objects", "n/a", "toggle Light.Enabled + emissive material swap", "server state per circuit", "Electrical service (as-is)", "switch_click"),
    "BREAKER": ("lighting", "breaker levers", "lever hinge", "lever tween; drives a circuit id", "server", "Electrical service fuse_box (as-is)", "breaker_clunk"),
    "TERMINAL": ("ui", "screen", "n/a", "SurfaceGui pages (fictional OS)", "server validates actions", "new (TerminalService)", "keyboard"),
    "DRAWER": ("container", "drawer", "slide axis", "prismatic 0->0.45 m", "client-only cosmetic", "new (light)", "drawer"),
    "LOCKER": ("container", "door", "hinge", "hinge 0->110", "client cosmetic", "new (light)", "locker"),
    "FRIDGE": ("container", "door", "hinge", "hinge + interior light", "client cosmetic", "new (light)", "fridge"),
    "CRATE": ("container", "lid", "hinge", "hinge 0->110", "server if loot, else client", "EnvKit crate_wood", "crate"),
    "CONTAINER": ("container", "two doors", "hinge lines", "twin hinge 0->250", "server", "new", "container_doors"),
    "VENDING": ("prop", "dispenser", "n/a", "button + item drop", "server", "new", "vending"),
    "PHYSICS": ("physics", "whole prop", "centre of mass", "unanchored, network-owned by nearest player, sleeps", "server owner -> client", "EnvKit props budget (adapt per district)", "impact"),
    "LADDER": ("traversal", "none", "ladder base", "climb state (TrussPart or custom climb)", "client movement, server validates", "new (traversal)", "ladder_step"),
    "HATCH": ("traversal", "hatch lid", "hinge", "hinge + ladder", "server", "new", "hatch"),
    "ROOF": ("traversal", "hatch lid", "hinge", "hinge + ladder", "server", "new", "hatch"),
    "VEHICLE": ("vehicle", "wheels, doors, steering", "vehicle root at chassis centre", "constraints (CylindricalConstraint wheels)", "driver network owner + server speed checks", "gem_1.0/car CarBuilder (adapt)", "engine"),
    "BOAT": ("vehicle", "hull", "hull centre", "buoyancy (VectorForce/AlignOrientation)", "driver network owner", "new", "outboard"),
    "TRAIN": ("transport", "train set", "bogie centres", "server-driven path follow (CFrame along spline), players ride via platform-standing", "server", "new (TrainService)", "train"),
    "CABLE": ("transport", "cabins", "grip point", "server path follow on catenary curve", "server", "new", "cable_whir"),
    "FUNICULAR": ("transport", "2 cars", "car floor", "counterweighted path follow", "server", "new", "funicular"),
    "CRANE": ("machinery", "slew/trolley/hook", "slew axis", "HingeConstraint servo + Prismatic trolley; cab controls", "server (one operator)", "new", "crane"),
    "OVERHEAD": ("machinery", "bridge + trolley", "rail line", "prismatic x/y", "server", "new", "crane"),
    "CONVEYOR": ("machinery", "belt", "n/a", "texture scroll + AssemblyLinearVelocity", "server toggle", "new", "conveyor"),
    "MACHINE": ("machinery", "panel", "n/a", "start/stop machinery loop", "server", "new", "machine"),
    "BIG": ("machinery", "lever", "hinge", "lever throws a district power state", "server", "Electrical (adapt)", "big_switch"),
    "HANGAR": ("door", "leaves", "rail", "staggered prismatic", "server", "RollingDoor (adapt)", "hangar_doors"),
    "BARN": ("door", "leaf", "rail", "prismatic", "server", "new", "barn_door"),
    "BASCULE": ("machinery", "deck leaf", "trunnion", "hinge 0->70 deg with warning", "server, occupancy-checked (like CROSSWIRE bridge)", "CROSSWIRE SwitchSystem bridge logic (adapt)", "bridge_klaxon"),
    "SPILLWAY": ("water", "gates", "gate hinge", "tween gates + toggle spill VFX", "server", "new", "water_roar"),
    "CANAL": ("water", "lock gates + water level", "gate hinges", "tween gates, tween water plane Y", "server", "new", "sluice"),
    "SWIM": ("traversal", "none", "n/a", "Humanoid swimming in Terrain water; custom for mesh water", "client movement", "engine (Terrain water)", "splash"),
    "DIVE": ("traversal", "none", "n/a", "underwater state: breath meter UI, fog colour", "client + server breath validation", "new", "underwater"),
    "WADE": ("traversal", "none", "n/a", "speed multiplier in flood zone volumes", "server attribute on zone", "new", "wade"),
    "TRAFFIC": ("prop", "aspects", "n/a", "client-side cycle synced to server clock", "client", "new", "none"),
    "HIDDEN": ("exploration", "false wall / bookcase", "hinge", "hinge open after discovering a clue", "server", "new", "secret"),
    "MOVING": ("transport", "platform", "platform centre", "PrismaticConstraint path", "server", "CROSSWIRE platforms (adapt)", "platform"),
    "SKYBRIDGE": ("door", "doors", "n/a", "slide doors", "server", "new", "door"),
    "TURNSTILE": ("door", "arms", "axis", "rotate on pass", "client cosmetic", "new", "turnstile"),
    "REGISTER": ("prop", "drawer", "slide", "prismatic", "client cosmetic", "new", "register"),
    "BLINDS": ("prop", "slats", "top rail", "scale", "client cosmetic", "new", "blinds"),
    "BARRIER": ("door", "arm", "pivot", "hinge 0->85", "server", "new", "barrier_arm"),
    "HYDRANT": ("water", "spray", "n/a", "particle spray when shot (cosmetic)", "client", "new", "spray"),
}


def ix_spec(iid):
    key = iid[3:]
    for k, v in IX_SPEC.items():
        if key.startswith(k) or k in key:
            return v
    return ("prop", "varies", "object origin", "TweenService", "client cosmetic unless gameplay-relevant", "new", "generic")


interactions = []
for iid in sorted(ix_ids):
    cat, moving, pivot, anim, auth, reuse, snd = ix_spec(iid)
    interactions.append({
        "id": iid, "category": cat, "moving_components": moving, "pivot": pivot, "animation": anim,
        "authority": auth, "blackline_reuse": reuse, "sound": snd,
        "metadata_attributes": {"TitanInteract": iid, "TitanId": "<entity id>", "TitanState": "int",
                                "TitanCircuit": "for lights/breakers", "TitanFloorStops": "for elevators (list)"},
        "blender_prep": "Separate moving parts as their own objects, pivots placed as listed, named <Asset>_<Part>; "
                        "empties S_<Socket> for prompts and hinges; custom properties titan_interact/titan_pivot.",
        "collision": "Moving parts: proxy Box parts welded to the moving assembly; CanQuery on only if bullet-blocking",
        "performance": "Atomic model; client tweens only within 150 studs; no per-frame server loops",
        "validation": ["pivot within 0.01 m of documented position", "open/closed states do not intersect walls",
                       "ProximityPrompt within 6 studs reach", "works after stream-out/in (state from attribute)"],
        "no_traps": True})
interaction_registry = {
    "rules": {"input": "ProximityPrompt (server-created, BLACKLINE pattern) or touch button on mobile",
              "state": "server-owned attributes on the Atomic model; clients render from attributes so state survives streaming",
              "rate_limits": "per-player cooldown 0.25 s; per-object cooldown per spec",
              "forbidden": "no traps, no automated enemies, no hazards that damage players by themselves"},
    "interactions": interactions, "total": len(interactions)}

# =====================================================================  ANIMATION
animation_registry = {"animations": [
    {"id": "AN_DOOR_HINGE", "objects": ["doors", "lockers", "fridges", "crates"], "method": "TweenService on pivot CFrame",
     "loop": False, "authority": "client renders server state", "blender": "no keyframes; pivots only"},
    {"id": "AN_SLIDE", "objects": ["sliding doors", "drawers", "elevator doors", "barn doors"], "method": "TweenService translate", "loop": False},
    {"id": "AN_ELEVATOR_TRAVEL", "objects": ["elevator cars"], "method": "server CFrame steps at 10 Hz + client interpolation; riders welded via platform velocity",
     "loop": False, "notes": "Avoid physics-driven cars (jitter); move with AlignPosition or CFrame + AssemblyLinearVelocity"},
    {"id": "AN_ESCALATOR_STEPS", "objects": ["escalators"], "method": "Texture.OffsetStudsV scroll", "loop": True, "authority": "client"},
    {"id": "AN_CONVEYOR", "objects": ["conveyors"], "method": "texture scroll + AssemblyLinearVelocity", "loop": True},
    {"id": "AN_TRAIN_RUN", "objects": ["metro", "mainline", "freight"], "method": "server spline follow (CFrame) at 10 Hz, client smoothing; doors tween at stations",
     "loop": True, "schedule": "headway 120 s metro, 300 s mainline"},
    {"id": "AN_CABLE_CAR", "objects": ["CC_HALDEN_SKYLINE", "FN_HEIGHTS"], "method": "server path follow", "loop": True, "cycle_s": 300},
    {"id": "AN_FERRIS_WHEEL", "objects": ["LM_FERRIS_WHEEL"], "method": "client rotation (abandoned: stopped; storm wind sway only)", "loop": True},
    {"id": "AN_CRANES", "objects": ["gantry", "STS", "tower cranes"], "method": "HingeConstraint servo / prismatic; idle loops client-side", "loop": True},
    {"id": "AN_WIND_TURBINES", "objects": ["Ashfall wind pumps"], "method": "client rotate", "loop": True},
    {"id": "AN_FLAGS_CLOTH", "objects": ["flags", "shade cloth", "laundry"], "method": "skinned mesh with Bones + AnimationController, or texture flutter", "loop": True,
     "blender": "armature with 4-6 bones, exported in the GLB; keep under 8 bones"},
    {"id": "AN_VEGETATION_SWAY", "objects": ["trees", "bushes", "crops"], "method": "Roblox wind (GlobalWind) for terrain grass; trees: subtle client CFrame sway within 120 studs only", "loop": True},
    {"id": "AN_WATER_FLOW", "objects": ["rivers", "spillway", "falls"], "method": "terrain water + GlobalWind, or scrolling texture planes; falls = beams + particles", "loop": True},
    {"id": "AN_SHIP_BOB", "objects": ["docked ships", "boats"], "method": "client sine bob (static collision stays anchored)", "loop": True},
    {"id": "AN_TRAFFIC_SIGNALS", "objects": ["traffic signals"], "method": "client cycle from synced clock", "loop": True},
    {"id": "AN_MACHINERY_IDLE", "objects": ["presses", "pumps"], "method": "client loops within 150 studs", "loop": True},
    {"id": "AN_DESTRUCTION_STATES", "objects": ["breakable glass", "doors", "walls (designated)"], "method": "state swap (pre-built meshes) + debris VFX; never replicated physics debris",
     "authority": "server durability, BLACKLINE DestructionService", "loop": False}],
    "rules": {"server_tick_hz": 10, "client_anim_radius_studs": 150, "export": "Bone animations exported in GLB; "
              "everything else animated in Luau from pivots (Blender supplies pivots, not keyframes)"}}

# =====================================================================  VEGETATION
vegetation_config = {
    "biomes": {
        "urban": {"species": ["AS_TREE_BROADLEAF_S", "AS_BUSH_M", "AS_HEDGE_4M"], "trees_per_ha": 18, "rule": "street trees every 12-16 m on ART/COL sidewalks; parks 60/ha"},
        "suburban": {"species": ["AS_TREE_BROADLEAF_L", "AS_TREE_BROADLEAF_S", "AS_HEDGE_4M", "AS_BUSH_M"], "trees_per_ha": 35},
        "forest": {"species": ["AS_TREE_CONIFER_L", "AS_TREE_CONIFER_M", "AS_TREE_BROADLEAF_L", "AS_BUSH_M", "AS_ROCK_BOULDER_S"], "trees_per_ha": 220,
                   "rule": "Poisson-disk, min spacing 5 m; clearings 15 % by seeded noise; trails keep 3 m clear"},
        "alpine": {"species": ["AS_TREE_CONIFER_M", "AS_TREE_ALPINE_DEAD", "AS_ROCK_BOULDER_L"], "trees_per_ha": 60, "treeline_m": 760},
        "farmland": {"species": ["AS_CROP_PATCH_10M", "AS_TREE_BROADLEAF_L", "AS_HEDGE_4M"], "trees_per_ha": 4, "rule": "windbreak rows along field edges"},
        "desert": {"species": ["AS_BUSH_M", "AS_ROCK_BOULDER_S", "AS_ROCK_BOULDER_L"], "trees_per_ha": 1},
        "coastal": {"species": ["AS_TREE_PALM", "AS_BUSH_M"], "trees_per_ha": 10},
        "industrial": {"species": ["AS_BUSH_M"], "trees_per_ha": 2}},
    "instance_budgets_per_125m_cell": {"low": 120, "mid": 260, "high": 420,
                                       "note": "Counts of tree MeshParts (each <= 5k tris LOD0); forests rely on far cards + Atmosphere"},
    "roblox": {"grass": "Terrain decoration grass (Workspace.Terrain.Decoration) only on terrain cells; urban parks use mesh grass cards",
               "collision": "trunks: CanCollide Box proxy; foliage CanCollide/CanQuery off (bullets pass)",
               "lod": "RenderFidelity Automatic; SLIM not used on vegetation (instancing instead)"},
    "exclusion": ["road ROW + 1 m", "building footprints + 2 m", "rail corridor", "metro portals", "spawn areas", "interaction prompts"],
    "seed_rule": "sub_seed('vegetation', chunk_id)"}

# =====================================================================  LOD / BUDGETS
lod_config = {
    "source": "01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md s.10 (RBX-011, RBX-014, RBX-015, RBX-020, RBX-057)",
    "streaming": {"StreamingEnabled": True, "ModelStreamingBehavior": "Improved", "StreamOutBehavior": "Opportunistic",
                  "StreamingIntegrityMode": "PauseOutsideLoadedArea", "PredictiveStreamingMode": "Enabled",
                  "StreamingMinRadius_studs": 128, "StreamingMinRadius_vehicle_studs": 192, "StreamingTargetRadius_studs": 1024,
                  "status": "research recommendation; confirm in VD-01 tests T04/T06"},
    "device_tiers": {
        "low": {"devices": "mobile < 3.5 GB RAM", "draw_distance_studs": "200-500", "design": "no gameplay-critical sightline beyond 200 studs; silhouettes via SLIM + Atmosphere"},
        "mid": {"devices": "mobile >= 3.5 GB, low PCs", "draw_distance_studs": 1024, "design": "engagements up to 800 studs"},
        "high": {"devices": "PC / console", "draw_distance_studs": "1024 + SLIM horizon (~10x target)", "design": "vistas, landmarks across the map"}},
    "mesh_lods": {"LOD0": "authored, used < 250 studs (RenderFidelity bands)", "LOD1": "~40-50 % tris, separate MeshPart swapped by "
                  "client LOD script only for hero assets; otherwise rely on RenderFidelity Automatic", "LOD2": "~10-15 %, or SLIM composite",
                  "far": "SLIM on static Models (published place + Team Create required to test)",
                  "naming": "<Object>_LOD0/_LOD1/_LOD2, <Object>_COL for collision proxy"},
    "per_mesh": {"max_tris": 20000, "kit_piece_target_tris": 10000, "hero_building_tris": 60000, "hero_building_meshes": 8,
                 "standard_building_tris": 25000, "prop_tris": 2000, "texture_sets_hero": 4, "texture_sets_standard": 2},
    "budget_tiers": {  # per 125 m cell (446 studs) full-detail authoring budget
        "T5_core": {"tris": 140000, "draw_items": 120, "baseparts": 1500, "lights_shadowed": 4, "lights_total": 60, "unanchored_props": 20},
        "T4_urban": {"tris": 110000, "draw_items": 100, "baseparts": 1200, "lights_shadowed": 4, "lights_total": 45, "unanchored_props": 20},
        "T3_industrial": {"tris": 90000, "draw_items": 80, "baseparts": 1000, "lights_shadowed": 3, "lights_total": 30, "unanchored_props": 15},
        "T2_suburban": {"tris": 70000, "draw_items": 70, "baseparts": 800, "lights_shadowed": 2, "lights_total": 25, "unanchored_props": 15},
        "T1_rural": {"tris": 40000, "draw_items": 40, "baseparts": 400, "lights_shadowed": 2, "lights_total": 10, "unanchored_props": 8},
        "T0_wild": {"tris": 25000, "draw_items": 25, "baseparts": 250, "lights_shadowed": 1, "lights_total": 4, "unanchored_props": 4}},
    "client_limits": {"draw_calls_on_screen": 1000, "tris_on_screen": 1000000, "baseparts_in_dense_area": 40000,
                      "instances_in_dense_area": 90000, "frame_ms_target_mobile_p50": 33.3, "frame_ms_target_pc": 16.7},
    "server_limits": {"workspace_instances_launch": 600000, "memory_formula": "6.25 GiB + 100 MiB x players; keep < 50 %"},
    "textures": {"default_px": 512, "large_surface_px": 1024, "small_prop_px": 256, "max_px": 1024, "no_4k": True},
    "place_file_mb_target": 70}

collision_config = {
    "source": "research s.10.5 + BLACKLINE 'visual never collides, collision boxes are the truth' (AGENTS.md)",
    "visual_meshes": {"CanCollide": False, "CanTouch": False, "CollisionFidelity": "Box",
                      "CanQuery": "true only for bullet-blocking cover (walls, vehicles, thick props); false for foliage, trim, clutter, glass shards"},
    "proxies": {"walls_floors_crates": "Box Parts (anchored)", "rocks_convex": "Hull", "organic_walkable": "Default (sparingly)",
                "PreciseConvexDecomposition": "banned except 1 hero mesh per district with sign-off",
                "cliffs_over_200_studs": "split into Hull pieces", "stairs": "invisible ramp wedge for movement + visual steps",
                "naming": "<Object>_COL (Blender) -> Part 'Collision' children in Roblox; CanQuery per bullet rule"},
    "collision_groups": {"World": "static world", "Players": "R15 characters", "Vehicles": "vehicle hulls",
                         "PhysicsProps": "unanchored props", "Debris": "client debris (no collide with Players)",
                         "Water": "custom water volumes (no collide)", "Triggers": "zone volumes (CanCollide off, CanTouch on)"},
    "physics": {"anchor_static": True, "awake_props_per_district_max": 50, "vehicle_parts_max": 60, "vehicle_constraints_max": 15,
                "ground_vehicle_speed_cap_studs_s": 150, "air_vehicle_speed_cap_studs_s": 250},
    "validation": ["no door opening narrower than 1.0 m clear after proxies", "player capsule (2 x 5.2 studs) passes every doorway and stair",
                   "no proxy floating > 0.05 m above visual floor", "every walkable surface has a proxy", "no CanCollide visual meshes"]}

# =====================================================================  DEPENDENCIES
development_dependencies = {
    "tools": [
        {"name": "Blender", "version": "5.2 (installed: C:/Program Files/Blender Foundation/Blender 5.2/blender.exe)", "use": "all 3D construction, headless scripts"},
        {"name": "Blender bundled Python", "version": "ships with Blender 5.2", "use": "bpy/bmesh scripts; titan_lib is stdlib-only"},
        {"name": "Python (host)", "version": "3.14 via the py launcher (no numpy/matplotlib installed)", "use": "05_WORLD_DATA/tools/*.py"},
        {"name": "Node.js", "version": "26.1", "use": "BLACKLINE tools/studio/*.mjs (sync, MCP, kit proxies, glb-bounds)"},
        {"name": "Roblox Studio + Studio MCP", "version": "current", "use": "import, tests (main session only)"},
        {"name": "Microsoft Edge (headless)", "version": "system", "use": "SVG -> PNG map renders (optional)"},
        {"name": "Higgsfield MCP", "version": "connected", "use": "concept images (budget < 50 credits total)"}],
    "phases": [
        {"phase": 1, "name": "Project initialization and file structure", "depends": [], "milestone": "A"},
        {"phase": 2, "name": "Terrain, mountains, rivers, coastlines, water", "depends": [1], "milestone": "B"},
        {"phase": 3, "name": "World boundaries, districts, geographic layout", "depends": [1], "milestone": "B"},
        {"phase": 4, "name": "Roads, highways, bridges, transport", "depends": [2, 3], "milestone": "B"},
        {"phase": 5, "name": "Large-scale architectural blockout", "depends": [3, 4], "milestone": "F"},
        {"phase": 6, "name": "Playable prototype district (VD-01 then Milestone D)", "depends": [2, 4, 7, 8], "milestone": "C/D"},
        {"phase": 7, "name": "Modular building generation", "depends": [1], "milestone": "C/E"},
        {"phase": 8, "name": "Interior construction", "depends": [7], "milestone": "C/E"},
        {"phase": 9, "name": "Underground environments", "depends": [4, 7], "milestone": "G"},
        {"phase": 10, "name": "Vehicles, transport assets, props", "depends": [1], "milestone": "E"},
        {"phase": 11, "name": "Materials, textures, environmental detail", "depends": [7], "milestone": "E"},
        {"phase": 12, "name": "Vegetation and natural environments", "depends": [2], "milestone": "E/G"},
        {"phase": 13, "name": "Animation and interactive-object preparation", "depends": [7, 10], "milestone": "E"},
        {"phase": 14, "name": "Lighting, atmosphere, presentation", "depends": [6], "milestone": "H"},
        {"phase": 15, "name": "Optimization, collision, LOD", "depends": [7, 12], "milestone": "C onwards"},
        {"phase": 16, "name": "Roblox export and functionality integration", "depends": [15], "milestone": "C/H"},
        {"phase": 17, "name": "Validation, testing, final assembly", "depends": [16], "milestone": "I"}],
    "scripts": [
        {"file": "00_initialize_project.py", "phase": 1}, {"file": "01_validate_environment.py", "phase": 1},
        {"file": "02_generate_terrain.py", "phase": 2}, {"file": "03_generate_water.py", "phase": 2},
        {"file": "04_generate_districts.py", "phase": 3}, {"file": "05_generate_roads.py", "phase": 4},
        {"file": "06_generate_bridges.py", "phase": 4}, {"file": "07_generate_buildings.py", "phase": 7},
        {"file": "08_generate_interiors.py", "phase": 8}, {"file": "09_generate_underground.py", "phase": 9},
        {"file": "10_generate_vegetation.py", "phase": 12}, {"file": "11_generate_props.py", "phase": 10},
        {"file": "12_generate_vehicles.py", "phase": 10}, {"file": "13_generate_materials.py", "phase": 11},
        {"file": "14_prepare_interactions.py", "phase": 13}, {"file": "15_prepare_animations.py", "phase": 13},
        {"file": "16_generate_collision.py", "phase": 15}, {"file": "17_generate_lods.py", "phase": 15},
        {"file": "18_setup_lighting.py", "phase": 14}, {"file": "19_validate_world.py", "phase": 17},
        {"file": "20_render_previews.py", "phase": 17}, {"file": "21_export_world.py", "phase": 16}],
    "milestones": {"A": "Research foundation", "B": "World blueprint", "C": "Technical prototype (VD-01)",
                   "D": "Complete prototype district", "E": "Modular production library", "F": "Full-world blockout",
                   "G": "Progressive district completion", "H": "Roblox integration", "I": "Optimization and polish"}}

if __name__ == "__main__":
    for name, obj in [("material_registry.json", material_registry), ("asset_registry.json", asset_registry),
                      ("interaction_registry.json", interaction_registry), ("animation_registry.json", animation_registry),
                      ("vegetation_config.json", vegetation_config), ("lod_config.json", lod_config),
                      ("collision_config.json", collision_config), ("development_dependencies.json", development_dependencies)]:
        w(name, obj)
    print("assets:", len(assets), cats)
    print("interactions:", len(interactions), "materials:", len(mats), "unresolved:", missing)
