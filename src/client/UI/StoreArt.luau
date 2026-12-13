--!strict
-- Lucide chevron-left, chevron-right, arrow-right and check, converted to Roblox UI strokes.
--[=[
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

]=]
local Art = {}
local cache: { [string]: EditableImage } = {}
local paths: { [string]: { { number } } } = {
	Left = { { 15, 18, 9, 12, 15, 6 } },
	Right = { { 9, 18, 15, 12, 9, 6 } },
	Arrow = { { 5, 12, 19, 12 }, { 12, 5, 19, 12, 12, 19 } },
	Check = { { 20, 6, 9, 17, 4, 12 } },
}
function Art.icon(parent: GuiObject, key: string, x: number, y: number, color: Color3)
	for _, points in paths[key] do
		for i = 1, #points - 2, 2 do
			local dx, dy = points[i + 2] - points[i], points[i + 3] - points[i + 1]
			local line = Instance.new("Frame")
			line.Name = key
			line.AnchorPoint = Vector2.new(0.5, 0.5)
			line.Position = UDim2.fromOffset(x + points[i] + dx / 2, y + points[i + 1] + dy / 2)
			line.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, 2)
			line.Rotation = math.deg(math.atan2(dy, dx))
			line.BorderSizePixel = 0
			line.BackgroundColor3 = color
			line.ZIndex = parent.ZIndex + 1
			line.Parent = parent
		end
	end
end
function Art.portrait(id: string): EditableImage?
	if cache[id] then
		return cache[id]
	end
	local ok, image = pcall(function()
		local module = script.Parent:FindFirstChild("Shop" .. id)
		assert(module and module:IsA("ModuleScript"))
		local encoder = game:GetService("EncodingService")
		local bytes = encoder:DecompressBuffer(
			encoder:Base64Decode(buffer.fromstring(require(module))),
			Enum.CompressionAlgorithm.Zstd
		)
		local size = Vector2.new(480, 348)
		assert(buffer.len(bytes) == size.X * size.Y * 4)
		local asset = game:GetService("AssetService"):CreateEditableImage({ Size = size })
		assert(asset)
		asset:WritePixelsBuffer(Vector2.zero, size, bytes)
		return asset
	end)
	if not ok then
		warn("Shop portrait unavailable", id, image)
		return nil
	end
	cache[id] = image
	return image
end
local Rig = require(script.Parent.CompanionRig)
-- Look A is the entry named after the companion; look B is "<id>_B" (written by tools/blackline/companion_bake.py).
-- A value that starts with "@" names another entry with the same art, so a look can share bytes. The geometry
-- and the clips alias separately: a look with the same mesh but its own rig (Aerie_B: extra ring and toe bones)
-- shares only the geometry.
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
-- The template for a companion and look ("A" when look is nil), the StoreGeometry key holding its mesh, and the
-- look that is actually served: a missing look falls back to look A. Looks that share both mesh and clips share
-- one template; a look with its own clips gets its own template (it is bound to its own rig).
local function pick(id: string, look: string?): (string?, string?, string)
	local geometry: { [string]: string } = require(script.Parent.StoreGeometry)
	local clips: { [string]: string } = require(script.Parent.CompanionClips)
	local function find(key: string): (string?, string?)
		local mesh = resolve(geometry, key)
		if not mesh then
			return nil, nil
		end
		local rig = resolve(clips, key)
		return (if rig == nil or rig == mesh then mesh else key), mesh
	end
	if look and look ~= "A" then
		local template, mesh = find(id .. "_" .. look)
		if template then
			return template, mesh, look
		end
	end
	local template, mesh = find(id)
	return template, mesh, "A"
end
-- The template key that holds the art for a companion and look (nil when there is no baked art).
function Art.entry(id: string, look: string?): string?
	return (pick(id, look))
end
-- Looks with baked art for a companion, always starting with "A".
function Art.looks(id: string): { string }
	local encoded: { [string]: string } = require(script.Parent.StoreGeometry)
	local list = {}
	if encoded[id] then
		table.insert(list, "A")
	end
	for key in encoded do
		local look = string.match(key, "^" .. id .. "_(%w+)$")
		if look and look ~= "A" then
			table.insert(list, look)
		end
	end
	table.sort(list)
	return list
end
-- Little-endian vertex count, signed XYZ / 2000, then triangles and RGB.
local templates: { [string]: MeshPart } = {}
function Art.model(companion: string, look: string?): Model?
	local ok, result = pcall(function()
		local key, meshKey, served = pick(companion, look)
		if not key or not meshKey then
			error("no baked art")
		end
		local id: string = key
		local meshId: string = meshKey
		if not templates[id] then
			local encoder = game:GetService("EncodingService")
			local encoded: { [string]: string } = require(script.Parent.StoreGeometry)
			local data = encoder:DecompressBuffer(
				encoder:Base64Decode(buffer.fromstring(encoded[meshId])),
				Enum.CompressionAlgorithm.Zstd
			)
			local assets = game:GetService("AssetService")
			local mesh = assets:CreateEditableMesh()
			assert(mesh)
			local verts: { [number]: number } = {}
			local n = buffer.readu16(data, 0)
			for i = 0, n - 1 do
				local p = 2 + i * 6
				verts[i] = mesh:AddVertex(
					Vector3.new(buffer.readi16(data, p), buffer.readi16(data, p + 2), buffer.readi16(data, p + 4))
						/ 2000
				)
			end
			for p = 2 + 6 * n, buffer.len(data) - 9, 9 do
				local face = mesh:AddTriangle(
					verts[buffer.readu16(data, p)],
					verts[buffer.readu16(data, p + 2)],
					verts[buffer.readu16(data, p + 4)]
				)
				local c = mesh:AddColor(
					Color3.fromRGB(buffer.readu8(data, p + 6), buffer.readu8(data, p + 7), buffer.readu8(data, p + 8)),
					1
				)
				mesh:SetFaceColors(face, { c, c, c })
				local normal = mesh:AddNormal()
				mesh:SetFaceNormals(face, { normal, normal, normal })
			end
			local center = mesh:GetCenter()
			for _, vertex in verts do
				mesh:SetPosition(vertex, mesh:GetPosition(vertex) - center)
			end
			local count = Rig.bind(id, mesh, verts)
			local part = assets:CreateMeshPartAsync(Content.fromObject(mesh))
			for i = 1, count do
				local bone = Instance.new("Bone")
				bone.Name = "Joint" .. i
				bone.Parent = part
			end
			part.CanTouch = false
			part.CastShadow = false
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.Color = Color3.new(1, 1, 1)
			part.Name = id
			templates[id] = part
		end
		local mdl = Instance.new("Model")
		mdl.Name = id .. "Studio"
		mdl:SetAttribute("Companion", companion)
		mdl:SetAttribute("Look", served)
		local part = templates[id]:Clone()
		part.Parent = mdl
		mdl.PrimaryPart = part
		return mdl
	end)
	if not ok then
		warn("3D preview unavailable", companion, look, result)
		return nil
	end
	return result
end
return Art
