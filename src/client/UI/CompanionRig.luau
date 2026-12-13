--!strict
-- The bind pose is the same centered geometry used by StoreArt. Each bone
-- holds a mesh-space delta, so the original hierarchy is baked into the clip.
-- Entry layout (base64 of zstd), written by tools/blackline/companion_bake.py:
--   u8 bone count; per vertex u8 n, then n * (u8 bone, u8 weight);
--   per clip: name \0, u8 frames, u16 ms, (frames + 1) * bones * 7 i16
--   (translation * unit, quaternion x y z w * 32000; unit is 3000 per stud).
-- A value starting with "@" names another entry with the same art (look B can share look A's bytes).
-- "<entry>#sockets" holds attach points: "Name=joint:x,y,z;..." in centered mesh space at scale 1.
-- "<entry>#units" lists clips whose bones travel further than 10.9 studs (root motion): "Clip=2500;..." gives
-- the translation unit per stud of that clip.
local encoded: { [string]: string } = require(script.Parent.CompanionClips)
local DEFAULT_UNIT = 3000
type Clip = { frames: number, duration: number, offset: number, unit: number }
type Socket = { joint: number, point: Vector3 }
type Rig = { data: buffer, count: number, clips: { [string]: Clip }, sockets: { [string]: Socket } }
local rigs: { [string]: Rig } = {}
local Rig = {}
Rig.actions = {
	Aerie = { { "FLIGHT", "aerie_flight_loop" }, { "GLIDE", "aerie_glide_loop" }, { "SCREECH", "screech" }, {
		"IDLE",
		"idle",
	} },
	Buoy = { { "WALK", "buoy_walk_loop" }, { "SCAN", "HeadScan" }, { "IDLE", "Idle" } },
	Cairn = { { "RUN", "cairn_run_loop" }, { "LUNGE", "cairn_lunge" }, { "BITE", "LungeBite" }, { "IDLE", "Idle" } },
	Brineback = { { "HOP", "brineback_hop" }, { "STOMP", "brineback_stomp" }, { "SLAM", "ShellSlam" }, { "IDLE", "Idle" } },
	Frostfang = { { "RUN", "Run" }, { "BITE", "Bite" }, { "HOWL", "Howl" }, { "ABILITY", "Ability" }, { "IDLE", "Idle" } },
	Anubis = { { "RUN", "Run" }, { "BITE", "Bite" }, { "HOWL", "Howl" }, { "ABILITY", "Ability" }, { "IDLE", "Idle" } },
} :: { [string]: { { string } } }
local function resolve(id: string): string
	for _ = 1, 4 do
		local value = encoded[id]
		if value == nil or string.sub(value, 1, 1) ~= "@" then
			return id
		end
		id = string.sub(value, 2)
	end
	return id
end
local function parseSockets(id: string): { [string]: Socket }
	local sockets: { [string]: Socket } = {}
	local text = encoded[resolve(id) .. "#sockets"]
	if not text then
		return sockets
	end
	for _, item in string.split(text, ";") do
		local name, joint, x, y, z = string.match(item, "^(%w+)=(%d+):([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)$")
		if name and joint and x and y and z then
			local jx, px, py, pz = tonumber(joint), tonumber(x), tonumber(y), tonumber(z)
			if jx and px and py and pz then
				sockets[name] = { joint = jx, point = Vector3.new(px, py, pz) }
			end
		end
	end
	return sockets
end
local function parseUnits(id: string): { [string]: number }
	local units: { [string]: number } = {}
	local text = encoded[resolve(id) .. "#units"]
	if text then
		for _, item in string.split(text, ";") do
			local name, unit = string.match(item, "^([%w_]+)=(%d+)$")
			local value = unit and tonumber(unit)
			if name and value and value > 0 then
				units[name] = value
			end
		end
	end
	return units
end
function Rig.bind(id: string, mesh: EditableMesh, verts: { [number]: number }): number
	local enc = game:GetService("EncodingService")
	local data = enc:DecompressBuffer(enc:Base64Decode(buffer.fromstring(encoded[resolve(id)])), Enum.CompressionAlgorithm.Zstd)
	local count = buffer.readu8(data, 0)
	local bones = {}
	for j = 1, count do
		bones[j] = mesh:AddBone({ Name = "Joint" .. j, CFrame = CFrame.identity, Virtual = false })
	end
	local offset = 1
	for i = 0, #verts do
		local n = buffer.readu8(data, offset)
		offset += 1
		local indices, weights = {}, {}
		local total = 0
		for j = 1, n do
			indices[j] = bones[1 + buffer.readu8(data, offset)]
			weights[j] = buffer.readu8(data, offset + 1)
			total += weights[j]
			offset += 2
		end
		for j = 1, n do
			weights[j] /= total
		end
		mesh:SetVertexBones(verts[i], indices)
		mesh:SetVertexBoneWeights(verts[i], weights)
	end
	local clips: { [string]: Clip } = {}
	local units = parseUnits(id)
	while offset < buffer.len(data) do
		local start = offset
		while buffer.readu8(data, offset) ~= 0 do
			offset += 1
		end
		local name = buffer.readstring(data, start, offset - start)
		local frames = buffer.readu8(data, offset + 1)
		clips[name] = {
			frames = frames,
			duration = buffer.readu16(data, offset + 2) / 1000,
			offset = offset + 4,
			unit = units[name] or DEFAULT_UNIT,
		}
		offset += 4 + (frames + 1) * count * 14
	end
	assert(offset == buffer.len(data))
	rigs[id] = { data = data, count = count, clips = clips, sockets = parseSockets(id) }
	return count
end
local function read(data: buffer, i: number, scale: number): CFrame
	local q = CFrame.new(
		buffer.readi16(data, i) * scale,
		buffer.readi16(data, i + 2) * scale,
		buffer.readi16(data, i + 4) * scale,
		buffer.readi16(data, i + 6) / 32000,
		buffer.readi16(data, i + 8) / 32000,
		buffer.readi16(data, i + 10) / 32000,
		buffer.readi16(data, i + 12) / 32000
	)
	return q
end
local function rigOf(model: Model): (Rig?, MeshPart?)
	local part = model.PrimaryPart
	if not part or not part:IsA("MeshPart") then
		return nil, nil
	end
	return rigs[part.Name], part
end
-- Seconds of a baked clip on this model, or nil when the clip is not baked for its look.
function Rig.length(model: Model, name: string): number?
	local rig = rigOf(model)
	local clip = rig and rig.clips[name]
	return if clip then clip.duration else nil
end
-- Names of every clip baked for this model.
function Rig.list(model: Model): { string }
	local rig = rigOf(model)
	local names = {}
	if rig then
		for name in rig.clips do
			table.insert(names, name)
		end
		table.sort(names)
	end
	return names
end
-- Poses the model at t seconds into a clip. Loops by default; once = true holds the last frame instead.
function Rig.pose(model: Model, name: string, t: number, once: boolean?): boolean
	local rig, part = rigOf(model)
	if not rig or not part then
		return false
	end
	local clip = rig.clips[name]
	if not clip then
		return false
	end
	local f = if once
		then math.clamp(t / clip.duration, 0, 1) * clip.frames
		else (t % clip.duration) / clip.duration * clip.frames
	local index = math.min(math.floor(f), clip.frames - 1)
	local stride = rig.count * 14
	local offset = clip.offset + index * stride
	local scale = model:GetScale() / clip.unit
	for i = 1, rig.count do
		local bone = part:FindFirstChild("Joint" .. i) :: Bone?
		if bone then
			bone.Transform = read(rig.data, offset, scale):Lerp(read(rig.data, offset + stride, scale), f - index)
		end
		offset += 14
	end
	return true
end
-- World CFrame of a baked attach point ("Mouth", "AntlerTip", "Talons", "RingL", "RingR", "Back", "Head",
-- "Center"), following the current pose. A name without its own socket averages "<name>L" and "<name>R".
function Rig.socket(model: Model, name: string): CFrame?
	local rig, found = rigOf(model)
	if not rig or not found then
		return nil
	end
	local part: MeshPart = found
	local scale = model:GetScale()
	local function at(socket: Socket): CFrame
		local bone = part:FindFirstChild("Joint" .. socket.joint) :: Bone?
		local delta = if bone then bone.Transform else CFrame.identity
		return part.CFrame * delta * CFrame.new(socket.point * scale)
	end
	local socket = rig.sockets[name]
	if socket then
		return at(socket)
	end
	local left, right = rig.sockets[name .. "L"], rig.sockets[name .. "R"]
	if left and right then
		local a, b = at(left), at(right)
		return a:Lerp(b, 0.5)
	end
	return nil
end
return Rig
