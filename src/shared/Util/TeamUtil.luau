--!strict
-- Team lookups shared by server systems and client controllers.

local Players = game:GetService("Players")

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)

local TeamUtil = {}

function TeamUtil.teamOf(player: Player?): Types.TeamName?
	if player == nil or player.Team == nil then
		return nil
	end
	local name = player.Team.Name
	if name == "Teal" then
		return "Teal"
	elseif name == "Amber" then
		return "Amber"
	end
	return nil
end

-- Resolves a hit instance to its character model, owning player (if any) and team.
-- Studio test dummies carry a "CrosswireTeam" attribute instead of a Player.
function TeamUtil.resolveCharacter(instance: Instance?): (Model?, Player?, Types.TeamName?)
	if instance == nil then
		return nil, nil, nil
	end
	local model = instance:FindFirstAncestorOfClass("Model")
	while model do
		if model:FindFirstChildOfClass("Humanoid") then
			break
		end
		model = model:FindFirstAncestorOfClass("Model")
	end
	if model == nil then
		return nil, nil, nil
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return model, player, TeamUtil.teamOf(player)
	end
	local attr = model:GetAttribute("CrosswireTeam")
	if attr == "Teal" then
		return model, nil, "Teal"
	elseif attr == "Amber" then
		return model, nil, "Amber"
	end
	return model, nil, nil
end

function TeamUtil.other(name: Types.TeamName): Types.TeamName
	return if name == "Teal" then "Amber" else "Teal"
end

function TeamUtil.color(name: string?): Color3
	if name == "Teal" or name == "Amber" then
		return Config.Teams[name].Color
	end
	return Config.Colors.Neutral
end

function TeamUtil.symbol(name: string?): string
	if name == "Teal" or name == "Amber" then
		return Config.Teams[name].Symbol
	end
	return "●"
end

return TeamUtil
