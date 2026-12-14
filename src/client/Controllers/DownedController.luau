--!strict
-- Revival on the client (server: ReviveSystem).
--   * Local player downed: a "YOU'RE DOWN" panel with the bleed-out bar and "a teammate can revive you".
--   * Downed teammates: an orange REVIVE marker over them, seen through walls, with their bleed-out bar.
--   * The RevivePrompt is hidden on our own body and on enemies (the server checks the team anyway).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)

local player = Players.LocalPlayer

local DownedController = {}

local ORANGE = Color3.fromRGB(255, 106, 26)
local PANEL = Color3.fromRGB(14, 15, 18)

local selfGui: ScreenGui? = nil
local selfFill: Frame? = nil
local markers: { [Model]: BillboardGui } = {}

local function teamOf(p: Player): string?
	return if p.Team then p.Team.Name else nil
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function buildSelf()
	if selfGui then
		return
	end
	local gui = make("ScreenGui", { Name = "BlacklineDowned", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 8 })
	make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(120, 10, 10), BackgroundTransparency = 0.82, BorderSizePixel = 0 }, gui)
	local panel = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.62), Size = UDim2.fromOffset(300, 92),
		BackgroundColor3 = PANEL, BackgroundTransparency = 0.15, BorderSizePixel = 0,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, panel)
	make("UIStroke", { Color = ORANGE, Transparency = 0.3 }, panel)
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 34), Position = UDim2.fromOffset(0, 8), BackgroundTransparency = 1, Text = "YOU'RE DOWN",
		Font = Enum.Font.GothamBlack, TextSize = 24, TextColor3 = Color3.new(1, 1, 1),
	}, panel)
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18), Position = UDim2.fromOffset(0, 42), BackgroundTransparency = 1,
		Text = "A teammate can revive you", Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = Color3.fromRGB(200, 204, 210),
	}, panel)
	local track = make("Frame", { Position = UDim2.new(0, 16, 1, -20), Size = UDim2.new(1, -32, 0, 6), BackgroundColor3 = Color3.fromRGB(45, 47, 52), BorderSizePixel = 0 }, panel)
	selfFill = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0 }, track)
	gui.Parent = player:WaitForChild("PlayerGui")
	selfGui = gui
end

local function clearSelf()
	if selfGui then
		selfGui:Destroy()
		selfGui = nil
		selfFill = nil
	end
end

local function marker(character: Model): BillboardGui?
	local existing = markers[character]
	if existing then
		return existing
	end
	local head = character:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then
		return nil
	end
	local bb = make("BillboardGui", { Name = "ReviveMarker", Size = UDim2.fromOffset(90, 34), StudsOffset = Vector3.new(0, 2.6, 0), AlwaysOnTop = true, MaxDistance = 250, Adornee = head })
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 20), BackgroundColor3 = ORANGE, BackgroundTransparency = 0.05, Text = "REVIVE",
		Font = Enum.Font.GothamBlack, TextSize = 13, TextColor3 = Color3.new(1, 1, 1),
	}, bb)
	local track = make("Frame", { Name = "Track", Position = UDim2.fromOffset(0, 24), Size = UDim2.new(1, 0, 0, 5), BackgroundColor3 = PANEL, BorderSizePixel = 0 }, bb)
	make("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0 }, track)
	bb.Parent = player:WaitForChild("PlayerGui")
	markers[character] = bb
	return bb
end

local frozenLeft: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

local function step()
	local myTeam = teamOf(player)
	local seen: { [Model]: boolean } = {}
	for _, other in Players:GetPlayers() do
		local c = other.Character
		if c then
			local root = c:FindFirstChild("HumanoidRootPart")
			local prompt = if root then root:FindFirstChild("RevivePrompt") else nil
			local downed = c:GetAttribute("Downed") == true
			local untilAt = c:GetAttribute("DownedUntil")
			local left = if typeof(untilAt) == "number" then math.clamp((untilAt - serverNow()) / Config.Revive.BleedOutSeconds, 0, 1) else 0
			-- A Robux revive checkout pauses the bleed-out (DownedPaused): the bar holds where it was.
			if c:GetAttribute("DownedPaused") == true then
				left = frozenLeft[c] or left
			else
				frozenLeft[c] = if downed then left else nil
			end
			if other == player then
				if prompt and prompt:IsA("ProximityPrompt") then
					prompt.Enabled = false
				end
				if downed then
					buildSelf()
					if selfFill then
						selfFill.Size = UDim2.fromScale(left, 1)
					end
				else
					clearSelf()
				end
			else
				local teammate = myTeam ~= nil and teamOf(other) == myTeam
				if prompt and prompt:IsA("ProximityPrompt") then
					prompt.Enabled = teammate
				end
				if downed and teammate then
					local bb = marker(c)
					if bb then
						seen[c] = true
						local fill = bb:FindFirstChild("Track") and bb.Track:FindFirstChild("Fill")
						if fill and fill:IsA("Frame") then
							fill.Size = UDim2.fromScale(left, 1)
						end
					end
				end
			end
		end
	end
	for c, bb in markers do
		if not seen[c] then
			bb:Destroy()
			markers[c] = nil
		end
	end
end

function DownedController.start()
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			step()
		end
	end)
end

return DownedController
