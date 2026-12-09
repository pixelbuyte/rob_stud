# Monastery arena

A 4v4 team deathmatch map, and the home of two encounters: Bellvine (trap and rescue) in the greenhouse and the Roof Gnawer (defeat, claim, ride) in the rooftop courtyard. The visual references are the Monastery Plant Hazard and Monastery Monsters storyboards. The look is dusk-lit Gothic stone with warm lamps, ivy, purple and teal flowers, and plum banners with a gold diamond emblem. There are no religious symbols.

- Generator: `src/server/Map/MonasteryArena.luau`, with `build(parent, { replace })`. Every part is an anchored Studio Part. There are no meshes yet.
- Registration: `Config.Vote.Pool`, `Config.Maps.Monastery` (vote card "MONASTERY", placeholder thumbnail) and `Config.Arenas.Rotation`.
- Runtime: `ArenaSystem.init` builds the model into `ServerStorage.CrosswireArenas` when no `Monastery` model is there, then registers it like any other arena. Mode is `TDM` and DisplayName is `MONASTERY`.

## Layout

The map is about 224 x 164 studs including the walls, with the ground top at Y 0. X runs east and Z runs north. Teal spawns at -X and Amber at +X. Every team-side feature is an exact X mirror, so travel times from both spawns are the same.

| Area | Where | What's there |
|---|---|---|
| Spawn houses | X ±(86..110), Z -20..20 | Roofed house with 4 SpawnLocations per team. An 8-wide exit lane runs in front of it, behind a 12-high screen wall at X ±(75..78). There are two exits, at the lane's north and south ends. Each exit has a baffle wall (Z ±29..31) and a pier (X ±57..60) that block diagonal and corridor sightlines into it. |
| Side courts | X ±(30..75) | North: hedges, a ruined wall, a well, an obelisk, a flower bed. Middle: a low wall, crates, barrels, broken columns. South: a low wall, a cart, crates, and the ramp to the courtyard. |
| Cloister | X -30..30, Z -20..23 | Garth with a central fountain and 4 raised planters. Covered pillar walkways on the west and east sides (roof at Y 12), with parapets as cover. Low walls on the south edge. The 28-high rose-window wall on the north side has a glowing rose window and an arched door (X -5..5) into the north garden. |
| North garden walk | Z 23..40 | Hedges and lamps between the rose wall and the greenhouse. |
| Greenhouse | X -22..22, Z 40..76 (44 x 36) | Stone floor (top at Y 0.5), 3-high stone knee walls, glass up to Y 14, and a pitched glass roof (ridge at Y 22). A wide main door (X -8..8) faces south, and side doors (Z 46..54) open east and west, so it is a lane and not a dead end. Planters sit along the walls, outside a 15-stud circle around the plant. **The glass collides but lets shots through (CanQuery off).** |
| Corridor | Z -26..-20 | Open strip between the cloister and the undercroft. |
| Undercroft | X -30..30, Z -78..-26, Y 0..14 | Pillared hall under the courtyard. Three arches face north, and there is one door at each side (Z -76..-71). Inside: low walls and crate stacks. |
| Rooftop courtyard | X -30..30, Z -78..-26, floor at Y 16 (60 x 52) | Crenellated parapets. A covered arcade runs along the south side (Z -78..-70, roof at Y 27..28.5). The back wall rises to Y 34, with the dragon's perch ledge at its centre. The landing pad is near the north edge. Planter cover is in the corners only, so the middle stays open for the pounce circle. The sky is open above. |
| Ramps | X ±(31..40), ground at Z -30 up to Y 16 at Z -62 | One ramp per side (west near Teal, east near Amber). Each ends on a landing that enters the courtyard through a parapet gap at Z -70..-62. |

Folders inside the `Monastery` model:

- `Gameplay`: collision and shot geometry.
- `Cosmetic`: no collision, CanQuery off.
- `Spawns`
- `Encounters`
- `ArenaLighting`: dusk, ClockTime 18.1, with Atmosphere, ColorCorrection and Bloom.
- `SpectatorView`: the team-picker camera, looking at the courtyard side from the south.

The model has these attributes: `DisplayName`, `Mode`, `MapId = "monastery"`, `Generated = true`, and `PartCount`.

## Encounter anchors (contract: do not rename)

All anchors are anchored. Markers are invisible, with CanCollide, CanQuery and CanTouch off.

| Path under `Monastery.Encounters` | CFrame / size |
|---|---|
| `Bellvine.BellvineRoot` | (0, 0.5, 57): the plant base on the greenhouse floor top. LookVector is -Z, toward the main door. Open floor is clear for at least 15 studs around it. |
| `Bellvine.GreenhouseZone` | Box with centre (0, 11.25, 58) and size 42 x 21.5 x 34: the greenhouse interior. |
| `Bellvine.RescueWaypoint` | (0, 3, 37): just outside the main greenhouse door. |
| `RoofGnawer.Perch` | (0, 35, -76.5): the top of the perch ledge on the courtyard back wall. LookVector is +Z, into the courtyard. |
| `RoofGnawer.CourtyardZone` | Box from X -30..30, Y 16..28, Z -69..-26 (open courtyard floor; the roofed arcade is left out so the pounce never lands under its roof). |
| `RoofGnawer.AirspaceZone` | Box from X -42..42, Y 16..72, Z -68..-18. It covers the open courtyard, the ramp landings and the corridor airspace. It stops at Z -68, so the arcade roof (Z -78..-69.5, Y 27..28.5) and the perch ledge are outside it. Spawns are 40+ studs away. Its edges are marked in the map by a faint violet neon frame at Y 34 with corner beacons (cosmetic `AirspaceEdge` / `AirspaceBeacon` parts). |
| `RoofGnawer.LandingPad` | **Visible**, collidable, CanQuery on. A Cylinder at (0, 16.15, -36) with diameter 16, rotated so its axis is vertical. Use `.Position`, not its rotation. A gold neon ring and diamond marker surround it (in Cosmetic). |
| `RoofGnawer.RestSpot` | (0, 16, -54): courtyard floor top. LookVector is +Z (north). |

Encounter systems should spawn their creature models under `Encounters` (or another runtime folder) and remove them on round reset or arena change. The generator never touches them after build.

## Bake into the place (optional)

You only need to bake if you want to hand-edit the map in Studio. Run this from the Studio command bar in edit mode:

```lua
require(game.ServerScriptService.CrosswireServer.Map.MonasteryArena).build(game.ServerStorage.CrosswireArenas, { replace = true })
```

A baked copy takes priority over the generator, because ArenaSystem builds only when the model is missing. After editing the generator, re-run the line above, or delete the baked `Monastery` so the server builds it fresh. To look at the map, temporarily drag the model into Workspace, or play with `/cwmap Monastery` (then `/cwsolo`).

## Not verified yet (Studio was off limits)

These checks were static only: selene (Roblox std), StyLua and `rojo build`. The things below still need a look in Studio:

- Part count (estimated at about 1,000) and frame time on a phone.
- The orientation of the greenhouse gable wedges. They are cosmetic, and should be tall at the ridge.
- Bot pathfinding up the ramps and through the undercroft.
- Spawn exit sightlines in a real 4v4.
- How the lighting reads at dusk.
