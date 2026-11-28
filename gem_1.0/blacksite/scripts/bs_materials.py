"""Blacksite material table - the single source of truth for material names, texel scale and Roblox mapping.

One Blender material "M_<Name>" per entry; every kit mesh object uses exactly one ("<Module>_<Name>"), which becomes
one Roblox MeshPart with one SurfaceAppearance (textured) or a plain Color/Material (constant entries).
tile = studs covered by one texture repeat (must equal the recipe's `studs` in bs_textures.py).
roblox = Material the Studio setup script applies (textured parts keep the SurfaceAppearance on top of it, which
mostly matters for footstep sounds and for the fallback look on low-end devices).
"""

MATERIALS = {
    # Architecture
    "ConcreteWall":   dict(tex="ConcreteWall",   tile=8,  roblox="Concrete",  rgb=(140, 138, 132)),
    "ConcreteGround": dict(tex="ConcreteGround", tile=16, roblox="Concrete",  rgb=(110, 107, 102)),
    "ConcreteFloor":  dict(tex="ConcreteFloor",  tile=16, roblox="Concrete",  rgb=(97, 94, 89)),
    "Asphalt":        dict(tex="Asphalt",        tile=16, roblox="Asphalt",   rgb=(52, 52, 54)),
    "OliveMetal":     dict(tex="OliveMetal",     tile=8,  roblox="Metal",     rgb=(79, 83, 65)),
    "OliveCladding":  dict(tex="OliveCladding",  tile=8,  roblox="CorrodedMetal", rgb=(82, 87, 68)),
    "RoofSheet":      dict(tex="RoofSheet",      tile=8,  roblox="CorrodedMetal", rgb=(102, 110, 92)),
    "RoofBlue":       dict(tex="RoofBlue",       tile=8,  roblox="CorrodedMetal", rgb=(87, 102, 117)),
    "Shutter":        dict(tex="Shutter",        tile=8,  roblox="Metal",     rgb=(110, 113, 115)),
    "Gravel":         dict(tex="Gravel",         tile=16, roblox="Ground",    rgb=(51, 48, 45)),
    "RoofMembrane":   dict(tex="RoofMembrane",   tile=16, roblox="Slate",     rgb=(64, 64, 64)),
    "Plaster":        dict(tex="Plaster",        tile=8,  roblox="SmoothPlastic", rgb=(178, 178, 164)),
    # Props / dressing
    "ContainerOrange": dict(tex="ContainerOrange", tile=8, roblox="CorrodedMetal", rgb=(138, 69, 38)),
    "ContainerGreen":  dict(tex="ContainerGreen",  tile=8, roblox="CorrodedMetal", rgb=(64, 79, 66)),
    "ContainerBlue":   dict(tex="ContainerBlue",   tile=8, roblox="CorrodedMetal", rgb=(54, 74, 94)),
    "ContainerGrey":   dict(tex="ContainerGrey",   tile=8, roblox="CorrodedMetal", rgb=(122, 124, 120)),
    "Wood":           dict(tex="Wood",           tile=4,  roblox="Wood",      rgb=(148, 112, 72)),
    "DarkMetal":      dict(tex="DarkMetal",      tile=4,  roblox="Metal",     rgb=(52, 54, 56)),
    "Galvanized":     dict(tex="Galvanized",     tile=4,  roblox="Metal",     rgb=(142, 145, 148)),
    "Hazard":         dict(tex="Hazard",         tile=4,  roblox="SmoothPlastic", rgb=(216, 158, 20)),
    "BarrierStripe":  dict(tex="BarrierStripe",  tile=4,  roblox="SmoothPlastic", rgb=(204, 76, 20)),
    "ChainLink":      dict(tex="ChainLink",      tile=2,  roblox="DiamondPlate", rgb=(140, 142, 145), alpha_tex=True),
    "Rubber":         dict(tex="Rubber",         tile=2,  roblox="Rubber",    rgb=(24, 24, 24)),
    "Signs":          dict(tex="Signs",          tile=1,  roblox="SmoothPlastic", rgb=(220, 220, 220), uv="explicit"),
    # Constant (untextured) materials
    "Glass":     dict(rgb=(38, 50, 56),    rough=0.08, metal=0.2, alpha=0.75, roblox="Glass"),
    "LampWarm":  dict(rgb=(255, 214, 150), rough=0.4, emission=8.0, roblox="Neon"),
    "LampCool":  dict(rgb=(214, 236, 255), rough=0.4, emission=8.0, roblox="Neon"),
    "PaintWhite": dict(rgb=(214, 212, 200), rough=0.6, roblox="SmoothPlastic"),
    "PaintYellow": dict(rgb=(210, 168, 40), rough=0.6, roblox="SmoothPlastic"),
    "Fabric":    dict(rgb=(52, 58, 66),    rough=0.95, roblox="Fabric"),
    "Debris":    dict(rgb=(78, 74, 68),    rough=0.95, roblox="Slate"),
    # paints are deliberately dusty / desaturated (abandoned site, not toy colours)
    "RedPaint":  dict(rgb=(118, 42, 34),   rough=0.6, roblox="SmoothPlastic"),
    "BluePaint": dict(rgb=(56, 76, 102),   rough=0.55, roblox="SmoothPlastic"),
    "OrangePaint": dict(rgb=(158, 82, 42), rough=0.6, roblox="SmoothPlastic"),
    "Cardboard": dict(rgb=(150, 112, 72),  rough=0.9, roblox="Cardboard"),
    "Fiberglass": dict(rgb=(170, 178, 156), rough=0.6, roblox="SmoothPlastic"),
    "Water":     dict(rgb=(60, 66, 72),    rough=0.04, alpha=0.4, roblox="Glass"),
    "Figure":    dict(rgb=(245, 205, 48),  rough=0.6, roblox="SmoothPlastic"),   # render-only scale figure
    "FigureTorso": dict(rgb=(13, 105, 172), rough=0.6, roblox="SmoothPlastic"),
    "FigureLegs":  dict(rgb=(75, 151, 75), rough=0.6, roblox="SmoothPlastic"),
}
