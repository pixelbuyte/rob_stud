-- LavaDamage: Ember Isle's lava hurts. EmberIsleBuilder puts this in the arena as
-- EmberIsle.Volcano.LavaDamage (a Script with RunContext = Server), so it lives and travels with the map:
-- it only works while the arena is in Workspace and idles while ArenaSystem keeps the map in ServerStorage.
--
-- Lava parts are the Neon parts in the Volcano folder with a LavaDps attribute (damage per second). They are
-- CanCollide/CanQuery/CanTouch false, so this checks positions itself, 5 times a second: a character whose root
-- is over a lava part (inside its footprint, from 2 studs under its top to 6 above) takes LavaDps * 0.2.
-- Damage goes through WeaponSystem.hazardDamage (source "lava"): the same live-play and spawn-shield rules as
-- weapons, no kill credit, and the kill feed says Config.Hazards.KillerNames.lava. Outside the game's server
-- (a bare place) it falls back to Humanoid:TakeDamage.
--
-- Cost: a handful of lava parts times the combatants, every 0.2 s, only while the map is live.

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

local TICK = 0.2
local ABOVE = 6 -- studs above the lava surface that still burn (a jump does not save you)
local BELOW = 2

local volcano = script.Parent

local hazardDamage: ((Model, number, string, Vector3) -> boolean)? = nil
do
	local server = ServerScriptService:FindFirstChild("CrosswireServer")
	local systems = server and server:FindFirstChild("Systems")
	local module = systems and systems:FindFirstChild("WeaponSystem")
	if module and module:IsA("ModuleScript") then
		local ok, ws = pcall(require, module)
		if ok and type(ws) == "table" and type(ws.hazardDamage) == "function" then
			hazardDamage = ws.hazardDamage
		end
	end
end

local function lavaParts(): { BasePart }
	local out = {}
	for _, d in volcano:GetDescendants() do
		if d:IsA("BasePart") and typeof(d:GetAttribute("LavaDps")) == "number" then
			table.insert(out, d)
		end
	end
	return out
end

-- Is world point p over this lava part? Cylinders are laid flat (axis along local X = world up).
local function over(part: BasePart, p: Vector3): boolean
	local l = part.CFrame:PointToObjectSpace(p)
	local s = part.Size
	if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder then
		local up = l.X - s.X / 2
		return up > -BELOW and up < ABOVE and math.sqrt(l.Y * l.Y + l.Z * l.Z) < s.Y / 2
	end
	local up = l.Y - s.Y / 2
	return up > -BELOW and up < ABOVE and math.abs(l.X) < s.X / 2 + 0.5 and math.abs(l.Z) < s.Z / 2 + 0.5
end

local function combatants(): { Model }
	local out = {}
	for _, pl in Players:GetPlayers() do
		if pl.Character then
			table.insert(out, pl.Character)
		end
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, m in bots:GetChildren() do
			if m:IsA("Model") then
				table.insert(out, m)
			end
		end
	end
	return out
end

local parts = lavaParts()
while true do
	task.wait(TICK)
	if not volcano:IsDescendantOf(workspace) then
		continue
	end
	for _, m in combatants() do
		local hum = m:FindFirstChildOfClass("Humanoid")
		local root = m:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hum and root and hum.Health > 0 then
			local dps = 0
			for _, lp in parts do
				if over(lp, root.Position - Vector3.new(0, 2.5, 0)) then
					dps = math.max(dps, lp:GetAttribute("LavaDps") :: number)
				end
			end
			if dps > 0 then
				if hazardDamage then
					hazardDamage(m, dps * TICK, "lava", root.Position - Vector3.new(0, 3, 0))
				else
					hum:TakeDamage(dps * TICK)
				end
			end
		end
	end
end
