# BLACKLINE asset contract (Blender → Roblox)

Every weapon, melee item, gadget and destruction module follows these rules. They exist so the Roblox rig code can hold,
animate and swap assets without per-asset fixes. If an asset can't meet a rule, write why in its tracker. Don't
silently break the rule.

## 1. Folders

```
blackline/blender/<lane>/        generator scripts (Python, Blender 5.2), one entry script per lane
blackline/assets/<category>/<id>/
    <id>.blend                   editable source, saved by the script
    <id>.glb                     export (git-ignored; rebuilt by the script)
    <id>.rig.json                rig manifest (tracked; the Roblox code reads it)
    TRACKER.md                   the 12-step checklist for this asset (tracked)
    skins/<id>_<tier>.png        base-colour variants on the Body UVs (tracked, 1024 px max)
    renders/*.png                QC renders (git-ignored)
```

Categories: `weapons`, `melee`, `gadgets`, `destruction`. Asset ids are lower_snake: `ar47_vandal`, `r90_striker`,
`sg12_breaker`, `dmr14_hunter`, `titan12`, `shadow_tanto`, `phantom_karambit`, `breach_charge`, `recon_drone`.

Run Blender headless:

```
"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --factory-startup --python-exit-code 1 --python <script> -- <args>
```

Never call `bpy.ops.wm.read_factory_settings()` in-process, because it wipes installed extensions. The
`--factory-startup` command-line flag is fine.

## 2. Units, axes, origin

* 1 Blender unit = 1 stud. Z is up.
* **The front points to −Y**: the barrel, the blade tip, the drone nose. The asset's right-hand side is −X and its top
  is +Z.
* After Roblox import, Blender `(x, y, z)` lands at Roblox `(−x, z, y)` relative to the model, so −Y becomes Roblox −Z
  (the LookVector). The Roblox code applies this conversion to everything in `rig.json`.
* **Origin (0,0,0) is the Grip socket**, where the right hand closes:
  * firearms: the centre of the pistol grip, about a quarter of the way down from its top;
  * melee: the centre of the handle;
  * gadgets: where the hand holds the item when carrying it.
* Scale against a blocky Roblox R15 character, about 5.2 studs tall with arms 1 stud thick. The sheets draw weapons
  chunky and readable. Target overall length along Y:

| Kind | Length (studs) | Examples |
|---|---|---|
| Assault rifle | 3.0–3.4 | AR-47 Vandal, R-90 Striker |
| Shotgun | 2.6–3.0 | SG-12 Breaker |
| Marksman | 3.6–4.0 | DMR-14 Hunter |
| Sidearm | 1.2–1.5 | Titan-12 |
| Knife / karambit | 0.9–1.2 | Shadow Tanto, Phantom Karambit |
| Breaching charge | 1.4 wide | Objective Breaching Charge |
| Drone | 2.4–2.8 rotor span | Recon Drone |

## 3. Parts: everything that moves is a separate object

Each part is its own mesh object in the GLB, named exactly as below. Everything that doesn't move is joined into `Body`.
Keep the part count low, because every part is a draw call.

| Asset kind | Parts |
|---|---|
| Firearm | `Body`, `Mag`, `Glow`, optional `Slide` (pistol) or `Bolt` (rifle charging handle), optional `Trigger` |
| Shotgun | `Body`, `Pump` if the design has one (otherwise `Mag`), `Glow` |
| Melee | `Body`, optional `Glow` |
| Breaching charge | `Body`, `Screen` (glow), `Clamp_L`, `Clamp_R` |
| Recon drone | `Body`, `Rotor_FL`, `Rotor_FR`, `Rotor_BL`, `Rotor_BR`, `Gimbal`, `Lens`, `Glow` |
| Destruction module | one object per state (`State0_Intact`, `State1_Damaged`, `State2_Fractured`, `State3_Breached`), plus `Debris_01..n` and `Col_<state>` collision proxies |

**Pivot rule.** Each moving part's object origin sits on its real hinge or slide point:

* `Mag`: top centre, where it seats in the receiver.
* `Slide` and `Bolt`: rest position. They move along +Y.
* `Trigger`: its pin.
* Rotors: the hub. They spin about local Z.
* `Gimbal`: its pitch axle. It pitches about local X.
* Door leaves: the hinge line.
* Clamps: their hinge.

`Glow` is every emissive accent strip joined into one mesh. In Roblox it becomes a Neon part coloured from `rig.json`,
so don't rely on emissive textures.

**Triangle budgets** (whole asset):

| Asset | Max triangles |
|---|---|
| Rifle | 4,000 |
| Shotgun | 3,500 |
| DMR | 4,500 |
| Sidearm | 2,500 |
| Melee | 2,000 |
| Breaching charge | 2,500 |
| Drone | 5,000 |
| Destruction module | 3,000 per state |

Roblox's hard limit is 20k per mesh.

**Geometry.** Bevel with a modifier and apply it on export. No n-gons over 6 sides on curved surfaces, no zero-area
faces, no interior faces.

## 4. Sockets

Sockets are Blender empties named `S_<Name>`, with no parent, placed in asset space. They are **not exported to the
GLB**: export the selected mesh objects only. They go into `rig.json`.

| Socket | Firearm | Melee | Gadget | Meaning |
|---|---|---|---|---|
| `Grip` | yes (origin) | yes (origin) | yes | Right-hand hold point |
| `Support` | yes | no | optional | Left-hand hold point: handguard, pump, or second grip. Sidearms put it under the grip, cupping the right hand |
| `Muzzle` | yes | no | no | Barrel exit, for tracers and muzzle flash |
| `Sight` | yes | no | no | The point on the optic or iron-sight line the eye lines up with for aim-down-sights |
| `MagWell` | yes | no | no | Where the mag seats (same as the `Mag` pivot) |
| `Eject` | yes | no | no | Ejection port |
| `Charm` | yes | optional | no | Where the weapon charm hangs |
| `Tip` | no | yes | no | Blade tip, for melee hit traces |
| `Back` | optional | optional | optional | Where the item hangs on the back when holstered |

Extra sockets:

* The drone also has `S_CameraEye`, the centre of the lens.
* Destruction modules have `S_Center`.
* Doors also have `S_HingeTop` and `S_HingeBottom`.

### Rig check (tracker step 8, "Animation preparation")

Make two renders and check both before export:

1. **Hands render.** Place two blocky proxy hands at `Grip` and `Support`: 0.9 × 0.9 × 0.9 cubes in skin colour, each
   with a 1 × 1 × 2.6 sleeve block running back toward the camera.
2. **Moved-parts render.** Move every moving part:
   * mag 0.6 studs down and rotated 25°;
   * bolt or slide 0.25 back;
   * rotors 45°;
   * gimbal pitched 30°.

Save both in `renders/`. If a hand floats or clips, or a part swings about the wrong point, fix it before export.

## 5. rig.json

All coordinates are in Blender asset space (studs, Z up, front −Y). The Roblox side converts them.

```json
{
  "id": "ar47_vandal",
  "displayName": "AR-47 Vandal",
  "category": "weapons",
  "kind": "rifle",
  "contract": 1,
  "trisTotal": 3820,
  "bboxMin": [-0.2, -2.3, -0.9],
  "bboxMax": [0.2, 0.95, 0.55],
  "parts": {
    "Body": { "pivot": [0, 0, 0], "bboxMin": [-0.2, -2.3, -0.4], "bboxMax": [0.2, 0.95, 0.55], "tris": 3100, "material": "M_AR47_Body" },
    "Mag":  { "pivot": [0, -0.62, -0.05], "bboxMin": [-0.12, -0.85, -0.9], "bboxMax": [0.12, -0.4, -0.05], "tris": 260, "material": "M_AR47_Body" },
    "Glow": { "pivot": [0, 0, 0], "bboxMin": [-0.21, -1.9, 0.1], "bboxMax": [0.21, 0.2, 0.3], "tris": 120, "glowColor": [255, 122, 26] }
  },
  "sockets": {
    "Grip": [0, 0, 0], "Support": [0, -1.25, 0.05], "Muzzle": [0, -2.3, 0.22], "Sight": [0, -0.35, 0.62],
    "MagWell": [0, -0.62, -0.05], "Eject": [-0.12, -0.45, 0.2], "Charm": [0.12, -0.2, -0.2]
  },
  "palette": { "primary": [43, 45, 49], "secondary": [230, 228, 222], "accent": [255, 122, 26] },
  "skins": [ { "tier": "standard", "file": "skins/ar47_vandal_standard.png", "glowColor": [255, 122, 26] } ],
  "notes": "free text"
}
```

Every part must have `bboxMin` and `bboxMax`. Roblox re-centres each imported mesh on its bounding box, and the code
uses these values to put the pivots back.

## 6. Materials and textures

* One material per part, using a Principled BSDF with base colour, metallic, roughness and normal maps. Textures are
  1024 px for `Body` and 512 px for small parts, embedded in the GLB.
* House palette: graphite `#2B2D31`, off-white `#E6E4DE`, orange accent `#FF7A1A`, olive `#5C6340`, desert tan
  `#C8A97A`. Weapon-specific accents come from that weapon's sheet.
* Paint the text and logos from the sheets ("BLACKLINE", "AR-47", the /// marks) into the base colour. Keep them
  original and never use real brand marks.
* **Skins** are extra base-colour PNGs on the same UVs, each listed in `rig.json` with its glow colour.
  * Melee gets four: Standard, Rare, Premium, Animated.
  * Firearms get Standard plus at most one extra.
  * "Animated" is the Standard texture plus `"animated": true`; the Roblox code pulses the glow.

## 7. Export

1. Export glTF binary (`.glb`):
   * selected mesh objects only, with modifiers applied;
   * +Y up (Blender's default);
   * no animation, cameras, lights, empties or custom properties.
2. Write `<id>.rig.json` in the same run.
3. Re-import the GLB into a fresh scene and check:
   * the part names;
   * the triangle counts;
   * that the origin is still the Grip;
   * that the textures came through.

   If any check fails, the script must exit non-zero.

## 8. Renders

QC renders use **Cycles on the CPU** at 1280 × 720, 48 samples, denoised. This machine's integrated GPU can't handle
three sessions rendering EEVEE at once.

Shots:

* three-quarter hero view;
* side orthographic;
* top orthographic;
* the two rig checks;
* a skin strip (melee only).

Compare each shot with its sheet in `docs/blackline/reference/` and write what differs in the tracker.

## 9. The 12-step tracker (one per asset)

Copy `docs/blackline/trackers/TEMPLATE.md` into the asset folder as `TRACKER.md`, and tick each step only when it is
truly done.

* Steps 1–9 belong to the asset lane.
* Steps 10–12 belong to the main session: Roblox import, shop/loadout wiring, and play-testing.
