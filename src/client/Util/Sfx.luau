--!strict
-- Local sound playback. 2D when no position is given; otherwise a 3D sound at that point.
-- Sound specs come from Config.Sounds (rbxasset:// placeholders shipped with the client).

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)

local Sfx = {}

function Sfx.play(name: string, at: Vector3?, volumeScale: number?)
	local spec = Config.Sounds[name]
	if spec == nil or spec.Id == "" then
		return
	end
	local sound = Instance.new("Sound")
	sound.SoundId = spec.Id
	sound.Volume = spec.Volume * (volumeScale or 1)
	sound.PlaybackSpeed = spec.Speed
	if at then
		local holder = Instance.new("Attachment")
		holder.Name = "CrosswireSfx"
		holder.Parent = workspace.Terrain
		holder.WorldPosition = at
		sound.RollOffMinDistance = 10
		sound.RollOffMaxDistance = 200
		sound.Parent = holder
		sound:Play()
		Debris:AddItem(holder, 4)
	else
		sound.Parent = SoundService
		sound:Play()
		Debris:AddItem(sound, 3)
	end
end

return Sfx
