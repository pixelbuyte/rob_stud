--!strict
-- Kit data access shared by server and client: the generated modules in ./Kit (from rig.json), the imported meshes
-- (ReplicatedStorage.EnvKitMeshes.<kitId>.<PartName>), and the durability -> state rule.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EnvConfig = require(script.Parent.EnvConfig)

export type Box = { cf: CFrame, size: Vector3, attach: string, collide: boolean?, query: boolean?, material: string? }
export type KitPart = {
	role: string, -- "state" | "static" | "debris" | "leaf" | ...
	pivot: Vector3,
	centre: Vector3, -- bounding-box centre in model space (Roblox re-centres imported meshes on this)
	size: Vector3,
	tris: number,
	showIn: { number }, -- 1-based state indices this part is visible in (empty = always for static parts)
	attach: string?, -- "Root" (default) or "Leaf" (moves with the door hinge)
	transparency: number?,
	glowColor: Color3?,
}
export type KitState = {
	name: string,
	label: string,
	parts: { string },
	durability: number, -- damage this state absorbs before the next one
	traversable: boolean,
	effect: string,
	debris: { string },
	collision: { Box },
}
export type KitDebris = { name: string, offset: Vector3, size: Vector3, mass: number, lifetime: number }
export type Kit = {
	id: string,
	displayName: string,
	kind: string,
	materialCategory: string,
	exposed: string?, -- what shows through a broken face: "rebar", "lath" (EnvConfig.Exposed)
	origin: string,
	maxDurability: number,
	fullDestructionAllowed: boolean,
	resetState: number,
	parts: { [string]: KitPart },
	states: { KitState },
	staticCollision: { Box },
	debris: { KitDebris },
	sockets: { [string]: Vector3 },
	hinge: { pivot: Vector3, axis: Vector3, openAngle: number, openToward: Vector3, openSeconds: number,
		closeSeconds: number }?,
	toggle: { part: string, pivot: Vector3, axis: Vector3, onAngle: number, offAngle: number }?,
	light: { position: Vector3, color: Color3?, range: number, brightness: number }?,
	slots: { { module: string, position: Vector3, rotationY: number, id: string?, group: string?, stack: number? } }?,
	fixtures: { { name: string, kind: string, position: Vector3, rotationY: number } }?,
	physics: { density: number, friction: number, elasticity: number, maxSpeed: number }?,
	protected: { Box }?,
	-- industrial hazards (HazardService)
	explosion: { radius: number, damage: number, falloff: string, position: Vector3, triggerState: number,
		chainReaction: boolean, fireSeconds: number, firePosition: Vector3 }?,
	valve: { part: string, attach: string, pivot: Vector3, durability: number, debris: { string },
		vent: { position: Vector3, direction: Vector3, seconds: number, jetLength: number, sound: string } }?,
	electrical: { position: Vector3, radius: number, killState: number, flickerState: number, circuitAttribute: string }?,
	props: { { name: string, centre: Vector3, size: Vector3, yaw: number, mass: number, shelfLevel: number } }?,
	cover: { height: number, destroyedHeight: number }?,
	pan: { attach: string, pivot: Vector3, axis: Vector3, minAngle: number, maxAngle: number, degreesPerSecond: number,
		pauseSeconds: number, stopState: number }?,
	led: { position: Vector3, attach: string, color: Color3, blinkSeconds: number, offState: number }?,
}

local EnvKit = {}

local cache: { [string]: Kit | false } = {}

local function kitFolder(): Instance
	return script.Parent:WaitForChild("Kit")
end

function EnvKit.get(id: string): Kit?
	local c = cache[id]
	if c ~= nil then
		return if c then c else nil
	end
	local m = kitFolder():FindFirstChild(id)
	if m and m:IsA("ModuleScript") then
		local ok, data = pcall(require, m)
		if ok and type(data) == "table" then
			cache[id] = data :: any
			return data :: any
		end
		warn("[Env] kit module failed to load: " .. id)
	end
	cache[id] = false
	return nil
end

function EnvKit.ids(): { string }
	local idx = kitFolder():FindFirstChild("Index")
	if idx and idx:IsA("ModuleScript") then
		return require(idx) :: any
	end
	return {}
end

-- Imported mesh for a kit part, if the main session has imported the GLB (else nil -> callers build proxies).
-- Templates live at ReplicatedStorage.BlacklineAssets.Destruction.<kitId> (main session import; MeshParts may be
-- nested in "<Name>_Node" models), or the older ReplicatedStorage.EnvKitMeshes.<kitId>. A template part's CFrame is
-- exact in module space: the module origin is (0, 0, 0), so place it with moduleCFrame * template.CFrame.
local function kitTemplate(kitId: string): Instance?
	local assets = ReplicatedStorage:FindFirstChild(EnvConfig.AssetRoot)
	local dest = assets and assets:FindFirstChild(EnvConfig.AssetCategory)
	local k = dest and dest:FindFirstChild(kitId)
	if k then
		return k
	end
	local legacy = ReplicatedStorage:FindFirstChild(EnvConfig.MeshFolderName)
	return legacy and legacy:FindFirstChild(kitId) or nil
end

function EnvKit.meshTemplate(kitId: string, partName: string): BasePart?
	local kit = kitTemplate(kitId)
	if not kit then
		return nil
	end
	local found = kit:FindFirstChild(partName, true)
	if found and found:IsA("BasePart") then
		return found
	end
	return nil
end

-- Cumulative damage thresholds: state k is active while damage < sum(durability[1..k]); the last state is terminal.
function EnvKit.stateForDamage(kit: Kit, damage: number): number
	local acc = 0
	for i, s in kit.states do
		if i == #kit.states then
			return i
		end
		acc += s.durability
		if damage < acc then
			return i
		end
	end
	return math.max(1, #kit.states)
end

-- Damage at which `state` begins (used to snap durability when a state is forced, e.g. by an explosive).
function EnvKit.damageForState(kit: Kit, state: number): number
	local acc = 0
	for i = 1, state - 1 do
		acc += kit.states[i].durability
	end
	return acc
end

-- Highest state the module may reach when full destruction is not allowed (last state that still blocks).
function EnvKit.lastBlockingState(kit: Kit): number
	local best = 1
	for i, s in kit.states do
		if not s.traversable then
			best = i
		end
	end
	return best
end

function EnvKit.surfaceOf(kit: Kit?): string
	if kit and EnvConfig.Surfaces[kit.materialCategory] then
		return kit.materialCategory
	end
	return "concrete"
end

-- Security-camera sweep as a pure function of time, so the server (head hit box) and every client (head visuals)
-- agree without replicating a CFrame: min -> max, pause, max -> min, pause.
function EnvKit.panAngle(pan: { minAngle: number, maxAngle: number, degreesPerSecond: number, pauseSeconds: number },
	t: number): number
	local span = pan.maxAngle - pan.minAngle
	local sweep = span / math.max(pan.degreesPerSecond, 1e-3)
	local leg = sweep + pan.pauseSeconds
	local u = t % (2 * leg)
	if u < sweep then
		return pan.minAngle + span * (u / sweep)
	elseif u < leg then
		return pan.maxAngle
	elseif u < leg + sweep then
		return pan.maxAngle - span * ((u - leg) / sweep)
	end
	return pan.minAngle
end

-- World CFrame of a panning part: the pan pivot frame turned by `deg` about the kit's pan axis, then the part's offset.
function EnvKit.panPose(pivotCF: CFrame, axis: Vector3, deg: number, offset: CFrame): CFrame
	return pivotCF * CFrame.fromAxisAngle(axis, math.rad(deg)) * offset
end

return EnvKit
