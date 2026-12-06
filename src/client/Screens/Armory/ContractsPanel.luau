--!strict
-- Contracts window (server: ContractSystem). Reads the player's "Contracts" attribute (JSON) and lists
-- the 3 daily and 7 weekly contracts with progress bars, rewards and a check when done. Rewards pay
-- automatically when a contract completes; there is no claim button to miss.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local ContractsPanel = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local GOOD = Color3.fromRGB(76, 201, 133)

local modal: any = nil
local rowsFrame: ScrollingFrame? = nil

local function read(): { any }
	local raw = player:GetAttribute("Contracts")
	if typeof(raw) ~= "string" then
		return {}
	end
	local ok, list = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and typeof(list) == "table" then list else {}
end

local function paint()
	local frame = rowsFrame
	if frame == nil then
		return
	end
	for _, child in frame:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local list = read()
	local order = 0
	local function header(text: string)
		order += 1
		local h = Instance.new("Frame")
		h.Name = "Header"
		h.Size = UDim2.new(1, -8, 0, 22)
		h.BackgroundTransparency = 1
		h.LayoutOrder = order
		h.Parent = frame
		Kit.text(h, text, UDim2.fromScale(1, 1), UDim2.fromOffset(0, 0), nil, { textSize = 13, color = ORANGE, alignX = Enum.TextXAlignment.Left })
	end
	local function row(c: any)
		order += 1
		local r = Instance.new("Frame")
		r.Name = "Contract_" .. tostring(c.id)
		r.Size = UDim2.new(1, -8, 0, 46)
		r.BackgroundColor3 = Color3.fromRGB(28, 30, 34)
		r.BackgroundTransparency = 0.2
		r.BorderSizePixel = 0
		r.LayoutOrder = order
		r.Parent = frame
		Kit.text(r, (if c.done then "\u{2713} " else "") .. tostring(c.title) .. " \u{2014} " .. tostring(c.text), UDim2.new(1, -150, 0, 20), UDim2.fromOffset(8, 4), nil, { textSize = 13, alignX = Enum.TextXAlignment.Left, truncate = true })
		Kit.text(r, string.format("+%d XP  +%d CR", c.xp or 0, c.credits or 0), UDim2.fromOffset(140, 20), UDim2.new(1, -8, 0, 4), Vector2.new(1, 0), { textSize = 12, color = ORANGE, alignX = Enum.TextXAlignment.Right })
		local track = Instance.new("Frame")
		track.Size = UDim2.new(1, -90, 0, 6)
		track.Position = UDim2.fromOffset(8, 30)
		track.BackgroundColor3 = Color3.fromRGB(48, 51, 56)
		track.BorderSizePixel = 0
		track.Parent = r
		local fill = Instance.new("Frame")
		local goal = math.max(1, tonumber(c.goal) or 1)
		fill.Size = UDim2.fromScale(math.clamp((tonumber(c.progress) or 0) / goal, 0, 1), 1)
		fill.BackgroundColor3 = if c.done then GOOD else ORANGE
		fill.BorderSizePixel = 0
		fill.Parent = track
		Kit.text(r, string.format("%d / %d", math.floor(tonumber(c.progress) or 0), goal), UDim2.fromOffset(76, 16), UDim2.new(1, -8, 0, 25), Vector2.new(1, 0), { textSize = 12, alignX = Enum.TextXAlignment.Right })
	end
	header("DAILY \u{2014} new contracts every day, nothing lost if you miss one")
	for _, c in list do
		if not c.weekly then
			row(c)
		end
	end
	header("WEEKLY")
	for _, c in list do
		if c.weekly then
			row(c)
		end
	end
end

local function build()
	modal = Kit.modal("BlacklineContracts", {
		title = "CONTRACTS",
		size = Vector2.new(560, 320),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local list = Instance.new("ScrollingFrame")
	list.Name = "Rows"
	list.Size = UDim2.new(1, -16, 1, -12)
	list.Position = UDim2.fromOffset(8, 6)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollBarThickness = 4
	list.Parent = modal.body
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 5)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = list
	rowsFrame = list
	player:GetAttributeChangedSignal("Contracts"):Connect(paint)
end

function ContractsPanel.open()
	if modal == nil then
		build()
	end
	paint()
	modal:open()
end

return ContractsPanel
