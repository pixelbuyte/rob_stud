# Studio tooling: cloud vs local sessions, and outside repos

Which tools each kind of Claude session can use, what a local session does better, and a review of
the outside repositories the owner suggested. Licences are as recorded when this was written: check
each repo's LICENSE file again before installing anything (CLAUDE.md rule 5: ask before adding a
dependency).

## 1. Cloud session vs local session

| Task | Cloud session (claude.ai/code) | Local session (owner's PC with Studio) |
|---|---|---|
| Write and refactor Luau, docs, skills | Yes | Yes |
| StyLua, Selene, Rojo build, CI | Yes (tools built in the session) | Yes (`aftman install`) |
| Strict type check (luau-lsp) | Yes, slow to set up (built from source each session) | Yes, fast, plus live errors in the editor |
| Live sync into Studio (`rojo serve` + Rojo plugin) | No | **Yes** |
| Drive Studio: build, run play tests, read Output (Roblox Studio MCP) | No | **Yes** |
| Script Analysis window | No | **Yes** (owner reads it or pastes it) |
| Two clients (Test > Clients and Servers) | No | **Yes** (owner starts it; Claude reads Output) |
| Device emulator (phone sizes, touch), real phone, real gamepad | No | **Yes** (owner holds the device) |
| Look at the build (screenshots, lighting, colour by eye) | Only from screenshots the owner sends | **Yes**, with Studio MCP or screen capture where enabled |
| Blender (Blender MCP), custom meshes, texture tools | No | **Yes** |
| Upload assets, publish, test purchases | No (needs the owner's account) | Owner only, after asking |

**Rule of thumb:** cloud sessions write code, contracts, docs and checks; local sessions see and touch
the running game. Hand work back and forth through the branch (`rob-clud_1`) and `docs/playtest.md`.

## 2. Local session prompt (copy into Claude Code on the PC that has Studio)

```
Repo: https://github.com/pixelbuyte/rob_stud  branch: rob-clud_1  (git pull first)
Read CLAUDE.md, docs/TOOLING.md, games/tidelift/GAME.md and games/tidelift/docs/playtest.md.

Setup (once): cd games/tidelift && aftman install && rojo serve default.project.json
In Studio: open a new Baseplate, connect the Rojo plugin, check Output is clean.
Roblox Studio MCP should be connected; if not, tell me and stop.

Do, in order, and record every result in docs/playtest.md (Seen / Not seen / Not run, with notes):
1. Solo pass of every playtest row for the current milestone through Studio MCP
   (start_stop_play, get_console_output, run_code to read state). Fix Output errors one at a time,
   re-run the checks in games/tidelift/README.md after each fix.
2. Ask me to start Test > Clients and Servers with 2 players, then walk the two-client rows with me
   (handoffs, disconnect during a lift, late join). Read both Outputs.
3. Ask me to open the Device emulator (iPhone SE landscape, a tablet) and a gamepad; check touch
   targets, safe insets and the prompt keys. I report what I see; you write it down.
4. Paste me the Script Analysis results to confirm, then fix any warnings in our code.
5. Lighting and colour: take screenshots if you can, compare with games/tidelift/docs/reference,
   and list fixes using the studio-visual-review skill. Change tuning only in GameConfig/Theme and log it.
Never publish, upload assets, spend Robux or merge to main. Commit to rob-clud_1 with a clear message,
push, and finish with the CLAUDE.md done report.
```

## 3. Outside repositories (owner's list of 25)

Verdict key: **Use** = useful now, no new dependency in the game. **Local** = useful only in a local
session. **Ask** = would add a dependency or an asset pipeline, needs the owner's yes. **Skip** = not
a fit for Roblox work.

| Repo | What it is | Licence | Verdict | Why |
|---|---|---|---|---|
| Roblox Studio MCP | Official MCP server that lets Claude drive Studio | MIT | **Local, top pick** | Builds, play tests and Output reading without copy-paste. Already used for the M1 solo pass. |
| Rojo | File sync and build for Roblox projects | MPL-2.0 | **Use** (already) | Our build pipeline. Local: `rojo serve` for live sync. |
| Roblox Creator Docs | Source of create.roblox.com docs | CC-BY-4.0 (docs) | **Use** | Ground truth for API names and limits; agents should check it instead of guessing. |
| luau-lsp | Luau language server and strict type checker | MIT | **Use** | Real `--!strict` checking in sessions (built from source; a CI step comes next). |
| Blender MCP | MCP bridge to Blender | MIT | **Local** | Custom meshes for crane cab, pods, props when parts look too blocky. Uploads need the owner. |
| Building Tools (F3X) | In-Studio building plugin | MIT (check) | **Local, optional** | Handy for the owner's manual tweaks; our maps are data-driven, so Claude does not need it. |
| Context7 | MCP that serves current library docs | MIT | **Local, optional** | Up-to-date API docs in a local session. Needs its own setup or key. |
| Superpowers | Claude Code skill pack (plans, TDD, debugging) | MIT | **Local, optional** | Good habits; overlaps with our studio skills and CLAUDE.md, so not copied in. |
| Anthropic Skills | Official skill examples and skill-creator | Mixed | **Use** (already available) | skill-creator patterns used for the studio skills. |
| Awesome Claude Skills | A list of community skills | List | **Use as reading** | Ideas only; review any skill's scripts before running. |
| RbxUtil | Sleitnick's utilities (Trove, Signal, Promise, ...) | MIT | **Ask** | Trove would tidy cleanup, but we already have Signal and explicit cleanup. Adds Wally. |
| Nevermore | Large Roblox framework (Quenty) | MIT | **Ask, probably skip** | Powerful but big; our games are small and already structured. |
| PartCache | Part pooling for many fast-moving parts | MIT | **Skip for now** | Only matters for bullets or debris in the hundreds; TIDELIFT moves a handful of parts. |
| glTF Transform | CLI to clean and compress glTF meshes | MIT | **Local, with Blender** | Clean meshes before Roblox import. |
| meshoptimizer | Mesh simplification and LOD library | MIT | **Local, with Blender** | Hit triangle budgets for phones. |
| Poly Haven | Free textures, HDRIs, models | CC0 | **Ask** | Licence is fine; each texture still needs an upload by the owner and provenance noted. |
| Material Maker | Node-based procedural texture tool (Godot-based) | MIT | **Ask** | Custom textures need uploads; matte built-in materials cover M1–M3. |
| ArmorPaint | 3D texture painting | zlib (source) | **Ask** | Same as Material Maker. |
| MaterialX | Film/VFX material standard | Apache-2.0 | **Skip** | Roblox does not read MaterialX. |
| Sverchok | Parametric node geometry for Blender | GPL-3.0 | **Local, optional** | Procedural kits in Blender; GPL applies to the add-on, not exported meshes. |
| BlenderGIS | Real-world terrain and map data into Blender | GPL-3.0 | **Skip** | Our harbours are designed, not real places. |
| Infinigen | Procedural natural and indoor scene generator | BSD-3 | **Skip** | Research tool; far too heavy for phone-friendly Roblox scenes. |
| BlenderProc | Synthetic image rendering for ML datasets | GPL-3.0 | **Skip** | Not a game tool. |
| WorldEngine | Plate-tectonics world map generator | MIT | **Skip** | Planet-scale maps; not our scale. |
| WaveFunctionCollapse | Tile and texture generation algorithm | MIT | **Skip for now** | Could inspire procedural layouts later; hand-authored layouts are better for M2. |
| TrenchBroom | Quake-family level editor | GPL-3.0 | **Skip** | Quake formats; no Roblox path. |

### Skills offered but not used
- **godot-game-stack**: for Godot projects. Our games are Roblox (Luau), so it does not apply.
- **material-maker**: custom textures need the owner to upload them, and the art rules prefer
  matte built-in materials. Revisit at the launch polish milestone if the owner wants custom textures.

### Custom skills made from the owner's list
The fifteen suggested skills overlap a lot, so they are folded into four studio skills:
`studio-environment` (environment, architecture, procedural, terrain, modular kits, lighting,
materials, environment VFX, storytelling), `studio-map-qa` (map QA and asset budgets),
`studio-visual-review` (visual quality review and reference-image analysis) and
`studio-blender-pipeline` (Blender Python, asset optimisation; local only).
