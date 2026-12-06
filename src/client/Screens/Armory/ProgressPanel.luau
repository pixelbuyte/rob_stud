--!strict
-- Progress window (Part 2 step 2). Two tabs:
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

local player = Players.LocalPlayer
local ProgressPanel = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local GOOD = Color3.fromRGB(76, 201, 133)
local MUTED = Color3.fromRGB(150, 154, 160)

local modal: any = nil
local rowsFrame: ScrollingFrame? = nil
local summary: TextLabel? = nil
local tabs: { [string]: any } = {}
local current = "Mastery"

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
	r.BackgroundColor3 = Color3.fromRGB(28, 30, 34)
	r.BackgroundTransparency = 0.2
	r.BorderSizePixel = 0
	r.LayoutOrder = order
	r.Parent = frame
	return r
end

local function bar(r: Frame, fraction: number, color: Color3)
	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Size = UDim2.new(1, -110, 0, 6)
	track.Position = UDim2.fromOffset(8, 30)
	track.BackgroundColor3 = Color3.fromRGB(48, 51, 56)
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
		local name = if def then def.displayName else id
		Kit.text(r, string.format("%s  \u{00B7}  LVL %d", name, level), UDim2.new(1, -230, 0, 20), UDim2.fromOffset(8, 4), nil, { textSize = 13, alignX = Enum.TextXAlignment.Left, truncate = true })
		local nextReward = Mastery.nextReward(level)
		local right = if level >= Mastery.MaxLevel then "MASTERED" elseif nextReward then string.format("LVL %d: %s", nextReward.level, rewardText(nextReward, id)) else ""
		Kit.text(r, right, UDim2.fromOffset(220, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), { textSize = 12, color = if level >= Mastery.MaxLevel then GOOD else ORANGE, alignX = Enum.TextXAlignment.Right, truncate = true })
		if level >= Mastery.MaxLevel then
			bar(r, 1, GOOD)
			Kit.text(r, "MAX", UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, color = GOOD, alignX = Enum.TextXAlignment.Right })
		else
			bar(r, into / math.max(1, need), ORANGE)
			Kit.text(r, string.format("%d / %d XP", into, need), UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, alignX = Enum.TextXAlignment.Right })
		end
	end
	if summary then
		summary.Text = string.format("+%d mastery XP per elimination with that weapon or its melee power. Mastered %d / %d.", Mastery.XpPerKill, mastered, total)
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
		local title = (if a.done then "\u{2713} " else "") .. tostring(a.title) .. " \u{2014} " .. tostring(a.text)
		Kit.text(r, title, UDim2.new(1, -160, 0, 20), UDim2.fromOffset(8, 4), nil, { textSize = 13, color = if a.done then GOOD else nil, alignX = Enum.TextXAlignment.Left, truncate = true })
		local reward = {}
		if (tonumber(a.xp) or 0) > 0 then
			table.insert(reward, "+" .. tostring(a.xp) .. " XP")
		end
		if (tonumber(a.credits) or 0) > 0 then
			table.insert(reward, "+" .. tostring(a.credits) .. " CR")
		end
		Kit.text(r, table.concat(reward, "  "), UDim2.fromOffset(150, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), { textSize = 12, color = if a.done then MUTED else ORANGE, alignX = Enum.TextXAlignment.Right })
		local goal = math.max(1, tonumber(a.goal) or 1)
		local progress = if a.done then goal else math.floor(tonumber(a.progress) or 0)
		bar(r, progress / goal, if a.done then GOOD else ORANGE)
		Kit.text(r, if a.hidden and not a.done then "?" else string.format("%d / %d", progress, goal), UDim2.fromOffset(96, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, alignX = Enum.TextXAlignment.Right })
	end
	if summary then
		summary.Text = string.format("Unlocked %d / %d. Rewards pay the moment an achievement unlocks.", done, #list)
	end
end

local function paint()
	local frame = rowsFrame
	if frame == nil then
		return
	end
	clear(frame)
	for name, button in tabs do
		button:setSelected(name == current)
	end
	if current == "Mastery" then
		paintMastery(frame)
	else
		paintAchievements(frame)
	end
end

local function build()
	modal = Kit.modal("BlacklineProgress", {
		title = "PROGRESS",
		size = Vector2.new(600, 340),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body: Frame = modal.body
	for i, spec in { { id = "Mastery", label = "MASTERY" }, { id = "Achievements", label = "ACHIEVEMENTS" } } do
		local button = Kit.button(body, spec.label, {
			name = spec.id .. "Tab",
			size = UDim2.fromOffset(150, 30),
			position = UDim2.fromOffset(8 + (i - 1) * 158, 4),
			textSize = 12,
		})
		button.Activated:Connect(function()
			current = spec.id
			paint()
		end)
		tabs[spec.id] = button
	end
	summary = Kit.text(body, "", UDim2.new(1, -340, 0, 30), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), {
		name = "Summary",
		textSize = 11,
		color = MUTED,
		alignX = Enum.TextXAlignment.Right,
		wrap = true,
	})
	local list = Instance.new("ScrollingFrame")
	list.Name = "Rows"
	list.Size = UDim2.new(1, -16, 1, -48)
	list.Position = UDim2.fromOffset(8, 42)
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
	for _, attribute in { "Mastery", "Achievements" } do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			if modal and attribute == current then
				paint()
			end
		end)
	end
end

function ProgressPanel.open(tab: string?)
	if modal == nil then
		build()
	end
	if tab == "Mastery" or tab == "Achievements" then
		current = tab
	end
	paint()
	modal:open()
end

return ProgressPanel
