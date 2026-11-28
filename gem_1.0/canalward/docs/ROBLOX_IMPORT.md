# Canal Ward: Roblox import and weather setup

These files were **not** imported into Studio from this session: nothing was uploaded, and the open CROSSWIRE place was not touched. Do this in a **new, separate place**.

## 1. Import the map

| File(s) | What it is | Explorer |
|---|---|---|
| `exports/groups/B_*.glb` (10) | One merged model per building, one MeshPart per material, plus `<Building>_Collision`. Origin is the footprint centre at sidewalk level (Blender z 0.5). | `Workspace.CanalWard.Buildings` |
| `exports/groups/Street_Ground.glb` | Promenade, roads, sidewalks, dock setts, kerbs, canal walls, towpath and stairs, canal water plane, markings | `Workspace.CanalWard.Street` |
| `Bridge_Road.glb`, `Bridge_Foot.glb` | Road bridge (stone parapets, iron girders, lamps) and iron footbridge | `Workspace.CanalWard.Street` |
| `Quay_Furniture.glb`, `Dock.glb`, `Market_Canopy.glb` | Railings, lamps, bollards, ladders, benches, shelter, café terrace; containers, crane, skiffs, ropes; market canopy with stalls and lanterns | `Workspace.CanalWard.Street` |
| `Neon_Signs.glb`, `Alley_Dressing.glb`, `Street_Props.glb`, `Vehicles.glb` | Neon blades and boxes; lantern strings, cables and alley clutter; drains, vents, puddles, pedestrians; cars | `Workspace.CanalWard.Street` |
| `Background.glb` | Low-detail blocks and skyline beyond the play space, lit windows, the distant bridge (optional) | `Workspace.CanalWard.Backdrop` |
| `exports/kit/<Module>.glb` | Every module the map uses, one per file at the origin | `ServerStorage.CWKit` (kit route only) |

Steps:

1. **Scale check first.** File → Import 3D → `exports/kit/CanalLamp.glb`, units = studs.
   * The post is **12.2 studs** tall and the lantern hangs 2.35 studs out.
   * Next to a default R15 character, the railing (`Quay_Railing_8`, 3.6 studs) comes about to chest height.
2. **Import the groups.** File → Import 3D, multi-select `exports/groups/*.glb`, with these importer settings:
   * Anchored **on**
   * Merge meshes **off**
   * Import only as model **on**
   * Upload to Roblox **on**
3. **Position.**
   * All groups share one origin, the centre of the road bridge at road level.
   * If the importer re-centres a model, move it so `Street_Ground` sits with the road at Y = 0.
   * Building origins are listed in `exports/export_report.json` under `origin`, in Blender XYZ (Roblox = `(x, z, -y)`).
4. **Collision.** Run the District 09 command-bar snippet (`../district09/docs/ROBLOX_IMPORT.md`, step 3) with `workspace.CanalWard` instead of `workspace.District09`.
   * Then set `CollisionFidelity = PreciseConvexDecomposition` on `Street_Ground_*`, `Bridge_Road_*` and `Bridge_Foot_*`, so stairs, the towpath and the arched footbridge deck are walkable.

## 2. Set up scripts

| Instance | Source file |
|---|---|
| `ReplicatedStorage.WeatherConfig` (ModuleScript) | `tools/roblox/WeatherConfig.luau` |
| `ServerScriptService.WeatherServer` (Script) | `tools/roblox/WeatherServer.server.luau` |
| `StarterPlayer.StarterPlayerScripts.WeatherClient` (LocalScript) | `tools/roblox/WeatherClient.client.luau` |
| `ServerStorage.CWLayout` (ModuleScript) | `exports/roblox/CWLayout.luau` |
| `ServerStorage.CWLights` (ModuleScript) | `exports/roblox/CWLights.luau` |
| `ServerStorage.CWPlace` (Script, **Disabled**) | `tools/roblox/CWPlace.server.luau`. Run it once from the command bar, then delete it |

`CWPlace` does the following:

* Adds the 70 lamp, neon, shop and lantern lights. Only lamps and street lights cast shadows.
* Sets Neon on emissive parts.
* Makes puddles and the canal reflective glass, and tags them for ripples.
* Adds the drip edges and steam vents.
* Fills the canal with **Terrain water**, which is swimmable, reflective and waved. The water MeshPart is then hidden.
* Set `ROUTE = "kit"` at the top to clone the street dressing from `ServerStorage.CWKit` instead of using the merged groups.

## 3. Upload the particle sprites and pick sounds

* Asset Manager → Import `exports/roblox/textures/`: `rain_streak.png`, `splash.png`, `ripple.png`, `drip.png`, `mist.png`.
  * Paste the ids into `WeatherConfig.Textures`.
  * With empty ids the rain falls back to stretched default sprites, so it still works but looks rougher.
* `WeatherConfig.Sounds`: a looped rain bed, a looped "rain on roof" (it plays under cover) and one or two thunder clips. Use audio you have rights to; empty ids skip that sound.

## 4. Lighting (WeatherServer applies it at start)

* **Studio-only setting:** Lighting.Technology = **Future**. It can't be set from scripts, and it is needed for the lamp shadows and neon light on wet surfaces.
* **Set by WeatherServer:**
  * ClockTime 19.15, Brightness 1.1, EnvironmentSpecularScale 1.
  * Atmosphere: Density 0.42, Haze 2.4, Color `#6E7680`, Decay `#5C544C`.
  * Clouds: Cover 0.93.
  * Bloom: Intensity 0.55, Threshold 1.15.
  * ColorCorrection: Saturation −0.12.
* **Turning it off:** set `WeatherConfig.Lighting.Apply = false` to keep your own lighting.

## 5. Check in Play mode (two clients: Test → Clients and Servers → 2 players)

* **Rain coverage.** Rain falls everywhere outdoors and stops over you under the market canopy, the shelter, awnings and the road bridge. The rain bed crossfades to the roof loop there.
* **Splashes and ripples.** Splashes land on open ground only, never under the canopy. Ripples appear on puddles and the canal.
* **Drips.** Drips run off awning fronts and the canopy eaves within 90 studs of the camera.
* **Lightning.** Both clients flash on the same strike. Thunder arrives later the further away the strike is.
* **Rain level.** The rain level drifts between steady and downpour bursts, and both clients match (`ReplicatedStorage.CW_Weather.Rain`).
* **Walkability.** The towpath stairs (west and east ends), the footbridge arch and the ladders are walkable or climbable.
* **Phone performance.** Device emulator → a mid-range phone. Effects drop to about 60% on touch devices and scale with the graphics quality slider. Check the frame rate in the neon alley and on the promenade.

## Budgets

* **Triangle cap:** 20,000 triangles per MeshPart; anything over is split into `_c0`, `_c1`… (`exports/export_report.json` → `over_limit`).
* **Rain particle budget at quality 10, intensity 1:** about 900 + 260 streaks/s, about 140 splashes/s and drips only within 90 studs. Halve `Particles.RainRate` if the phone test struggles.
