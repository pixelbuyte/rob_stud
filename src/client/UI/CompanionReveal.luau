--!strict
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local Styles = require(Shared.CompanionStyles)
local Rules = require(Shared.PortWildlife)
local Progression = require(Shared.Progression)
local Chest = require(script.Parent.CompanionChest)
local Audio = require(script.Parent.BondAudio)
local Realms = require(script.Parent.RealmArt)
local Stage = require(script.Parent.SkyStage)
local Badge = require(script.Parent.RankBadge)
local Run = game:GetService("RunService")
local localPlayer = game:GetService("Players").LocalPlayer
local Kit = require(script.Parent.Kit)
local Reveal = {}
local rgb = Color3.fromRGB
local white = rgb(249, 252, 255)
local cyan = rgb(92, 232, 255)
local ink = rgb(5, 13, 34)
local active: ScreenGui? = nil
local started = false
local nextScene: { [string]: number } = {}
local pending: { () -> () } = {}
-- Keep the match camera live. Purchases are already confirmed by the server.
local notices: { {owner:string, id:string, mine:boolean} } = {}
local showing = false
local function notify(owner: Player, id: string)
	table.insert(notices, {owner=owner.Name, id=id, mine=owner==localPlayer})
	if showing then return end
	showing = true
	task.spawn(function()
		while #notices>0 and localPlayer:GetAttribute("FlowState")=="InMatch" do
			local note = assert(table.remove(notices,1))
			local item = Progression.shopItem("pet_"..note.id)
			if not item then continue end
			local gui = Kit.screen("VaultNotice", 90)
			local card: Frame = Kit.new("Frame", {
				Name="Reward", AnchorPoint=Vector2.new(1,0), Position=UDim2.new(1,-10,.21,0),
				Size=UDim2.fromOffset(270,72), BackgroundColor3=ink, BackgroundTransparency=.08,
				BorderSizePixel=0, ClipsDescendants=true,
			},gui)
			local scale = Instance.new("UIScale",card)
			local function fit()
				scale.Scale = math.clamp(gui.AbsoluteSize.X/660,.61,1)
			end
			fit()
			gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
			Kit.new("UICorner",{CornerRadius=UDim.new(0,10)},card)
			Kit.new("UIStroke",{Color=cyan,Transparency=.45},card)
			local reduced = localPlayer:GetAttribute("Setting_reduceMotion")==true
			local icon: Frame = Kit.new("Frame",{
				Name="Vault",BackgroundTransparency=1,ClipsDescendants=true,Size=UDim2.fromOffset(72,72)
			},card)
			local badge = Badge.draw(icon,item.rarity,16,16,40)
			local animate = Chest.mount(icon,reduced,true)
			local function caption(y:number,size:number,color:Color3,value:string)
				Kit.new("TextLabel", {
					Position=UDim2.fromOffset(75,y), Size=UDim2.fromOffset(184,size+4),
					Font=Enum.Font.GothamBold, TextSize=size, TextColor3=color, Text=value,
					TextTruncate=Enum.TextTruncate.AtEnd, TextXAlignment=Enum.TextXAlignment.Left,
					BackgroundTransparency=1,
				},card)
			end
			caption(6,11,cyan,if note.mine then "COMPANION UNLOCKED" else "@"..note.owner.." UNLOCKED")
			caption(22,20,white,string.upper(item.displayName))
			caption(48,11,rgb(218,181,255),string.upper(item.rarity)..(if note.mine then "   /   REVEAL IN HQ" else ""))
			local t=0
			repeat
				if animate then animate(t) end
				if badge then badge.Visible=not animate or (not reduced and t>=1.16) end
				t+=Run.RenderStepped:Wait()
			until t>=2.9 or not gui.Parent or localPlayer:GetAttribute("FlowState")~="InMatch"
			gui:Destroy()
		end
		table.clear(notices)
		showing=false
	end)
end
local function drain()
	if active or localPlayer:GetAttribute("FlowState")=="InMatch" then return end
	local play=table.remove(pending,1)
	if play then play() end
end
local function render(owner: Player, id: string, look: string, scene: string, reason: string)
	local item = Progression.shopItem("pet_" .. id)
	if not item then
		return
	end
	if active then
		active:Destroy()
	end
	local gui = Kit.screen("Skyfall", 110)
	active = gui
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local reduced = localPlayer:GetAttribute("Setting_reduceMotion") == true
	local sky: TextButton = Kit.new(
		"TextButton",
		{ Name = "Sky", Text = "", AutoButtonColor = false, BackgroundColor3 = white, Size = UDim2.fromScale(1, 1), BorderSizePixel = 0 },
		gui
	)
	Kit.new(
		"UIGradient",
		{
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, rgb(7, 20, 60)),
				ColorSequenceKeypoint.new(0.28, rgb(30, 93, 182)),
				ColorSequenceKeypoint.new(0.59, rgb(123, 216, 255)),
				ColorSequenceKeypoint.new(1, rgb(37, 72, 136)),
			}),
		},
		sky
	)
	local landscape=Realms.mount(sky,id)
	local highSky:ImageLabel?=nil
	if scene=="Relay" and not reduced then
		highSky=Realms.mount(sky,"Aerie")
		if highSky then highSky.ImageTransparency=1 end
	end
	local vp: ViewportFrame = Kit.new(
		"ViewportFrame",
		{
			Name = "Film",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Ambient = rgb(153, 172, 210),
			LightColor = rgb(255, 224, 195),
			LightDirection = Vector3.new(0.65, -1, -0.7),
		},
		sky
	)
	vp:SetAttribute("Illustrated",landscape~=nil)
	local function layer(name: string, pos: UDim2, size: UDim2, anchor: Vector2): Frame
		return Kit.new(
			"Frame",
			{ Name = name, AnchorPoint = anchor, Position = pos, Size = size, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 3 },
			sky
		)
	end
	local foot = layer("Ribbon", UDim2.fromScale(0, 1), UDim2.fromScale(1, 0.33), Vector2.yAxis)
	foot.BackgroundTransparency = 0
	foot.BackgroundColor3 = ink
	Kit.new("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(1, 0.02) }, foot)
	local head = layer("Rank", UDim2.fromScale(0.5, 0.055), UDim2.fromOffset(500, 84), Vector2.new(0.5, 0))
	local data = layer("Identity", UDim2.fromScale(0.5, 0.967), UDim2.fromOffset(760, 114), Vector2.new(0.5, 1))
	local scale = Instance.new("UIScale", head)
	local scale2 = Instance.new("UIScale", data)
	local function fit()
		local x = math.min(sky.AbsoluteSize.X / 820, sky.AbsoluteSize.Y / 540, 1.5)
		scale.Scale = x
		scale2.Scale = x
	end
	fit()
	sky:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	local function text(parent: Frame, name: string, value: string, y: number, h: number, col: Color3)
		local l: TextLabel = Kit.new(
			"TextLabel",
			{
				Name = name,
				Text = value,
				Position = UDim2.fromOffset(0, y),
				Size = UDim2.new(1, 0, 0, h + 4),
				TextSize = h,
				Font = Enum.Font.GothamBlack,
				TextColor3 = col,
				BackgroundTransparency = 1,
				TextStrokeColor3 = ink,
				TextStrokeTransparency = 0.7,
				ZIndex = 4,
			},
			parent
		)
		return l
	end
	local badge = Badge.draw(head, item.rarity, 221, 0, 58)
	local ring =
		text(head, "Tier", "C O M P A N I O N     /     " .. string.upper(item.rarity), 59, 14, rgb(237, 205, 255))
	local who = text(data, "Owner", "@" .. owner.Name .. "     /     " .. reason, 2, 15, cyan)
	local name = text(data, "Companion", string.upper(item.displayName), 23, 47, white)
	local lv = Rules.level(owner:GetAttribute("PetXP_" .. id) or 0)
	local stats = string.format(
		"BOND  %02d     /     %d HP     /     %d LIVES     /     %s",
		lv,
		Rules.Health[id],
		Rules.Lives,
		string.upper(Styles.summary(look) or item.description)
	)
	local details = text(data, "Skills", stats, 86, 14, white)
	details.TextScaled=true
	Kit.new("UITextSizeConstraint",{MaxTextSize=14,MinTextSize=9},details)
	local skip: TextButton = Kit.new(
		"TextButton",
		{
			Name = "Skip",
			Text = "SKIP   ›",
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = white,
			BackgroundColor3 = ink,
			BackgroundTransparency = 0.25,
			Size = UDim2.fromOffset(88, 34),
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -22, 0, 22),
			BorderSizePixel = 0,
			ZIndex = 8,
		},
		sky
	)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 7) }, skip)
	local line = layer("Progress", UDim2.fromScale(0, 1), UDim2.fromOffset(0, 4), Vector2.yAxis)
	line.BackgroundTransparency = 0
	line.BackgroundColor3 = cyan
	local frame: RBXScriptConnection? = nil
	local cleanup: (() -> ())? = nil
	local function close()
		if active == gui then
			gui:Destroy()
		end
	end
	gui.Destroying:Connect(function()
		if frame then
			frame:Disconnect()
		end
		if cleanup then
			cleanup()
		end
		if active == gui then
			active = nil
		end
		if #pending > 0 then task.defer(drain) end
	end)
	skip.Activated:Connect(close)
	local arena = string.lower(tostring(State.get("ArenaId")))
	local ok, draw, dispose = pcall(Stage.build, vp, id, look, scene, string.find(arena, "ember", 1, true) ~= nil)
	if not ok then
		warn("Skyfall set", draw)
		close()
		return
	end
	if active ~= gui then
		dispose()
		return
	end
	cleanup = dispose
	local openChest = if reason=="UNLOCKED" or reason=="PREVIEW" then Chest.mount(sky,reduced) else nil
	local score=Audio.track(gui,scene,reduced)
	local t = 0
	local len = if reduced then 3 else Styles.duration
	local function advance(dt: number)
		t += math.min(dt, 0.15)
		if t >= len or (reason ~= "PREVIEW" and localPlayer:GetAttribute("FlowState") == "InMatch") then
			close()
			return
		end
		score(t)
		if highSky then
			local amount=math.clamp(math.min((t-5.13)/.33,(7.32-t)/.44),0,1)
			highSky.ImageTransparency=1-amount
		end
		local u = if reduced then 9 else t
		local action = u > 2.3 and u < 7.5
		gui:SetAttribute("Scene", scene)
		head.Visible = not action
		name.Text = if action
			then Styles.captions[scene]
			else string.upper(item.displayName) .. (if Styles.names[look]
				then "   /   " .. string.upper(Styles.names[look])
				else "")
		name.TextSize = if action then 26 else 45
		name.Position = UDim2.fromOffset(0, if action then 56 else 23)
		details.Visible = not action
		who.Visible = not action
		local entry = math.clamp((u - 0.25) * 1.75, 0, 1)
		if badge then
			badge.Rotation = if reduced then 0 else -35 * (1 - entry)
		end
		ring.TextTransparency = 1 - entry
		data.Position = UDim2.fromScale(0.5, 0.967 + 0.18 * (1 - entry) ^ 2)
		if openChest then openChest(t) end
		line.Size = UDim2.new(if reduced then 1 else t / len, 0, 0, 4)
		if not reduced or t == 0 then
			draw(u)
		end
	end
	local function safe(dt: number)
		local success, err = pcall(advance, dt)
		if not success then
			warn("Skyfall scene", scene, err)
			close()
		end
	end
	safe(0)
	if active == gui then
		frame = Run.RenderStepped:Connect(safe)
	end
end
function Reveal.preview(species: string, look: string?, which: string?)
	local scenes = Styles.scenes[species]
	if not scenes then
		return
	end
	local i = (nextScene[species] or 0) % #scenes + 1
	nextScene[species] = i
	render(
		localPlayer,
		species,
		Styles.resolve(species, look),
		if which and table.find(scenes, which) then which else scenes[i],
		"PREVIEW"
	)
end
function Reveal.start()
	if started then
		return
	end
	started = true
	local last = -math.huge
	localPlayer:GetAttributeChangedSignal("FlowState"):Connect(function()
		if localPlayer:GetAttribute("FlowState")=="HQ" then task.defer(drain) end
	end)
	Net.event("CompanionReveal").OnClientEvent
		:Connect(function(owner: Player, id: string, look: string, scene: string, purchased: boolean)
			if not owner or not Styles.allowed(id, look) then
				return
			end
			local mine = owner == localPlayer
			if not mine and (active or os.clock() - last < Styles.revealInterval) then
				return
			end
			local function play()
				if not owner.Parent then
					return
				end
				last = os.clock()
				render(owner, id, look, scene, if purchased then "UNLOCKED" else "EQUIPPED")
			end
			if localPlayer:GetAttribute("FlowState")=="InMatch" then
				last=os.clock()
				if purchased then
					notify(owner,id)
					if mine then table.insert(pending,play) end
				else
					Kit.toast("@" .. owner.Name .. " equipped " .. id)
				end
				return
			end
			if mine and active then
				table.insert(pending, play)
			else
				play()
			end
		end)
end
return Reveal
