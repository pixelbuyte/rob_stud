--!strict
-- Opens the Design Shop (Screens/DesignShopScreen; docs/blackline/DESIGN_SHOP.md) from HQ prompts.
-- Any ProximityPrompt under Workspace.BlacklineHQ with the attribute HQAction = "DesignShop" (the
-- shop wing's counter and podiums, src/server/Map/HQShopWing.luau) opens it on this client. The
-- server's SessionSystem ignores that action, so nothing goes over the network; HQPromptHelper still
-- decides which HQ prompt is shown (facing check, HQ / Queued only).
--
-- API
--   DesignShopPromptHelper.init() / start()   controller lifecycle (client ORDER, after FlowController)

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")

local DesignShopPromptHelper = {}

local HQ_NAME = "BlacklineHQ"
local ACTION_ATTRIBUTE = "HQAction"
local ACTION = "DesignShop"

local player = Players.LocalPlayer
local connection: RBXScriptConnection? = nil

local function isShopPrompt(prompt: ProximityPrompt): boolean
	if prompt:GetAttribute(ACTION_ATTRIBUTE) ~= ACTION then
		return false
	end
	local hq = workspace:FindFirstChild(HQ_NAME)
	return hq ~= nil and prompt:IsDescendantOf(hq)
end

local function allowed(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "HQ" or flow == "Queued"
end

local function onTriggered(prompt: ProximityPrompt, who: Player)
	if who ~= player or not isShopPrompt(prompt) or not allowed() then
		return
	end
	local screens = script.Parent.Parent:FindFirstChild("Screens")
	local module = if screens then screens:FindFirstChild("DesignShopScreen") else nil
	if module == nil or not module:IsA("ModuleScript") then
		warn("[DesignShop] Screens.DesignShopScreen is missing")
		return
	end
	local ok, err = pcall(function()
		local screen: any = require(module :: ModuleScript)
		screen.open()
	end)
	if not ok then
		warn("[DesignShop] could not open the shop: " .. tostring(err))
	end
end

function DesignShopPromptHelper.init() end

function DesignShopPromptHelper.start()
	if connection then
		return
	end
	connection = ProximityPromptService.PromptTriggered:Connect(onTriggered)
end

return DesignShopPromptHelper
