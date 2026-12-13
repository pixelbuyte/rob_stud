--!strict
-- Local rotations relative to the R15 joint frames, shared by live characters and viewport copies.
local Config = require(game:GetService("ReplicatedStorage").CrosswireShared.Config)
local settings = Config.OperatorPoses
local Pose = {}

local function rotation(x: number, y: number, z: number): CFrame
	return CFrame.Angles(math.rad(x), math.rad(y), math.rad(z))
end

local function ease(value: number): number
	local x = math.clamp(value, 0, 1)
	return x * x * (3 - 2 * x)
end

function Pose.sample(name: string, seconds: number): { [string]: CFrame }
	local out: { [string]: CFrame } = {}
	if name == "Idle" then
		local cycle = seconds * 2 * math.pi / settings.IdlePeriod
		local breath = math.sin(cycle)
		out.Waist = rotation(1.7 * breath, 2 * math.sin(cycle * .5), 0)
		out.Neck = rotation(-breath, -3 * math.sin(cycle * .5), 0)
		out.RightShoulder = rotation(0, 0, 2 + breath)
		out.LeftShoulder = rotation(0, 0, -2 - breath)
		return out
	end
	local duration = settings.Seconds[name]
	if not duration or seconds <= 0 or seconds >= duration then
		return out
	end
	local t = seconds / duration
	local lift = ease(t / .22) * ease((1 - t) / .23)
	local bend = ease((t - .06) / .2) * ease((.98 - t) / .22)
	if name == "Wave" then
		local swing = math.sin((t - .25) * math.pi * 8) * bend
		out.Waist = rotation(0, -9 * lift, -4 * lift)
		out.Neck = rotation(2 * lift, 10 * lift, 6 * lift)
		out.RightShoulder = rotation(0, 0, 72 * lift) * rotation(0, -72 * lift, 0)
		out.RightElbow = rotation(90 * bend + 19 * swing, 0, 0)
		out.RightWrist = rotation(9 * swing, 0, 14 * swing)
	elseif name == "Salute" then
		out.Waist = rotation(3 * lift, -6 * lift, 0)
		out.Neck = rotation(5 * lift, 6 * lift, 0)
		out.RightShoulder = rotation(0, 0, 92 * lift) * rotation(0, -56 * lift, 0)
		out.RightElbow = rotation(146 * bend, 0, 0)
		out.RightWrist = rotation(-13 * bend, 0, 11 * bend)
	elseif name == "Victory" then
		local pump = math.sin(ease((t - .25) / .42) * math.pi) * bend
		out.Waist = rotation(8 * lift - 6 * pump, -8 * lift, 3 * pump)
		out.Neck = rotation(7 * bend, 6 * lift, 0)
		for side, sign in { Right = 1, Left = -1 } do
			out[side .. "Shoulder"] = rotation(0, 0, sign * (108 * lift + 22 * pump)) * rotation(8 * lift, -14 * sign * lift, 0)
			out[side .. "Elbow"] = rotation(37 * bend - 22 * pump, 0, 0)
		end
	elseif name == "Encore" then
		-- Alternate the two arms on the beat, with a smaller counter-turn in the chest.
		local beat = math.sin(t * math.pi * 6) * bend
		out.Waist = rotation(4 * lift, 10 * beat, 6 * beat)
		out.Neck = rotation(6 * lift, -8 * beat, -4 * beat)
		for side, sign in { Right = 1, Left = -1 } do
			local raise = (bend + sign * beat) / 2
			out[side .. "Shoulder"] = rotation(18 * lift, 0, sign * (66 * lift + 80 * raise))
			out[side .. "Elbow"] = rotation(83 * bend - 66 * raise, 0, 0)
			out[side .. "Wrist"] = rotation(-12 * raise, 0, sign * 8 * beat)
		end
	elseif name == "Bow" then
		local dip = ease((t - .12) / .29) * ease((.89 - t) / .34)
		out.Waist = rotation(-35 * dip, 4 * bend, 0)
		out.Neck = rotation(-12 * bend, 0, 0)
		out.RightShoulder = rotation(17 * lift, 66 * lift, 8 * lift)
		out.RightElbow = rotation(125 * bend, 0, 0)
		out.LeftShoulder = rotation(-23 * lift, 0, -12 * lift)
		out.LeftElbow = rotation(10 * bend, 0, 0)
	elseif name == "Defeat" then
		out.Waist = rotation(-13 * lift, 0, 1.5 * lift)
		out.Neck = rotation(-24 * bend, 10 * math.sin(t * 5 * math.pi) * bend, 0)
		out.RightShoulder = rotation(17 * lift, 0, 4 * lift)
		out.LeftShoulder = rotation(15 * lift, 0, -4 * lift)
	end
	return out
end

-- Anchored viewport parts need an explicit parent-first solve, including accessory welds.
function Pose.bindPreview(model: Model): ({ [string]: CFrame }) -> ()
	local children: { [BasePart]: { Motor6D } } = {}
	local order: { Motor6D } = {}
	local welds: { Weld } = {}
	for _, node in model:GetDescendants() do
		if node:IsA("Motor6D") and node.Part0 and node.Part1 then
			local parent = node.Part0
			children[parent] = children[parent] or {}
			table.insert(children[parent], node)
		elseif node:IsA("Weld") and node.Name == "AccessoryWeld" then
			table.insert(welds, node)
		end
	end
	local function visit(parent: BasePart)
		local joints = children[parent]
		if not joints then
			return
		end
		children[parent] = nil
		for _, joint in joints do
			table.insert(order, joint)
			if joint.Part1 then
				visit(joint.Part1)
			end
		end
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		visit(root)
	end
	return function(offsets)
		for _, joint in order do
			local base, part = joint.Part0, joint.Part1
			if base and part then
				part.CFrame = base.CFrame * joint.C0 * (offsets[joint.Name] or CFrame.identity) * joint.C1:Inverse()
			end
		end
		for _, weld in welds do
			local handle, body = weld.Part0, weld.Part1
			if handle and body then
				handle.CFrame = body.CFrame * weld.C1 * weld.C0:Inverse()
			end
		end
	end
end

return Pose
