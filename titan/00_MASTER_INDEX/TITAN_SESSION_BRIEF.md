# PROJECT TITAN: ZERO FRONTIER: brief for the Titan session (from the main BLACKLINE session, 2026-12-01)

Read this first, then `OWNER_DIRECTIVES.md` (the owner's own words: four long directives) and the three
reference sheets in `../06_VISUAL_REFERENCES/owner_examples/`.

## What this is
An 8 x 8 km open-world FPS region for the existing Roblox game BLACKLINE. It is a long-term expansion target,
not something to build at full scale now. Your job in this session: real research, technical specifications,
the locked world data, the visual master plan (images), and the construction handoff files. NO full-scale
map construction yet (owner's rule). A small validation district comes only after the specs exist.

## Non-negotiable platform rules (owner)
- Final target: **Roblox Studio**. Blender is the main 3D construction tool. The directives mention Unreal,
  Unity, Godot and Gemini; study those for ideas but adapt everything to what Roblox can actually do.
  Prioritise: Roblox-compatible geometry, stylized realism, StreamingEnabled, Luau, MeshParts, modular kits,
  R15 proportions, mobile compatibility, multiplayer networking, efficient collision.
- Research the existing BLACKLINE project before deciding architecture. Preserve compatible systems; do
  not rebuild finished work. Key files: `CLAUDE.md`, `AGENTS.md`, `DEVELOPMENT.md`, `docs/blackline/*.md`
  (ASSET_CONTRACT, EQUIPMENT_SPEC, ITEM_BUILD_GUIDE, HEALTH_PROGRESSION_SPEC, FLOW_SPEC),
  `src/shared/Environment/` (destructible kit system, MapPlacer, map placements),
  `blackline/blender/**` (the Blender generators other lanes use), `gem_1.0/` (how the four existing
  arenas were made: Blender to GLB to Studio), `tools/studio/sync.mjs`, `src/shared/Config.luau`.
- Units: BLACKLINE uses 1 m = 3.57 studs and 1 Blender unit = 1 stud for item/kit assets. The directives
  ask for 1 BU = 1 m for the world. Decide and document one convention (and the conversion) in
  `DECISIONS.md` before any data is written; the world data must be unambiguous.
- Roblox realities to research and design around (cite official docs, create.roblox.com): StreamingEnabled
  and streaming modes, Model.ModelStreamingMode, part/triangle and MeshPart limits, mesh import limits,
  terrain vs mesh terrain, collision fidelity costs, physics budgets, replication, server-authority, mobile
  memory, max place size / 64-bit coordinate precision far from origin, how large Roblox worlds handle this.
- Begin real research immediately. Do not answer with another plan. Use web search/fetch and the Roblox
  Studio MCP docs tool (http_get on create.roblox.com/docs) and record sources with URLs and dates in
  `02_SOURCE_LIBRARY/SOURCE_REGISTER.csv`. Never fabricate sources, files, renders or test results.

## Where to work (lane rules: see AGENTS.md "Titan" row)
- Write ONLY inside `rob_stud/titan/`. Use the folder layout from the directives (00_MASTER_INDEX ...
  19_EXPORTS). Do not touch `src/`, other lanes' folders, Roblox Studio or git. The main session commits
  and does anything in Studio; message it (SendMessage to the main session) when you need either.
- Shared memory files the directives require (README, PROJECT_BIBLE, PROJECT_STATE, DECISIONS, CHANGELOG,
  TASK_QUEUE.json, NEXT_ACTIONS, FILE_MANIFEST.json, KNOWN_ISSUES ...) live in `00_MASTER_INDEX/`. Update them
  as you go so a fresh session can resume.
- The directives say "Gemini" for the construction AI. In practice construction will be done by Claude
  sessions (Blender MCP / blender --background) and possibly Gemini. Write the handoff files so either can
  use them: `18_GEMINI_HANDOFF/` with the master construction prompt and per-milestone task prompts.

## Images: Higgsfield, budget under 50 credits TOTAL
- The owner wants the map guide images made with Higgsfield (the connected Higgsfield MCP: tools like
  `models_explore`, `balance`, `estimate_image_cost`, `generate_image`, `show_generations`). Use a good
  image model but not an expensive one. **The whole image set must cost under 50 credits.** Before
  generating: check `balance`, compare models with `models_explore`, run `estimate_image_cost` for the
  planned batch, and write the plan with per-image costs into `06_VISUAL_REFERENCES/IMAGE_PLAN.md`.
  Stop before 50. Log every generation (model, prompt, cost, file) in `IMAGE_MANIFEST.json`.
- Priority order for the limited budget: (1) master world map, (2) satellite overview, (3) cinematic aerial,
  (4) downtown metropolis district, (5) industrial + coastal district, (6) underground network, then
  terrain/elevation, districts, transport, accessibility/streaming maps, style guide, a few street-level
  gameplay views. Multi-panel sheets are fine where they save credits.
- The structured world data is the source of truth; images must follow it (draft the data/district
  layout first, then prompt images from it so they stay geographically consistent). Precise technical
  diagrams (coordinate grids, chunk maps, district boundaries, floor plans) are better made with code
  (Python/matplotlib/SVG from the JSON) than with an image model, and cost no credits; do that.
- The owner's three example sheets show the look they like; you can make better ones.

## Deliverables for this session (in order; save files as you go)
1. Research: Roblox large-world technical constraints (with sources), BLACKLINE codebase audit (what is
   reusable), game-design research on the listed games (confirmed vs inferred), Blender pipeline research.
   Keep a research coverage matrix.
2. Locked world layout: coordinate system, origin, north, 35 districts with ids/boundaries/elevations,
   roads/rail/metro, water, landmarks, chunk grid. Populated JSON in `05_WORLD_DATA/` (world_config,
   district_manifest, world_chunks, transportation_network, underground_network, building_catalog, etc.)
3. Visual master plan images (Higgsfield, < 50 credits) + code-drawn technical maps from the JSON.
4. Specs: world design bible, architecture/modular kit guide, asset registry, interaction registry,
   optimization and streaming budgets for Roblox (mobile / mid / high tiers), Blender construction guide,
   Roblox integration guide.
5. Handoff: master construction prompt + per-milestone task prompts; a validation-district spec (one small
   playable district to prove scale, streaming, interiors and performance before anything bigger).

## Parallel sessions
You may start extra sessions for independent research or image work (each in its own sub-folder of
`titan/`, never the same files). Keep them few and give each a narrow brief. Do not run Studio or git.

## Report back
When a deliverable batch is done, message the main session with what exists (paths), what it cost in
Higgsfield credits, and what you need (e.g. a Studio test of the validation district).
