--!strict
-- Floodline Station layout constants (studs). An open-air station plaza split by a canal.
-- Teal enters from the west (-X), Amber from the east (+X). The map is mirror-symmetric
-- across X = 0, so both station entrances have identical travel times to the Core.
--
--   Z=+60 ┌──────────────────────── stone boundary ────────────────────────┐
--         │            ══════ track bed + parked train car ══════           │
--   Z=+34 │ ramp ═══ UPPER TRAIN PLATFORM (Y=22) on stone arches ═══ ramp   │
--         │   gate▐   (shutter gates at X=±17, signal gantry at X=0)  ▌gate │
--         │            ┌ canal ┐  pier: Core + signal booth (Y=12)          │
--   Z=  0 │ STATION ▲ pad  kiosk ║ STRIPED DECK ║ kiosk  pad ◆ STATION      │
--         │            │ dry landing under the deck, water beside it        │
--         │ ramp↓ to the canal walk (each side, south)                      │
--   Z=-60 └──────────────────────────────────────────────────────────────────┘
--          X=-90                    X=0                              X=+90

local Layout = {}

Layout.MapName = "FloodlineStation"
Layout.Footprint = Vector3.new(180, 60, 120)
Layout.BoundsMin = Vector3.new(-90, -6, -60)
Layout.BoundsMax = Vector3.new(90, 60, 60)

-- Levels (walking surface tops)
Layout.CanalBedY = -0.6 -- shallow water you can wade through
Layout.LowerY = 0 -- dry canal walks + dry landing
Layout.MainY = 12 -- plaza, bridge deck, Core pier (12-stud split above the lower lane)
Layout.PlatformY = 22 -- upper train platform

-- Canal and bridge
Layout.CanalHalfWidth = 16 -- canal spans X in [-16, 16]
Layout.WalkInner = 11 -- canal walks run along X in [11, 16] on both banks
Layout.DeckHalfWidth = 8 -- deck spans Z in [-8, 8] between the fixed side girders
Layout.DeckThickness = 1.6
Layout.DeckRetractDistance = 16 -- each half slides 16 studs under the plaza
Layout.LandingHalfZ = 9 -- dry landing under the deck: X in [-11, 11], Z in [-9, 9]

-- Core pier (permanent ground beside the deck)
Layout.PierHalfX = 6 -- 10-stud gap to the plaza edge: too far to jump
Layout.PierMinZ = 8
Layout.PierMaxZ = 22
Layout.CoreHome = Vector3.new(0, 15.7, 12.5)

-- Upper train platform and its shutter gates
Layout.PlatformMinZ = 26
Layout.PlatformMaxZ = 42
Layout.PlatformHalfLength = 64
Layout.GateX = 17
Layout.ShutterHeight = 10
Layout.ShutterStowRise = 11.5

-- Spawns and deposits (Teal values; Amber mirrors X)
Layout.DepositCenter = Vector3.new(-50, 12.15, 0)
Layout.TerraceY = 16 -- station entrances sit 4 studs up: spawns overlook mid, wide steps down
Layout.DepositRadius = 5

return Layout
