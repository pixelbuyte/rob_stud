--!strict
-- Frostline environment placements (brief section 10: breakable laboratory glass, destructible interior panels).
--
-- Layout space = Roblox axes of gem_1.0/frostline/exports/roblox/FrostlinePlacements.luau (already Y up).
-- MapPlacer applies the arena's "LayoutOrigin" attribute (CFrame, default identity) on top.
--
-- Only two buildings can be entered: A_Research (furnished, floor y 4.05) and G_CentralOps (an empty hall on a
-- 2-stud plinth, double doors north and south). Every spot was checked against all 1,160 placements.
--   * A_Research: the desk / server corner on the east side becomes a glazed lab office: a plaster partition from the
--     south wall plus a glazed run with one breakable window, leaving a 4-stud opening by the shelves. The office keeps
--     its own exterior door in the east wall.
--   * G_CentralOps: a plaster baffle across the middle of the hall breaks the straight north-south door-to-door line.
-- Not placed (needs a map kit change): the garage and vehicle-bay roll-up doors are modelled closed with solid
-- collision, and the double doors' leaves are baked into the wall mesh, so neither can become an automated door yet.
-- Snow and ice impacts come from EnvConfig.Surfaces (snow, ice) through the parts' Roblox materials.

local Y_LAB = 4.05
local Y_OPS = 2
local Y_YARD = 0.45 -- packed snow where the yard props stand (the drifts around it are uneven: check in Studio)

return {
	arenaId = "Frostline",
	boundsMin = Vector3.new(-150, -2, -125),
	boundsMax = Vector3.new(150, 60, 110),
	spawnClearance = 8,
	coverSpawnClearance = 24, -- barriers: bikes spawn up to ~20 studs from a team spawn

	destructibles = {
		{ id = "Lab_Partition", kit = "wall_plaster", pos = Vector3.new(-50.5, Y_LAB, -36.6), rotY = 90 },
		{ id = "Ops_Baffle", kit = "wall_plaster", pos = Vector3.new(-49, Y_OPS, 17), rotY = 0 },
		-- lane cover (barrier_cover) on the packed-snow yard (props sit at y 0.45): the mid band z -19..-9 between the
		-- spawns (West ~(-100, -30), East ~(100, 5)) and the south lane z 46..66. 8-stud lane free past both ends.
		{ id = "Mid_CoverW", kit = "barrier_cover", pos = Vector3.new(-60, Y_YARD, -14), rotY = 0 },
		{ id = "Mid_CoverC", kit = "barrier_cover", pos = Vector3.new(-15, Y_YARD, -16), rotY = 0 },
		{ id = "Mid_CoverE", kit = "barrier_cover", pos = Vector3.new(40, Y_YARD, -12), rotY = 0 },
		{ id = "South_CoverW", kit = "barrier_cover", pos = Vector3.new(-60, Y_YARD, 56), rotY = 0 },
		{ id = "South_CoverC", kit = "barrier_cover", pos = Vector3.new(-25, Y_YARD, 58), rotY = 0 },
		-- security cameras, 9 up, both watching the mid band: Hab Hut's north wall and the Lab Annex's south wall
		{ id = "Cam_HabHut", kit = "security_camera", pos = Vector3.new(-5, 9, 16.98), rotY = 0 },
		{ id = "Cam_LabAnnex", kit = "security_camera", pos = Vector3.new(10, 9, -30.91), rotY = 180 },
	},

	glazing = {
		-- continues the lab partition from z -40.6 to -47.6; the window is centred (sill 3.5 matches the exterior ones)
		{ id = "Lab_Glazing", pos = Vector3.new(-50.5, Y_LAB, -44.1), rotY = 90, length = 7, height = 11,
			thickness = 0.6, windowCentres = { 0 }, sill = 3.5, joins = "Lab_Partition" },
	},
}
