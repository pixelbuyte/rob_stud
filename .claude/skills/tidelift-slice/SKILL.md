---
name: tidelift-slice
description: Use when implementing a gameplay, map or UI change for TIDELIFT (games/tidelift) - reads the GAME.md contracts and MapSpec, builds one playable change, runs the stylua, selene and rojo checks, and writes down the manual Studio verification.
---

# TIDELIFT - one playable slice

Only while TIDELIFT is the active game. This skill adds to `studio-luau`, `studio-art` and
`studio-build`; it never loosens them.

## Read first

1. `/CLAUDE.md`, `docs/DESIGN_RULES.md` (and `docs/MONETIZATION.md` if anything is paid).
2. `games/tidelift/GAME.md`: the current milestone, the invariants and the module contracts. Use the
   exact API names, argument order and return types listed there.
3. `games/tidelift/src/shared/`: `MapSpec` (the map's source of truth), `GameConfig` (every tuning
   number), `Theme`, `RoundTypes`, `Net`, `CraneMath`, `RigPose`.
4. `docs/ideas/tidelift/project-notes.md` for the movement, input, crane, HUD and round-flow rules.

## Steps

1. Pick **one** change inside the current milestone. Write one line for what changes and one line
   for what a tester will see in Studio.
2. Find the module that owns it in GAME.md. If the change needs a new or different contract (a
   shared module, a remote, a snapshot field), stop and propose the GAME.md edit first.
3. Build the smallest change that works:
   - Geometry in `MapSpec` only. Never hand-edit `Workspace.TideliftRuntime`.
   - Numbers in `GameConfig` only. Colours from `Theme` only. No Neon, no BrickColor, no emoji.
   - The server owns state. Clients send intent through `Net` remotes, and the server validates it.
   - Delayed callbacks re-check `roundId` (and `planId` for crane steps). Disconnect every
     connection when its round, player or plan ends.
   - No asset IDs except the built-in `rbxasset://sounds/...` client sounds.
4. Re-read the diff slowly: Luau type errors, nil access, wrong Roblox API names, missing returns,
   and any yield between a check and its write.
5. Run the checks that are available, from `games/tidelift`:

   ```sh
   stylua --check src
   selene generate-roblox-std
   selene src
   rojo build default.project.json -o Tidelift.rbxlx
   ```

   Record each exact command and its result. If a tool is missing, write "not run" and why.
6. Write down the manual verification as numbered Studio steps. Point at rows in
   `games/tidelift/docs/playtest.md`, and add rows there when the change adds behaviour.
7. Stop for a playtest. Do not start the next change.

## Report

Use the done report from `/CLAUDE.md`. "Checks run" lists only commands you actually ran. "Still
needs Studio / device" lists the playtest rows to run. Never claim a Studio test ran unless the
owner supplied the result.
