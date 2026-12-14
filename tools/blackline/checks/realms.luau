--!strict
-- Run in a local Studio copy with Play stopped.
assert(game:GetService("RunService"):IsStudio() and not game:GetService("RunService"):IsRunning())
local ui=game.StarterPlayer.StarterPlayerScripts.CrosswireClient.UI
local art=require(ui.RealmArt)
local stage=require(ui.SkyStage)
local styles=require(game.ReplicatedStorage.CrosswireShared.CompanionStyles)
local result={}
for _,key in {"Hangar","Cairn","Aerie","Buoy","Brineback"} do
	local root=Instance.new("Frame")
	local panel=assert(art.mount(root,key),key)
	assert(panel.ImageContent.Object.Size.X>=800)
	root:Destroy()
	for _,scene in styles.scenes[key] or {} do
		local vp=Instance.new("ViewportFrame")
		vp:SetAttribute("Illustrated",true)
		vp.Size=UDim2.fromOffset(960,540)
		local draw,dispose=stage.build(vp,key,key,scene,false)
		local wake=false
		for i=0,192 do
			draw(i/20)
			local cam=assert(vp.CurrentCamera)
			assert(cam.CFrame.Position.Magnitude<1000,scene)
			if scene=="Relay" and i==56 then
				local slash=vp:FindFirstChild("Wake",true)
				wake=slash and slash.Transparency<1
			end
		end
		assert(scene~="Relay" or wake,"No contact arc")
		dispose()
		vp:Destroy()
		result[scene]=193
	end
end
return result
