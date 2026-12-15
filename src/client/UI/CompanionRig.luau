--!strict
-- The bind pose is the same centered geometry used by StoreArt. Each bone
-- holds a mesh-space delta, so the original hierarchy is baked into the clip.
local encoded: { [string]: string } = require(script.Parent.CompanionClips)
type Clip = { frames: number, duration: number, offset: number }
type Rig = { data: buffer, count: number, clips: { [string]: Clip } }
local rigs: { [string]: Rig } = {}
local Rig = {}
Rig.actions = {
	Aerie = {
		{ "FLIGHT", "aerie_flight_loop" },
		{ "GLIDE", "aerie_glide_loop" },
		{ "SCREECH", "screech" },
		{
			"IDLE",
			"idle",
		},
	},
	Buoy = { { "WALK", "buoy_walk_loop" }, { "SCAN", "HeadScan" }, { "IDLE", "Idle" } },
	Cairn = { { "RUN", "cairn_run_loop" }, { "LUNGE", "cairn_lunge" }, { "BITE", "LungeBite" }, { "IDLE", "Idle" } },
	Brineback = {
		{ "HOP", "brineback_hop" },
		{ "STOMP", "brineback_stomp" },
		{ "SLAM", "ShellSlam" },
		{ "IDLE", "Idle" },
	},
} :: { [string]: { { string } } }
function Rig.bind(id: string, mesh: EditableMesh, verts: { [number]: number }): number
	local enc = game:GetService("EncodingService")
	local packed = encoded[id] or require(script.Parent.PartnerClips)[id] or require(script.Parent.WolfClips)[id]
	local data = enc:DecompressBuffer(enc:Base64Decode(buffer.fromstring(packed)), Enum.CompressionAlgorithm.Zstd)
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
	while offset < buffer.len(data) do
		local start = offset
		while buffer.readu8(data, offset) ~= 0 do
			offset += 1
		end
		local name = buffer.readstring(data, start, offset - start)
		local frames = buffer.readu8(data, offset + 1)
		clips[name] = { frames = frames, duration = buffer.readu16(data, offset + 2) / 1000, offset = offset + 4 }
		offset += 4 + (frames + 1) * count * 14
	end
	assert(offset == buffer.len(data))
	rigs[id] = { data = data, count = count, clips = clips }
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
function Rig.pose(model: Model, name: string, t: number): boolean
	local part = model.PrimaryPart
	if not part then
		return false
	end
	local rig = rigs[part.Name]
	if not rig then
		return false
	end
	local clip = rig.clips[name]
	if not clip then
		return false
	end
	local f = (t % clip.duration) / clip.duration * clip.frames
	local index = math.floor(f)
	local stride = rig.count * 14
	local offset = clip.offset + index * stride
	local scale = model:GetScale() / 3000
	for i = 1, rig.count do
		local bone = part:FindFirstChild("Joint" .. i) :: Bone?
		if bone then
			bone.Transform = read(rig.data, offset, scale):Lerp(read(rig.data, offset + stride, scale), f - index)
		end
		offset += 14
	end
	return true
end
return Rig
