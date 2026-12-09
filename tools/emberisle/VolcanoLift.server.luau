-- VolcanoLift: the caged lift inside Ember Isle's volcano. EmberIsleBuilder puts this in the arena as
-- EmberIsle.Volcano.Interior.LiftShaft.VolcanoLift (a Script with RunContext = Server), next to the car.
--
-- The car (LiftCar, unanchored, welded to CarFloor) slides on a servo PrismaticConstraint (LiftSlide). The script
-- runs it up and down through the stops in the shaft's Stops attribute (cave floor, L2, L3, summit station),
-- waiting DWELL seconds at each stop. It only runs while the arena is in Workspace; ArenaSystem keeps the map in
-- ServerStorage between rounds, and then the script idles.
--
-- The server owns the car (no network-owner hand-off to a rider, so it cannot be flung or held). Bots do not
-- use it: the car is not on the navmesh, and the stairs are the bots' route between levels.

local DWELL = 4
local SPEED = 12

local shaft = script.Parent
local car = shaft:WaitForChild("LiftCar")
local floorP = car:WaitForChild("CarFloor") :: BasePart
local slide = floorP:WaitForChild("LiftSlide") :: PrismaticConstraint

local base = shaft:GetAttribute("Base") or 0
local stops = {}
for s in string.gmatch(tostring(shaft:GetAttribute("Stops") or ""), "[^,]+") do
	local y = tonumber(s)
	if y then
		table.insert(stops, y - base)
	end
end
if #stops < 2 then
	warn("[VolcanoLift] needs at least two stops")
	return
end

-- Up through every stop, then back down: 1, 2, 3, 4, 3, 2, 1, 2, ...
local order = {}
for i = 1, #stops do
	table.insert(order, stops[i])
end
for i = #stops - 1, 2, -1 do
	table.insert(order, stops[i])
end

local function live(): boolean
	return shaft:IsDescendantOf(workspace)
end

local function moveTo(target: number)
	slide.Speed = SPEED
	slide.TargetPosition = target
	local deadline = os.clock() + math.abs(target - slide.CurrentPosition) / SPEED + 6
	while live() and math.abs(slide.CurrentPosition - target) > 0.15 and os.clock() < deadline do
		task.wait(0.1)
	end
end

local i = 1
while true do
	if live() then
		pcall(function()
			floorP:SetNetworkOwner(nil)
		end)
		moveTo(order[i])
		task.wait(DWELL)
		i = i % #order + 1
	else
		i = 1
		slide.TargetPosition = stops[1]
		task.wait(1)
	end
end
