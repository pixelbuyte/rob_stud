--!strict
-- Both shops share a horizontal stage. A Model pivot can inherit its first
-- cylinder's rotation, so position individual discs directly in world space.
local Stage = {}
local feet = { "LeftFoot", "RightFoot", "Left Leg", "Right Leg" }

local function sole(model: Model, fallback: number): number
	local lowest = math.huge
	for _, name in feet do
		local foot = model:FindFirstChild(name)
		if foot and foot:IsA("BasePart") then
			local cf, size = foot.CFrame, foot.Size
			local half = 0.5
				* (
					math.abs(cf.RightVector.Y) * size.X
					+ math.abs(cf.UpVector.Y) * size.Y
					+ math.abs(cf.LookVector.Y) * size.Z
				)
			lowest = math.min(lowest, cf.Position.Y - half)
		end
	end
	return if lowest == math.huge then fallback else lowest
end

function Stage.stand(parent: Instance, model: Model)
	local old = parent:FindFirstChild("Podium")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Podium"
	folder.Parent = parent
	local box, extent = model:GetBoundingBox()
	local y = sole(model, box.Position.Y - extent.Y / 2)
	local root = model:GetPivot().Position
	local diameter = math.clamp(extent.Y * 0.78, 3.5, 5.2)
	local function disc(name: string, width: number, thickness: number, depth: number, color: Color3, lit: boolean)
		local part = Instance.new("Part")
		part.Name = name
		part.Anchored = true
		part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(thickness, width, width)
		-- Cylinder axis is local X. Rotate it to world Y, with top flush against the soles.
		part.CFrame = CFrame.new(root.X, y - depth - thickness / 2, root.Z) * CFrame.Angles(0, 0, math.pi / 2)
		part.Material = if lit then Enum.Material.Neon else Enum.Material.SmoothPlastic
		part.Color = color
		part.Parent = folder
	end
	disc("Deck", diameter * 0.92, 0.065, 0, Color3.fromRGB(41, 56, 84), false)
	disc("Rim", diameter * 0.965, 0.052, 0.065, Color3.fromRGB(63, 224, 246), true)
	disc("Base", diameter, 0.105, 0.117, Color3.fromRGB(13, 25, 47), false)
end
return Stage
