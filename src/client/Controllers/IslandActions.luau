--!strict
local player=game:GetService("Players").LocalPlayer
local services=game:GetService("ProximityPromptService")
local screens=script.Parent.Parent.Screens
local kit=require(script.Parent.Parent.UI.Kit)
local progress=require(game.ReplicatedStorage.CrosswireShared.Progression)
local Actions={}
local function trial()
	if workspace:FindFirstChild("HQTrial") then return end
	local course=Instance.new("Folder")
	course.Name="HQTrial"
	course.Parent=workspace
	local began=os.clock()
	local gate=Instance.new("Part")
	gate.Anchored=true
	gate.Shape=Enum.PartType.Cylinder
	gate.Size=Vector3.new(.15,6,6)
	gate.CanCollide,gate.CanTouch,gate.CanQuery=false,false,false
	gate.Material=Enum.Material.Neon
	gate.Color=Color3.fromRGB(55,235,218)
	gate.Transparency=.16
	gate.Parent=course
	local icon=Instance.new("BillboardGui")
	icon.Size=UDim2.fromOffset(160,40)
	icon.StudsOffset=Vector3.new(0,3,0)
	icon.AlwaysOnTop=true
	icon.Parent=gate
	local label=Instance.new("TextLabel")
	label.Size=UDim2.fromScale(1,1)
	label.Font=Enum.Font.GothamBold
	label.BackgroundColor3=Color3.fromRGB(15,29,51)
	label.TextColor3=gate.Color
	label.TextSize=16
	label.Parent=icon
	for i,pos in {Vector3.new(28,600.2,20),Vector3.new(25,600.2,-19),Vector3.new(-24,600.2,-19),Vector3.new(-26,600.2,22),Vector3.new(10,600.2,27)} do
		gate.CFrame=CFrame.new(pos)*CFrame.Angles(0,0,math.pi/2)
		repeat
			task.wait(.08)
			local elapsed=os.clock()-began
			label.Text=string.format("%02d / 05    %.1fs",i,elapsed)
			local char=player.Character
			if not char or player:GetAttribute("FlowState")~="HQ" or elapsed>60 then
				course:Destroy()
				kit.toast("TRIAL ENDED")
				return
			end
		until (char:GetPivot().Position-pos).Magnitude<5
	end
	course:Destroy()
	kit.toast(string.format("HQ CIRCUIT   /   %.2f seconds",os.clock()-began))
end
local function exhibit(model:Model)
	local pg=player:FindFirstChildOfClass("PlayerGui")
	if not pg or pg:FindFirstChild("PrototypeView") then return end
	local screen=kit.screen("PrototypeView",42)
	local pane=Instance.new("ViewportFrame")
	pane.Size=UDim2.fromScale(.32,.42)
	pane.Position=UDim2.fromScale(.66,.28)
	pane.BackgroundColor3=Color3.fromRGB(12,28,47)
	pane.Ambient=Color3.fromRGB(180,201,222)
	pane.LightColor=Color3.fromRGB(255,226,197)
	pane.Parent=screen
	Instance.new("UICorner",pane)
	local art=model:Clone()
	local interaction=art:FindFirstChild("Interaction")
	if interaction then interaction:Destroy() end
	art.Parent=pane
	local box,size=art:GetBoundingBox()
	local cam=Instance.new("Camera")
	cam.FieldOfView=36
	cam.Parent=pane
	pane.CurrentCamera=cam
	local title=Instance.new("TextButton")
	title.Size=UDim2.fromScale(1,.17)
	title.BackgroundColor3=Color3.fromRGB(24,52,82)
	title.Font=Enum.Font.GothamBold
	title.TextColor3=Color3.fromRGB(96,233,255)
	title.TextSize=14
	title.Text=string.upper(model.Name:gsub("_"," ")).."   /   CLOSE"
	title.Parent=pane
	title.Activated:Connect(function() screen:Destroy() end)
	local start=os.clock()
	while screen.Parent and player:GetAttribute("FlowState")=="InMatch" and os.clock()-start<8 do
		local t=os.clock()-start
		local d=size.Magnitude*1.9*math.max(1,pane.AbsoluteSize.Y/math.max(1,pane.AbsoluteSize.X))
		cam.CFrame=CFrame.lookAt(box.Position+Vector3.new(math.sin(t),.38,math.cos(t))*d,box.Position)
		task.wait(1/30)
	end
	screen:Destroy()
end
function Actions.activate(id:string,model:Model?)
	if id=="Heal" then return end
	local state=player:GetAttribute("FlowState")
	if state=="InMatch" then
		local item=progress.shopItem(id)
		if item then
			require(screens.ShopScreen).open(nil,{item=id})
		elseif model then
			exhibit(model)
		end
		return
	end
	if state~="HQ" then return end
	local species=id:match("^Try_(%a+)$")
	if species then
		if require(script.Parent.CompanionController).preview(species) then
			kit.toast("TRYING "..string.upper(species).."   /   30s")
		end
	elseif id=="Guide" then require(screens.FieldGuide).open()
	elseif id=="Shop" then require(screens.Storefront).open()
	elseif id=="Cups" then require(script.Parent.Parent.UI.TrophyCabinet).open()
	elseif id=="Contracts" then require(screens.Armory.ContractsPanel).open()
	elseif id=="Items" then require(screens.Armory.MyItemsPanel).open()
	elseif id=="Daily" then require(screens.ShopScreen).open("Daily")
	elseif id=="Trial" then trial()
	elseif id=="Ride" then kit.toast("NIGHTSHIFT   /   Ride your team's bike on Breakwater to equip armor.")
	end
end
function Actions.start()
	services.PromptTriggered:Connect(function(prompt,p)
		if p~=player or prompt.Name~="IslandAction" then return end
		local id=prompt:GetAttribute("Action")
		if type(id)=="string" then Actions.activate(id,prompt:FindFirstAncestorOfClass("Model")) end
	end)
end
return Actions
