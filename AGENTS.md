# AGENTS.md: how agents work on BLACKLINE

BLACKLINE is the competitive Roblox FPS this repository is turning into. The full brief is
`docs/blackline/BRIEF.md`, and the reference sheets are in `docs/blackline/reference/`. The older CROSSWIRE notes in
`CLAUDE.md` still describe the code that exists today.

## Who owns what (parallel sessions share one folder, so never write outside your lane)

| Lane | Session | Writes only to | Never touches |
|---|---|---|---|
| Main (integration) | the main session | `src/`, `tools/`, `default.project.json`, root docs, git, Roblox Studio | lane folders, except to read them |
| Weapons (firearms) | "BLACKLINE · Guns" | `blackline/blender/weapons/`, `blackline/assets/weapons/` | `src/`, Studio, git |
| Gear (melee + gadgets) | "BLACKLINE · Melee + gadgets" | `blackline/blender/gear/`, `blackline/assets/melee/`, `blackline/assets/gadgets/` | `src/`, Studio, git |
| Destruction kit (Blender) | "BLACKLINE · Destruction kit" | `blackline/blender/destruction/`, `blackline/assets/destruction/`, `blackline/blender/vfx/`, `blackline/assets/vfx/`, `blackline/blender/hq/`, `blackline/assets/hq/` | `src/`, Studio, git |
| Titan open world (research, world data, images) | "Project Titan" and its sub-sessions | `titan/` | `src/`, other lane folders, Studio, git |
| Animation (Blender) | "BLACKLINE · Guns" (for now) | `blackline/blender/anim/`, `blackline/assets/anim/` (main wrote `r15_dims.json` there from Studio) | `src/`, Studio, git |
| Environment services (Luau) | "BLACKLINE · Environment services (Luau)" | `src/server/Environment/`, `src/client/Environment/`, `src/shared/Environment/` | blackline asset folders (read only), other `src/` files, Studio, git |

* **Only the main session uses Roblox Studio** (MCP or computer use). There is one Studio and one place, so two
  drivers would break each other's play tests.
* **Only the main session runs git.** Lanes leave their files uncommitted, and the main session checkpoints them.
* Need something outside your lane, like a new remote, a Config key or a change to a shared library? Message the main
  session instead of editing it.
* Never publish the place, spend Robux, buy assets or create developer products. Those need the owner's explicit yes.

## Assets

Follow `docs/blackline/ASSET_CONTRACT.md` exactly. In short:

* 1 Blender unit = 1 stud, Z up, front along −Y, origin at the Grip.
* Every moving part is a separate object with its pivot on its hinge.
* Sockets are written to `<id>.rig.json`.
* QC renders use Cycles on the CPU.
* Every asset keeps a 12-step `TRACKER.md`.

## Luau conventions

* `--!strict` everywhere. Systems are ModuleScripts with a two-phase `init()` / `start()` lifecycle. There is one
  server Script (`src/server/init.server.luau`) and one LocalScript (`src/client/init.client.luau`).
* Tuning numbers live in config modules (`src/shared/Config.luau`, and `src/shared/Weapons/` for weapon data), never
  inline.
* The server owns every result that matters: ammo, fire timing, hits, damage, score, inventory, currency, destruction
  state. The client predicts audio and visuals only. Validate every remote argument (type, finite, range, rate).
* Remotes are declared in `src/shared/Net.luau`. The Environment lane declares its own in
  `src/shared/Environment/EnvNet.luau`.
* Code reaches Studio through `node tools/studio/sync.mjs --studio <id>` (main session only).

## Done means verified

Don't tick a tracker step or a TASKS.md item because a file exists. Run the script, look at the render or the play
test, and only then tick it. Write down anything you couldn't verify.
