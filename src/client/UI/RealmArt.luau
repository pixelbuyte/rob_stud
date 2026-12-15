--!strict
-- Each illustrated environment is decoded only when it is first needed.
local Art = {}
local cache: {[string]:EditableImage} = {}
local function texture(key:string):EditableImage
	if cache[key] then return cache[key] end
	local source=assert(script.Parent:FindFirstChild("Realm"..key)) :: ModuleScript
	local pack=require(source)
	local codec=game:GetService("EncodingService")
	local rgba=codec:DecompressBuffer(codec:Base64Decode(buffer.fromstring(pack.rgba)),Enum.CompressionAlgorithm.Zstd)
	local size=Vector2.new(pack.width,pack.height)
	assert(buffer.len(rgba)==size.X*size.Y*4)
	local image=assert(game:GetService("AssetService"):CreateEditableImage({Size=size}))
	image:WritePixelsBuffer(Vector2.zero,size,rgba)
	cache[key]=image
	return image
end
-- Use live particles rather than streaming full video frames for each backdrop.
local colors = {
	Hangar=Color3.fromRGB(255,170,61), Cairn=Color3.fromRGB(222,176,255),
	Aerie=Color3.fromRGB(125,235,255), Buoy=Color3.fromRGB(255,186,77),
	Brineback=Color3.fromRGB(109,255,196),
}
local function animate(bg:ImageLabel,key:string)
	local run=game:GetService("RunService")
	if not run:IsClient() then return end
	local player=game:GetService("Players").LocalPlayer
	local lobby=key=="Hangar"
	local layer=Instance.new("Frame")
	layer.Name="Atmosphere"
	layer.BackgroundTransparency=1
	layer.Size=UDim2.fromScale(1,1)
	layer.ClipsDescendants=true
	layer.ZIndex=0
	layer.Parent=bg
	local count=if lobby then 18 else 32
	local lights:{Frame}={}
	for i=1,count+(if lobby then 24 else 0) do
		local dot=Instance.new("Frame")
		dot.AnchorPoint=Vector2.one*.5
		dot.BackgroundColor3=if i>count then Color3.fromRGB(110,248,255) else colors[key]
		dot.BorderSizePixel=0
		dot.ZIndex=0
		Instance.new("UICorner",dot).CornerRadius=UDim.new(1,0)
		dot.Parent=layer
		lights[i]=dot
	end
	local last=-1
	local tickConnection=run.RenderStepped:Connect(function()
		local now=os.clock()
		if now-last<1/30 then return end
		last=now
		layer.Visible=player:GetAttribute("Setting_reduceMotion")~=true
		if not layer.Visible then return end
		local ancestor:Instance?=bg
		while ancestor do
			if ancestor:IsA("GuiObject") and not ancestor.Visible then return end
			if ancestor:IsA("ScreenGui") and not ancestor.Enabled then return end
			ancestor=ancestor.Parent
		end
		local size=bg.AbsoluteSize
		local w=math.max(size.X,size.Y*16/9)
		local h=w*9/16
		local t=now/4
		for i,dot in lights do
			local p=(t*(i%2+1)+i*.618)%1
			local x=(i*.763)%1+.05*math.sin(2*math.pi*p+i)
			local y=.98-p*.9
			local d=math.max(2,w/480*(1+i%3*.45))
			if i>count then
				local j=i-count-1
				local a=2*math.pi*(t+math.floor(j/8)/3-j%8/160)
				x=.435+.161*math.cos(a)
				y=.648+.019*math.sin(a)
				dot.Size=UDim2.fromOffset(w*.009,h*.005)
				dot.BackgroundTransparency=.06+.115*(j%8)
			else
				if lobby then x=.379+(x-.5)*.055-p*.026 y=.366-p*.16
				elseif key=="Cairn" then y=1-y end
				dot.Size=UDim2.fromOffset(d,d)
				dot.BackgroundTransparency=1-.88*math.sin(p*math.pi)
			end
			dot.Position=UDim2.new(.5,(x-.5)*w,.5,(y-.5)*h)
		end
	end)
	bg.Destroying:Once(function() tickConnection:Disconnect() end)
end
function Art.mount(parent:Instance,key:string):ImageLabel?
	local bg=Instance.new("ImageLabel")
	bg.Name="Realm"..key
	bg.BackgroundTransparency=1
	bg.Size=UDim2.fromScale(1,1)
	bg.ScaleType=Enum.ScaleType.Crop
	bg.ZIndex=0
	local playing,message=pcall(function()
		require(script.Parent.LivingHangar)(bg,if key=="Hangar" then nil else key)
	end)
	if playing then bg.Parent=parent return bg end
	warn("Still fallback",key,message)
	local ok,image=pcall(texture,key)
	if not ok then bg:Destroy() warn("Realm art unavailable",key,image) return nil end
	bg.ImageContent=Content.fromObject(image)
	bg.ZIndex=0
	bg.Parent=parent
	animate(bg,key)
	return bg
end
return Art
