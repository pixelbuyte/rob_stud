--!strict
-- Stand-in rigs used until an asset's Blender mesh is imported into
-- ReplicatedStorage.BlacklineAssets. They follow docs/blackline/ASSET_CONTRACT.md exactly:
-- Blender space (studs, Z up, front -Y, right -X), origin at the Grip, the same part names,
-- pivots and sockets as the real assets. So the gameplay and rig code never has to care
-- whether it is holding a proxy or the finished mesh.

export type Vec = { number }

export type PartInfo = {
	pivot: Vec,
	bboxMin: Vec,
	bboxMax: Vec,
	glowColor: Vec?,
	tris: number?,
}

export type Box = {
	part: string,
	min: Vec,
	max: Vec,
	color: Vec,
	neon: boolean?,
}

export type RigData = {
	id: string,
	kind: string,
	parts: { [string]: PartInfo },
	sockets: { [string]: Vec },
	palette: { [string]: Vec }?,
	skins: { any }?,
	proxyBoxes: { Box }?,
}

local GRAPHITE: Vec = { 43, 45, 49 }
local BLACK: Vec = { 30, 31, 35 }
local WHITE: Vec = { 232, 229, 222 }
local ORANGE: Vec = { 255, 122, 26 }
local RED: Vec = { 168, 44, 40 }
local OLIVE: Vec = { 92, 99, 64 }
local VIOLET: Vec = { 160, 70, 255 }

type FirearmSpec = {
	id: string,
	kind: string,
	muzzleY: number,
	recvFrontY: number,
	recvBackY: number,
	stockBackY: number,
	recvTop: number,
	barrelLo: number,
	barrelHi: number,
	halfW: number,
	stockLo: number,
	stockHi: number,
	magY: number,
	magDepth: number,
	magTop: number,
	magHalfLen: number,
	support: Vec,
	sightY: number,
	sightZ: number,
	scope: boolean?,
	slide: boolean?,
	pump: boolean?,
	primary: Vec,
	secondary: Vec,
	accent: Vec,
}

local function bounds(boxes: { Box }, part: string): (Vec, Vec)
	local lo = { math.huge, math.huge, math.huge }
	local hi = { -math.huge, -math.huge, -math.huge }
	for _, box in boxes do
		if box.part == part then
			for i = 1, 3 do
				lo[i] = math.min(lo[i], box.min[i], box.max[i])
				hi[i] = math.max(hi[i], box.min[i], box.max[i])
			end
		end
	end
	return lo, hi
end

local function finish(id: string, kind: string, boxes: { Box }, pivots: { [string]: Vec }, sockets: { [string]: Vec }, glow: Vec): RigData
	local parts: { [string]: PartInfo } = {}
	for name, pivot in pivots do
		local lo, hi = bounds(boxes, name)
		parts[name] = { pivot = pivot, bboxMin = lo, bboxMax = hi, glowColor = if name == "Glow" then glow else nil }
	end
	return { id = id, kind = kind, parts = parts, sockets = sockets, proxyBoxes = boxes }
end

local GRIP_LIFT = 0.16 -- receiver bottom sits this far above the Grip socket

local function firearm(s: FirearmSpec): RigData
	local w = s.halfW
	local boxes: { Box } = {}
	local function add(part: string, min: Vec, max: Vec, color: Vec, neon: boolean?)
		table.insert(boxes, {
			part = part,
			min = { min[1], min[2], min[3] + GRIP_LIFT },
			max = { max[1], max[2], max[3] + GRIP_LIFT },
			color = color,
			neon = neon,
		})
	end
	local function lift(v: Vec): Vec
		return { v[1], v[2], v[3] + GRIP_LIFT }
	end
	local recvSplit = if s.slide then s.recvTop * 0.5 else s.recvTop
	-- Body: receiver, top panel, barrel block, muzzle cap, stock, grip, sight
	add("Body", { -w, s.recvFrontY, 0 }, { w, s.recvBackY, recvSplit }, s.primary)
	if not s.slide then
		add("Body", { -w * 0.9, s.recvFrontY + 0.1, s.recvTop }, { w * 0.9, s.recvBackY - 0.25, s.recvTop + 0.06 }, s.secondary)
	end
	add("Body", { -w * 0.82, s.muzzleY, s.barrelLo }, { w * 0.82, s.recvFrontY, s.barrelHi }, s.primary)
	add("Body", { -w * 0.88, s.muzzleY - 0.06, s.barrelLo - 0.02 }, { w * 0.88, s.muzzleY + 0.14, s.barrelHi + 0.02 }, s.accent)
	if s.stockBackY > s.recvBackY + 0.05 then
		add("Body", { -w * 0.75, s.recvBackY, s.stockLo }, { w * 0.75, s.stockBackY, s.stockHi }, s.primary)
		add("Body", { -w * 0.78, s.stockBackY - 0.12, s.stockLo }, { w * 0.78, s.stockBackY, s.stockHi }, s.secondary)
	end
	add("Body", { -w * 0.7, -0.14, -0.62 }, { w * 0.7, 0.16, 0.02 }, s.primary) -- grip: hangs from the receiver
	if s.scope then
		add("Body", { -w * 0.7, s.sightY - 0.38, s.recvTop }, { w * 0.7, s.sightY + 0.3, s.sightZ + 0.12 }, BLACK)
		add("Glow", { -w * 0.5, s.sightY - 0.4, s.sightZ - 0.08 }, { w * 0.5, s.sightY - 0.37, s.sightZ + 0.08 }, s.accent, true)
	else
		add("Body", { -w * 0.55, s.sightY - 0.18, s.recvTop }, { w * 0.55, s.sightY + 0.16, s.sightZ + 0.04 }, BLACK)
	end
	-- Moving parts
	add("Mag", { -w * 0.62, s.magY - s.magHalfLen, s.magTop - s.magDepth }, { w * 0.62, s.magY + s.magHalfLen, s.magTop }, s.secondary)
	add("Glow", { w, s.recvFrontY + 0.15, recvSplit * 0.45 }, { w + 0.02, s.recvBackY - 0.15, recvSplit * 0.6 }, s.accent, true)
	add("Glow", { -w - 0.02, s.recvFrontY + 0.15, recvSplit * 0.45 }, { -w, s.recvBackY - 0.15, recvSplit * 0.6 }, s.accent, true)
	local pivots: { [string]: Vec } = {
		Body = { 0, 0, 0 },
		Mag = lift({ 0, s.magY, s.magTop }),
		Glow = { 0, 0, 0 },
	}
	if s.slide then
		add("Slide", { -w * 0.96, s.recvFrontY - 0.02, recvSplit }, { w * 0.96, s.recvBackY, s.recvTop }, s.secondary)
		pivots.Slide = lift({ 0, s.recvBackY, recvSplit })
	else
		add("Bolt", { -w - 0.09, -0.52, s.recvTop * 0.62 }, { -w, -0.34, s.recvTop * 0.86 }, s.accent)
		pivots.Bolt = lift({ -w, -0.43, s.recvTop * 0.74 })
	end
	if s.pump then
		local y = s.support[2]
		add("Pump", { -w * 0.92, y - 0.32, s.barrelLo - 0.16 }, { w * 0.92, y + 0.32, s.barrelLo + 0.04 }, s.secondary)
		pivots.Pump = lift({ 0, y, s.barrelLo - 0.06 })
	end
	local sockets: { [string]: Vec } = {
		Grip = { 0, 0, 0 },
		Support = lift(s.support),
		Muzzle = lift({ 0, s.muzzleY - 0.08, (s.barrelLo + s.barrelHi) / 2 }),
		-- Just above the sight block, so ADS looks over it like iron sights (the real optics are open frames).
		Sight = lift({ 0, s.sightY, if s.scope then s.sightZ + 0.2 else s.sightZ + 0.1 }),
		MagWell = lift({ 0, s.magY, s.magTop }),
		Eject = lift({ -w, -0.35, s.recvTop * 0.75 }),
		Charm = lift({ w * 0.9, math.max(s.recvBackY, s.stockBackY) - 0.08, -0.1 }),
		Back = lift({ 0, 0.3, 0.2 }),
	}
	return finish(s.id, s.kind, boxes, pivots, sockets, s.accent)
end

-- Field Medkit pouch, matching blackline/assets/gadgets/field_medkit/field_medkit.rig.json until
-- the Gear lane's mesh is imported: Grip in the middle of the underside, the Flap (and the Glow
-- cross riding on it) hinged along the back top edge, Core at the pouch centre, Back on the clip.
local function medkit(): RigData
	local olive: Vec = { 92, 99, 64 }
	local oliveDark: Vec = { 62, 68, 48 }
	local glow: Vec = { 80, 230, 150 }
	local boxes: { Box } = {}
	local function add(part: string, min: Vec, max: Vec, color: Vec, neon: boolean?)
		table.insert(boxes, { part = part, min = min, max = max, color = color, neon = neon })
	end
	add("Body", { -0.42, -0.18, 0.01 }, { 0.42, 0.23, 0.62 }, olive)
	add("Body", { -0.434, -0.19, 0.08 }, { -0.42, 0.2, 0.5 }, oliveDark) -- side straps
	add("Body", { 0.42, -0.19, 0.08 }, { 0.434, 0.2, 0.5 }, oliveDark)
	add("Flap", { -0.435, -0.211, 0.62 }, { 0.435, 0.18, 0.7 }, oliveDark) -- over the top
	add("Flap", { -0.435, -0.211, 0.16 }, { 0.435, -0.18, 0.62 }, oliveDark) -- down the front
	add("Glow", { -0.03, -0.225, 0.47 }, { 0.03, -0.211, 0.67 }, glow, true) -- the cross
	add("Glow", { -0.085, -0.225, 0.54 }, { 0.085, -0.211, 0.6 }, glow, true)
	local hinge: Vec = { 0, 0.165, 0.66 }
	local sockets: { [string]: Vec } = {
		Grip = { 0, 0, 0 },
		Core = { 0, 0, 0.34 },
		Back = { 0, 0.23, 0.27 },
	}
	return finish("field_medkit", "medkit", boxes, { Body = { 0, 0, 0 }, Flap = hinge, Glow = hinge }, sockets, glow)
end

type BladeSpec = {
	id: string,
	bladeLen: number,
	curve: number, -- how far the blade climbs (karambit hook), studs
	ring: boolean,
	primary: Vec,
	blade: Vec,
	glow: Vec,
}

local function blade(s: BladeSpec): RigData
	local boxes: { Box } = {}
	local function add(part: string, min: Vec, max: Vec, color: Vec, neon: boolean?)
		table.insert(boxes, { part = part, min = min, max = max, color = color, neon = neon })
	end
	add("Body", { -0.08, -0.2, -0.1 }, { 0.08, 0.24, 0.1 }, s.primary)
	add("Body", { -0.1, -0.28, -0.15 }, { 0.1, -0.2, 0.15 }, BLACK)
	local tipY = -0.28 - s.bladeLen
	add("Body", { -0.03, tipY + 0.12, -0.07 }, { 0.03, -0.28, 0.12 }, s.blade)
	add("Body", { -0.025, tipY, -0.02 + s.curve }, { 0.025, tipY + 0.14, 0.1 + s.curve }, s.blade)
	if s.ring then
		add("Body", { -0.06, 0.24, -0.14 }, { 0.06, 0.48, 0.14 }, s.primary)
	end
	add("Glow", { -0.035, tipY + 0.25, -0.09 }, { 0.035, -0.36, -0.07 }, s.glow, true)
	local sockets: { [string]: Vec } = {
		Grip = { 0, 0, 0 },
		Tip = { 0, tipY - 0.02, 0.05 + s.curve },
		Back = { 0, 0, 0.2 },
	}
	return finish(s.id, "melee", boxes, { Body = { 0, 0, 0 }, Glow = { 0, 0, 0 } }, sockets, s.glow)
end

local rigs: { [string]: RigData } = {
	ar47_vandal = firearm({
		id = "ar47_vandal",
		kind = "rifle",
		muzzleY = -2.25,
		recvFrontY = -1,
		recvBackY = 0.45,
		stockBackY = 1,
		recvTop = 0.48,
		barrelLo = 0.05,
		barrelHi = 0.36,
		halfW = 0.15,
		stockLo = -0.18,
		stockHi = 0.42,
		magY = -0.62,
		magDepth = 0.78,
		magTop = 0,
		magHalfLen = 0.15,
		support = { 0, -1.45, 0.02 },
		sightY = -0.3,
		sightZ = 0.66,
		primary = GRAPHITE,
		secondary = RED,
		accent = ORANGE,
	}),
	r90_striker = firearm({
		id = "r90_striker",
		kind = "rifle",
		muzzleY = -1.95,
		recvFrontY = -0.75,
		recvBackY = 0.4,
		stockBackY = 0.95,
		recvTop = 0.56,
		barrelLo = 0.08,
		barrelHi = 0.46,
		halfW = 0.17,
		stockLo = -0.15,
		stockHi = 0.5,
		magY = -0.45,
		magDepth = 0.6,
		magTop = 0,
		magHalfLen = 0.14,
		support = { 0, -1.2, 0.04 },
		sightY = -0.2,
		sightZ = 0.78,
		primary = BLACK,
		secondary = WHITE,
		accent = ORANGE,
	}),
	sg12_breaker = firearm({
		id = "sg12_breaker",
		kind = "shotgun",
		muzzleY = -1.95,
		recvFrontY = -0.8,
		recvBackY = 0.45,
		stockBackY = 0.85,
		recvTop = 0.55,
		barrelLo = 0,
		barrelHi = 0.55,
		halfW = 0.2,
		stockLo = 0.05,
		stockHi = 0.5,
		magY = -0.55,
		magDepth = 0.45,
		magTop = 0,
		magHalfLen = 0.16,
		support = { 0, -1.25, -0.12 },
		sightY = -0.15,
		sightZ = 0.7,
		pump = true,
		primary = BLACK,
		secondary = WHITE,
		accent = ORANGE,
	}),
	dmr14_hunter = firearm({
		id = "dmr14_hunter",
		kind = "marksman",
		muzzleY = -2.75,
		recvFrontY = -1.2,
		recvBackY = 0.5,
		stockBackY = 1.15,
		recvTop = 0.46,
		barrelLo = 0.08,
		barrelHi = 0.34,
		halfW = 0.14,
		stockLo = -0.25,
		stockHi = 0.45,
		magY = -0.6,
		magDepth = 0.55,
		magTop = 0,
		magHalfLen = 0.14,
		support = { 0, -1.6, 0.05 },
		sightY = -0.35,
		sightZ = 0.78,
		scope = true,
		primary = OLIVE,
		secondary = BLACK,
		accent = ORANGE,
	}),
	titan12 = firearm({
		id = "titan12",
		kind = "sidearm",
		muzzleY = -1,
		recvFrontY = -0.95,
		recvBackY = 0.35,
		stockBackY = 0.35,
		recvTop = 0.42,
		barrelLo = 0.06,
		barrelHi = 0.36,
		halfW = 0.14,
		stockLo = 0,
		stockHi = 0,
		magY = 0.01,
		magDepth = 0.5,
		magTop = -0.1,
		magHalfLen = 0.12,
		support = { 0.18, 0.06, -0.34 },
		sightY = 0.15,
		sightZ = 0.5,
		slide = true,
		primary = WHITE,
		secondary = BLACK,
		accent = ORANGE,
	}),
	shadow_tanto = blade({
		id = "shadow_tanto",
		bladeLen = 0.78,
		curve = 0,
		ring = false,
		primary = BLACK,
		blade = GRAPHITE,
		glow = ORANGE,
	}),
	phantom_karambit = blade({
		id = "phantom_karambit",
		bladeLen = 0.55,
		curve = 0.22,
		ring = true,
		primary = BLACK,
		blade = GRAPHITE,
		glow = VIOLET,
	}),
	field_medkit = medkit(),
}

local ProxyRigs = {}

function ProxyRigs.get(asset: string): RigData?
	return rigs[asset]
end

return ProxyRigs
