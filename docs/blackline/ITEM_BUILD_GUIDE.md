# BLACKLINE item build guide

How to build, rebuild and import every BLACKLINE item (9 guns, 7 melee, 7 gadgets, 4 power VFX kits), and how the
HUD buttons and the melee POWER button look. It is written for a Claude session picking up an item cold.

Facts in the item entries are copied from each item's `rig.json`, `TRACKER.md`, spec module or `vfx.json` as of
2026-11-29. If a number here disagrees with those files, the files win: rebuild and re-read them.

Related documents:
* `docs/blackline/ASSET_CONTRACT.md`: the rules this guide summarises.
* `docs/blackline/EQUIPMENT_SPEC.md`: item ids, the quickbar, melee powers and the HUD.
* `AGENTS.md`: who owns which folder.

---

## 1. Shared rules

### Units, axes, origin

| Rule | Value |
|---|---|
| Scale | 1 Blender unit = 1 stud. 1 m = 3.57 studs (`Config.Scale.StudsPerMeter`; a stud is 0.28 m). |
| Up | Blender +Z |
| Front | Blender −Y: the muzzle, the blade tip, the screen of a gadget. |
| Right / left | The item's right-hand side is −X; its left is +X. |
| Origin | The **Grip** socket. For guns and melee it is where the right hand closes: the pistol grip, or the centre of the handle. For gadgets it is where the hand holds it, or where the item mounts: the belt clip, the chest plate, the handle bar. |
| Roblox axes | After import, Blender (x, y, z) lands at Roblox (−x, z, y), so Blender −Y becomes Roblox −Z. |

### Parts

Each part is a separate mesh object in the GLB, named exactly. Everything that does not move is joined into `Body`.

* Every moving part's origin sits on its real hinge or slide point.
* `Glow` holds the emissive accent strips. In Roblox it becomes a Neon part coloured from `rig.json` `glowColor`.
  Some items split their glow into more parts so the game can drive them separately: Frost Axe `Crystal`, baton
  `Coil`, Ghost Module `LightBar_L` / `LightBar_R`, Decoy `EmitterLens`.

| Kind | Parts |
|---|---|
| Rifle / SMG / DMR / sniper | `Body`, `Mag`, `Bolt`, `Trigger`, `Glow` |
| Pistol | `Body`, `Slide`, `Mag`, `Trigger`, `Glow` |
| Shotgun | `Body`, `Pump`, `Trigger`, `Glow` (no `Mag`) |
| Melee | `Body`, `Glow`, plus item-specific extras (see the entries) |
| Gadget | `Body` + the parts listed in its entry |

### Sockets

Sockets are Blender empties named `S_<Name>`, with no parent, in asset space. They are not exported to the GLB; they
are written to `rig.json` `sockets`. Common ones:

| Socket | Used by | Meaning |
|---|---|---|
| `Grip` | everything | The origin, (0, 0, 0). |
| `Support` | guns | The left palm's contact point. |
| `Muzzle`, `Sight`, `MagWell`, `Eject`, `Charm` | guns | Barrel exit, ADS eye point, mag seat, ejection port, charm anchor. |
| `Tip` | melee | Blade tip, or the striking end, for hit traces. |
| `Back` | most | Where the item hangs when holstered. |

Item-specific sockets (ImpactPoint, TrailTop / TrailBottom, TipExtended, Emitter, Core, Vent, Pin and others) are
listed in the entries below.

### Triangle budgets

| Kind | Budget |
|---|---|
| Rifle | 4,000 |
| SMG | 4,000 |
| Shotgun | 3,500 |
| DMR | 4,500 |
| Sniper | 4,500 |
| Sidearm | 2,500 |
| Melee | 2,000 |
| Breaching charge | 2,500 |
| Drone | 5,000 |
| Decoy Projector, Ghost Module | 3,000 |
| Field Medkit | 1,200 |
| Grenades | 1,500 |

The gun budgets come from `wpn_lib.TRI_BUDGET`, the next three rows from the contract, and the last two from the main
session's briefs. Both generators stop with an error when an item goes over.

### Materials and palette

* There is one material per part, a Principled BSDF with base colour, metal/rough and normal maps.
* Body textures are 1024 px; small own-texture parts, such as screens, are 512 px. All are embedded in the GLB.
* Gear items pack metal/rough into one map: G = roughness, B = metallic.
* Melee and gadgets use at most 3 materials: `M_<Prefix>_Main`, `M_<Prefix>_Glow` and optionally `M_<Prefix>_Screen`.
  Guns use `M_<ID>_Body` plus the glow.
* House palette: graphite `#2B2D31`, off-white `#E6E4DE`, orange accent `#FF7A1A`, olive `#5C6340`,
  desert tan `#C8A97A`.
* Skins are extra base-colour PNGs on the same UVs, listed in `rig.json` `skins` with their own `glowColor`:
  * Guns: `standard`, `rare`.
  * Melee: `standard`, `rare`, `premium`, `animated` (with `"animated": true`; the game pulses the glow).
  * Gadgets: as listed in each entry.
* Text and logos are painted in. Keep them original and never use real brand marks. Gadgets are fictional props,
  exterior only.

### Outputs per item

Each item writes into `blackline/assets/<weapons|melee|gadgets>/<id>/`:

| File | Contents |
|---|---|
| `<id>.glb` | Mesh objects only, modifiers applied, +Y up, textures embedded. |
| `<id>.rig.json` | Contract 1: `trisTotal`, `bboxMin/Max`, `parts` (pivot, bbox, tris, material, glowColor), `sockets`, `palette`, `skins`, `notes`, plus item extras (`slam`, `shaft`, `pin`, `spoon`, …). |
| `<id>.blend` | The editable source. |
| `skins/<id>_<tier>.png` | One base colour per skin tier. |
| `textures/` | Base colour, metal/rough and normal maps. |
| `renders/hero.png` | Cycles CPU, 1280×720, 48 samples, denoised. |
| `renders/icon.png` | The inventory icon (recipe below). |
| `renders/` (other QC renders) | Side and top orthos, `rigcheck_hands.png`, `rigcheck_moved.png` (items with moving parts), `skin_strip.png` (melee and multi-skin gadgets), `compare_hero.png` (beside the sheet). |
| `TRACKER.md` | The 12-step tracker. Steps 1–9 belong to the building lane, 10–12 to the main session. |

### Command lines

Blender 5.2 runs headless with factory settings. Never call `bpy.ops.wm.read_factory_settings()` in-process.

```
set BL="C:\Program Files\Blender Foundation\Blender 5.2\blender.exe"
```

**Guns** (`blackline/blender/weapons/`):

```
%BL% --background --factory-startup --python-exit-code 1 --python blackline/blender/weapons/build_weapons.py -- --only <id> [--renders] [--no-export] [--draft] [--shots hero,side,top,rig_hands,rig_moved,sockets,ads]
%BL% --background --factory-startup --python-exit-code 1 --python blackline/blender/weapons/render_icons.py -- --only <id>
```

**Melee and gadgets** (`blackline/blender/gear/`):

```
%BL% --background --factory-startup --python-exit-code 1 --python blackline/blender/gear/build_gear.py -- --only <id> [--renders] [--no-export] [--icon-only] [--samples 48] [--threads 4]
```

* `--icon-only` renders only `renders/icon.png`. It leaves the GLB, `rig.json` and `.blend` alone.

**Power VFX kits** (`blackline/blender/vfx/`):

```
%BL% --background --factory-startup --python-exit-code 1 --python blackline/blender/vfx/build_vfx.py -- --only <kit>[,<kit>] [--no-render]
```

Every build re-imports its GLB and checks it against `rig.json`: part names, triangle counts, pivots, bounding
boxes and embedded textures. It exits non-zero on any mismatch.

The weapons build adds further checks:
* hand fit;
* the Support socket is on the surface the left hand holds;
* moving-part clearance;
* the sight line is clear.

It replaces a gun's files only when every check passes.

The machine is shared, so render on the CPU only, one item at a time. If the denoiser runs out of memory,
`gear_lib.do_render` retries without it.

### Icon recipe

All icons have a transparent background and flat, even lighting. Each is rendered from the exported mesh, the same
model the game shows.

| Category | Size | Framing | Script |
|---|---|---|---|
| Guns | 256 × 128 | Orthographic side view, muzzle to the right (the gun's right side, so painted text reads correctly). 4 px margin, 1 px dark outline, rendered at 4× and averaged down. | `render_icons.py` |
| Melee | 256 × 256 | Orthographic side view, rolled so the item runs corner to corner: 45° when its length is over 2.5 × its height, otherwise 25°. It fills the frame with a 3% margin. The baton is shown extended. | `build_gear.py --icon-only` |
| Gadgets | 256 × 256 | Orthographic front three-quarter view (camera direction (0.35, −1, 0.30)), filling the frame with a 3% margin. | `build_gear.py --icon-only` |

The flat lighting is a white world background at strength 0.9 plus a sun pointed along the camera (strength 2.2).
The quickbar shows icons about 30–40 px tall, so silhouette matters more than detail. The spec can override the
framing with `icon_dir` and `icon_roll`.

After rendering:
1. Upload `icon.png` as an image.
2. Put its id in `Config.Controls.Images.ItemIcons[<id>]`.

Current ids are in `assets/ui/blackline/uploaded_ids_2026-11-29.json`, under `ItemIcons`.

### Studio import

1. In Studio, **File > Import**. Type the full path to `<id>.glb` in the dialog's *File name* box. The menu
   sometimes opens late, so check it is open before typing.
2. In the import preview, rename the root from "Scene" to the item id.
3. Use the **GemMap** preset: Anchored on, Insert Using Scene Position on, units Stud, Merge Meshes off. Then
   Import. Textures arrive as SurfaceAppearance.
4. Move the model from Workspace to `ReplicatedStorage.BlacklineAssets.<Weapons|Melee|Gadgets>.<id>`. VFX pieces
   go to `BlacklineAssets.VFX.<kit>.<piece>`.
5. Set the model attribute `BlacklineAxes = "raw"`. The importer output is left as it is, with Blender
   (x, y, z) at Roblox (−x, z, y), 1:1 studs. `RigBuilder` (`src/shared/Weapons/RigBuilder.luau`) works out the
   orientation from a second part anyway, and treats `"fixed"` as a template that was turned back 180°.
6. Regenerate `src/shared/Weapons/RigData/<id>` from `rig.json`. Roblox re-centres each mesh on its bounding box,
   and `RigBuilder` uses `bboxMin` / `bboxMax` to put the pivots back.

---

## 2. Items

Each entry lists the item's size, parts, sockets and how to rebuild it.

* **Size** is the `rig.json` bounding box: X (width) × Y (length) × Z (height), in studs.
* **Coordinates** are Blender asset space with the Grip at the origin.
* **Pivots** of `Body` and `Glow` are (0, 0, 0) unless shown otherwise.

### 2.1 Guns (Guns lane: `blackline/blender/weapons/gun_<id>.py`, shared code `wpn_lib.py`)

All guns share these rules:
* X dimensions carry a 1.15 width factor.
* Body, the moving parts and the Trigger share one material and one 1024 atlas, so a skin recolours all of them.
* The Glow is orange `[255,122,26]`.
* Skins are `standard` and `rare`.
* The Bolt / Slide travels +0.25 on Y. A Mag rocks forward when it drops (negative rotation about X), except the
  R-90's.
* Rebuild: `build_weapons.py -- --only <id> --renders`, then `render_icons.py -- --only <id>`.

#### `ar47_vandal`: AR-47 Vandal (Primary, assault rifle)

| | |
|---|---|
| Reference | `weapon_ar47_vandal.png`. The sheet shows the gun's left side. |
| Silhouette | Classic assault rifle with a top hump carrying iron sights (rear notch and front post, tops at z 0.845), a forward curved mag and a 0.9-long handguard (one R15 hand). Bolt handle and ejection port on the right (−X). |
| Size | 0.54 × 3.30 × 1.345 |
| Tris | 2,392 of 4,000 |
| Parts | Body 2,144; Mag 100 (pivot 0, −0.74, 0.16); Bolt 44 (pivot −0.241, −0.99, 0.35); Trigger 44 (pivot 0, −0.275, 0.10); Glow 60 |
| Sockets | Grip (0, 0, 0); Support (0, −1.55, 0.205); Muzzle (0, −2.29, 0.35); Sight (0, −0.36, 0.895); MagWell (0, −0.74, 0.16); Eject (−0.236, −0.80, 0.35); Charm (0, −2.11, 0.17); Back (0, −0.60, 0.30) |
| Glow | Orange accent strips. The Mag's orange stripe is painted, because Glow does not move with the Mag. |

#### `r90_striker`: R-90 Striker (Primary, bullpup rifle)

| | |
|---|---|
| Reference | `weapon_r90_striker.png` |
| Silhouette | Compact bullpup: an orange wedge muzzle shroud, an off-white upper shell over a black body, a boxed open-frame optic on a top rail, and a triangular thumbhole grip. The Mag sits **behind** the grip and rocks back when it drops (positive rotation about X). |
| Size | 0.566 × 3.027 × 1.75 |
| Tris | 1,932 of 4,000 |
| Parts | Body 1,614; Mag 100 (0, 0.85, 0.17); Bolt 44 (−0.259, 0.65, 0.56); Trigger 44 (0, −0.335, 0.12); Glow 130 |
| Sockets | Grip; Support (0, −0.96, 0.02); Muzzle (0, −1.78, 0.385); Sight (0, 0.16, 1.045), the centre of the optic opening; MagWell (0, 0.85, 0.17); Eject (−0.246, 0.80, 0.56); Charm (0, −1.52, 0.22); Back (0, −0.20, 0.45) |
| Glow | A three-sided rim on the optic's front face and a bar on each outer side. Nothing glows inside the window. |

#### `sg12_breaker`: SG-12 Breaker (Primary, pump shotgun)

| | |
|---|---|
| Reference | `weapon_sg12_breaker.png` |
| Silhouette | Big orange octagonal muzzle block, a black body, a boxed open-frame sight on the top block, and a lower fore-end Pump with white vented plates. No magazine: shells load through a port under the barrel housing. |
| Size | 0.609 × 2.80 × 1.48 |
| Tris | 1,532 of 3,500 |
| Parts | Body 1,240; Pump 188 (pivot 0, −1.165, 0.07; slides back +Y with 0.36 of room, the game racks it 0.32); Trigger 44 (0, −0.395, 0.14); Glow 60 |
| Sockets | Grip; Support (0, −1.165, −0.05), on the Pump, so the left hand moves with it; Muzzle (0, −2.07, 0.40); Sight (0, −0.05, 0.915); MagWell (0, −0.74, 0.21), the loading port; Eject (−0.23, −0.74, 0.50); Charm (0, −1.83, 0.02); Back (0, −0.60, 0.45) |
| Glow | `///` bars on the left side only, and lights on the sight frame's outer sides. |

#### `dmr14_hunter`: DMR-14 Hunter (Primary, marksman rifle)

| | |
|---|---|
| Reference | `weapon_dmr14_hunter.png` |
| Silhouette | A long olive crescent arch fore-body sweeping down to a foot under the muzzle box, a black receiver, a boxed scope (an open tube) and an angular stock. The short flush box Mag was added because the sheet shows none. |
| Size | 0.542 × 3.80 × 1.59 |
| Tris | 1,454 of 4,500 |
| Parts | Body 1,160; Mag 116 (0, −0.625, 0.16); Bolt 44 (−0.247, −0.65, 0.30); Trigger 44 (0, −0.275, 0.09); Glow 90 |
| Sockets | Grip; Support (0, −1.75, 0.43); Muzzle (0, −2.98, 0.32); Sight (0, 0.30, 1.02), inside the eyepiece; MagWell (0, −0.625, 0.16); Eject (−0.236, −0.42, 0.30); Charm (0, −1.05, 0.36); Back (0, −0.90, 0.50) |
| Glow | Accents, plus a strip on the scope tube floor 0.068 under the sight line. |

#### `sr7_longshot`: SR-7 Longshot (Primary, bolt-action sniper)

| | |
|---|---|
| Reference | None. Designed from `BRIEF.md` and the main session's description. |
| Silhouette | Long rifle: a black receiver, scope and grip; a tan forend and stock; a steel barrel with a muzzle brake; an orange bolt knob; a bipod folded under the barrel (part of Body). The scope is an open tube. |
| Size | 0.587 × 4.52 × 1.79 |
| Tris | 1,902 of 4,500 |
| Parts | Body 1,536; Mag 100 (0, −0.67, 0.16); Bolt 132 (pivot 0, 0.15, 0.585, on its own axis); Trigger 44 (0, −0.315, 0.10); Glow 90 |
| Bolt cycle | Turn +60° about Blender +Y through the pivot (Roblox +Z): the handle on the right (−X) comes up. Then slide back along Blender +Y (Roblox +Z) by up to 0.26. Reverse to close. |
| Sockets | Grip; Support (0, −1.30, 0.18); Muzzle (0, −3.30, 0.46); Sight (0, 0.42, 1.12); MagWell (0, −0.67, 0.16); Eject (−0.196, −0.05, 0.60); Charm (0, −1.96, 0.30); Back (0, −0.90, 0.50) |
| Glow | `///` on the forend, plus a strip on the scope tube floor 0.073 under the line. |

#### `vx9_specter`: VX-9 Specter (Primary, SMG)

| | |
|---|---|
| Reference | None. Designed from `BRIEF.md` and the main session's description. |
| Silhouette | Short SMG: a black receiver and handguard, white side panels, an orange tapered muzzle shroud, a vertical foregrip with an orange cap, a compact open-frame reflex optic and a stub stock. |
| Size | 0.512 × 2.61 × 1.54 |
| Tris | 1,296 of 4,000 |
| Parts | Body 998; Mag 100 (0, −0.725, 0.16); Bolt 44 (−0.241, −0.76, 0.51); Trigger 44 (0, −0.305, 0.12); Glow 110 |
| Sockets | Grip; Support (0, −1.45, 0.02), inside the foregrip a third of the way down; Muzzle (0, −1.85, 0.37); Sight (0, 0.08, 0.865); MagWell (0, −0.725, 0.16); Eject (−0.207, −0.55, 0.51); Charm (0, 0.55, 0.20); Back (0, −0.40, 0.45) |
| Glow | `///` on the handguard. Nothing glows inside the optic window. |

#### `titan12`: Titan-12 (Secondary, sidearm)

| | |
|---|---|
| Reference | `weapon_titan12.png` |
| Silhouette | Chunky pistol: a white slide over a black frame, a tall muzzle block with a glowing orange square rim, a white "TITAN-12" plate and an orange X emblem. The Slide is a hollow shell over a fixed barrel that is part of the Body. |
| Size | 0.472 × 1.442 × 1.265 |
| Tris | 1,060 of 2,500 |
| Parts | Body 584; Slide 248 (0, −0.345, 0.575); Mag 84 (0, −0.013, 0.10); Trigger 44 (0, −0.335, 0.12); Glow 100 |
| Mag removal | Slide the Mag out along Blender (0, 0.24, −0.97) for about 0.6, then swing it. |
| Sockets | Grip; Support (0, 0.125, −0.485), under the grip cupping the right hand; Muzzle (0, −1.11, 0.555); Sight (0, 0.21, 0.81); MagWell (0, −0.013, 0.10); Eject (−0.218, −0.235, 0.59); Charm (0, −0.57, 0.15) |
| Glow | `///` on the frame and the muzzle rim. |

#### `p9_sidekick`: P-9 Sidekick (Secondary, light pistol)

| | |
|---|---|
| Reference | None. Titan-12 / R-90 look, smaller and slimmer. |
| Silhouette | A black frame and graphite slide, white grip panels, an orange slide face and trigger, a BLACKLINE stencil and a B charm. |
| Size | 0.403 × 1.24 × 1.14 |
| Tris | 924 of 2,500 |
| Parts | Body 496; Slide 204 (0, −0.34, 0.55); Mag 100 (0, −0.013, 0.10); Trigger 44 (0, −0.29, 0.10); Glow 80 |
| Mag removal | Slide the Mag out along Blender (0, 0.27, −0.96) for about 0.5. |
| Sockets | Grip; Support (0, −0.10, −0.12), on the front strap under the trigger guard; Muzzle (0, −0.96, 0.535); Sight (0, 0.18, 0.75); MagWell (0, −0.013, 0.10); Eject (−0.19, −0.20, 0.565); Charm (0, −0.67, 0.14) |
| Glow | `///` on the frame. |

#### `m45_enforcer`: M45 Enforcer (Secondary, heavy pistol)

| | |
|---|---|
| Reference | None. A longer slide, a compensator, a big angular grip, gunmetal with orange. |
| Silhouette | A black frame with a beavertail tang, a gunmetal slide, an orange ported compensator (part of Body), and dark grip panels with an orange "M45". |
| Size | 0.495 × 1.49 × 1.33 |
| Tris | 1,194 of 2,500 |
| Parts | Body 742; Slide 228 (0, −0.31, 0.578); Mag 100 (0, 0.012, −0.02); Trigger 44 (0, −0.355, 0.09); Glow 80 |
| Mag removal | Slide the Mag out along Blender (0, 0.25, −0.97) for about 0.55. |
| Sockets | Grip; Support (0, −0.114, −0.15); Muzzle (0, −1.15, 0.565); Sight (0, 0.25, 0.81); MagWell (0, 0.012, −0.02); Eject (−0.23, −0.24, 0.595); Charm (0, −0.80, 0.09) |
| Glow | `///` on the frame. |

### 2.2 Melee (Gear lane: `blackline/blender/gear/gear_<module>.py`, shared code `gear_lib.py`)

All melee items share these rules:
* The origin is the handle centre.
* Skins are `standard`, `rare`, `premium`, `animated`.
* `rigcheck_hands.png` puts the 0.9-stud proxy fist on the Grip. The fist swallows much of a knife; scaling melee
  1.3–1.5× on import was suggested in the tanto's tracker.
* Rebuild: `build_gear.py -- --only <id> --renders`.
* Powers are in `EQUIPMENT_SPEC.md` section 3.

#### `shadow_tanto`: Shadow Tanto (power `shadow_dash`)

| | |
|---|---|
| Reference | `melee_shadow_tanto.png`; power `power_shadow_tanto_dash.png` |
| Module | `gear_tanto.py` |
| Silhouette | A tanto knife, the blade about 55% of the length. Clipped chisel tip, angled guard, rubber handle with a raised `///` panel, hex pommel loop. |
| Size | 0.124 × 1.198 × 0.202 |
| Tris | 1,336 of 2,000 |
| Parts | Body 1,120; Glow 216 |
| Sockets | Grip (0, 0, 0); Tip (0, −0.822, −0.072); Back (0, 0.06, 0.07); **TrailTop** (0, −0.5135, 0.0535) on the spine; **TrailBottom** (0, −0.5135, −0.0828) on the edge. They are at mid-blade, so the dash trail between them is about 0.14 studs wide. Added 2026-11-29; `rig.json` `shadowDash` names them. |
| Glow | `///` marks, an outlined triangle and the grind-line strips on both faces. Standard `[230,228,222]`; rare blue, premium orange, animated violet. |

#### `phantom_karambit`: Phantom Karambit (no power)

| | |
|---|---|
| Reference | `melee_phantom_karambit.png` (stages: `melee_phantom_karambit_stages_v1.jpg`) |
| Module | `gear_karambit.py` |
| Silhouette | A claw blade hooking down to the tip, with the edge on the inner curve. Angular bolster, armoured top panel, thick finger ring at the back. |
| Size | 0.10 × 0.989 × 0.526 |
| Tris | 1,736 of 2,000 |
| Parts | Body 1,352; Glow 384 |
| Sockets | Grip; Tip (0, −0.56, −0.42); Back (0, 0, 0.10) |
| Glow | Violet `[155,77,255]`: the ring's inner band, `///`, a triangle and the grind accent, on both faces. |

#### `raven_blade`: Raven Blade (no power)

| | |
|---|---|
| Reference | `melee_raven_blade_stages.jpg`. It is only 512 px wide, so proportions are approximate. |
| Module | `gear_raven.py` |
| Silhouette | A fixed-blade combat knife: spear-drop blade with a long fuller and a short false edge, angular guard with a finger hook and a rivet, ribbed rubber handle with finger grooves, pommel with a lanyard hole. |
| Size | 0.092 × 1.194 × 0.205 |
| Tris | 1,192 of 2,000 |
| Parts | Body 1,160; Glow 32 |
| Sockets | Grip; Tip (0, −0.81, −0.005); Back (0, 0.10, 0.07) |
| Glow | A thin inlay in the fuller, both faces. Dim cool white `[200,206,214]` in Standard; orange in Animated, which also has an orange edge. |

#### `frost_axe`: Frost Axe (power `glacial_slam`)

| | |
|---|---|
| Reference | `melee_frost_axe.png`; power `power_frost_axe_glacial_slam.png` |
| Module | `gear_frost_axe.py` |
| Silhouette | A one-handed crescent axe. The bit hangs below the head (−Z) and its upper horn curls up past the head. Back spike, front point, star emblem in the socket, wrapped grip with collars, diamond pommel gem, floating ice shards. |
| Size | 0.14 × 1.514 × 0.75 |
| Tris | 1,528 of 2,000 |
| Parts | Body 1,284; **Glow** 84: ONLY the icy strip wrapping the cutting edge, which the game flares for the slam; **Crystal** 160: always-on ice (star emblems, pommel gem, shards). Both are `[122,216,255]` in Standard. |
| Sockets | Grip; Tip (0, −0.929, −0.256), the furthest point of the cutting edge; **ImpactPoint** (0, −0.68, −0.05), the head centre; Back (0, 0.10, 0.05) |
| Extras | `rig.json` `slam`: radiusStuds 18, flarePart Glow |

#### `tactical_baton`: Tactical Baton (power `kinetic_pulse`, a ground slam)

| | |
|---|---|
| Reference | `melee_tactical_baton.png`; power `power_baton_kinetic_pulse.png` |
| Module | `gear_baton.py` |
| Silhouette | A telescoping baton: pommel cap with an orange triangle, knurled grip, collars with orange rings, slotted side plates. The inner shaft carries two collars and a chamfered tip cap. |
| Size | 0.127 × 0.891 × 0.127 collapsed (the rest pose). 1.51 long extended. |
| Tris | 1,308 of 2,000 |
| Parts | Body 562; **Shaft_Inner** 582 (pivot 0, 0.18, 0, its rear end; slides 0.62 along −Y to deploy); **Coil** 84 (pivot 0, −0.47, 0; three emissive rings on the tip cap; weld it to Shaft_Inner); Glow 80 |
| Sockets | Grip; **Tip** (0, −0.525, 0), the striking end at rest; **TipExtended** (0, −1.145, 0), the same point deployed; Back (0, 0.10, 0.06) |
| Glow | Orange `[255,122,26]` handle rings and the pommel triangle. Light the Coil at impact. |
| Extras | `rig.json` `shaft`: extendDist 0.62, restState collapsed, riders Coil. `coil`: ability Kinetic Pulse, power `kinetic_pulse`, socket TipExtended, radiusStuds 17.85 (5 m), windupSeconds 0.35. |

#### `obsidian_blade`: Obsidian Blade (power `magma_eruption`)

| | |
|---|---|
| Reference | `melee_obsidian_blade.png` (look); `power_obsidian_magma_eruption.png` (size) |
| Module | `gear_obsidian.py` |
| Silhouette | A long jagged two-handed **greatsword** of faceted volcanic glass. Diamond-section blade with notched edges, a horned crossguard with gems, a spiral-wrapped grip and a glowing diamond pommel. |
| Size | 0.154 × 3.547 × 0.836 |
| Tris | 1,480 of 2,000 |
| Parts | Body 964; Glow 516 |
| Sockets | Grip; Tip (0, −3.01, 0); Back (0, −0.96, 0.06) |
| Glow | Lava orange `[255,110,30]`: a zig-zag main crack with five branches on both faces (slabs that follow the facets), the guard gems and the pommel gem. Flare Glow for the eruption (`rig.json` `magma`). |

#### `crimson_fang`: Crimson Fang (power `shadow_dash`)

| | |
|---|---|
| Reference | `melee_crimson_fang.png`; power `power_shadow_tanto_dash.png` |
| Module | `gear_fang.py` |
| Silhouette | A long claw blade sweeping down to the tip, with three swept spine fins. Angular bolster, armoured top plate with a fin, and a handle whose rear curls into a hook. |
| Size | 0.10 × 1.199 × 0.468 |
| Tris | 1,470 of 2,000 |
| Parts | Body 1,278; Glow 192 |
| Sockets | Grip; Tip (0, −0.86, −0.30); Back (0, 0, 0.11); **TrailTop** (0, −0.527, 0.007) on the spine; **TrailBottom** (0, −0.487, −0.098) on the edge. They are at mid-blade, so a Trail between them is about 0.11 studs wide. |
| Glow | Red `[255,40,60]`: `///` bars on the top plate and the grind accent, both faces. |

### 2.3 Gadgets (Gear lane)

Rebuild: `build_gear.py -- --only <id> --renders`.

#### `recon_drone`: Recon Drone

| | |
|---|---|
| Reference | `gadget_recon_drone.png` |
| Module | `gear_drone.py` |
| Silhouette | A quad-X drone: armoured hex chassis with a winged emblem, olive side plates, four ducted rotors on short arms, twin antennas, a ball gimbal camera under the nose, and skids. |
| Size | 2.722 × 2.362 × 1.224. The rotor span is 2.72 (contract 2.4–2.8). |
| Tris | 3,864 of 5,000 |
| Parts | Body 2,444; Rotor_FL (0.9, −1.72, 0.075), Rotor_FR (−0.9, −1.72, 0.075), Rotor_BL (0.9, −0.28, 0.075) and Rotor_BR (−0.9, −0.28, 0.075), 142 each, spinning about local Z (`rotorSpin`: FL / BR +1, FR / BL −1); Gimbal 368 and Lens 180, sharing the pivot (0, −1.58, −0.275), pitching about X from −60 to 20 (weld Lens to Gimbal); Glow 304 |
| Sockets | Grip (0, 0, 0), the rear edge of the chassis; CameraEye (0, −1.792, −0.275) |
| Glow | Orange guard arcs, arm strips and chassis light bars. Skin: `standard`. |

#### `breach_charge`: Objective Breaching Charge

| | |
|---|---|
| Reference | `gadget_breaching_charge.png` |
| Module | `gear_charge.py` |
| Silhouette | A hard case with an octagonal outline: orange armour corner caps, a hazard-striped lower plate, a raised bezel around a glowing screen (emblem and `///`), side light bars, a top carry handle and two side clamps. Exterior only. |
| Size | 1.40 × 0.525 × 1.145 |
| Tris | 1,776 of 2,500 |
| Parts | Body 1,360; Clamp_L (0.655, 0.215, −0.66) and Clamp_R (−0.655, 0.215, −0.66), 176 each, opening about local Z by +30 / −30; Screen 28 (own emissive texture); Glow 36 |
| Sockets | Grip (0, 0, 0), the handle bar; Mount (0, 0.24, −0.66), the back face centre, which faces +Y; Back (0, 0.24, −0.46) |
| Glow | Orange `[255,122,26]`. Skins: `default`, `desert`, `olive`, `urban`. |

#### `decoy_projector`: Decoy Projector

| | |
|---|---|
| Reference | `decoy_projector.png` (PROJECTOR UNIT views); `ability_decoy_projector.png` |
| Module | `gear_decoy.py` |
| Silhouette | A belt-worn rugged box: chamfered section, armoured corner caps, a front screen with a "two people" icon, an orange strip, a top rail, an emitter block on the right (−X) with a hexagonal lens and a cyan bar, cyan side bars and a belt clip on the back. |
| Size | 0.737 × 0.372 × 0.57 |
| Tris | 1,404 of 3,000 |
| Parts | Body 1,320; Screen 28 (own emissive texture); EmitterLens 20 (pivot −0.35, −0.335, 0.115, the lens rear centre; tilts about X from −15 to 25); Glow 36 |
| Sockets | Grip (0, 0, 0), the clip's outer face on the hip; Emitter (−0.35, −0.351, 0.115), where the beam starts, along −Y; ScreenIcon (0, −0.344, 0) |
| Glow | Cyan `[53,200,255]`. Screen states: `textures/decoy_projector_screen.png` (ready / active) and `textures/decoy_projector_screen_cooldown.png` (hourglass). Skin: `standard`. |

#### `ghost_module`: Ghost Module

| | |
|---|---|
| Reference | `ghost_module.png` (MODULE 3D MODEL row and VARIANTS); `ability_ghost_module.png` |
| Module | `gear_ghost.py` |
| Silhouette | A chest-mounted chamfered octagonal module: raised front plate with corner bolts, a raised winged-crest emblem, two vertical light bars, side grip pods, a top rail with a short strip, a vent block underneath and a back mount plate. |
| Size | 0.60 × 0.275 × 0.623 |
| Tris | 892 of 3,000 |
| Parts | Body 856; LightBar_L (0.192, −0.25, 0) and LightBar_R (−0.192, −0.25, 0), 12 each, each pivoted at the bar centre so the game can pulse it; Glow 12 (top strip) |
| Sockets | Grip (0, 0, 0), the back mount plate; Core (0, −0.134, 0), the cloak effect centre |
| Glow | Per skin: `default` blue `[47,140,255]`, `crimson` `[255,48,48]`, `void` `[168,72,255]`, `arctic` `[79,216,255]`. |

#### `smoke_grenade`: Smoke Grenade

| | |
|---|---|
| Reference | None. The brief's "Smoke Canister", designed from the main session's description. |
| Module | `gear_throwables.py` (`SMOKE`) |
| Silhouette | A 14-sided cool-grey canister: orange band, "SMK" stencil, four armour ribs at ±30° off X, a dark base cap with vent holes, a fuze head with a pin housing (+X) and a spoon down the back (+Y). |
| Size | 0.329 × 0.309 × 0.549 |
| Tris | 956 of 1,500 |
| Parts | Body 792; Pin 116 (pivot 0.092, 0, 0.255, its hole; pulls out along +X by 0.12); Spoon 36 (pivot 0, 0.072, 0.292, its hinge; flips about X by 50°); Glow 12 (fuze indicator) |
| Sockets | Grip (0, 0, 0), the canister centre; Pin (0.092, 0, 0.255); Vent (0, 0, −0.24), the base centre, where smoke leaves along −Z |
| Glow | Orange `[255,122,26]`. Skin: `standard`. |

#### `flashbang`: Flashbang

| | |
|---|---|
| Reference | None. The brief's "Flash Pulse", designed from the main session's description. |
| Module | `gear_throwables.py` (`FLASH`) |
| Silhouette | A stubby 14-sided black canister: white band, "FLASH" stencil, two raised vent rings with holes, and the same fuze, pin and spoon. |
| Size | 0.352 × 0.367 × 0.459 |
| Tris | 996 of 1,500 |
| Parts | Body 832; Pin 116 (0.092, 0, 0.215); Spoon 36 (0, 0.072, 0.252); Glow 12 |
| Sockets | Grip; Pin (0.092, 0, 0.215); Core (0, 0, −0.01), the flash centre |
| Glow | White `[230,240,255]`. Skin: `standard`. |

#### `field_medkit`: Field Medkit (added 2026-11-30)

| | |
|---|---|
| Reference | `docs/blackline/HEALTH_PROGRESSION_SPEC.md`; the idea only from `ui_recover_medkit_results.png`, panels 01–02 |
| Module | `gear_medkit.py` |
| Role | Slot-4 gadget: restore up to 25 HP over 2 s, one charge per life (see the health spec). |
| Silhouette | A soft olive-drab pouch with front and back bulging at mid-height, side compression straps, two rows of front webbing, a top flap folding over the front with a cross, a tab strap to a two-part buckle, and a belt clip on the back. |
| Size | 0.87 × 0.441 × 0.69 |
| Tris | 1,172 of 1,200 |
| Parts | Body 908; Flap 240 (pivot 0, 0.165, 0.66, the top-back hinge; opens about local X, `flap.openAngle` −110); Glow 24 (the cross, same pivot as the Flap, `flap.riders`: rotate or weld it with the Flap) |
| Sockets | Grip (0, 0, 0), the middle of the underside (palm under the pouch); Core (0, 0, 0.34), the pouch centre for the heal effect; Back (0, 0.23, 0.27), the belt clip |
| Glow | `standard` olive with a green cross `[80,230,150]`; `field_medic` tan with a white cross `[240,244,240]` (the Level 5 pouch skin). |

### 2.4 Power VFX kits (`blackline/blender/vfx/build_vfx.py`, output `blackline/assets/vfx/<kit>/`)

All four kits share these rules:
* One collection per power. Each piece is its own GLB with its origin at its pivot, which is where the effect
  begins, at the floor impact point. `vfx.json` lists the sizes, pivots, colours and scaling.
* Ring strips, cards and disks are modelled at radius 1 stud. The game scales them to the gameplay radius
  (5 m = 17.85 studs).
* A piece with two looks is two meshes in one GLB: `<Piece>` plus `<Piece>_Core` or `<Piece>_Glow`.
* Every piece is cosmetic: CanCollide, CanQuery and CanTouch off, and cleaned up after the effect.
* Rebuild: `build_vfx.py -- --only <kit>`. Import to `BlacklineAssets.VFX.<kit>.<piece>`.

#### `glacial_slam` (Frost Axe)

Colours: ice `[143,216,255]`, core `[53,230,255]`, crack `[111,233,255]`.

| Piece | Size (studs) | Tris | Pivot | Notes |
|---|---|---|---|---|
| `Wedge_S` | 0.84 × 0.83 × 1.78 (0.5 m tall) | 18 + 18 | Base centre on the floor | Translucent Glass at transparency 0.5, plus a Neon `_Core`. Leans toward −Y, so face it outward. |
| `Wedge_M` | 1.18 × 1.40 × 3.21 (0.9 m) | 18 + 18 | Base centre on the floor | As Wedge_S. |
| `Wedge_L` | 1.79 × 1.94 × 4.64 (1.3 m) | 18 + 18 | Base centre on the floor | As Wedge_S. Tall shards stay near the centre. |
| `RingStrip` | radius 1, 0.04 high | 512 | Centred flat on the floor | Neon. Scale to the radius. |
| `IceChip` | 0.30 × 0.29 × 0.55 | 10 | Chip centre | Glass. Use as modelled or 0.7–1.4×. |
| `CrackCard` | 2 × 2 flat | 2 | Centred flat on the floor | Neon with `CrackCard.png` (transparent crack texture). Scale to the radius. |

#### `kinetic_pulse` (Tactical Baton)

Colours: amber `[255,162,26]`, arc `[191,217,255]`, flash `[255,233,176]`.

| Piece | Size (studs) | Tris | Pivot | Notes |
|---|---|---|---|---|
| `RingStrip` | radius 1, 0.045 high | 576 | Centred flat on the floor | 16 segments, Neon amber. |
| `LightningRibbon` | 0.72 × 3.01 × 0.40 | 80 | Start of the bolt, on the floor | Zigzag along −Y, under 0.5 studs high. Place several tangent to the ring. |
| `SparkCard` | 1.53 × 1.28 × 0.12 | 108 | Centred flat on the floor | Flat star, scale to 2–4 studs. |
| `ContactDisk` | radius 1, 0.06 high | 48 | Centred flat on the floor | Flash under the tip at transparency 0.15. Show for a few frames only. |

#### `magma_eruption` (Obsidian Blade)

Colours: rock `[30,27,28]`, lava `[255,106,20]`, crack `[255,138,42]`.

| Piece | Size (studs) | Tris | Pivot | Notes |
|---|---|---|---|---|
| `Rocks_S` | 1.69 × 1.50 × 1.61 (0.45 m) | 130 + 42 | Base centre on the floor | Slate rock, plus a Neon `_Glow` for the lava seams. Rise from below the floor over ~0.15 s. |
| `Rocks_M` | 2.84 × 1.95 × 2.50 (0.7 m) | 188 + 54 | Base centre on the floor | One per pulse: S at 0–2 m, M at 2–4 m, L at 4–6 m. |
| `Rocks_L` | 3.40 × 2.68 × 3.57 (1.0 m) | 218 + 66 | Base centre on the floor | As Rocks_M. |
| `CrackCard` | 2 × 2 flat | 2 | Centred flat on the floor | With `CrackCard.png`. Scale to ~3.57 studs per pulse. |
| `Ring` | radius 1, 0.03 high | 384 | Centred flat on the floor | The warning ring. Scale to ~3.57 studs. |

#### `shadow_dash` (Shadow Tanto, Crimson Fang)

Colour: violet `[123,44,255]`.

| Piece | Size (studs) | Tris | Pivot | Notes |
|---|---|---|---|---|
| `SlashRibbon` | 4.25 × 1.64 × 0.13 | 164 | The slash's start tip | A horizontal crescent, radius 2.2, sweeping 150° right to left across the front. Neon at transparency 0.2. |
| `TrailStrip` | 0.52 × 1 × 0.52 | 104 | Start of the dash (thin end) | Modelled 1 stud long: scale its length to the dash (6 m = 21.4 studs) and its width and height 2–4×. Neon at transparency 0.45. |

---

## 3. HUD buttons

Targets: `docs/blackline/reference/ui_gameplay_hud.png` (layout) and `ui_button_icons.png` (button styles), with
`EQUIPMENT_SPEC.md` section 4.

The sprites are drawn by `tools/ui/make_blackline_sprites.py` into `assets/ui/blackline/`, with sizes and
SliceCenter rects in `manifest.json`. Uploaded ids are in `uploaded_ids_2026-11-29.json` and are read from
`Config.Controls.Images`. With an empty id, `ControlsController` falls back to plain shapes, so the HUD works before
the sprites are uploaded.

Sprites meant to be tinted are pure white. The baked colours are graphite `#181B22` at 85%, a light-grey border
`#C9CDD4` at 60%, and orange `#FF7A1A`.

Sizes below are base pixels before the HUD's UIScale. They must fit a 667 × 375 landscape phone with 44 px touch
targets.

### 3.1 Round action buttons (AIM, RELOAD, JUMP, CROUCH, SPRINT)

The sheet also draws a MELEE round button. The game has none: melee is quickbar slot 3 (key `3`), and its power is
the diamond in 3.4. `icon_melee.png` exists for the melee slot glyph.

**Size**

| Button | Size | Config |
|---|---|---|
| AIM, RELOAD, JUMP | 60 | `Config.Controls.ButtonSize` |
| CROUCH | 54 | `Config.Hud.CrouchSize` |
| SPRINT | 48, icon only with no label, right of the joystick | `Config.Hud.SprintSize` |

AIM, RELOAD, JUMP and CROUCH sit above FIRE in the bottom-right cluster.

**Layers, bottom to top**

| Layer | Sprite | Notes |
|---|---|---|
| Fill | `round_button.png` (256 px) | Dark translucent disc with a thin light rim (r 116–120 of 128). Fallback `circle_fill.png`. |
| Ring | `round_button_ring.png` | White ring, r 114–124, covering the rim. Tinted per state. Fallback `circle_border.png`. |
| Icon | `icon_crosshair.png` (AIM), `icon_reload.png`, `icon_jump.png`, `icon_crouch.png`, `icon_sprint.png` | White, about 45% of the disc, above centre. |
| Label | — | Short uppercase word under the icon, inside the disc, white, Gotham Bold. |

**States**

`ControlsController.paint` implements these states:

| State | Look |
|---|---|
| Normal | Graphite fill `#181B22` at `Config.Controls.ButtonTransparency` (0.18), light-grey ring `#C9CDD4`. |
| Pressed | The fill lightens to `#464C5A` and the button shrinks to 0.9. |
| Active (a toggled aim, crouch or sprint) | The fill and the ring turn orange `#FF7A1A`; pressed while active, the fill is `#FFA660`. |
| Unavailable | The fill uses `Config.Controls.DisabledTransparency` (0.6), the ring is 55% transparent, and the icon and label fade 55%. |

The sprite manifest also suggests tinting the ring white when pressed. The code does not, and leaves the ring grey.

### 3.2 FIRE

* Size 108 (`Config.Controls.FireSize`), at the bottom right.
* Sprite: `fire_ring.png` (512 px): a graphite disc, a bold white ring (r 218–240) and a soft glow. ImageColor3
  `#FF7A1A` tints the ring orange; the disc stays dark.
* Icon `icon_fire_bolt.png` with the label "FIRE" under it.
* The ammo panel (`6 / 24` with `icon_bullet.png`) sits beside it.
* Pressed and unavailable work as in 3.1. The FIRE ring is always orange.

### 3.3 Quickbar (four slot cards)

* **Position:** bottom centre, under the health bar. The health bar reads `+ 100 / 100` with `icon_plus.png`, is
  14 px tall, uses `bar_fill.png`, and is as wide as the four cards.
* **Card:** 56 × 46 (`Config.Hud.SlotCard`), gap 4 px, sprite `slot_card.png` (96 × 72, 9-slice SliceCenter
  [14, 14, 82, 58]).
* **Card contents:**
  * the item icon in the top half: `ItemIcons[id]`, ScaleType Fit, falling back to the slot glyph;
  * the short item name along the bottom: white Gotham Black, max 11 px;
  * the key number (1–4) top left, muted grey;
  * for a gadget, its cooldown seconds over the centre, with the icon faded 75%;
  * an empty slot reads "EMPTY" in muted grey.
* **Inactive fill:** graphite at 30% transparency.
* **Active slot:**
  * a dark-orange fill (`#783A10`, 10% transparent);
  * an orange name;
  * an orange border;
  * an orange underline, 60% of the card width and 3 px tall, at the bottom edge;
  * a check mark (`icon_check.png`).
  * With the sprite uploaded, the border is the baked 3 px one in `slot_card_active.png` (same 9-slice).
  * Without it, `ControlsController` draws a 2 px orange UIStroke.
  * Only one slot is active; it changes when the server's `WeaponState` accepts an equip.
* **Gadget2:** a smaller fifth chip, 46 px (`Config.Hud.SlotChip`), used with `Q`.

### 3.4 Melee POWER button (diamond)

* **Size:** a 60 px holder (`Config.Hud.PowerSize`). The diamond fills it corner to corner.
* **Position:** left of FIRE in the bottom-right cluster, at offset (100, 202) where FIRE is at (200, 194).
* **When shown:** only while a melee with a power is in hand.
* **Input:** tap, or `E` / D-pad down. The key hint "E" sits bottom right and is hidden on touch. While pressed it
  scales to 0.92.

**Layers, bottom to top**

| Layer | Sprite | Notes |
|---|---|---|
| Glow | `power_diamond_glow.png` | Soft white glow at 150% of the holder, tinted the power colour. Visible only while ACTIVE. |
| Diamond | `power_diamond.png` (256 px) | Dark fill with a 9 px white border, the diamond spanning 28–228. A UIGradient carries the fill colour and the WINDUP / COOLDOWN progress. Without the sprite, a rotated rounded square with a coloured UIStroke stands in. |
| Icon | `icon_power_pulse.png` (waveform), `icon_power_slam.png` (ice crystals), `icon_power_dash.png` (double chevron), `icon_power_erupt.png` (rock spikes) | 36% of the holder, centred at 40% height, in the power colour; white while ACTIVE. |
| Label | — | PULSE / SLAM / DASH / ERUPT (`Config.Hud.PowerLabels`) in Gotham Black at 68% height. |
| Seconds | — | Centred, shown only during COOLDOWN, for example "8s". |

**Colours** (`Config.Hud.PowerColors`)

| Power | Colour |
|---|---|
| Pulse | amber `(255,184,48)` |
| Slam | cyan `(80,214,255)` |
| Dash | violet `(176,112,255)` |
| Erupt | orange `(255,104,36)` |

**States** (from `MeleeAbilityController.state()`)

| State | Look |
|---|---|
| READY | Full-colour diamond and icon. |
| WINDUP | The power colour fills the diamond from bottom to top over the windup time. |
| ACTIVE | The fill is 75% of the power colour, the glow layer shows, and the icon turns white. |
| COOLDOWN | The diamond is 35% transparent and the icon and label fade. A dimmed fill rises from bottom to top as it recharges, and the seconds count down. |

**Known gaps against `ui_button_icons.png`:**
* **WINDUP:** the sheet draws a ring sweeping around the diamond; the code fills the diamond instead. Matching the
  sheet needs a new white ring sprite (for example `power_ring.png`) driven by a radial UIGradient or a rotated
  half-mask.
* **Ready pulse:** the code has none. A suggested one: when a cooldown ends, scale 1 → 1.08 → 1 over 0.25 s and
  flash the glow layer for 0.15 s.

---

## 4. Open items

The three rig issues found while writing this guide were fixed and rebuilt on 2026-11-29:
* `shadow_tanto` TrailTop / TrailBottom were added.
* `tactical_baton` `coil` now names Kinetic Pulse with its 5 m radius and 0.35 s windup.
* The `frost_axe` note now says 1.514.

Still open, owned by the main session (HUD):
* the WINDUP ring layer (`power_ring.png`, drawn by `tools/ui/make_blackline_sprites.py`);
* the 0.25 s ready pulse;
* the MELEE round button.
