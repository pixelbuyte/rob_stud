--!strict
-- Local Field Lab Play client only, with visor and scan enabled. Resets the test wall.
local p = game.Players.LocalPlayer
local l = workspace.FieldLab
local remote = game.ReplicatedStorage.CrosswireNet.FieldLab
local logs = {}
local function cut(mode, n, want)
	remote:FireServer("Cut", mode, n)
	task.wait(0.65)
	local got = #l.Panels:GetChildren()
	assert(got == want, tostring(got) .. " expected " .. want)
	assert(#l.Simulations:GetChildren() == 3)
	for _, v in l.Structure:GetChildren() do
		assert(v.Anchored)
	end
	table.insert(logs, got)
	task.wait(0.75)
	remote:FireServer("Reset")
	task.wait(1.4)
	assert(#l.Panels:GetChildren() == 24 and #l.Fragments:GetChildren() == 0)
end
cut(1, 2, 6)
cut(2, 3, 20)
for _, k in { 1, 2 } do
	remote:FireServer("Cut", 3, k)
	task.wait(0.65)
	local n = #l.Panels:GetChildren()
	assert(n < 24 and n > 0)
	table.insert(logs, n)
	task.wait(0.75)
	remote:FireServer("Reset")
	task.wait(1.35)
end
remote:FireServer("Lock", "ALLY")
task.wait(0.25)
assert(not p:GetAttribute("FocusId"))
remote:FireServer("Cut", 2, 99)
task.wait(0.45)
assert(#l.Panels:GetChildren() == 24)
return "After cuts: " .. table.concat(logs, ",") .. " reset + ally exclusion + invalid index passed"
