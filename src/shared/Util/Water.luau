--!strict
-- Terrain water queries (Ashwater Caldera, Ember Isle and any other map with Terrain water; see
-- docs/blackline/SWIMMING.md). One Terrain:ReadVoxels call over two stacked 4-stud voxels per query:
-- cheap enough for every combatant a few times a second on the server (OxygenSystem) and for the
-- local character and camera on the client (SwimController).
-- Parts never count as water (Floodline's canal "water" strips are decoration only).

local Workspace = game:GetService("Workspace")

local Water = {}

local CELL = 4 -- Terrain voxel size, studs
local WATER = Enum.Material.Water

local function finite(v: number): boolean
	return v == v and v ~= math.huge and v ~= -math.huge
end

-- Returns (submerged, surfaceY).
--   submerged  true when `point` is below the water surface of the Terrain water voxel it is in
--   surfaceY   that surface height (only a lower bound when the voxel above is water too), or nil when
--              the point's voxel holds no water
function Water.sample(point: Vector3): (boolean, number?)
	if not (finite(point.X) and finite(point.Y) and finite(point.Z)) then
		return false, nil
	end
	local x0 = math.floor(point.X / CELL) * CELL
	local y0 = math.floor(point.Y / CELL) * CELL
	local z0 = math.floor(point.Z / CELL) * CELL
	local region = Region3.new(Vector3.new(x0, y0, z0), Vector3.new(x0 + CELL, y0 + CELL * 2, z0 + CELL))
	local materials, occupancies = Workspace.Terrain:ReadVoxels(region, CELL)
	if materials[1][1][1] ~= WATER then
		return false, nil
	end
	local surface: number
	if materials[1][2][1] == WATER then
		local occupancy: number = occupancies[1][2][1]
		surface = y0 + CELL + CELL * (if occupancy > 0 then occupancy else 1)
	else
		local occupancy: number = occupancies[1][1][1]
		surface = y0 + CELL * (if occupancy > 0 then occupancy else 1)
	end
	return point.Y < surface, surface
end

-- True when `point` is under Terrain water.
function Water.isSubmerged(point: Vector3): boolean
	local submerged = Water.sample(point)
	return submerged
end

return Water
