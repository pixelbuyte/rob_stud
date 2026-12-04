# Objective Case (`objective_case`): asset tracker

Reference: the production sheet's BRIEFCASE turnaround ("Objective Case"), supplied outside the repo (`.claude/uploads/.../576e3bbd-image.png`) · Lane: gear · Budget: 2,500 tris (main session's target)
Generator: `blackline/blender/gear/build_gear.py --only objective_case [--renders]` (spec in `gear_case.py`). QA summary: `report.json`.

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed (proportions, parts, palette and markings written down) | lane | ☑ | Module docstring in `gear_case.py`. The sheet shows a rugged hard case: reinforcing ribs, chunky corner guards, latches, a top carry handle and an orange chevron mark. Brief: graphite/charcoal, restrained orange, a hinged lid, a Handle socket (carried in Operations "Courier" mode), latches and an orange stripe. |
| 2 | Blockout (primitive proxy, correct length against R15) | lane | ☑ | 1.072 × 0.352 × 0.763 studs (X × Y × Z, with the handle). `renders/rigcheck_hands.png` shows the 0.9-stud proxy hand on the handle and the case hanging below. |
| 3 | Geometry (refined silhouette, separated exterior panels) | lane | ☑ | Split front / back. `Body` is the back half shell plus the seam lip, back ribs, four corner guards, two latches, the handle (posts, bar, rubber grip), two hinge knuckles and feet. `Lid` is the front half shell plus front ribs, four corner guards, two hinge knuckles and feet. |
| 4 | Surface details (bevels, grooves, vents, markings) | lane | ☑ | Weighted bevel (0.012, 1 segment); the ribs, knuckles and feet are left sharp. Painted orange stripe and an original `///` mark on the lid, panel grooves and a label plate. |
| 5 | UV mapping (no overlaps except mirrored trims, even texel density) | lane | ☑ | 198 charts at 317 px/stud on 1024, no overlaps. |
| 6 | Materials (PBR maps, palette, skins) | lane | ☑ | One material, `M_Case_Main` (base colour, packed metal/rough, normal; 3 embedded images). One `standard` skin. |
| 7 | Optimisation (under the triangle budget, parts merged, no hidden faces) | lane | ☑ | 1,476 tris (Body and Lid), within 2,500 (`report.json` `within_budget`). The first pass was 3,916 with 2-segment bevels, so it was cut to 1 segment with unbevelled ribs. |
| 8 | Animation preparation (pivots, sockets, both rig-check renders) | lane | ☑ | `Lid` pivots on the hinge line along the bottom edge (0, −0.004, −0.709) and opens about local X: `rig.json` `lid.openAngle` is +95, forward and down. Sockets: Grip = Handle (0, 0, 0), the carry bar; Core (0, 0, −0.395), the case centre; Back (0, 0.18, −0.333). `renders/rigcheck_moved.png`: the lid swings 95° forward about the bottom hinge, the knuckles stay on their axis and the latches stay on the Body. |
| 9 | Blender render (hero shot, orthographics, compared with the sheet) | lane | ☑ | Cycles CPU, 1280×720, 48 samples, denoised: `hero.png`, `side_ortho.png`, `top_ortho.png`, `icon.png` (256 px three-quarter view, transparent). There is no `compare_hero.png` because the sheet is not in `docs/blackline/reference`; it was compared by eye. It matches on the hard-case silhouette, ribs, corner guards, latches and top handle. Our orange is a stripe plus a `///` mark instead of the sheet's chevron logo. |
| 10 | Roblox import (MeshParts, rig built, scale checked in game) | main | ☐ | |
| 11 | Shop / loadout integration | main | ☐ | |
| 12 | Gameplay testing (held, fired or swung, reloaded, seen from a second client) | main | ☐ | |

QA verdict (qa-review): **SHIP**. It is within budget, the origin is at the Grip, the GLB re-imports exactly, and the
lid hinge is checked.
