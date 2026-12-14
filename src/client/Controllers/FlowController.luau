--!strict
-- Player-flow router (docs/blackline/FLOW_SPEC.md, "Client screens"). It reads the server-set
-- FlowState attribute on the local Player plus SessionPhase on CrosswireState and decides what shows:
--
--   FlowState          view       screen                      camera (CameraController.setMode)
--   Opening / unset    Opening    OpeningScreen               "Opening" (scriptable at OpeningCamera)
--   HQ, Queued         HQ         HQScreen                    "HQ" (default third person, mouse free)
--   Voting             Voting     Controllers.VoteController * "HQ"
--   Briefing           Briefing   Screens.TeamSelectScreen *  spectator view over the live arena
--                                 (the team picker with the slim loadout strip; it drives the camera
--                                 and blur itself and FlowController always calls its cleanup()
--                                 when the view is anything else). BriefingScreen is the fallback.
--   InMatch            Match      combat UI only              "Match" (locked first person) / "Drone"
--   Results            Results    Screens.ResultsScreen *     "HQ"
--   (* other agents' screens, loaded only if present; each returns { show, hide, isOpen? })
--   An InMatch player whose SessionPhase is already "Results" is shown Results.
--
-- On every FlowState or SessionPhase change held inputs are dropped (InputController.clear()). On a
-- view change every Kit modal closes, a drone being piloted is recalled when the match view ends,
-- the old screen hides and the new one shows. The combat ScreenGuis (CrosswireHUD,
-- BlacklineControls, BlacklineGadgetFx) are enabled only in the match view. The Roblox touch
-- thumbstick is on in HQ (the player walks with the default controls), off on the full-screen
-- menus, and left to ControlsController in the match.
-- FlowNotice("OpenMenu", action) from the HQ prompts opens a menu: "Deploy" the matchmaking panel,
-- "Loadout" / "Locker" the loadout, "Armory" the shop's Armory (ShopScreen.open("Armory")), "Shop"
-- the shop, "Daily" daily supplies, "Leaderboards" the leaderboards. Every other FlowNotice shows as
-- a toast (kinds ending in "Error" in red, "Reward" such as "+20 CR" in green, SettingsSaved stays
-- quiet because the settings screen shows it).
-- It also starts HQPromptHelper (the command-table prompt facing check) and applies
-- Setting_masterVolume to every sound through the BlacklineMaster SoundGroup.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local SignalModule = require(Shared.Util.Signal)
local CameraController = require(script.Parent.CameraController)
local InputController = require(script.Parent.InputController)
local DroneController = require(script.Parent.DroneController)

local Client = script.Parent.Parent
local Kit = require(Client.UI.Kit)
local UnlockBanner = require(Client.UI.UnlockBanner)
local ScreensFolder = Client.Screens
local OpeningScreen = require(ScreensFolder.OpeningScreen)
local HQScreen = require(ScreensFolder.HQScreen)

local player = Players.LocalPlayer

export type View = "Opening" | "HQ" | "Voting" | "Briefing" | "Match" | "Results"
type Screen = {
	show: () -> (),
	hide: () -> (),
	isOpen: (() -> boolean)?,
}

local FlowController = {}
--- Fires (view: View, previous: View?) after the routed view changes.
FlowController.ViewChanged = SignalModule.new()

-- HudController, ControlsController and GadgetController's cloak overlay. (BlacklineScope and
-- the scoreboard toggle their own Enabled, so they are left to their controllers.)
local COMBAT_GUIS = { "CrosswireHUD", "BlacklineControls", "BlacklineGadgetFx" }
-- Where each session view's screen module lives, first match wins. The map vote is
-- Controllers/VoteController (it documents that FlowController shows and hides it); a
-- Screens/VoteScreen, if one is ever added, takes precedence.
type ScreenSource = { folder: Instance, module: string }
local SESSION_SCREENS: { [string]: { ScreenSource } } = {
	Voting = {
		{ folder = ScreensFolder, module = "VoteScreen" },
		{ folder = script.Parent, module = "VoteController" },
	},
	Briefing = {
		{ folder = ScreensFolder, module = "TeamSelectScreen" },
		{ folder = ScreensFolder, module = "BriefingScreen" },
	},
	Results = { { folder = ScreensFolder, module = "ResultsScreen" } },
}
local SESSION_VIEWS = { "Voting", "Briefing", "Results" }
local NOTICE_TONES: { [string]: string } = {
	Error = "bad",
	Denied = "bad",
	Success = "good",
	Reward = "good",
	Mastery = "good",
	Achievement = "good",
	Season = "good",
	Purchase = "good",
	Info = "normal",
}
-- Server notice kinds that end in one of these get that tone (ShopError, LoadoutError,
-- DataError, ShopBought, DailyClaimed, ...; see ShopSystem / LoadoutSystem / DataService).
local NOTICE_SUFFIX_TONES: { { suffix: string, tone: string } } = {
	{ suffix = "Error", tone = "bad" },
	{ suffix = "Denied", tone = "bad" },
	{ suffix = "Bought", tone = "good" },
	{ suffix = "Claimed", tone = "good" },
	{ suffix = "Equipped", tone = "good" },
}
-- Answers another screen already shows in place (SettingsScreen's SAVED status line).
local QUIET_NOTICES: { [string]: boolean } = {
	SettingsSaved = true,
}
local NOTICE_MAX_LENGTH = 160
local MASTER_GROUP = "BlacklineMaster"
local PROMPT_HELPER_WAIT = 10

local OPENING: Screen = { show = OpeningScreen.show, hide = OpeningScreen.hide, isOpen = OpeningScreen.isOpen }
local HQ: Screen = { show = HQScreen.show, hide = HQScreen.hide, isOpen = HQScreen.isOpen }

local current: View? = nil
local lastFlow: any = nil
local lastPhase: any = nil
local sessionScreens: { [string]: Screen | false } = {}

local function safeCall(fn: () -> (), label: string)
	local ok, err = pcall(fn)
	if not ok then
		warn(string.format("[Flow] %s: %s", label, tostring(err)))
	end
end

-- Another agent's screen module, loaded on first use. A missing module is looked up again later
-- (it may still be replicating); one that fails to load is not retried.
local function sessionScreen(view: string): Screen?
	local cached = sessionScreens[view]
	if cached == false then
		return nil
	elseif cached then
		return cached
	end
	local sources = SESSION_SCREENS[view]
	if sources == nil then
		return nil
	end
	local module: ModuleScript? = nil
	local name = view
	for _, source in sources do
		local found = source.folder:FindFirstChild(source.module)
		if found and found:IsA("ModuleScript") then
			module = found
			name = source.module
			break
		end
	end
	if module == nil then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and typeof(result) == "table" and typeof(result.show) == "function" and typeof(result.hide) == "function" then
		local isOpen = result.isOpen
		local screen: Screen = {
			show = result.show,
			hide = result.hide,
			isOpen = if typeof(isOpen) == "function" then isOpen else nil,
		}
		sessionScreens[view] = screen
		return screen
	end
	warn(string.format("[Flow] %s is not a usable screen: %s", name, if ok then "no show/hide" else tostring(result)))
	sessionScreens[view] = false
	return nil
end

-- The team picker owns a spectator camera and a blur; whatever happens, they go away when the view
-- is no longer the briefing (round reset, leaving, deploy, death).
local function cleanupPicker()
	local module = ScreensFolder:FindFirstChild("TeamSelectScreen")
	if module == nil or not module:IsA("ModuleScript") then
		return
	end
	local ok, picker = pcall(require, module)
	if ok and typeof(picker) == "table" and typeof(picker.cleanup) == "function" then
		safeCall(picker.cleanup, "TeamSelectScreen.cleanup")
	end
end

-- Leaderboards screen (Screens/LeaderboardsScreen), loaded on first use.
local function openLeaderboards()
	local module = ScreensFolder:FindFirstChild("LeaderboardsScreen")
	if module == nil or not module:IsA("ModuleScript") then
		Kit.toast("LEADERBOARDS ARE NOT AVAILABLE YET", { tone = "muted" })
		return
	end
	local ok, screen = pcall(require, module)
	if ok and typeof(screen) == "table" and typeof(screen.open) == "function" then
		safeCall(screen.open, "LeaderboardsScreen.open")
	else
		warn("[Flow] LeaderboardsScreen did not load: " .. tostring(screen))
	end
end

local function hideScreen(screen: Screen, label: string)
	local isOpen = screen.isOpen
	if isOpen == nil or isOpen() then
		safeCall(screen.hide, label .. ".hide")
	end
end

local function viewFor(flow: any, phase: any): View
	if flow == "HQ" or flow == "Queued" then
		return "HQ"
	elseif flow == "Voting" then
		return "Voting"
	elseif flow == "Briefing" then
		return "Briefing"
	elseif flow == "InMatch" then
		return if phase == "Results" then "Results" else "Match"
	elseif flow == "Results" then
		return "Results"
	end
	return "Opening"
end

local function cameraModeFor(view: View): CameraController.Mode
	if view == "Opening" then
		return "Opening"
	elseif view == "Match" then
		return if InputController.mode() ~= "Foot" then "Drone" else "Match" -- drone and bike drive the camera
	end
	return "HQ"
end

local function isCombatGui(instance: Instance): boolean
	return instance:IsA("ScreenGui") and table.find(COMBAT_GUIS, instance.Name) ~= nil
end

local function setCombatUi(on: boolean)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return
	end
	for _, child in playerGui:GetChildren() do
		if isCombatGui(child) then
			(child :: ScreenGui).Enabled = on
		end
	end
end

local function wantedTouchControls(): boolean?
	local view = current
	if view == "HQ" then
		return true
	elseif view == "Match" then
		return nil -- ControlsController decides (its own stick on touch, the default one otherwise)
	end
	return false
end

local function applyTouchControls()
	local want = wantedTouchControls()
	if want == nil then
		want = not Kit.isTouch()
	end
	pcall(function()
		if GuiService.TouchControlsEnabled ~= want then
			GuiService.TouchControlsEnabled = want
		end
	end)
end

local function apply(view: View, force: boolean?)
	local previous = current
	if view == previous and not force then
		return
	end
	current = view
	local changed = view ~= previous

	if changed then
		Kit.closeAll()
		if previous == "Match" and InputController.mode() == "Drone" then
			safeCall(DroneController.exit, "DroneController.exit")
		end
	end
	setCombatUi(view == "Match")
	applyTouchControls()
	CameraController.setMode(cameraModeFor(view))
	if view ~= "Briefing" then
		cleanupPicker()
	end

	-- Own screens first (they never yield).
	if view ~= "Opening" then
		hideScreen(OPENING, "OpeningScreen")
	end
	if view ~= "HQ" then
		hideScreen(HQ, "HQScreen")
	end
	if view == "Opening" then
		safeCall(OPENING.show, "OpeningScreen.show")
	elseif view == "HQ" then
		safeCall(HQ.show, "HQScreen.show")
	end

	-- Session screens belong to other agents; load and drive them off this thread so a slow
	-- require can never hold up routing.
	if changed or force then
		task.spawn(function()
			for _, other in SESSION_VIEWS do
				if other ~= view then
					local screen = sessionScreen(other)
					if screen then
						hideScreen(screen, other)
					end
				end
			end
			if SESSION_SCREENS[view] ~= nil and current == view then
				local screen = sessionScreen(view)
				if screen and current == view then
					safeCall(screen.show, view .. ".show")
				end
			end
		end)
	end

	if changed then
		FlowController.ViewChanged:Fire(view, previous)
	end
end

local function route(force: boolean?)
	local flow = player:GetAttribute("FlowState")
	local phase = State.get("SessionPhase")
	if flow ~= lastFlow or phase ~= lastPhase then
		lastFlow = flow
		lastPhase = phase
		InputController.clear()
	end
	apply(viewFor(flow, phase), force)
end

local function onNotice(kind: any, text: any, companionsOnly: boolean?)
	-- The reveal already shows the receipt. ShopScreen still gets the confirmation.
	if kind=="ShopBought" and companionsOnly==true then return end
	if typeof(kind) ~= "string" or typeof(text) ~= "string" then
		return
	end
	if kind == "OpenMenu" then
		if current ~= "HQ" then
			return
		end
		if text == "Deploy" then
			HQScreen.focusDeploy()
		elseif text == "Loadout" or text == "Locker" then
			HQScreen.openLoadout("HQ")
		elseif text == "Armory" then
			HQScreen.openShop("Armory")
		elseif text == "Shop" then
			HQScreen.openShop("Shop")
		elseif text == "Daily" then
			HQScreen.openShop("Daily")
		elseif text == "Leaderboards" then
			openLeaderboards()
		end
		return
	end
	if QUIET_NOTICES[kind] or #kind > NOTICE_MAX_LENGTH then
		return
	end
	local tone = NOTICE_TONES[kind]
	if tone == nil then
		for _, rule in NOTICE_SUFFIX_TONES do
			if #kind > #rule.suffix and string.sub(kind, -#rule.suffix) == rule.suffix then
				tone = rule.tone
				break
			end
		end
	end
	-- Progress moments outside a match get the unlock banner; in a match they stay small toasts.
	if current ~= "Match" and UnlockBanner.handles(kind) then
		UnlockBanner.push(kind, string.sub(text, 1, NOTICE_MAX_LENGTH))
		return
	end
	Kit.toast(string.sub(text, 1, NOTICE_MAX_LENGTH), { tone = tone or "normal" })
end

-- Profile level ups (the Level attribute rising after the profile loaded).
local function watchLevel()
	local last = player:GetAttribute("Level")
	player:GetAttributeChangedSignal("Level"):Connect(function()
		local level = player:GetAttribute("Level")
		local before = last
		last = level
		if typeof(level) ~= "number" or typeof(before) ~= "number" or level <= before then
			return
		end
		local text = string.format("Level %d", level)
		if current == "Match" then
			Kit.toast("LEVEL UP \u{00B7} " .. text, { tone = "good" })
		else
			local detail = if level - before > 1 then string.format("+%d levels", level - before) else "New gear may be ready in the Armory"
			UnlockBanner.push("LevelUp", text .. "\n" .. detail)
		end
	end)
end

-- Setting_masterVolume (0..1) scales every sound through one SoundGroup. Sounds that already
-- belong to a group keep it.
local function startAudio()
	local existing = SoundService:FindFirstChild(MASTER_GROUP)
	local master: SoundGroup
	if existing and existing:IsA("SoundGroup") then
		master = existing
	else
		master = Instance.new("SoundGroup")
		master.Name = MASTER_GROUP
		master.Parent = SoundService
	end
	local function applyVolume()
		local value = player:GetAttribute("Setting_masterVolume")
		master.Volume = if typeof(value) == "number" and value == value then math.clamp(value, 0, 1) else 1
	end
	applyVolume()
	player:GetAttributeChangedSignal("Setting_masterVolume"):Connect(applyVolume)
	local function adopt(item: Instance)
		if item:IsA("Sound") and item.SoundGroup == nil then
			item.SoundGroup = master
		end
	end
	local roots: { Instance } = { workspace, SoundService }
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		table.insert(roots, playerGui) -- UI sounds
	end
	for _, root in roots do
		root.DescendantAdded:Connect(adopt)
		for _, item in root:GetDescendants() do
			adopt(item)
		end
	end
end

-- The session agent's command-table helper (prompt facing check): { start: () -> () }.
local function startPromptHelper()
	local module = script.Parent:WaitForChild("HQPromptHelper", PROMPT_HELPER_WAIT)
	if module == nil or not module:IsA("ModuleScript") then
		warn("[Flow] HQPromptHelper not found; command-table prompts use their defaults")
		return
	end
	local ok, helper = pcall(require, module)
	if ok and typeof(helper) == "table" and typeof(helper.start) == "function" then
		safeCall(helper.start, "HQPromptHelper.start")
	else
		warn("[Flow] HQPromptHelper did not load: " .. tostring(helper))
	end
end

--- The routed view (nil before start).
function FlowController.view(): View?
	return current
end

function FlowController.init()
	-- Nothing to build: screens build on first show, and routing starts in start().
end

function FlowController.start()
	player:GetAttributeChangedSignal("FlowState"):Connect(function()
		route()
	end)
	State.changed("SessionPhase", function()
		route()
	end)
	-- Entering or leaving the drone inside the match swaps the camera mode.
	InputController.ModeChanged:Connect(function()
		if current == "Match" then
			CameraController.setMode(cameraModeFor("Match"))
		end
	end)
	-- A respawn resets the default camera's subject; put the mode back on top of it.
	player.CharacterAdded:Connect(function()
		task.defer(function()
			local view = current
			if view then
				CameraController.setMode(cameraModeFor(view))
				if view ~= "Briefing" then
					cleanupPicker()
				end
			end
			applyTouchControls()
		end)
	end)
	-- ControlsController flips the Roblox thumbstick when the input type changes; outside the
	-- match this module has the last word.
	pcall(function()
		GuiService:GetPropertyChangedSignal("TouchControlsEnabled"):Connect(function()
			local want = wantedTouchControls()
			if want ~= nil and GuiService.TouchControlsEnabled ~= want then
				task.defer(applyTouchControls)
			end
		end)
	end)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	watchLevel()

	route(true)

	local playerGui = player:WaitForChild("PlayerGui")
	playerGui.ChildAdded:Connect(function(child: Instance)
		if isCombatGui(child) then
			(child :: ScreenGui).Enabled = current == "Match"
		end
	end)
	setCombatUi(current == "Match")

	task.spawn(startAudio)
	task.spawn(startPromptHelper)
end

return FlowController
