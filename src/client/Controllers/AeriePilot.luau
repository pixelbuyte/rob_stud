--!strict
-- Optional chase view for the scout bond. The server flies the bird.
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
	local toggle = button("AERIE",.5,.23,246)
	local hint = button("W / S   MOVE     A / D   TURN     SPACE / CTRL   ALTITUDE",.5,.81,450)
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
	local view:CFrame? = nil
	local before = Enum.CameraType.Custom
	local clock = 0
	local function stop()
		if not flying then return end
		flying,view=false,nil
		table.clear(held)
		if input.mode()=="Aerie" then
			input.setMode("Foot")
			camera.setSuspended(false)
			local cam=workspace.CurrentCamera
			if cam then cam.CameraType=before end
		end
	end
	local function switch()
		if flying then stop() return end
		local cam = workspace.CurrentCamera
		if not bird or input.mode()~="Foot" or not cam then return end
		before=cam.CameraType
		flying=true
		input.setMode("Aerie")
		camera.setSuspended(true)
	end
	toggle.Activated:Connect(switch)
	UIS.InputBegan:Connect(function(i,processed)
		if i.KeyCode==Enum.KeyCode.Y and not processed and not UIS:GetFocusedTextBox() then switch() end
	end)
	UIS.WindowFocusReleased:Connect(stop)
	gui.Enabled=false
	Run:BindToRenderStep("AerieCamera",Enum.RenderPriority.Camera.Value+5,function(dt)
		local m=workspace:FindFirstChild("Aerie")
		local left=if m then (m:GetAttribute("ScoutUntil") or 0)-workspace:GetServerTimeNow() else 0
		local char=player.Character
		local h=char and char:FindFirstChildOfClass("Humanoid")
		if not m or not m:IsA("Model") or not m.PrimaryPart or left<=0 or m:GetAttribute("Tamer")~=player.UserId
			or player:GetAttribute("FlowState")~="InMatch" or not h or h.Health<=0 then
			stop()
			bird=nil
			gui.Enabled=false
			return
		end
		bird=m
		gui.Enabled=true
		toggle.Text=string.format("%s%s   /   %02ds",if UIS.TouchEnabled then "" else "[Y]   ",
			if flying then "RETURN TO PLAYER" else "PILOT AERIE",math.ceil(left))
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
		local cf=m:GetPivot()
		local target=cf.Position+cf.LookVector*3
		local offset=-cf.LookVector*tune.CameraBack+Vector3.yAxis*tune.CameraRise
		local q=RaycastParams.new()
		q.FilterType=Enum.RaycastFilterType.Exclude
		q.FilterDescendantsInstances={m}
		q.RespectCanCollide=true
		local hit=workspace:Raycast(cf.Position,offset,q)
		local eye=cf.Position+(if hit then offset.Unit*math.max(.1,hit.Distance-.3) else offset)
		local goal=CFrame.lookAt(eye,target)
		local smooth=if view then view:Lerp(goal,1-math.exp(-dt*tune.CameraSmooth)) else goal
		view=smooth
		cam.CameraType=Enum.CameraType.Scriptable
		cam.CFrame,cam.Focus=smooth,CFrame.new(target)
	end)
end
return Pilot
