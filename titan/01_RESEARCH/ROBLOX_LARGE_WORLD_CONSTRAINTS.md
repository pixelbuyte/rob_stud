# Roblox large-world constraints (PROJECT TITAN)

Research date: 2026-12-01 (all sources accessed this date). Source IDs refer to `titan/02_SOURCE_LIBRARY/sources_roblox.csv`.

Planned world: 8 x 8 km at 3.57 studs/m = 28,560 studs per side, about +/-14,300 studs from origin on X and Z. **The corners are about 20,200 studs from origin** (sqrt(2) x 14,300). That radial figure is the one that matters for float precision.

Reliability classes:
- **OD (Officially documented):** create.roblox.com docs, engine API reference, or an official Roblox announcement or newsroom post.
- **CD (Community-documented):** DevForum threads, including staff replies inside bug threads, wikis and third-party coverage.
- **TI (Technically inferred):** worked out from documented facts. The working is shown.
- **UV (Unverified):** seen only in a search snippet or a single secondary source, and not confirmed.

---

## 0. Key numbers

| Figure | Value | Source | Class |
|---|---|---|---|
| StreamingMinRadius default | 64 studs | RBX-001, RBX-002 | OD |
| StreamingTargetRadius default | 1024 studs | RBX-001, RBX-002 | OD |
| Documented min/max for either streaming radius | None published | RBX-001, RBX-002 | OD (absence) |
| StreamOutBehavior values | Default(0), LowMemory(1), Opportunistic(2). Docs say LowMemory is the default and Opportunistic is recommended | RBX-001, RBX-006 | OD |
| StreamingIntegrityMode values | Default(0), Disabled(1), MinimumRadiusPause(2), PauseOutsideLoadedArea(3). Docs recommend PauseOutsideLoadedArea | RBX-001, RBX-003 | OD |
| ModelStreamingMode values | Default(0), Atomic(1), Persistent(2), PersistentPerPlayer(3), Nonatomic(4) | RBX-005, RBX-001 | OD |
| Model.LevelOfDetail values | Automatic(0), StreamingMesh(1), Disabled(2), SLIM(4) | RBX-004, RBX-008 | OD |
| How far SLIM / StreamingMesh can render | Hard limit at about 10x StreamingTargetRadius (staff, Jul 2026) | RBX-012 | CD (staff reply) |
| Load cost of extra replication foci | 1 player with 9 moving foci is about the server load of 10 players | RBX-001 | OD |
| Float-precision note in docs | FallenPartsDestroyHeight is clamped to +/-50,000 because parts "do not simulate or render properly at a great distance from the origin" | RBX-002 | OD |
| Where precision jitter becomes visible | "around 10,000 studs" (2018); scoped/zoomed jitter reported at about 1,400 to 3,900 studs (2024); staff call close-zoom jitter far from origin "expected" | RBX-028, RBX-029 | CD |
| float32 step size at 8,192 to 16,384 studs | 2^-10 = 0.00098 studs | arithmetic | TI |
| float32 step size at 16,384 to 32,768 studs (our corners) | 2^-9 = 0.00195 studs | arithmetic | TI |
| Terrain MaxExtents | +/-32,000 cells = +/-128,000 studs per axis | RBX-031 | OD |
| Terrain voxel size | 4 x 4 x 4 studs; read/write resolution must be 4 | RBX-031 | OD |
| ReadVoxels / WriteVoxels region cap | 4,194,304 voxels per call | RBX-031 | OD |
| Custom terrain materials (Expanded Terrain) | Up to 62 paintable materials. Off by default, enabled per place | RBX-032 | OD |
| WaterWaveSize / WaterWaveSpeed range | 0 to 1 studs / 0 to 100 | RBX-031 | OD |
| Place file size cap | 100 MB (104,857,600 bytes). Save or publish may fail above it | RBX-055 | OD |
| Triangle cap per mesh | 20,000 triangles; the importer auto-simplifies anything above it | RBX-018, RBX-025, RBX-026 | OD |
| Why the cap is 20k | 16-bit index limit (staff, 2023); a request to raise it is still open in May 2026 | RBX-025, RBX-027 | CD |
| BasePart / MeshPart size per axis | 0.001 to 2048 studs | RBX-022 | OD |
| RenderFidelity=Automatic detail bands | Under 250 studs Highest, 250 to 500 Medium, 500 and over Lowest | RBX-020, RBX-021 | OD |
| Maximum texture resolution | Up to 4096 x 4096. Suggested sizes: 256 for 5x5-stud objects, 512 for 10x10, 1024 for 20x20 | RBX-024 | OD |
| Texture memory guidance | 1024² uses 4x the memory of 512². Most images need at most 512²; minor images under 256² | RBX-014 | OD |
| Texture streaming low-end tier | Low-end = under 3.5 GB device memory. Low-end Android has 4K textures disabled | RBX-057 | OD (announcement) |
| Texture streaming effect, Modern City template | Texture memory 280 MB down to 155 MB; download 236 MB down to 110 MB | RBX-057 | OD (announcement) |
| Example render budget for a baseline device | Below 1,000 draw calls and 1,000,000 triangles | RBX-015 | OD |
| Frame budget | 16.67 ms at 60 FPS | RBX-015, RBX-016 | OD |
| Draw distance at lowest quality level | Design doc: "at least 500 studs". RDC26: low-end Android at quality 1 is 200 today, minimum rising to 500 in late 2026 | RBX-015, RBX-058 | OD (the two sources conflict) |
| Server memory cap | 6.25 GiB + 100 MiB x largest number of connected players; keep usage under 50% | RBX-016 | OD |
| Players per server | No official number found. Community reports 200 without beta access; 700 beta allow-list (closed) | RBX-045, RBX-046, RBX-047 | CD |
| Remote rate limit | About 500 requests/s per client, shared across remotes of the same type | RBX-049, RBX-050 | OD |
| UnreliableRemoteEvent payload | Events over 1000 bytes are dropped | RBX-050 | OD |
| Maximum light Range | 120 studs for Point, Spot and Surface lights | RBX-036 | OD |
| Shadows by quality level | Shadow quality degrades and shadows switch off below quality level 4 | RBX-014 | OD |
| Lighting voxel size | 4 x 4 x 4 studs | RBX-036 | OD |
| Physics stepping | Adaptive at 60, 120 or 240 Hz; Fixed mode is 240 Hz | RBX-014 | OD |
| Sleep thresholds | 0.33 studs/s linear, 0.42 rotational; collision above 1 stud/s wakes an assembly | RBX-044 | OD |
| EditableMesh limit | 60,000 vertices and 20,000 triangles | RBX-052 | OD |
| EditableImage limit | 1024 x 1024 maximum | RBX-053 | OD |
| Open Cloud asset upload | 20 MB per call. Model formats: .fbx, .gltf, .glb, .rbxm, .rbxmx. Images must be under 8000 x 8000 | RBX-051 | OD |
| SLIM sample scene (instance streaming + SLIM) | Instances 159,745 to 92,536; triangles 20M to 3.35M; draw calls 2,402 to 1,454 | RBX-011 | OD (newsroom) |

---

## 1. Instance streaming (StreamingEnabled)

### How it works (OD, RBX-001)
- `Workspace.StreamingEnabled` is on by default in new places and cannot be set from a script.
- Only Workspace descendants are streamed. **Anything in ReplicatedStorage or ReplicatedFirst replicates to every client at join**, and those instances get no atomic handling. The improve-performance guide repeats that everything in ReplicatedStorage loads before play (RBX-014).
- At join, non-BasePart instances in Workspace replicate immediately. Deferred until eligible: BaseParts (Parts and MeshParts), Atomic/Persistent/PersistentPerPlayer models, Nonatomic models when `ModelStreamingBehavior = Improved`, and their descendants.
- **Stream-out:** the farthest regions leave first. Nothing inside StreamingMinRadius ever streams out. A streamed-out instance is parented to nil, not destroyed. Local-only property changes can be lost when it streams back in. Instances created by client scripts are exempt unless they are parented under a server-created instance.
- **Assemblies:** a physical (unanchored) assembly streams in as a whole, including its constraints and attachments. For anchored assemblies, only the parts inside the radius stream in. An assembly does not stream out until all its parts are eligible. The docs warn: "Avoid creating moving assemblies with unnecessarily large numbers of instances" (network and CPU spikes).
- **Terrain is streamed.** `Player:RequestStreamAroundAsync` "requests that the server stream to the player regions (parts and terrain)" (RBX-007). Distant terrain can stay visible when not streamed, if level of detail is configured (RBX-001).
- **What is not streamed:** ReplicatedStorage and ReplicatedFirst content, which is always replicated. Non-BasePart instances in Workspace are sent at join, for example scripts, folders and values outside a model with parts. A Model with no BasePart descendants is never streamed out. On the server the whole DataModel stays resident; streaming is server-to-client only. The last point is TI: the server owns all state, so server memory has to hold the entire world.

### Radii (OD, RBX-001 and RBX-002)
- `StreamingMinRadius` defaults to 64 studs. Content inside it streams at highest priority and never streams out. Raising it costs client memory and server bandwidth.
- `StreamingTargetRadius` defaults to 1024 studs. It is the maximum stream-in distance and also the "maximum distance at which players see full detail". The engine may keep content beyond it if memory allows.
- Target must be larger than Min. Equal values leave no buffer and can cause network pauses.
- **No documented minimum or maximum for either radius.** A 2017 staff note said the search happens in 64-stud increments; that is historical (CD). One community post advises keeping the min radius under 1024. Another reports that a large min radius makes all replication slow down sharply (RBX search results, UV).
- Radii are world-wide. **They cannot be set per player or per device.** That is an open feature request: Car Crushers 2 reported 21,014 parts within 750 studs inside its central building and asked for per-player radii (RBX-060, CD). The 2023 "Updates to Streaming Enabled" post lists per-model and per-player radius controls as "under research", not committed (RBX-013, OD).

### StreamOutBehavior (OD, RBX-001 and RBX-006)
- `LowMemory` (the documented default) only streams out beyond the min radius when memory is low.
- `Opportunistic` (recommended) removes content beyond the target radius even without memory pressure. It "significantly reduces memory usage and helps prevent out-of-memory crashes".
- The enum also has a `Default` (0) value with no description.

### StreamingIntegrityMode (OD, RBX-001 and RBX-003)
- Values: Default, Disabled, MinimumRadiusPause, PauseOutsideLoadedArea. The docs recommend PauseOutsideLoadedArea, which pauses the game if the player enters an area that has not streamed in.
- `Player.GameplayPaused` exposes the pause state. `GuiService:SetGameplayPausedNotificationEnabled(false)` lets you replace the default pause modal.
- The enum page has no descriptions for MinimumRadiusPause. Judging by its name, it pauses only while the min radius is incomplete (TI).

### Model streaming (OD, RBX-001, RBX-005, RBX-008)
- `Workspace.ModelStreamingBehavior`: `Legacy` (default) sends the model container and its non-part children at join. `Improved` (recommended) sends a model with parts when any part is eligible and removes it with its last part. Models without parts replicate soon after join.
- `Model.ModelStreamingMode`:
  - **Nonatomic:** the documented default. The enum also has `Default`(0); the guide does not describe a separate behaviour for it.
  - **Atomic:** all initial descendants stream in together when one part is eligible, and the model streams out only when every part is eligible. Clients can `WaitForChild` the model.
  - **Persistent:** sent once soon after join, before `Workspace.PersistentLoaded`. Never streamed out. The docs say to use it for "rare cases", and the improve-performance guide says to use fewer Persistent models (RBX-014).
  - **PersistentPerPlayer:** persistent for players added with `Model:AddPersistentPlayer()`, atomic for everyone else.
- Only change ModelStreamingMode in Studio or in server Scripts, never in LocalScripts.

### Level of detail: StreamingMesh and SLIM
- `Model.LevelOfDetail` values are Automatic, StreamingMesh, Disabled and SLIM (RBX-004). StreamingMesh renders a "lower resolution imposter mesh" outside the streaming radius: coloured, coarse and untextured. Imposter and composite meshes have no physics, collision or raycasts (RBX-008, OD).
- **SLIM** (Scalable Lightweight Interactive Models) is in client beta since Oct 2025 and is planned to replace StreamingMesh (RBX-010, OD). Cloud transcoding merges parts into fewer draw calls and generates mesh and texture LODs. Details from RBX-009 (OD):
  - Requires StreamingEnabled, a place saved to Roblox, and Team Create. It does not work in local .rbxl files.
  - Static models only. Runtime changes and animated models are not supported, and models containing a Humanoid are excluded.
  - Folders are ignored; group parts into Models (RBX-010).
  - Four zones: full instances near the player, a composite used when cheaper, streamed-out but SLIM rendered, and finally not rendered.
  - Known issues: missing PartOperation (CSG) geometry, z-fighting (separate overlapping parts by about 0.01 studs), and texture shifts on Roblox materials. Use SurfaceAppearance on important surfaces.
- **Far render limit:** a staff reply (gumziii, 2026-07-29) says "We have a hard limit at ~10x of the streaming target radius for SLIM... also existed for StreamingMesh" (RBX-012, CD). With Target 1024 that puts the SLIM horizon at about 10,240 studs (TI).
- SLIM does not affect terrain streaming. A beta thread reply says "SLIM unfortunately won't affect Terrain Streaming at this time" (search snippet, UV).
- Newsroom sample scene: instances 159,745 to 92,536, triangles 20M to 3.35M, draw calls 2,402 to 1,454. A car went from 112 meshes and 24 textures to 1 mesh and 4 textures (RBX-011, OD).
- **Harmony** monitors memory, GPU, CPU and bandwidth every frame and scales instance and asset streaming per device (RBX-011, RBX-057, OD). This is the engine's own per-device tiering; developers cannot set it.

### RequestStreamAroundAsync, ReplicationFocus and predictive streaming (OD, RBX-007, RBX-001)
- `Player:RequestStreamAroundAsync(position, timeOut)` streams parts and terrain around a point ahead of a teleport. The parameter table lists a default timeout of 0, but the text says that without a value "the timeout is effectively infinite". The engine abandons all requests when the client is low on memory.
- `Player.ReplicationFocus` should be set on the server only. When nil, the focus is the character's PrimaryPart. Setting it does not change network ownership.
- `Player:AddReplicationFocus(part)` and `RemoveReplicationFocus` add extra foci, which use the same radii. The cost is about 1 player per focus. Too many foci limit how far the engine can adapt to memory pressure and raise the chance of the OS killing the client.
- Client-side physics, including prediction and resimulation, only runs in streamed areas.
- `Workspace.PredictiveStreamingMode = Enabled` is opt-in ("Default currently behaves like Disabled"; RBX-002). It pre-fetches spawn locations after death and the CFrame-return point. It is skipped on resource-constrained clients.

### Client memory behaviour
- OD: streaming lets games run on devices with less memory. Opportunistic stream-out reduces memory and OOM crashes. Larger radii need more memory. Low-end mobile has "severe memory limitations" and can crash from out-of-memory errors. Studio's device emulator is not accurate for memory, because Studio runs both server and client (RBX-001, RBX-015).
- OD: watch crash rates above 2 to 3%, and the GraphicsMeshParts, GraphicsTexture and Sounds categories under PlaceMemory (RBX-016). Full category list in RBX-017.
- No device memory ceiling is published (OD absence, RBX-016, RBX-017). The only official memory threshold found is the 3.5 GB split between low-end and high-end mobile used by texture streaming (RBX-057).
- CD: mobile clients can crash "if the memory limit is exceeded faster than the client can stream out to reclaim memory". On Car Crushers 2, TargetRadius 64 improved mobile performance up to 3x, while 1024 "consumed too many resources on mobile" (RBX-060, plus search results).

### Debugging (OD, RBX-001)
- Open the Network Stats overlay with Shift+F3 in a live experience, or Shift+Ctrl+F3 in a Studio playtest. Press Shift+1 to cycle to the Streaming panel.
- SLIM: Developer Console > DebugVisualizations > SlimTintMode, plus Studio's TranscoderStatus visualization (RBX-009).

---

## 2. Coordinate precision far from origin

- **OD:** the FallenPartsDestroyHeight property is clamped to +/-50,000 "because BaseParts do not simulate or render properly at a great distance from the origin due to floating point inaccuracies" (RBX-002). This is the only official precision statement found. **There is no documented maximum world size** apart from the terrain extent of +/-128,000 studs (RBX-031) and the 2048-stud per-part size cap (RBX-022).
- **CD: where the problems start:**
  - "It usually becomes noticeable around 10,000 studs from the origin." Beyond 1,000,000 studs "things get crazy" (2018; RBX-028).
  - 2024 bug: parts and walls shake when the camera rotates, especially through a **first-person gun scope**, at about 3,870 studs from origin. Another user reported it at about 1,400 to 3,000 studs with zoom (RBX-029).
  - Roblox staff (SubtleTrash) reproduced it and said this "is to be expected when one is zoomed in that close to an object that is that far from the origin". Staff (tnavarts) added that "a mesh origin which is highly offset" adds floating-point error (RBX-029).
  - A 2025 thread (unconfirmed staff reply, search snippet) says fixing the underlying float limitation is "not something we are actively working on at this time" (UV).
  - Community workaround: origin shifting, which Roblox does not provide (RBX-028, RBX-030).
- **TI: float32 arithmetic.** float32 has a 24-bit significand, so the spacing between values is 2^(e-23):
  - 4,096 to 8,192 studs: 0.00049 studs
  - 8,192 to 16,384 studs: 0.00098 studs (the X/Z edges of TITAN at 14,300)
  - 16,384 to 32,768 studs: 0.00195 studs (TITAN corners at about 20,200 studs)

  These steps are far below anything a player would notice in movement (0.002 studs is about 0.5 mm at 3.57 studs/m). The visible symptoms come from rendering transforms with a narrow FOV, skinned or animated avatars (CD: "Avatar becomes distorted farther from (0, 0, 0)" thread, search snippet), and meshes whose vertices sit far from their own pivot.
- **TI: consequence for TITAN.** At +/-14,300 studs on the axes and 20,200 at the corners, we are beyond the commonly cited 10k "noticeable" line. Our FPS uses scopes, which is exactly the case staff called expected. Origin shifting is impractical in a server-authoritative multiplayer FPS, because the server and all clients share one coordinate frame. This needs a Studio test (Section 11).

---

## 3. Terrain

- **Size and API limits (OD, RBX-031):**
  - Voxels are 4 x 4 x 4 studs. MaxExtents is +/-32,000 cells, which is +/-128,000 studs per axis.
  - `ReadVoxels`, `WriteVoxels`, `ReadVoxelChannels` and `WriteVoxelChannels`: "the region cannot exceed 4,194,304 voxels", and resolution must be 4.
  - CD: the cap is a volume, so any shape works, for example 1024 x 256 x 1024 voxels (search snippet).
  - TI: one call can cover a 512 x 512-stud footprint (128 x 128 cells) 1024 studs tall (256 cells), since 128 x 128 x 256 = 4,194,304.
- **TI: voxel scale of TITAN.** 28,560 / 4 = 7,140 cells per side, about 51 million columns. At a 64-cell (256-stud) vertical band that is about 3.3 billion cells, though most are empty air.
- **Place size risk (CD + TI):** an Oct 2026 bug report says a new terrain island about 7,000 studs wide added about 20 MB to the place file (65 MB to 80 MB). StreamingEnabled was on, server boot took 3 to 4 minutes, and no root cause was confirmed (RBX-034). Our area is about 16.6x the area of a 7,000-stud square. Naive scaling would exceed the 100 MB place cap (RBX-055) under the old terrain backend (TI, low confidence). Staff in the same thread: "The new terrain should have better performance and less memory overhead" (RBX-034, CD).
- **Expanded Terrain (OD, RBX-032):**
  - Off by default and enabled per place. It swaps the backend and requires a reopen.
  - Up to 62 custom materials, each with a colour and an optional MaterialVariant.
  - "Significantly reduces" terrain's share of place file size and improves streaming and load times. No numbers are given.
  - With a small streaming radius, features **thinner than 16 voxels may disappear** on clients. Thinning terrain saves little or no memory under Expanded Terrain.
  - Known issues: MaterialVariant physical properties are not respected; Team Create meshing bugs; heightmap and colormap imports behave differently.
  - UV: a single third-party blog (RBX-068) says the performance gains were Studio-only as of 2026-10-27, pending a client crash fix.
- **Water (OD, RBX-031):**
  - WaterWaveSize 0 to 1 studs maximum, WaterWaveSpeed 0 to 100.
  - WaterTransparency default 0.3, WaterReflectance default 1.
  - Swimming is a built-in Humanoid state: `HumanoidStateType.Swimming`, value 4 (RBX-066). The enum page has no description. That terrain water triggers swimming automatically is TI and common knowledge.
  - Wave height is capped at 1 stud, so ocean swell has to be faked with meshes (TI).
- **Materials (OD, RBX-033):**
  - 43 base materials.
  - A MaterialVariant can override a base material everywhere, terrain included (MaterialService overrides).
  - TerrainDetail customizes top, side and bottom faces.
  - Built-in materials use much less memory than custom textures (RBX-015).
- **Terrain LOD:** no official documentation of distances or algorithm. CD threads say LOD is "centered around your player not camera" and report pop-in and seams; lower streaming radii make terrain "glitch out" (search results). The Roblox terrain roadmap promised "Enhanced voxel terrain (Mid 2026): significantly increase scale, lower memory/storage" (UV, RBX-071 snippet). RDC26 lists further terrain improvements (scattering, splines, projected decals) for mid-2027 (RBX-058, OD).
- **Terrain vs MeshPart ground (TI plus partial OD):**
  - Terrain:
    - streams and has engine LOD
    - is occluded since June 2025 (RBX-056)
    - gives free swimming and water
    - is editable at runtime
    - costs file size and voxel memory, and is not yet covered by texture streaming ("coming next" for Terrain; RBX-057)
  - MeshPart ground:
    - each tile is capped at 2048 studs and 20k triangles
    - collision has to be authored
    - gets texture streaming and SLIM
    - needs about 200 or more tiles for 28,560² studs at 2048 studs per tile (TI: 14 x 14 = 196)
  - A Studio A/B test is needed.

---

## 4. MeshParts and assets

- **Triangle cap (OD):** "Individual meshes can not exceed 20,000 triangles" (RBX-018). The importer auto-simplifies anything over 20k (RBX-026, Nov 2022). glTF beta (May 2023): "The triangle limit is still 20k". Staff attributed it to 16-bit indices (RBX-025, CD). A May 2026 request to raise it shows it still applies (RBX-027, CD).
- **Other mesh limits:**
  - Vertex count: not documented for imported meshes (OD absence). EditableMesh is capped at 60,000 vertices and 20,000 triangles (RBX-052).
  - Per-axis size: 2048 studs (RBX-022, OD). An older staff post mentions a 2048-stud per-mesh limit for the importer (search snippet).
  - Rigging: at most 4 bone influences per vertex (RBX-018).
- **Import file size:** not officially documented for the Studio importer. Open Cloud allows 20 MB per call (RBX-051, OD).
- **CollisionFidelity (OD, RBX-020, RBX-014):**
  - Box: lowest memory; "generally safe" for small anchored parts.
  - Hull: convex hull.
  - Default: approximate concave shape.
  - PreciseConvexDecomposition: highest cost and longest compute time.
  - Tunable: has a CollisionPrecision slider.
  - Precise and Default are "generally more expensive".
  - For large, complex meshes, build collision from smaller Box-fidelity parts.
  - **Collision geometry stays in memory even with CanCollide off**, so also use Box or Hull fidelity on non-colliding meshes.
  - RDC26: an improved automatic collision-geometry algorithm with a debug overlay is due late 2026 (RBX-058).
- **CanCollide, CanTouch, CanQuery (OD, RBX-022, RBX-014):**
  - Turn all three off on parts that don't need them.
  - Turning off both CanTouch and CanCollide avoids part-to-part collision computation.
  - CanQuery only takes effect when CanCollide is also off.
- **RenderFidelity (OD):** Automatic is the default, with Highest under 250 studs, Medium from 250 to 500, and Lowest at 500 and beyond. Avoid Precise on many meshes; use Automatic or Performance (RBX-014, RBX-021).
- **DoubleSided:** "more performance intensive" (importer option, RBX-019, OD). Use it only for cards such as foliage.
- **Instancing and batching (OD, RBX-014):**
  - Identical meshes batch into one draw call only if the MeshId, the SurfaceAppearance or TextureContent, and the material are all identical.
  - **Upload each asset once and duplicate it in Studio.** Whole-scene imports can give identical meshes different IDs, which breaks batching.
  - Packages help avoid duplicate IDs (RBX-015).
  - Decals, textures and particles batch poorly.
- **SurfaceAppearance and PBR (OD, RBX-023, RBX-024):**
  - Maps: Color, Normal (**OpenGL tangent-space only**), Roughness, Metalness and Emissive mask.
  - Maximum texture size is 4096²; the guidance is 256, 512 or 1024 depending on object size.
  - Memory scales with pixel count, not file size (RBX-014).
  - Tinting a shared colour map through SurfaceAppearance.Color "does not affect performance".
  - Low-end Android disables 4K textures (RBX-057).
  - SurfaceAppearance generally cannot be changed by scripts at runtime.
  - The texture-specification page also says "Texture maps can be up to 1024x1024" in one place, which contradicts the 4096 line. Treat 1024 as the safe ceiling.
- **Texture streaming:** live and automatic since Dec 2025. It covers MeshPart, SurfaceAppearance, Texture, Decal, MaterialVariant and base materials. **Not yet** Terrain, TerrainDetail, ParticleEmitter, Sky, UI or SurfaceGui. EditableImage is not planned. Best practice is near-uniform texel density, with atlases only for textures seen together (RBX-057, OD).
- **EditableMesh and EditableImage (OD, RBX-052, RBX-053):**
  - EditableMesh: 60k vertices and 20k triangles. EditableImage: 1024² maximum.
  - Both have "strict client-side memory budgets" (no number given) and need "Allow Mesh / Image APIs" enabled.
  - They are not suitable as the world's base geometry (TI).

---

## 5. Performance budgets

- **Frame budget:** 16.67 ms at 60 FPS. The client defaults to a 60 FPS cap (up to 240 on Windows), and the server heartbeat is capped at 60 (RBX-015, RBX-016, OD).
- **Render example budget:** "below 1,000 draw calls and 1,000,000 triangles" on a chosen baseline device. The docs present this as an example, not a hard rule (RBX-015, OD).
- **Draw distance:** the design doc says at least 500 studs at the lowest quality and warns against designing around exact draw distances. RDC26 says low-end Android at quality 1 currently draws **200** studs, rising to a 500 minimum in late 2026 (RBX-015, RBX-058, OD). Treat 200 as the current worst case.
- **Part and instance counts:** **no official per-place limit or recommendation exists.** Reference points:
  - SLIM sample scene: about 160k client instances without SLIM, 92.5k with it (RBX-011, OD).
  - Car Crushers 2: 21k parts within 750 studs, which was too heavy on mobile at Target 1024 (RBX-060, CD).
- **Client memory:** no device ceiling is published. Use the 3.5 GB device-memory tier split (RBX-057) and keep the crash rate under 2 to 3% (RBX-016).
- **Server memory (OD, RBX-016):** "6.25 GiB + (100 MiB * largest_number_of_connected_players)". Keep usage under 50%. Memory is not released when players leave. A 2024 announcement called the cap "6.4GB today" and started experiments with a dynamic formula (RBX-048).
  - TI: 32 players gives 9.38 GiB, so about 4.7 GiB is usable at 50%. 64 players gives 12.6 GiB, about 6.3 GiB usable.
  - Because the server holds the whole world (Section 1), server memory caps the total size of the world.
- **Physics (OD):**
  - Stepping is adaptive at 60, 120 or 240 Hz (RBX-014).
  - Idle assemblies sleep: below 0.33 studs/s linear and 0.42 rotational, waking on collision above 1 stud/s (RBX-044).
  - Anchor anything that does not need simulation.
  - Search snippet (RBX-070): to anchor a whole assembly, anchor only its root part. "Anchoring all parts is actually less performant, as it creates more assemblies."
  - Keep constraints and joints per assembly low.
- **Players per server:**
  - The Players API documents no number (RBX-045, OD).
  - 700 was offered in a 2020 beta (RBX-046).
  - In May 2025 a community reply said the allow-list will not be expanded, and other threads cite "the hard limit of 200 players per server" for non-beta creators (RBX-047, CD).
  - Voice chat supports servers up to 100 (search snippet, UV).
- **Network:**
  - About 500 remote requests/s per client (RBX-049, RBX-050).
  - UnreliableRemoteEvent drops payloads over 1000 bytes.
  - No byte-per-second cap is documented; the old "50 KB/s" figure has been removed from the docs (CD).
  - Avoid per-frame remotes and server-side tweens, which replicate every frame (RBX-014).
- **Occlusion culling:** live on all platforms since 2025-01-27, and on terrain since 2025-06-23. It does not cull avatars, lights, VFX, UI or shadows. Small, highly detailed meshes are not used as occluders. Large unions may fail to occlude. On low-end Android, The Haunt's P50 frame time improved by about 28% (RBX-056, OD).

---

## 6. Lighting, atmosphere and weather

- **Lighting.Technology is deprecated** (OD, RBX-036, RBX-037). Since Unified Lighting went fully live on 2025-07-23 it is replaced by:
  - `LightingStyle`: Realistic or Soft
  - `PrioritizeLightingQuality`: whether lighting or view distance scales down first

  Mapping from the old setting: Future = Realistic + Prioritize on; ShadowMap = Soft + on; Voxel = Soft + off. Realistic + off is "Future" with a shorter shading distance.
- Light counts: no limit is documented on light count or shadow-casting lights (OD absence). Guidance from RBX-014:
  - Use fewer lights, with limited Range and Angle, and disable lights outside a room.
  - Turn off `Light.Shadows` where not needed, and turn off CastShadow on small or distant parts and on moving objects.
  - Shadows switch off below quality level 4.
- **Maximum local light Range is 120 studs** (RBX-036, OD). A forum user claimed 60 in early 2025; the current API page says 120.
- Voxel lighting cells are 4 x 4 x 4 studs. Objects must be larger than that to cast a realistic voxel shadow (RBX-036).
- **Time of day:** `ClockTime` runs 0 to 24, is script-driven and does not advance on its own. `GeographicLatitude` moves the sun and moon (RBX-035, OD).
- **Atmosphere:** Density, Offset, Haze, Glare, Color and Decay. A low Offset "blends distant objects into the sky for a seemingly endless and seamless open world" (RBX-040, OD). This is the main tool for hiding the streaming and SLIM horizon (TI).
- **Clouds:** must be parented under Terrain to render. Cover 0 to 1, plus Density and Color. They move with global wind (RBX-041, OD).
- **Weather:** no official weather system. The approach is Atmosphere and Clouds changes, ClockTime, client-side ParticleEmitters near the camera, and Sounds (TI). ParticleEmitter property changes can be expensive and particles batch poorly (RBX-014, OD).

---

## 7. Vehicles and movement in large worlds

- **Network ownership (OD, RBX-042):**
  - The server owns all parts by default, and automatic assignment moves unanchored parts to nearby clients.
  - For vehicles, the docs show assigning ownership to the occupant of the VehicleSeat with `SetNetworkOwner(player)` and returning to automatic when the seat is empty. Otherwise a passenger who sat down first can own the car.
  - Anchored parts are always server-owned.
  - "Roblox cannot verify physics calculations when a client has ownership", so validate positions on the server, which also matters for anti-cheat.
- **VehicleSeat:** "great for making simple vehicles". It only drives motors connected directly or rigidly to the seat, not through hinges. The API page lists no defaults and no deprecation (RBX-043, OD). For quality vehicles, use constraint-based rigs (CylindricalConstraint or HingeConstraint wheels with SpringConstraint suspension) driven by script. This is common practice and TI; no single official "vehicle guide" was fetched.
- **Streaming vs speed:**
  - OD: physical assemblies stream as whole units, and moving assemblies with many instances cause spikes (RBX-001). Client prediction only runs in streamed areas (RBX-001).
  - CD: aircraft at high speed outrun chunk loading and fall through or get stuck (search snippet, RBX-063). Vehicle streaming bugs have been reported and fixed over time.
  - TI, at 3.57 studs/m:

    | Vehicle | Speed | Studs/s |
    |---|---|---|
    | Car | 100 km/h | 99 |
    | Fast car | 150 km/h | 149 |
    | Helicopter | 250 km/h | 248 |

    With the default 64-stud min radius, a fast car crosses the guaranteed bubble in about 0.4 s. Mitigations:
    - a larger StreamingMinRadius
    - `AddReplicationFocus` on a server-moved part placed ahead of fast vehicles (about one player's worth of load per focus)
    - `RequestStreamAroundAsync` before teleports and spawns
    - `PredictiveStreamingMode = Enabled`
    - StreamingIntegrityMode set to MinimumRadiusPause or PauseOutsideLoadedArea, so vehicles pause instead of falling through

---

## 8. Large Roblox worlds: sourced examples

Only claims with a source are listed. No sourced technical breakdown was found for Jailbreak, Southwest Florida or Greenville; Greenville is only named as a "big map" in a forum post (search snippet).

| Example | Claim | Source | Class |
|---|---|---|---|
| Roblox "Mystery of Duvall Drive" showcase | Streaming on "with default settings". Hides the unloaded edge with nearby trees, hills and a winding drive. Storm and sky models are made big enough to sit inside the streaming distance. "Even some high-end phones may struggle to load all of our content at once" | RBX-059 | OD |
| Roblox Modern City template | Streaming on: join in about 1.4 s vs about 3 s with streaming off. Texture streaming cut texture memory from 280 to 155 MB | RBX-013, RBX-057 | OD |
| Roblox SLIM sample scene | Instances 159,745 to 92,536; triangles 20M to 3.35M; draw calls 2,402 to 1,454 | RBX-011 | OD |
| Car Crushers 2 | Dense central building plus an open driving island. 21,014 parts within 750 studs inside vs 2,887 outside. Asked for per-player radii. A reply reports Target 64 performing up to 3x better than 1024 on mobile | RBX-060 | CD |
| Emergency Response: Liberty County | Map "nearly double its size" in a 2026 remake. Patch notes mention only "Performance and memory improvements"; no streaming details | RBX-061 | CD |
| Blox Fruits | World split into three "Seas". NPCs teleport players between seas after level gates (e.g. level 700 for the Second Sea) | RBX-062 | CD |
| Blox Fruits | That each Sea is a separate Roblox place | not confirmed in fetched text | UV |
| Unnamed 7,000-stud terrain island (2026 bug) | About +20 MB place size and slow server boot with terrain plus streaming | RBX-034 | CD |
| Roblox docs on splitting places | If a place nears 100 MB, "split the experience into smaller places linked by teleports" | RBX-055, RBX-015 | OD |

---

## 9. Asset import pipeline

- **3D Importer (OD, RBX-019):**
  - Formats: .fbx, .obj, .gltf and .glb.
  - Bulk import queue with "Apply settings to all" and saved presets.
  - Defaults: Scale Unit = Studs, World Forward = Front, World Up = Top.
  - Toggles: "Import Only As Model" on, "Merge Meshes" off, "Set Pivot to Scene Origin" on, Anchored off, "Make Double Sided" off.
  - **glTF/GLB: each primitive becomes a MeshPart inside a nested Model. FBX puts the MeshPart directly in the top-level Model.**
  - "Import as Package" is an option.
  - No file-size or scene limit is documented. Older staff notes say there is no limit on total scene polygons or mesh count (search snippet).
- **glTF:**
  - Released after a May 2023 beta, which supported meshes and PBR; rigs and animation came later (RBX-025).
  - Relative texture paths failed in the beta. Embed textures in the .glb.
  - `.glb` is smaller as a binary file (search snippet).
- **Open Cloud Assets API (OD, RBX-051):**
  - Model uploads accept .fbx, .gltf, .glb, .rbxm and .rbxmx, up to 20 MB per call, and arrive as Model/MeshPart packages.
  - Only .fbx content can be updated in place.
  - Images must be under 8000 x 8000 and cannot be updated.
  - Audio has monthly quotas.
- **Packages (OD, RBX-054):**
  - Reusable versioned groups with AutoUpdate (applied when a place opens in Studio), nested packages, version diff and restore, and mass update across places.
  - Modified copies do not auto-update.
  - Recommended to avoid duplicate asset IDs, which hurt batching (RBX-015).
- **Known project quirk (memory file, internal):** this project already found that the importer rotates assets 180° and that uploads stall at about 24 files (`roblox-3d-import-workflow` memory). Keep the BLACKLINE GemMap preset and batch sizes.

---

## 10. Design implications for TITAN

Rules marked **[TI]** are recommendations from the evidence above and must be confirmed by the tests in Section 11.

### 10.1 World frame and origin
1. **Place the world origin at the map centre** and keep the +/-14,300 extent. Do not offset the map into one quadrant [TI].
2. **Put precision-sensitive play inside an 8,000-stud radius of origin.** That means scoped sniper lines, dense close-quarters areas and main points of interest. Put low-density terrain, coastline and boundary areas in the 10k to 14.3k band and corners, which reach about 20k. If the Section 11 scope test shows visible jitter at 14k or 20k, the fallback is to shrink the world scale (for example 3.0 studs/m gives +/-12,000; 2.5 gives +/-10,000), not origin shifting [TI, based on RBX-028/029].
3. **Mesh pivots must be local.** Blender exports must have vertices near each object's own origin (bottom-centre, as the existing BLACKLINE kit does). **Never** bake world-space positions into GLB vertices; staff named a highly offset mesh origin as an extra error source (RBX-029). Move chunks by setting their pivot, not by moving vertices.
4. Vertical: keep the playable Y range within about -500 to +3,000. FallenPartsDestroyHeight can be set anywhere within +/-50,000 (RBX-002) [TI].

### 10.2 Chunk grid
5. **Grid cell = 512 x 512 studs** (about 143 m), giving a 56 x 56 grid (3,136 cells) over 28,672 studs [TI]. Reasons:
   - It matches the RenderFidelity bands (250 and 500 studs).
   - One `WriteVoxels` call covers a full 512² cell up to 1024 studs tall (4,194,304-voxel cap).
   - Four cells fit inside the 2048-stud part-size cap.
   - About 13 cells fall inside a 1024-stud streaming circle (π·1024² / 512² ≈ 12.6).
6. A **district** is 4 x 4 cells (2048 studs, about 573 m), giving 14 x 14 districts. Use districts for authoring ownership, packages, and Blender files (one .blend per district) [TI].
7. Content is grouped as Models by building or prop cluster, **not one Model per chunk**. A whole-chunk Atomic model would stream all of it in as soon as one part is eligible [TI, from RBX-001 semantics].

### 10.3 Streaming settings (world-wide; per-device radii are not possible)
8. Baseline settings [TI, from RBX-001 recommendations]:

   | Setting | Value |
   |---|---|
   | StreamingEnabled | On |
   | ModelStreamingBehavior | Improved |
   | StreamOutBehavior | Opportunistic |
   | StreamingIntegrityMode | PauseOutsideLoadedArea, with a custom pause UI |
   | PredictiveStreamingMode | Enabled |

9. **Radii:**
   - StreamingMinRadius **128** for on-foot play; consider 192 if ground vehicles exceed about 120 studs/s.
   - StreamingTargetRadius **1024** (the default).
   - Do not go above 1024 until the Section 11 mobile memory test passes. Community evidence says 1024 is already heavy on mobile in dense areas (RBX-060).
10. **Device tiering is done by content density, not radii**, because Harmony scales per device automatically (RBX-011, RBX-057). Author density targets so that a low-end device (under 3.5 GB) holds the Min-radius content plus about 300 to 500 studs of Target content within memory [TI]:

    | Tier | Device | Expect | Design for |
    |---|---|---|---|
    | Low | Under 3.5 GB mobile | Harmony trims toward Min; draw distance can be 200 studs today | Silhouettes via SLIM/Atmosphere; no gameplay-critical sightlines beyond 200 studs on this tier |
    | Mid | 3.5 GB and up mobile | Close to Target 1024 | Sniper lanes up to about 800 studs |
    | High | PC / console | Full 1024 plus SLIM horizon | Up to about 10,240 studs SLIM horizon (10x Target, RBX-012) |

11. **Long sightlines and sniping:** full detail ends at Target (1024). Beyond that, only SLIM composites render, with **no collision or raycast** (RBX-008). Server hit validation still works, because the server has the full world, but clients cannot see small targets beyond about 1024. Design maximum engagement ranges of 800 studs or less (about 225 m) [TI].

### 10.4 Model streaming modes
12. **Atomic:** interactive buildings with doors and loot spawns, vehicles, capture points, scripted props that client code must see complete, and destructible sets. Keep each one under about 300 parts so streaming spikes stay small (RBX-001 warning) [TI].
13. **Persistent:** almost nothing. Allowed: a tiny marker-anchor model or two, and the global skybox and atmosphere rig if that is a Model. Map, objective and minimap data live as attributes or ReplicatedStorage data, not as Persistent geometry. **PersistentPerPlayer:** a squad's own deployable or rally point [TI].
14. **Nonatomic (default, with Improved behaviour):** static dressing, terrain props, fences, foliage clusters.
15. **LevelOfDetail = SLIM:**
    - Use on every static building shell, rock formation, bridge, tower and landmark Model.
    - Never on models with a Humanoid, animation, or runtime changes such as destructible or door-animated parts. Split those parts into a separate non-SLIM child Model.
    - Separate overlapping parts by at least 0.01 studs.
    - Avoid CSG in SLIM models.
    - Test only on a published place with Team Create on (RBX-009).

### 10.5 Collision fidelity policy [TI, from RBX-014/RBX-020]
16. **Visual meshes:** CanCollide off, CanTouch off, and CollisionFidelity Box (collision data is stored even when disabled).
    - CanQuery **on** only where the mesh is bullet-blocking cover. Bullets must hit what players see.
    - CanQuery **off** on foliage cards, trim and clutter.
17. **Gameplay collision:** use simple anchored Parts or proxy meshes on a `Collision` layer, with Box or Hull fidelity:
    - Box for walls, floors and crates.
    - Hull for convex rocks.
    - Default only for walkable organic meshes that are not convex.
    - PreciseConvexDecomposition is **banned** except for at most 1 hero mesh per district, with sign-off.
18. Large terrain-like meshes, such as cliffs over 200 studs, are split into Hull pieces. Never use one Precise mesh.
19. Anchor everything static. For physics props, anchor only the root of an assembly that must stay still (RBX-070). Limit unanchored physics props to about 50 or fewer awake per district [TI].

### 10.6 Triangle, draw-call and texture budgets
These follow from the official example of 1,000 draw calls and 1M triangles on screen (RBX-015). With about 13 cells inside Target and LOD falling off at 250 and 500 studs, the per-cell budgets are [TI]:

20. **Per mesh:** at most 20,000 triangles (hard cap). Author to 10k or less for repeated kit pieces.
21. **Per 512² cell, full-detail authoring budget:** at most 150k triangles, at most 120 unique (non-batching) draw items, and at most 1,500 BaseParts (MeshParts plus collision Parts).
22. **Per hero building:** at most 60k triangles total over at most 8 meshes, and at most 4 texture sets. **Per standard building:** at most 25k triangles and at most 2 texture sets. **Per prop:** at most 2k triangles, Box collision.
23. **Textures:**
    - 512² is the default.
    - 1024² only for surfaces 20 studs or larger, or for hero assets.
    - 256² for small props.
    - **No 4K textures**: they are disabled on low-end Android (RBX-057) and use 16x the memory of 1024².
    - Prefer shared trim sheets and tileable MaterialVariants, plus SurfaceAppearance.Color tinting.
    - Normal maps must be OpenGL convention.
    - Keep texel density near-uniform (about 64 to 128 px per stud for near-camera surfaces).
24. **Batching:** every repeated kit mesh is uploaded **once**, published as a Package, and duplicated. No whole-district scene imports; they create duplicate MeshIds (RBX-014).
25. Transparency only at 0 or 1, except glass and VFX, to avoid overdraw (RBX-015).

### 10.7 Instance and memory budgets
26. **Whole world, server side:** target at most 600k total Workspace instances at launch. Measure server memory against the formula (RBX-016) and stay under 50%. At 32 players that leaves about 4.7 GiB of working set [TI].
27. **Client in a dense area (inside Target):** at most 40k BaseParts and at most 90k instances. That is comparable to the SLIM sample's 92.5k after optimization (RBX-011) [TI].
28. **ReplicatedStorage stays small:** map data tables only, no geometry. Use ServerStorage for spare models (RBX-014, RBX-015).
29. **Place file:** stay at 70 MB or less, leaving headroom under the 100 MB cap (RBX-055). If terrain plus meshes exceed this, choose between:
    - (a) Expanded Terrain only (smaller files, RBX-032)
    - (b) MeshPart ground with terrain only for water and shorelines
    - (c) splitting into teleport-linked places (a last resort, since it breaks one-server open world)

### 10.8 Lighting [TI, from RBX-014/RBX-036/RBX-037]
30. LightingStyle Realistic, with PrioritizeLightingQuality chosen by A/B test on mobile. Day and night by tweening ClockTime on the server, or by a replicated time value that clients apply locally.
31. Local lights: Range 120 studs or less (hard cap). **Shadows on at most about 4 lights within any 256-stud area.** All other lights have Shadows off. Street lights and interior fill have no shadows. Cull lights by distance or room on the client.
32. Use Atmosphere Density and Offset to blend the 1024-stud streaming edge and the SLIM horizon. Weather comes from client-side particles near the camera only.

### 10.9 Vehicles [TI, from RBX-001/RBX-042]
33. When a driver sits, the server calls `SetNetworkOwner(driver)` and validates speed and position server-side.
34. Each vehicle is one Atomic model with at most 60 parts and at most 15 constraints.
35. Speed caps: ground vehicles 150 studs/s or less (about 150 km/h). Air vehicles 250 studs/s or less, and they also get a server-managed `AddReplicationFocus` part placed about 400 studs ahead along velocity (counts as one extra player of server load). Total extra foci per server is at most 8.
36. Call `RequestStreamAroundAsync` before every spawn, deploy and fast-travel teleport.

### 10.10 Import pipeline
37. Blender exports GLB with 1 unit = 1 stud, Z up, local pivots, embedded textures, and at most 20k triangles per mesh primitive. One GLB per kit module or building; never a whole district.
38. Remember the importer behaviour: each GLB primitive becomes a MeshPart in a nested Model. Keep one material per mesh object to avoid multi-primitive splits.
39. For bulk work, use Open Cloud uploads (20 MB per file) or the Studio queue in batches of at most 24 (project memory). Version everything as Packages.

---

## 11. Open questions and required Studio tests

1. **Precision at range, with scopes:** place the current BLACKLINE rifle and scope rig, an R15 avatar and a wall kit at (0,0,0), (8000,0,0), (14300,0,0) and (14300,0,14300). Record jitter while scoped and while strafing, and check animation and avatar distortion and raycast hit consistency. This decides whether 3.57 studs/m stands.
2. **Terrain scale and place size:** fill one 2048² district with Expanded Terrain, using our planned height and material mix. Measure the place file delta, server boot time and the TerrainVoxels / GraphicsTerrain memory. Extrapolate x196 against the 100 MB cap and server memory.
3. **Terrain vs MeshPart ground A/B** on the same district: client memory, draw calls and frame time on a low-end Android (under 3.5 GB) and an iPhone.
4. **Streaming radii sweep** (Min 64/128/192, Target 512/768/1024) on a low-end phone in the densest district. Use the Shift+F3 streaming panel and the Developer Console memory tab. Pass criteria: no OOM in 20 minutes, P50 frame time 33 ms or less.
5. **SLIM verification:** does it work with our kit buildings, and at what distance? Is the 10x Target horizon real on mobile? Check transcoder status and z-fighting.
6. **Vehicle streaming:** drive at 150 and 250 studs/s across districts on low-end mobile with each integrity mode. Count pauses and fall-throughs, with and without a forward replication focus.
7. **Server memory and instance ceiling:** what is the real server memory per 100k instances of our kit? What is the server CPU heartbeat with 32 and 64 players spread across the map?
8. **Player cap:** confirm in the Creator Dashboard what maximum this experience can actually set (200?).
9. **Expanded Terrain client status:** confirm on the DevForum launch thread (Nov 2026) whether its performance improvements are live in the client, or still Studio-only as one secondary blog claims (RBX-068).
10. **Mesh triangle cap:** check whether the 20k cap has changed since May 2026 before locking LOD targets.
11. **Lighting:** cost on mobile of Realistic vs Soft with our shadow-light density, and whether PrioritizeLightingQuality should be on.
12. **Draw distance:** check whether the RDC26 500-stud minimum has shipped, and re-measure the low-end draw distance on device.
13. **ModelStreamingMode:** confirm that the "Default" enum value (0) behaves as Nonatomic.
