--!strict
-- Verify the packaged frame stream with the actual playback code and an in-memory image.
local rb,fs,luau,serde=require("@lune/roblox"),require("@lune/fs"),require("@lune/luau"),require("@lune/serde")
local place=rb.deserializePlace(fs.readFile(require("@lune/process").args[1]))
local root=place:GetService("StarterPlayer").StarterPlayerScripts.CrosswireClient
assert(root.Screens.OpeningScreen.Source:find("RealmArt"))
local ui=root.UI
local time,reduced,stopped,destroyed=0,false,false,false
local tick,cleanup
local hashes={}
local image={}
function image:WritePixelsBuffer(_,size,data)
	assert(size.X==864 and size.Y==486 and buffer.len(data)==864*486*4)
	table.insert(hashes,serde.hash("sha256",buffer.tostring(data)))
end
function image:Destroy() destroyed=true end
local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local bytes={[61]=0}
for i=1,64 do bytes[alphabet:byte(i)]=i-1 end
local function decode(_,b)
	local length=buffer.len(b)
	local raw=buffer.create(length/4*3)
	local pos=0
	for i=0,length-4,4 do
		local x=bytes[buffer.readu8(b,i)]*262144+bytes[buffer.readu8(b,i+1)]*4096+bytes[buffer.readu8(b,i+2)]*64+bytes[buffer.readu8(b,i+3)]
		buffer.writeu8(raw,pos,bit32.rshift(x,16))
		buffer.writeu8(raw,pos+1,bit32.rshift(x,8))
		buffer.writeu8(raw,pos+2,x)
		pos+=3
	end
	for j=1,2 do if buffer.readu8(b,length-j)==61 then pos-=1 end end
	return buffer.readstring(raw,0,pos)
end
local services={
	RunService={IsClient=function() return true end,Heartbeat={Connect=function(_,cb)
		tick=cb
		return {Disconnect=function() stopped=true end}
	end}},
	Players={LocalPlayer={GetAttribute=function() return reduced end}},
	AssetService={CreateEditableImage=function() return image end},
	EncodingService={
		Base64Decode=decode,
		DecompressBuffer=function(_,b) return buffer.fromstring(serde.decompress("zstd",b)) end,
	}
}
local env=table.clone(rb)
env.game={GetService=function(_,name) return services[name] end}
env.script=ui.LivingHangar
env.os={clock=function() return time end}
env.Content={fromObject=function(o) return o end}
env.Enum={CompressionAlgorithm={Zstd=true}}
local cache={}
env.require=function(m)
	if not cache[m] then cache[m]=luau.load(m.Source)() end
	return cache[m]
end
local mount=luau.load(ui.LivingHangar.Source,{environment=env,injectGlobals=true})()
local screen={IsA=function(_,name) return name=="ScreenGui" end,Enabled=true,Parent={}}
local label={Parent=screen,Visible=true,IsA=function(_,name) return name=="GuiObject" end,Destroying={Once=function(_,cb) cleanup=cb end}}
mount(label)
for i=1,63 do time=i/16 tick() end
assert(#hashes==64)
local expected=string.split(fs.readFile("tools/blackline/checks/illustrated.sha256"):gsub("\r",""),"\n")
for i,h in hashes do assert(h==expected[i],"Frame mismatch "..i) end
local seen={}
for _,h in hashes do assert(not seen[h]) seen[h]=true end
screen.Enabled=false time=4 tick() assert(#hashes==64)
screen.Enabled=true reduced=true tick() assert(hashes[65]==hashes[1])
cleanup() assert(destroyed and stopped)
print("64 unique frames, hidden pause, reduced motion and cleanup passed")
