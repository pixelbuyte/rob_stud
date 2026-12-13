--!strict
-- Temporary results header. Never covers the actions or takes input.
local TweenService = game:GetService("TweenService")
local Badge = require(script.Parent.RankBadge)
local Celebration = {}
local lastSession = ""
local current: CanvasGroup? = nil
local white = Color3.fromRGB(245, 245, 239)

function Celebration.hide()
	if current then
		current:Destroy()
		current = nil
	end
end

function Celebration.show(
	parent: Frame,
	session: string,
	before: number,
	after: number,
	xp: number,
	reward: string?,
	reduced: boolean,
	into: number?,
	need: number?
)
	if session == "" or session == lastSession or after <= before then
		return
	end
	lastSession = session
	Celebration.hide()
	local milestone = math.floor(after / 5) > math.floor(before / 5)
	local accent = if milestone then Color3.fromRGB(255, 190, 76) else Color3.fromRGB(91, 233, 215)
	local panel = Instance.new("CanvasGroup")
	current = panel
	panel.Name = "LevelCelebration"
	panel.ZIndex = 30
	panel.Size = UDim2.new(1, -12, 0, 59)
	panel.Position = UDim2.fromOffset(6, 4)
	panel.BackgroundColor3 = Color3.fromRGB(19, 25, 35)
	panel.BorderSizePixel = 0
	panel.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = panel
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(95, 115, 144))
	gradient.Parent = panel
	local function bar(x: number, y: number, w: number, h: number, rotation: number, alpha: number)
		local part = Instance.new("Frame")
		part.BackgroundColor3 = accent
		part.BackgroundTransparency = alpha
		part.Size = UDim2.fromOffset(w, h)
		part.Position = UDim2.fromOffset(x, y)
		part.Rotation = rotation
		part.BorderSizePixel = 0
		part.ZIndex = panel.ZIndex + 1
		part.Parent = panel
		return part
	end
	local function caption(value: string, x: number, y: number, w: number, size: number, color: Color3)
		local label = Instance.new("TextLabel")
		label.Position = UDim2.fromOffset(x, y)
		label.Size = UDim2.fromOffset(w, size + 5)
		label.Font = Enum.Font.GothamBlack
		label.TextSize = size
		label.TextColor3 = color
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.BackgroundTransparency = 1
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Text = value
		label.ZIndex = panel.ZIndex + 2
		label.Parent = panel
	end
	bar(0, 0, 5, 59, 0, 0)
	local index, name = Badge.level(after)
	Badge.draw(panel, index, 10, 2, 52)
	caption(string.upper(name) .. (if milestone then "   /   MILESTONE" else "   /   LEVEL UP"), 70, 6, 205, 11, accent)
	caption("LEVEL " .. after .. " REACHED", 69, 21, 213, 20, white)
	caption(if reward and reward ~= "" then reward else "+" .. xp .. " MATCH XP", 292, 6, 320, 12, accent)
	local fraction = 0
	if need and need > 0 and into then
		fraction = math.clamp(into / need, 0, 1)
		caption(string.format("%d / %d XP    →    LVL %d", into, need, after + 1), 292, 24, 325, 16, white)
	elseif need == 0 then
		fraction = 1
		caption("MAX LEVEL", 292, 24, 300, 16, white)
	else
		caption("NEXT   /   LEVEL " .. (after + 1), 292, 24, 300, 16, white)
	end
	bar(0, 55, 628, 4, 0, 0.85)
	local rail = bar(0, 55, if reduced then 628 * fraction else 0, 4, 0, 0)
	if not reduced then
		panel.GroupTransparency = 1
		panel.Position = UDim2.fromOffset(6, -8)
		TweenService:Create(panel, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			GroupTransparency = 0,
			Position = UDim2.fromOffset(6, 4),
		}):Play()
		TweenService
			:Create(rail, TweenInfo.new(0.9, Enum.EasingStyle.Quad), { Size = UDim2.fromOffset(628 * fraction, 4) })
			:Play()
	end
	task.delay(3.5, function()
		if current ~= panel then
			return
		end
		if not reduced then
			TweenService:Create(panel, TweenInfo.new(0.16), { GroupTransparency = 1 }):Play()
			task.wait(0.16)
		end
		if current == panel then
			Celebration.hide()
		end
	end)
end
return Celebration
