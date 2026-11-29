--!strict
-- HUD: score + clock, phase status, switch chips and warnings, crosshair + hitmarker,
-- ammo + reload, health, Core status, kill feed, toasts, result banner, damage direction,
-- and world markers (Core objective marker; your deposit pad while you carry the Core).
-- Everything reads the replicated State attributes, so all clients show the same match.
-- Touch devices get a layout that keeps clear of the thumbstick and the fire buttons.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local HudController = {}

type AmmoSource = () -> (number, number, number?) -- ammo, magazine, reload progress 0..1 (nil if not reloading)
local ammoSource: AmmoSource? = nil

function HudController.setAmmoSource(source: AmmoSource)
	ammoSource = source
end

type WeaponSource = () -> string -- display name of the held weapon
local weaponSource: WeaponSource? = nil

function HudController.setWeaponSource(source: WeaponSource)
	weaponSource = source
end

local FONT = Enum.Font.GothamBlack
local FONT_MED = Enum.Font.GothamBold
local WHITE = Color3.new(1, 1, 1)
local MUTED = Color3.fromRGB(170, 180, 196)
local DIM_SWITCH = Color3.fromRGB(160, 140, 80)

local PHASE_LABEL: { [string]: string } = {
	Waiting = "WARMUP",
	PreMatch = "GET READY",
	Active = "FIRST TO " .. Config.Match.ScoreToWin,
	SuddenDeath = "SUDDEN DEATH",
	PostMatch = "MATCH OVER",
}

-- Team deathmatch arenas: no Core, no switches; the score is kills.
local function isDeathmatch(): boolean
	return State.get("Mode") == "TDM"
end

local function target(): number
	return State.get("ScoreToWin") or Config.Match.ScoreToWin
end

local refs: { [string]: any } = {}

-- Drone view: the on-foot crosshair hides (the drone layer draws its own reticle).
function HudController.setDroneMode(on: boolean)
	local cross = refs.crosshair
	if cross then
		cross.Visible = not on
	end
	-- On phones the kill feed sits top left, where the RECON FEED header goes.
	if refs.touch and refs.feed then
		refs.feed.Visible = not on
	end
	-- The Core line sits over the drone's UP / DOWN / EXIT on phones; the drone has its own HUD.
	if refs.core then
		refs.core.Visible = not on
	end
end

local hitToken = 0
local toastToken = 0
local feedOrder = 0
local coreMarker: BillboardGui = nil :: any
local depositMarker: BillboardGui = nil :: any

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function label(parent: Instance, name: string, text: string, size: UDim2, position: UDim2, anchor: Vector2, color: Color3?, font: Enum.Font?): TextLabel
	return new("TextLabel", {
		Name = name,
		Text = text,
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundTransparency = 1,
		Font = font or FONT,
		TextColor3 = color or WHITE,
		TextScaled = true,
		TextStrokeTransparency = 0.5,
	}, parent)
end

local function panel(parent: Instance, name: string, size: UDim2, position: UDim2, anchor: Vector2): Frame
	local frame = new("Frame", {
		Name = name,
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundColor3 = Color3.fromRGB(10, 12, 18),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
	}, parent)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, frame)
	return frame
end

local function formatClock(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function escapeRich(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

local function sideName(side: any): string
	-- West portal is on Teal's side, East on Amber's.
	if side == "West" then
		return Config.Teams.Teal.Symbol .. " TEAL-SIDE"
	elseif side == "East" then
		return Config.Teams.Amber.Symbol .. " AMBER-SIDE"
	end
	return ""
end

local function build()
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	refs.touch = touch
	local gui = new("ScreenGui", {
		Name = "CrosswireHUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
	}, player:WaitForChild("PlayerGui"))
	refs.gui = gui

	-- Damage flash sits underneath everything else
	refs.vignette = new("Frame", {
		Name = "DamageFlash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 30, 40),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, gui)

	-- Score + clock
	local top = panel(gui, "TopBar", UDim2.fromOffset(if touch then 350 else 460, if touch then 66 else 74), UDim2.new(0.5, 0, 0, 50), Vector2.new(0.5, 0))
	refs.teal = label(top, "Teal", "▲ 0", UDim2.new(0.28, 0, 0.8, 0), UDim2.new(0, 12, 0.5, 0), Vector2.new(0, 0.5), Config.Teams.Teal.Color)
	refs.amber = label(top, "Amber", "0 ◆", UDim2.new(0.28, 0, 0.8, 0), UDim2.new(1, -12, 0.5, 0), Vector2.new(1, 0.5), Config.Teams.Amber.Color)
	refs.clock = label(top, "Clock", "--:--", UDim2.new(0.36, 0, 0.6, 0), UDim2.new(0.5, 0, 0, 4), Vector2.new(0.5, 0))
	refs.phase = label(top, "Phase", "", UDim2.new(0.44, 0, 0.28, 0), UDim2.new(0.5, 0, 1, -4), Vector2.new(0.5, 1), MUTED, FONT_MED)
	-- BLACKLINE skin: an angled score plate with team emblems and orange accents, once the
	-- sprites are uploaded (Config.Controls.Images).
	local images = Config.Controls.Images
	if images.ScorePlate ~= "" then
		top.BackgroundTransparency = 1
		local corner = top:FindFirstChildOfClass("UICorner")
		if corner then
			corner:Destroy()
		end
		new("ImageLabel", {
			Name = "Plate",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = images.ScorePlate,
			ScaleType = Enum.ScaleType.Slice,
			SliceCenter = Rect.new(18, 6, 142, 46),
			ImageTransparency = 0.08,
			ZIndex = 0,
		}, top)
	end
	local function emblem(id: string, color: Color3, anchorX: number, x: number)
		if id ~= "" then
			new("ImageLabel", {
				Name = "Emblem",
				Size = UDim2.fromOffset(34, 34),
				Position = UDim2.new(anchorX, x, 0.5, 0),
				AnchorPoint = Vector2.new(anchorX, 0.5),
				BackgroundTransparency = 1,
				Image = id,
				ImageColor3 = color,
			}, top)
		end
	end
	if images.EmblemTeal ~= "" and images.EmblemAmber ~= "" then
		emblem(images.EmblemTeal, Config.Teams.Teal.Color, 0, 10)
		emblem(images.EmblemAmber, Config.Teams.Amber.Color, 1, -10)
		refs.teal.Position = UDim2.new(0, 40, 0.5, 0)
		refs.amber.Position = UDim2.new(1, -40, 0.5, 0)
		refs.teal.Size = UDim2.new(0.22, 0, 0.7, 0)
		refs.amber.Size = UDim2.new(0.22, 0, 0.7, 0)
	end

	-- Touch: chips tuck right under the score bar, the status line goes below them, and both
	-- stay well above the crosshair even on 360-pixel-tall phones.
	refs.status = label(gui, "Status", "", UDim2.fromOffset(if touch then 300 else 640, if touch then 20 else 28), UDim2.new(0.5, 0, 0, if touch then 144 else 132), Vector2.new(0.5, 0))

	local chips = new("Frame", {
		Name = "Switches",
		Size = UDim2.fromOffset(if touch then 300 else 400, if touch then 18 else 22),
		Position = UDim2.new(0.5, 0, 0, if touch then 121 else 164),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
	}, gui)
	refs.bridgeChip = label(chips, "Bridge", "", UDim2.new(0.5, -6, 1, 0), UDim2.new(0, 0, 0, 0), Vector2.zero, Config.Colors.Switch, FONT_MED)
	refs.shutterChip = label(chips, "Shutter", "", UDim2.new(0.5, -6, 1, 0), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), Config.Colors.Switch, FONT_MED)

	refs.warning = label(gui, "Warning", "", UDim2.fromOffset(if touch then 340 else 620, if touch then 28 else 40), UDim2.new(0.5, 0, if touch then 0.33 else 0.3, 0), Vector2.new(0.5, 0.5), Config.Colors.Warning)
	refs.warning.Visible = false
	refs.toast = label(gui, "Toast", "", UDim2.fromOffset(720, 50), UDim2.new(0.5, 0, 0.22, 0), Vector2.new(0.5, 0.5))
	refs.toast.TextTransparency = 1
	refs.toast.TextStrokeTransparency = 1
	refs.banner = label(gui, "Banner", "", UDim2.fromOffset(780, 86), UDim2.fromScale(0.5, 0.42), Vector2.new(0.5, 0.5))
	refs.banner.Visible = false

	-- Crosshair + hitmarker
	local cross = new("Frame", {
		Name = "Crosshair",
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	refs.crosshair = cross
	for _, spec in { { 0, -12, 2, 8 }, { 0, 12, 2, 8 }, { -12, 0, 8, 2 }, { 12, 0, 8, 2 }, { 0, 0, 2, 2 } } do
		new("Frame", {
			Size = UDim2.fromOffset(spec[3], spec[4]),
			Position = UDim2.new(0.5, spec[1], 0.5, spec[2]),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
		}, cross)
	end
	local hit = new("Frame", {
		Name = "Hitmarker",
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	for _, degrees in { 45, 135, 225, 315 } do
		local r = math.rad(degrees)
		new("Frame", {
			Size = UDim2.fromOffset(3, 10),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.sin(r) * 12, 0.5, -math.cos(r) * 12),
			Rotation = degrees,
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
		}, hit)
	end
	refs.hitmarker = hit
	refs.damagePip = label(gui, "DamagePip", "▲", UDim2.fromOffset(26, 26), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), Color3.fromRGB(255, 60, 60))
	refs.damagePip.TextTransparency = 1
	refs.damagePip.TextStrokeTransparency = 1

	-- Ammo + reload
	-- Touch: score/timer top center, health top left, ammo top right (all clear of the
	-- crosshair and the route ahead). Desktop keeps ammo and health along the bottom.
	local ammo = panel(
		gui,
		"Ammo",
		if touch then UDim2.fromOffset(124, 50) else UDim2.fromOffset(170, 72),
		if touch then UDim2.new(1, -16, 0, 56) else UDim2.new(1, -24, 1, -24),
		if touch then Vector2.new(1, 0) else Vector2.new(1, 1)
	)
	refs.ammo = label(ammo, "Count", "24", UDim2.new(0.5, 0, 0.66, 0), UDim2.new(0, 12, 0, 6), Vector2.zero)
	refs.ammoMax = label(ammo, "Max", "/ " .. Config.Blaster.MagazineSize, UDim2.new(0.38, 0, 0.36, 0), UDim2.new(1, -12, 0, 24), Vector2.new(1, 0), MUTED, FONT_MED)
	refs.weaponName = label(ammo, "Weapon", "", UDim2.new(1, -12, 0, if touch then 14 else 18), UDim2.new(1, -12, 0, -4), Vector2.new(1, 1), Color3.fromRGB(255, 122, 26), FONT_MED)
	refs.weaponName.TextXAlignment = Enum.TextXAlignment.Right
	local reloadBar = new("Frame", {
		Name = "ReloadBar",
		Size = UDim2.new(1, -24, 0, 6),
		Position = UDim2.new(0, 12, 1, -12),
		BackgroundColor3 = Color3.fromRGB(40, 44, 54),
		BorderSizePixel = 0,
	}, ammo)
	refs.reloadFill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Config.Colors.Switch,
		BorderSizePixel = 0,
	}, reloadBar)

	-- Health
	local health = panel(
		gui,
		"Health",
		UDim2.fromOffset(if touch then 124 else 220, 44),
		if touch then UDim2.new(0, 16, 0, 56) else UDim2.new(0, 24, 1, -24),
		if touch then Vector2.zero else Vector2.new(0, 1)
	)
	local healthBar = new("Frame", {
		Size = UDim2.new(1, if touch then -60 else -74, 0, 14),
		Position = UDim2.new(0, 12, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.fromRGB(40, 44, 54),
		BorderSizePixel = 0,
	}, health)
	refs.healthFill = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(120, 255, 170),
		BorderSizePixel = 0,
	}, healthBar)
	-- The controls hotbar (ControlsController) shows health and ammo now; these panels stay as
	-- data holders only.
	ammo.Visible = false
	health.Visible = false
	refs.health = label(health, "Value", "100", UDim2.new(0, if touch then 40 else 52, 0.7, 0), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5))

	-- Core status line
	-- Clear of the controls: above the slot strip on phones, above the key hints on desktop.
	refs.core = label(gui, "Core", "", UDim2.fromOffset(if touch then 260 else 520, if touch then 22 else 26), UDim2.new(0.5, 0, 1, if touch then -78 else -52), Vector2.new(0.5, 1))

	-- Kill feed (top right on desktop, under health on touch)
	refs.feed = new("Frame", {
		Name = "KillFeed",
		Size = if touch then UDim2.fromOffset(150, 72) else UDim2.fromOffset(330, 136),
		Position = if touch then UDim2.new(0, 16, 0, 104) else UDim2.new(1, -16, 0, 52),
		AnchorPoint = if touch then Vector2.zero else Vector2.new(1, 0),
		BackgroundTransparency = 1,
	}, gui)
	new("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = if touch then Enum.HorizontalAlignment.Left else Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 4),
	}, refs.feed)
	if not touch then
		-- Desktop: the feed takes whatever room is left beside the score bar, so it never overlaps.
		local function fitFeed()
			local camera = workspace.CurrentCamera
			local width = if camera then camera.ViewportSize.X else 1280
			local room = math.clamp((width - 380) / 2 - 28, 170, 330)
			refs.feed.Size = UDim2.fromOffset(room, 136)
		end
		fitFeed()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitFeed)
		end
	end

	-- World markers (always on top): the Core, and your deposit pad while you carry it
	local playerGui = player:WaitForChild("PlayerGui")
	coreMarker = new("BillboardGui", {
		Name = "CrosswireCoreMarker",
		AlwaysOnTop = true,
		ResetOnSpawn = false,
		LightInfluence = 0,
		Size = UDim2.fromOffset(120, 44),
		StudsOffset = Vector3.new(0, 2.8, 0),
	}, playerGui)
	refs.coreMarkerTitle = label(coreMarker, "Title", "◈ CORE", UDim2.new(1, 0, 0.6, 0), UDim2.fromScale(0, 0), Vector2.zero, Config.Colors.Core)
	refs.coreMarkerDistance = label(coreMarker, "Distance", "", UDim2.new(1, 0, 0.4, 0), UDim2.fromScale(0, 0.6), Vector2.zero, MUTED, FONT_MED)
	depositMarker = new("BillboardGui", {
		Name = "CrosswireDepositMarker",
		AlwaysOnTop = true,
		ResetOnSpawn = false,
		LightInfluence = 0,
		Size = UDim2.fromOffset(150, 40),
		StudsOffset = Vector3.new(0, 5, 0),
		Enabled = false,
	}, playerGui)
	refs.depositMarkerTitle = label(depositMarker, "Title", "DEPOSIT", UDim2.fromScale(1, 1), UDim2.fromScale(0, 0), Vector2.zero)
end

local function toast(text: string, color: Color3)
	local t: TextLabel = refs.toast
	t.Text = text
	t.TextColor3 = color
	t.TextTransparency = 0
	t.TextStrokeTransparency = 0.4
	toastToken += 1
	local token = toastToken
	task.delay(2.2, function()
		if token == toastToken then
			TweenService:Create(t, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function HudController.hitmarker(kind: string)
	local color = if kind == "Eliminated"
		then Config.Colors.Kill
		elseif kind == "Switch" then Config.Colors.Switch
		elseif kind == "Shielded" then Color3.fromRGB(120, 180, 255)
		else Config.Colors.Hit
	local marker: Frame = refs.hitmarker
	for _, arm in marker:GetChildren() do
		if arm:IsA("Frame") then
			arm.BackgroundColor3 = color
		end
	end
	marker.Visible = true
	hitToken += 1
	local token = hitToken
	task.delay(if kind == "Eliminated" then 0.32 else 0.12, function()
		if token == hitToken then
			marker.Visible = false
		end
	end)
	Sfx.play(if kind == "Eliminated" then "Eliminate" elseif kind == "Switch" then "Switch" else "Hit")
end

local function onDamaged(from: any)
	local flash: Frame = refs.vignette
	flash.BackgroundTransparency = 0.72
	TweenService:Create(flash, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	local camera = workspace.CurrentCamera
	if camera == nil or typeof(from) ~= "Vector3" then
		return
	end
	local look = camera.CFrame.LookVector
	local toward = from - camera.CFrame.Position
	local flatLook = Vector3.new(look.X, 0, look.Z)
	local flatTo = Vector3.new(toward.X, 0, toward.Z)
	if flatLook.Magnitude < 0.01 or flatTo.Magnitude < 0.01 then
		return
	end
	flatLook, flatTo = flatLook.Unit, flatTo.Unit
	-- Positive cross.Y means the attacker is to the left; screen angles grow clockwise.
	local angle = -math.atan2(flatLook:Cross(flatTo).Y, flatLook:Dot(flatTo))
	local pip: TextLabel = refs.damagePip
	pip.Position = UDim2.new(0.5, math.sin(angle) * 84, 0.5, -math.cos(angle) * 84)
	pip.Rotation = math.deg(angle)
	pip.TextTransparency = 0
	pip.TextStrokeTransparency = 0.6
	TweenService:Create(pip, TweenInfo.new(0.9), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
end

local function onKillFeed(killer: any, killerTeam: any, victim: any, victimTeam: any)
	feedOrder += 1
	local text = string.format(
		'<font color="#%s">%s %s</font>  ×  <font color="#%s">%s %s</font>',
		TeamUtil.color(killerTeam):ToHex(),
		TeamUtil.symbol(killerTeam),
		escapeRich(tostring(killer)),
		TeamUtil.color(victimTeam):ToHex(),
		TeamUtil.symbol(victimTeam),
		escapeRich(tostring(victim))
	)
	local row = new("TextLabel", {
		Name = "Entry",
		LayoutOrder = feedOrder,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = Color3.fromRGB(10, 12, 18),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		RichText = true,
		Text = text,
		Font = FONT_MED,
		TextScaled = true,
		TextColor3 = WHITE,
		TextXAlignment = Enum.TextXAlignment.Center,
	}, refs.feed)
	new("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9 }, row)
	local rows = {}
	for _, child in (refs.feed :: Frame):GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	while #rows > 5 do
		(table.remove(rows, 1) :: TextLabel):Destroy()
	end
	task.delay(6, function()
		if row.Parent then
			row:Destroy()
		end
	end)
end

-- Deployed on the arena (FlowState InMatch; no FlowState at all = an old-style Studio test).
-- Match announcements and world markers go to everyone, but HQ players must not hear or see them.
local function deployed(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == nil or flow == "InMatch"
end

local function onAnnounce(message: any)
	if typeof(message) ~= "table" or not deployed() then
		return
	end
	local a = message :: Types.Announcement
	local teamName = string.upper(a.team or "")
	if a.kind == "Score" then
		toast(TeamUtil.symbol(a.team) .. " " .. teamName .. " SCORED", TeamUtil.color(a.team))
		Sfx.play("Score")
	elseif a.kind == "CoreTaken" then
		toast(TeamUtil.symbol(a.team) .. " " .. string.upper(a.player or teamName) .. " HAS THE CORE", TeamUtil.color(a.team))
	elseif a.kind == "CoreDropped" then
		toast("CORE DROPPED", Config.Colors.Core)
	elseif a.kind == "CoreReturned" then
		toast(a.text or "CORE RETURNED TO MID", Config.Colors.Core)
	elseif a.kind == "SwitchJammed" then
		toast(a.text or "SHUTTER JAMMED", Config.Colors.Switch)
	elseif a.kind == "MatchStart" then
		local where = if a.text then a.text .. "  ·  " else ""
		if isDeathmatch() then
			toast(where .. "TEAM DEATHMATCH: FIRST TO " .. target() .. " KILLS", WHITE)
		else
			toast(where .. "FIGHT!  FIRST TO " .. target(), WHITE)
		end
	elseif a.kind == "SuddenDeath" then
		toast(if isDeathmatch() then "SUDDEN DEATH: NEXT KILL WINS" else "SUDDEN DEATH: NEXT SCORE WINS", Config.Colors.Warning)
	end
end

local function chip(name: string, phase: any, readyAt: number, phaseEndsAt: number, now: number): (string, Color3)
	if phase == nil or phase == "Ready" then
		return "⚡ " .. name .. " READY", Config.Colors.Switch
	elseif phase == "Warning" then
		return "⚠ " .. name .. " ARMING", Config.Colors.Warning
	elseif phase == "Active" then
		if name == "BRIDGE" and phaseEndsAt > 0 then
			return string.format("⚠ BRIDGE DOWN %d", math.max(0, math.ceil(phaseEndsAt - now))), Config.Colors.Warning
		end
		return "⚠ " .. name .. " MOVING", Config.Colors.Warning
	elseif phase == "Restoring" then
		return "⚠ " .. name .. " RETURNING", Config.Colors.Warning
	end
	return string.format("%s %ds", name, math.max(0, math.ceil(readyAt - now))), DIM_SWITCH
end

local function findCore(): BasePart?
	local runtime = workspace:FindFirstChild("CrosswireRuntime")
	local core = if runtime then runtime:FindFirstChild("Core") else nil
	if core and core:IsA("BasePart") then
		return core
	end
	return nil
end

local function findDeposit(team: string?): BasePart?
	if team == nil then
		return nil
	end
	local map = workspace:FindFirstChild("FloodlineStation")
	local objective = if map then map:FindFirstChild("Objective") else nil
	local pad = if objective then objective:FindFirstChild("Deposit" .. team) else nil
	if pad and pad:IsA("BasePart") then
		return pad
	end
	return nil
end

local function update()
	local now = State.now()
	local phase = State.get("Phase") or "Waiting"
	local endsAt = State.get("PhaseEndsAt") or 0
	local myTeam = TeamUtil.teamOf(player)

	refs.teal.Text = Config.Teams.Teal.Symbol .. " " .. tostring(State.get("ScoreTeal") or 0)
	refs.amber.Text = tostring(State.get("ScoreAmber") or 0) .. " " .. Config.Teams.Amber.Symbol
	refs.clock.Text = if phase == "Waiting" then "--:--" else formatClock(endsAt - now)
	refs.clock.TextColor3 = if phase == "SuddenDeath" then Config.Colors.Warning else WHITE
	local deathmatch = isDeathmatch()
	local arenaName = State.get("ArenaName") or ""
	if phase == "Active" then
		refs.phase.Text = if deathmatch then string.format("%s · FIRST TO %d KILLS", arenaName, target()) else string.format("%s · FIRST TO %d", arenaName, target())
	elseif phase == "PreMatch" and arenaName ~= "" then
		refs.phase.Text = arenaName .. (if deathmatch then " · TEAM DEATHMATCH" else " · CORE")
	else
		refs.phase.Text = PHASE_LABEL[phase] or ""
	end
	refs.bridgeChip.Parent.Visible = not deathmatch

	local status = ""
	if phase == "Waiting" then
		status = string.format("WAITING FOR PLAYERS  %d / %d", State.get("PlayerCount") or 0, State.get("MinPlayers") or Config.Match.MinPlayers)
	elseif phase == "PreMatch" then
		status = string.format("MATCH STARTS IN %d", math.max(0, math.ceil(endsAt - now)))
	elseif phase == "SuddenDeath" then
		status = if deathmatch then "SUDDEN DEATH: NEXT KILL WINS" else "SUDDEN DEATH: NEXT SCORE WINS"
	elseif phase == "PostMatch" then
		-- The session flow ends PostMatch at once (the results screen follows); the old loop counted down.
		status = if endsAt > now then string.format("NEXT MATCH IN %d", math.ceil(endsAt - now)) else "MATCH OVER"
	end
	refs.status.Text = status

	local banner: TextLabel = refs.banner
	if phase == "PostMatch" then
		local winner = State.get("Winner")
		banner.Visible = true
		if winner == "Teal" or winner == "Amber" then
			banner.Text = TeamUtil.symbol(winner) .. " " .. string.upper(winner) .. " WINS"
			banner.TextColor3 = TeamUtil.color(winner)
		else
			banner.Text = "DRAW"
			banner.TextColor3 = WHITE
		end
	else
		banner.Visible = false
	end

	local bridgeText, bridgeColor = chip("BRIDGE", State.get("BridgePhase"), State.get("BridgeReadyAt") or 0, State.get("BridgePhaseEndsAt") or 0, now)
	refs.bridgeChip.Text = bridgeText
	refs.bridgeChip.TextColor3 = bridgeColor
	local shutterText, shutterColor = chip("SHUTTER", State.get("ShutterPhase"), State.get("ShutterReadyAt") or 0, State.get("ShutterPhaseEndsAt") or 0, now)
	refs.shutterChip.Text = shutterText
	refs.shutterChip.TextColor3 = shutterColor

	-- Flashing warning banner
	local warning: TextLabel = refs.warning
	local warnText = ""
	if State.get("BridgePhase") == "Warning" then
		warnText = "⚠ BRIDGE RETRACTING"
	elseif State.get("ShutterPhase") == "Warning" then
		warnText = "⚠ SHUTTER SWAP: " .. sideName(State.get("ShutterWarnSide")) .. " OPENING CLOSING"
	end
	warning.Visible = warnText ~= "" and not deathmatch
	warning.Text = warnText
	warning.TextTransparency = if math.floor(os.clock() * 8) % 2 == 0 then 0 else 0.45

	-- Core status + markers
	local coreState = State.get("CoreState") or "Home"
	local coreTeam = State.get("CoreTeam")
	local carrierId = State.get("CoreCarrier") or 0
	local core: TextLabel = refs.core
	local carryingSelf = coreState == "Carried" and carrierId == player.UserId
	if coreState == "Carried" then
		if carryingSelf then
			core.Text = "◈ YOU HAVE THE CORE → " .. TeamUtil.symbol(myTeam) .. " DEPOSIT"
			core.TextColor3 = TeamUtil.color(myTeam)
		elseif coreTeam == myTeam then
			core.Text = "◈ " .. TeamUtil.symbol(coreTeam) .. " YOUR TEAM HAS THE CORE: ESCORT"
			core.TextColor3 = TeamUtil.color(coreTeam)
		else
			core.Text = "◈ " .. TeamUtil.symbol(coreTeam) .. " ENEMY HAS THE CORE: STOP THEM"
			core.TextColor3 = TeamUtil.color(coreTeam)
		end
	elseif coreState == "Dropped" then
		core.Text = string.format("◈ CORE DROPPED · RETURNS IN %d", math.max(0, math.ceil((State.get("CoreReturnAt") or now) - now)))
		core.TextColor3 = Config.Colors.Core
	else
		core.Text = if phase == "Active" or phase == "SuddenDeath" then "◈ CORE AT MID" else ""
		core.TextColor3 = Config.Colors.Core
	end

	if deathmatch then
		core.Text = ""
	end
	local corePart = findCore()
	coreMarker.Adornee = corePart
	local onArena = deployed()
	coreMarker.Enabled = onArena and corePart ~= nil and not carryingSelf and phase ~= "Waiting" and not deathmatch
	if corePart then
		local camera = workspace.CurrentCamera
		local distance = if camera then (camera.CFrame.Position - corePart.Position).Magnitude else 0
		refs.coreMarkerDistance.Text = string.format("%dm", math.floor(distance + 0.5))
		local markerColor = if coreState == "Carried" then TeamUtil.color(coreTeam) else Config.Colors.Core
		refs.coreMarkerTitle.TextColor3 = markerColor
		refs.coreMarkerTitle.Text = if coreState == "Dropped" then "◈ CORE (DROPPED)" else "◈ CORE"
	end
	local pad = findDeposit(myTeam)
	depositMarker.Adornee = pad
	depositMarker.Enabled = onArena and carryingSelf and pad ~= nil and not deathmatch
	refs.depositMarkerTitle.Text = TeamUtil.symbol(myTeam) .. " DEPOSIT"
	refs.depositMarkerTitle.TextColor3 = TeamUtil.color(myTeam)

	-- Health
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local hp = if humanoid then math.max(0, humanoid.Health) else 0
	local maxHp = if humanoid and humanoid.MaxHealth > 0 then humanoid.MaxHealth else Config.Blaster.MaxHealth
	refs.health.Text = tostring(math.ceil(hp))
	refs.healthFill.Size = UDim2.fromScale(hp / maxHp, 1)
	refs.healthFill.BackgroundColor3 = if hp <= 25 then Color3.fromRGB(255, 80, 80) else Color3.fromRGB(120, 255, 170)

	-- Ammo
	local source = ammoSource
	if source then
		local count, magazine, reload = source()
		if magazine <= 0 then
			-- Melee: no magazine to show.
			refs.ammo.Text = "—"
			refs.ammo.TextColor3 = WHITE
			refs.ammoMax.Text = ""
			refs.reloadFill.Size = UDim2.fromScale(0, 1)
		else
			refs.ammo.Text = tostring(count)
			refs.ammo.TextColor3 = if count <= math.floor(magazine / 4) then Config.Colors.Warning else WHITE
			refs.ammoMax.Text = "/ " .. magazine
			refs.reloadFill.Size = UDim2.fromScale(if reload then reload else count / magazine, 1)
			refs.reloadFill.BackgroundColor3 = if reload then WHITE else Config.Colors.Switch
		end
	end
	local weapon = weaponSource
	if weapon then
		refs.weaponName.Text = string.upper(weapon())
	end
end

function HudController.init()
	build()
end

function HudController.start()
	Net.event("HitConfirm").OnClientEvent:Connect(function(kind: any)
		if typeof(kind) == "string" then
			HudController.hitmarker(kind)
		end
	end)
	Net.event("Damaged").OnClientEvent:Connect(onDamaged)
	Net.event("KillFeed").OnClientEvent:Connect(onKillFeed)
	Net.event("Announce").OnClientEvent:Connect(onAnnounce)
	local accumulator = 0
	RunService.RenderStepped:Connect(function(dt: number)
		accumulator += dt
		if accumulator >= 1 / 20 then
			accumulator = 0
			update()
		end
	end)
end

return HudController
