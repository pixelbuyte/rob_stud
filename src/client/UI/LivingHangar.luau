--!strict
-- Illustrated character cels over a separately animated island. Each frame is independent so slow devices skip ahead.
local Run=game:GetService("RunService")
local codec=game:GetService("EncodingService")
local function unpackFrame(str:string):buffer
	return codec:DecompressBuffer(codec:Base64Decode(buffer.fromstring(str)),Enum.CompressionAlgorithm.Zstd)
end
local function visible(bg:Instance):boolean
	local parent:Instance?=bg
	while parent do
		if parent:IsA("GuiObject") and not parent.Visible then return false end
		if parent:IsA("ScreenGui") then return parent.Enabled and parent.Parent~=nil end
		parent=parent.Parent
	end
	return false
end
return function(bg:ImageLabel,realm:string?)
	local prefix=if realm then "Breeze"..realm else "Flight"
	local size=if realm then Vector2.new(800,450) else Vector2.new(864,486)
	local fps=if realm then 12 else 16
	local source=assert(script.Parent:FindFirstChild(prefix.."Base")) :: ModuleScript
	local base=unpackFrame(require(source))
	local length=buffer.len(base)
	assert(length==size.X*size.Y*4)
	local pixels=buffer.create(length)
	local image=assert(game:GetService("AssetService"):CreateEditableImage({Size=size}))
	local timing:{number}?=if realm then nil else require(script.Parent.FlightTiming)
	local cache:{[number]:buffer}={}
	local function blit(spans:buffer,shift:number)
		local pos=0
		while pos<buffer.len(spans) do
			local dest=buffer.readu32(spans,pos)+shift
			local n=buffer.readu16(spans,pos+4)*4
			buffer.copy(pixels,dest,spans,pos+6,n)
			pos+=6+n
		end
	end
	local function actor(id:number,shift:number)
		if not cache[id] then
			local module=assert(script.Parent:FindFirstChild("FlightPose"..math.floor(id/3))) :: ModuleScript
			local poses:{string}=require(module)
			cache[id]=unpackFrame(poses[id%3+1])
		end
		blit(cache[id],shift)
	end
	local previous=-1
	local function draw(index:number)
		if index==previous then return end
		local module=assert(script.Parent:FindFirstChild(prefix..math.floor(index/8))) :: ModuleScript
		local group:{string}=require(module)
		local spans=unpackFrame(group[index%8+1])
		buffer.copy(pixels,0,base)
		blit(spans,0)
		if timing then
			local key=4*index
			actor(timing[key+1],timing[key+2])
			actor(timing[key+3],0)
			actor(timing[key+4],0)
		end
		image:WritePixelsBuffer(Vector2.zero,size,pixels)
		previous=index
	end
	local ok,err=pcall(draw,0)
	if not ok then image:Destroy() error(tostring(err)) end
	bg.ImageContent=Content.fromObject(image)
	local connection:RBXScriptConnection?
	if Run:IsClient() then
		local player=game:GetService("Players").LocalPlayer
		local start=os.clock()
		local busy=false
		connection=Run.Heartbeat:Connect(function()
			if busy or bg.ImageTransparency==1 or not visible(bg) then return end
			local frame=if player:GetAttribute("Setting_reduceMotion")==true then 0 else math.floor((os.clock()-start)*fps)%(4*fps)
			if previous==frame then return end
			busy=true
			local success,message=pcall(draw,frame)
			busy=false
			if not success then
				if connection then connection:Disconnect() end
				warn("Paused illustrated background",message)
			end
		end)
	end
	bg.Destroying:Once(function()
		if connection then connection:Disconnect() end
		image:Destroy()
	end)
end
