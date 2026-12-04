--!strict
-- Blacksite environment placements (brief "REACTIVE WORLD" section 8 / ENV 10: destructible warehouse partitions,
-- interactive loading doors, breakable office glass).
--
-- Coordinates are the Blacksite LAYOUT space = Roblox axes, the same space as gem_1.0/blacksite/export/
-- blacksite_layout.json (the arena is assembled from that layout at the world origin). MapPlacer applies the arena's
-- "LayoutOrigin" attribute (CFrame, default identity) on top, so the arena can be moved without editing this file.
-- Placement CFrame = CFrame.new(pos) * CFrame.Angles(0, rad(rotY), 0) on the module origin (bottom-centre).
--
-- How each spot was chosen (all checked against every layout placement's bounds, see EnvDev.mapTest):
--   * warehouse floors are at y = 4; columns stand on a 16-stud grid; partitions sit between column rows, clear of
--     racks, machines and props by >= 0.4 studs, at least 6 studs from any door or dock opening
--   * loading doors fill the existing open roll-up dock bays (WH_BayDockOpen: opening x -5..5, sill y 4, top y 16;
--     the bay's own collision already leaves that opening empty), curtain in the guide rails just inside the wall
--   * the guard booth's glazing (7 x 3.4) cannot take the 6 x 4 window module and its collision is one solid box,
--     so the glass goes into a new glazed security-office partition inside the admin HQ ground floor instead

export type Placement = { id: string, kit: string, pos: Vector3, rotY: number, group: string? }
export type RollingDoor = {
	id: string,
	pos: Vector3, -- the dock bay module origin (same as its layout placement)
	rotY: number,
	width: number, -- opening, in the bay's local frame
	sill: number,
	top: number,
	curtainZ: number, -- curtain plane, bay-local Roblox z (negative = toward the interior)
}
export type Glazing = {
	id: string,
	pos: Vector3, -- bottom-centre of the partition run
	rotY: number,
	length: number,
	height: number,
	thickness: number,
	windowCentres: { number }, -- along the run (local x), each gets one window_glass module
	sill: number, -- window sill height above the partition base
}

return {
	arenaId = "Blacksite",
	-- inside the perimeter fence; nothing may be placed outside
	boundsMin = Vector3.new(-160, -2, -144),
	boundsMax = Vector3.new(160, 60, 144),
	spawnClearance = 8, -- studs kept clear around every SpawnLocation in <Arena>.Spawns
	coverSpawnClearance = 24, -- barriers: bikes spawn up to ~20 studs from a team spawn

	destructibles = {
		-- W1 (furnished warehouse): cross wall between the generator line and the pipe debris, mid-hall
		{ id = "W1_Partition", kit = "wall_concrete", pos = Vector3.new(-122, 4, 60), rotY = 0 },
		-- W2: splits the rack aisle from the forklift bay, between columns z -28 / -44
		{ id = "W2_Partition", kit = "wall_concrete", pos = Vector3.new(-122, 4, -36), rotY = 0 },
		-- W3 (near-empty hall): three partitions turn it into a cover course behind the dock doors
		{ id = "W3_Partition_A", kit = "wall_concrete", pos = Vector3.new(-46, 4, -110), rotY = 90 },
		{ id = "W3_Partition_B", kit = "wall_concrete", pos = Vector3.new(-14, 4, -110), rotY = 90 },
		{ id = "W3_Partition_C", kit = "wall_concrete", pos = Vector3.new(-62, 4, -110), rotY = 0 },
		-- W4: between columns x 92 z 104 / 120
		{ id = "W4_Partition", kit = "wall_concrete", pos = Vector3.new(92, 4, 112), rotY = 90 },
		-- lane cover (barrier_cover) in the two open yards (ground y 0): north yard z -71..-41, south yard z 44..79.
		-- All clear of layout geometry by >= 0.25 with an 8-stud lane free past both ends.
		{ id = "Yard_CoverN1", kit = "barrier_cover", pos = Vector3.new(0, 0, -55), rotY = 0 },
		{ id = "Yard_CoverN2", kit = "barrier_cover", pos = Vector3.new(60, 0, -62), rotY = 0 },
		{ id = "Yard_CoverN3", kit = "barrier_cover", pos = Vector3.new(-30, 0, -50), rotY = 90 },
		{ id = "Yard_CoverS1", kit = "barrier_cover", pos = Vector3.new(-20, 0, 60), rotY = 0 },
		{ id = "Yard_CoverS2", kit = "barrier_cover", pos = Vector3.new(40, 0, 52), rotY = 0 },
		{ id = "Yard_CoverS3", kit = "barrier_cover", pos = Vector3.new(80, 0, 66), rotY = 90 },
		-- security cameras, 9 up: the admin block's south wall over the south yard; W2's yard-side column over the north yard
		{ id = "Cam_AdminSouth", kit = "security_camera", pos = Vector3.new(20, 9, -9.05), rotY = 180 },
		{ id = "Cam_W2Yard", kit = "security_camera", pos = Vector3.new(-105.1, 9, -60), rotY = 270 },
	} :: { Placement },

	rollingDoors = {
		{ id = "W3_DockDoor", pos = Vector3.new(-46, 0, -86), rotY = 0, width = 10, sill = 4, top = 16, curtainZ = -1.15 },
		{ id = "W4_DockDoor", pos = Vector3.new(100, 0, 88), rotY = 180, width = 10, sill = 4, top = 16, curtainZ = -1.15 },
	} :: { RollingDoor },

	glazing = {
		-- admin HQ ground floor, west room: a security office glazed toward the corridor, from the interior wall at
		-- x 38 back to x 24.5 (the desks at x 16..22 keep a 10-stud walkway open)
		{ id = "Admin_SecurityOffice", pos = Vector3.new(31.05, 2.4, 2), rotY = 0, length = 13.1, height = 9.6,
			thickness = 0.6, windowCentres = { -3.2, 3.2 }, sill = 3 },
	} :: { Glazing },
}
