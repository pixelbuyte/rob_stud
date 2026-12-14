--!strict
-- Local, transparent RGBA artwork. The original 3D chest is the fallback.
local Chest = {}
local cached: EditableImage? = nil
local function texture(): EditableImage
	if cached then return cached end
	local data = require(script.Parent.ChestPixels)
	local codec = game:GetService("EncodingService")
	local bytes = codec:DecompressBuffer(codec:Base64Decode(buffer.fromstring(data.rgba)), Enum.CompressionAlgorithm.Zstd)
	assert(buffer.len(bytes) == data.width * data.height * 4)
	local size = Vector2.new(data.width, data.height)
	local image = assert(game:GetService("AssetService"):CreateEditableImage({ Size = size }))
	image:WritePixelsBuffer(Vector2.zero, size, bytes)
	cached = image
	return image
end

local function smooth(x: number): number
	local t = math.clamp(x, 0, 1)
	return t*t*(3-2*t)
end

function Chest.mount(sky: GuiObject, reduced: boolean, compact: boolean?): ((number) -> ())?
	local ok, asset = pcall(texture)
	if not ok then return nil end
	local content = Content.fromObject(asset)
	local veil = Instance.new("Frame")
	veil.Name = "BondChest"
	veil.Size = UDim2.fromScale(1, 1)
	veil.BackgroundColor3 = Color3.fromRGB(6, 17, 42)
	veil.BorderSizePixel = 0
	veil.BackgroundTransparency = if reduced then 1 else 0
	veil.ZIndex = 2
	veil.Parent = sky
	local art = Instance.new("Frame")
	art.Name = "Seal"
	art.AnchorPoint = Vector2.new(.5,.5)
	art.Position = if reduced and not compact then UDim2.fromScale(.16,.54) else UDim2.fromScale(.5,.485)
	art.BackgroundTransparency = 1
	art.Parent = veil
	local function fit()
		local size = sky.AbsoluteSize
		local edge = if compact then math.min(size.X,size.Y)*.87 else math.min(size.X*.82, size.Y*.60) * (if reduced then .28 else 1)
		art.Size = UDim2.fromOffset(edge, edge*468/512)
	end
	fit()
	local resize = sky:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	veil.Destroying:Once(function() resize:Disconnect() end)
	local scale = Instance.new("UIScale",art)
	local seam = .447
	local halves = {}
	for i = 0,1 do
		local half = Instance.new("Frame")
		half.Name = if i==0 then "Lid" else "Base"
		local height = if i==0 then seam else 1-seam
		half.BackgroundTransparency = 1
		half.Size = UDim2.fromScale(1,height)
		half.Position = UDim2.fromScale(0,i*seam)
		half.ClipsDescendants = true
		half.Parent = art
		local stamp = Instance.new("ImageLabel")
		stamp.Name = "CompanionVault"
		stamp.BackgroundTransparency = 1
		stamp.ImageContent = content
		stamp.ScaleType = Enum.ScaleType.Fit
		stamp.Position = UDim2.fromScale(0,-i*seam/height)
		stamp.Size = UDim2.fromScale(1,1/height)
		stamp.Parent = half
		table.insert(halves, stamp)
	end
	if reduced then return function() end end
	local rays = {}
	for i=1,18 do
		local ray = Instance.new("Frame")
		ray.Name = "Spark"
		ray.AnchorPoint = Vector2.new(.5,.5)
		ray.BackgroundColor3 = if i%3==0 then Color3.fromRGB(255,203,87) else Color3.fromRGB(88,250,255)
		ray.BorderSizePixel = 0
		ray.Rotation = i*20
		ray.Parent = art
		table.insert(rays,ray)
	end
	local finished = false
	return function(t)
		if finished then return end
		if t>=1.43 then
			finished = true
			veil:Destroy()
			return
		end
		local split = smooth((t-.83)/.6)
		local burst = smooth((t-.76)/.64)
		veil.BackgroundTransparency = smooth((t-1.05)/.31)
		scale.Scale = .79 + .21*smooth(t/.36) - .06*smooth((t-.62)/.21) + .26*split
		for i, stamp in halves do
			local half = stamp.Parent :: Frame
			half.Position = UDim2.fromScale(0,if i==1 then -.68*split else seam+.55*split)
			stamp.ImageTransparency = split
		end
		for i,ray in rays do
			local a = math.rad(ray.Rotation)
			local r = .05+burst*(.56+i%4*.1)
			ray.Position = UDim2.fromScale(.5+math.cos(a)*r,seam+math.sin(a)*r)
			ray.Size = UDim2.new(.18*math.sin(burst*math.pi),0,0,2+i%2)
			ray.BackgroundTransparency = 1-math.sin(burst*math.pi)
		end
	end
end
return Chest
