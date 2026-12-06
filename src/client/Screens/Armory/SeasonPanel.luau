--!strict
-- SEASON window (Part 2 step 4): the current season pass from shared/Season.luau and the player's
-- "Season" attribute (SeasonSystem). Tier progress, time left, and a sideways track of every tier
-- with its free and premium reward. Rewards pay automatically on the server when a tier is
-- reached; nothing to claim here. Premium is bought through MarketplaceService once the owner has
-- created the product (Season.premiumProductId ~= 0); until then the button reads "Coming soon".

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Season = require(Shared.Season)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local SeasonPanel = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local GOOD = Color3.fromRGB(76, 201, 133)
local MUTED = Color3.fromRGB(150, 154, 160)
local CELL = Color3.fromRGB(28, 30, 34)
local GOLD = Color3.fromRGB(255, 196, 40)

local COLUMN_W = 92
local LABEL_W = 78

local modal: any = nil
local refs: { [string]: any } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function read(): any
	local raw = player:GetAttribute("Season")
	if typeof(raw) ~= "string" or raw == "" then
		return nil
	end
	local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and typeof(value) == "table" then value else nil
end

local function timeLeft(def: Season.Def): string
	local left = math.max(0, def.endsAt - now())
	local days = math.floor(left / 86400)
	if days >= 1 then
		return string.format("ENDS IN %d DAY%s", days, if days == 1 then "" else "S")
	end
	return string.format("ENDS IN %d H", math.ceil(left / 3600))
end

local function cell(parent: Instance, name: string, y: number, h: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = UDim2.new(1, -6, 0, h)
	f.Position = UDim2.fromOffset(3, y)
	f.BackgroundColor3 = CELL
	f.BackgroundTransparency = 0.15
	f.BorderSizePixel = 0
	f.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Edge"
	stroke.Thickness = 1
	stroke.Color = Color3.fromRGB(60, 63, 68)
	stroke.Parent = f
	return f
end

local function paintTrack(def: Season.Def, data: any)
	local track: ScrollingFrame = refs.track
	for _, child in track:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local tier = if data then data.tier else 0
	local premium = data ~= nil and data.premium == true
	for t = 1, def.tiers do
		local column = Instance.new("Frame")
		column.Name = "Tier" .. t
		column.Size = UDim2.new(0, COLUMN_W, 1, -8)
		column.Position = UDim2.fromOffset((t - 1) * COLUMN_W, 0)
		column.BackgroundTransparency = 1
		column.Parent = track
		local reached = t <= tier
		local isNext = t == tier + 1
		Kit.text(column, tostring(t), UDim2.new(1, 0, 0, 20), UDim2.fromOffset(0, 0), nil, {
			textSize = 14,
			color = if reached then GOOD elseif isNext then ORANGE else MUTED,
		})
		local free = cell(column, "Free", 24, 62)
		local paid = cell(column, "Premium", 92, 62)
		for _, spec in { { frame = free, reward = def.free[t], owned = reached }, { frame = paid, reward = def.premium[t], owned = reached and premium } } do
			local reward: Season.Reward = spec.reward
			local edge = spec.frame:FindFirstChild("Edge") :: UIStroke
			if spec.owned then
				edge.Color = GOOD
			elseif isNext then
				edge.Color = ORANGE
			end
			Kit.text(spec.frame, reward.label, UDim2.new(1, -8, 1, -18), UDim2.fromOffset(4, 4), nil, {
				textSize = if reward.item then 11 else 13,
				color = if reward.item then GOLD else nil,
				wrap = true,
			})
			Kit.text(spec.frame, if spec.owned then "\u{2713}" elseif spec.frame == paid and not premium then "PREMIUM" else "", UDim2.new(1, -6, 0, 14), UDim2.new(0, 3, 1, -16), nil, {
				textSize = 10,
				color = if spec.owned then GOOD else MUTED,
			})
		end
	end
	track.CanvasSize = UDim2.fromOffset(def.tiers * COLUMN_W, 0)
	-- Keep the next tier in view.
	local focus = math.clamp(tier - 2, 0, def.tiers)
	track.CanvasPosition = Vector2.new(focus * COLUMN_W, 0)
end

local function paint()
	if modal == nil then
		return
	end
	local def = Season.current(now())
	if def == nil then
		refs.title.Text = "NO SEASON RUNNING"
		refs.timer.Text = ""
		refs.tierLabel.Text = "The next season starts soon."
		refs.fill.Size = UDim2.fromScale(0, 1)
		refs.xpLabel.Text = ""
		refs.catchup.Text = ""
		refs.buy.root.Visible = false
		return
	end
	local data = read()
	local xp = if data then tonumber(data.xp) or 0 else 0
	local tier = Season.tierFor(def, xp)
	refs.title.Text = string.format("SEASON %02d  \u{00B7}  %s", def.number, string.upper(def.name))
	refs.timer.Text = timeLeft(def)
	if tier >= def.tiers then
		refs.tierLabel.Text = string.format("TIER %d / %d  \u{00B7}  COMPLETE", tier, def.tiers)
		refs.fill.Size = UDim2.fromScale(1, 1)
		refs.xpLabel.Text = ""
	else
		local into = xp - tier * def.xpPerTier
		refs.tierLabel.Text = string.format("TIER %d / %d", tier, def.tiers)
		refs.fill.Size = UDim2.fromScale(math.clamp(into / def.xpPerTier, 0, 1), 1)
		refs.xpLabel.Text = string.format("%d / %d XP to tier %d", into, def.xpPerTier, tier + 1)
	end
	local catchup = if data then tonumber(data.catchup) or 0 else 0
	refs.catchup.Text = if catchup > 0 and tier < def.tiers
		then string.format("CATCH-UP +%d%%  \u{00B7}  %d BONUS XP LEFT", math.floor(Season.Catchup.rate * 100 + 0.5), catchup)
		else ""
	local buy = refs.buy
	buy.root.Visible = true
	if data and data.premium then
		buy:setLabel("PREMIUM OWNED")
		buy:setPrimary(false)
		buy:setEnabled(false)
	elseif def.premiumProductId == 0 then
		buy:setLabel("PREMIUM \u{00B7} COMING SOON")
		buy:setPrimary(false)
		buy:setEnabled(false)
	else
		buy:setLabel(string.format("UNLOCK PREMIUM  \u{E002} %d", def.premiumDisplayRobux))
		buy:setPrimary(true)
		buy:setEnabled(true)
	end
	paintTrack(def, data)
end

local function build()
	modal = Kit.modal("BlacklineSeason", {
		title = "SEASON",
		size = Vector2.new(640, 350),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body: Frame = modal.body
	refs.title = Kit.text(body, "", UDim2.new(1, -220, 0, 22), UDim2.fromOffset(10, 4), nil, { textSize = 16, color = ORANGE, alignX = Enum.TextXAlignment.Left, truncate = true })
	refs.timer = Kit.text(body, "", UDim2.fromOffset(200, 22), UDim2.new(1, -10, 0, 4), Vector2.new(1, 0), { textSize = 12, color = MUTED, alignX = Enum.TextXAlignment.Right })
	refs.tierLabel = Kit.text(body, "", UDim2.fromOffset(240, 20), UDim2.fromOffset(10, 30), nil, { textSize = 14, alignX = Enum.TextXAlignment.Left })
	local bar = Instance.new("Frame")
	bar.Name = "TierBar"
	bar.Size = UDim2.new(1, -250, 0, 8)
	bar.Position = UDim2.fromOffset(10, 56)
	bar.BackgroundColor3 = Color3.fromRGB(48, 51, 56)
	bar.BorderSizePixel = 0
	bar.Parent = body
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = ORANGE
	fill.BorderSizePixel = 0
	fill.Parent = bar
	refs.fill = fill
	refs.xpLabel = Kit.text(body, "", UDim2.fromOffset(260, 16), UDim2.fromOffset(10, 68), nil, { textSize = 11, color = MUTED, alignX = Enum.TextXAlignment.Left })
	refs.catchup = Kit.text(body, "", UDim2.fromOffset(240, 16), UDim2.new(1, -10, 0, 78), Vector2.new(1, 0), { name = "Catchup", textSize = 11, color = GOLD, alignX = Enum.TextXAlignment.Right })
	local buy = Kit.button(body, "PREMIUM", {
		name = "BuyPremium",
		size = UDim2.fromOffset(220, 44),
		position = UDim2.new(1, -10, 0, 32),
		anchor = Vector2.new(1, 0),
		textSize = 12,
	})
	buy.Activated:Connect(function()
		local def = Season.current(now())
		local data = read()
		if def and def.premiumProductId ~= 0 and not (data and data.premium) then
			MarketplaceService:PromptProductPurchase(player, def.premiumProductId)
		end
	end)
	refs.buy = buy
	-- Row labels, then the sideways track.
	Kit.text(body, "FREE", UDim2.fromOffset(LABEL_W - 8, 62), UDim2.fromOffset(6, 120), nil, { textSize = 12, color = MUTED })
	Kit.text(body, "PREMIUM", UDim2.fromOffset(LABEL_W - 8, 62), UDim2.fromOffset(6, 188), nil, { textSize = 12, color = GOLD })
	local track = Instance.new("ScrollingFrame")
	track.Name = "Track"
	track.Size = UDim2.new(1, -LABEL_W - 8, 0, 170)
	track.Position = UDim2.fromOffset(LABEL_W, 96)
	track.BackgroundTransparency = 1
	track.BorderSizePixel = 0
	track.ScrollingDirection = Enum.ScrollingDirection.X
	track.ScrollBarThickness = 5
	track.Parent = body
	refs.track = track
	player:GetAttributeChangedSignal("Season"):Connect(function()
		if modal and modal:isOpen() then
			paint()
		end
	end)
end

function SeasonPanel.open()
	if modal == nil then
		build()
	end
	paint()
	modal:open()
end

return SeasonPanel
