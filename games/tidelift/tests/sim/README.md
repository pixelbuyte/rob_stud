# Server simulation tests (no Studio)

Runs the real `src/shared` and `src/server` modules under the standalone Luau CLI with small Roblox
mocks and a fake clock, then drives scenarios only through remotes, prompts and snapshots (runs,
deliveries, tide stages, gate, lever, handoffs, disconnects, late join, replay).

```
python3 tests/sim/build.py src          # from games/tidelift; writes tests/sim/harness.luau
luau tests/sim/harness.luau             # prints "RESULT <n> pass, <m> fail"
```

`luau` is the Luau CLI from https://github.com/luau-lang/luau (releases include a Linux build).

Limits: CFrames are translation only, character overlap uses root points, raycasts are lookups over
MapSpec slabs, and engine event ordering is simplified. A pass here does not replace the Studio
rows in `docs/playtest.md`; it catches logic and contract regressions before them.
