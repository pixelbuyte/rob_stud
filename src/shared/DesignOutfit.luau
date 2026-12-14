--!strict
-- DESIGN SHOP outfit rules shared by the server (Systems/OutfitSystem: the real character) and the
-- client (Screens/DesignShop/AvatarPreview: the try-on preview), so both build the same look.
--
-- Roblox AssetTypeIds the shop handles (Config.DesignShop.WearableAssetTypes):
--   classic clothing   2 T-Shirt -> GraphicTShirt, 11 Shirt -> Shirt, 12 Pants -> Pants
--   rigid accessories  8 Hat, 41 Hair, 42 Face, 43 Neck, 44 Shoulder, 45 Front, 46 Back, 47 Waist
--   layered clothing   64 T-Shirt, 65 Shirt, 66 Pants, 67 Jacket, 68 Sweater, 69 Shorts,
--                      70 Left shoe, 71 Right shoe, 72 Dress / skirt
--
-- DesignOutfit.apply(description, items) puts the items on a HumanoidDescription (mutates it):
--   * a classic item replaces that field (the last one of a field wins);
--   * accessories and layered clothing replace the base description's accessories of the SAME
--     AccessoryType (a shop hat replaces the avatar's hats, its hair stays) and are added after it;
--     several shop items of one type are all kept.
-- Nothing here yields or calls a web API.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.CrosswireShared.Config)

export type Item = { id: number, assetTypeId: number }

export type TypeInfo = {
	name: string, -- Enum.AvatarAssetType name (also what catalog results may report)
	label: string, -- short chip text for the UI
	group: "Clothing" | "Accessory",
	field: string?, -- classic clothing: the HumanoidDescription property
	accessory: Enum.AccessoryType?, -- accessories and layered clothing
	layered: boolean,
	order: number, -- layered clothing order (inner layers first)
}

local DesignOutfit = {}

local TYPES: { [number]: TypeInfo } = {
	[2] = { name = "TShirt", label = "T-SHIRT", group = "Clothing", field = "GraphicTShirt", layered = false, order = 0 },
	[11] = { name = "Shirt", label = "SHIRT", group = "Clothing", field = "Shirt", layered = false, order = 0 },
	[12] = { name = "Pants", label = "PANTS", group = "Clothing", field = "Pants", layered = false, order = 0 },
	[8] = { name = "Hat", label = "HAT", group = "Accessory", accessory = Enum.AccessoryType.Hat, layered = false, order = 0 },
	[41] = { name = "HairAccessory", label = "HAIR", group = "Accessory", accessory = Enum.AccessoryType.Hair, layered = false, order = 0 },
	[42] = { name = "FaceAccessory", label = "FACE", group = "Accessory", accessory = Enum.AccessoryType.Face, layered = false, order = 0 },
	[43] = { name = "NeckAccessory", label = "NECK", group = "Accessory", accessory = Enum.AccessoryType.Neck, layered = false, order = 0 },
	[44] = { name = "ShoulderAccessory", label = "SHOULDER", group = "Accessory", accessory = Enum.AccessoryType.Shoulder, layered = false, order = 0 },
	[45] = { name = "FrontAccessory", label = "FRONT", group = "Accessory", accessory = Enum.AccessoryType.Front, layered = false, order = 0 },
	[46] = { name = "BackAccessory", label = "BACK", group = "Accessory", accessory = Enum.AccessoryType.Back, layered = false, order = 0 },
	[47] = { name = "WaistAccessory", label = "WAIST", group = "Accessory", accessory = Enum.AccessoryType.Waist, layered = false, order = 0 },
	[64] = { name = "TShirtAccessory", label = "LAYERED T-SHIRT", group = "Clothing", accessory = Enum.AccessoryType.TShirt, layered = true, order = 5 },
	[65] = { name = "ShirtAccessory", label = "LAYERED SHIRT", group = "Clothing", accessory = Enum.AccessoryType.Shirt, layered = true, order = 6 },
	[66] = { name = "PantsAccessory", label = "LAYERED PANTS", group = "Clothing", accessory = Enum.AccessoryType.Pants, layered = true, order = 2 },
	[67] = { name = "JacketAccessory", label = "JACKET", group = "Clothing", accessory = Enum.AccessoryType.Jacket, layered = true, order = 10 },
	[68] = { name = "SweaterAccessory", label = "SWEATER", group = "Clothing", accessory = Enum.AccessoryType.Sweater, layered = true, order = 8 },
	[69] = { name = "ShortsAccessory", label = "SHORTS", group = "Clothing", accessory = Enum.AccessoryType.Shorts, layered = true, order = 3 },
	[70] = { name = "LeftShoeAccessory", label = "LEFT SHOE", group = "Accessory", accessory = Enum.AccessoryType.LeftShoe, layered = true, order = 1 },
	[71] = { name = "RightShoeAccessory", label = "RIGHT SHOE", group = "Accessory", accessory = Enum.AccessoryType.RightShoe, layered = true, order = 1 },
	[72] = { name = "DressSkirtAccessory", label = "DRESS / SKIRT", group = "Clothing", accessory = Enum.AccessoryType.DressSkirt, layered = true, order = 4 },
}

local allowed: { [number]: boolean } = {}
for _, id in Config.DesignShop.WearableAssetTypes do
	if TYPES[id] then
		allowed[id] = true
	end
end

local byName: { [string]: number } = {}
for id, info in TYPES do
	byName[string.lower(info.name)] = id
end
-- Other spellings catalog results use.
byName["tshirt"] = 2
byName["t-shirt"] = 2
byName["hair"] = 41
byName["face"] = 42
byName["neck"] = 43
byName["shoulder"] = 44
byName["front"] = 45
byName["back"] = 46
byName["waist"] = 47

--- The rules for an AssetTypeId, nil when the shop does not handle it.
function DesignOutfit.info(assetTypeId: number): TypeInfo?
	return TYPES[assetTypeId]
end

--- True for an AssetTypeId the server accepts (Config.DesignShop.WearableAssetTypes).
function DesignOutfit.isWearable(assetTypeId: any): boolean
	return typeof(assetTypeId) == "number" and allowed[assetTypeId] == true
end

--- AssetTypeId from a catalog AssetType value (a number, an Enum.AvatarAssetType / Enum.AssetType
--- item or its name). nil when unknown.
function DesignOutfit.typeIdOf(value: any): number?
	if typeof(value) == "number" then
		return if TYPES[value] then value else nil
	elseif typeof(value) == "EnumItem" then
		local enumItem = value :: EnumItem
		local fromValue = TYPES[enumItem.Value]
		if fromValue and fromValue.name == enumItem.Name then
			return enumItem.Value
		end
		return byName[string.lower(enumItem.Name)]
	elseif typeof(value) == "string" then
		return byName[string.lower(value)]
	end
	return nil
end

--- Enum.AvatarAssetType items for a list of names (unknown names are skipped).
function DesignOutfit.avatarAssetTypes(names: { string }): { Enum.AvatarAssetType }
	local list: { Enum.AvatarAssetType } = {}
	for _, name in names do
		local ok, item = pcall(function(): Enum.AvatarAssetType
			return (Enum.AvatarAssetType :: any)[name]
		end)
		if ok and item then
			table.insert(list, item)
		end
	end
	return list
end

--- Puts `items` on `description` (see the header). Unknown types are ignored.
function DesignOutfit.apply(description: HumanoidDescription, items: { Item })
	local replaced: { [Enum.AccessoryType]: boolean } = {}
	local extra: { { [string]: any } } = {}
	for _, item in items do
		local info = TYPES[item.assetTypeId]
		if info then
			local field = info.field
			local accessory = info.accessory
			if field then
				(description :: any)[field] = item.id
			elseif accessory then
				replaced[accessory] = true
				local entry: { [string]: any } = {
					AccessoryType = accessory,
					AssetId = item.id,
					IsLayered = info.layered,
				}
				if info.layered then
					entry.Order = info.order
				end
				table.insert(extra, entry)
			end
		end
	end
	if #extra == 0 then
		return
	end
	local ok, current = pcall(function(): { any }
		return description:GetAccessories(true)
	end)
	local list: { any } = {}
	if ok and typeof(current) == "table" then
		for _, entry in current do
			if typeof(entry) == "table" and not replaced[entry.AccessoryType] then
				table.insert(list, entry)
			end
		end
	end
	for _, entry in extra do
		table.insert(list, entry)
	end
	description:SetAccessories(list, true)
end

return DesignOutfit
