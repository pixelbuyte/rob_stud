--!strict
-- Mirror UpgradeSystem's offer. Only the server can grant a tier or debit Credits.
local HttpService = game:GetService("HttpService")
local player = game:GetService("Players").LocalPlayer
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Net = require(Shared.Net)
local Upgrades = require(Shared.Weapons.GadgetUpgrades)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Common)

local Panel = {}
local CONFIRM_WINDOW = 5
local RESPONSE_TIMEOUT = 8

function Panel.new(parent: Instance, size: UDim2, position: UDim2)
	local button = Kit.button(parent, "", {
		name = "UpgradeCloak", size = size, position = position, textSize = 11, zIndex = 4,
	})
	local confirmTier: number? = nil
	local pending: string? = nil
	local generation = 0

	local function reset()
		generation += 1
		confirmTier = nil
	end

	local function render()
		local tier = player:GetAttribute("CloakTier")
		local seconds = player:GetAttribute("CloakSeconds")
		button:setEnabled(false)
		button:setSelected(false)
		if typeof(tier) ~= "number" or typeof(seconds) ~= "number" then
			button:setLabel("LOADING UPGRADE…")
			return
		end
		local price = Upgrades.nextPrice(tier)
		if pending then
			button:setLabel("UPGRADING…")
		elseif price == nil or seconds >= Upgrades.Cloak.Max then
			button:setLabel(string.format("MAX CLOAK  ·  %g s", seconds))
		elseif Common.credits() < price then
			button:setLabel("NEED " .. Common.cr(price - Common.credits()) .. " MORE")
		else
			local confirming = confirmTier == tier
			local duration = math.min(Upgrades.Cloak.Max, seconds + Upgrades.Cloak.TierSeconds)
			local offer = if confirming then "CONFIRM" else string.format("%g → %g s", seconds, duration)
			button:setLabel(offer .. "  ·  " .. Common.cr(price))
			button:setSelected(confirming)
			button:setEnabled(true)
		end
	end

	button.Activated:Connect(function()
		local tier = player:GetAttribute("CloakTier")
		if pending or typeof(tier) ~= "number" or not button.root.Visible then
			return
		end
		local price = Upgrades.nextPrice(tier)
		if price == nil or Common.credits() < price then
			return
		end
		if confirmTier ~= tier then
			confirmTier = tier
			local ticket = generation
			task.delay(CONFIRM_WINDOW, function()
				if generation == ticket then
					reset()
					render()
				end
			end)
		else
			reset()
			local id = HttpService:GenerateGUID(false)
			pending = id
			Net.event("GadgetUpgradeBuy"):FireServer(id, "cloak", tier + 1, price, Upgrades.PriceVersion)
			task.delay(RESPONSE_TIMEOUT, function()
				if pending == id then
					pending = nil
					render()
				end
			end)
		end
		render()
	end)
	for _, name in { "Credits", "CloakTier", "CloakSeconds" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			reset()
			render()
		end)
	end
	Net.event("FlowNotice").OnClientEvent:Connect(function(kind)
		if kind == "UpgradeError" or kind == "UpgradeBought" or kind == "UpgradePriceChanged" then
			pending = nil
			reset()
			render()
		end
	end)
	button.root.Visible = false
	return {
		root = button.root,
		setVisible = function(_, visible: boolean)
			if not visible then
				reset()
			end
			button.root.Visible = visible
			if visible then
				render()
			end
		end,
	}
end

return Panel
