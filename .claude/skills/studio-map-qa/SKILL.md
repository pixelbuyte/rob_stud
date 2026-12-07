---
name: studio-map-qa
description: Use when checking a Roblox map in this repo for walkability, safety, clearance and part budgets - runs numeric geometry rules against the map data module without Studio, reports a pass/fail table, then lists the checks that still need Studio.
---

# Map quality assurance

Most map bugs are numbers: a ramp too steep, a gap too wide, a crane that clips a post. Check them
in the map data module (TIDELIFT: `games/tidelift/src/shared/MapSpec.luau`) before anyone opens
Studio. Limits are studio starting values; a game's `GAME.md` or config overrides them, and every
change is logged in the game's docs.

## Geometry rules

Engine defaults assumed: WalkSpeed 16, JumpHeight 7.2 studs (JumpPower 50 lifts about 6.4),
`Workspace.Gravity` 196.2, R15 character about 5 studs tall and 2 wide. If the game changes any of
these in its config, recompute.

| Rule | Limit (starting value) | Why |
|---|---|---|
| Walkable slope | <= 35 degrees | Humanoid `MaxSlopeAngle` defaults to 89, so the engine blocks almost nothing. Our cap keeps ramps readable on a thumbstick. Surfaces that must block are vertical |
| Step on a required route | 0, use ramps (walk-up risers <= 1 stud, verify in Studio) | Co-op routes never need a jump |
| Optional jump-up ledge | <= 5 studs | Default jump lifts the feet about 6.4–7.2 studs |
| Ledge that must block | >= 14 studs, or a ceiling | Players stand on each other's heads |
| Gap in a walkway | <= 0.5 studs | Seams only |
| Optional jump gap | <= 6 studs | Flat airtime 2·sqrt(2·7.2/196.2) ≈ 0.54 s, × 16 ≈ 8.7 studs |
| Rail height | 3–3.5 studs (TIDELIFT 3.2) | Stops walk-offs, not jumps. Anything that must contain players also needs a fall reset |
| Headroom | >= 10 studs over walks, >= 13 where players jump | Head bonks and camera clipping |
| Path width | >= 8 main routes, >= 12 ramps and chokepoints, >= 6 side paths | Four players pass; the camera stays free |
| Spawn | On a floor top in the safe zone, goal in view, >= 8 studs from hazards and moving-part paths, room for the whole crew | `DESIGN_RULES.md` section 1 |
| Fall coverage | Every off-route point lands below the reset height, or on ground that walks back to spawn within these caps | No stuck pockets. `FallenPartsDestroyHeight` (-500) is not a design |
| Floating parts | Every part rests on, hangs from or attaches to something, unless the data says so | Reads as a bug in screenshots |
| Coplanar faces | No two visible faces < 0.01 studs apart, facing the same way, overlapping | Z-fighting flicker. Lift markers >= 0.05 (TIDELIFT `DISC_LIFT`, `BAR_TOP_INSET`) |
| Moving-part clearance | Swept box of each moving part plus its load clears static geometry by >= 1 stud and stays out of route head space, unless non-colliding by design | TIDELIFT: carried pod bottom Y 21 over tide gauge top Y 20 |
| Prompt reach | A walkable floor point within each prompt's max distance; prompts sharing a key never overlap | TIDELIFT playtest row 3.12 |
| Bounds | Inside ±900 studs; no part over 2048 on an axis | `studio-build` |

## Scripted check (no Studio)

Write a throwaway script in the scratchpad, not the repo. Propose a permanent check (and a CI step)
only if the owner wants one. A data-only Luau module loads into Python with a few rewrites:

```python
import math, re, sys
from collections import namedtuple
V = namedtuple("V", "x y z")
def _t(*a, **k):  # Luau table: array part -> list, keyed part -> dict
    return list(a) if a else {key.rstrip("_"): v for key, v in k.items()}
def load(path, root="MapSpec"):
    s = open(path).read()
    s = s[s.index(f"local {root} = {{}}"):]                       # skip the export type blocks
    s = re.sub(r"--[^\n]*", "", s)                                 # comments
    s = re.sub(r"::\s*\{[^}]*\}", "", s)                           # casts like :: { SlabSpec }
    s = re.sub(r"Enum\.\w+\.(\w+)", r'"\1"', s)
    s = s.replace("Vector3.new(", "V(").replace("{", "_t(").replace("}", ")")
    s = re.sub(r"\bnil\b", "None", re.sub(r"\btrue\b", "True", re.sub(r"\bfalse\b", "False", s)))
    s = re.sub(r"\b(from|in|is|not|and|or|class|def|lambda)\s*=(?!=)", r"\1_ =", s)  # Python keywords
    s = re.sub(r"^local\s+", "", s, flags=re.M)
    s = re.sub(rf"^{root}\.(\w+)\s*=", rf'{root}["\1"] =', s, flags=re.M)
    s = re.sub(rf"^return {root}\s*$", "", s, flags=re.M)
    env = {"V": V, "_t": _t}
    exec(s, env)
    return env[root]
```

1. Load the module, then write one small function per rule that appends `(rule, value, limit, ok)`.
   Slope: `degrees(atan2(abs(to.y - from.y), hypot(to.x - from.x, to.z - from.z)))`; TIDELIFT
   `DockRamp` gives 19.4. Ramp ends must sit on a floor top; the reset net must cover every floor.
2. Read limits the game already owns from its config (TIDELIFT `GameConfig.FallResetY`), not
   from memory.
3. Print the report table, exit non-zero on any fail, and run it:
   `python3 -I <script> games/<name>/src/shared/MapSpec.luau`.
4. If the module holds functions or computed tables, the loader fails loudly. Then assert in Luau
   from the Studio command bar (owner runs it), or ask before adding a Luau runtime such as Lune.

## Part and instance budgets (starting values, ours)

| Item | Budget | Rule |
|---|---|---|
| Parts in the generated map folder | Graybox <= 1,000; dressed <= 5,000 | Merge repeats into longer parts; cut props before routes |
| Unions | 0 in generated maps | Parts, or an approved MeshPart (`studio-blender-pipeline`) |
| `Anchored` | true on every static part | Moving machinery is server-driven |
| `CastShadow` | false on parts under ~2 studs, transparent parts, markers, prompt anchors | Shadow cost with no read |
| Decoration collision | `CanCollide`, `CanTouch`, `CanQuery` all false | `CanQuery` only turns off when `CanCollide` is false |
| Shadow-casting local lights | <= 4 per view | `studio-environment` |
| Scripts inside map geometry | 0 | No free models with scripts (CLAUDE.md rule 6) |

## Streaming

- New places have `StreamingEnabled` on by default. A client holds only what has streamed in:
  client code uses `WaitForChild` with a timeout and handles nil.
- Models a client reads or copies every frame use `ModelStreamingMode = Persistent` (TIDELIFT
  `CraneRig`, `Pod1`). Keep that list short. Use `Atomic` for a model that must arrive whole.
- Check the Creator Docs for current `StreamingMinRadius`/`StreamingTargetRadius` defaults before
  relying on a radius. A small map can still stream.

## Report

```
| Rule | Value | Limit | Result |
|---|---|---|---|
| Ramp DockRamp slope | 19.4 deg | <= 35 | pass |
| Path HighCatwalk width | 8 | >= 8 | pass |
```

Under the table, each fail with the exact data change that fixes it (field, old value, new value).
Then the done report from `CLAUDE.md`; "Checks run" names the script and its exit code.

## Studio only (owner runs, never claimed without their result)

1. MicroProfiler (Ctrl+F6 in a play session): frame time on the busiest view.
2. Render stats (Shift+F2) and the Developer Console (F9) Memory tab: draw calls, triangles,
   instance count. Check the Creator Docs if a shortcut has moved.
3. Device emulator: layout, camera and reach only. It does not show phone frame time.
4. One real mid-range phone: 30+ FPS gate (`DESIGN_RULES.md` section 8).
5. Graphics quality at its lowest: lighting and signals still readable.
6. Walk every route with 4 clients: stuck spots, camera clipping, crowding at chokepoints.
