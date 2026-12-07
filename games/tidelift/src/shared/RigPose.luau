--!strict
-- RigPose: turns a logical hook point into CFrames for the moving crane parts and a carried pod.
-- Used by the server (snap at plan boundaries) and clients (every frame) so both draw the same rig.

local GameConfig = require(script.Parent.GameConfig)
local MapSpec = require(script.Parent.MapSpec)

export type RigCFrames = {
	bridge: CFrame,
	trolley: CFrame,
	hook: CFrame,
	cable: CFrame,
	cableLength: number,
}

local rig = MapSpec.CraneRig

local RigPose = {}

-- `hookPoint` is the bottom centre of the hook (the logical point a pod's top attaches to).
function RigPose.compute(hookPoint: Vector3): RigCFrames
	local spanMin, spanMax = rig.bridgeSpanZ[1], rig.bridgeSpanZ[2]
	local bridgeY = rig.railY - rig.bridgeSize.Y / 2
	local bridge = CFrame.new(hookPoint.X, bridgeY, (spanMin + spanMax) / 2)

	local trolleyY = bridgeY - rig.bridgeSize.Y / 2 - rig.trolleySize.Y / 2
	local trolley = CFrame.new(hookPoint.X, trolleyY, hookPoint.Z)

	local hookCenterY = hookPoint.Y + rig.hookSize.Y / 2
	local hook = CFrame.new(hookPoint.X, hookCenterY, hookPoint.Z)

	local cableTop = trolleyY - rig.trolleySize.Y / 2
	local cableBottom = hookPoint.Y + rig.hookSize.Y
	local cableLength = math.max(cableTop - cableBottom, 0.1)
	local cable = CFrame.new(hookPoint.X, cableBottom + cableLength / 2, hookPoint.Z)

	return {
		bridge = bridge,
		trolley = trolley,
		hook = hook,
		cable = cable,
		cableLength = cableLength,
	}
end

-- Pivot (bottom centre, no rotation) of a pod hanging from the hook.
function RigPose.carriedPodPivot(hookPoint: Vector3): CFrame
	return CFrame.new(hookPoint.X, hookPoint.Y - GameConfig.PodHeight, hookPoint.Z)
end

-- Pivot of a pod resting on a socket (socket is the floor point under the pod's base centre).
function RigPose.restingPodPivot(socket: Vector3): CFrame
	return CFrame.new(socket)
end

return RigPose
