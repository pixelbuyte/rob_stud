--!strict
-- The Armory's DAILY tab (EQUIPMENT_SPEC.md section 6, target ui_daily_supplies.png): seven day
-- cards (50 / 75 / 100 / 125 / 150 / 200 CR, day 7 the Signal Tag charm + 250 CR), each CLAIMED,
-- CLAIM (today, orange) or locked, a big CLAIM button and the time until the next claim or until
-- the streak resets. Numbers come from Progression.Daily; the state from the DataService mirror:
-- DailyDay (1..7), DailyReadyAt (0 = ready), DailyResetAt (0 = no streak). Past DailyResetAt the
-- streak shows day 1 again (the server re-checks on claim).
-- CLAIM fires DailyClaim(); the server answers with the attributes (and a DailyClaimed /
-- DailyError FlowNotice, which ShopScreen forwards through panel:onNotice).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Common)

type Button = Kit.Button

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local DailyPanel = {}

export type Panel = {
	root: Frame,
	refresh: (self: Panel) -> (),
	onNotice: (self: Panel, kind: string, text: string) -> (),
	isReady: (self: Panel) -> boolean,
}

local CLAIM_TIMEOUT = 8 -- seconds without an answer before the button frees up again

type DayCard = {
	root: Frame,
	footer: Frame,
	footerLabel: TextLabel,
	lock: Frame,
	check: Frame,
	title: TextLabel,
}

-- (day 1..7, readyAt, resetAt, streak) as the client sees it now.
local function status(): (number, number, number, number)
	local now = workspace:GetServerTimeNow()
	local dayValue = player:GetAttribute("DailyDay")
	local readyValue = player:GetAttribute("DailyReadyAt")
	local resetValue = player:GetAttribute("DailyResetAt")
	local day = if typeof(dayValue) == "number" and dayValue == dayValue then math.clamp(math.floor(dayValue), 1, #Progression.Daily.Rewards) else 1
	local readyAt = if typeof(readyValue) == "number" and readyValue == readyValue then readyValue else 0
	local resetAt = if typeof(resetValue) == "number" and resetValue == resetValue then resetValue else 0
	if resetAt > 0 and now >= resetAt then
		return 1, 0, 0, 0 -- a day was missed: the streak starts over
	end
	-- Waiting for the next claim: DailyStreak cards are claimed (all seven right after day 7, when
	-- DailyDay has already wrapped to 1). Ready: everything before today is claimed.
	local streak = day - 1
	local streakValue = player:GetAttribute("DailyStreak")
	if readyAt > now and typeof(streakValue) == "number" and streakValue == streakValue then
		streak = math.clamp(math.floor(streakValue), 0, #Progression.Daily.Rewards)
	end
	return day, readyAt, resetAt, streak
end

local function loaded(): boolean
	return player:GetAttribute("ProfileLoaded") == true or typeof(player:GetAttribute("DailyReadyAt")) == "number"
end

function DailyPanel.new(parent: Instance, size: Vector2, position: UDim2): Panel
	local root: Frame = Kit.new("Frame", {
		Name = "Daily",
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = position,
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 1,
	}, parent)

	Kit.slash(root, { size = UDim2.fromOffset(20, 20), position = UDim2.fromOffset(0, 12) })
	Kit.text(root, "DAILY SUPPLIES", UDim2.new(1, -200, 0, 24), UDim2.fromOffset(26, 12), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = Enum.TextXAlignment.Left,
	})
	Kit.text(root, "Log in daily to claim progressive rewards. Missing a day restarts the streak at day 1.", UDim2.new(1, -200, 0, 14), UDim2.fromOffset(26, 34), Vector2.new(0, 0.5), {
		name = "Subtitle",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local timerLabel = Kit.text(root, "", UDim2.fromOffset(190, 16), UDim2.new(1, 0, 0, 12), Vector2.new(1, 0.5), {
		name = "Timer",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})

	-- Seven cards across the full width.
	local rewards = Progression.Daily.Rewards
	local count = #rewards
	local gap = 6
	local cardW = math.floor((size.X - gap * (count - 1)) / count)
	local cardH = 130
	local cardsTop = 50
	local cards: { DayCard } = {}
	for index, reward in rewards do
		local card = Kit.panel(root, UDim2.fromOffset(cardW, cardH), UDim2.fromOffset((index - 1) * (cardW + gap), cardsTop), nil, {
			name = "Day" .. index,
			style = "fill",
			color = COLORS.GraphiteRaised,
		})
		local title = Kit.text(card, "DAY " .. index, UDim2.new(1, -8, 0, 16), UDim2.new(0.5, 0, 0, 14), Vector2.new(0.5, 0.5), {
			name = "DayLabel",
			font = FONTS.Heavy,
			textSize = 13,
			zIndex = 2,
		})
		local bonus = if reward.item then Progression.shopItem(reward.item) else nil
		if bonus then
			Common.itemIcon(card, bonus, 34, UDim2.new(0.5, 0, 0, 48), Vector2.new(0.5, 0.5))
			Kit.text(card, string.upper(bonus.displayName), UDim2.new(1, -6, 0, 13), UDim2.new(0.5, 0, 0, 75), Vector2.new(0.5, 0.5), {
				name = "Bonus",
				font = FONTS.Heavy,
				textSize = 10,
				zIndex = 2,
				truncate = true,
			})
			Kit.text(card, "+ " .. Common.cr(reward.credits), UDim2.new(1, -6, 0, 13), UDim2.new(0.5, 0, 0, 90), Vector2.new(0.5, 0.5), {
				name = "Amount",
				font = FONTS.Heavy,
				textSize = 11,
				color = COLORS.Muted,
				zIndex = 2,
			})
		else
			Common.creditChip(card, 34, UDim2.new(0.5, 0, 0, 48), Vector2.new(0.5, 0.5))
			Kit.text(card, Common.cr(reward.credits), UDim2.new(1, -6, 0, 18), UDim2.new(0.5, 0, 0, 82), Vector2.new(0.5, 0.5), {
				name = "Amount",
				font = FONTS.Heavy,
				textSize = 15,
				zIndex = 2,
			})
		end
		local footer: Frame = Kit.new("Frame", {
			Name = "Footer",
			Size = UDim2.new(1, -8, 0, 28),
			Position = UDim2.new(0.5, 0, 1, -4),
			AnchorPoint = Vector2.new(0.5, 1),
			BackgroundColor3 = COLORS.Graphite,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, card)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 4) }, footer)
		local footerLabel = Kit.text(footer, "", UDim2.new(1, -4, 1, 0), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), {
			name = "State",
			font = FONTS.Heavy,
			textSize = 11,
			zIndex = 3,
		})
		local lock = Common.lock(footer, 16, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
		local check = Common.check(footer, 14, UDim2.new(0, 6, 0.5, 0), Vector2.new(0, 0.5))
		cards[index] = { root = card, footer = footer, footerLabel = footerLabel, lock = lock, check = check, title = title }
	end

	-- One row under the day cards (all 44+ tall, the touch minimum):
	--   CONTRACTS | PROGRESS | CLAIM (the one orange button) | REVIVES | STARTER PACK
	local rowY = cardsTop + cardH + 10
	-- Starter Pack offer (Robux, Armory/StarterPack) at the right end of the row.
	local packButton = Kit.button(root, "STARTER PACK", {
		name = "StarterPackButton",
		size = UDim2.fromOffset(120, 44),
		position = UDim2.new(1, -8, 0, rowY),
		anchor = Vector2.new(1, 0),
		textSize = 12,
	})
	packButton.Activated:Connect(function()
		require(script.Parent.StarterPack).open()
	end)
	-- Revive tokens shop / cart (Armory/RevivePanel, docs/blackline/REVIVE_SHOP.md).
	local revivesButton = Kit.button(root, "REVIVES", {
		name = "RevivesButton",
		size = UDim2.fromOffset(84, 44),
		position = UDim2.new(1, -132, 0, rowY),
		anchor = Vector2.new(1, 0),
		textSize = 12,
	})
	revivesButton.Activated:Connect(function()
		require(script.Parent.RevivePanel).open()
	end)
	-- Contracts (ContractSystem) and Progress (mastery + achievements) windows at the left end.
	local contractsButton = Kit.button(root, "CONTRACTS", {
		name = "ContractsButton",
		size = UDim2.fromOffset(100, 44),
		position = UDim2.fromOffset(8, rowY),
		textSize = 12,
	})
	contractsButton.Activated:Connect(function()
		require(script.Parent.ContractsPanel).open()
	end)
	local progressButton = Kit.button(root, "PROGRESS", {
		name = "ProgressButton",
		size = UDim2.fromOffset(100, 44),
		position = UDim2.fromOffset(112, rowY),
		textSize = 12,
	})
	progressButton.Activated:Connect(function()
		require(script.Parent.ProgressPanel).open()
	end)

	local claim = Kit.button(root, "CLAIM", {
		name = "Claim",
		variant = "primary",
		size = UDim2.fromOffset(212, 48),
		position = UDim2.fromOffset(218, rowY),
		textSize = 18,
	})
	local message = Kit.text(root, "", UDim2.fromOffset(300, 14), UDim2.fromOffset(324, rowY + 52), Vector2.new(0.5, 0), {
		name = "Message",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Bad,
	})

	local pendingAt: number? = nil
	local errorText = ""

	local panel: Panel
	local function paint()
		local now = workspace:GetServerTimeNow()
		local day, readyAt, resetAt, streak = status()
		local ready = loaded() and readyAt <= now
		for index, card in cards do
			local claimed = index <= streak
			local today = index == day
			Kit.setOutline(card.root, if today and ready then COLORS.Orange else nil)
			card.check.Visible = claimed
			card.lock.Visible = not claimed and not today
			card.footerLabel.Visible = claimed or today
			card.title.TextColor3 = if claimed then COLORS.Muted elseif today then COLORS.Text else COLORS.Text
			if claimed then
				card.footerLabel.Text = "   CLAIMED"
				card.footerLabel.TextColor3 = COLORS.Muted
				card.footer.BackgroundColor3 = COLORS.Graphite
			elseif today then
				card.footerLabel.Text = if ready then "CLAIM" else "NEXT"
				card.footerLabel.TextColor3 = COLORS.Text
				card.footer.BackgroundColor3 = if ready then COLORS.Orange else COLORS.Graphite
			else
				card.footer.BackgroundColor3 = COLORS.Graphite
			end
		end
		local reward = Progression.dailyReward(day)
		if not loaded() then
			claim:setLabel("LOADING")
			claim:setEnabled(false)
			timerLabel.Text = ""
		elseif pendingAt ~= nil then
			claim:setLabel("CLAIMING...")
			claim:setEnabled(false)
		elseif ready then
			claim:setLabel("CLAIM " .. Common.cr(reward.credits) .. (if reward.item then " + CHARM" else ""))
			claim:setPrimary(true)
			claim:setEnabled(true)
			timerLabel.Text = if resetAt > 0 then "STREAK RESETS IN " .. string.upper(Common.formatWait(resetAt - now)) else ""
		else
			claim:setLabel("NEXT CLAIM IN " .. string.upper(Common.formatWait(readyAt - now)))
			claim:setPrimary(false)
			claim:setEnabled(false)
			timerLabel.Text = "DAY " .. day .. " OPENS IN " .. string.upper(Common.formatWait(readyAt - now))
		end
		message.Text = errorText
	end

	claim.Activated:Connect(function()
		local _, readyAt = status()
		if pendingAt ~= nil or not loaded() or readyAt > workspace:GetServerTimeNow() then
			return
		end
		local stamp = os.clock()
		pendingAt = stamp
		errorText = ""
		Net.event("DailyClaim"):FireServer()
		paint()
		task.delay(CLAIM_TIMEOUT, function()
			if pendingAt == stamp then
				pendingAt = nil
				errorText = "NO ANSWER FROM THE SERVER. TRY AGAIN."
				paint()
			end
		end)
	end)

	for _, name in { "DailyDay", "DailyReadyAt", "DailyResetAt", "DailyStreak", "ProfileLoaded" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			if name == "DailyReadyAt" or name == "DailyDay" then
				pendingAt = nil -- the server answered
				errorText = ""
			end
			if root.Visible then
				paint()
			end
		end)
	end

	panel = {
		root = root,
		refresh = function(_self: Panel)
			paint()
		end,
		onNotice = function(_self: Panel, kind: string, text: string)
			if pendingAt == nil then
				return
			end
			if kind == "DailyError" then
				pendingAt = nil
				errorText = string.upper(text)
				paint()
			elseif kind == "DailyClaimed" then
				pendingAt = nil
				errorText = ""
				paint()
			end
		end,
		isReady = function(_self: Panel): boolean
			local _, readyAt = status()
			return loaded() and readyAt <= workspace:GetServerTimeNow()
		end,
	}
	return panel
end

return DailyPanel
