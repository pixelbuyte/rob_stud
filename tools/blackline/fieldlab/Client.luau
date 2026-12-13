--!strict
local Shared = game.ReplicatedStorage.CrosswireShared
local P = game.Players.LocalPlayer
local C = require(Shared.Config)
local remote = require(Shared.Net).event("FieldLab")
local lab = workspace:WaitForChild("FieldLab")
local bots = lab:WaitForChild("Simulations")
local input = game:GetService("UserInputService")
local run = game:GetService("RunService")
local cam = workspace.CurrentCamera :: Camera
local Client = {}
local ui = Instance.new("ScreenGui")
ui.Name = "BlacklineFieldLab"
ui.ResetOnSpawn = false
local cyan, orange, white = C.Ice, C.Orange, Color3.fromRGB(241, 247, 249)
local mode, index, zoom = 1, 2, 1
local thermal, auto = false, false
local path = Instance.new("Folder")
path.Name = "Projection"
path.Parent = lab
local function label(name: string, s: string, pos: UDim2, size: UDim2, color: Color3): TextLabel
	local b = Instance.new("TextLabel")
	b.Name = name
	b.Text = s
	b.Size = size
	b.Position = pos
	b.BackgroundColor3 = C.Dark
	b.BackgroundTransparency = 0.12
	b.TextColor3 = color
	b.Font = Enum.Font.GothamBold
	b.TextScaled = true
	b.BorderSizePixel = 0
	b.Parent = ui
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 15
	constraint.Parent = b
	return b
end
local title = label(
	"Title",
	"BLACKLINE   //   B-01     FIELD LAB",
	UDim2.fromScale(0.024, 0.025),
	UDim2.fromScale(0.35, 0.055),
	orange
)
local status = label("Status", "", UDim2.fromScale(0.57, 0.025), UDim2.fromScale(0.405, 0.055), cyan)
local info = label("Focus", "", UDim2.fromScale(0.67, 0.35), UDim2.fromScale(0.29, 0.12), white)
local notice = label("Notice", "", UDim2.fromScale(0.23, 0.76), UDim2.fromScale(0.54, 0.045), white)
local sight = label("Sight", "+", UDim2.fromScale(0.48, 0.48), UDim2.fromScale(0.04, 0.04), cyan)
sight.BackgroundTransparency = 1
local brackets = {}
for _, sx in { 0, 1 } do
	for _, sy in { 0, 1 } do
		for j = 1, 2 do
			local line = Instance.new("Frame")
			line.AnchorPoint = Vector2.new(sx, sy)
			line.Position = UDim2.fromScale(0.045 + 0.91 * sx, 0.12 + 0.61 * sy)
			line.Size = if j == 1 then UDim2.fromScale(0.09, 0.006) else UDim2.fromScale(0.003, 0.112)
			line.BackgroundColor3 = cyan
			line.BorderSizePixel = 0
			line.Parent = ui
			table.insert(brackets, line)
		end
	end
end
local function bar(parent: Instance, a: Vector3, b: Vector3, w: number, color: Color3)
	local p = Instance.new("Part")
	p.Name = "Trace"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = Vector3.new(w, w, (a - b).Magnitude)
	p.CFrame = CFrame.lookAt((a + b) / 2, b)
	p.Color = color
	p.Material = Enum.Material.Neon
	p.Parent = parent
	return p
end
local function project()
	path:ClearAllChildren()
	local a, b = C.line(mode, index)
	for i = 0, 17 do
		bar(path, a:Lerp(b, i / 18), a:Lerp(b, (i + 0.68) / 18), 0.1, C.Red)
	end
end
local marker = Instance.new("Frame")
marker.Name = "TargetFrame"
marker.BackgroundTransparency = 1
marker.AnchorPoint = Vector2.new(0.5, 0.5)
marker.Size = UDim2.fromOffset(75, 95)
marker.Visible = false
marker.Parent = ui
for _, x in { 0, 1 } do
	for _, y in { 0, 1 } do
		for side = 1, 2 do
			local tick = Instance.new("Frame")
			tick.Position = UDim2.fromScale(x, y)
			tick.AnchorPoint = Vector2.new(x, y)
			tick.Size = if side == 1 then UDim2.fromOffset(16, 3) else UDim2.fromOffset(3, 16)
			tick.BackgroundColor3 = orange
			tick.BorderSizePixel = 0
			tick.Parent = marker
		end
	end
end
local marks: { [Model]: Highlight } = {}
local buttons: { [string]: TextButton } = {}
local nearest: string? = nil
local function fieldOfView()
	cam.FieldOfView = math.deg(2 * math.atan(math.tan(math.rad(C.Fov / 2)) / C.Zoom[zoom]))
end
local function operate(key: string)
	local scan = P:GetAttribute("Scan")
	if key == "E" then
		remote:FireServer("Equip")
	elseif key == "Q" then
		remote:FireServer("Scan")
	elseif key == "T" and scan then
		thermal = not thermal
	elseif key == "R" and scan then
		auto = not auto
	elseif key == "L" and scan then
		auto = false
		remote:FireServer("Lock", if P:GetAttribute("FocusId") then nil else nearest)
	elseif key == "Z" and scan then
		zoom = zoom % #C.Zoom + 1
		fieldOfView()
	elseif key == "F" or key == "G" then
		local id = P:GetAttribute("FocusId")
		if id and scan then
			remote:FireServer(if key == "F" then "Freeze" else "Detonate", id)
		end
	elseif key == "V" then
		mode = mode % 3 + 1
		index = if mode == 3 then 1 else math.ceil(C.maxIndex(mode) / 2)
		project()
	elseif key == "B" then
		index = index % C.maxIndex(mode) + 1
		project()
	elseif key == "X" then
		remote:FireServer("Cut", mode, index)
	elseif key == "N" then
		remote:FireServer("Reset")
	elseif key == "C" then
		P.CameraMode = if P.CameraMode == Enum.CameraMode.Classic
			then Enum.CameraMode.LockFirstPerson
			else Enum.CameraMode.Classic
	end
end
function Client.init()
	ui.Parent = P:WaitForChild("PlayerGui")
	local keys = {
		{ "E", "EQUIP" },
		{ "Q", "SCAN" },
		{ "T", "THERMAL" },
		{ "L", "LOCK" },
		{ "R", "TRACK" },
		{ "Z", "ZOOM" },
		{ "V", "ANGLE" },
		{ "B", "LINE" },
		{ "X", "SLASH" },
		{ "N", "RESET" },
		{ "F", "FREEZE" },
		{ "G", "DETONATE" },
	}
	for i, pair in keys do
		local k = pair[1]
		local button = Instance.new("TextButton")
		button.Name = k
		button.Text = k .. "   " .. pair[2]
		button.Size = UDim2.fromScale(0.145, 0.068)
		button.Position = UDim2.fromScale(0.05 + ((i - 1) % 6) * 0.151, 0.823 + math.floor((i - 1) / 6) * 0.078)
		button.BackgroundColor3 = C.Dark
		button.TextColor3 = white
		button.TextScaled = true
		button.Font = Enum.Font.GothamBold
		button.BorderSizePixel = 0
		local size = Instance.new("UITextSizeConstraint")
		size.MaxTextSize = 14
		size.Parent = button
		button.Parent = ui
		buttons[k] = button
		button.Activated:Connect(function()
			operate(k)
		end)
	end
	for _, m in bots:GetChildren() do
		if m:IsA("Model") then
			local h = Instance.new("Highlight")
			h.DepthMode = Enum.HighlightDepthMode.Occluded
			h.Adornee = m
			h.Enabled = false
			h.Parent = m
			marks[m] = h
		end
	end
	project()
end
function Client.start()
	task.spawn(function()
		local ok, msg = pcall(require(Shared.Art).start, lab)
		if not ok then
			warn(msg)
		end
	end)
	input.InputBegan:Connect(function(i, used)
		if used or input:GetFocusedTextBox() then
			return
		end
		if i.UserInputType == Enum.UserInputType.MouseButton2 and P:GetAttribute("Scan") then
			remote:FireServer("Lock", nearest)
		else
			operate(i.KeyCode.Name)
		end
	end)
	input.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton2 and not auto and P:GetAttribute("FocusId") then
			remote:FireServer("Lock", nil)
		end
	end)
	input.InputChanged:Connect(function(i, used)
		if not used and i.UserInputType == Enum.UserInputType.MouseWheel and P:GetAttribute("Scan") then
			zoom = math.clamp(zoom + math.sign(i.Position.Z), 1, #C.Zoom)
			fieldOfView()
		end
	end)
	remote.OnClientEvent:Connect(function(action, a, b)
		if action == "Cut" then
			local left, right = C.line(a, b)
			local p = bar(lab, left, right, 0.33, orange)
			game.Debris:AddItem(p, 0.33)
			do
				local emitter = Instance.new("ParticleEmitter")
				emitter.Texture = "rbxasset://textures/particles/smoke_main.dds"
				emitter.Rate = 0
				emitter.Speed = NumberRange.new(4, 9)
				emitter.Lifetime = NumberRange.new(0.35, 0.8)
				emitter.Parent = p
				emitter:Emit(25)
			end
		else
			local point =
				bar(lab, a - Vector3.yAxis * 3, a + Vector3.yAxis * 3, 2, if action == "Freeze" then cyan else orange)
			point.Transparency = 0.52
			game.Debris:AddItem(point, 0.35)
		end
	end)
	local update, trackAt = 0, 0
	run.RenderStepped:Connect(function(dt)
		update += dt
		if update < 0.05 then
			return
		end
		update = 0
		local t = workspace:GetServerTimeNow()
		local char = P.Character
		local head = char and char:FindFirstChild("Head")
		local visor = char and char:FindFirstChild("ReconGoggles")
		if head and head:IsA("BasePart") and visor then
			for _, part in visor:GetChildren() do
				if part:IsA("BasePart") then
					part.LocalTransparencyModifier = head.LocalTransparencyModifier
				end
			end
		end
		local equipped = P:GetAttribute("Visor") == true
		local scan = P:GetAttribute("Scan") == true
		local lock = P:GetAttribute("FocusId")
		if not scan then
			thermal = false
			auto = false
			if zoom ~= 1 then
				zoom = 1
				fieldOfView()
			end
		end
		local best = math.huge
		nearest = nil
		local center = cam.ViewportSize / 2
		for m, h in marks do
			local pos, on = cam:WorldToViewportPoint(m:GetPivot().Position)
			local ally = m:GetAttribute("TeamSafe")
			local visible = scan and on and not m:GetAttribute("Offline") and pos.Z < C.ScanRange
			h.Enabled = visible
			h.FillTransparency = if thermal then 0.19 else 0.78
			h.FillColor = if ally or m:GetAttribute("FrozenUntil") > t then cyan elseif thermal then orange else C.Red
			h.OutlineColor = if lock == m.Name then white else h.FillColor
			local d = (Vector2.new(pos.X, pos.Y) - center).Magnitude
			if visible and not ally and d < best then
				nearest = m.Name
				best = d
			end
		end
		if auto and not lock and nearest and t > trackAt then
			remote:FireServer("Lock", nearest)
			trackAt = t + 0.5
		end
		for _, line in brackets do
			line.Visible = scan
			line.BackgroundColor3 = if thermal then orange else cyan
		end
		sight.Visible = scan
		status.Text = if scan
			then string.format("%s   /   %dx   /   TEAM SAFE", if thermal then "THERMAL" else "SCAN", C.Zoom[zoom])
			elseif equipped then "VISOR ON   /   Q   SCAN"
			else "STANDBY   /   E   EQUIP GOGGLES"
		marker.Visible = false
		local target = if lock then bots:FindFirstChild(lock) else nil
		info.Visible = target ~= nil
		if target and target:IsA("Model") then
			local point, visible = cam:WorldToScreenPoint(target:GetPivot().Position)
			marker.Visible = visible
			marker.Position = UDim2.fromOffset(point.X, point.Y)
			local height = math.clamp(
				cam.ViewportSize.Y * 3.5 / (math.max(point.Z, 1) * math.tan(math.rad(cam.FieldOfView) / 2)),
				45,
				cam.ViewportSize.Y * 0.68
			)
			marker.Size = UDim2.fromOffset(height * 0.76, height)
			local dist = (target:GetPivot().Position - cam.CFrame.Position).Magnitude
			info.Text = string.format(
				"LOCKED    %s    /    %.0f STUDS\n%s",
				lock,
				dist,
				if target:GetAttribute("FrozenUntil") > t then "FROZEN" else "TRAINING BOT"
			)
		end
		local cool = math.max(0, (P:GetAttribute("ReadyAt") or 0) - t)
		notice.Text = string.format(
			"%s    /    LINE %d    /    %d OF 24 PANELS",
			string.upper(C.Paths[mode]),
			index,
			#lab.Panels:GetChildren()
		)
		buttons.E.Text = if equipped then "E   REMOVE" else "E   EQUIP"
		buttons.L.Text = if lock then "L   CLEAR" else "L   LOCK"
		for k, b in buttons do
			local enabled = (k == "E" and equipped)
				or (k == "Q" and scan)
				or (k == "T" and thermal)
				or (k == "L" and lock ~= nil)
				or (k == "R" and auto)
				or (k == "Z" and zoom > 1)
			b.BackgroundColor3 = if k == "X" then orange elseif enabled then cyan else C.Dark
			b.TextColor3 = if enabled or k == "X"
				then C.Dark
				elseif (k == "F" or k == "G") and (not lock or cool > 0) then Color3.fromRGB(139, 152, 167)
				else white
		end
		buttons.G.Text = if cool > 0 then string.format("G   %.1fs", cool) else "G   DETONATE"
		buttons.F.Text = if cool > 0 then string.format("F   %.1fs", cool) else "F   FREEZE"
	end)
end
return Client
