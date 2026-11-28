--!strict
-- Builds a drivable car from parts and physics constraints.
--   front = -Z of the model pivot, ground at pivot Y, wheels radius 1.5 at X = ±3,
--   Z = -4.6 (front, steered) and Z = +4.4 (rear). Same numbers as the Blender car.
-- Drive: four HingeConstraint motors. Steering: servo hinges on the front knuckles.
-- Anyone can sit in the VehicleSeat; FreeDrive.server.luau turns seat input into motion.
--
-- Blender skin: if ServerStorage.GemCarKit has models named CarBody and CarWheel (imported
-- from gem_1.0/car/export/*.glb), they replace the graybox body and wheel visuals. Physics
-- parts stay the same either way.

local ServerStorage = game:GetService("ServerStorage")

local CarBuilder = {}

export type Car = {
	model: Model,
	seat: VehicleSeat,
	chassis: BasePart,
	motors: { HingeConstraint },
	steering: { HingeConstraint },
	tailLights: { BasePart },
	headLights: { SpotLight },
}

CarBuilder.Spec = {
	WheelRadius = 1.5,
	WheelWidth = 1.2,
	TrackHalf = 3.0,
	FrontZ = -4.6,
	RearZ = 4.4,
	MaxSpeed = 75, -- studs/s forward
	ReverseSpeed = 28,
	MotorTorque = 60000,
	MotorAcceleration = 22, -- rad/s^2 (about 2.3 s to top speed)
	BrakeTorque = 120000,
	MaxSteerDegrees = 32,
	MinSteerDegrees = 11, -- at top speed
}

local V = Vector3.new
local DARK = Color3.fromRGB(28, 30, 34)

local function part(parent: Instance, name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material, collide: boolean, massless: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = material
	p.CanCollide = collide
	p.Massless = massless
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = b
end

local function attachment(parent: BasePart, name: string, worldCFrame: CFrame): Attachment
	local a = Instance.new("Attachment")
	a.Name = name
	a.Parent = parent
	a.WorldCFrame = worldCFrame
	return a
end

local function kitModel(name: string): Instance?
	local kit = ServerStorage:FindFirstChild("GemCarKit")
	return if kit then kit:FindFirstChild(name) else nil
end

local ROLE_LOOK: { [string]: { Material: Enum.Material, Color: Color3?, Transparency: number? } } = {
	Paint = { Material = Enum.Material.SmoothPlastic },
	Glass = { Material = Enum.Material.Glass, Color = Color3.fromRGB(150, 190, 205), Transparency = 0.5 },
	Chrome = { Material = Enum.Material.Metal, Color = Color3.fromRGB(200, 204, 210) },
	Dark = { Material = Enum.Material.SmoothPlastic, Color = DARK },
	Rubber = { Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(22, 22, 24) },
	Light = { Material = Enum.Material.Neon, Color = Color3.fromRGB(255, 244, 214) },
	TailLight = { Material = Enum.Material.Neon, Color = Color3.fromRGB(255, 40, 40) },
	Interior = { Material = Enum.Material.Fabric, Color = Color3.fromRGB(60, 62, 70) },
}

-- Clone an imported kit model onto `anchor`, placed by the mesh's own origin: `origin` is
-- where the Blender origin should land (world), `turn` rotates Blender-front onto car-front.
local function attachSkin(template: Instance, anchor: BasePart, origin: CFrame, paint: Color3, tails: { BasePart }?): boolean
	local clone = template:Clone()
	local parts: { BasePart } = {}
	if clone:IsA("BasePart") then
		table.insert(parts, clone)
	end
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	if #parts == 0 then
		clone:Destroy()
		return false
	end
	-- The importer keeps each mesh's offset from the file origin in the model pivot frame.
	local pivot = if clone:IsA("Model") then clone:GetPivot() elseif clone:IsA("BasePart") then clone.CFrame else CFrame.identity
	for _, p in parts do
		local rel = pivot:ToObjectSpace(p.CFrame)
		p.CFrame = origin * rel
		p.Anchored = false
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Massless = true
		local role = string.match(p.Name, "_(%a+)[%.%d]*$")
		local look = if role then ROLE_LOOK[role] else nil
		if look then
			p.Material = look.Material
			p.Color = look.Color or paint
			p.Transparency = look.Transparency or 0
			if role == "TailLight" and tails then
				table.insert(tails, p)
			end
		end
		weld(anchor, p)
		p.Parent = anchor
	end
	clone:Destroy()
	return true
end

function CarBuilder.build(cframe: CFrame, paint: Color3?, name: string?): Car
	local spec = CarBuilder.Spec
	local color = paint or Color3.fromRGB(200, 50, 45)
	local model = Instance.new("Model")
	model.Name = name or "GemCar"
	local function at(x: number, y: number, z: number): CFrame
		return cframe * CFrame.new(x, y, z)
	end

	-- Physics body: a low heavy chassis keeps the center of mass down; upper colliders are massless.
	local chassis = part(model, "Chassis", V(4.4, 1, 13), at(0, 1.4, 0), DARK, Enum.Material.Metal, true, false)
	chassis.CustomPhysicalProperties = PhysicalProperties.new(2.2, 0.3, 0, 1, 1)
	model.PrimaryPart = chassis
	local upper = part(model, "UpperCollider", V(6.8, 0.8, 14.4), at(0, 3.5, -0.1), color, Enum.Material.SmoothPlastic, true, true)
	local cabin = part(model, "CabinCollider", V(5.4, 1.7, 6), at(0, 4.75, 1), color, Enum.Material.SmoothPlastic, true, true)
	weld(chassis, upper)
	weld(chassis, cabin)
	upper.Transparency = 1
	cabin.Transparency = 1

	local seat = Instance.new("VehicleSeat")
	seat.Name = "DriverSeat"
	seat.Size = V(2, 0.6, 2)
	seat.CFrame = at(-1.3, 2.4, 0.6)
	seat.Color = Color3.fromRGB(60, 62, 70)
	seat.Material = Enum.Material.Fabric
	seat.Massless = true
	seat.HeadsUpDisplay = false
	seat.MaxSpeed = 0 -- we drive the hinges ourselves
	seat.Torque = 0
	seat.TurnSpeed = 0
	seat.Parent = model
	weld(chassis, seat)
	local passenger = Instance.new("Seat")
	passenger.Name = "PassengerSeat"
	passenger.Size = V(2, 0.6, 2)
	passenger.CFrame = at(1.3, 2.4, 0.6)
	passenger.Color = seat.Color
	passenger.Material = Enum.Material.Fabric
	passenger.Massless = true
	passenger.Parent = model
	weld(chassis, passenger)

	-- Visual body: Blender mesh if imported, otherwise a chunky graybox.
	local tails: { BasePart } = {}
	local bodyTemplate = kitModel("CarBody")
	-- Blender front is -Y, which imports as Roblox +Z; turn it to face the car's -Z.
	local skinned = bodyTemplate ~= nil and attachSkin(bodyTemplate, chassis, cframe * CFrame.Angles(0, math.pi, 0), color, tails)
	if not skinned then
		local function body(n: string, size: Vector3, cf: CFrame, c: Color3, m: Enum.Material, transparency: number?): Part
			local p = part(model, n, size, cf, c, m, false, true)
			p.Transparency = transparency or 0
			weld(chassis, p)
			return p
		end
		body("Tub", V(4.6, 2, 14), at(0, 1.9, -0.1), color, Enum.Material.SmoothPlastic)
		body("Shell", V(7, 0.9, 14.6), at(0, 3.55, -0.1), color, Enum.Material.SmoothPlastic)
		body("Hood", V(6.6, 0.5, 4.2), at(0, 4.1, -4.6) * CFrame.Angles(math.rad(-5), 0, 0), color, Enum.Material.SmoothPlastic)
		body("Glass", V(5.6, 1.6, 6.2), at(0, 4.8, 1), Color3.fromRGB(150, 190, 205), Enum.Material.Glass, 0.45)
		body("Roof", V(5.4, 0.3, 4.6), at(0, 5.7, 1.2), color, Enum.Material.SmoothPlastic)
		body("BumperFront", V(7.1, 0.8, 0.6), at(0, 2.4, -7.5), DARK, Enum.Material.SmoothPlastic)
		body("BumperRear", V(7.1, 0.8, 0.6), at(0, 2.4, 7.3), DARK, Enum.Material.SmoothPlastic)
		for _, x in { -2.5, 2.5 } do
			body("HeadLamp", V(1.4, 0.6, 0.2), at(x, 3.5, -7.45), Color3.fromRGB(255, 244, 214), Enum.Material.Neon)
			table.insert(tails, body("TailLamp", V(1.4, 0.5, 0.2), at(x, 3.5, 7.25), Color3.fromRGB(150, 20, 20), Enum.Material.Neon))
		end
	end

	local headLights: { SpotLight } = {}
	for _, x in { -2.5, 2.5 } do
		local holder = attachment(chassis, "HeadLight", at(x, 3.4, -7.5))
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Front
		light.Range = 60
		light.Angle = 70
		light.Brightness = 2.5
		light.Color = Color3.fromRGB(255, 244, 214)
		light.Parent = holder
		table.insert(headLights, light)
	end

	-- Wheels
	local motors: { HingeConstraint } = {}
	local steering: { HingeConstraint } = {}
	local wheelTemplate = kitModel("CarWheel")
	local upAxis = CFrame.fromMatrix(Vector3.zero, Vector3.yAxis, -Vector3.xAxis) -- attachment X axis = up
	for _, front in { true, false } do
		for _, side in { -1, 1 } do
			local z = if front then spec.FrontZ else spec.RearZ
			local center = at(spec.TrackHalf * side, spec.WheelRadius, z)
			local wheel = part(model, (if front then "Front" else "Rear") .. (if side < 0 then "Left" else "Right"), V(spec.WheelWidth, spec.WheelRadius * 2, spec.WheelRadius * 2), center, Color3.fromRGB(22, 22, 24), Enum.Material.SmoothPlastic, true, false)
			wheel.Shape = Enum.PartType.Cylinder
			wheel.CustomPhysicalProperties = PhysicalProperties.new(1.2, 1.6, 0, 100, 1)
			if wheelTemplate and attachSkin(wheelTemplate, wheel, center * CFrame.Angles(0, if side > 0 then 0 else math.pi, 0), color, nil) then
				wheel.Transparency = 1
			else
				local hub = part(model, "Hub", V(spec.WheelWidth + 0.06, 1.5, 1.5), center, Color3.fromRGB(200, 204, 210), Enum.Material.Metal, false, true)
				hub.Shape = Enum.PartType.Cylinder
				weld(wheel, hub)
			end

			local mount: BasePart = chassis
			if front then
				local knuckle = part(model, "Knuckle", V(0.6, 0.6, 0.6), center, DARK, Enum.Material.Metal, false, false)
				knuckle.Transparency = 1
				local servo = Instance.new("HingeConstraint")
				servo.Name = "Steer"
				servo.Attachment0 = attachment(chassis, "SteerMount", center * upAxis)
				servo.Attachment1 = attachment(knuckle, "SteerPivot", center * upAxis)
				servo.ActuatorType = Enum.ActuatorType.Servo
				servo.ServoMaxTorque = 1e6
				servo.AngularSpeed = 5
				servo.AngularResponsiveness = 60
				servo.LimitsEnabled = true
				servo.LowerAngle = -spec.MaxSteerDegrees - 2
				servo.UpperAngle = spec.MaxSteerDegrees + 2
				servo.Parent = knuckle
				table.insert(steering, servo)
				mount = knuckle
			end
			local motor = Instance.new("HingeConstraint")
			motor.Name = "Drive"
			motor.Attachment0 = attachment(mount, "Axle", center)
			motor.Attachment1 = attachment(wheel, "Hub", center)
			motor.ActuatorType = Enum.ActuatorType.Motor
			motor.MotorMaxTorque = spec.BrakeTorque -- parked: hold still
			motor.MotorMaxAcceleration = spec.MotorAcceleration
			motor.AngularVelocity = 0
			motor.Parent = wheel
			table.insert(motors, motor)
		end
	end

	model:SetAttribute("GemCar", true)
	return { model = model, seat = seat, chassis = chassis, motors = motors, steering = steering, tailLights = tails, headLights = headLights }
end

return CarBuilder
