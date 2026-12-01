# PROJECT TITAN: ZERO FRONTIER

An original 8 x 8 km open-world region planned as a long-term expansion of the Roblox FPS **BLACKLINE**.
Roblox Studio is the runtime; Blender is the 3D construction tool. This folder (`rob_stud/titan/`) is the Titan lane:
research, specs, world data, maps, images and construction handoffs. No full-scale construction yet: the next step is
one 400 x 400 m validation district (VD-01).

**Start here (any new Claude or Gemini session):**
1. `00_MASTER_INDEX/PROJECT_STATE.md` — what exists, what is tested, what is not.
2. `00_MASTER_INDEX/DECISIONS.md` — units, axes, grids, seed, every locked choice and why.
3. `00_MASTER_INDEX/NEXT_ACTIONS.md` and `KNOWN_ISSUES.md`.
4. `00_MASTER_INDEX/MASTER_INDEX.md` — where every kind of file lives.
5. To build: `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md` + a milestone prompt.

**Key facts:** metres, +X east, +Y north, +Z up, origin = map centre at sea level; Roblox studs = metres x 3.57
(X = x*3.57, Y = z*3.57, Z = -y*3.57). Map grid A-H / 1-8 (1 km), build chunks `CH_Ccc_Rrr` (500 m). Seed 20261201.
The JSON in `05_WORLD_DATA/` is the source of truth; images follow it.

**Lane rules (see `rob_stud/AGENTS.md`):** this lane writes only inside `titan/`; never `src/`, Roblox Studio or git.
The main BLACKLINE session commits and runs Studio.

**Images:** Higgsfield, hard cap 50 credits for the set; spent 32.50 (see `06_VISUAL_REFERENCES/IMAGE_MANIFEST.json`).

**Git (main session commits; `0c708d7` was the first):** large AI PNGs are gitignored and stay on disk; for each new
large PNG also write a 2048 px JPG copy into a `_git/` subfolder next to it; small PNGs that must be tracked need a
`!path` line in `.gitignore`. Tell the main session when a batch is ready to commit.

**Regenerate derived files:** `py 05_WORLD_DATA/tools/derive_world.py` (~2 min), `py 05_WORLD_DATA/tools/draw_maps.py`,
`py 05_WORLD_DATA/tools/label_satellite.py`, `py 05_WORLD_DATA/tools/gen_docs.py` (run from `05_WORLD_DATA/tools`).
