# Server simulation tests (no Studio)

Runs the real `src/shared` and `src/server` modules under the standalone Luau CLI with small Roblox
mocks and a fake clock, then drives scenarios only through remotes, prompts and snapshots (runs,
deliveries, tide stages, gate, lever, handoffs, disconnects, late join, replay).

Milestone 3 adds mocked `DataStoreService` (failure queue `DS_FAIL`, `DS_FAIL_ALL`,
`DATASTORE_DISABLED`, latency and request budget; `newDataStoreService()` gives a second simulated
server its own storage), `AnalyticsService` (`ANALYTICS_FAIL`), `IS_STUDIO`, `game.JobId` and
`CLOSE_HANDLERS`. The scenarios cover the list in `GAME.md` "Simulation tests": per-pod payout and
`BoltsEarned`, failed and 0-pod runs, rejoin, `EquipPaint` validation, operator paint in the
snapshot, a full DataStore outage with a late load, analytics failures, idempotent retried saves,
locks across two servers, Studio memory mode, unlock thresholds, `BindToClose` and grant overflow,
plus the review fixes: grants carried across a failed release to a same-server rejoin (E10), close
with a late claim in flight (E11), and unlock cues and paint refusals without a loaded base (E12).

```
python3 tests/sim/build.py src          # from games/tidelift; writes tests/sim/harness.luau
luau tests/sim/harness.luau             # prints "RESULT <n> pass, <m> fail"
```

`luau` is the Luau CLI from https://github.com/luau-lang/luau (releases include a Linux build).

Limits: CFrames are translation only, character overlap uses root points, raycasts are lookups over
MapSpec slabs, and engine event ordering is simplified. A pass here does not replace the Studio
rows in `docs/playtest.md`; it catches logic and contract regressions before them.
