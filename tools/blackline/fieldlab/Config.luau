--!strict
local C = {
	Columns = 6,
	Rows = 4,
	Pitch = 4,
	Base = 1,
	Front = 0,
	Range = 90,
	ScanRange = 100,
	FreezeTime = 3,
	EffectCooldown = 8,
	LockCone = 0.84,
	Interval = 0.085,
	ResetDelay = 1.2,
	Zoom = { 1, 2, 4, 8 },
	Fov = 68,
	DebrisTime = 3,
	CollapseWait = 0.18,
	Paths = { "Horizontal", "Vertical", "Diagonal" },
	Red = Color3.fromRGB(255, 85, 62),
	Ice = Color3.fromRGB(55, 236, 236),
	Orange = Color3.fromRGB(255, 153, 46),
	Dark = Color3.fromRGB(17, 27, 39),
}
function C.center(col: number, row: number): Vector3
	return Vector3.new((col - (C.Columns + 1) / 2) * C.Pitch, C.Base + (row - 0.5) * C.Pitch, C.Front)
end
function C.line(mode: number, index: number): (Vector3, Vector3)
	local p = C.Pitch
	local w, h = C.Columns * p / 2, C.Rows * p / 2
	local origin = Vector3.new(0, C.Base + h, C.Front + 0.42)
	if mode == 1 then
		local y = (index - (C.Rows + 1) / 2) * p
		return origin + Vector3.new(-w, y, 0), origin + Vector3.new(w, y, 0)
	elseif mode == 2 then
		local x = (index - (C.Columns + 1) / 2) * p
		return origin + Vector3.new(x, -h, 0), origin + Vector3.new(x, h, 0)
	else
		local s = if index == 1 then 1 else -1
		return origin + Vector3.new(-w, -h * s, 0), origin + Vector3.new(w, h * s, 0)
	end
end
function C.maxIndex(mode: number): number
	return if mode == 1 then C.Rows elseif mode == 2 then C.Columns else 2
end
function C.intersects(mode: number, index: number, col: number, row: number): boolean
	local a, b = C.line(mode, index)
	local pos = C.center(col, row)
	local n = Vector3.new((b - a).Y, -(b - a).X, 0).Unit
	return math.abs(n:Dot(pos - a)) < C.Pitch * 0.5 * (math.abs(n.X) + math.abs(n.Y)) - 0.001
end
return C
