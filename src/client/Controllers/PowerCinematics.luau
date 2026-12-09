--!strict
-- Cinematic feel for melee powers (docs/blackline/SKILLS_V2.md). Client only and purely cosmetic:
-- nothing here changes a hit, a timing or a position the server cares about, except that a player
-- the server says was hit pushes their own character (they own its physics; the server already
-- pushed bots and dummies).
--
-- Tuning: Powers.Feel (per power: camOffset, camRoll, camSeconds, fovWindup, fovImpact, hitStop,
-- shake, shakeRadius, rise).
--   Caster, during the windup: the camera eases into an over-shoulder push / pull back with a
--     Dutch tilt (and, for Glacial Slam, rises with the jump), plus a small FOV change; after the
--     impact it eases back over camSeconds. FOV punch at the impact.
--   Caster, when the impact hits someone: hit-stop (hitStop seconds): the camera move and the
--     power clip (PowerAnimPlayer.hitStop) freeze for a few frames.
--   Anyone near an impact: camera shake, fading to nothing at shakeRadius studs.
--   A hit player: a jolt and the knockback / knock-up impulse on their own body.
--   Every hit character (seen by everyone): a white flash and the stagger (PowerAnimPlayer).
-- Reduce Motion (the Roblox setting GuiService.ReducedMotionEnabled, or the player attribute
-- Setting_reduceMotion = true) scales every camera move, FOV change and shake by
-- Powers.Feel.ReducedMotionScale.
-- The camera layer is applied by CameraController.setCinematicSource at the end of its Match step
-- (position and roll only, so nothing persists into the next frame).

local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local Powers = require(Shared.Weapons.Powers)
local CameraController = require(script.Parent.CameraController)
local PowerAnimPlayer = require(script.Parent.PowerAnimPlayer)

type PowerDef = Powers.PowerDef
type FeelDef = Powers.FeelDef

local PowerCinematics = {}

local player = Players.LocalPlayer
local Feel = Powers.Feel

-- The caster's camera move (one at a time).
local feel: FeelDef? = nil
local moveStart = 0 -- cinematic clock (os.clock() minus hit-stop time)
local moveImpact = 0
local moveEnd = 0
local predictedUntil: number? = nil
local frozen = 0 -- hit-stop seconds accumulated (the cinematic clock stops)
local freezeUntil = 0
local lastStep = os.clock()

local punchFov = 0
local punchAt = -math.huge
local shakeAmount = 0
local shakeAt = -math.huge

local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Exclude
wallParams.IgnoreWater = true
local wallCharacter: Model? = nil

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function motionScale(): number
	local reduced = player:GetAttribute("Setting_reduceMotion") == true
	if not reduced then
		local ok, value = pcall(function()
			return (GuiService :: any).ReducedMotionEnabled
		end)
		reduced = ok and value == true
	end
	return if reduced then Feel.ReducedMotionScale else 1
end

local function clock(): number
	return os.clock() - frozen
end

-- The local caster's windup: the camera move eases in until the impact `impactIn` seconds from now.
-- Called on the press (predicted = true) and again when the server answers (re-times the impact).
function PowerCinematics.windup(power: PowerDef, impactIn: number, predicted: boolean?)
	local def = Feel.Defs[power.id]
	if def == nil then
		return
	end
	local now = clock()
	if feel == def and predictedUntil ~= nil and not predicted and now >= moveImpact then
		-- Confirmed after the predicted impact (high ping): keep the move that is already easing out.
		predictedUntil = nil
		return
	end
	local confirming = feel == def and predictedUntil ~= nil and not predicted
	if not confirming then
		moveStart = now
	end
	feel = def
	moveImpact = now + math.max(impactIn, 0.05)
	moveEnd = moveImpact + def.camSeconds
	predictedUntil = if predicted then os.clock() + impactIn + 0.5 else nil
end

-- The windup was called off: ease back out from here.
function PowerCinematics.cancel()
	local def = feel
	if def == nil then
		return
	end
	local now = clock()
	if now < moveImpact then
		moveImpact = now
		moveEnd = now + def.camSeconds
	end
	predictedUntil = nil
end

local function addShake(amount: number)
	-- A new shake replaces a weaker one that is already fading.
	local now = os.clock()
	local u = math.clamp((now - shakeAt) / Feel.ShakeSeconds, 0, 1)
	local current = shakeAmount * (1 - u) * (1 - u)
	if amount >= current then
		shakeAmount = amount
		shakeAt = now
	end
end

local function flashModel(model: Model)
	local highlight = Instance.new("Highlight")
	highlight.Name = "BlacklineHitFlash"
	highlight.FillColor = Color3.new(1, 1, 1)
	highlight.FillTransparency = 0.15
	highlight.OutlineColor = Color3.new(1, 1, 1)
	highlight.OutlineTransparency = 0.2
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Adornee = model
	highlight.Parent = model
	TweenService:Create(highlight, TweenInfo.new(Feel.FlashSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { FillTransparency = 1, OutlineTransparency = 1 }):Play()
	Debris:AddItem(highlight, Feel.FlashSeconds + 0.1)
end

-- The server says the local player was hit by `power` from `from`: push our own body.
local function knockSelf(power: PowerDef, from: Vector3)
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if root == nil or not root:IsA("BasePart") or humanoid == nil or humanoid.Health <= 0 then
		return
	end
	-- Seated (NIGHTSHIFT bike, the Roof Gnawer's saddle): the Jumping state below would throw the
	-- player out of the seat and the push would launch the whole vehicle. Downed / held: stay put.
	local body = character :: Model
	if humanoid.SeatPart ~= nil or body:GetAttribute("Downed") or body:GetAttribute("BellvineHeld") then
		return
	end
	local push = power.knockback or 0
	local up = power.knockUp or 0
	if push <= 0 and up <= 0 then
		return
	end
	local away = Vector3.new(root.Position.X - from.X, 0, root.Position.Z - from.Z)
	away = if away.Magnitude > 0.05 then away.Unit else Vector3.zero
	if up > 0 then
		-- Airborne, so the walk controller doesn't cancel the push on the first frame.
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
	end
	root.AssemblyLinearVelocity += away * push + Vector3.new(0, up, 0)
end

-- PowerFx "impact" (and "hit" for later eruptions): every client. `casterIsMe` for the local
-- caster, `hits` the models the server says were hit.
function PowerCinematics.impact(power: PowerDef, origin: Vector3, casterIsMe: boolean, hits: { Model }, firstImpact: boolean)
	local def = Feel.Defs[power.id]
	local mine = player.Character
	local hitMe = false
	for _, model in hits do
		if model == mine then
			hitMe = true
		elseif model.Parent then
			flashModel(model)
			PowerAnimPlayer.stagger(model, origin, (power.knockUp or 0) > 0)
		end
	end
	if def == nil then
		return
	end
	if casterIsMe and firstImpact then
		punchFov = def.fovImpact
		punchAt = os.clock()
		if #hits > 0 and def.hitStop > 0 then
			freezeUntil = os.clock() + def.hitStop
			if mine then
				PowerAnimPlayer.hitStop(mine, def.hitStop)
			end
		end
	elseif casterIsMe and #hits > 0 then
		-- A later eruption connecting: a smaller punch.
		punchFov = def.fovImpact * 0.4
		punchAt = os.clock()
	end
	-- Shake by distance (the caster feels their own impact too).
	local camera = workspace.CurrentCamera
	if camera then
		local distance = (camera.CFrame.Position - origin).Magnitude
		local falloff = 1 - math.clamp(distance / math.max(def.shakeRadius, 1), 0, 1)
		if falloff > 0 then
			addShake(def.shake * falloff * falloff * (if firstImpact then 1 else 0.6))
		end
	end
	if hitMe then
		addShake(def.shake * 1.6)
		knockSelf(power, origin)
	end
end

-- Keeps a camera-space offset out of walls (from the camera's own position).
local function clampOffset(cameraCF: CFrame, offset: Vector3): Vector3
	local length = offset.Magnitude
	if length < 0.01 then
		return offset
	end
	local character = player.Character
	if character ~= wallCharacter then
		wallCharacter = character
		local list: { Instance } = {}
		if character then
			table.insert(list, character)
		end
		wallParams.FilterDescendantsInstances = list
	end
	local world = cameraCF:VectorToWorldSpace(offset)
	local hit = workspace:Raycast(cameraCF.Position, world, wallParams)
	if hit then
		return offset * math.max(0, (hit.Distance - 0.25) / length)
	end
	return offset
end

-- CameraController's cinematic source: (camera-space offset, FOV degrees to add).
local function source(_dt: number, camera: Camera): (CFrame?, number)
	local real = os.clock()
	local step = real - lastStep
	lastStep = real
	if real < freezeUntil then
		frozen += math.min(step, 0.1) -- hit-stop: the cinematic clock stands still
	end
	local now = clock()
	local pending = predictedUntil
	if pending and real > pending then
		PowerCinematics.cancel()
	end

	local offset = Vector3.zero
	local roll = 0
	local fov = 0
	local def = feel
	if def then
		if now >= moveEnd then
			feel = nil
		else
			local e: number
			if now < moveImpact then
				local u = (now - moveStart) / math.max(moveImpact - moveStart, 1e-3)
				e = smooth(u)
				fov += def.fovWindup * e
				if def.rise ~= 0 then
					offset += Vector3.new(0, def.rise * math.sin(math.pi * math.clamp(u, 0, 1)), 0)
				end
			else
				e = 1 - smooth((now - moveImpact) / math.max(def.camSeconds, 1e-3))
				fov += def.fovWindup * e
			end
			offset += def.camOffset * e
			roll += def.camRoll * e
		end
	end
	local sinceP = real - punchAt
	if sinceP < Feel.FovDecaySeconds then
		local attack = smooth(sinceP / 0.05)
		fov += punchFov * attack * (1 - smooth(sinceP / Feel.FovDecaySeconds))
	end
	local sinceS = real - shakeAt
	if sinceS < Feel.ShakeSeconds and shakeAmount > 0 then
		local u = sinceS / Feel.ShakeSeconds
		local amp = shakeAmount * (1 - u) * (1 - u)
		local f = Feel.ShakeFrequency * real
		offset += Vector3.new(math.noise(f, 0.37) * amp, math.noise(0.71, f) * amp, 0)
		roll += math.noise(f * 0.7, 2.3) * amp * 6
	end
	if offset == Vector3.zero and roll == 0 and fov == 0 then
		return nil, 0
	end
	local scale = motionScale()
	offset = clampOffset(camera.CFrame, offset * scale)
	return CFrame.new(offset) * CFrame.Angles(0, 0, math.rad(roll * scale)), fov * scale
end

function PowerCinematics.start()
	CameraController.setCinematicSource(source)
	player.CharacterAdded:Connect(function()
		feel = nil
		predictedUntil = nil
		shakeAmount = 0
		punchAt = -math.huge
	end)
end

return PowerCinematics
