--!strict
-- Input validation helpers for remote payloads. Never trust client numbers:
-- NaN and huge values break raycasts and comparisons in surprising ways.

local Validate = {}

local LIMIT = 1e6

function Validate.finiteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and value > -LIMIT and value < LIMIT
end

function Validate.finiteVector3(value: any): boolean
	if typeof(value) ~= "Vector3" then
		return false
	end
	return Validate.finiteNumber(value.X) and Validate.finiteNumber(value.Y) and Validate.finiteNumber(value.Z)
end

-- Distance from point p to the ray (origin, unit direction), and how far along the ray it projects.
function Validate.distanceToRay(origin: Vector3, direction: Vector3, p: Vector3): (number, number)
	local offset = p - origin
	local along = offset:Dot(direction)
	local closest = origin + direction * along
	return (p - closest).Magnitude, along
end

return Validate
