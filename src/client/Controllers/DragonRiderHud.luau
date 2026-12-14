--!strict
-- [DragonV2] The rider's HUD (built when the local player mounts, destroyed on exit):
--   * top: DRAGON RIDE seconds + bar, the dragon's mounted HP bar, "LANDING SOON" for the last seconds or
--     while the autopilot flies, "SKILLS DISABLED: <reason>" when the server blocks skills, a landing pad
--     marker, a centre crosshair (skills aim where it points).
--   * three skill slots: BREATH / MOBILITY (Dive Strike, Dash, Wing Burst) / UTILITY (Fire Bomb, Dragon
--     Sight). The selected skill's name is always shown; each slot shows its cooldown and the shared
--     recovery after offensive skills; Sight greys out after its one use per ride.
--   * keyboard: 1 / LMB breath, 2 mobility, 3 utility, Q / E switch mobility / utility. Gamepad: R2 / R1
--     breath, X mobility, Y utility, D-pad left / right switch. Touch: big thumb buttons on the right,
--     SWITCH tabs, ASCEND / DESCEND, DISMOUNT top right.
-- All of it reads the model's attributes; the server validates every skill request.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local DragonKit = require(script.Parent.DragonKit)

local DragonRiderHud = {}

local K = DragonKit
local make = K.make
local WHITE = K.WHITE
local PANEL = K.PANEL
local GREY = Color3.fromRGB(86, 88, 96)
local AMBER = Color3.fromRGB(255, 186, 60)

local player = Players.LocalPlayer

export type Callbacks = {
	skill: (slot: string) -> (),
	cycle: (slot: string, dir: number) -> (),
	dismount: () -> (),
	ascend: (input: InputObject?) -> (),
	descend: (input: InputObject?) -> (),
}

DragonRiderHud.SLOTS = {
	breath = { "breath" },
	mobility = { "dive", "dash", "burst" },
	utility = { "bomb", "sight" },
}
local SLOT_ORDER = { "breath", "mobility", "utility" }
local SLOT_TITLE = { breath = "BREATH", mobility = "MOBILITY", utility = "UTILITY" }
local SLOT_COLOR = {
	breath = Color3.fromRGB(235, 96, 30),
	mobility = Color3.fromRGB(70, 130, 220),
	utility = Color3.fromRGB(150, 80, 220),
}
local KEY_HINT = { breath = "1 / LMB", mobility = "2", utility = "3" }
local PAD_HINT = { breath = "R2", mobility = "X", utility = "Y" }
local CYCLE_HINT = { mobility = "Q", utility = "E" }
local PAD_CYCLE_HINT = { mobility = "DPad <", utility = "DPad >" }

local selectedIndex: { [string]: number } = { breath = 1, mobility = 1, utility = 1 }
local gui: ScreenGui? = nil
local refs: { [string]: any } = {}
local slotRefs: { [string]: { [string]: any } } = {}
local cooldownTotals: { [string]: number } = {}
local connections: { RBXScriptConnection } = {}
local touchMode = false

function DragonRiderHud.selected(slot: string): string
	local list = DragonRiderHud.SLOTS[slot]
	if list == nil then
		return slot
	end
	local i = selectedIndex[slot] or 1
	return list[((i - 1) % #list) + 1]
end

function DragonRiderHud.cycle(slot: string, dir: number)
	local list = DragonRiderHud.SLOTS[slot]
	if list == nil or #list < 2 then
		return
	end
	selectedIndex[slot] = (((selectedIndex[slot] or 1) - 1 + (if dir < 0 then -1 else 1)) % #list) + 1
	local s = slotRefs[slot]
	if s and s.flashUntil ~= nil then
		s.flashUntil = os.clock() + 0.35
	end
end

--- Seconds until a skill is usable, the part of it that is shared recovery, and whether it is spent.
function DragonRiderHud.cooldown(model: Model, id: string): (number, boolean, boolean)
	local now = K.serverNow()
	local ready = (K.numberAttr(model, "Ready_" .. id) or 0) - now
	local skill = K.skill(id)
	local recovery = 0
	if skill.offensive ~= false and id ~= "dash" and id ~= "sight" then
		recovery = (K.numberAttr(model, "RecoveryUntil") or 0) - now
	end
	local spent = id == "sight" and model:GetAttribute("SightUsed") == true
	local left = math.max(ready, recovery, 0)
	return left, recovery > ready and recovery > 0, spent
end

local function corner(parent: Instance, r: number)
	make("UICorner", { CornerRadius = if r >= 1 then UDim.new(1, 0) else UDim.new(0, math.floor(r * 100)) }, parent)
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local base: { [string]: any } = {
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextColor3 = WHITE,
		TextStrokeTransparency = 0.5,
		TextScaled = true,
	}
	for k, v in props do
		base[k] = v
	end
	return make("TextLabel", base, parent)
end

local function lastInputIsPad(): boolean
	local t = UserInputService:GetLastInputType()
	return t.Name:sub(1, 7) == "Gamepad"
end

local function slotButton(
	parent: Instance,
	slot: string,
	size: Vector2,
	position: UDim2,
	anchor: Vector2,
	round: boolean,
	callbacks: Callbacks
)
	local button = make("TextButton", {
		Name = "Slot_" .. slot,
		AnchorPoint = anchor,
		Position = position,
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = SLOT_COLOR[slot],
		BackgroundTransparency = 0.12,
		AutoButtonColor = false,
		Text = "",
		Active = true,
	}, parent) :: TextButton
	corner(button, if round then 1 else 0.08)
	local stroke = make(
		"UIStroke",
		{ Color = WHITE, Thickness = 2, Transparency = 0.45, ApplyStrokeMode = Enum.ApplyStrokeMode.Border },
		button
	)
	local shade = make("Frame", {
		Name = "Cooldown",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, button)
	corner(shade, if round then 1 else 0.08)
	local title = label(button, {
		Name = "Title",
		Size = UDim2.new(1, -8, 0.22, 0),
		Position = UDim2.new(0, 4, 0.08, 0),
		Text = SLOT_TITLE[slot],
		TextTransparency = 0.25,
		ZIndex = 3,
	})
	local name = label(button, {
		Name = "Skill",
		Size = UDim2.new(1, -10, 0.34, 0),
		Position = UDim2.new(0, 5, 0.32, 0),
		Text = "",
		ZIndex = 3,
	})
	local status = label(button, {
		Name = "Status",
		Size = UDim2.new(1, -10, 0.24, 0),
		Position = UDim2.new(0, 5, 0.68, 0),
		Text = "",
		ZIndex = 3,
	})
	button.Activated:Connect(function()
		callbacks.skill(slot)
	end)
	slotRefs[slot] = {
		button = button,
		shade = shade,
		title = title,
		name = name,
		status = status,
		stroke = stroke,
		flashUntil = 0,
		round = round,
	}
	return button
end

local function cycleTab(
	parent: Instance,
	slot: string,
	position: UDim2,
	anchor: Vector2,
	size: Vector2,
	callbacks: Callbacks
)
	local tab = make("TextButton", {
		Name = "Cycle_" .. slot,
		AnchorPoint = anchor,
		Position = position,
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.15,
		Text = "SWITCH",
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = WHITE,
		AutoButtonColor = true,
	}, parent) :: TextButton
	corner(tab, 0.1)
	make("UIStroke", { Color = SLOT_COLOR[slot], Thickness = 2 }, tab)
	make(
		"UIPadding",
		{
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 6),
		},
		tab
	)
	tab.Activated:Connect(function()
		callbacks.cycle(slot, 1)
	end)
	return tab
end

local function holdButton(
	parent: Instance,
	name: string,
	text: string,
	size: number,
	position: UDim2,
	onHold: (InputObject?) -> ()
)
	local button = make("TextButton", {
		Name = name,
		AnchorPoint = Vector2.new(1, 1),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.2,
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size / 5.5),
		TextColor3 = WHITE,
		AutoButtonColor = false,
	}, parent) :: TextButton
	corner(button, 1)
	make(
		"UIStroke",
		{ Color = WHITE, Thickness = 2, Transparency = 0.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border },
		button
	)
	button.InputBegan:Connect(function(input: InputObject)
		if
			input.UserInputType == Enum.UserInputType.Touch
			or input.UserInputType == Enum.UserInputType.MouseButton1
		then
			onHold(input)
		end
	end)
	return button
end

function DragonRiderHud.build(_model: Model, callbacks: Callbacks, topReserve: number)
	DragonRiderHud.destroy()
	touchMode = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local screen = make("ScreenGui", {
		Name = "BlacklineDragonHud",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 7,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}) :: ScreenGui
	local camera = workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local scale = math.clamp(viewport.Y / 720, 0.72, 1.25)

	-- Top panel ----------------------------------------------------------------------------------------
	local top = make("Frame", {
		Name = "Ride",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(260, 104),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
	}, screen)
	make("UIScale", { Scale = scale }, top)
	corner(top, 0.08)
	refs.stroke = make("UIStroke", { Color = K.RIDER, Thickness = 2, Transparency = 0.2 }, top)
	refs.rideTitle = label(
		top,
		{ Size = UDim2.new(1, 0, 0, 16), Position = UDim2.fromOffset(0, 4), Text = "DRAGON RIDE", TextColor3 = K.RIDER }
	)
	refs.seconds = label(top, { Size = UDim2.new(1, 0, 0, 40), Position = UDim2.fromOffset(0, 20), Text = "30" })
	local rideTrack = make(
		"Frame",
		{
			Size = UDim2.new(1, -24, 0, 8),
			Position = UDim2.new(0, 12, 0, 64),
			BackgroundColor3 = Color3.fromRGB(40, 38, 46),
			BorderSizePixel = 0,
		},
		top
	)
	refs.rideBar =
		make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = K.RIDER, BorderSizePixel = 0 }, rideTrack)
	label(
		top,
		{
			Size = UDim2.new(0, 30, 0, 14),
			Position = UDim2.new(0, 12, 0, 80),
			Text = "HP",
			TextXAlignment = Enum.TextXAlignment.Left,
		}
	)
	local hpTrack = make(
		"Frame",
		{
			Size = UDim2.new(1, -60, 0, 12),
			Position = UDim2.new(0, 46, 0, 81),
			BackgroundColor3 = Color3.fromRGB(40, 38, 46),
			BorderSizePixel = 0,
		},
		top
	)
	refs.hpBar = make(
		"Frame",
		{ Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(90, 220, 120), BorderSizePixel = 0 },
		hpTrack
	)
	refs.hpText = label(hpTrack, { Size = UDim2.fromScale(1, 1), Text = "", TextStrokeTransparency = 0.2, ZIndex = 2 })

	refs.banner = label(screen, {
		Name = "LandingSoon",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8 + math.floor(110 * scale)),
		Size = UDim2.fromOffset(math.floor(300 * scale), math.floor(42 * scale)),
		BackgroundColor3 = Color3.fromRGB(160, 30, 30),
		BackgroundTransparency = 0.1,
		Text = "LANDING SOON",
		Visible = false,
	})
	corner(refs.banner, 0.08)
	refs.blocked = label(screen, {
		Name = "SkillsBlocked",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8 + math.floor(158 * scale)),
		Size = UDim2.fromOffset(math.floor(380 * scale), math.floor(30 * scale)),
		BackgroundColor3 = Color3.fromRGB(60, 60, 66),
		BackgroundTransparency = 0.15,
		Text = "",
		Visible = false,
	})
	corner(refs.blocked, 0.08)

	-- Crosshair.
	local cross = make(
		"Frame",
		{
			Name = "Crosshair",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(34, 34),
			BackgroundTransparency = 1,
		},
		screen
	)
	make(
		"Frame",
		{
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(5, 5),
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
		},
		cross
	)
	local ring = make(
		"Frame",
		{
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
		},
		cross
	)
	corner(ring, 1)
	refs.crossStroke = make("UIStroke", { Color = K.FLAME, Thickness = 2, Transparency = 0.2 }, ring)

	-- Skill slots -------------------------------------------------------------------------------------
	if touchMode then
		local cluster = make(
			"Frame",
			{
				Name = "TouchCluster",
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.fromScale(1, 1),
				Size = UDim2.fromOffset(400, 300),
				BackgroundTransparency = 1,
			},
			screen
		)
		make("UIScale", { Scale = math.clamp(viewport.Y / 760, 0.75, 1.2) }, cluster)
		slotButton(
			cluster,
			"breath",
			Vector2.new(128, 128),
			UDim2.new(1, -24, 1, -24),
			Vector2.new(1, 1),
			true,
			callbacks
		)
		slotButton(
			cluster,
			"mobility",
			Vector2.new(104, 104),
			UDim2.new(1, -164, 1, -24),
			Vector2.new(1, 1),
			true,
			callbacks
		)
		slotButton(
			cluster,
			"utility",
			Vector2.new(104, 104),
			UDim2.new(1, -36, 1, -166),
			Vector2.new(1, 1),
			true,
			callbacks
		)
		cycleTab(cluster, "mobility", UDim2.new(1, -176, 1, -136), Vector2.new(1, 1), Vector2.new(80, 36), callbacks)
		cycleTab(cluster, "utility", UDim2.new(1, -148, 1, -200), Vector2.new(1, 1), Vector2.new(80, 36), callbacks)
		holdButton(cluster, "Ascend", "ASCEND", 86, UDim2.new(1, -290, 1, -122), callbacks.ascend)
		holdButton(cluster, "Descend", "DESCEND", 86, UDim2.new(1, -290, 1, -24), callbacks.descend)
		local dismount = make("TextButton", {
			Name = "Dismount",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -16, 0, math.max(topReserve, 8) + 6),
			Size = UDim2.fromOffset(124, 54),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.15,
			Text = "DISMOUNT",
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextColor3 = WHITE,
		}, screen) :: TextButton
		corner(dismount, 0.1)
		make("UIStroke", { Color = WHITE, Thickness = 1.5, Transparency = 0.4 }, dismount)
		dismount.Activated:Connect(callbacks.dismount)
	else
		local row = make(
			"Frame",
			{
				Name = "SkillRow",
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.new(0.5, 0, 1, -16),
				Size = UDim2.fromOffset(500, 116),
				BackgroundTransparency = 1,
			},
			screen
		)
		make("UIScale", { Scale = scale }, row)
		for i, slot in SLOT_ORDER do
			slotButton(
				row,
				slot,
				Vector2.new(156, 82),
				UDim2.fromOffset((i - 1) * 168 + 2, 0),
				Vector2.new(0, 0),
				false,
				callbacks
			)
			local s = slotRefs[slot]
			s.key = label(s.button, {
				Name = "Key",
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.new(0, 4, 0, -2),
				Size = UDim2.new(1, -8, 0, 18),
				Text = "",
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Color3.fromRGB(230, 230, 236),
			})
		end
		refs.hint = label(row, {
			Name = "Hint",
			Position = UDim2.fromOffset(0, 90),
			Size = UDim2.new(1, 0, 0, 20),
			Font = Enum.Font.GothamBold,
			Text = "",
			TextColor3 = Color3.fromRGB(190, 194, 202),
		})
	end
	screen.Parent = player:WaitForChild("PlayerGui")
	gui = screen
	table.insert(
		connections,
		UserInputService.LastInputTypeChanged:Connect(function()
			refs.hintDirty = true
		end)
	)
	refs.hintDirty = true
end

local function setPadMarker(model: Model, show: boolean)
	local point = model:GetAttribute("PadPoint")
	if show and refs.padMarker == nil and typeof(point) == "Vector3" and gui then
		local anchor = make("Attachment", { Name = "BlacklineDragonPad", Position = point }, workspace.Terrain)
		local board = make(
			"BillboardGui",
			{
				Name = "DragonPadMarker",
				Adornee = anchor,
				Size = UDim2.fromOffset(150, 40),
				StudsOffset = Vector3.new(0, 4, 0),
				AlwaysOnTop = true,
				LightInfluence = 0,
			},
			gui
		)
		label(
			board,
			{
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = PANEL,
				BackgroundTransparency = 0.2,
				Text = "LANDING PAD",
				TextColor3 = K.RIDER,
			}
		)
		refs.padMarker = anchor
	elseif not show and refs.padMarker then
		refs.padMarker:Destroy()
		refs.padMarker = nil
	end
end

--- Per frame while riding. `rideTotal` is the ride length seen at mount (for the bar).
function DragonRiderHud.update(model: Model, rideTotal: number)
	if gui == nil then
		return
	end
	local now = K.serverNow()
	local clock = os.clock()
	local endsAt = K.numberAttr(model, "RideEndsAt") or now
	local remaining = math.max(0, endsAt - now)
	local warn = K.mountedValue("LandingWarnSeconds", 5)
	local landing = model:GetAttribute("Autopilot") == true or remaining <= warn
	local teamColor = K.teamColor(model:GetAttribute("RiderTeam"))
	refs.seconds.Text = tostring(math.ceil(remaining))
	refs.seconds.TextColor3 = if landing then K.RED else WHITE
	refs.rideBar.Size = UDim2.fromScale(math.clamp(remaining / math.max(rideTotal, 0.1), 0, 1), 1)
	refs.rideBar.BackgroundColor3 = if landing then K.RED else teamColor
	refs.stroke.Color = if landing then K.RED else teamColor
	refs.rideTitle.TextColor3 = teamColor
	refs.banner.Visible = landing
	refs.banner.BackgroundTransparency = 0.1 + 0.3 * (0.5 + 0.5 * math.sin(clock * 8))
	setPadMarker(model, landing)
	local hp = K.numberAttr(model, "Health") or 0
	local maxHp = math.max(K.numberAttr(model, "MaxHealth") or K.mountedValue("MaxHealth", 4900), 1)
	local frac = math.clamp(hp / maxHp, 0, 1)
	refs.hpBar.Size = UDim2.fromScale(frac, 1)
	refs.hpBar.BackgroundColor3 = if frac < 0.25
		then K.RED
		elseif frac < 0.5 then AMBER
		else Color3.fromRGB(90, 220, 120)
	refs.hpText.Text = string.format("%d / %d", math.ceil(hp), math.floor(maxHp))

	local blocked = model:GetAttribute("SkillsBlocked")
	local reason: string? = if type(blocked) == "string" and blocked ~= ""
		then blocked
		elseif remaining <= 0 then "Ride over"
		else nil
	refs.blocked.Visible = reason ~= nil
	refs.blocked.Text = if reason then "SKILLS DISABLED: " .. string.upper(reason) else ""

	local pad = lastInputIsPad()
	for _, slot in SLOT_ORDER do
		local s = slotRefs[slot]
		if s == nil then
			continue
		end
		local id = DragonRiderHud.selected(slot)
		local left, isRecovery, spent = DragonRiderHud.cooldown(model, id)
		if left <= 0 then
			cooldownTotals[id] = nil
		else
			cooldownTotals[id] = math.max(cooldownTotals[id] or 0, left)
		end
		local total = cooldownTotals[id] or 1
		local name = string.upper(K.displayName(id))
		s.name.Text = name
		local list = DragonRiderHud.SLOTS[slot]
		if #list > 1 then
			s.title.Text =
				string.format("%s %d/%d", SLOT_TITLE[slot], (((selectedIndex[slot] or 1) - 1) % #list) + 1, #list)
		end
		local unusable = reason ~= nil or spent
		local fraction = if unusable then 1 else math.clamp(left / math.max(total, 0.05), 0, 1)
		s.shade.Size = UDim2.fromScale(1, fraction)
		s.shade.BackgroundColor3 = if isRecovery then Color3.fromRGB(60, 40, 0) else Color3.new(0, 0, 0)
		s.button.BackgroundColor3 = if unusable then GREY else SLOT_COLOR[slot]
		if spent then
			s.status.Text = "USED"
		elseif reason then
			s.status.Text = "OFF"
		elseif left > 0 then
			s.status.Text = if isRecovery then string.format("RECOVER %.1f", left) else string.format("%.1f s", left)
		else
			s.status.Text = "READY"
		end
		local flashing = clock < (s.flashUntil or 0)
		s.stroke.Transparency = if flashing then 0 elseif left <= 0 and not unusable then 0.2 else 0.6
		s.stroke.Color = if flashing then K.RIDER else WHITE
		if s.key and refs.hintDirty then
			local cycle = if pad then PAD_CYCLE_HINT[slot] else CYCLE_HINT[slot]
			local key = if pad then PAD_HINT[slot] else KEY_HINT[slot]
			s.key.Text = if cycle then string.format("[%s]  switch [%s]", key, cycle) else string.format("[%s]", key)
		end
	end
	if refs.hint and refs.hintDirty then
		refs.hint.Text = if pad
			then "L stick fly   A up   L1/L2 down   R stick look   B dismount"
			else "W/S fly   A/D turn   Space up   Ctrl/C down   Mouse aim   X dismount"
	end
	refs.hintDirty = false
	-- Crosshair takes the breath slot's colour, grey when nothing can fire.
	local breathLeft = DragonRiderHud.cooldown(model, "breath")
	refs.crossStroke.Color = if reason then GREY elseif breathLeft > 0 then AMBER else K.FLAME
end

function DragonRiderHud.destroy()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	if refs.padMarker then
		refs.padMarker:Destroy()
	end
	if gui then
		gui:Destroy()
		gui = nil
	end
	table.clear(refs)
	table.clear(slotRefs)
	table.clear(cooldownTotals)
end

function DragonRiderHud.resetSelection()
	selectedIndex = { breath = 1, mobility = 1, utility = 1 }
end

function DragonRiderHud.isTouch(): boolean
	return touchMode
end

return DragonRiderHud
