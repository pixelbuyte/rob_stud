---
name: tidelift-playtest
description: Use when testing TIDELIFT (games/tidelift) in Studio, recording playtest results, or fixing an error pasted from Studio's Output - runs docs/playtest.md, the one- and two-client matrix, mobile and gamepad input checks, and regressions.
---

# TIDELIFT - playtest

Only while TIDELIFT is the active game. This skill adds TIDELIFT rows to the `studio-playtest`
matrix and uses its fix loop.

## The checklist

`games/tidelift/docs/playtest.md` is the checklist and the results table. Setup: `rojo serve`,
**Plugins → Rojo → Connect**, `Lighting.Technology = Future`, no Baseplate or spare SpawnLocation,
**View → Output** open.

| Section | Mode | Covers |
|---|---|---|
| 1 | Play (one client) | Spawn sees the goal, Start, claim, hook, carry, drop, win, Run Again, one delivery |
| 2 | Local Server, 2 players | Matching crane and pod, one owner, pings, exit and disconnect handoff |
| 3 | 1–2 clients | Double activation, console race, timeout, disconnects mid-motion, late join, replay, fall reset, Reset crane, keys |
| 4 | Device emulation | iPhone SE and a tablet: buttons clear of thumbstick and jump, labels fit, camera sees hook and ferry |
| 5 | Gamepad | Start, operate, exit and replay with native navigation |

Go to 3–4 clients once 2 clients pass. A real phone is its own row after emulation.

## Regressions after any fix

Always rerun 1.1–1.10, 2.5–2.7, 3.1 and 3.11. Then add the rows for the area you touched:

- Crane, pods or round flow: 1.5–1.9, 2.6, 3.3–3.5, 3.9.
- HUD or input: 3.7, 3.10, section 4, section 5.
- Map or safety: 1.2, 3.8.

## Fix loop

Follow `studio-playtest`: read the script and line, read that code, fix one cause, say what was
wrong and what changed in one line each, then ask the owner to press Play again. Common TIDELIFT
causes: a client module missing from `src/client`, a hand edit in `TideliftRuntime` (lost on
restart), the Baseplate template's SpawnLocation, a Rojo plugin that does not match the 7.4.x CLI,
and `GameConfig` left changed after the timeout test.

## Reporting

Mark a row **Passed** only with a result the owner supplied. Mark it **Failed** with what happened,
or **Pending** with the exact steps still to run. Never mark a row Passed from reading code or from
CI. Update the results table in `docs/playtest.md` only with owner-supplied results, and log every
`GameConfig` change in its tuning log.
