--!strict
-- Lune port of tools/blackline/anim2luau.mjs, for machines without Node. Converts each authored clip
-- (blackline/assets/anim/<id>/<id>.anim.json) into the Luau data module the client's PowerAnimPlayer
-- plays, src/shared/Weapons/AnimData/<id>.luau, in the same format and with the same checks.
--
--   lune run tools/blackline/anim2luau.luau                  -- convert every clip that is present
--   lune run tools/blackline/anim2luau.luau creator_slash    -- only these
--
-- Run from the repo root. Input and output are documented in anim2luau.mjs. Clips listed in LOOSE are
-- not melee powers (PowerAnimPlayer.playClip plays them by id): they skip the Powers.luau windup check.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local ANIM_DIR = "blackline/assets/anim"
local OUT_DIR = "src/shared/Weapons/AnimData"
local POWERS_FILE = "src/shared/Weapons/Powers.luau"
local MAX_MODULE_BYTES = 200 * 1024
local LOOSE = { creator_slash = "CreatorConfig.Slash.SwingClip" }
local R15_JOINTS = {
	"Root", "Waist", "Neck",
	"RightShoulder", "RightElbow", "RightWrist",
	"LeftShoulder", "LeftElbow", "LeftWrist",
	"RightHip", "RightKnee", "RightAnkle",
	"LeftHip", "LeftKnee", "LeftAnkle",
}
local IDENTITY7 = { 0, 0, 0, 0, 0, 0, 1 }

local only: { [string]: boolean } = {}
local onlyCount = 0
for _, a in process.args do
	only[a] = true
	onlyCount += 1
end

local function num(v: number): string
	if v ~= v or v == math.huge or v == -math.huge then
		return "0"
	end
	local r = math.floor(v * 1e4 + 0.5) / 1e4
	if r == 0 then
		return "0"
	end
	return tostring(r)
end

local function key(k: string): string
	if string.match(k, "^[%a_][%w_]*$") then
		return k
	end
	return "[" .. string.format("%q", k) .. "]"
end

local function flat(values: { number }): string
	local parts = table.create(#values)
	for i, v in values do
		parts[i] = num(v)
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

local function isVec(v: any, n: number): boolean
	if typeof(v) ~= "table" or #v ~= n then
		return false
	end
	for i = 1, n do
		local x = v[i]
		if typeof(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge then
			return false
		end
	end
	return true
end

local function normQuat(v: { number }, prev: { number }?): { number }
	local out = table.clone(v)
	local len = math.sqrt(out[4] ^ 2 + out[5] ^ 2 + out[6] ^ 2 + out[7] ^ 2)
	if len < 1e-6 then
		out[4], out[5], out[6], out[7] = 0, 0, 0, 1
	else
		for i = 4, 7 do
			out[i] /= len
		end
	end
	if prev then
		local dot = out[4] * prev[4] + out[5] * prev[5] + out[6] * prev[6] + out[7] * prev[7]
		if dot < 0 then
			for i = 4, 7 do
				out[i] = -out[i]
			end
		end
	end
	return out
end

-- One track from every sample; get(sample) gives the raw value or nil. A missing value repeats the
-- previous one (the first present one before that); nil when no sample has the track.
local function track(samples: { any }, size: number, get: (any) -> any, problems: { string }, label: string): { { number } }?
	local first: any = nil
	for _, s in samples do
		local v = get(s)
		if v ~= nil then
			first = v
			break
		end
	end
	if first == nil then
		return nil
	end
	local values = {}
	local prev: { number }? = nil
	for _, s in samples do
		local v = get(s)
		if v ~= nil and not isVec(v, size) then
			table.insert(problems, `{label} at t={s.t} is not {size} finite numbers`)
			v = nil
		end
		if v == nil then
			v = prev or first
		end
		if not isVec(v, size) then
			v = if size == 7 then IDENTITY7 else { 0, 0, 0 }
		end
		if size == 7 then
			v = normQuat(v, prev)
		end
		table.insert(values, v)
		prev = v
	end
	return values
end

local function flatten(values: { { number } }): { number }
	local out = {}
	for _, v in values do
		for _, x in v do
			table.insert(out, x)
		end
	end
	return out
end

local function sortedKeys(t: { [string]: any }): { string }
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

type Written = { cues: { [string]: number }, bytes: number }
local written: { [string]: Written } = {}

local function convert(id: string, file: string)
	local clip = serde.decode("json", fs.readFile(file))
	local problems: { string } = {}
	local samples = {}
	for _, s in (if typeof(clip.samples) == "table" then clip.samples else {}) do
		if typeof(s) == "table" and typeof(s.t) == "number" and s.t == s.t then
			table.insert(samples, s)
		end
	end
	if #samples < 2 then
		error(`{file}: needs at least two samples with a numeric t`)
	end
	table.sort(samples, function(a, b)
		return a.t < b.t
	end)
	local unique = {}
	for _, s in samples do
		local last = unique[#unique]
		if last and math.abs(last.t - s.t) < 1e-6 then
			unique[#unique] = s
		else
			table.insert(unique, s)
		end
	end
	local times = {}
	for i, s in unique do
		times[i] = s.t
	end
	local duration = if typeof(clip.duration) == "number" and clip.duration > 0 then clip.duration else times[#times]
	local cues: { [string]: number } = {}
	for k, v in (if typeof(clip.cues) == "table" then clip.cues else {}) do
		if typeof(v) == "number" then
			cues[k] = v
		end
	end
	local impact: number? = nil
	for _, v in { cues.Impact, clip.contactSeconds, cues.DashStart, cues.Hit } do
		if typeof(v) == "number" and v == v then
			impact = v
			break
		end
	end
	if impact == nil then
		table.insert(problems, "no cues.Impact (the player then lands the clip end-relative)")
	else
		cues.Impact = impact
	end
	if cues.End == nil then
		cues.End = duration
	end

	local jointNames: { string } = table.clone(R15_JOINTS)
	local seen: { [string]: boolean } = {}
	for _, n in jointNames do
		seen[n] = true
	end
	for _, s in unique do
		if typeof(s.joints) == "table" then
			for _, n in sortedKeys(s.joints) do
				if not seen[n] then
					seen[n] = true
					table.insert(jointNames, n)
				end
			end
		end
	end
	local joints: { { name: string, values: { { number } } } } = {}
	for _, name in jointNames do
		local values = track(unique, 7, function(s)
			return if typeof(s.joints) == "table" then s.joints[name] else nil
		end, problems, "joints." .. name)
		if values then
			table.insert(joints, { name = name, values = values })
		end
	end
	local weapon = track(unique, 7, function(s)
		return s.weapon
	end, problems, "weapon")
	local partNames: { [string]: boolean } = {}
	for _, s in unique do
		if typeof(s.parts) == "table" then
			for n in s.parts do
				partNames[n] = true
			end
		end
	end
	local parts: { { name: string, values: { { number } } } } = {}
	for _, name in sortedKeys(partNames) do
		local values = {}
		for _, s in unique do
			local v = if typeof(s.parts) == "table" then s.parts[name] else nil
			table.insert(values, if isVec(v, 3) then v else { 0, 0, 0 })
		end
		table.insert(parts, { name = name, values = values })
	end
	local fpNames: { [string]: boolean } = {}
	for _, s in unique do
		if typeof(s.fp) == "table" then
			for n in s.fp do
				fpNames[n] = true
			end
		end
	end
	local fp: { { name: string, values: { { number } } } } = {}
	for _, name in sortedKeys(fpNames) do
		local first: any = nil
		for _, s in unique do
			if typeof(s.fp) == "table" and s.fp[name] ~= nil then
				first = s.fp[name]
				break
			end
		end
		local size = if isVec(first, 3) then 3 else 7
		local values = track(unique, size, function(s)
			return if typeof(s.fp) == "table" then s.fp[name] else nil
		end, problems, "fp." .. name)
		if values then
			table.insert(fp, { name = name, values = values })
		end
	end

	local cueOrder = { "Windup", "Impact", "Recover", "End" }
	local cueSeen: { [string]: boolean } = {}
	local cueParts = {}
	for _, k in cueOrder do
		if cues[k] ~= nil then
			cueSeen[k] = true
			table.insert(cueParts, `{key(k)} = {num(cues[k])}`)
		end
	end
	for _, k in sortedKeys(cues) do
		if not cueSeen[k] then
			table.insert(cueParts, `{key(k)} = {num(cues[k])}`)
		end
	end

	local lines = {
		"--!strict",
		`-- GENERATED by tools/blackline/anim2luau.luau from {file}. Do not edit; re-run the tool.`,
		"-- Roblox axes, studs. CFrame tracks: 7 numbers per sample (x, y, z, qX, qY, qZ, qW); part tracks: 3.",
		"-- joints = Motor6D.Transform; weapon = Grip relative to UpperTorso; fp = camera space before Config.Viewmodel.Scale.",
		"-- stylua: ignore",
		"return {",
		`\tid = {string.format("%q", id)},`,
		`\tpower = {string.format("%q", if typeof(clip.power) == "string" then clip.power else id)},`,
	}
	if typeof(clip.weapon) == "string" then
		table.insert(lines, `\tweaponId = {string.format("%q", clip.weapon)},`)
	end
	table.insert(lines, `\tfps = {num(if typeof(clip.fps) == "number" then clip.fps else 30)},`)
	table.insert(lines, `\tduration = {num(duration)},`)
	table.insert(lines, `\tcues = \{ {table.concat(cueParts, ", ")} },`)
	table.insert(lines, `\ttimes = {flat(times)},`)
	table.insert(lines, "\tjoints = {")
	for _, j in joints do
		table.insert(lines, `\t\t{key(j.name)} = {flat(flatten(j.values))},`)
	end
	table.insert(lines, "\t},")
	if weapon then
		table.insert(lines, `\tweapon = {flat(flatten(weapon))},`)
	end
	if #parts > 0 then
		table.insert(lines, "\tparts = {")
		for _, p in parts do
			table.insert(lines, `\t\t{key(p.name)} = {flat(flatten(p.values))},`)
		end
		table.insert(lines, "\t},")
	end
	if #fp > 0 then
		table.insert(lines, "\tfp = {")
		for _, p in fp do
			table.insert(lines, `\t\t{key(p.name)} = {flat(flatten(p.values))},`)
		end
		table.insert(lines, "\t},")
	end
	table.insert(lines, "} :: any")
	local source = table.concat(lines, "\n") .. "\n"
	fs.writeFile(`{OUT_DIR}/{id}.luau`, source)
	if #source > MAX_MODULE_BYTES then
		table.insert(problems, `module is {#source} bytes (over {MAX_MODULE_BYTES}); thin the samples or split the tracks`)
	end
	written[id] = { cues = cues, bytes = #source }
	local fpList = {}
	for _, p in fp do
		table.insert(fpList, p.name)
	end
	print(
		`anim {id}: {#times} samples, {num(duration)} s, Impact {if impact then num(impact) else "?"} s | joints {#joints}`
			.. (if weapon then " | weapon" else "")
			.. (if #fp > 0 then " | fp " .. table.concat(fpList, ", ") else "")
	)
	for _, p in problems do
		print(`  warning ({id}): {p}`)
	end
end

if not fs.isDir(OUT_DIR) then
	fs.writeDir(OUT_DIR)
end
local count, failed = 0, 0
if fs.isDir(ANIM_DIR) then
	local ids = fs.readDir(ANIM_DIR)
	table.sort(ids)
	for _, id in ids do
		local file = `{ANIM_DIR}/{id}/{id}.anim.json`
		if (onlyCount == 0 or only[id]) and fs.isFile(file) then
			local ok, err = pcall(convert, id, file)
			if ok then
				count += 1
			else
				failed += 1
				print(`anim {id}: FAILED: {err}`)
			end
		end
	end
end
for id in only do
	if not fs.isFile(`{ANIM_DIR}/{id}/{id}.anim.json`) then
		print(`anim {id}: no {id}.anim.json yet`)
	end
end
print(`{count} anim module(s) written to {OUT_DIR}` .. (if failed > 0 then `, {failed} failed` else ""))

-- Cross-check against the server timing in Powers.luau (the server is the truth: report, never patch).
local mismatches = 0
if fs.isFile(POWERS_FILE) then
	local src = fs.readFile(POWERS_FILE)
	local start = string.find(src, "local defs", 1, true)
	local stop = if start then string.find(src, "\n}", start, true) else nil
	local block = if start and stop then string.sub(src, start, stop) else ""
	local function field(body: string, name: string): number?
		local v = string.match(body, "%f[%w_]" .. name .. "%s*=%s*(%-?[%d%.]+)")
		return if v then tonumber(v) else nil
	end
	local defIds: { [string]: boolean } = {}
	for id, body in string.gmatch(block, "\n\t([%a_][%w_]*) = (%b{})") do
		defIds[id] = true
		local info = written[id]
		if info then
			local windup = field(body, "windup")
			local issue = if windup == nil
				then "Powers.luau has no windup"
				elseif math.abs((info.cues.Impact or -1) - windup) >= 1e-3 then `clip Impact {info.cues.Impact} != server windup {windup}`
				else nil
			if issue then
				mismatches += 1
			end
			print(`check {id}: {issue and "MISMATCH " .. issue or `Impact {info.cues.Impact} = windup {windup}`} ({info.bytes} bytes)`)
		end
	end
	for id, info in written do
		if LOOSE[id] then
			print(`check {id}: loose clip ({LOOSE[id]}), Impact {info.cues.Impact} ({info.bytes} bytes)`)
		elseif not defIds[id] then
			print(`check {id}: clip has no power def in Powers.luau (never played)`)
		end
	end
end
if failed > 0 or mismatches > 0 then
	process.exit(1)
end
