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
local run=game:GetService("RunService")
local keys=game:GetService("UserInputService")
local settings=require(game.ReplicatedStorage.CrosswireShared.PortWildlife)
local labels: {[string]:string}={
	Gadget_C="C   /   COMPASS",
	Gadget_D="D   /   RETURN BEACON",
	Gadget_SmartReconGoggles="RECON   /   OPTICS",
}
local points={"N","NE","E","SE","S","SW","W","NW"}
local function bearing(direction:Vector3):number
	return math.deg(math.atan2(direction.X,-direction.Z))%360
end
local function turn(current:number,target:number):string
	local delta=(target-current+180)%360-180
	if math.abs(delta)<3 then return "AHEAD" end
	return string.format("%s %d°",if delta>0 then "R" else "L",math.round(math.abs(delta)))
end

local dismiss: (() -> ())? = nil
local function exhibit(model:Model)
	local name=labels[model.Name]
	local character=player.Character
	local camera=workspace.CurrentCamera
	local hum=character and character:FindFirstChildOfClass("Humanoid")
	if not name or not character or not camera or not hum or hum.Health<=0 then return end
	local input=require(script.Parent.InputController)
	if input.mode()~="Foot" then return end
	if dismiss then dismiss() end
	local screen=kit.screen("PrototypeView",42)
	local optics=model.Name=="Gadget_SmartReconGoggles"
	local beacon=model.Name=="Gadget_D"
	local anchor=character:GetPivot().Position
	local savedHeading:number?=nil
	local index=if optics then 2 else 1
	local scales=settings.Pilot.Zoom
	local start=os.clock()
	local panel=Instance.new("Frame")
	panel.AnchorPoint=Vector2.new(.5,0)
	panel.Position=UDim2.fromScale(.5,.145)
	panel.Size=UDim2.new(.9,0,0,90)
	panel.BackgroundColor3=Color3.fromRGB(12,28,47)
	panel.BackgroundTransparency=.08
	panel.Parent=screen
	local limit=Instance.new("UISizeConstraint",panel)
	limit.MaxSize=Vector2.new(390,90)
	Instance.new("UICorner",panel)
	local cyan=Color3.fromRGB(96,233,255)
	local pane=Instance.new("ViewportFrame")
	pane.Size=UDim2.fromOffset(68,68)
	pane.Position=UDim2.fromOffset(4,10)
	pane.BackgroundTransparency=1
	pane.Ambient=Color3.fromRGB(180,201,222)
	pane.LightColor=Color3.fromRGB(255,226,197)
	pane.Parent=panel
	local art=model:Clone()
	local interaction=art:FindFirstChild("Interaction")
	if interaction then interaction:Destroy() end
	art.Parent=pane
	local box,size=art:GetBoundingBox()
	local cam=Instance.new("Camera")
	cam.FieldOfView=36
	cam.Parent=pane
	pane.CurrentCamera=cam

	local reading=Instance.new("TextLabel")
	reading.Size=UDim2.new(1,-84,0,40)
	reading.Position=UDim2.fromOffset(74,3)
	reading.BackgroundTransparency=1
	reading.Font=Enum.Font.GothamBold
	reading.TextColor3=cyan
	reading.TextScaled=true
	reading.TextXAlignment=Enum.TextXAlignment.Left
	reading.Parent=panel
	Instance.new("UITextSizeConstraint",reading).MaxTextSize=15
	local function button(text:string,x:number,width:UDim,callback:()->())
		local b=Instance.new("TextButton")
		b.Position=UDim2.new(if x<0 then 1 else 0,x,0,44)
		b.Size=UDim2.new(width,UDim.new(0,42))
		b.Font=Enum.Font.GothamBold
		b.BackgroundColor3=Color3.fromRGB(24,52,82)
		b.TextColor3=Color3.new(1,1,1)
		b.Text=text
		b.TextScaled=true
		b.Parent=panel
		Instance.new("UITextSizeConstraint",b).MaxTextSize=13
		Instance.new("UICorner",b)
		b.Activated:Connect(callback)
	end
	local function use()
		if optics then index=index%#scales+1
		elseif beacon then anchor=character:GetPivot().Position
		else savedHeading=bearing(camera.CFrame.LookVector) end
	end

	-- Let the normal camera update its own FOV each frame. Undo only our last write.
	local original:number?=nil
	local written:number?=nil
	local function restore()
		if original and written and math.abs(camera.FieldOfView-written)<.01 then
			camera.FieldOfView=original
		end
		original,written=nil,nil
	end
	local keyListener:RBXScriptConnection?=nil
	local closed=false
	local function close()
		if closed then return end
		closed=true
		dismiss=nil
		run:UnbindFromRenderStep("IslandRestoreLens")
		run:UnbindFromRenderStep("IslandReadout")
		restore()
		if keyListener then keyListener:Disconnect() end
		screen:Destroy()
	end
	dismiss=close
	local action=if optics then "ZOOM" elseif beacon then "MOVE PIN" else "SET COURSE"
	button(if keys.TouchEnabled then action else "[J]  "..action,74,UDim.new(1,-162),use)
	button(if keys.TouchEnabled then "CLOSE" else "[K]  CLOSE",-84,UDim.new(0,80),close)
	keyListener=keys.InputBegan:Connect(function(i,processed)
		if processed or keys:GetFocusedTextBox() then return end
		if i.KeyCode==Enum.KeyCode.J then use()
		elseif i.KeyCode==Enum.KeyCode.K then close() end
	end)
	if optics then run:BindToRenderStep("IslandRestoreLens",Enum.RenderPriority.Camera.Value-1,restore) end
	local previous=-math.huge
	run:BindToRenderStep("IslandReadout",Enum.RenderPriority.Camera.Value+6,function()
		local elapsed=os.clock()-start
		if not screen.Parent or not model:IsDescendantOf(workspace) or elapsed>=settings.TrialSeconds
			or player:GetAttribute("FlowState")~="InMatch" or input.mode()~="Foot"
			or character~=player.Character or hum.Health<=0 or camera~=workspace.CurrentCamera then
			close()
			return
		end
		local scale=scales[index]
		if optics and scale>1 then
			local base=camera.FieldOfView
			original=base
			camera.FieldOfView=math.deg(2*math.atan(math.tan(math.rad(base/2))/scale))
			written=camera.FieldOfView
		end
		if elapsed-previous<settings.PoseStep then return end
		previous=elapsed
		local t=if player:GetAttribute("Setting_reduceMotion")==true then 0 else elapsed
		cam.CFrame=CFrame.lookAt(box.Position+Vector3.new(math.sin(t),.38,math.cos(t))*size.Magnitude*1.8,box.Position)
		local angle=bearing(camera.CFrame.LookVector)
		local detail=string.format("%s  %03d°",points[math.round(angle/45)%8+1],math.round(angle)%360)
		if beacon then
			local delta=anchor-character:GetPivot().Position
			local flat=Vector3.new(delta.X,0,delta.Z)
			detail=if flat.Magnitude<3 then "AT PIN" else string.format("%d STUDS    %s",math.round(flat.Magnitude),turn(angle,bearing(flat)))
		elseif optics then detail=scale.."×    "..detail
		elseif savedHeading then detail..="    "..turn(angle,savedHeading) end
		reading.Text=string.format("%s    %02ds\n%s",name,math.ceil(settings.TrialSeconds-elapsed),detail)
	end)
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
