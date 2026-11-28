"""gem 1.0 shared Blender pipeline: modular kit geometry, procedural textures, materials, export and QC renders.

Imported by the per-map build scripts (gem_1.0/<map>/scripts/build_<map>.py), which put gem_1.0/common on sys.path.
Every map uses the same conventions:
  * 1 Blender unit = 1 Roblox stud, +Z up, module origin = bottom-center (min Z = 0), front = -Y.
  * One mesh object per material: "<Module>_<Material>", plus "<Module>_Collision" (simplified, invisible).
  * Materials are "M_<Name>"; their tileable textures live in <map>/textures as T_<Name>_{Color,Normal,ORM}.png.
"""
