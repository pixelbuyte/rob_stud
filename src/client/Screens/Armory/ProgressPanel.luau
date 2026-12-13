--!strict
-- Account tier, with separate mastery, companion bond and achievement progress.
--   MASTERY       the 16 loadout weapons with mastery level 1-20, a bar to the next level and the next
--                 reward. Reads the player's "Mastery" attribute (JSON { [weaponId] = xp }) and derives
--                 levels with shared/Mastery.luau, the same maths the server pays rewards with.
--   ACHIEVEMENTS  the 30 achievements with progress (server: AchievementSystem, attribute
--                 "Achievements"; hidden ones arrive as "???" until earned).
-- Rewards pay automatically on the server; there is nothing to claim here.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Mastery = require(Shared.Mastery)
local Progression = require(Shared.Progression)
local Registry = require(Shared.Weapons.Registry)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local Badge = require(script.Parent.Parent.Parent.UI.RankBadge)
local Wildlife = require(Shared.PortWildlife)
local Common = require(script.Parent.Common)
local player = Players.LocalPlayer
local ProgressPanel = {}

local ICE = Color3.fromRGB(98, 219, 255)
local STEEL = Color3.fromRGB(27, 50, 78)
local INK = Color3.fromRGB(7, 16, 31)
local GOOD = Color3.fromRGB(76, 201, 133)
local MUTED = Color3.fromRGB(162, 190, 219)

local modal: any = nil
local rowsFrame: ScrollingFrame? = nil
local summary: TextLabel? = nil
local tabs: { [string]: any } = {}
local current = "Mastery"
local account: Frame
local function drawAccount()
	account:ClearAllChildren()
	local xp = tonumber(player:GetAttribute("XP")) or 0
	local level, into, need = Progression.levelProgress(xp)
	local tier, title = Badge.level(level)
	local accent = ({ Color3.fromRGB(252, 177, 114), ICE, Color3.fromRGB(255, 219, 114), GOOD })[tier]
	Badge.draw(account, tier, 5, 3, 56)
	Kit.text(account, string.upper(title), UDim2.fromOffset(125, 15), UDim2.fromOffset(69, 10), nil,
		{ textSize = 11, alignX = Enum.TextXAlignment.Left, color = accent })
	Kit.text(account, "LEVEL " .. level, UDim2.fromOffset(125, 25), UDim2.fromOffset(68, 26), nil,
		{ textSize = 21, font = Kit.Fonts.Heavy, alignX = Enum.TextXAlignment.Left })
	local nextText = if need == 0 then "MAX LEVEL" else "NEXT   /   LEVEL " .. (level + 1)
	Kit.text(account, nextText, UDim2.fromOffset(157, 17), UDim2.fromOffset(202, 11), nil,
		{ textSize = 12, color = ICE, alignX = Enum.TextXAlignment.Left })
	local xpText = if need == 0 then Common.commas(xp) .. " XP" else Common.commas(into) .. " / " .. Common.commas(need) .. " XP"
	Kit.text(account, xpText, UDim2.fromOffset(160, 17), UDim2.new(1, -18, 0, 11), Vector2.new(1, 0),
		{ textSize = 12, alignX = Enum.TextXAlignment.Right })
	local track = Kit.new("Frame", { Name = "AccountTrack", Size = UDim2.new(1, -220, 0, 7),
		Position = UDim2.fromOffset(202, 36), BackgroundColor3 = STEEL, BorderSizePixel = 0 }, account)
	Kit.new("Frame", { Name = "AccountFill", Size = UDim2.fromScale(if need > 0 then math.clamp(into / need, 0, 1) else 1, 1),
		BackgroundColor3 = accent, BorderSizePixel = 0 }, track)
end

local function decode(name: string): any
	local raw = player:GetAttribute(name)
	if typeof(raw) ~= "string" then
		return nil
	end
	local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok then value else nil
end

local function clear(frame: ScrollingFrame)
	for _, child in frame:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	frame.CanvasPosition = Vector2.zero
end

local function newRow(frame: ScrollingFrame, name: string, order: number): Frame
	local r = Instance.new("Frame")
	r.Name = name
	r.Size = UDim2.new(1, -8, 0, 46)
	r.BackgroundColor3 = STEEL
	r.BackgroundTransparency = 0.2
	r.BorderSizePixel = 0
	r.LayoutOrder = order
	r.Parent = frame
	return r
end

local function bar(r: Frame, fraction: number, color: Color3)
	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Size = UDim2.new(1, -152, 0, 5)
	track.Position = UDim2.fromOffset(50, 30)
	track.BackgroundColor3 = Color3.fromRGB(58, 84, 115)
	track.BorderSizePixel = 0
	track.Parent = r
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Parent = track
end

local function rewardText(reward: Mastery.Reward, weaponId: string): string
	if reward.charm then
		local charm = Mastery.FamilyCharm[weaponId]
		local item = if charm then Progression.shopItem(charm) else nil
		return if item then item.displayName .. " charm" else reward.label
	end
	return reward.label
end

local function paintMastery(frame: ScrollingFrame)
	local xpById = decode("Mastery")
	if typeof(xpById) ~= "table" then
		xpById = {}
	end
	local mastered, total = 0, 0
	for order, id in Mastery.weapons() do
		local def = Registry.get(id)
		local xp = tonumber(xpById[id]) or 0
		local level, into, need = Mastery.progress(xp)
		total += 1
		if level >= Mastery.MaxLevel then
			mastered += 1
		end
		local r = newRow(frame, "Mastery_" .. id, order)
		Badge.draw(r, Badge.level(level), 5, 4, 38)
		local name = if def then def.displayName else id
		Kit.text(r, string.format("%s  \u{00B7}  LVL %d", name, level), UDim2.new(1, -272, 0, 20), UDim2.fromOffset(50, 4), nil, { textSize = 13, alignX = Enum.TextXAlignment.Left, truncate = true })
		local nextReward = Mastery.nextReward(level)
		local right = if level >= Mastery.MaxLevel then "MASTERED" elseif nextReward then string.format("LVL %d: %s", nextReward.level, rewardText(nextReward, id)) else ""
		Kit.text(r, right, UDim2.fromOffset(220, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), { textSize = 12, color = if level >= Mastery.MaxLevel then GOOD else ICE, alignX = Enum.TextXAlignment.Right, truncate = true })
		if level >= Mastery.MaxLevel then
			bar(r, 1, GOOD)
			Kit.text(r, "MAX", UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, color = GOOD, alignX = Enum.TextXAlignment.Right })
		else
			bar(r, into / math.max(1, need), ICE)
			Kit.text(r, string.format("%d / %d XP", into, need), UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, alignX = Enum.TextXAlignment.Right })
		end
	end
	if summary then
		summary.Text = string.format("+%d XP per elimination   /   %d of %d mastered", Mastery.XpPerKill, mastered, total)
	end
end

local function paintAchievements(frame: ScrollingFrame)
	local list = decode("Achievements")
	if typeof(list) ~= "table" then
		list = {}
	end
	local done = 0
	for order, a in list do
		if a.done then
			done += 1
		end
		local r = newRow(frame, "Achievement_" .. tostring(a.id), order)
		Badge.draw(r, if a.done then 4 else 2, 5, 4, 38)
		local title = (if a.done then "\u{2713} " else "") .. tostring(a.title) .. " \u{2014} " .. tostring(a.text)
		Kit.text(r, title, UDim2.new(1, -202, 0, 20), UDim2.fromOffset(50, 4), nil, { textSize = 13, color = if a.done then GOOD else nil, alignX = Enum.TextXAlignment.Left, truncate = true })
		local reward = {}
		if (tonumber(a.xp) or 0) > 0 then
			table.insert(reward, "+" .. tostring(a.xp) .. " XP")
		end
		if (tonumber(a.credits) or 0) > 0 then
			table.insert(reward, "+" .. tostring(a.credits) .. " CR")
		end
		Kit.text(r, table.concat(reward, "  "), UDim2.fromOffset(150, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), { textSize = 12, color = if a.done then MUTED else ICE, alignX = Enum.TextXAlignment.Right })
		local goal = math.max(1, tonumber(a.goal) or 1)
		local progress = if a.done then goal else math.floor(tonumber(a.progress) or 0)
		bar(r, progress / goal, if a.done then GOOD else ICE)
		Kit.text(r, if a.hidden and not a.done then "?" else string.format("%d / %d", progress, goal), UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, alignX = Enum.TextXAlignment.Right })
	end
	if summary then
		summary.Text = string.format("%d of %d unlocked   /   Automatic rewards", done, #list)
	end
end

local function paintBonds(frame: ScrollingFrame)
	for order, id in Wildlife.Names do
		local item = Progression.shopItem("pet_" .. id)
		if not item then continue end
		local xp = tonumber(player:GetAttribute("PetXP_" .. id)) or 0
		local level = Wildlife.level(xp)
		local base = if level == 1 then 0 else Wildlife.Level2
		local cap = if level == 1 then Wildlife.Level2 else Wildlife.Level3
		local row = newRow(frame, "Bond_" .. id, order)
		local color = Common.RarityColors[item.rarity] or ICE
		Badge.draw(row, order, 5, 4, 38, true)
		Kit.text(row, string.upper(item.displayName) .. "    /    BOND " .. level, UDim2.fromOffset(196, 20), UDim2.fromOffset(50, 4), nil,
			{ textSize = 13, color = color, alignX = Enum.TextXAlignment.Left })
		Kit.text(row, item.description, UDim2.new(1, -258, 0, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0),
			{ textSize = 12, truncate = true, alignX = Enum.TextXAlignment.Right })
		bar(row, if level == 3 then 1 else (xp - base) / (cap - base), color)
		Kit.text(row, if level == 3 then "MAX" else string.format("%d / %d XP", xp, cap), UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0),
			{ textSize = 12, alignX = Enum.TextXAlignment.Right })
	end
	if summary then
		summary.Text = string.format("Bonds 2 and 3 unlock at %d and %d XP", Wildlife.Level2, Wildlife.Level3)
	end
end

local function paint(keepScroll: boolean?)
	local frame = rowsFrame
	if frame == nil then
		return
	end
	local position = frame.CanvasPosition
	clear(frame)
	for name, button in tabs do
		button:setPrimary(name == current)
	end
	if current == "Mastery" then
		paintMastery(frame)
	elseif current == "Bonds" then
		paintBonds(frame)
	else
		paintAchievements(frame)
	end
	if keepScroll then frame.CanvasPosition = position end
end

local function build()
	modal = Kit.modal("BlacklineProgress", {
		title = "PROGRESS",
		size = Vector2.new(670, 412),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body: Frame = modal.body
	modal.panel.BackgroundColor3 = INK
	modal.panel.BackgroundTransparency = 0
	Kit.setOutline(modal.panel, STEEL)
	account = Kit.new("Frame", { Name = "Account", BackgroundColor3 = Color3.fromRGB(16, 34, 58),
		Size = UDim2.new(1, -16, 0, 62), Position = UDim2.fromOffset(8, 0), BorderSizePixel = 0 }, body)
	for i, spec in { { id = "Mastery", label = "MASTERY" }, { id = "Bonds", label = "COMPANIONS" }, { id = "Achievements", label = "ACHIEVEMENTS" } } do
		local button = Kit.button(body, spec.label, {
			name = spec.id .. "Tab",
			size = UDim2.fromOffset(125, 44),
			fill = Color3.fromRGB(18, 101, 189),
			position = UDim2.fromOffset(8 + (i - 1) * 131, 70),
			textSize = 12,
		})
		button.Activated:Connect(function()
			current = spec.id
			paint()
		end)
		tabs[spec.id] = button
	end
	summary = Kit.text(body, "", UDim2.new(1, -412, 0, 44), UDim2.new(1, -8, 0, 70), Vector2.new(1, 0), {
		name = "Summary",
		textSize = 11,
		color = MUTED,
		alignX = Enum.TextXAlignment.Right,
		wrap = true,
	})
	local list = Instance.new("ScrollingFrame")
	list.Name = "Rows"
	list.Size = UDim2.new(1, -16, 1, -122)
	list.Position = UDim2.fromOffset(8, 122)
	list.ScrollBarImageColor3 = ICE
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollBarThickness = 4
	list.Parent = body
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 5)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = list
	rowsFrame = list
	local function watch(attribute: string, tab: string)
		player:GetAttributeChangedSignal(attribute):Connect(function()
			if not modal:isOpen() then return end
			if attribute == "XP" then
				drawAccount()
			elseif tab == current then
				paint(true)
			end
		end)
	end
	watch("XP", "Account")
	watch("Mastery", "Mastery")
	watch("Achievements", "Achievements")
	for _, name in Wildlife.Names do watch("PetXP_" .. name, "Bonds") end
end

function ProgressPanel.open(tab: string?)
	if modal == nil then
		build()
	end
	drawAccount()
	if tab == "Mastery" or tab == "Achievements" or tab == "Bonds" then
		current = tab
	end
	paint()
	modal:open()
end

function ProgressPanel.isOpen(): boolean
	return modal ~= nil and modal:isOpen()
end

function ProgressPanel.close(): boolean
	if not ProgressPanel.isOpen() then return false end
	modal:close()
	return true
end

return ProgressPanel
