--!strict
-- [RoofGnawer] [DragonV2] Placeholder model for the encounter dragon. RoofGnawerSystem builds one per round.
--   variant "default": the Monastery Roof Gnawer, a winged stone gargoyle-dragon (grey body, bat wings,
--                      purple eyes, a leather saddle). VisualKit "roof_gnawer".
--   variant "basalt":  the Ashwater Ash Dragon: dark basalt scales with glowing ember seams, horns and a
--                      spiked spine, wings with red membranes, yellow eyes. VisualKit "ash_dragon".
-- Colours and kits: DragonConfig.Variants (src/shared/Encounters/DragonConfig.luau).
--
-- Layout (pivot = Root = the ground point under the belly, facing -Z / LookVector):
--   Root        anchored, invisible, PrimaryPart. Every visual part hangs off it through Motor6Ds, so
--               the client can animate them (Motor6D.Transform is local): "BodyJoint" (Root -> Torso,
--               crouch), "NeckJoint" (Torso -> Head, flame windup), "WingLJoint" / "WingRJoint" (wings).
--   Visual      Model holding every visual part: CanQuery / CanCollide / CanTouch off, Massless.
--               The root model carries VisualKit (per variant) and Variant. If
--               ServerStorage.CrosswireCreatures has a Model with the VisualKit name, it replaces the
--               placeholder visuals (scaled to the variant's kitLength, its loose parts welded to Root at its
--               pivot; joints inside it, such as a rig's Motor6Ds or bones, are kept).
--               Named visual parts the client may use: Head (Attachment "Mouth", PointLight "EyeGlow"; the
--               imported path builds an invisible welded Head at the head bones), Throat (placeholder only:
--               Neon, PointLight "ThroatGlow", disabled: light it while ExposedUntil > now).
--   Hitbox, HitboxHead, HitboxThroat   anchored, invisible, CanQuery on: the only parts shots can hit.
--               HitboxThroat is the weak spot (DragonConfig.Wild.ThroatMultiplier while exposed). Imported
--               kit: fitted to its bones (tripo::Spine_0/1, Head_0..n), else placeholder numbers.
--   Seat        anchored Seat on the back (the visible saddle). Only the server seats a rider (CanTouch off).
--               Has an Attachment "Saddle" for the billboard.
--   ClaimPoint  anchored invisible part at standing-root height under the saddle: the claim prompt and the
--               server's claim distances use it.
--   Attributes  BodyLength, SizeFactor, MouthOffset (pivot-local) - see DragonConfig.Size.
-- Nothing in the model collides with players.

local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local DragonConfig = require(Shared.Encounters.DragonConfig)

local RoofGnawerModel = {}

local CFG = Config.RoofGnawer

type Look = DragonConfig.Variant

local function basePart(
	name: string,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	className: string?
): BasePart
	local p = Instance.new((className or "Part") :: any) :: BasePart
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function weld(part0: BasePart, part1: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = part0
	w.Part1 = part1
	w.Parent = part1
end

local function motor(name: string, part0: BasePart, part1: BasePart, c0: CFrame): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = CFrame.identity
	m.Parent = part0
	return m
end

-- A part placed at `offset` from `anchor` (in the anchor's space) and welded to it.
local function attach(
	anchor: BasePart,
	name: string,
	size: Vector3,
	offset: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	className: string?
): BasePart
	local p = basePart(name, size, color, material, parent, className)
	p.CFrame = anchor.CFrame * offset
	weld(anchor, p)
	return p
end

-- A glowing ember seam (basalt): thin neon strip, no shadow.
local function seam(anchor: BasePart, name: string, size: Vector3, offset: CFrame, look: Look, parent: Instance)
	local color = look.seamColor
	if color == nil then
		return
	end
	local p = attach(anchor, name, size, offset, color, Enum.Material.Neon, parent)
	p.CastShadow = false
end

local function wing(torso: BasePart, side: number, visual: Instance, look: Look)
	local bone = look.wingColor
	local skin = look.membraneColor
	local mat = look.material
	local name = if side < 0 then "WingL" else "WingR"
	local rootPart = basePart(name, Vector3.new(0.8, 0.8, 0.8), bone, mat, visual)
	rootPart.CFrame = torso.CFrame * CFrame.new(1.7 * side, 1.3, -1.2)
	motor(name .. "Joint", torso, rootPart, CFrame.new(1.7 * side, 1.3, -1.2))
	-- Arm bone out to the side, membrane behind it, three finger spars.
	attach(
		rootPart,
		name .. "_Arm",
		Vector3.new(7, 0.45, 0.55),
		CFrame.new(3.4 * side, 0.6, 0) * CFrame.Angles(0, 0, math.rad(12) * side),
		bone,
		mat,
		visual
	)
	local membrane = attach(
		rootPart,
		name .. "_Membrane",
		Vector3.new(6.6, 0.12, 4.2),
		CFrame.new(3.6 * side, 0.45, 2.1) * CFrame.Angles(0, 0, math.rad(12) * side),
		skin,
		Enum.Material.Fabric,
		visual
	)
	if look.seamColor then
		membrane.Transparency = 0.05
		-- Ember line along the leading bone.
		seam(
			rootPart,
			name .. "_Seam",
			Vector3.new(6.4, 0.1, 0.14),
			CFrame.new(3.4 * side, 0.86, 0.12) * CFrame.Angles(0, 0, math.rad(12) * side),
			look,
			visual
		)
	end
	attach(
		rootPart,
		name .. "_Tip",
		Vector3.new(0.4, 0.4, 5),
		CFrame.new(6.9 * side, 1.3, 2.2) * CFrame.Angles(math.rad(-8), 0, 0),
		bone,
		mat,
		visual
	)
	for i = 1, 3 do
		local x = (1.6 + i * 1.6) * side
		attach(
			rootPart,
			name .. "_Spar" .. i,
			Vector3.new(0.22, 0.22, 4.3),
			CFrame.new(x, 0.35 + i * 0.25, 2.2),
			bone,
			mat,
			visual
		)
	end
	if look.hornColor then
		-- A hooked claw at the wing's wrist.
		attach(
			rootPart,
			name .. "_Thumb",
			Vector3.new(0.25, 0.7, 0.6),
			CFrame.new(6.9 * side, 1.7, -0.3) * CFrame.Angles(math.rad(-30), 0, 0),
			look.hornColor,
			mat,
			visual,
			"WedgePart"
		)
	end
end

local function placeholder(root: BasePart, visual: Model, look: Look)
	local body = look.bodyColor
	local belly = look.bellyColor
	local accent = look.accentColor
	local mat = look.material
	local torso = basePart("Torso", Vector3.new(4, 3.2, 6.6), body, mat, visual)
	torso.CFrame = root.CFrame * CFrame.new(0, 4.4, 0)
	motor("BodyJoint", root, torso, CFrame.new(0, 4.4, 0))
	attach(torso, "Chest", Vector3.new(3.6, 3.2, 2.6), CFrame.new(0, 0.35, -3.1), body, mat, visual)
	attach(torso, "Belly", Vector3.new(3.4, 0.4, 5.6), CFrame.new(0, -1.62, -0.2), belly, mat, visual)
	attach(torso, "Hip", Vector3.new(3.4, 2.6, 2.4), CFrame.new(0, -0.1, 3), body, mat, visual)
	attach(torso, "Spine", Vector3.new(0.7, 0.6, 6.4), CFrame.new(0, 1.75, 0.2), accent, mat, visual)
	attach(
		torso,
		"NeckBase",
		Vector3.new(1.7, 1.7, 2.4),
		CFrame.new(0, 1.3, -4.6) * CFrame.Angles(math.rad(28), 0, 0),
		body,
		mat,
		visual
	)
	-- The glowing throat: the weak spot after big attacks (the client lights ThroatGlow while exposed).
	local throat = attach(
		torso,
		"Throat",
		Vector3.new(1.5, 1.1, 1.3),
		CFrame.new(0, 0.2, -4.7) * CFrame.Angles(math.rad(28), 0, 0),
		look.throatColor,
		Enum.Material.Neon,
		visual
	)
	throat.Transparency = 0.55
	throat.CastShadow = false
	local throatGlow = Instance.new("PointLight")
	throatGlow.Name = "ThroatGlow"
	throatGlow.Color = look.throatColor
	throatGlow.Range = 10
	throatGlow.Brightness = 2
	throatGlow.Enabled = false
	throatGlow.Parent = throat
	-- Head on its own joint (the flame windup rears it back).
	local head = basePart("Head", Vector3.new(2.4, 2, 2.6), body, mat, visual)
	head.CFrame = torso.CFrame * CFrame.new(0, 2.3, -5.8)
	motor("NeckJoint", torso, head, CFrame.new(0, 2.3, -5.8))
	attach(head, "Snout", Vector3.new(1.6, 1.1, 1.9), CFrame.new(0, -0.35, -2), body, mat, visual)
	attach(head, "Jaw", Vector3.new(1.4, 0.4, 1.7), CFrame.new(0, -1, -1.6), accent, mat, visual)
	for _, s in { -1, 1 } do
		if look.hornColor then
			-- Swept-back horns in two segments.
			attach(
				head,
				(if s < 0 then "HornL" else "HornR"),
				Vector3.new(0.45, 1.7, 1.3),
				CFrame.new(0.8 * s, 1.35, 0.5) * CFrame.Angles(math.rad(-38), 0, math.rad(-14) * s),
				look.hornColor,
				mat,
				visual,
				"WedgePart"
			)
			attach(
				head,
				(if s < 0 then "HornTipL" else "HornTipR"),
				Vector3.new(0.3, 1.3, 0.9),
				CFrame.new(1.05 * s, 2.1, 1.55) * CFrame.Angles(math.rad(-70), 0, math.rad(-18) * s),
				look.hornColor,
				mat,
				visual,
				"WedgePart"
			)
		else
			attach(
				head,
				(if s < 0 then "EarL" else "EarR"),
				Vector3.new(0.35, 1.9, 1.1),
				CFrame.new(0.85 * s, 1.5, 0.4) * CFrame.Angles(math.rad(-15), 0, math.rad(-18) * s),
				body,
				mat,
				visual,
				"WedgePart"
			)
		end
		local eye = attach(
			head,
			(if s < 0 then "EyeL" else "EyeR"),
			Vector3.new(0.5, 0.32, 0.2),
			CFrame.new(0.62 * s, 0.25, -1.31),
			look.eyeColor,
			Enum.Material.Neon,
			visual
		)
		eye.CastShadow = false
		attach(
			head,
			(if s < 0 then "FangL" else "FangR"),
			Vector3.new(0.18, 0.5, 0.18),
			CFrame.new(0.45 * s, -0.95, -2.7),
			Color3.fromRGB(220, 214, 200),
			Enum.Material.SmoothPlastic,
			visual
		)
	end
	local mouth = Instance.new("Attachment")
	mouth.Name = "Mouth"
	mouth.Position = Vector3.new(0, -0.5, -3)
	mouth.Parent = head
	local glow = Instance.new("PointLight")
	glow.Name = "EyeGlow"
	glow.Color = look.eyeColor
	glow.Range = 8
	glow.Brightness = 1.4
	glow.Parent = head
	-- Legs (crouched stance) and claws.
	for _, leg in { { -1, -2.7 }, { 1, -2.7 }, { -1, 2.5 }, { 1, 2.5 } } do
		local x, z = leg[1] * 1.6, leg[2]
		attach(
			torso,
			"Leg",
			Vector3.new(1.1, 3.4, 1.3),
			CFrame.new(x, -2.4, z) * CFrame.Angles(math.rad(if z < 0 then -10 else 12), 0, 0),
			body,
			mat,
			visual
		)
		attach(torso, "Claw", Vector3.new(1.3, 0.5, 1.8), CFrame.new(x, -4.15, z - 0.4), accent, mat, visual)
	end
	-- Tail: three tapering segments and a barb.
	attach(
		torso,
		"Tail1",
		Vector3.new(1.2, 1, 2.6),
		CFrame.new(0, -0.2, 4.9) * CFrame.Angles(math.rad(-10), 0, 0),
		body,
		mat,
		visual
	)
	attach(
		torso,
		"Tail2",
		Vector3.new(0.9, 0.8, 2.6),
		CFrame.new(0, -0.8, 7.2) * CFrame.Angles(math.rad(-16), 0, 0),
		body,
		mat,
		visual
	)
	attach(
		torso,
		"Tail3",
		Vector3.new(0.6, 0.6, 2.4),
		CFrame.new(0, -1.5, 9.4) * CFrame.Angles(math.rad(-20), 0, 0),
		body,
		mat,
		visual
	)
	attach(torso, "TailBarb", Vector3.new(0.3, 1.2, 1.4), CFrame.new(0, -1.9, 10.9), accent, mat, visual, "WedgePart")
	if look.hornColor then
		-- Basalt spikes down the spine and tail.
		for i, z in { -2.4, -0.8, 0.8, 2.4 } do
			attach(
				torso,
				"Spike" .. i,
				Vector3.new(0.3, 0.9, 1.1),
				CFrame.new(0, 2.3, z) * CFrame.Angles(0, math.pi, 0),
				look.hornColor,
				mat,
				visual,
				"WedgePart"
			)
		end
		attach(
			torso,
			"TailSpike1",
			Vector3.new(0.26, 0.7, 0.9),
			CFrame.new(0, 0.55, 5.4) * CFrame.Angles(math.rad(-10), math.pi, 0),
			look.hornColor,
			mat,
			visual,
			"WedgePart"
		)
		attach(
			torso,
			"TailSpike2",
			Vector3.new(0.22, 0.6, 0.8),
			CFrame.new(0, -0.15, 7.6) * CFrame.Angles(math.rad(-16), math.pi, 0),
			look.hornColor,
			mat,
			visual,
			"WedgePart"
		)
	end
	if look.seamColor then
		-- Ember seams: flanks, chest, belly line, tail; and a warm glow from inside the scales.
		for _, s in { -1, 1 } do
			seam(torso, "Seam", Vector3.new(0.12, 0.22, 5.8), CFrame.new(2.02 * s, -0.25, 0), look, visual)
			seam(
				torso,
				"Seam",
				Vector3.new(0.12, 0.18, 2.2),
				CFrame.new(1.82 * s, 0.5, -3.1) * CFrame.Angles(math.rad(-20), 0, 0),
				look,
				visual
			)
		end
		seam(torso, "Seam", Vector3.new(2.6, 0.18, 0.12), CFrame.new(0, -0.1, -4.42), look, visual)
		seam(torso, "Seam", Vector3.new(0.2, 0.12, 5.2), CFrame.new(0, -1.84, -0.2), look, visual)
		seam(
			torso,
			"Seam",
			Vector3.new(0.18, 0.12, 2.5),
			CFrame.new(0, 0.32, 4.9) * CFrame.Angles(math.rad(-10), 0, 0),
			look,
			visual
		)
		seam(
			torso,
			"Seam",
			Vector3.new(0.16, 0.12, 2.5),
			CFrame.new(0, -0.38, 7.2) * CFrame.Angles(math.rad(-16), 0, 0),
			look,
			visual
		)
		seam(head, "Seam", Vector3.new(0.1, 0.14, 1.6), CFrame.new(0, 1.02, -0.2), look, visual)
		local ember = Instance.new("PointLight")
		ember.Name = "EmberGlow"
		ember.Color = look.seamColor :: Color3
		ember.Range = 9
		ember.Brightness = 0.9
		ember.Parent = torso
	end
	wing(torso, -1, visual, look)
	wing(torso, 1, visual, look)
end

-- True when `part` is already held in place by a joint inside the imported model (a rig).
local function jointed(part: BasePart, copy: Instance): boolean
	for _, d in copy:GetDescendants() do
		if d:IsA("JointInstance") and (d :: JointInstance).Part1 == part then
			return true
		elseif d:IsA("WeldConstraint") and (d :: WeldConstraint).Part1 == part then
			return true
		end
	end
	return false
end

-- Pivot-local layout of an imported kit (studs, in Root's space after scaling): where the gameplay parts go.
type Box = { size: Vector3, offset: CFrame }
type KitGeometry = {
	length: number, -- Z extent
	body: Box,
	head: Box,
	throat: Box,
	seat: Vector3, -- seat centre
	headPoint: Vector3, -- centre of the head bones (the invisible "Head" part)
	mouth: Vector3, -- snout tip
}

-- Axis-aligned bounds of every BasePart in `model`, in `frame`'s space.
local function localBounds(model: Instance, frame: CFrame): (Vector3?, Vector3?)
	local lo: Vector3? = nil
	local hi: Vector3? = nil
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local cf = frame:ToObjectSpace(d.CFrame)
			local h = d.Size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local p = cf:PointToWorldSpace(Vector3.new(h.X * sx, h.Y * sy, h.Z * sz))
						lo = if lo then lo:Min(p) else p
						hi = if hi then hi:Max(p) else p
					end
				end
			end
		end
	end
	return lo, hi
end

-- Reads the bones of a Tripo rig ("tripo::Spine_1", "tripo::Head_0".."Head_4") and the kit bounds, and
-- places the hitboxes, seat, head and mouth from them. Missing bones fall back to fractions of the bounds.
local function kitGeometry(copy: Model, frame: CFrame): KitGeometry?
	local lo0, hi0 = localBounds(copy, frame)
	if lo0 == nil or hi0 == nil then
		return nil
	end
	local lo: Vector3, hi: Vector3 = lo0, hi0
	local size = hi - lo
	local L = size.Z
	if L < 1 then
		return nil
	end
	local function bone(name: string): Vector3?
		local found = copy:FindFirstChild("tripo::" .. name, true) or copy:FindFirstChild(name, true)
		if found and found:IsA("Attachment") then
			local p = frame:PointToObjectSpace(found.WorldPosition)
			local slack = Vector3.one * 1.5
			if p == p and p.X >= lo.X - slack.X and p.Y >= lo.Y - slack.Y and p.Z >= lo.Z - slack.Z then
				if p.X <= hi.X + slack.X and p.Y <= hi.Y + slack.Y and p.Z <= hi.Z + slack.Z then
					return p
				end
			end
		end
		return nil
	end
	local midZ = (lo.Z + hi.Z) / 2
	local spine0, spine1 = bone("Spine_0"), bone("Spine_1")
	local spineMid: Vector3 = if spine0 and spine1
		then (spine0 + spine1) / 2
		else spine0 or spine1 or Vector3.new(0, lo.Y + size.Y * 0.45, midZ)
	local neck = bone("Head_0") or Vector3.new(0, spineMid.Y, lo.Z + L * 0.3)
	local heads: { Vector3 } = {}
	for i = 1, 4 do
		local p = bone("Head_" .. i)
		if p then
			table.insert(heads, p)
		end
	end
	if #heads == 0 then
		table.insert(heads, Vector3.new(0, lo.Y + size.Y * 0.42, lo.Z + L * 0.12))
	end
	local hLo, hHi = heads[1], heads[1]
	local tip = heads[1]
	for _, p in heads do
		hLo, hHi = hLo:Min(p), hHi:Max(p)
		if p.Z < tip.Z then
			tip = p
		end
	end

	-- Body: from the neck base back past the rear spine bone (the bones run through the middle of the body).
	local rearSpine = if spine0 and spine1 then (if spine0.Z > spine1.Z then spine0 else spine1) else spineMid
	local front = math.max(neck.Z, lo.Z)
	local rear = math.min(rearSpine.Z + math.max(rearSpine.Z - neck.Z, 0) * 0.55, hi.Z)
	if rear - front < L * 0.3 then
		rear = math.min(front + L * 0.45, hi.Z)
	end
	local bodySize = Vector3.new(math.clamp(size.X * 0.5, L * 0.12, L * 0.4), L * 0.22, math.max(rear - front, 1))
	local body: Box = { size = bodySize, offset = CFrame.new(0, spineMid.Y, (front + rear) / 2) }

	-- Head: around Head_1..Head_n, padded (more toward the snout, less under the jaw: the throat is there).
	local side, forward, under = L * 0.06, L * 0.08, L * 0.03
	local headMin = Vector3.new(0, hLo.Y - under, math.max(hLo.Z - forward, lo.Z - 0.5))
	local headMax = Vector3.new(0, hHi.Y + side, hHi.Z + side)
	local headSize = Vector3.new(L * 0.15, headMax.Y - headMin.Y, headMax.Z - headMin.Z)
	local head: Box =
		{ size = headSize, offset = CFrame.new(0, (headMin.Y + headMax.Y) / 2, (headMin.Z + headMax.Z) / 2) }

	-- Throat (the x3 weak spot): just under the head box, between the neck base and the first head bone.
	local throatSize = Vector3.new(L * 0.1, L * 0.08, L * 0.07)
	local firstHead = bone("Head_1") or tip
	local throat: Box = {
		size = throatSize,
		offset = CFrame.new(0, headMin.Y - throatSize.Y * 0.3, (neck.Z + firstHead.Z) / 2),
	}

	local seatBase = spine1 or spineMid
	-- The back surface sits further above the spine bone on a bigger body: scale the lift with the length.
	local S = DragonConfig.Size
	local seat = Vector3.new(0, seatBase.Y + S.SeatAboveSpine * (L / S.SeatReferenceLength), seatBase.Z)
	local headPoint = Vector3.new(0, (hLo.Y + hHi.Y) / 2, (hLo.Z + hHi.Z) / 2)
	local mouth = Vector3.new(0, tip.Y, math.max(tip.Z - L * 0.04, lo.Z))
	return {
		length = L,
		body = body,
		head = head,
		throat = throat,
		seat = seat,
		headPoint = headPoint,
		mouth = mouth,
	}
end

-- A real mesh (ServerStorage.CrosswireCreatures.<kit>), scaled so its Z extent is `kitLength` (nil = as
-- imported), welded to Root at its pivot. Returns its layout when it was used, nil otherwise. Parts already
-- joined inside the model (a rigged creature) keep their joints; only the loose ones are welded to Root.
local function importedVisual(root: BasePart, visual: Model, kit: string, kitLength: number?): KitGeometry?
	local library = ServerStorage:FindFirstChild("CrosswireCreatures")
	local source = if library then library:FindFirstChild(kit) else nil
	if not (source and source:IsA("Model")) then
		return nil
	end
	local copy = source:Clone()
	if kitLength and kitLength > 0 then
		local lo, hi = localBounds(copy, copy:GetPivot())
		local current = if lo and hi then hi.Z - lo.Z else 0
		if current > 0.01 and math.abs(current - kitLength) > 0.01 then
			-- Scales about the pivot (bottom centre), bones and attachments included; BoneClipPlayer measures
			-- the new scale from the bone lengths, so the clips still fit.
			copy:ScaleTo(copy:GetScale() * (kitLength / current))
		end
	end
	copy:PivotTo(root.CFrame)
	-- Measure before welding: a kit with no usable bounds is dropped whole (no stray welds to Root, and
	-- the caller builds the placeholder alone).
	local geometry = kitGeometry(copy, root.CFrame)
	if geometry == nil then
		copy:Destroy()
		return nil
	end
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			if not jointed(d, copy) then
				weld(root, d)
			end
		end
	end
	copy.Parent = visual
	return geometry
end

-- The imported path has no placeholder head: an invisible welded "Head" with the "Mouth" attachment at the
-- snout tip and the "EyeGlow" light the clients look for (DragonVfx roar, DragonAnimator).
local function kitHead(root: BasePart, visual: Model, look: Look, g: KitGeometry)
	local head = basePart("Head", Vector3.one * math.max(g.length * 0.06, 0.5), look.bodyColor, look.material, visual)
	head.Transparency = 1
	head.CastShadow = false
	head.CFrame = root.CFrame * CFrame.new(g.headPoint)
	weld(root, head)
	local mouth = Instance.new("Attachment")
	mouth.Name = "Mouth"
	mouth.Position = g.mouth - g.headPoint
	mouth.Parent = head
	local glow = Instance.new("PointLight")
	glow.Name = "EyeGlow"
	glow.Color = look.eyeColor
	glow.Range = 8
	glow.Brightness = 1.4
	glow.Parent = head
end

-- Builds the model at `pivot` (not parented). `variant` = "default" (Roof Gnawer) or "basalt" (Ash Dragon).
function RoofGnawerModel.build(pivot: CFrame, variant: string?): Model
	local id = if variant == "basalt" then "basalt" else "default"
	local look = DragonConfig.variant(id)
	local model = Instance.new("Model")
	model.Name = "RoofGnawer"
	model:SetAttribute("VisualKit", look.visualKit)
	model:SetAttribute("Variant", id)
	model:SetAttribute("DisplayName", look.displayName)

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 1, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CFrame = pivot
	root.Parent = model
	model.PrimaryPart = root

	local visual = Instance.new("Model")
	visual.Name = "Visual"
	visual.Parent = model
	local kit = importedVisual(root, visual, look.visualKit, look.kitLength)
	if kit then
		kitHead(root, visual, look, kit)
	else
		placeholder(root, visual, look)
	end
	-- Size attributes (DragonConfig.Size): read by the server systems and the client.
	local bodyLength = if kit then kit.length else DragonConfig.Size.PlaceholderLength
	model:SetAttribute("BodyLength", bodyLength)
	model:SetAttribute("SizeFactor", DragonConfig.factorFor(bodyLength))
	model:SetAttribute("MouthOffset", if kit then kit.mouth else DragonConfig.Flight.MouthOffset)
	if kit then
		-- Flight wall-check sphere from the kit body (DragonConfig.bodySphere): from 1 stud above the
		-- pivot to the top of the body box, never smaller than the placeholder's. Placeholder: no attributes.
		local top = kit.body.offset.Y + kit.body.size.Y / 2
		local radius = math.clamp((top - 1) / 2, DragonConfig.Flight.BodyRadius, DragonConfig.Size.MaxBodyRadius)
		model:SetAttribute("BodyRadius", radius)
		model:SetAttribute("BodyCenterY", 1 + radius)
	end

	local function hitbox(name: string, size: Vector3, offset: CFrame)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Transparency = 1
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = true
		p.CFrame = pivot * offset
		p.Parent = model
	end
	if kit then
		-- Fitted to the imported kit's bones (see kitGeometry).
		hitbox("Hitbox", kit.body.size, kit.body.offset)
		hitbox("HitboxHead", kit.head.size, kit.head.offset)
		hitbox("HitboxThroat", kit.throat.size, kit.throat.offset)
	else
		-- Placeholder body.
		hitbox("Hitbox", Vector3.new(4.6, 4.4, 9.4), CFrame.new(0, 4.2, 0.4))
		hitbox("HitboxHead", Vector3.new(3, 3, 4.2), CFrame.new(0, 6.4, -6.4))
		-- Under the head and in front of the chest: aim below the jaw to hit the throat.
		hitbox("HitboxThroat", Vector3.new(2.4, 2, 1.6), CFrame.new(0, 4.4, -5.6))
	end

	local seat = Instance.new("Seat")
	seat.Name = "Seat"
	seat.Size = Vector3.new(2.2, 0.5, 2.6)
	seat.Color = CFG.SaddleColor
	seat.Material = Enum.Material.Leather
	seat.Anchored = true
	seat.CanCollide = false
	seat.CanTouch = false -- only the server seats a rider (Seat:Sit)
	seat.CanQuery = false
	-- Imported kit: on top of the back over tripo::Spine_1. Placeholder: its saddle spot.
	local seatOffset = if kit then kit.seat else Vector3.new(0, 6.25, -0.8)
	seat.CFrame = pivot * CFrame.new(seatOffset)
	seat.Parent = model
	-- Claim point: standing-root height on the dragon's floor, under the saddle. The claim prompt hangs here
	-- and the server measures claim distances from it, so a raised saddle still claims from the ground.
	local claimPoint = Instance.new("Part")
	claimPoint.Name = "ClaimPoint"
	claimPoint.Size = Vector3.one
	claimPoint.Transparency = 1
	claimPoint.Anchored = true
	claimPoint.CanCollide = false
	claimPoint.CanTouch = false
	claimPoint.CanQuery = false
	claimPoint.CFrame = pivot * CFrame.new(0, 3, seatOffset.Z)
	claimPoint.Parent = model
	local saddle = Instance.new("Attachment")
	saddle.Name = "Saddle"
	saddle.Position = Vector3.new(0, 1, 0)
	saddle.Parent = seat
	local horn = Instance.new("Part")
	horn.Name = "SaddleHorn"
	horn.Size = Vector3.new(0.5, 0.7, 0.5)
	horn.Color = CFG.SaddleColor
	horn.Material = Enum.Material.Leather
	horn.Anchored = true
	horn.CanCollide = false
	horn.CanTouch = false
	horn.CanQuery = false
	horn.CFrame = seat.CFrame * CFrame.new(0, 0.55, -1.1)
	horn.Parent = model
	for _, s in { -1, 1 } do
		local strap = Instance.new("Part")
		strap.Name = "Strap"
		strap.Size = Vector3.new(0.2, 3.2, 0.6)
		strap.Color = Color3.fromRGB(60, 40, 26)
		strap.Material = Enum.Material.Leather
		strap.Anchored = true
		strap.CanCollide = false
		strap.CanTouch = false
		strap.CanQuery = false
		strap.CFrame = seat.CFrame * CFrame.new(2.05 * s, -1.6, 0)
		strap.Parent = model
	end

	return model
end

return RoofGnawerModel
