--!strict
-- Theme: TIDELIFT palette and fonts. Every colour in the game comes from here (no BrickColor names).
-- Yellow = machinery you can use. Blue = high safe paths and UI accent. Red = danger / tide.

local Theme = table.freeze({
	-- Structure
	BaseDark = Color3.fromRGB(24, 28, 34), -- UI panels
	Surface = Color3.fromRGB(92, 98, 106), -- dock and platform concrete
	SurfaceLight = Color3.fromRGB(140, 146, 152), -- trim, edges, curbs
	Seabed = Color3.fromRGB(66, 62, 54),
	Water = Color3.fromRGB(38, 92, 120),
	WarehouseWall = Color3.fromRGB(96, 78, 68), -- muted brick, darker than Surface in greyscale (Milestone 2)

	-- Text
	Text = Color3.fromRGB(236, 239, 242),
	TextMuted = Color3.fromRGB(150, 158, 168),

	-- Meaning
	Accent = Color3.fromRGB(54, 132, 214), -- UI highlight, high-path rails, target ring
	CraneYellow = Color3.fromRGB(232, 178, 36), -- crane and anything interactable
	SignalGood = Color3.fromRGB(76, 160, 104), -- delivered, rescued
	SignalBad = Color3.fromRGB(200, 64, 58), -- danger, tide gauge
	SignalWarn = Color3.fromRGB(214, 160, 54), -- warnings, timer under 60 s

	-- Ferry and pod
	FerryHull = Color3.fromRGB(226, 230, 232),
	FerryTrim = Color3.fromRGB(40, 110, 120),
	PodShell = Color3.fromRGB(236, 240, 244),
	PodFace = Color3.fromRGB(30, 34, 40),

	-- Crane paints (Milestone 3; GameConfig.Paints themeKey). Cosmetic only: the bridge and trolley while that
	-- player operates. The default paint is CraneYellow and the hook always stays CraneYellow. Muted, and kept
	-- clear of Accent (UI, high-path rails) and SignalBad (danger) so a painted crane never reads as a signal.
	PaintHarbourBlue = Color3.fromRGB(44, 82, 124),
	PaintRustRed = Color3.fromRGB(146, 84, 56),
	PaintStormGrey = Color3.fromRGB(70, 78, 90),

	-- Lighting (set by MapBuilder)
	LightAmbient = Color3.fromRGB(40, 44, 52),
	LightOutdoorAmbient = Color3.fromRGB(90, 96, 108),

	-- Fonts
	FontHeading = Enum.Font.BuilderSansBold,
	FontBody = Enum.Font.BuilderSansMedium,

	-- UI shape
	CornerRadius = UDim.new(0, 6),
	PanelTransparency = 0.15,
	TweenTime = 0.25,
})

return Theme
