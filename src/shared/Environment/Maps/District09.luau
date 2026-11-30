--!strict
-- District 09 environment placements (brief section 10: destructible partitions, interactive doors).
--
-- Layout space = Roblox axes of gem_1.0/district09 (exports/layout_manifest.json is in Blender axes; Roblox =
-- (x, z, -y), as D09Place.server.luau does). The street / alley surface is at y 0.54 (asphalt overlay on the 0.5
-- sidewalk). MapPlacer applies the arena's "LayoutOrigin" attribute (CFrame, default identity) on top.
--
-- The buildings are solid shells (the furnished apartment is only seen through windows), so everything here is in the
-- alleys between them. Every spot was checked against all 1,983 layout instances (>= 0.25 studs clear):
--   * brick partitions: a chicane of three walls in the hero alley (x 56..76) and one in the rear parking lot; each
--     leaves room to pass beside it, so breaching opens a sightline rather than the only route
--   * doorways: a brick wall with a wooden door across three building gaps (D/F, J/K, A/C). They are 9.5 tall so they
--     pass under the fire-escape landings (z 10.9)

export type Doorway = {
	id: string,
	kit: string?, -- hinged door kit, default "door_wood"
	material: string?, -- wall category around it (EnvConfig.CategoryMaterial), default "brick"
	pos: Vector3, -- bottom-centre of the run
	rotY: number,
	width: number, -- whole run, wall to wall
	height: number,
	thickness: number,
}

local Y = 0.54

return {
	arenaId = "District09",
	boundsMin = Vector3.new(-112, -2, -112),
	boundsMax = Vector3.new(112, 70, 112),
	spawnClearance = 8,

	destructibles = {
		-- hero alley chicane (Blender y 29 / 37 / 84.5): west half, east half, east half
		{ id = "Alley_BrickA", kit = "wall_brick", pos = Vector3.new(60.5, Y, -29), rotY = 0 },
		{ id = "Alley_BrickB", kit = "wall_brick", pos = Vector3.new(71.5, Y, -37), rotY = 0 },
		{ id = "Alley_BrickC", kit = "wall_brick", pos = Vector3.new(71.75, Y, -84.5), rotY = 0 },
		-- rear parking lot, between the parked sedans
		{ id = "Lot_Brick", kit = "wall_brick", pos = Vector3.new(92, Y, 62), rotY = 0 },
	},

	doorways = {
		-- gap between Ramen Row and Alley West (cross street to hero alley), east of both service doors
		{ id = "Gap_DF_Door", pos = Vector3.new(48, Y, -53), rotY = 90, width = 6, height = 9.5, thickness = 1 },
		-- south service passage between Stucco and Rear, between the garage bay and the metal door
		{ id = "Gap_JK_Door", pos = Vector3.new(42, Y, 69), rotY = 90, width = 6, height = 9.5, thickness = 1 },
		-- west alley between Tenement and Backblock, between Backblock's metal door and its window
		{ id = "Gap_AC_Door", pos = Vector3.new(-50.16, Y, -70), rotY = 90, width = 8, height = 9.5, thickness = 1 },
	} :: { Doorway },
}
