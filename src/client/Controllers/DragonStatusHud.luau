--!strict
-- [DragonV2] Dragon status UI every player sees (readable with sound off):
--   * boss bar (top centre): the nearest dragon in a fight - its name, HP and an "EXPOSED x2" flash while
--     the throat is open; a ridden dragon shows "<rider>'S DRAGON" in the rider's team colour.
--   * banners: "MOVE!" with the move name and a red screen edge while the local player stands in a
--     telegraph that can hurt them, "SCANNED" while an enemy rider's Dragon Sight has them
--     (character ScannedUntil), "SNATCHED" while a dragon carries them (character DragonSnatched), and the
--     rider's own "DRAGON SIGHT" timer.
--   * claim board over the saddle while the dragon can be claimed: which team may claim, seconds left,
--     a segmented ring that fills while someone holds (ClaimHoldEndsAt) and who is holding.
--   * Dragon Sight results for the rider: Highlights on spotted enemies and fading last-known pings.

local Players = game:GetService("Players")

local DragonKit = require(script.Parent.DragonKit)

local DragonStatusHud = {}

local K = DragonKit
local make = K.make
local WHITE = K.WHITE
local PANEL = K.PANEL

local player = Players.LocalPlayer
local NONFIGHT = {
	Claimable = true,
	Defeated = true,
	Departing = true,
	Landing = true, -- after a ride: no HP pool, landing on the pad
	Inactive = true,
	Hidden = true,
	Away = true,
	Resting = true,
	Waiting = true,
	Gone = true,
}

local gui: ScreenGui? = nil
local refs: { [string]: any } = {}

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local base: { [string]: any } = {
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextColor3 = WHITE,
		TextStrokeTransparency = 0.4,
		TextScaled = true,
	}
	for k, v in props do
		base[k] = v
	end
	return make("TextLabel", base, parent)
end

local function banner(parent: Instance, name: string, y: number, color: Color3): TextLabel
	local b = label(parent, {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, y),
		Size = UDim2.fromOffset(420, 44),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.12,
		Visible = false,
		Text = "",
	})
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
	make(
		"UIPadding",
		{
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
		},
		b
	)
	return b
end

local function ensureGui(topReserve: number): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local screen = make("ScreenGui", {
		Name = "BlacklineDragonStatus",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 6,
	}) :: ScreenGui
	local camera = workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local scale = math.clamp(viewport.Y / 720, 0.72, 1.2)
	local holder = make("Frame", {
		Name = "Holder",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, math.max(topReserve, 60) + 4),
		Size = UDim2.fromOffset(440, 240),
		BackgroundTransparency = 1,
	}, screen)
	make("UIScale", { Scale = scale }, holder)
	-- Boss bar.
	local boss = make(
		"Frame",
		{
			Name = "Boss",
			Size = UDim2.fromOffset(440, 46),
			Position = UDim2.fromOffset(0, 0),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.25,
			BorderSizePixel = 0,
			Visible = false,
		},
		holder
	)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, boss)
	refs.boss = boss
	refs.bossStroke = make("UIStroke", { Color = K.WILD, Thickness = 2, Transparency = 0.3 }, boss)
	refs.bossName = label(
		boss,
		{
			Size = UDim2.new(0.62, -8, 0, 18),
			Position = UDim2.fromOffset(8, 3),
			Text = "",
			TextXAlignment = Enum.TextXAlignment.Left,
		}
	)
	refs.bossTag = label(
		boss,
		{
			Size = UDim2.new(0.38, -8, 0, 18),
			Position = UDim2.new(0.62, 0, 0, 3),
			Text = "",
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Color3.fromRGB(255, 220, 90),
		}
	)
	local track = make(
		"Frame",
		{
			Size = UDim2.new(1, -16, 0, 14),
			Position = UDim2.fromOffset(8, 25),
			BackgroundColor3 = Color3.fromRGB(40, 32, 30),
			BorderSizePixel = 0,
		},
		boss
	)
	refs.bossFill =
		make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = K.WILD, BorderSizePixel = 0 }, track)
	refs.bossText = label(track, { Size = UDim2.fromScale(1, 1), Text = "", ZIndex = 2, TextStrokeTransparency = 0.2 })
	-- Banners stacked under the boss bar.
	refs.danger = banner(holder, "DragonDanger", 54, Color3.fromRGB(190, 24, 20))
	refs.scanned = banner(holder, "DragonScanned", 104, Color3.fromRGB(150, 20, 60))
	refs.snatched = banner(holder, "DragonSnatched", 154, Color3.fromRGB(170, 70, 10))
	refs.sight = banner(holder, "DragonSight", 104, Color3.fromRGB(150, 90, 20))
	-- Red screen edge while standing in danger.
	local edge = make(
		"Frame",
		{ Name = "DangerEdge", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, ZIndex = 0 },
		screen
	)
	make("UIStroke", { Color = K.DANGER, Thickness = 14, Transparency = 0.3 }, edge)
	refs.edge = edge
	refs.edgeStroke = edge:FindFirstChildOfClass("UIStroke")
	screen.Parent = player:WaitForChild("PlayerGui")
	gui = screen
	return screen
end

-- Boss bar --------------------------------------------------------------------------------------------

local function bossCandidate(models: { Model }): Model?
	local camera = workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local best: Model? = nil
	local bestD = 260
	for _, model in models do
		if model.Parent == nil then
			continue
		end
		local hp = K.numberAttr(model, "Health") or 0
		if hp <= 0 then
			continue
		end
		local ridden = model:GetAttribute("Mounted") == true or model:GetAttribute("RiderId") ~= nil
		if model:GetAttribute("RiderId") == player.UserId then
			continue -- the rider has their own HUD
		end
		if not ridden and NONFIGHT[model:GetAttribute("Phase") :: any] then
			continue
		end
		local d = (model:GetPivot().Position - camera.CFrame.Position).Magnitude
		if d < bestD then
			best, bestD = model, d
		end
	end
	return best
end

local function updateBoss(model: Model?)
	local boss = refs.boss
	if boss == nil then
		return
	end
	boss.Visible = model ~= nil
	if model == nil then
		return
	end
	local now = K.serverNow()
	local ridden = model:GetAttribute("Mounted") == true or model:GetAttribute("RiderId") ~= nil
	local hp = K.numberAttr(model, "Health") or 0
	local maxHp = math.max(K.numberAttr(model, "MaxHealth") or 1, 1)
	local color: Color3
	if ridden then
		local team = model:GetAttribute("RiderTeam")
		color = K.teamColor(team)
		local riderName = model:GetAttribute("RiderName")
		local ally = team ~= nil and team == K.myTeam()
		refs.bossName.Text =
			string.upper(string.format("%s'S DRAGON", if type(riderName) == "string" then riderName else "RIDER"))
		refs.bossTag.Text = if ally then "ALLY" else "ENEMY RIDER"
		refs.bossTag.TextColor3 = color
	else
		color = K.variantColor(model, "telegraphColor", K.WILD)
		local name = K.variant(model).displayName
		refs.bossName.Text = string.upper(if type(name) == "string" then name else "DRAGON")
		local exposed = K.numberAttr(model, "ExposedUntil")
		if exposed and now < exposed then
			local mult = K.wildValue("ExposedDamageMultiplier", 2)
			refs.bossTag.Text = string.format("EXPOSED x%g  SHOOT THE THROAT", mult)
			refs.bossTag.TextColor3 = Color3.fromRGB(255, 230, 90)
			refs.bossTag.TextTransparency = 0.3 * (0.5 + 0.5 * math.sin(os.clock() * 14))
		else
			refs.bossTag.Text = ""
			refs.bossTag.TextTransparency = 0
		end
	end
	local exposedNow = not ridden and (K.numberAttr(model, "ExposedUntil") or 0) > now
	refs.bossFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
	refs.bossFill.BackgroundColor3 = if exposedNow then Color3.fromRGB(255, 230, 90) else color
	refs.bossStroke.Color = if exposedNow then Color3.fromRGB(255, 230, 90) else color
	refs.bossText.Text = string.format("%d / %d", math.ceil(hp), math.floor(maxHp))
end

-- Claim board ------------------------------------------------------------------------------------------

local boards: { [Model]: { board: BillboardGui, segments: { Frame }, title: TextLabel, sub: TextLabel } } = {}
local SEGMENTS = 16

local function buildBoard(model: Model, seat: BasePart)
	local board = make("BillboardGui", {
		Name = "DragonClaimBoard",
		Adornee = seat,
		Size = UDim2.fromOffset(250, 150),
		StudsOffset = Vector3.new(0, 6, 0),
		AlwaysOnTop = true,
		MaxDistance = 320,
		LightInfluence = 0,
		ResetOnSpawn = false,
	}, K.folder()) :: BillboardGui
	local ring = make(
		"Frame",
		{
			Name = "Ring",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 0),
			Size = UDim2.fromOffset(84, 84),
			BackgroundTransparency = 1,
		},
		board
	)
	local segments: { Frame } = {}
	for i = 1, SEGMENTS do
		local angle = (i - 1) / SEGMENTS * 360
		local pivot = make(
			"Frame",
			{
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(0, 0),
				BackgroundTransparency = 1,
				Rotation = angle,
			},
			ring
		)
		local seg = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(0, -42),
			Size = UDim2.fromOffset(10, 16),
			BackgroundColor3 = Color3.fromRGB(60, 60, 66),
			BorderSizePixel = 0,
		}, pivot) :: Frame
		make("UICorner", { CornerRadius = UDim.new(0, 3) }, seg)
		table.insert(segments, seg)
	end
	local center = label(
		ring,
		{
			Name = "Seconds",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(46, 36),
			Text = "",
		}
	)
	local title = label(
		board,
		{
			Name = "Title",
			Position = UDim2.fromOffset(0, 90),
			Size = UDim2.new(1, 0, 0, 28),
			BackgroundColor3 = PANEL,
			BackgroundTransparency = 0.2,
			Text = "",
		}
	)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, title)
	local sub = label(
		board,
		{
			Name = "Sub",
			Position = UDim2.fromOffset(0, 120),
			Size = UDim2.new(1, 0, 0, 22),
			Font = Enum.Font.GothamBold,
			Text = "",
		}
	)
	boards[model] = { board = board, segments = segments, title = title, sub = sub }
	local _ = center
end

local function clearBoard(model: Model)
	local b = boards[model]
	if b then
		boards[model] = nil
		b.board:Destroy()
	end
end

--- Claim board for one dragon. `eligible` = the local player may claim it.
function DragonStatusHud.updateClaim(model: Model, eligible: boolean)
	local now = K.serverNow()
	local endsAt = K.numberAttr(model, "ClaimEndsAt")
	local claimable = model:GetAttribute("Phase") == "Claimable"
		or (endsAt ~= nil and endsAt > now and model:GetAttribute("ClaimTeam") ~= nil)
	local seat = model:FindFirstChild("Seat", true)
	if not claimable or not (seat and seat:IsA("BasePart")) or model:GetAttribute("RiderId") ~= nil then
		clearBoard(model)
		return
	end
	if boards[model] == nil then
		buildBoard(model, seat)
	end
	local b = boards[model]
	local team = model:GetAttribute("ClaimTeam")
	local color = K.teamColor(team)
	local left = math.max(0, (endsAt or now) - now)
	local holdEnds = K.numberAttr(model, "ClaimHoldEndsAt")
	local holderId = model:GetAttribute("ClaimHolderId")
	local holdSeconds = K.claimValue("HoldSeconds", 3)
	local progress = 0
	if holdEnds and holderId ~= nil then
		progress = math.clamp(1 - (holdEnds - now) / math.max(holdSeconds, 0.05), 0, 1)
	end
	local lit = math.floor(progress * SEGMENTS + 0.0001)
	for i, seg in b.segments do
		seg.BackgroundColor3 = if i <= lit then color else Color3.fromRGB(60, 60, 66)
		seg.BackgroundTransparency = if i <= lit then 0 else 0.3
	end
	local ring = b.board:FindFirstChild("Ring")
	local seconds = if ring then ring:FindFirstChild("Seconds") else nil
	if seconds and seconds:IsA("TextLabel") then
		seconds.Text = tostring(math.ceil(left))
		seconds.TextColor3 = if left < 3 then K.RED else WHITE
	end
	b.title.TextColor3 = color
	b.title.Text = if eligible
		then "HOLD TO CLAIM DRAGON"
		else string.format("%s CAN CLAIM", string.upper(K.teamName(team)))
	if holderId ~= nil then
		local holder = if type(holderId) == "number" then Players:GetPlayerByUserId(holderId) else nil
		local who = if holder == player
			then "YOU ARE"
			else (if holder then string.upper(holder.DisplayName) .. " IS" else "SOMEONE IS")
		b.sub.Text = who .. " CLAIMING - DON'T GET HIT"
		b.sub.TextColor3 = color
	else
		b.sub.Text = if eligible then "Hold at the saddle. Damage breaks the hold." else ""
		b.sub.TextColor3 = Color3.fromRGB(220, 220, 228)
	end
end

function DragonStatusHud.removeModel(model: Model)
	clearBoard(model)
end

-- Sight (rider) ----------------------------------------------------------------------------------------

local sightEndsAt = 0
local highlights: { [Model]: Highlight } = {}
local pings: { { gui: BillboardGui, anchor: Attachment, born: number, life: number } } = {}

local function clearHighlights()
	for model, h in highlights do
		h:Destroy()
		highlights[model] = nil
	end
end

--- DragonFx "SightScan" (rider only): a = { endsAt, visible = { Model }, pings = { { position, at } } }.
function DragonStatusHud.sightScan(spec: any)
	if type(spec) ~= "table" then
		return
	end
	local now = K.serverNow()
	if type(spec.endsAt) == "number" then
		sightEndsAt = math.clamp(spec.endsAt, now, now + 15)
	end
	local seen: { [Model]: boolean } = {}
	if type(spec.visible) == "table" then
		for _, model in spec.visible do
			if typeof(model) == "Instance" and model:IsA("Model") then
				seen[model] = true
				if highlights[model] == nil then
					highlights[model] = make("Highlight", {
						Name = "DragonSightMark",
						Adornee = model,
						FillColor = K.DANGER,
						FillTransparency = 0.55,
						OutlineColor = Color3.fromRGB(255, 230, 120),
						OutlineTransparency = 0,
						DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
					}, K.folder())
				end
			end
		end
	end
	for model, h in highlights do
		if not seen[model] then
			h:Destroy()
			highlights[model] = nil
		end
	end
	local life = K.num(K.skill("sight"), "pingSeconds", 1.5)
	if type(spec.pings) == "table" then
		for _, ping in spec.pings do
			local pos = if type(ping) == "table" then ping.position else nil
			if K.finiteVector(pos) and #pings < 24 then
				local anchor =
					make("Attachment", { Name = "DragonSightPing", Position = pos }, workspace.Terrain) :: Attachment
				local board = make(
					"BillboardGui",
					{
						Adornee = anchor,
						Size = UDim2.fromOffset(110, 46),
						AlwaysOnTop = true,
						LightInfluence = 0,
						MaxDistance = 400,
					},
					K.folder()
				) :: BillboardGui
				local dot = make(
					"Frame",
					{
						AnchorPoint = Vector2.new(0.5, 0),
						Position = UDim2.fromScale(0.5, 0),
						Size = UDim2.fromOffset(16, 16),
						BackgroundColor3 = K.DANGER,
						BorderSizePixel = 0,
					},
					board
				)
				make("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
				make("UIStroke", { Color = WHITE, Thickness = 2 }, dot)
				label(
					board,
					{
						Position = UDim2.fromOffset(0, 18),
						Size = UDim2.new(1, 0, 0, 22),
						Text = "LAST SEEN",
						TextColor3 = Color3.fromRGB(255, 200, 190),
					}
				)
				table.insert(pings, { gui = board, anchor = anchor, born = os.clock(), life = life })
			end
		end
	end
end

function DragonStatusHud.clearSight()
	sightEndsAt = 0
	clearHighlights()
	for _, p in pings do
		p.gui:Destroy()
		p.anchor:Destroy()
	end
	table.clear(pings)
end

local function stepSight()
	local now = K.serverNow()
	if sightEndsAt > 0 and now >= sightEndsAt then
		sightEndsAt = 0
		clearHighlights()
	end
	local clock = os.clock()
	for i = #pings, 1, -1 do
		local p = pings[i]
		local age = (clock - p.born) / p.life
		if age >= 1 then
			p.gui:Destroy()
			p.anchor:Destroy()
			table.remove(pings, i)
		else
			for _, d in p.gui:GetDescendants() do
				if d:IsA("Frame") then
					d.BackgroundTransparency = age
				elseif d:IsA("TextLabel") then
					d.TextTransparency = age
				elseif d:IsA("UIStroke") then
					d.Transparency = age
				end
			end
		end
	end
end

-- Per frame -------------------------------------------------------------------------------------------

local scannedFallback = 0

--- DragonFx "Scanned" (a = endsAt, server time): used when the character attribute has not arrived yet.
function DragonStatusHud.setScanned(endsAt: number)
	local now = K.serverNow()
	if endsAt == endsAt then
		scannedFallback = math.clamp(endsAt, 0, now + 15)
	end
end

export type StepInfo = {
	models: { Model },
	topReserve: number,
	danger: boolean,
	dangerLeft: number,
	dangerName: string?,
	riding: boolean,
}

function DragonStatusHud.step(info: StepInfo)
	local anyDragon = #info.models > 0
	if not anyDragon and gui == nil then
		return
	end
	ensureGui(info.topReserve)
	local now = K.serverNow()
	local clock = os.clock()
	updateBoss(if info.riding then nil else bossCandidate(info.models))
	-- Danger.
	refs.danger.Visible = info.danger
	refs.edge.Visible = info.danger
	if info.danger then
		refs.danger.Text = if info.dangerName
			then string.format("MOVE!  %s  %.1f", string.upper(info.dangerName), info.dangerLeft)
			else string.format("MOVE!  %.1f", info.dangerLeft)
		local pulse = 0.5 + 0.5 * math.sin(clock * (if info.dangerLeft < 0.6 then 26 else 12))
		refs.danger.BackgroundTransparency = 0.05 + 0.3 * pulse
		if refs.edgeStroke then
			refs.edgeStroke.Transparency = 0.15 + 0.5 * pulse
		end
	end
	-- Scanned / snatched (local character).
	local character = player.Character
	local scannedUntil = math.max(K.numberAttr(character, "ScannedUntil") or 0, scannedFallback)
	local scanned = scannedUntil > now and not info.riding
	refs.scanned.Visible = scanned
	if scanned then
		refs.scanned.Text = string.format("SCANNED - A DRAGON RIDER SEES YOU  %.0f", math.ceil(scannedUntil - now))
		refs.scanned.BackgroundTransparency = 0.1 + 0.25 * (0.5 + 0.5 * math.sin(clock * 8))
	end
	local snatched = character ~= nil
		and character:GetAttribute("DragonSnatched") ~= nil
		and character:GetAttribute("DragonSnatched") ~= false
	refs.snatched.Visible = snatched
	if snatched then
		refs.snatched.Text = "SNATCHED!  HOLD ON"
	end
	-- Rider's own Dragon Sight timer.
	local sightOn = info.riding and sightEndsAt > now
	refs.sight.Visible = sightOn
	if sightOn then
		refs.sight.Text = string.format("DRAGON SIGHT  %.1f", sightEndsAt - now)
	end
	stepSight()
end

function DragonStatusHud.clearAll()
	for model in boards do
		clearBoard(model)
	end
	DragonStatusHud.clearSight()
	if gui then
		gui:Destroy()
		gui = nil
	end
	table.clear(refs)
end

return DragonStatusHud
