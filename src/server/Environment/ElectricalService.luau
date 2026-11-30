--!strict
-- Reactive lighting: lamps in connection groups, light switches, breakable / flickering lamps, emergency lighting.
--
-- A lamp is any EnvLamp model. It owns one light (PointLight on Root, at the kit's light position or its glow part).
-- Lamp attributes (server-written, replicated, so late joiners match):
--   Powered  group power from its switch (default true)
--   Broken   its destruction state is the last one (or it took LampDurability damage when it has no states)
--   Flicker  damaged past EnvConfig.Electrical.FlickerBelow: clients flicker it locally (cosmetic only)
-- When every lamp of a group is dark (switched off or broken), the group's EnvAlarm models glow as emergency lights
-- (attribute Emergency = true), so a room never goes fully black (brief ENV 08: keep accessible visibility).
-- Fuse boxes (kit.electrical, driven by HazardService) feed lamps on their circuit: the panel's Circuit attribute (or
-- Group) matched against each lamp's Circuit / Group, or, when the panel has neither, every lamp within its radius.
-- A damaged panel makes its lamps flicker (PanelFlicker); a destroyed one cuts them (PanelDead) until reset.

local CollectionService = game:GetService("CollectionService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local EnvNet = require(Env.EnvNet)
local DestructionService = require(script.Parent.DestructionService)

local E = EnvConfig.Electrical
local T = EnvConfig.Tags

local ElectricalService = {}

type Lamp = { model: Model, light: Light, glow: { BasePart }, group: string }
local lamps: { [Model]: Lamp } = {}
local panelLevel: { [Model]: { [Model]: number } } = {} -- lamp -> { panel -> 0 ok / 1 flicker / 2 dead }

local function groupOf(m: Instance): string
	local g = m:GetAttribute("Group")
	return if type(g) == "string" then g else ""
end

local function updateEmergency(group: string)
	local lit = 0
	local total = 0
	for _, l in lamps do
		if l.group == group then
			total += 1
			if l.light.Enabled then
				lit += 1
			end
		end
	end
	for _, a in CollectionService:GetTagged(T.Alarm) do
		if groupOf(a) == group then
			a:SetAttribute("Emergency", total > 0 and lit == 0)
		end
	end
end

local function refresh(l: Lamp)
	local m = l.model
	local on = m:GetAttribute("Powered") ~= false and m:GetAttribute("Broken") ~= true and m:GetAttribute("PanelDead") ~= true
	l.light.Enabled = on
	for _, g in l.glow do
		g.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		local c = g:GetAttribute("GlowColor")
		if typeof(c) == "Color3" then
			g.Color = if on then c else c:Lerp(Color3.new(0.2, 0.2, 0.22), 0.7)
		end
	end
	updateEmergency(l.group)
end

local function register(m: Model)
	if lamps[m] then
		return
	end
	local kit = EnvKit.get(m:GetAttribute("KitId") :: any)
	local root = m.PrimaryPart or m:FindFirstChild("Root")
	if not (root and root:IsA("BasePart")) then
		return
	end
	local glow: { BasePart } = {}
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Glow") then
			d:SetAttribute("GlowColor", d.Color)
			table.insert(glow, d)
		end
	end
	local att = root:FindFirstChild("LightPoint") :: Attachment?
	if not att then
		att = Instance.new("Attachment")
		att.Name = "LightPoint"
		local pos = if kit and kit.light then kit.light.position elseif kit and kit.sockets.Light then kit.sockets.Light
			elseif #glow > 0 then root.CFrame:PointToObjectSpace(glow[1].Position) else Vector3.new(0, -0.6, 0)
		att.Position = pos
		att.Parent = root
	end
	local light = (att :: Attachment):FindFirstChildOfClass("PointLight")
	if not light then
		local p = Instance.new("PointLight")
		p.Brightness = if kit and kit.light then kit.light.brightness else E.LampBrightness
		p.Range = if kit and kit.light then kit.light.range else E.LampRange
		p.Color = if kit and kit.light and kit.light.color then kit.light.color else E.LampColor
		p.Shadows = true
		p.Parent = att
		light = p
	end
	local l: Lamp = { model = m, light = light :: Light, glow = glow, group = groupOf(m) }
	lamps[m] = l
	if m:GetAttribute("Powered") == nil then
		m:SetAttribute("Powered", true)
	end
	m:SetAttribute("Broken", false)
	m:SetAttribute("Flicker", false)
	m:GetAttributeChangedSignal("Powered"):Connect(function()
		refresh(l)
	end)
	m:GetAttributeChangedSignal("Broken"):Connect(function()
		refresh(l)
	end)
	m:GetAttributeChangedSignal("Durability"):Connect(function()
		local d = m:GetAttribute("Durability") :: number?
		local mx = m:GetAttribute("MaxDurability") :: number?
		if d and mx and mx > 0 then
			m:SetAttribute("Flicker", (d / mx < E.FlickerBelow or m:GetAttribute("PanelFlicker") == true)
				and m:GetAttribute("Broken") ~= true)
		end
	end)
	m.Destroying:Connect(function()
		lamps[m] = nil
		panelLevel[m] = nil
	end)
	refresh(l)
end

local function circuitOf(m: Instance, attr: string): string?
	local c = m:GetAttribute(attr)
	if type(c) == "string" and c ~= "" then
		return c
	end
	local g = m:GetAttribute("Group")
	return if type(g) == "string" and g ~= "" then g else nil
end

-- Lamps fed by a fuse box: same circuit, or within its radius when the panel has no circuit.
function ElectricalService.lampsOnPanel(panel: Model): { Model }
	local kit = EnvKit.get(panel:GetAttribute("KitId") :: any)
	local el = kit and kit.electrical
	local out = {}
	if not el then
		return out
	end
	local circuit = circuitOf(panel, el.circuitAttribute)
	local centre = panel:GetPivot() * el.position
	for m, l in lamps do
		if circuit then
			if circuitOf(m, el.circuitAttribute) == circuit then
				table.insert(out, m)
			end
		elseif l.light.Parent and ((l.light.Parent :: Attachment).WorldPosition - centre).Magnitude <= el.radius then
			table.insert(out, m)
		end
	end
	return out
end

local function applyPanels(m: Model)
	local worst = 0
	for _, lvl in panelLevel[m] or {} do
		worst = math.max(worst, lvl)
	end
	m:SetAttribute("PanelDead", worst >= 2)
	m:SetAttribute("PanelFlicker", worst == 1)
	m:SetAttribute("Flicker", worst == 1 and m:GetAttribute("Broken") ~= true)
	local l = lamps[m]
	if l then
		refresh(l)
	end
end

-- level: 0 = healthy, 1 = damaged (lamps flicker), 2 = destroyed (lamps dark). Called by HazardService.
function ElectricalService.setPanel(panel: Model, level: number)
	for _, m in ElectricalService.lampsOnPanel(panel) do
		local t = panelLevel[m]
		if not t then
			t = {}
			panelLevel[m] = t
		end
		t[panel] = if level > 0 then level else nil
		applyPanels(m)
	end
end

function ElectricalService.setGroupPower(group: string, on: boolean)
	for _, l in lamps do
		if l.group == group then
			l.model:SetAttribute("Powered", on)
		end
	end
	updateEmergency(group)
end

function ElectricalService.resetAll()
	local groups: { [string]: boolean } = {}
	for _, s in CollectionService:GetTagged(T.Switch) do
		local def = s:GetAttribute("DefaultOn")
		groups[groupOf(s)] = if def == nil then true else def == true
	end
	table.clear(panelLevel)
	for _, l in lamps do
		l.model:SetAttribute("PanelDead", false)
		l.model:SetAttribute("PanelFlicker", false)
		local p = groups[l.group]
		l.model:SetAttribute("Powered", if p == nil then true else p)
		l.model:SetAttribute("Broken", false)
		l.model:SetAttribute("Flicker", false)
		refresh(l)
	end
	for _, a in CollectionService:GetTagged(T.Alarm) do
		a:SetAttribute("Emergency", false)
	end
end

function ElectricalService.start()
	for _, m in CollectionService:GetTagged(T.Lamp) do
		if m:IsA("Model") then
			register(m)
		end
	end
	CollectionService:GetInstanceAddedSignal(T.Lamp):Connect(function(m)
		if m:IsA("Model") then
			register(m)
		end
	end)
	DestructionService.StateChanged:Connect(function(m: Model, state: number, _prev: number, e: DestructionService.Entry)
		local l = lamps[m]
		if not l then
			return
		end
		local broken = state == #e.kit.states and #e.kit.states > 1
		if broken and m:GetAttribute("Broken") ~= true then
			local root = m.PrimaryPart
			if root then
				EnvNet.fx():FireAllClients("Spark", { pos = l.light.Parent and (l.light.Parent :: Attachment).WorldPosition or root.Position })
			end
		end
		m:SetAttribute("Broken", broken)
		if broken then
			m:SetAttribute("Flicker", false)
		end
	end)
end

return ElectricalService
