--!strict
local Audio={}
local bank={
	ping="volume_slider.ogg", wind="action_falling.ogg", click="action_footsteps_plastic.mp3",
	land="action_jump_land.mp3", wave="impact_water.mp3", bass="impact_explosion_03.mp3",
}
local score={
	Relay={{2.48,"wind",1.5,.16},{2.7,"land",.86,.7},{3.36,"land",.76,.73},{4.58,"bass",1.48,.34},{5.29,"wind",1.7,.19},{7.24,"bass",.88,.36}},
	Rivals={{2.46,"land",1.5,.27},{3.12,"land",1.38,.34},{3.7,"wind",1.7,.16},{4.15,"bass",1.27,.3},{4.2,"land",.7,.46},{5.46,"wind",1.75,.17},{5.82,"bass",1.12,.35},{5.86,"land",.8,.46}},
	Perch={{2.55,"wind",1.5,.16},{3.5,"click",1.15,.25},{4.15,"land",1.37,.3},{5.48,"ping",1.5,.19}},
	Impact={{2.53,"wind",1.08,.18},{4.64,"wind",1.8,.18},{6.08,"bass",.84,.37},{6.12,"land",.59,.52}},
	Rings={{2.54,"wind",1.45,.16},{5.74,"ping",1.5,.2},{6.08,"land",.73,.52},{6.25,"ping",2,.25},{6.97,"bass",1.6,.26}},
	Survey={{2.34,"click",1.5,.22},{2.9,"ping",1.5,.2},{3.94,"ping",1.8,.2},{5.58,"ping",2.25,.18}},
	Surge={{2.35,"wave",1.43,.21},{3.04,"wind",1.8,.12},{4.60,"bass",.78,.34},{4.63,"wave",.75,.37},{4.9,"ping",1.65,.15}},
}
local function sound(parent:Instance,key:string,speed:number,volume:number)
	local s=Instance.new("Sound")
	s.Name="Bond_"..key
	s.SoundId="rbxasset://sounds/"..bank[key]
	s.PlaybackSpeed=speed
	s.Volume=volume
	s.RollOffMaxDistance=48
	s.SoundGroup=game:GetService("SoundService"):FindFirstChild("BlacklineMaster") :: SoundGroup?
	s.Parent=parent
	s:Play()
	game:GetService("Debris"):AddItem(s,if key=="wind" then .73 else 2)
end
function Audio.contact(root:BasePart)
	sound(root,"land",.76,.46)
	sound(root,"click",.69,.24)
end
function Audio.track(gui:ScreenGui,scene:string,reduced:boolean)
	local cues:any=if reduced then {{0,"ping",1.25,.14}} else {
		{.12,"click",1.37,.24},{.64,"click",.88,.31},{.86,"bass",1.7,.22},
		{1.08,"ping",1,.17},{1.23,"ping",1.25,.19},{1.42,"ping",1.5,.22},
		{7.54,"land",.89,.35},{7.65,"ping",1.5,.17},{7.87,"ping",2,.18},
	}
	if not reduced then for _,cue in score[scene] or {} do table.insert(cues,cue) end end
	local previous=-1
	return function(t:number)
		for _,cue in cues do
			if previous<cue[1] and t>=cue[1] then sound(gui,cue[2],cue[3],cue[4]) end
		end
		previous=t
	end
end
return Audio
