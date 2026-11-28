--!strict
-- Free drive: spawns cars anyone can hop into and drive (W/S or thumbstick = throttle,
-- A/D = steer; mobile and gamepad work through the default VehicleSeat controls).
--
-- Spawn points: every Part named "CarSpawn" in Workspace (its front face is the car's
-- front). With none, three cars spawn in a row near the origin.
-- A car flips itself upright if it lands on its roof, and goes back to its spawn if it
-- falls out of the world or is left empty far from home for a minute.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local CarBuilder = require(script.Parent.CarBuilder)

local PAINTS = {
	Color3.fromRGB(200, 50, 45),
	Color3.fromRGB(40, 110, 200),
	Color3.fromRGB(240, 190, 40),
	Color3.fromRGB(60, 170, 110),
	Color3.fromRGB(235, 235, 240),
	Color3.fromRGB(40, 42, 50),
}

type Entry = {
	car: CarBuilder.Car,
	home: CFrame,
	paint: Color3,
	emptySince: number,
	flippedSince: number?,
}

local spec = CarBuilder.Spec
local entries: { Entry } = {}
local folder = Instance.new("Folder")
folder.Name = "GemCars"
folder.Parent = workspace

local function spawnCar(home: CFrame, paint: Color3): Entry
	local car = CarBuilder.build(home, paint)
	car.model.Parent = folder
	local entry: Entry = { car = car, home = home, paint = paint, emptySince = os.clock() }
	-- The driver's client simulates the car while seated (smooth driving); the server otherwise.
	car.seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local humanoid = car.seat.Occupant
		local player = if humanoid then Players:GetPlayerFromCharacter(humanoid.Parent) else nil
		pcall(function()
			car.chassis:SetNetworkOwner(player)
		end)
		entry.emptySince = os.clock()
	end)
	return entry
end

local function respawn(entry: Entry)
	local index = table.find(entries, entry)
	entry.car.model:Destroy()
	local fresh = spawnCar(entry.home, entry.paint)
	if index then
		entries[index] = fresh
	end
end

local function step(entry: Entry, now: number)
	local car = entry.car
	local seat, chassis = car.seat, car.chassis
	if chassis.Parent == nil then
		return
	end
	-- Dev/test override: attributes drive the car with nobody seated.
	local throttle = seat:GetAttribute("TestThrottle") or seat.ThrottleFloat
	local steer = seat:GetAttribute("TestSteer") or seat.SteerFloat
	local occupied = seat.Occupant ~= nil or seat:GetAttribute("TestThrottle") ~= nil

	local forward = chassis.CFrame.LookVector
	local speed = chassis.AssemblyLinearVelocity:Dot(forward) -- + = moving forward
	local target = 0
	local torque = spec.MotorTorque
	if not occupied then
		torque = spec.BrakeTorque -- parking brake
	elseif throttle > 0.05 then
		if speed < -3 then
			torque = spec.BrakeTorque
		else
			target = spec.MaxSpeed * throttle
		end
	elseif throttle < -0.05 then
		if speed > 3 then
			torque = spec.BrakeTorque -- brake before reversing
		else
			target = spec.ReverseSpeed * throttle
		end
	else
		torque = spec.MotorTorque * 0.04 -- coast with light engine braking
	end
	for _, motor in car.motors do
		motor.MotorMaxTorque = torque
		motor.AngularVelocity = -target / spec.WheelRadius -- wheel axis is +X: negative spins forward
	end

	local fraction = math.clamp(math.abs(speed) / spec.MaxSpeed, 0, 1)
	local angle = spec.MaxSteerDegrees + (spec.MinSteerDegrees - spec.MaxSteerDegrees) * fraction
	for _, servo in car.steering do
		servo.TargetAngle = -steer * angle
	end

	local braking = occupied and ((throttle < -0.05 and speed > 3) or (throttle > 0.05 and speed < -3))
	for _, lamp in car.tailLights do
		lamp.Color = if braking then Color3.fromRGB(255, 40, 40) else Color3.fromRGB(150, 20, 20)
	end

	-- Recovery
	if chassis.Position.Y < -60 then
		respawn(entry)
		return
	end
	if chassis.CFrame.UpVector.Y < 0.2 and chassis.AssemblyLinearVelocity.Magnitude < 2 then
		entry.flippedSince = entry.flippedSince or now
		if now - (entry.flippedSince :: number) > 2.5 then
			local _, yaw = chassis.CFrame:ToOrientation()
			car.model:PivotTo(CFrame.new(chassis.Position + Vector3.new(0, 4, 0)) * CFrame.Angles(0, yaw, 0))
			chassis.AssemblyLinearVelocity = Vector3.zero
			chassis.AssemblyAngularVelocity = Vector3.zero
			entry.flippedSince = nil
		end
	else
		entry.flippedSince = nil
	end
	if seat.Occupant then
		entry.emptySince = now
	elseif now - entry.emptySince > 60 and (chassis.Position - entry.home.Position).Magnitude > 30 then
		respawn(entry)
	end
end

local spawns: { CFrame } = {}
for _, d in workspace:GetDescendants() do
	if d:IsA("BasePart") and d.Name == "CarSpawn" then
		table.insert(spawns, d.CFrame * CFrame.new(0, d.Size.Y / 2 + 0.1, 0))
	end
end
if #spawns == 0 then
	-- Empty place: lay down a big drivable lot so the cars have ground.
	if workspace:FindFirstChild("Baseplate") == nil then
		local ground = Instance.new("Part")
		ground.Name = "GemDriveLot"
		ground.Anchored = true
		ground.Size = Vector3.new(1024, 4, 1024)
		ground.Position = Vector3.new(0, -2, 0)
		ground.Material = Enum.Material.Asphalt
		ground.Color = Color3.fromRGB(58, 60, 64)
		ground.Parent = workspace
		local spawn = Instance.new("SpawnLocation")
		spawn.Anchored = true
		spawn.Size = Vector3.new(8, 1, 8)
		spawn.Position = Vector3.new(0, 0.5, 0)
		spawn.Parent = workspace
		for i = 1, 6 do -- a few ramps to play on
			local rampPart = Instance.new("Part")
			rampPart.Anchored = true
			rampPart.Size = Vector3.new(16, 1, 30)
			rampPart.CFrame = CFrame.new(-150 + i * 45, 3, 120) * CFrame.Angles(math.rad(14), 0, 0)
			rampPart.Material = Enum.Material.Concrete
			rampPart.Parent = workspace
		end
	end
	for i = -1, 1 do
		table.insert(spawns, CFrame.new(i * 14, 0.6, 20))
	end
end
for i, home in spawns do
	table.insert(entries, spawnCar(home, PAINTS[(i - 1) % #PAINTS + 1]))
end

RunService.Heartbeat:Connect(function()
	local now = os.clock()
	for _, entry in entries do
		step(entry, now)
	end
end)
