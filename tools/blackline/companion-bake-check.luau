--!strict
-- Decodes every entry of src/client/UI/StoreGeometry.luau and CompanionClips.luau exactly the way StoreArt.model
-- and CompanionRig.bind do (base64 -> zstd -> buffer) and checks that the byte layout is consistent:
--   geometry: u16 vertex count, count * 3 i16, then whole 9-byte triangles whose indices are in range;
--   clips:    u8 bone count, one weight record per geometry vertex (1..4 influences, bones in range, weights > 0),
--             then clips "name\0, u8 frames, u16 ms, (frames + 1) * bones * 14 bytes" that add up to the entry size,
--             1 <= frames <= 255, no duplicate names, every quaternion normalized;
--   aliases ("@Other"), "<entry>#sockets" and "<entry>#units" side entries resolve and parse like CompanionRig;
--   the HQ / shop clips in CompanionRig.actions exist in every look; CinematicConfig.Clips is compared with the
--   baked clips (warnings only: the integrator owns that config).
-- Writes nothing. Exit code 1 on an error.
-- Usage, from the repository root:
--   lune run tools/blackline/companion-bake-check.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local UI = "src/client/UI/"
local LIMITS = {
	maxInfluences = 4,
	quaternionScale = 32000,
	quaternionTolerance = 0.002, -- |q| may differ from 1 by this much after i16 rounding
	defaultUnit = 3000,
	minUnit = 1000,
	maxVertices = 4000, -- phone budget per look (matches companion_bake.py TUNING.max_vertices)
	moduleWarnBytes = 400000, -- a generated module bigger than this is reported
	fps = 30,
}
local SOCKETS = {
	Mouth = true,
	AntlerTipL = true,
	AntlerTipR = true,
	TalonsL = true,
	TalonsR = true,
	RingL = true,
	RingR = true,
	Back = true,
	Head = true,
	Center = true,
}

local errors, warnings = 0, 0
local function fail(message: string)
	errors += 1
	print("ERROR " .. message)
end
local function warn(message: string)
	warnings += 1
	print("WARN  " .. message)
end

local function loadModule(path: string, env: { [string]: any }?): any
	return luau.load(fs.readFile(path), { debugName = path, environment = env or {} })()
end

-- base64 -> raw string (the same alphabet as EncodingService:Base64Decode).
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local lookup: { [number]: number } = {}
for i = 1, 64 do
	lookup[string.byte(ALPHABET, i)] = i - 1
end
local function base64(text: string): string
	assert(#text % 4 == 0, "base64 length is not a multiple of 4")
	local out = buffer.create(#text // 4 * 3)
	local n = 0
	for i = 1, #text, 4 do
		local a, b, c, d = string.byte(text, i, i + 3)
		local va, vb = lookup[a], lookup[b]
		local vc = if c == 61 then 0 else lookup[c]
		local vd = if d == 61 then 0 else lookup[d]
		assert(va and vb and vc and vd, "bad base64 character")
		local v = va * 262144 + vb * 4096 + vc * 64 + vd
		buffer.writeu8(out, n, v // 65536)
		n += 1
		if c ~= 61 then
			buffer.writeu8(out, n, (v // 256) % 256)
			n += 1
		end
		if d ~= 61 then
			buffer.writeu8(out, n, v % 256)
			n += 1
		end
	end
	return buffer.readstring(out, 0, n)
end
local function decode(value: string): buffer
	return buffer.fromstring(serde.decompress("zstd", base64(value)))
end

-- The same alias walk as StoreArt / CompanionRig (at most 4 hops).
local function resolve(encoded: { [string]: string }, key: string): string?
	for _ = 1, 4 do
		local value = encoded[key]
		if value == nil then
			return nil
		elseif string.sub(value, 1, 1) ~= "@" then
			return key
		end
		key = string.sub(value, 2)
	end
	return nil
end

local geometry: { [string]: string } = loadModule(UI .. "StoreGeometry.luau")
local clips: { [string]: string } = loadModule(UI .. "CompanionClips.luau")

local function sortedKeys(t: { [string]: any }): { string }
	local keys = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

-- Geometry: like StoreArt.model.
type Mesh = { vertices: number, triangles: number, bytes: number }
local meshes: { [string]: Mesh } = {}
for _, key in sortedKeys(geometry) do
	local value = geometry[key]
	if string.find(key, "#", 1, true) then
		fail(`StoreGeometry["{key}"]: side entries belong in CompanionClips`)
	elseif string.sub(value, 1, 1) == "@" then
		if not resolve(geometry, key) then
			fail(`StoreGeometry.{key}: alias {value} does not resolve`)
		end
	else
		local ok, data = pcall(decode, value)
		if not ok then
			fail(`StoreGeometry.{key}: {data}`)
			continue
		end
		local size = buffer.len(data)
		local n = buffer.readu16(data, 0)
		local rest = size - 2 - 6 * n
		if n == 0 or rest <= 0 or rest % 9 ~= 0 then
			fail(`StoreGeometry.{key}: {size} bytes do not hold {n} vertices and whole triangles`)
			continue
		end
		local triangles = rest // 9
		local bad = 0
		for t = 0, triangles - 1 do
			local p = 2 + 6 * n + 9 * t
			for k = 0, 2 do
				if buffer.readu16(data, p + 2 * k) >= n then
					bad += 1
				end
			end
		end
		if bad > 0 then
			fail(`StoreGeometry.{key}: {bad} triangle corners point past vertex {n - 1}`)
		end
		if n > LIMITS.maxVertices then
			warn(`StoreGeometry.{key}: {n} vertices is over the phone budget {LIMITS.maxVertices}`)
		end
		meshes[key] = { vertices = n, triangles = triangles, bytes = size }
	end
end

-- Side entries of CompanionClips, parsed like CompanionRig.parseSockets / parseUnits.
local function sideEntries(entry: string, count: number, names: { [string]: boolean })
	local sockets = clips[entry .. "#sockets"]
	if sockets then
		for _, item in string.split(sockets, ";") do
			local name, joint, x, y, z = string.match(item, "^(%w+)=(%d+):([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)$")
			local j = joint and tonumber(joint)
			if not (name and j and tonumber(x) and tonumber(y) and tonumber(z)) then
				fail(`CompanionClips["{entry}#sockets"]: "{item}" does not parse`)
			elseif not SOCKETS[name] then
				warn(`CompanionClips["{entry}#sockets"]: unknown socket {name}`)
			elseif j < 1 or j > count then
				fail(`CompanionClips["{entry}#sockets"]: {name} uses joint {j}, the rig has {count}`)
			end
		end
	end
	local units = clips[entry .. "#units"]
	if units then
		for _, item in string.split(units, ";") do
			local name, unit = string.match(item, "^([%w_]+)=(%d+)$")
			local u = unit and tonumber(unit)
			if not (name and u) then
				fail(`CompanionClips["{entry}#units"]: "{item}" does not parse`)
			elseif not names[name] then
				fail(`CompanionClips["{entry}#units"]: clip {name} is not in the entry`)
			elseif u < LIMITS.minUnit or u > LIMITS.defaultUnit then
				fail(`CompanionClips["{entry}#units"]: {name} unit {u} is outside {LIMITS.minUnit}..{LIMITS.defaultUnit}`)
			end
		end
	end
end

-- Clips: like CompanionRig.bind, for the vertex count of the geometry the entry is bound to.
type ClipInfo = { frames: number, ms: number }
type Rig = { bones: number, clips: { [string]: ClipInfo }, order: { string }, bytes: number }
local rigs: { [string]: Rig } = {}
local function checkRig(entry: string, vertices: number): Rig?
	if rigs[entry] then
		return rigs[entry]
	end
	local ok, data = pcall(decode, clips[entry])
	if not ok then
		fail(`CompanionClips.{entry}: {data}`)
		return nil
	end
	local size = buffer.len(data)
	local count = buffer.readu8(data, 0)
	if count == 0 then
		fail(`CompanionClips.{entry}: no bones`)
		return nil
	end
	local offset = 1
	local badWeights = 0
	for _ = 1, vertices do
		if offset >= size then
			fail(`CompanionClips.{entry}: the weights stop before vertex {vertices}`)
			return nil
		end
		local n = buffer.readu8(data, offset)
		offset += 1
		if n < 1 or n > LIMITS.maxInfluences then
			badWeights += 1
		end
		for _ = 1, n do
			if buffer.readu8(data, offset) >= count or buffer.readu8(data, offset + 1) == 0 then
				badWeights += 1
			end
			offset += 2
		end
	end
	if badWeights > 0 then
		fail(`CompanionClips.{entry}: {badWeights} bad weight records (influences 1..{LIMITS.maxInfluences}, bone < {count}, weight > 0)`)
	end
	local rig: Rig = { bones = count, clips = {}, order = {}, bytes = size }
	local badQuaternions, worst = 0, 0
	while offset < size do
		local start = offset
		while offset < size and buffer.readu8(data, offset) ~= 0 do
			offset += 1
		end
		if offset + 4 > size then
			fail(`CompanionClips.{entry}: clip header at byte {start} runs past the end`)
			return nil
		end
		local name = buffer.readstring(data, start, offset - start)
		local frames = buffer.readu8(data, offset + 1)
		local ms = buffer.readu16(data, offset + 2)
		local block = offset + 4
		local length = (frames + 1) * count * 14
		if name == "" or not string.match(name, "^[%w_]+$") then
			fail(`CompanionClips.{entry}: clip name "{name}" at byte {start}`)
		end
		if rig.clips[name] then
			fail(`CompanionClips.{entry}: clip {name} appears twice`)
		end
		if frames < 1 or frames > 255 then
			fail(`CompanionClips.{entry}/{name}: {frames} frames`)
		end
		if ms == 0 then
			fail(`CompanionClips.{entry}/{name}: zero length`)
		end
		if block + length > size then
			fail(`CompanionClips.{entry}/{name}: {length} bytes of samples run past the end ({block + length} > {size})`)
			return nil
		end
		for p = block, block + length - 14, 14 do
			local x = buffer.readi16(data, p + 6) / LIMITS.quaternionScale
			local y = buffer.readi16(data, p + 8) / LIMITS.quaternionScale
			local z = buffer.readi16(data, p + 10) / LIMITS.quaternionScale
			local w = buffer.readi16(data, p + 12) / LIMITS.quaternionScale
			local err = math.abs(math.sqrt(x * x + y * y + z * z + w * w) - 1)
			worst = math.max(worst, err)
			if err > LIMITS.quaternionTolerance then
				badQuaternions += 1
			end
		end
		rig.clips[name] = { frames = frames, ms = ms }
		table.insert(rig.order, name)
		offset = block + length
	end
	if offset ~= size then
		fail(`CompanionClips.{entry}: the layout ends at byte {offset}, the entry has {size}`)
	end
	if badQuaternions > 0 then
		fail(`CompanionClips.{entry}: {badQuaternions} quaternions are not normalized (worst |q| - 1 = {worst})`)
	end
	local names: { [string]: boolean } = {}
	for name in rig.clips do
		names[name] = true
	end
	sideEntries(entry, count, names)
	rigs[entry] = rig
	return rig
end

-- Every clips key is either an entry with geometry, an alias, or a side entry of an entry.
for _, key in sortedKeys(clips) do
	local base, side = string.match(key, "^([^#]+)#(.+)$")
	if base and side then
		if side ~= "sockets" and side ~= "units" then
			fail(`CompanionClips["{key}"]: unknown side entry`)
		elseif clips[base] == nil or string.sub(clips[base], 1, 1) == "@" then
			fail(`CompanionClips["{key}"]: {base} is not an entry with its own clips`)
		end
	elseif geometry[key] == nil then
		fail(`CompanionClips.{key}: no StoreGeometry entry with that name, so StoreArt never binds it`)
	elseif string.sub(clips[key], 1, 1) == "@" and not resolve(clips, key) then
		fail(`CompanionClips.{key}: alias {clips[key]} does not resolve`)
	end
end

-- Each look as StoreArt.model builds it: mesh from the geometry alias walk, rig from the clips alias walk.
type Look = { key: string, mesh: string, rig: string, info: Mesh, clips: Rig }
local looks: { [string]: Look } = {}
for _, key in sortedKeys(geometry) do
	local mesh = resolve(geometry, key)
	local rigKey = resolve(clips, key)
	local info = mesh and meshes[mesh]
	if not (mesh and info) then
		continue
	elseif not rigKey then
		fail(`{key}: geometry without clips (CompanionRig.bind would fail)`)
		continue
	end
	local rig = checkRig(rigKey, info.vertices)
	if rig then
		looks[key] = { key = key, mesh = mesh, rig = rigKey, info = info, clips = rig }
	end
end

-- The shop / HQ clips of CompanionRig.actions must exist in every look of that companion.
local rigSource = fs.readFile(UI .. "CompanionRig.luau")
local actionsBlock = string.match(rigSource, "Rig%.actions = (%b{})")
if not actionsBlock then
	fail("CompanionRig.luau: Rig.actions not found")
else
	for companion, body in string.gmatch(actionsBlock, "(%w+) = (%b{})") do
		for _, key in sortedKeys(looks) do
			if key == companion or string.match(key, "^" .. companion .. "_%w+$") then
				for label, clip in string.gmatch(body, '"([%w_]+)"%s*,%s*"([%w_]+)"') do
					if not looks[key].clips.clips[clip] then
						fail(`{key}: CompanionRig.actions {companion} {label} plays "{clip}", which is not baked`)
					end
				end
			end
		end
	end
end

-- CinematicConfig.Clips against the baked clips (frames = (ms * fps / 1000) + 1 at 30 fps).
local okConfig, config = pcall(loadModule, "src/shared/CinematicConfig.luau", table.clone(roblox) :: any)
if not okConfig then
	warn(`CinematicConfig.luau did not load: {config}`)
else
	for _, companion in sortedKeys(config.Clips) do
		for _, key in sortedKeys(looks) do
			if key ~= companion and not string.match(key, "^" .. companion .. "_%w+$") then
				continue
			end
			local missing = {}
			for _, clip in sortedKeys(config.Clips[companion]) do
				local want = config.Clips[companion][clip]
				local baked = looks[key].clips.clips[clip]
				if not baked then
					table.insert(missing, clip)
				else
					local frames = math.round(baked.ms * LIMITS.fps / 1000) + 1
					if frames ~= want.frames then
						warn(`{key}/{clip}: CinematicConfig says {want.frames} frames, the baked clip has {frames}`)
					end
				end
			end
			if #missing > 0 then
				warn(`{key}: CinematicConfig clips not baked (procedural fallback): {table.concat(missing, ", ")}`)
			end
		end
	end
end

-- Summary.
print(string.format("%-10s %-10s %-10s %6s %6s %5s %6s %8s %8s", "look", "mesh", "rig", "verts", "tris", "bones", "clips", "meshB", "rigB"))
for _, key in sortedKeys(looks) do
	local look = looks[key]
	print(
		string.format(
			"%-10s %-10s %-10s %6d %6d %5d %6d %8d %8d",
			key,
			look.mesh,
			look.rig,
			look.info.vertices,
			look.info.triangles,
			look.clips.bones,
			#look.clips.order,
			look.info.bytes,
			look.clips.bytes
		)
	)
end
for _, name in { "StoreGeometry.luau", "CompanionClips.luau" } do
	local bytes = #fs.readFile(UI .. name)
	print(string.format("%s: %d bytes", name, bytes))
	if bytes > LIMITS.moduleWarnBytes then
		warn(`{name} is {bytes} bytes (over {LIMITS.moduleWarnBytes})`)
	end
end
print(string.format("companion-bake-check: %d looks, %d errors, %d warnings", #sortedKeys(looks), errors, warnings))
process.exit(if errors == 0 then 0 else 1)
