# Creator slash VFX textures (`slash`): asset tracker

Lane: destruction / VFX · Generator: `blackline/blender/vfx/slash_vfx.py` (procedural numpy, no external images, seed 7331)

| # | Step | Status | Notes / evidence |
|---|---|---|---|
| 1 | Brief analysed (palette, sizes, uses) | ☑ | Slash crimson (220,20,50) with white-hot core; cut glow (255,190,120); dark crack decals; dust/ash/spark/ember/lava particles. No glyphs, letters or symbols. |
| 2 | Crack decals `crack_01..04` (512 RGBA) | ☑ | Straight cut line along U plus angular random-walk fracture branches, near-black cores, soft dusty alpha halo. 01 balanced, 02 long/sparse, 03 one-sided (cut line 61 px above centre), 04 short cut with fans at both ends. |
| 3 | Hot cracks `crack_hot_01..02` (512 RGBA) | ☑ | Same geometry as `crack_01` / `crack_02`, so the game can cross-fade hot to cold. White-hot at the cut line, cooling along each branch to dark char at the tips, plus an orange glow halo. |
| 4 | `cut_glow` (256), `slash_trail` (1024x128) | ☑ | Cut glow: hot line along U fading to every edge. Trail: white core, crimson falloff, tapered ends, widest at U = 0.33, faint speed lines. |
| 5 | Particles: `dust_puff`, `ash_puff` (256), `spark`, `ember` (64), `lava_blob` (128) | ☑ | Puffs are soft blob clusters with a fake top-left key light. Lava blob has darker Voronoi crust spots and an outer glow. |
| 6 | Alpha hygiene | ☑ | Straight alpha. RGB is defined under transparent pixels so filtering leaves no dark fringes. The script checks that every border pixel has alpha <= 0.02. |
| 7 | PNG round-trip check | ☑ | The script reads every PNG back from disk and checks its size, 4 channels and values (max error 1.5/255), and that alpha is present. A failure exits non-zero. |
| 8 | Contact sheet `renders/vfx_sheet.png` | ☑ | Built with numpy from the PNGs read back from disk, on checkers: light for dark textures, dark for glowing ones. Reviewed by eye. |
| 9 | Determinism | ☑ | Two runs with the same seed gave byte-identical PNGs (md5 compared). |
| 10 | Roblox upload / import (Decal, Beam, Trail, ParticleEmitter) | ☐ | Main session. Suggested LightEmission values are in `vfx.json`. |
| 11 | Wiring into the creator slash effect | ☐ | Main session. |
| 12 | In-game check on PC and phone | ☐ | Main session. |
