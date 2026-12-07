--!strict
-- Bootstrap (client): the composition root and the only LocalScript in TideliftClient.
-- Waits for the remotes, builds ClientState, InputController, HUD, CraneView and WorldView, then asks for a
-- snapshot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local Net = require(Shared:WaitForChild("Net"))

local ClientState = require(script.Parent.ClientState)
local CraneView = require(script.Parent.CraneView)
local HUD = require(script.Parent.HUD)
local InputController = require(script.Parent.InputController)
local WorldView = require(script.Parent.WorldView)

local LocalPlayer = Players.LocalPlayer

local remotes = Net.waitClient()
local state = ClientState.new(remotes)
local input = InputController.new(state)
HUD.new(state, input)
CraneView.new(state, input)
WorldView.new(state)

state:request("RequestSnapshot")

-- Lives as long as this LocalScript (the player's session), so it is never disconnected by hand.
LocalPlayer.CharacterAdded:Connect(function()
	state:request("RequestSnapshot")
end)
