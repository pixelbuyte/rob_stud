--!strict
-- BLACKLINE weapon skins (Part 2 step 3). Data from blackline/assets/weapons/skins/*.json (the guns
-- lane): per-part colour and material for the rig parts RigBuilder makes (Body, Mag, Bolt, Slide,
-- Trigger, Glow). Cosmetic only: a skin never changes a number.
-- The colour maps in those JSON files are not uploaded yet, so a skinned part shows its flat colour
-- and material (the part's SurfaceAppearance / TextureID is removed while a skin is on it).
-- Sold in the Armory COSMETICS tab (Progression builds the shop entries from Skins.List). The two
-- Obsidian skins are Season 01 "Obsidian Protocol" pass rewards (forSale = false).
-- Equipped skins live in profile.equipped["skin:<weaponId>"] and are mirrored to the player attribute
-- "Skins" (JSON { [weaponId] = skinId }).

local Skins = {}

export type PartLook = { color: Color3, material: Enum.Material }
export type Skin = {
	id: string,
	weapon: string,
	name: string,
	collection: string,
	rarity: string, -- shop rarity label
	price: number,
	forSale: boolean,
	description: string,
	parts: { [string]: PartLook },
}

local function look(r: number, g: number, b: number, material: Enum.Material): PartLook
	return { color = Color3.fromRGB(r, g, b), material = material }
end

local P, S, M, N = Enum.Material.Plastic, Enum.Material.SmoothPlastic, Enum.Material.Metal, Enum.Material.Neon

Skins.List = {
	-- AR-47 Vandal
	{ id = "ar47_vandal_desert_line", weapon = "ar47_vandal", name = "Desert Line", collection = "Desert Line", rarity = "Rare", price = 400, forSale = true,
		description = "Matte desert tan with charcoal hardware and amber strips.",
		parts = { Body = look(194, 176, 138, P), Mag = look(194, 176, 138, P), Bolt = look(50, 55, 62, M), Trigger = look(50, 55, 62, M), Glow = look(255, 176, 64, N) } },
	{ id = "ar47_vandal_arctic_ghost", weapon = "ar47_vandal", name = "Arctic Ghost", collection = "Arctic Ghost", rarity = "Epic", price = 600, forSale = true,
		description = "Snow white with gunmetal hardware and ice-blue strips.",
		parts = { Body = look(230, 230, 230, P), Mag = look(230, 230, 230, P), Bolt = look(72, 74, 78, M), Trigger = look(72, 74, 78, M), Glow = look(150, 230, 255, N) } },
	{ id = "ar47_vandal_crimson_authority", weapon = "ar47_vandal", name = "Crimson Authority", collection = "Crimson Authority", rarity = "Legendary", price = 900, forSale = true,
		description = "Gloss black with red strips.",
		parts = { Body = look(13, 15, 18, S), Mag = look(13, 15, 18, S), Bolt = look(44, 46, 50, M), Trigger = look(44, 46, 50, M), Glow = look(255, 48, 48, N) } },
	{ id = "ar47_vandal_obsidian", weapon = "ar47_vandal", name = "Obsidian", collection = "Obsidian Protocol", rarity = "Legendary", price = 0, forSale = false,
		description = "Season 01 pass reward. Gloss black with orange strips.",
		parts = { Body = look(13, 15, 18, S), Mag = look(13, 15, 18, S), Bolt = look(44, 46, 50, M), Trigger = look(44, 46, 50, M), Glow = look(255, 122, 0, N) } },
	-- P-9 Sidekick
	{ id = "p9_sidekick_desert_line", weapon = "p9_sidekick", name = "Desert Line", collection = "Desert Line", rarity = "Rare", price = 300, forSale = true,
		description = "Desert tan frame with an olive slide.",
		parts = { Body = look(194, 176, 138, P), Slide = look(85, 97, 74, P), Mag = look(194, 176, 138, P), Trigger = look(27, 30, 35, M), Glow = look(255, 176, 64, N) } },
	{ id = "p9_sidekick_arctic_ghost", weapon = "p9_sidekick", name = "Arctic Ghost", collection = "Arctic Ghost", rarity = "Epic", price = 450, forSale = true,
		description = "Snow white frame with a grey slide and ice-blue strips.",
		parts = { Body = look(230, 230, 230, P), Slide = look(112, 118, 124, P), Mag = look(230, 230, 230, P), Trigger = look(50, 55, 62, M), Glow = look(150, 230, 255, N) } },
	{ id = "p9_sidekick_crimson_authority", weapon = "p9_sidekick", name = "Crimson Authority", collection = "Crimson Authority", rarity = "Legendary", price = 700, forSale = true,
		description = "Black frame, crimson slide, gold trigger.",
		parts = { Body = look(13, 15, 18, S), Slide = look(150, 18, 28, S), Mag = look(13, 15, 18, S), Trigger = look(196, 160, 72, M), Glow = look(255, 48, 48, N) } },
	{ id = "p9_sidekick_obsidian", weapon = "p9_sidekick", name = "Obsidian", collection = "Obsidian Protocol", rarity = "Legendary", price = 0, forSale = false,
		description = "Season 01 pass reward. Black with an orange trigger.",
		parts = { Body = look(13, 15, 18, S), Slide = look(36, 38, 43, S), Mag = look(13, 15, 18, S), Trigger = look(255, 122, 0, M), Glow = look(255, 122, 0, N) } },
} :: { Skin }

-- Collections in display order.
Skins.Collections = { "Desert Line", "Arctic Ghost", "Crimson Authority", "Obsidian Protocol" } :: { string }

local byId: { [string]: Skin } = {}
for _, skin in Skins.List do
	byId[skin.id] = skin
end

function Skins.get(id: any): Skin?
	return if typeof(id) == "string" then byId[id] else nil
end

-- profile.equipped key for a weapon's skin.
function Skins.slotKey(weaponId: string): string
	return "skin:" .. weaponId
end

-- Recolours built rig parts (RigBuilder.Built.parts) with a skin. Unknown parts are left alone.
function Skins.apply(parts: { [string]: BasePart }, skinId: any)
	local skin = Skins.get(skinId)
	if skin == nil then
		return
	end
	for name, part in parts do
		local partLook = skin.parts[name]
		if partLook then
			for _, child in part:GetChildren() do
				if child:IsA("SurfaceAppearance") then
					child:Destroy()
				end
			end
			if part:IsA("MeshPart") then
				part.TextureID = ""
			end
			part.Color = partLook.color
			part.Material = partLook.material
		end
	end
end

-- The skin a player has on a weapon (from the "Skins" attribute), or nil.
function Skins.equippedBy(player: Player?, weaponId: string): string?
	if player == nil then
		return nil
	end
	local raw = player:GetAttribute("Skins")
	if typeof(raw) ~= "string" or raw == "" then
		return nil
	end
	local id = string.match(raw, '"' .. weaponId .. '":"([%w_]+)"')
	local skin = Skins.get(id)
	return if skin and skin.weapon == weaponId then id else nil
end

return Skins
