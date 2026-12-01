# PROJECT TITAN — Game World Design Lessons

**Document:** 03_GAME_ANALYSIS / GAME_WORLD_DESIGN_LESSONS.md
**Research date:** 2026-12-01
**Scope:** world and level design plus technical lessons from 40 shipped games and 8 general craft or engine sources, filtered for TITAN: an original 8 × 8 km (64 km²) open-world FPS region for Roblox, built in Blender, mobile-capable, 16–128 players over time.
**Source library:** `titan/02_SOURCE_LIBRARY/sources_games.csv` (GAME-001 … GAME-110). Every source tag below (for example `GAME-012`) points to a row in that file.

## How to read this document

| Label | Meaning |
|---|---|
| **CONFIRMED** | Stated in the cited source. The CSV `relevance` column says whether the page was opened in full ("opened") or only read through a search excerpt ("search excerpt"). Excerpt-only claims are weaker; re-check before quoting. |
| **INFERRED** | Analysis or a calculation by this research pass, built on confirmed facts but not stated by the developer. |
| **NOT FOUND** | Searched for but no usable source was found. No number has been made up to fill the gap. |
| Blender? | Can the visual or geometric part be built in Blender: **Y** / **N** / **partial**. |
| Roblox? | Does the feature need Roblox engine-side work (Luau systems, streaming settings, networking, physics)? |
| Cx | Implementation complexity for TITAN: **L** / **M** / **H**. |
| Perf | Expected cost on Roblox, especially on phones. These are INFERRED unless a Roblox doc is cited. |

Every "TITAN version" below is an original adaptation. Section 6 lists what TITAN must not copy.

---

## 1. Fifteen cross-game principles TITAN adopts

| # | Principle | Evidence (sources) | Status | What it means for TITAN |
|---|---|---|---|---|
| 1 | **Player density is a budget, not a by-product of map size.** Big maps plus high player counts do not add up to fun on their own. | DICE said bigger maps do not mean more fun, and promised smaller maps, fewer capture points and shorter traversal (GAME-012). 128-player Breakthrough was later removed (GAME-016). BF6 runs Breakthrough at 48 or 64 depending on the layout, and its small modes at 8v8 (GAME-018). Warzone's Urzikstan dropped from 150 to 100 players, with "time-to-action" among the reasons (GAME-033). | CONFIRMED | INFERRED maths: Erangel is 100 players on 64 km² ≈ **1.6 players/km²** (GAME-001, GAME-002). TITAN's 64 km² at 16 players is **0.25/km²** and at 128 players **2/km²**. Most TITAN modes must therefore run inside a **mode boundary** (a sub-region of roughly 1–6 km²) carved out of the full world. Only large battle-royale or extraction modes use the whole 64 km², and those need a shrinking zone (principle 2). |
| 2 | **A moving or shrinking play space forces fights and controls match length.** | PUBG's "blue wall" pulls players together, and red zones flush out campers (GAME-002). The zone was reworked because players were healing through it (GAME-004). The endgame can land anywhere, so the whole world has to hold up as a combat space (GAME-003). Warzone ties player count to circle timing and a 20-minute match (GAME-033). | CONFIRMED | Build a server-driven zone system (Luau) with a visible wall effect. It needs a damage rule that cannot simply be out-healed (the lesson from GAME-004). Every 1 km² cell of TITAN must be a fair endgame space: some cover, more than one approach, no unreachable high ground. |
| 3 | **Dense beats big.** Fewer empty open areas and more built-up space give more engagements per minute. | Urzikstan is about 20% smaller than Al Mazrah but denser, with fewer open areas (GAME-033, GAME-109). In playtests no single hot drop dominated (GAME-032). DICE said some 2042 maps had "too many open and flat spaces" (GAME-012, excerpt). | CONFIRMED | Keep open ground between settlements to at most a few hundred metres of exposed travel, and break it up with terrain folds, hedges, ruins, rock outcrops and vehicles. The distances are INFERRED targets to tune in playtests. |
| 4 | **Every objective needs cover, line-of-sight breakers and more than one approach.** | 2042 fixes: moved flags and spawns, added cover with obstacles, raised terrain to block sightlines (GAME-013, GAME-014). Dust2's B site got a window because one back entrance was too much of a choke (GAME-050). | CONFIRMED | Rule for every combat POI: at least 3 approaches, no approach exposed for its full length, and spawn exits screened from enemy sightlines (the same rule as the existing CROSSWIRE brief). Use terrain berms you can author in Blender as LOS blockers. |
| 5 | **At fight scale, think in lanes.** Even a huge world resolves into 2–3 readable lanes where squads actually meet. | Counter-Strike's co-creator wanted every map to have 2–3 lanes (GAME-050). Valorant's Ascent is a three-lane layout whose mechanical doors change the connections (GAME-048). The Valorant team designs its maps around the agents' abilities (GAME-049). | CONFIRMED | Each TITAN POI gets a lane diagram (main, flank, vertical) before any art. Doors, shutters and gates that change connections are TITAN-style dynamic lanes (the CROSSWIRE shutter switch is an early prototype of this). |
| 6 | **Landmarks (weenies) work in a hierarchy: big flags at range, breadcrumbs up close, and something worth looking at roughly every 30 seconds.** | Ghost of Tsushima: "flags" (tall skyline landmarks) and "breadcrumbs" (ground-level markers), with a target of drawing the player every 30 s or less, and vegetation cleared where it blocked landmarks (GAME-097). Disneyland "weenies" were proposed as open-world navigation points (GAME-098). Half-Life 2's Citadel is visible all game and is the final destination (GAME-090, GAME-091). The Division used tall buildings and cranes to lead the eye down streets (GAME-066). | CONFIRMED | TITAN gets 3–5 region-scale "flag" landmarks with original silhouettes (for example a broken dam, a radio mast cluster, a cooling tower), each visible from most of the map at low LOD. Each sector gets local breadcrumbs. Landmark low-poly proxies must be persistent or LOD-kept so they never stream out (principle 12). |
| 7 | **Run a POI hierarchy: named hubs, secondary sites, and small "spill-off" camps next to the big ones.** | Apex Storm Point is about 15% larger than World's Edge so it could fit many unmarked spill-off camps beside named POIs as an alternative to hot drops (GAME-042). Fortnite named locations range up to the size of Tilted Towers (GAME-040, GAME-041). Verdansk's guide lists 300+ points of interest (GAME-034). Rust classes monuments by size (GAME-062). Obsidian's POI method covers worldbuilding, progression, spatial design and navigation (GAME-099). | CONFIRMED | TITAN tiers: T1 named hub (town or industrial complex, roughly 300–600 m across), T2 site (farm, depot, quarry), T3 spill-off (2–5 structures). Sizes are INFERRED starting points. Never place two T1s within one T1 diameter of each other. |
| 8 | **Make loot and reward follow a risk gradient.** | PUBG: urban areas hold more gear but are early-game warzones, while remote areas are safer and poorer (GAME-002). The Division's Dark Zone: contaminated loot has to be extracted by helicopter and can be stolen (GAME-067). DMZ hid a high-tier underground complex under Al Mazrah behind four entrances (GAME-039). Tarkov raids last 15–45 min per map (GAME-061). | CONFIRMED | Assign each TITAN region a reward tier that matches its exposure. Put the highest-value content in contested interiors or underground spaces with several entrances (principle 4 applies underground too). Extraction modes need more than one extraction point per region, so one camped exit cannot decide the match (lesson from GAME-068). |
| 9 | **Design traversal together with the map, not after it.** | Urzikstan built its drivable train, horizontal ziplines and climbable cranes alongside the map (GAME-032, GAME-110). Titanfall 2 maps are built to chain wall runs (GAME-047). Every Dying Light 2 building was co-designed with level design for rooftop running (GAME-082). Apex made Storm Point tall for movement-ability legends (GAME-042). The Cities: Skylines road tool generates the zoning grid along each road, so roads drive the city layout (GAME-095). | CONFIRMED | TITAN's road and rail hierarchy (highway, regional road, track, footpath, rail line) is laid out first, and settlements grow along it. Add fast traversal set-pieces (zipline runs, a rail line, river boats) so that crossing 8 km takes minutes, not tens of minutes. Mantle and climb geometry follows a single measured kit (see the Dying Light row in section 2). |
| 10 | **Destruction must be bounded, predictable, server-authoritative, and paired with counter-play.** | BF6: "a war-torn battlefield, not a moon landscape", persistent level-designed debris, and networking tuned so 64-player explosions stay in sync (GAME-017). THE FINALS runs destruction physics on the server so every player sees the same result (GAME-030, GAME-031). Siege's RealBlast destruction is material-based, and reinforced hatches share a fixed HP pool (GAME-026, GAME-028, GAME-029). BFV added fortifications as a counter to destruction (GAME-024). Teardown multiplayer relies on determinism because syncing voxels is too much data (GAME-092). | CONFIRMED | TITAN uses **state-based destruction**: the server owns a small state per breakable (intact / damaged / breached / rebuilt), and clients swap pre-authored Blender variants and play local debris VFX. No replicated rigid-body debris on mobile (INFERRED, per performance). Breachable walls and floors use fixed HP and damage tables in the Siege style. Rebuild points (sandbag or plank kits) give defenders a counter. |
| 11 | **Big map-state changes must be telegraphed, readable and reversible.** | BF4 Levolution ranges from building collapses and floods to small switches like power cuts, and it changes how the map plays (GAME-020, GAME-021). Valorant's Ascent doors change connections (GAME-048). Apex changes maps through in-world events, for example Sorting Factory becoming Lava Siphon (GAME-044). Storm Point was planned to grow without destructive reworks (GAME-042). | CONFIRMED | TITAN "region events" (dam spillway opens and floods a lowland road, a bridge drops, a power cut kills the lights in a sector) use a warning phase, a visible state change, and a reset path. This scales up the CROSSWIRE switch rules (warning, occupancy check, reversible). |
| 12 | **Stream the world in cells and keep cheap proxies for distant geometry.** | UE World Partition streams grid cells around streaming sources, and HLOD merges distant actors into proxy meshes to cut draw calls (GAME-008, GAME-009). UEFN advises excluding indoor, underground and small actors from HLOD (GAME-010). Navmesh is chunked the same way (GAME-011). Roblox instance streaming: `StreamingMinRadius` defaults to 64 and `StreamingTargetRadius` to 1024; `Opportunistic` stream-out is recommended to reduce memory use; persistent models never stream out; SLIM keeps distant models visible (GAME-105, GAME-106, GAME-107). Old-gen Cyberpunk and Tarkov's Streets show the cost of getting this wrong (GAME-076, GAME-060). | CONFIRMED (docs) | Roblox has no HLOD authoring pipeline like Unreal's. TITAN must **author its own distance proxies in Blender** (one merged low-poly mesh per 250–500 m tile for skyline and terrain silhouettes), keep them in a small persistent or always-loaded set, and let detailed tiles stream. Tile size is INFERRED and must be profiled on a real phone. |
| 13 | **Use real places as reference, then compress and remix them. Never copy them.** | Rockstar's art director would "never want to rebuild a city" and prefers to play with the real one (GAME-070). Los Santos was blocked out as a map first by a small team over about 9–12 months (GAME-071). Watch Dogs 2 shrank Silicon Valley the most and built its map around locations rather than icons (GAME-077, GAME-078). The Division started each area from Street View (GAME-066). Hell Let Loose rebuilt historical battlefields from archival aerial photography (GAME-054, GAME-055). | CONFIRMED | TITAN can draw on real terrain types (river valleys, quarries, Soviet-era or Alpine industry, coastal towns) only as **pattern references**. Its geography, names, road layouts and landmarks are fictional, and no single real town is traced. |
| 14 | **Generate the bulk procedurally; handcraft the hero content.** | Horizon Zero Dawn placed all vegetation with a data-driven, deterministic, locally stable GPU system working from paintable 2D maps (GAME-100). Spider-Man's Manhattan came from a procedural pipeline built for iteration (GAME-101). Epic's City Sample generates its city and freeway in Houdini, and later with in-engine PCG (GAME-103, GAME-104). Flight Simulator generated buildings from 2D imagery where no photogrammetry existed (GAME-094). Rust maps come from a seed plus a size (GAME-062). In contrast, GTA V, RDR2 and Cyberpunk stress hand-building (GAME-069, GAME-072, GAME-074). | CONFIRMED | Blender Python and Geometry Nodes scripts scatter vegetation, rocks, fences, poles and filler buildings from painted masks, using deterministic seeds so the result can be reproduced. Hero POIs, landmarks and combat spaces are hand-built and playtested. |
| 15 | **Graybox and playtest before art, many times over.** | Titanfall 2's "action blocks" were game-jam prototypes of gameplay moments (GAME-045, GAME-046). PUBG was playtested "hundreds of times" and the map drifted from its first sketches (GAME-002). GTA's map is blocked in long before art (GAME-071). Dust2 changed site positions after the first playtests (GAME-050). | CONFIRMED | Every TITAN region ships first as Studio-part graybox with gameplay collision (as the CROSSWIRE brief already requires), gets timed route tests and bot runs, and only then gets a Blender art pass. |

---

## 2. Per-game findings

Columns: **Game · Feature · What it accomplishes · Why it works · How it appears implemented · Status · TITAN original version · Blender? · Roblox? · Cx · Perf (Roblox/mobile) · Sources**

### 2.1 Large-scale combined arms (Battlefield series, Delta Force, Squad, Hell Let Loose, Arma 3, Insurgency)

| Game | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Battlefield 3 | Facade destruction | Buildings lose fronts and cover changes over a match | Cover is temporary, so camping gets punished | Frostbite 2 listed destruction as one of 5 engine pillars | CONFIRMED (excerpt) | Breakable facade panels on T1/T2 buildings: intact and breached variants | Y (variant meshes) | Y (server state, client swap) | M | Low if variants swap; high if physics debris replicates | GAME-025 |
| Battlefield 4 | Levolution | Big and small player-triggered map changes (flood, collapse, power cut) | Gives players a strategic lever, and the map evolves in a way teams can use | Scripted events on Frostbite 3, one major event per map plus small interactables | CONFIRMED (press) | "Region events": dam spillway, drawbridge, substation blackout, each with warning, visible change and reset | Y (state meshes) | Y (event server, occupancy checks) | M–H | One event per region; pre-author both states | GAME-020, GAME-021 |
| Battlefield 1 | Dynamic weather | Rain distorts sight without shortening view distance; fog thicker in trench sequences; sandstorm grounds planes | Variety without hurting fairness, since view distance is unchanged in rain | Weather states per map; DICE notes players cannot control weather | CONFIRMED (excerpt) | Server-picked weather state per match (clear, rain, fog, dust) that adjusts fog, particles and aircraft limits | partial (sky and cloud cards) | Y (Lighting/Atmosphere, particles) | M | Particles cost GPU on phones; use a screen-space rain overlay, not world particles | GAME-022, GAME-023 |
| Battlefield V | Fortifications | Anyone can rebuild cover, sandbags and wire | Counter-play to destruction keeps defenders viable | Pre-defined build spots with a toolbox interaction | CONFIRMED (excerpt) | Rebuild nodes at POIs (planks, sandbags, steel plate) using fixed-slot geometry | Y | Y (interaction, server state) | M | Cheap: state toggles only | GAME-024 |
| Battlefield 2042 | 128-player maps | Spectacle, but launch maps were too big, open and flat, with long traversal | Too few players per km², too little cover, flags too far apart | Post-launch: moved flags and spawns, more cover, raised terrain, fewer sectors; 128-player Breakthrough removed | CONFIRMED | Mode boundaries carve the world; capture points ≤ ~300–500 m apart in 64-player modes (INFERRED, to playtest) | Y | Y (mode boundary system) | M | Fewer active streaming cells per player helps memory | GAME-012, GAME-013, GAME-014, GAME-015, GAME-016 |
| Battlefield 6 | Bounded tactical destruction and per-layout player counts | Persistent debris that reshapes play without razing the map; 48 vs 64 by layout; 8v8 small modes | Predictable destruction can be used tactically; player count fitted to map openness | Bandwidth and event prioritisation, debris culling; Rush count lowered after beta; out-of-bounds roof access blocked | CONFIRMED | Per-mode player caps written into each mode boundary; roofs reachable only where designed | Y | Y | M | Debris culling is mandatory on mobile | GAME-017, GAME-018, GAME-019 |
| Delta Force | 32v32 combined arms plus extraction mode | Large fights on maps smaller than Battlefield's (press estimate) | Higher density per km² | Havoc Warfare mode, 4-player squads | CONFIRMED (press) | A 64-player TITAN mode on a ~4–6 km² boundary (INFERRED size) | Y | Y | M | — | GAME-057, GAME-058 |
| Squad | Team respawn points fed by logistics | Ties map control to supply routes | Roads and supply lines become objectives | Rally/FOB respawns that need supplies; maps from about 2.3 km to 7.6 km per side | CONFIRMED (sizes from community wiki) | Supply-fed forward spawns in large TITAN modes; truck routes along the road hierarchy | Y | Y (spawn system) | M | — | GAME-052, GAME-053 |
| Hell Let Loose | Historical terrain from archival imagery | Believable fields, hedgerows and towns | Real agricultural and settlement patterns read as authentic | 1:1 recreation from satellite, aerial and street-level references | CONFIRMED (community/press) | Use real farmland and hedge *patterns* for fictional TITAN farmland | Y | N | L | Hedgerows are LOS blockers that cost little geometry | GAME-054, GAME-055 |
| Arma 3 | 270 km² Altis from real-world data | Huge sandbox scale | Real topography gives natural variety | Built from public and commercial data; renamed to avoid real-world connotations | CONFIRMED | TITAN's 64 km² is about a quarter of Altis; borrow the idea of terrain built from height data, not Altis itself | partial (heightmap tools) | Y (Terrain or mesh tiles) | H | Terrain at 64 km² must be streamed | GAME-005, GAME-006 |
| Insurgency: Sandstorm | Engine move from Source to UE4 | — | — | Map-design specifics NOT FOUND | partial | — | — | — | — | — | GAME-056 |

### 2.2 Battle royale and extraction (PUBG, Warzone, DMZ, Fortnite, Apex, Tarkov, The Division, DayZ, Rust)

| Game | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| PUBG | 8×8 km Erangel with a handmade microenvironment mix | Engagement in any direction; varied fights | Density tuned so no direction is empty; river added for boat access | Hills, fields, forests, towns, marsh; hundreds of playtests | CONFIRMED | TITAN matches this footprint (64 km²) but must hit comparable density at lower player counts (principle 1) | Y | Y | H | Whole-world streaming needed | GAME-001, GAME-002 |
| PUBG | Blue wall plus red zone | Forces fights; flushes campers | External pressure replaces rigid level design | Shrinking circle; later reworked damage because players out-healed it | CONFIRMED | Zone with escalating damage that ignores healing past a set phase | N | Y | M | Cheap (one cylinder plus a UI ring) | GAME-002, GAME-003, GAME-004 |
| PUBG | Loot risk gradient | Strategic drop choices | Rich towns are dangerous; remote areas are poor and safe | Item spawn capacities tuned per area | CONFIRMED | Region reward tiers (principle 8) | N | Y (loot tables) | M | Pool loot instances; never spawn all at match start | GAME-002 |
| Warzone (Verdansk) | Sector map, 300+ POIs, Buy Stations, Gulag | Second chances keep players in a 150-player match | Comebacks reduce early-exit churn | 6 Gulags to avoid queues; cash bought redeploys at Buy Stations | CONFIRMED (press) | "Recall" second-chance system: a short duel or objective earns redeploy; several venues so players are not queued | Y (arena) | Y | M | Arenas can be small separate places or always-loaded cells | GAME-034, GAME-035, GAME-036 |
| Warzone (Urzikstan) | Denser, smaller, 100 players; train, ziplines, cranes | Faster time-to-action; no single dominant hot drop | Density and traversal set-pieces built together | 20% smaller than Al Mazrah; 100 vs 150 players | CONFIRMED | A TITAN rail line that crosses regions as a moving fight space; zipline chains between rooftops | Y | Y (moving platform sync) | H (train) / M (zipline) | A moving train must be server-owned with client interpolation; one train only | GAME-032, GAME-033, GAME-109, GAME-110 |
| DMZ | Koschei Complex hidden under the main map | High-tier PvE/PvP dungeon inside an open world | Underground space adds depth with no surface footprint | 4 entrances from distinct surface spots | CONFIRMED (press) | An original underground network (service tunnels, flood channels, bunker) with 3–5 entrances | Y | Y (stream as own cells; exclude from distance proxies) | H | Interiors and underground must stream separately; exclude them from LOD proxies (GAME-010) | GAME-039 |
| Fortnite | Named locations of graded size | Memorable, callout-friendly destinations | Names and silhouettes support teamplay and navigation | 2018 update added five named locations incl. the biggest town | CONFIRMED (excerpt) | Original TITAN place names on the map; every T1 has a unique silhouette | Y | N | L | — | GAME-040, GAME-041 |
| Fortnite / UEFN | World Partition streaming plus HLOD | Large islands within memory limits | Cells load around the player; proxies stand in for distant cells | Cell size and loading range in settings; HLOD from lowest LODs | CONFIRMED (docs) | Roblox equivalent: streaming radius tuning plus Blender-authored proxies (principle 12) | partial (proxies) | Y | H | See section 2.6 | GAME-010 |
| Apex Legends | Spill-off camps; tall map for movement kits; maps that grow | Alternatives to hot drops; vertical fights; maps change without destructive rework | Players get choice; the live map evolves | Storm Point ~15% larger than World's Edge | CONFIRMED | T3 spill-off clusters around every T1; reserve "growth plots" for future POIs | Y | N | L–M | — | GAME-042, GAME-043, GAME-044 |
| Escape from Tarkov | Separate maps, raids, extraction; later linked maps | Controlled performance scope per map; tension of extraction | Each map is a contained, tuned space | 15–45 min raids; 1.0 links maps through transit; Streets needed optimisation passes | CONFIRMED (press/wiki) | TITAN extraction modes use sub-regions of one world; transit between regions is a mode rule, not a load screen | Y | Y | H | Dense city sectors are the perf risk (Streets lesson) | GAME-059, GAME-060, GAME-061 |
| The Division | Dark Zone (PvPvE, contaminated loot, helicopter extraction) | High-risk zone inside a PvE world | Visible risk boundary; greed versus safety | Walled zone; extraction calls advertise your position | CONFIRMED (press) | An original "quarantine sector" with stated rules; several extraction points (fix for ganking frustration) | Y | Y | M | — | GAME-067, GAME-068 |
| DayZ | 225 km² Chernarus from real-world data | Survival-scale travel | Real geography | 15×15 km | CONFIRMED (community wiki) | Scale reference only | — | — | — | — | GAME-007 |
| Rust | Seeded procedural map with monuments by size class | Endless replayable maps | Seed plus size gives the same map every time; monuments are fixed handcrafted set-pieces | Size 1000–6000; config can block monuments | CONFIRMED | TITAN's terrain is fixed, but scatter and filler use seeded generation; hero POIs are fixed prefabs (principle 14) | Y (Geometry Nodes, Python) | N | M | Deterministic seeds let clients regenerate cosmetic scatter locally (INFERRED option) | GAME-062, GAME-063 |

### 2.3 Tactical and arena shooters (Counter-Strike, Valorant, Rainbow Six Siege, THE FINALS, Titanfall 2)

| Game | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Counter-Strike (Dust2) | 2–3 lanes; choke fix | Readable, balanced routes; learnable callouts | A small number of lanes is easy to read; chokes get relieved | Engine size limit (8192 units) forced compactness; B window added | CONFIRMED (press) | Lane diagram per POI; every choke has an alternative | Y | N | L | — | GAME-050, GAME-051 |
| Valorant | Three lanes plus changeable connections; ability-driven design | Lanes change mid-round | Mechanical doors alter routes predictably | Ascent doors | CONFIRMED | Gates and shutters that change routes (TITAN version of the CROSSWIRE shutter) | Y | Y | M | Cheap | GAME-048, GAME-049 |
| Rainbow Six Siege | Procedural material-based destruction (RealBlast); reinforced walls and hatches | Destruction as core gameplay, with clear rules | Material rules and fixed HP keep it predictable | Hatch HP pool of 1M with fixed device damage | CONFIRMED | Breachable floors and walls in TITAN interiors with fixed HP; soft vs hard surface materials shown by texture | Y (pre-fractured variants) | Y (server HP) | M–H | Pre-fracture in Blender; do not fracture at runtime on mobile (INFERRED) | GAME-026, GAME-027, GAME-028, GAME-029, GAME-108 |
| THE FINALS | Server-side destruction physics | Identical destruction for every player | One source of truth on the server | Replication, connection graph, debris state (GDC 2024) | CONFIRMED | Server-authoritative breakable state; client-only cosmetic debris that is never gameplay-relevant | Y | Y | H | Server CPU budget per breakable; cap concurrent collapses | GAME-030, GAME-031 |
| Titanfall 2 | Wall-run chains, 3D "swiss cheese" verticality; action-block prototyping | Fast vertical play | Geometry is built for the movement kit | Action blocks from game-jam sprints | CONFIRMED | If TITAN adds a mantle, slide or zipline kit, author "movement metrics" (wall heights, gaps) first and build all modules to them | Y | Y | M | — | GAME-045, GAME-046, GAME-047 |

### 2.4 Open-world and city builders (GTA V, RDR2, Cyberpunk 2077, Watch Dogs 2, Far Cry, Ghost Recon Wildlands, Dying Light, Metro Exodus, S.T.A.L.K.E.R. 2, Spider-Man, The Division city build)

| Game | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| GTA V | Compressed, remixed LA; map-first process | Believable but playable city | Real reference, edited for play | Blockout first by 6–8 people over ~9–12 months; no procedural padding | CONFIRMED (press) | TITAN map blockout precedes everything; real places as pattern references only | Y | N | H | — | GAME-069, GAME-070, GAME-071 |
| GTA V | Interior scarcity | — | — | NOT FOUND (no source on the share of enterable interiors) | NOT FOUND | INFERRED policy: only combat-relevant buildings are enterable; others get fake-interior windows | Y | N | — | Interiors are the biggest streaming cost | — |
| RDR2 | Wilderness-heavy, intimate world; procedural plan dropped | Believable living world | Slow traversal creates intimacy; believability needs limits | Rockstar dropped a procedural main design | CONFIRMED (press) | Wilderness regions between hubs as quiet zones, not empty zones (still LOS breaks) | Y | N | M | Foliage density must be capped on mobile | GAME-072, GAME-073 |
| Cyberpunk 2077 | Verticality; handcrafted city; old-gen streaming problems | Dense vertical city | Many ways up and down | Built by hand; CDPR said the streaming system had to keep improving for old-gen consoles (excerpt, attribution not opened) | CONFIRMED / Unverified | TITAN's tallest area (an industrial or port district) with 2–3 traversable height layers; streaming tested on the lowest-end target phone | Y | Y | H | A vertical city stacks geometry in one streaming cell; cap height layers | GAME-074, GAME-075, GAME-076 |
| Watch Dogs 2 | Compressed Bay Area; "locations not icons" | Recognisable regions at a playable size | Selective shrinking | Not all 9 counties; Silicon Valley shrunk most | CONFIRMED | Region identity by function (port, farmland, mine, dam, town); every location has a reason to exist | Y | N | L | — | GAME-077, GAME-078 |
| Far Cry series | Systemic open world; 360° objective design | Emergent anecdotes; objectives approachable from any side | Systems run anywhere | Bergeron's GDC 360-approach talk; Far Cry 2 systemic world | CONFIRMED (excerpt) | Every TITAN objective compound is approachable from 360° with at least one stealth route | Y | Y | M | — | GAME-079, GAME-080 |
| Ghost Recon Wildlands | 21 regions with their own towns, roads and waterways | Huge world broken into digestible regions | Regional identity and difficulty | Region system | CONFIRMED (press; km² figure NOT FOUND) | TITAN splits its 64 km² into ~8–12 named regions, each with its own palette and function (INFERRED count) | Y | N | M | Regions double as streaming and data groups | GAME-064, GAME-065 |
| Dying Light / Dying Light 2 | Parkour city; runtime ledge detection | Free climbing anywhere | Buildings co-designed with level design; dynamic ledges replaced 50,000 static hooks | Runtime geometry analysis, about 3 years of work | CONFIRMED | TITAN mantle uses a short-range raycast check against kit geometry built to fixed metrics, with no hand-placed ledge markers | Y (metric-true kit) | Y (Luau raycasts) | M | Raycasts are cheap; avoid thousands of marker parts | GAME-081, GAME-082, GAME-083 |
| Metro Exodus | Large sandbox levels on a linear spine | Freedom with pacing | Sandboxes funnel into story missions | One season per sandbox | CONFIRMED (press) | Possible PvE/campaign layer: region sandboxes linked by the rail spine | Y | Y | M | — | GAME-084, GAME-085 |
| S.T.A.L.K.E.R. 2 | Seamless ~64 km² zone, 20 regions | One continuous world, same area as TITAN | Modern pipeline allowed a seamless world | "More than 60 km²", 20 regions | CONFIRMED (press) | Direct scale peer: 64 km², ~20 regions; confirms region count in the low tens | Y | Y | H | — | GAME-086, GAME-087 |
| Marvel's Spider-Man | Procedural Manhattan; streaming at traversal speed | Whole city at high movement speed | Procedural pipeline for iteration; streaming designed for speed | GDC 2019 talks (detail not opened) | CONFIRMED (topics only) | TITAN's fastest vehicle speed sets the streaming target radius; test at max vehicle speed | partial | Y | H | Vehicles at speed outrun streaming; limit speed or raise radius on desktop only | GAME-101, GAME-102 |
| The Division | City kit building tool; Street View blockout | Fast, consistent dense city | Footprint plus kit-per-wall-tile tool | Snowdrop building tool; object spacing for navigation; landmarks to guide the eye | CONFIRMED | Blender facade kit on a 1 m grid (TITAN uses 1 BU = 1 m); a Python facade assembler picks kit pieces per tile | Y | N | M | Reused kits mean shared mesh assets, which keeps memory low | GAME-066 |

### 2.5 Movement, guidance and destruction specialists (Half-Life 2, Mirror's Edge, Teardown)

| Game | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Half-Life 2 | Citadel as a constant landmark and final goal | Orientation plus motivation | One vast silhouette seen from everywhere | Central tower in City 17 | CONFIRMED | One original "region apex" landmark (for example a dam or mast) visible from most of TITAN, with an always-loaded low-LOD proxy | Y | Y (persistent proxy) | M | One persistent mesh only | GAME-090, GAME-091 |
| Mirror's Edge / Catalyst | Runner's Vision red path cues | Fast route reading | A single, consistent highlight colour | Red objects mark the path; harder in the open-world sequel | CONFIRMED | TITAN uses **its own** affordance language (for example a painted climb stripe in team-neutral yellow) used consistently on every climbable edge | Y (material) | N | L | Free | GAME-088, GAME-089 |
| Teardown | Voxel volumes; determinism for multiplayer | Total destruction | Volumes instead of surfaces | Too much data to sync voxels; no structural integrity at first, prototype later | CONFIRMED | Reject full voxel destruction for TITAN (mobile cost); keep the lesson to sync **inputs or states, not debris** | N | — | — | Voxel-scale sync is impossible on Roblox mobile (INFERRED) | GAME-092, GAME-093 |

### 2.6 Procedural and data-driven world tech (Microsoft Flight Simulator, Cities: Skylines, Horizon Zero Dawn, Epic City Sample, Roblox streaming)

| Source | Feature | Accomplishes | Why it works | Implementation (as described) | Status | TITAN original version | Blender? | Roblox? | Cx | Perf | Sources |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Microsoft Flight Simulator | Buildings generated from 2D imagery | Planet-scale coverage | Data in, rules out | Blackshark.ai built 3D buildings from imagery where photogrammetry was missing | CONFIRMED | TITAN draws a 2D land-use map (zoning, roads, footprints) and generates filler buildings from it in Blender | Y (Python) | N | M | — | GAME-094 |
| Cities: Skylines | Roads create the zoning grid; traffic AI uses network cost | Coherent cities from road layout | Roads first | Road tool emits zoning cells | CONFIRMED | Road hierarchy first, then plots along roads, then buildings (principle 9) | Y | partial (vehicle AI) | M | — | GAME-095, GAME-096 |
| Horizon Zero Dawn | Deterministic, data-driven GPU placement | 100k+ objects from paintable maps | Rules plus masks, locally stable | Ecotopes; streamed 2D maps | CONFIRMED | Blender scatter from painted masks with fixed seeds, exported as baked chunks | Y | N (baked) | M | Bake to merged meshes per tile; never 100k loose parts | GAME-100 |
| Epic City Sample | Procedural city and freeway (Houdini, later PCG) | Whole city generated | Layout tool drives placement | Houdini 18.5.532 originally; UE PCG later | CONFIRMED | A Blender Geometry Nodes equivalent for TITAN's town blocks | Y | N | H | — | GAME-103, GAME-104 |
| Unreal World Partition / HLOD | Cell streaming plus proxy meshes | Large worlds within memory | Only nearby cells resident; HLOD for distance | Grid cells; HLOD layers; navmesh chunks | CONFIRMED | Inspiration only: Roblox needs a hand-built analogue | partial | Y | H | — | GAME-008, GAME-009, GAME-010, GAME-011 |
| **Roblox instance streaming** (target engine) | StreamingEnabled, radii, stream-out, model modes, SLIM | Content streams per player; lower memory on phones | Engine-managed | MinRadius 64, TargetRadius 1024 by default; Opportunistic stream-out recommended; Persistent models never stream out; only Workspace streams | CONFIRMED (docs) | Per-tile Models as `Atomic`; landmark proxies `Persistent` (few); everything else streams; ReplicatedStorage holds no world geometry | Y (tile export) | **Y (core)** | H | Persistent models permanently occupy memory, so keep them few (GAME-106) | GAME-105, GAME-106, GAME-107 |

---

## 3. Map scale reference table

Area = side² where the source gives sides. "Players" is the documented maximum per match for that map or mode.

| Game | Map | Size | Area | Players | Source | Status |
|---|---|---|---|---|---|---|
| **PROJECT TITAN** | Main region | 8 × 8 km | **64 km²** | 16–128 (planned) | `00_MASTER_INDEX/OWNER_DIRECTIVES.md` | Project spec |
| PUBG | Erangel | 8 × 8 km | 64 km² | 100 | GAME-001, GAME-002 | CONFIRMED (official 8×8 is an excerpt; 100 players from the opened article) |
| Arma 3 | Altis | — | 270 km² | server-dependent | GAME-005, GAME-006 | CONFIRMED |
| Arma 3 | Stratis | — | 20 km² | server-dependent | GAME-005, GAME-006 | CONFIRMED |
| DayZ | Chernarus | 15 × 15 km | 225 km² | NOT FOUND in this pass | GAME-007 | CONFIRMED (community wiki) |
| S.T.A.L.K.E.R. 2 | The Zone | — | "more than 60" / ~64 km² | single-player | GAME-086, GAME-087 | CONFIRMED (press relaying GSC) |
| Warzone | Verdansk (2020) | — | **conflicting:** 9 km² (attributed to the Warzone team, no primary) vs 5.84 km² (fan measurement) | 150 | GAME-037, GAME-038, GAME-033 | Size UNVERIFIED / conflicting; player count CONFIRMED |
| Warzone 2.0 | Al Mazrah | — | ~7.10 km² (fan measurement) | 150 (INFERRED from the "down from 150" wording) | GAME-033 | Community-measured |
| Warzone | Urzikstan | — | ~20% smaller than Al Mazrah, ≈ 5.7 km² (INFERRED); fan measurement 5.68 km² | 100 | GAME-033, GAME-038, GAME-109 | Ratio and players CONFIRMED; km² INFERRED |
| Apex Legends | Storm Point | — | ~15% larger than World's Edge (absolute NOT FOUND) | NOT FOUND in this pass | GAME-042 | CONFIRMED (relative only) |
| Squad | Skorpo | 7.6 × 7.6 km | 57.8 km² | 100 (50v50) | GAME-052, GAME-053 | Community-documented |
| Squad | Yehorivka | 4.2 × 4.2 km | 17.6 km² (INFERRED from sides) | 100 | GAME-052 | Community-documented |
| Squad | Al Basrah | 3.2 × 3.2 km | 10.2 km² (INFERRED) | 100 | GAME-052 | Community-documented |
| Squad | Narva | 2.3 × 2.3 km | 5.3 km² (INFERRED) | 100 | GAME-052 | Community-documented |
| Rust | Procedural | 1–6 km per side (size 1000–6000) | 1–36 km² (INFERRED; the unit is metres per the wiki) | server-dependent | GAME-062 | CONFIRMED (range) |
| Delta Force | Cracked (Havoc) | "probably a quarter the size of some Battlefield maps" | NOT FOUND | 64 (32v32) | GAME-057, GAME-058 | Players CONFIRMED; size is a press estimate |
| Battlefield 2042 | Launch maps | DICE: "most extensive maps" ever made | NOT FOUND | 128 (Breakthrough 128 later removed) | GAME-012, GAME-016 | CONFIRMED (qualitative) |
| Battlefield 6 | Breakthrough layouts | — | NOT FOUND | 48 or 64 by layout; 8v8 small modes | GAME-018 | CONFIRMED |
| Escape from Tarkov | All maps | separate maps | NOT FOUND | NOT FOUND; raids last 15–45 min | GAME-061 | Raid time CONFIRMED (wiki) |
| Hell Let Loose | All maps | 1:1 battlefield recreations | NOT FOUND (2×2 km is often quoted but no source found) | NOT FOUND in this pass | GAME-054 | NOT FOUND |
| Ghost Recon Wildlands | Bolivia | 21 regions | NOT FOUND (the oft-quoted 440 km² was not confirmed) | 4-player co-op | GAME-064, GAME-065 | Regions CONFIRMED; km² NOT FOUND |
| GTA V | San Andreas (Los Santos + Blaine) | — | NOT FOUND officially (Rockstar gave only comparisons) | single-player / Online lobbies | GAME-069, GAME-071 | NOT FOUND |
| Watch Dogs 2 | Bay Area | ~2.5× Watch Dogs 1 (German press) | NOT FOUND | — | GAME-077, GAME-078 | Partial |
| Fortnite | BR island | — | NOT FOUND | NOT FOUND in this pass | — | NOT FOUND |

**INFERRED density comparison (players per km²):** Erangel 100/64 ≈ 1.6 · Urzikstan 100/≈5.7 ≈ 18 · Verdansk 150/5.84–9 ≈ 17–26 · Squad Narva 100/5.3 ≈ 19 · Squad Skorpo 100/57.8 ≈ 1.7 · **TITAN full map: 16 → 0.25, 64 → 1.0, 128 → 2.0.** Conclusion: without mode boundaries, TITAN at full size can only work as a slow BR or extraction format like Erangel or Skorpo. Fast modes need boundaries of about 3–8 km² to reach Warzone-like density at 64–128 players.

---

## 4. Common player complaints and what fixed them

| Game | Complaint | Root cause | What fixed it (or the stated fix) | Status | TITAN pre-emptive rule | Sources |
|---|---|---|---|---|---|---|
| Battlefield 2042 | Maps too big, too open and flat; long walks between flags; sniping across open ground | 128 players on the largest maps DICE had made; flags far apart; little cover | Moved flags and base spawns; added cover (obstacles, raised terrain); fewer sectors and capture points; smaller future maps; 128-player Breakthrough removed | CONFIRMED | Principle 1 density budget and principle 4 cover rule; playtest timed objective-to-objective runs | GAME-012, GAME-013, GAME-014, GAME-015, GAME-016 |
| Battlefield 6 (beta) | Rush and Breakthrough stalled at high player counts; players climbing onto roofs and out of bounds | Too many defenders per objective; unblocked roof access | Lower Rush player count; 48/64 per layout; out-of-bounds blocking | CONFIRMED | Per-mode caps; every roof is either designed for play or blocked by collision | GAME-018, GAME-019 |
| Warzone | Slow time-to-action on big maps | Map size versus player count versus circle timing | Urzikstan at 100 players, denser and smaller | CONFIRMED | Measure time-to-first-contact in playtests and tune the boundary and zone | GAME-033 |
| Warzone | Gulag waits | One Gulag for the whole match | Six Gulag locations | CONFIRMED (press) | Parallel second-chance venues | GAME-035 |
| PUBG | Players surviving by healing outside the zone | Zone damage too forgiving | Zone damage reworked | CONFIRMED (press) | Zone damage escalates past healing at late phases | GAME-004 |
| Rainbow Six Siege | Reinforced hatches could not be opened by combining breach devices | Binary per-device rules | Shared 1M HP pool with fixed device damage | CONFIRMED | Breakables use additive HP, never device-specific booleans | GAME-028 |
| The Division | Extraction ganking ("you do the extraction and somebody jumps on you") | Single advertised extraction | Normalised vs Occupied Dark Zone split in The Division 2 | CONFIRMED (press) | Several extraction points; opt-in hardcore rules | GAME-068 |
| Escape from Tarkov | Streets of Tarkov hardest map to run | Dense urban geometry | Repeated environment and geometry optimisation passes | CONFIRMED (press) | Budget each dense sector up front; profile on the lowest target phone before art lock | GAME-060 |
| Cyberpunk 2077 | Missing objects and pop-in on old-gen consoles | Streaming system not up to old hardware | CDPR kept improving streaming; lower settings as a workaround | Unverified (excerpt) | Test streaming at max traversal speed on the weakest supported phone | GAME-076 |
| Dying Light | Too few climbable ledges; memory cost of markers | 50,000 static ledge hooks still not enough | Runtime geometry analysis | CONFIRMED | Metric-true kit plus a raycast mantle; no marker parts | GAME-081 |
| Teardown | Buildings hang from a single voxel | No structural integrity model | Structural-integrity solver prototype | CONFIRMED (press) | Destruction states are authored, so no floating remnants | GAME-092, GAME-093 |
| Mirror's Edge Catalyst | Harder to read routes in an open city | Linear guidance does not scale to open worlds | Developers acknowledged it was harder; no single fix cited | CONFIRMED (excerpt) | Landmark hierarchy plus a consistent affordance colour, not route paint alone | GAME-089 |
| Apex Legends | Map changes needed destructive reworks | Early maps not planned to change | Storm Point designed to grow non-destructively | CONFIRMED | Reserve growth plots and keep a modular POI footprint | GAME-042, GAME-043 |
| Counter-Strike (Dust2) | B site choke too strong | Single back entrance | Added a window | CONFIRMED (press) | At least 3 approaches per objective | GAME-050 |

---

## 5. Roblox and mobile translation notes (cross-cutting)

1. **Streaming is the backbone.** Set `Workspace.StreamingEnabled` and `StreamOutBehavior = Opportunistic` (the docs recommend it for memory). Export TITAN tiles as `Atomic` Models so a building never half-loads. Mark only the region-apex landmark proxies and the terrain silhouette proxies `Persistent` (GAME-105, GAME-106, GAME-107).
2. **The default `StreamingTargetRadius` is 1024 studs.** How many metres that covers depends on TITAN's metre-to-stud conversion, which is not decided in this document. Whoever owns the scale decision must convert the 8 km world and the streaming radii in one place. INFERRED: an 8 km world is many times wider than the default target radius, so the distance-proxy layer is mandatory, not optional.
3. **There is no engine HLOD for custom worlds.** Blender must export (a) the detailed tile, (b) a merged low-poly proxy per tile, and (c) a region silhouette mesh. Interiors and underground spaces are excluded from proxies, as UEFN advises for the same reason (GAME-010).
4. **Destruction = state, not physics.** Following THE FINALS, BF6 and Teardown, the server owns breakable state and clients swap meshes and spawn local debris that is never gameplay-relevant (GAME-017, GAME-030, GAME-092).
5. **Moving platforms (train, lift, ferry).** One server-owned train with client interpolation. Test boarding and shooting from it early; Urzikstan's train shows the payoff (GAME-032), but desync is an INFERRED risk on Roblox.
6. **Floating-point distance from origin.** INFERRED: a world this size puts players thousands of studs from the origin. Verify physics and camera precision at the world corners in the first graybox. No Roblox source was checked for this in this pass.

---

## 6. What TITAN will NOT copy (originality guard)

TITAN borrows **principles** (density budgets, lanes, landmarks, streaming) and never borrows **expression**. Concretely:

| Do not copy | Examples (other studios' property) | TITAN does instead |
|---|---|---|
| Map names, place names, region names | Erangel, Verdansk, Urzikstan, Al Mazrah, Altis, Chernarus, Tilted Towers, Pleasant Park, World's Edge, Storm Point, Night City, Los Santos, Villedor, City 17 | A TITAN naming bible of fictional places, run through a search check that no well-known game location shares the name |
| Branded mechanic names | Levolution, Gulag, Buy Station, Dark Zone, Runner's Vision, RealBlast, Havoc Warfare, Breakthrough, Rush, Conquest | Original names (for example "region event", "recall duel", "supply depot", "quarantine sector") |
| Map layouts and silhouettes | Dust2's lane geometry, Erangel's coastline, Altis' island shape, the Citadel tower, Verdansk's dam/stadium/airport arrangement | Lane *diagrams* derived from TITAN's own POIs. A layout check overlays each TITAN POI plan on well-known maps to catch accidental lookalikes |
| Real cities traced 1:1 | GTA's LA, Watch Dogs' SF, The Division's Manhattan, Hell Let Loose's battlefields | Fictional geography; real places only as *pattern* references (as Rockstar's art director describes, GAME-070) |
| Signature colour languages | Mirror's Edge red path, Warzone UI conventions | TITAN's own affordance colour and icon set, chosen for colour-blind readability |
| Assets, textures, sounds, fonts, logos | Any ripped or traced asset | Everything authored in Blender or from licensed sources recorded in the asset register |
| Story, factions, characters | Any franchise lore | TITAN's own lore |
| Monetisation or meta loops lifted wholesale | Specific battle-pass or extraction economies | Designed from TITAN's own mode goals |
| "128 players on the full map" as a default | The BF2042 launch configuration | Mode boundaries plus a density budget (principle 1) |

Rule of thumb: if a player could name the game TITAN copied from a screenshot or a sentence of the rules, it is too close.

---

## 7. Coverage matrix

**R** = researched with at least one usable source · **P** = partial (excerpt only, or the topic is only touched) · **N** = searched but not found, or not applicable / not researched this pass.

| Game | World design | Scale | Interiors | Underground | Vehicles | Destruction | Streaming | Weather |
|---|---|---|---|---|---|---|---|---|
| Battlefield 3 | N | N | N | N | N | P | N | N |
| Battlefield 4 | P | N | N | N | N | R | N | P |
| Battlefield 1 | P | N | N | N | P | P | N | R |
| Battlefield V | N | N | N | N | N | R | N | N |
| Battlefield 2042 | R | R | N | N | P | N | N | N |
| Battlefield 6 | R | R | N | N | P | R | N | N |
| Warzone | R | R | N | N | R | N | N | N |
| DMZ | P | N | P | R | N | N | N | N |
| Counter-Strike | R | P | N | N | N | N | N | N |
| Valorant | R | N | N | N | N | N | N | N |
| Rainbow Six Siege | P | N | R | N | N | R | N | N |
| Escape from Tarkov | R | P | N | N | N | N | P | N |
| PUBG | R | R | P | N | P | N | N | N |
| Fortnite / UEFN | P | N | P | N | N | N | R | N |
| Apex Legends | R | P | N | N | N | N | N | N |
| THE FINALS | P | N | N | N | N | R | N | N |
| Titanfall 2 | R | N | N | N | N | N | N | N |
| Delta Force | P | P | N | N | P | N | N | N |
| Arma 3 | P | R | N | N | N | N | N | N |
| Squad | P | R | N | N | P | N | N | N |
| Hell Let Loose | R | N | N | N | N | N | N | N |
| Insurgency: Sandstorm | N | N | N | N | N | N | N | N |
| Ghost Recon Wildlands | R | P | N | N | N | N | N | N |
| DayZ | P | R | N | N | N | N | N | N |
| Rust | R | R | N | N | N | N | N | N |
| GTA V | R | P | N | N | N | N | N | N |
| Red Dead Redemption 2 | R | N | N | N | N | N | N | N |
| Cyberpunk 2077 | R | N | P | N | N | N | P | N |
| Watch Dogs 2 | R | P | N | N | N | N | N | N |
| Far Cry series | R | N | N | N | N | N | N | N |
| Dying Light 1/2 | R | N | N | N | N | N | N | N |
| Metro Exodus | R | N | N | N | N | N | N | N |
| S.T.A.L.K.E.R. 2 | R | R | N | N | N | N | P | N |
| The Division 1/2 | R | N | N | N | N | N | N | N |
| Half-Life 2 | R | N | N | N | N | N | N | N |
| Mirror's Edge / Catalyst | R | N | N | N | N | N | N | N |
| Teardown | N | N | N | N | N | R | N | N |
| Microsoft Flight Simulator | R | N | N | N | N | N | N | N |
| Cities: Skylines 1/2 | R | N | N | N | R | N | N | N |
| Ghost of Tsushima (craft source) | R | N | N | N | N | N | N | N |
| Marvel's Spider-Man (craft source) | P | N | N | N | N | N | P | N |
| Horizon Zero Dawn (craft source) | R | N | N | N | N | N | P | N |

General craft and engine sources: Disneyland weenies (GAME-098), Ghost of Tsushima landmark taxonomy (GAME-097), Ubisoft 360 approach (GAME-079), Outer Worlds 2 POI talk (GAME-099), UE World Partition, HLOD and navmesh (GAME-008 to GAME-011), UEFN streaming (GAME-010), Epic City Sample (GAME-103, GAME-104), Guerrilla procedural placement (GAME-100), Insomniac Spider-Man talks (GAME-101, GAME-102), Roblox streaming docs (GAME-105 to GAME-107).

## 8. Known gaps (for the next research pass)

- **Not covered:** Watch Dogs: Legion, Ghost Recon Breakpoint, Fortnite island size, Hell Let Loose map size, GTA V official area, Apex absolute map sizes, Tarkov per-map sizes.
- **Weather** is documented only for Battlefield 1.
- **Interiors, underground and vehicles** are thin across the board. DMZ's Koschei Complex is the one underground source.
- **Excerpt-only official pages:** these could not be opened (HTTP 403/404) and should be re-fetched before anyone quotes them: GAME-014 (EA 2042 next-steps), GAME-040 (Fortnite deep dive) and GAME-098 (Disneyland talk).
- **Conflicting Verdansk size:** 9 km² vs 5.84 km². Treat both as unverified.
