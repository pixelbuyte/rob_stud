--!strict
-- Build try-ons from a copy of the player's description. Rapid changes collapse to the latest request.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Input = game:GetService("UserInputService")
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local DesignOutfit = require(Shared.DesignOutfit)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local AvatarPreview = {}
local player = Players.LocalPlayer
local ZOOM = { 1, 0.74, 0.51 }
local START = math.rad(-18)

export type View = {
	root: Frame,
	setActive: (self: View, active: boolean) -> (),
	show: (self: View, items: { DesignOutfit.Item }) -> (),
	clear: (self: View) -> (),
	rotate: (self: View) -> boolean,
	zoomStep: (self: View) -> (),
	reset: (self: View) -> (),
}

local function createAvatar(items: { DesignOutfit.Item }): Model
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local desc = if humanoid then humanoid:GetAppliedDescription() else Players:GetHumanoidDescriptionFromUserIdAsync(player.UserId)
	local success, result = pcall(function()
		DesignOutfit.apply(desc, items)
		return Players:CreateHumanoidModelFromDescriptionAsync(desc, Enum.HumanoidRigType.R15)
	end)
	desc:Destroy()
	if not success then
		error(tostring(result))
	end
	return result
end

function AvatarPreview.new(parent: Instance, size: UDim2, position: UDim2): View
	local root = Kit.panel(parent, size, position, nil, { name = "AvatarPreview", style = "fill", color = Kit.Colors.Graphite })
	local viewport: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "TryOn", Size = UDim2.new(1, 0, 1, -54), BackgroundTransparency = 1, Active = true,
		Ambient = Color3.fromRGB(174, 170, 190), LightColor = Color3.fromRGB(255, 244, 228),
		LightDirection = Vector3.new(-.35, -.65, .8), ZIndex = 2,
	}, root)
	local world: WorldModel = Kit.new("WorldModel", {}, viewport)
	local camera: Camera = Kit.new("Camera", { FieldOfView = 32 }, viewport)
	viewport.CurrentCamera = camera
	local status = Kit.text(root, "", UDim2.new(1, -32, 0, 38), UDim2.fromScale(.5, .64), Vector2.new(.5, .5), {
		name = "PreviewStatus", textSize = 13, wrap = true, zIndex = 3,
	})
	local spin = false
	local yaw = START
	local zoom = 1
	local target = Vector3.zero
	local distance = 10
	local held: InputObject? = nil
	local lastX = 0
	local connections: { RBXScriptConnection } = {}
	local version = 0
	local loading = false
	local queued: { DesignOutfit.Item }? = nil

	local function draw()
		local offset = Vector3.new(math.sin(yaw), .04, -math.cos(yaw)) * distance * ZOOM[zoom]
		camera.CFrame = CFrame.lookAt(target + offset, target)
	end

	local function display(model: Model)
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored = true
				part.CanCollide = false
			elseif part:IsA("LuaSourceContainer") or part:IsA("Sound") then
				part:Destroy()
			end
		end
		model:PivotTo(CFrame.identity)
		local box, bounds = model:GetBoundingBox()
		world:ClearAllChildren()
		model.Parent = world
		local radius = math.max(bounds.X * .63, 1.8)
		local floor = box.Position.Y - bounds.Y / 2
		for index, color in { Kit.Colors.Cyan, Kit.Colors.GraphiteRaised } do
			Kit.new("Part", {
				Name = "Podium", Shape = Enum.PartType.Cylinder, Anchored = true, CanCollide = false,
				Size = Vector3.new(.09, radius * 2, radius * 2), Color = color,
				CFrame = CFrame.new(box.Position.X, floor - .045 - (2 - index) * .09, box.Position.Z)
					* CFrame.Angles(0, 0, math.pi / 2),
			}, world)
		end
		target = box.Position
		local pixels = viewport.AbsoluteSize
		local aspect = math.max(pixels.X, 1) / math.max(pixels.Y, 1)
		distance = math.max(bounds.Y, bounds.X / aspect) * .62 / math.tan(math.rad(camera.FieldOfView / 2))
		status.Text = ""
		draw()
	end

	local function pump()
		if loading then
			return
		end
		loading = true
		while queued do
			local items, ticket = queued, version
			queued = nil
			local ok, model = pcall(createAvatar, items)
			if ticket ~= version then
				if ok then
					model:Destroy()
				end
			elseif ok then
				display(model)
			else
				world:ClearAllChildren()
				status.Text = "PREVIEW UNAVAILABLE · TRY AGAIN"
			end
		end
		loading = false
	end

	local function stop()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		held = nil
	end

	return {
		root = root,
		show = function(_, items)
			version += 1
			queued = table.clone(items)
			status.Text = "LOADING PREVIEW…"
			task.defer(pump)
		end,
		clear = function()
			version += 1
			queued = nil
			world:ClearAllChildren()
			status.Text = ""
		end,
		rotate = function()
			spin = not spin
			return spin
		end,
		zoomStep = function()
			zoom = zoom % #ZOOM + 1
			draw()
		end,
		reset = function()
			spin, zoom, yaw = false, 1, START
			draw()
		end,
		setActive = function(_, active)
			stop()
			if not active then
				return
			end
			table.insert(connections, viewport.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					held, lastX = input, input.Position.X
				end
			end))
			table.insert(connections, Input.InputChanged:Connect(function(input)
				local drag = held
				if drag and (drag == input or (drag.UserInputType == Enum.UserInputType.MouseButton1
					and input.UserInputType == Enum.UserInputType.MouseMovement)) then
					yaw -= (input.Position.X - lastX) * .012
					lastX = input.Position.X
					draw()
				end
			end))
			table.insert(connections, Input.InputEnded:Connect(function(input)
				if held == input then
					held = nil
				end
			end))
			table.insert(connections, RunService.RenderStepped:Connect(function(dt)
				if spin and not held then
					yaw += dt * .65
					draw()
				end
			end))
		end,
	}
end

return AvatarPreview
