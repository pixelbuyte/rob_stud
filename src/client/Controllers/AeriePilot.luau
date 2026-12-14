--!strict
-- Optional first-person view for the scout bond. The server flies the bird.
local Players = game:GetService("Players")
local Run = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local shared = game.ReplicatedStorage.CrosswireShared
local tune = require(shared.PortWildlife).Pilot
local input = require(script.Parent.InputController)
local camera = require(script.Parent.CameraController)
local player = Players.LocalPlayer
local Pilot = {}
function Pilot.start()
	local launch=require(shared.Net).event("AerieLaunch")
	local requestUntil=0
	local strike = require(shared.Net).event("AerieDive")
	local remote = require(shared.Net).unreliable("AerieControl")
	local gui = Instance.new("ScreenGui")
	gui.Name, gui.ResetOnSpawn, gui.DisplayOrder = "AerieView", false, 32
	gui.Parent = player:WaitForChild("PlayerGui")
	local function button(label:string,x:number,y:number,width:number)
		local b = Instance.new("TextButton")
		b.Name,b.Text = label,label
		b.Size,b.Position = UDim2.fromOffset(width,44), UDim2.fromScale(x,y)
		b.AnchorPoint = Vector2.new(.5,.5)
		b.BackgroundColor3,b.TextColor3 = Color3.fromRGB(10,27,46),Color3.fromRGB(114,242,255)
		b.Font,b.TextSize = Enum.Font.GothamBold,14
		Instance.new("UICorner",b)
		local edge = Instance.new("UIStroke",b)
		edge.ApplyStrokeMode,edge.Color = Enum.ApplyStrokeMode.Border,b.TextColor3
		b.Parent = gui
		return b
	end
	local toggle = button("AERIE",.5,.30,246)
	local hint = button("W S  MOVE    A D  TURN    SPACE / CTRL  HEIGHT    MOUSE  LOOK",.5,.89,520)
	hint.AutoButtonColor = false
	local held:{[InputObject]:Enum.KeyCode} = {}
	local pads = {}
	for _,v in {
		{"W","GO",.16,.54},{"S","BACK",.16,.79},{"A","LEFT",.07,.665},
		{"D","RIGHT",.25,.665},{"Space","UP",.88,.55},{"LeftControl","DOWN",.88,.73}
	} do
		local b=button(v[2] :: string,v[3] :: number,v[4] :: number,60)
		table.insert(pads,b)
		b.InputBegan:Connect(function(i)
			if i.UserInputType==Enum.UserInputType.Touch then held[i]=Enum.KeyCode[v[1] :: string] end
		end)
	end
	UIS.InputEnded:Connect(function(i) held[i]=nil end)
	local function down(key:Enum.KeyCode):number
		if UIS:GetFocusedTextBox() then return 0 end
		if UIS:IsKeyDown(key) then return 1 end
		for _,k in held do if k==key then return 1 end end
		return 0
	end
	local bird:Model? = nil
	local flying = false
	local zoom = button("ZOOM",.37,.72,106)
	local dive = button("DIVE",.63,.72,106)
	local sight=Instance.new("TextLabel")
	sight.BackgroundTransparency=1
	sight.Size=UDim2.fromOffset(32,32)
	sight.AnchorPoint=Vector2.new(.5,.5)
	sight.Position=UDim2.fromScale(.5,.5)
	sight.Text,sight.TextSize,sight.TextColor3="+",26,Color3.fromRGB(107,249,255)
	sight.TextStrokeTransparency=.35
	sight.Parent=gui
	gui.ScreenInsets=Enum.ScreenInsets.DeviceSafeInsets
	local function layout()
		local size=gui.AbsoluteSize
		if size.X<=0 or size.Y<=0 then return end
		local compact=size.X<620
		hint.Size=UDim2.fromOffset(math.min(size.X-16,520),40)
		hint.TextWrapped=true
		if not UIS.TouchEnabled then return end
		local width=math.clamp(math.floor(size.X*.098),44,60)
		local x=width+12
		local y=math.floor(size.Y*.67)
		local gap=width*.5+4
		local points={{x,y-48},{x,y+48},{x-gap,y},{x+gap,y},{size.X-x,y-25},{size.X-x,y+25}}
		for i,pad in pads do
			pad.Position=UDim2.fromOffset(points[i][1],points[i][2])
			pad.Size=UDim2.fromOffset(width,44)
			pad.TextSize=if compact then 11 else 14
		end
		local w=math.min(106,math.floor((size.X-24)/2))
		for i,b in {zoom,dive} do
			b.Size=UDim2.fromOffset(w,44)
			b.Position=UDim2.new(.5,(i*2-3)*(w/2+4),1,-29)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()
	local index,pitch,yaw=1,tune.Pitch,0
	local oldFov=tune.Fov
	local oldMouse=UIS.MouseBehavior
	local function mag(step:number)
		if flying then index=(index-1+step)%#tune.Zoom+1 end
	end
	local function command()
		local cam=workspace.CurrentCamera
		if flying and cam and bird and not bird:GetAttribute("DiveUsed") then
			strike:FireServer(cam.CFrame.LookVector)
		end
	end
	local function look(x:number,y:number)
		local gain=tune.Sensitivity/tune.Zoom[index]
		pitch=math.clamp(pitch-y*gain,-80,65)
		yaw=math.clamp(yaw-x*gain,-20,20)
	end
	zoom.Activated:Connect(function() mag(1) end)
	dive.Activated:Connect(command)
	UIS.InputChanged:Connect(function(i,processed)
		if not flying or processed or UIS:GetFocusedTextBox() then return end
		if i.UserInputType==Enum.UserInputType.MouseWheel then mag(math.sign(i.Position.Z))
		elseif i.UserInputType==Enum.UserInputType.Touch and not held[i] then look(i.Delta.X,i.Delta.Y) end
	end)
	local before = Enum.CameraType.Custom
	local clock = 0
	local function stop()
		if not flying then return end
		flying=false
		UIS.MouseBehavior=oldMouse
		local art=workspace:FindFirstChild("WildAerie_"..player.UserId) or workspace:FindFirstChild("WildAerie")
		if art and art:IsA("Model") then for _,v in art:GetDescendants() do if v:IsA("BasePart") then v.LocalTransparencyModifier=0 end end end
		table.clear(held)
		if input.mode()=="Aerie" then
			input.setMode("Foot")
			camera.setSuspended(false)
			local cam=workspace.CurrentCamera
			if cam then cam.CameraType=before cam.FieldOfView=oldFov end
		end
	end
	local function switch()
		if flying then stop() return end
		local cam = workspace.CurrentCamera
		if input.mode()~="Foot" or not cam then return end
		if not bird then
			if gui.Enabled and os.clock()>requestUntil then
				requestUntil=os.clock()+2
				launch:FireServer()
			end
			return
		end
		before=cam.CameraType
		oldFov,oldMouse=cam.FieldOfView,UIS.MouseBehavior
		index,pitch,yaw=1,tune.Pitch,0
		flying=true
		input.setMode("Aerie")
		camera.setSuspended(true)
	end
	toggle.Activated:Connect(switch)
	UIS.InputBegan:Connect(function(i,processed)
		if flying and not processed and not UIS:GetFocusedTextBox() then
			if i.KeyCode==Enum.KeyCode.Z or i.UserInputType==Enum.UserInputType.MouseButton2 then mag(1)
			elseif i.KeyCode==Enum.KeyCode.F or i.UserInputType==Enum.UserInputType.MouseButton1 then command() end
		end
		if i.KeyCode==Enum.KeyCode.Y and not processed and not UIS:GetFocusedTextBox() then switch() end
	end)
	UIS.WindowFocusReleased:Connect(stop)
	gui.Enabled=false
	Run:BindToRenderStep("AerieCamera",Enum.RenderPriority.Camera.Value+5,function(dt)
		local m=workspace:FindFirstChild("Bond_Aerie_"..player.UserId) or workspace:FindFirstChild("Aerie")
		local left=if m then (m:GetAttribute("ScoutUntil") or 0)-workspace:GetServerTimeNow() else 0
		local char=player.Character
		local h=char and char:FindFirstChildOfClass("Humanoid")
		if m and m:GetAttribute("FieldOwner")==player.UserId and not m:GetAttribute("Tamer") and left<=0
			and player:GetAttribute("FlowState")=="InMatch" and h and h.Health>0 then
			stop()
			bird=nil
			gui.Enabled=true
			toggle.Position=UDim2.fromScale(.5,.82)
			toggle.Text=if UIS.TouchEnabled then "FLY AERIE" else "[Y]   FLY AERIE"
			zoom.Visible,dive.Visible,sight.Visible,hint.Visible=false,false,false,false
			for _,b in pads do b.Visible=false end
			return
		end
		if not m or not m:IsA("Model") or not m.PrimaryPart or left<=0 or m:GetAttribute("Tamer")~=player.UserId
			or player:GetAttribute("FlowState")~="InMatch" or not h or h.Health<=0 then
			stop()
			bird=nil
			gui.Enabled=false
			return
		end
		bird=m
		toggle.Position=UDim2.fromScale(.5,.30)
		if requestUntil>os.clock() and not flying then
			requestUntil=0
			switch()
		end
		gui.Enabled=true
		toggle.Text=string.format("%s%s   /   %02ds",if UIS.TouchEnabled then "" else "[Y]   ",
			if flying then "RETURN TO PLAYER" else "PILOT AERIE",math.ceil(left))
		zoom.Visible,dive.Visible,sight.Visible=flying,flying,flying
		zoom.Text=(if UIS.TouchEnabled then "" else "[Z]  ")..tune.Zoom[index].."x"
		dive.Text=if m:GetAttribute("DiveUsed") then "USED" elseif UIS.TouchEnabled then "DIVE" else "[F]  DIVE"
		hint.Visible=flying and not UIS.TouchEnabled
		for _,b in pads do b.Visible=flying and UIS.TouchEnabled end
		if not flying then return end
		local cam=workspace.CurrentCamera
		if not cam or input.mode()~="Aerie" then stop() return end
		h:Move(Vector3.zero)
		h.Jump=false
		clock+=dt
		if clock>=1/tune.SendHz then
			clock=0
			local k=Enum.KeyCode
			local axes=Vector3.new(down(k.D)-down(k.A),down(k.Space)-down(k.LeftControl),down(k.W)-down(k.S))
			remote:FireServer(if axes.Magnitude>1 then axes.Unit else axes)
		end
		local art=workspace:FindFirstChild("WildAerie_"..player.UserId) or workspace:FindFirstChild("WildAerie")
		if art and art:IsA("Model") and art.PrimaryPart and art.PrimaryPart.LocalTransparencyModifier~=1 then
			for _,v in art:GetDescendants() do if v:IsA("BasePart") then v.LocalTransparencyModifier=1 end end
		end
		if UIS.MouseEnabled and not UIS.TouchEnabled then
			UIS.MouseBehavior=Enum.MouseBehavior.LockCenter
			local delta=UIS:GetMouseDelta()
			look(delta.X,delta.Y)
		end
		pitch=math.clamp(pitch+(down(Enum.KeyCode.Up)-down(Enum.KeyCode.Down))*dt*tune.LookRate/tune.Zoom[index],-80,65)
		local eye=m:GetPivot()*CFrame.Angles(0,math.rad(yaw),0)*CFrame.Angles(math.rad(pitch),0,0)
		cam.CameraType=Enum.CameraType.Scriptable
		cam.FieldOfView=math.deg(2*math.atan(math.tan(math.rad(tune.Fov*.5))/tune.Zoom[index]))
		cam.CFrame,cam.Focus=eye,eye*CFrame.new(0,0,-24)
	end)
end
return Pilot
