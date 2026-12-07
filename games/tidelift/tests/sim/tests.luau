-- Scenario tests for the TIDELIFT M2 server, driven only through remotes, prompts and snapshots.

local PASS, FAIL = 0, 0
local function check(cond, label, detail)
	if cond then
		PASS += 1
	else
		FAIL += 1
		print("FAIL " .. label .. (if detail ~= nil then " :: " .. tostring(detail) else ""))
	end
end

local MapSpec = require(FOLDERS.shared.MapSpec)
local GameConfig = require(FOLDERS.shared.GameConfig)

-- Floor under (x, z) for the SafetyService ground probe: the highest collidable slab top there.
FLOOR_AT = function(x, z)
	local best = nil
	for _, slab in MapSpec.Slabs do
		if slab.collide and math.abs(x - slab.topCenter.X) <= slab.sizeX / 2 and math.abs(z - slab.topCenter.Z) <= slab.sizeZ / 2 then
			if best == nil or slab.topCenter.Y > best then
				best = slab.topCenter.Y
			end
		end
	end
	return best
end

require(FOLDERS.server.Bootstrap)

local function snap()
	advance(0)
	return LAST_SNAPSHOT
end
local function runtime()
	return Workspace:FindFirstChild("TideliftRuntime")
end
local function prompt(id)
	return runtime().Prompts[id][id]
end
local function remote(name)
	return SERVICES.ReplicatedStorage.TideliftNet[name]
end
local function fire(name, player, ...)
	remote(name).OnServerEvent:Fire(player, ...)
end
local function trigger(id, player)
	prompt(id).Triggered:Fire(player)
end
local function mark()
	return #CUES
end
local function cues(since, name, userId)
	local out = {}
	for i = since + 1, #CUES do
		local c = CUES[i]
		if c.name == name and (userId == nil or c.player == userId) then
			table.insert(out, c)
		end
	end
	return out
end
local function deniedText(since, player)
	local list = cues(since, "Denied", player.UserId)
	local last = list[#list]
	return if last then last.payload.reason else nil
end
local function pod(s, id)
	for _, p in s.pods do
		if p.id == id then
			return p
		end
	end
	return nil
end
local function waitIdle()
	for _ = 1, 200 do
		advance(0.1)
		local s = snap()
		if not s.crane.busy then
			return s
		end
	end
	return snap()
end
local function has(list, v)
	return table.find(list, v) ~= nil
end
local function atConsole(p)
	standAt(p, -4, 12, 3)
end
local function atLever(p)
	standAt(p, 48, 12, -6)
end
local function onDock(p)
	standAt(p, -12, 12, -6)
end
local function startRun(p)
	fire("StartRound", p)
	advance(0.4) -- past RequestCooldown for the next request
	return snap()
end
local function hookAndDrop(op, pickup, drop)
	fire("PrimaryAction", op, pickup)
	local s = waitIdle()
	check(s.crane.loaded, "hooked from " .. pickup, s.crane.loaded)
	advance(0.4)
	fire("PrimaryAction", op, drop)
	s = waitIdle()
	advance(0.4)
	return s
end

-- 0. Server start ------------------------------------------------------------------------------------
local alice = addPlayer("Alice", Vector3.new(-12, 15, -6))
local s = snap()
check(s ~= nil, "snapshot after start")
check(s.phase == "Dock" and s.layoutId == "A" and s.layoutLabel == "Pier run", "dock layout A", s.layoutId)
check(s.objective == "Start rescue", "dock objective", s.objective)
check(pod(s, "Pod2").targetId == "WarehouseFloor" and pod(s, "Pod3").targetId == "PierEnd", "pods on A sockets")
check(pod(s, "Pod3").floodStage == 3 and pod(s, "Pod1").floodStage == nil, "A flood stages", pod(s, "Pod3").floodStage)
check(#s.gates == 1 and s.gates[1].state == "Closed" and not s.gates[1].locked, "gate closed at start")
check(s.tide.stage == 0 and s.tide.nextStageAt == nil and s.tide.stageCount == 3, "tide calm in dock")
check(s.rescue.needed == 2 and s.rescue.total == 3 and s.rescue.hookable == 3, "dock rescue")
check(#s.crane.validTargets == 0, "no targets in dock")
check(not prompt("FerryLever").Enabled, "lever off in dock")
check(prompt("PingPierEnd").Enabled and not prompt("PingPierHead").Enabled, "posts for layout A")
check(runtime().Gates.WarehouseGateCollider.CanCollide == true, "gate collider solid at build")
check(runtime().Structure.Water ~= nil, "water part exists")
for _, id in MapSpec.PodIds do
	check(runtime().Pods[id] ~= nil, "pod model " .. id)
end

-- 1. Run 1, layout A: two deliveries, lever ------------------------------------------------------------
local m = mark()
s = startRun(alice)
local t0 = s.startedAt
check(s.phase == "Running" and s.layoutId == "A", "run 1 layout A")
local rs = cues(m, "RoundStart")
check(#rs == 1 and rs[1].payload.layoutId == "A", "RoundStart cue with layoutId")
check(s.objective == "Hook a pod", "objective hook", s.objective)
check(#s.crane.validTargets == 3 and has(s.crane.validTargets, "PierEnd"), "3 pickups valid", #s.crane.validTargets)
check(s.tide.nextStageAt == t0 + 90 and s.tide.nextFloods == "Pier and causeway" and not s.tide.warning, "tide next stage")

atConsole(alice)
trigger("Console", alice)
s = snap()
check(s.crane.operatorUserId == alice.UserId, "alice operates")

m = mark()
fire("PrimaryAction", alice, "TrainingPad")
s = snap()
check(s.crane.busy and s.crane.hookedPodId == "Pod1" and not s.crane.loaded, "hook plan names Pod1", s.crane.hookedPodId)
s = waitIdle()
check(s.crane.loaded and pod(s, "Pod1").state == "Hooked" and s.crane.hookedPodId == "Pod1", "Pod1 hooked")
check(s.objective == "Drop on the ferry", "objective drop", s.objective)
check(#s.crane.validTargets == 3 and has(s.crane.validTargets, "FerryPadLeft"), "3 drop pads valid")
local latch = cues(m, "Latch")
check(#latch == 1 and latch[1].payload.podId == "Pod1", "Latch cue podId")
advance(0.4)
m = mark()
fire("PrimaryAction", alice, "FerryPad")
s = waitIdle()
check(pod(s, "Pod1").state == "Delivered" and pod(s, "Pod1").targetId == "FerryPad", "Pod1 delivered")
check(#cues(m, "Seated") == 1 and cues(m, "Seated")[1].payload.podId == "Pod1", "Seated cue podId")
check(s.rescue.delivered == 1 and s.crane.hookedPodId == nil, "1 delivered")
check(not prompt("FerryLever").Enabled, "lever still off at 1")
advance(0.4)

-- lever at 1 delivered (prompt off, but a forced trigger is refused)
atLever(alice)
advance(0.6) -- operator watch releases her (out of range)
advance(1.1)
m = mark()
trigger("FerryLever", alice)
check(deniedText(m, alice) == "Save two pods first", "lever needs two", deniedText(m, alice))
atConsole(alice)
advance(1.1) -- claim cooldown
trigger("Console", alice)
check(snap().crane.operatorUserId == alice.UserId, "alice operates again")

-- flooded / invalid pickups refused, deliver Pod2
advance(0.4)
m = mark()
fire("PrimaryAction", alice, "PierHead") -- not in this layout
check(deniedText(m, alice) == "Not a valid target", "empty socket refused", deniedText(m, alice))
advance(0.4)
m = mark()
s = hookAndDrop(alice, "WarehouseFloor", "FerryPad") -- FerryPad occupied: refused
check(deniedText(m, alice) == "Not a valid target", "occupied pad refused", deniedText(m, alice))
check(s.crane.loaded and not has(s.crane.validTargets, "FerryPad"), "occupied pad not listed")
m = mark()
fire("PrimaryAction", alice, "FerryPadLeft")
s = waitIdle()
advance(0.4)
s = snap()
check(s.rescue.delivered == 2, "2 delivered")
check(#cues(m, "TwoSaved") == 1 and cues(m, "TwoSaved")[1].payload.delivered == 2, "TwoSaved cue")
check(s.objective == "Two saved: pull the ferry lever or go for the third", "objective two saved", s.objective)
check(s.rescue.canFinish and prompt("FerryLever").Enabled, "lever on")

-- hook Pod3, lever refused while loaded, then pull after landing? Pull while loaded first.
fire("PrimaryAction", alice, "PierEnd")
s = waitIdle()
check(s.crane.loaded and s.crane.hookedPodId == "Pod3", "Pod3 on hook")
check(not s.rescue.canFinish, "canFinish false while loaded")
-- Alice exits idle (handoff keeps pod), Bob joins late (not a participant)
advance(0.4)
fire("ReleaseConsole", alice)
s = snap()
check(s.crane.operatorUserId == nil and pod(s, "Pod3").state == "Hooked", "idle release keeps pod on hook")
local bob = addPlayer("Bob", Vector3.new(-12, 15, -6))
s = snap()
check(not has(s.participants, bob.UserId), "late joiner not a participant")
atConsole(bob)
m = mark()
trigger("Console", bob)
check(deniedText(m, bob) == "Wait for the next run", "late joiner cannot claim", deniedText(m, bob))
atLever(alice)
advance(1.2)
m = mark()
trigger("FerryLever", alice)
check(deniedText(m, alice) == "Land the pod first", "lever refused while loaded", deniedText(m, alice))
-- round end via lever after landing is tested in run 3; here use the lever now? Pull after timeout of cooldown:
-- reclaim and return pod to test lever with a hooked pod returned at round end -> instead test timeout path later.
atConsole(alice)
advance(1.2)
trigger("Console", alice)
advance(0.4)
fire("PrimaryAction", alice, "FerryPadRight")
s = waitIdle()
check(pod(s, "Pod3").state == "Delivered", "Pod3 delivered (third)")
check(s.objective == "All three saved", "objective all three", s.objective)
check(s.phase == "Running", "still running before debrief delay")
advance(GameConfig.DebriefDelayAfterDelivery + 0.1)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "Rescued" and s.debrief.delivered == 3, "third delivery ends run")
check(s.debrief.needed == 2 and s.debrief.layoutId == "A" and s.debrief.total == 3, "debrief fields")
local creditTexts = {}
for _, c in s.debrief.credits do
	table.insert(creditTexts, c.name .. ":" .. c.text)
end
check(has(creditTexts, "Alice:Hooked 3 pods") and has(creditTexts, "Alice:Landed 3 pods"), "credits counted", table.concat(creditTexts, ", "))
check(s.objective == "Rescue complete", "debrief objective")
check(not prompt("FerryLever").Enabled, "lever off in debrief")
check(s.tide.nextStageAt == nil, "tide stopped in debrief")

-- 2. Debrief -> Dock: layout B ---------------------------------------------------------------------------
advance(GameConfig.DebriefSeconds + 0.1)
s = snap()
check(s.phase == "Dock" and s.layoutId == "B", "dock shows next layout B", s.layoutId)
check(pod(s, "Pod2").targetId == "PierHead" and pod(s, "Pod3").targetId == "WarehouseBay", "pods on B sockets")
check(pod(s, "Pod3").floodStage == 2 and pod(s, "Pod2").floodStage == nil, "B flood stages")
check(prompt("PingPierHead").Enabled and not prompt("PingPierEnd").Enabled, "posts for layout B")
check(runtime().Prompts.PingPierEnd.Transparency == 1, "hidden post invisible")

-- gate in the Dock: open, doorway block, close, bounce, moving, range
onDock(alice)
standAt(bob, -24, 8, 79)
m = mark()
trigger("WarehouseGate", bob)
s = snap()
check(s.gates[1].state == "Opening" and s.gates[1].duration == 1, "gate opening")
check(runtime().Gates.WarehouseGateCollider.CanCollide == true, "collider solid while opening")
advance(0.6)
m = mark()
trigger("WarehouseGate", bob)
check(deniedText(m, bob) == "The gate is moving", "moving refused", deniedText(m, bob))
advance(0.5)
s = snap()
check(s.gates[1].state == "Open" and runtime().Gates.WarehouseGateCollider.CanCollide == false, "gate open, collider off")
check(prompt("WarehouseGate").ActionText == "Close gate", "close text")
local moved = cues(m, "GateMoved")
check(#moved >= 1 and moved[#moved].payload.state == "Open" and moved[#moved].payload.name == "Bob", "GateMoved open with name")
standAt(alice, -30.75, 8, 79) -- in the doorway
advance(0.6)
m = mark()
trigger("WarehouseGate", bob)
check(deniedText(m, bob) == "Someone is in the doorway", "doorway refused", deniedText(m, bob))
standAt(alice, -40, 8, 79) -- inside the warehouse, clear of the box
advance(0.6)
trigger("WarehouseGate", bob)
check(snap().gates[1].state == "Closing", "closing")
advance(0.5)
standAt(alice, -30.75, 8, 79) -- steps in mid-close
advance(0.6)
s = snap()
check(s.gates[1].state == "Opening", "bounce back to opening", s.gates[1].state)
check(runtime().Gates.WarehouseGateCollider.CanCollide == false, "no collider change on bounce")
advance(1.1)
check(snap().gates[1].state == "Open", "open again after bounce")
standAt(alice, -40, 8, 79)
advance(GameConfig.Gate.OpenSeconds + 0.1)
s = snap()
check(s.gates[1].state == "Closing", "auto-close starts", s.gates[1].state)
advance(1.1)
check(snap().gates[1].state == "Closed" and runtime().Gates.WarehouseGateCollider.CanCollide, "auto-closed, collider on")
standAt(bob, -12, 12, -6)
advance(0.6)
m = mark()
trigger("WarehouseGate", bob)
check(deniedText(m, bob) == "Move closer to the gate", "gate range", deniedText(m, bob))

-- 3. Run 2, layout B: tide, floods, forced gate, timeout -------------------------------------------------
onDock(alice)
onDock(bob)
m = mark()
s = startRun(alice)
t0 = s.startedAt
check(s.layoutId == "B" and has(s.participants, bob.UserId) and has(s.participants, alice.UserId), "run 2 B, both crew")
advance(75 - (NOW - t0) + 0.05)
s = snap()
local warn1 = cues(m, "TideWarning")
check(#warn1 == 1 and warn1[1].payload.stage == 1 and warn1[1].payload.floods == "Pier and causeway", "stage 1 warning")
check(warn1[1] and warn1[1].payload.atServerTime == t0 + 90 and warn1[1].payload.waterY == 5, "warning payload")
check(s.tide.warning and s.tide.stage == 0, "snapshot warning flag")
advance(15)
s = snap()
check(s.tide.stage == 1 and s.tide.toY == 5 and s.tide.riseSeconds == 8 and #cues(m, "TideRise") == 1, "stage 1 started")
check(s.rescue.hookable == 3 and #cues(m, "PodFlooded") == 0, "no flood at stage 1 in B")
check(not s.tide.warning and s.tide.nextStageAt == t0 + 180, "next stage 2")

-- Safety: alice on the flooded pier deck (Y 4) after the rise completes
advance(9)
standAt(alice, 60, 4, 112)
local loads = alice.LOADS or 0
advance(2.5)
check((alice.LOADS or 0) == loads, "not reset before 3 s")
advance(1.0)
check((alice.LOADS or 0) == loads + 1, "reset after 3 s in water", alice.LOADS)
-- jump does not clear: bob wet 2 s, airborne 1 s (no floor), wet again 1.1 s -> reset
standAt(bob, 34, 4, 66)
local bobLoads = bob.LOADS or 0
advance(2.0)
bob.Character.HumanoidRootPart.CFrame = CFrame.new(Vector3.new(34, 4 + 3 + 3, 66)) -- airborne, feet 7 > 4.75
bob.Character.Humanoid.FloorMaterial = "Enum.Material.Air"
FLOOR_AT_SAVE = FLOOR_AT
FLOOR_AT = function() return nil end
advance(1.0)
check((bob.LOADS or 0) == bobLoads, "airborne holds timer")
FLOOR_AT = FLOOR_AT_SAVE
bob.Character.Humanoid.FloorMaterial = "Enum.Material.Concrete"
standAt(bob, 34, 4, 66)
advance(1.1)
check((bob.LOADS or 0) == bobLoads + 1, "jumping did not clear timer", bob.LOADS)
-- dry dock clears
standAt(bob, 34, 4, 66)
advance(1.0)
onDock(bob)
advance(0.5)
standAt(bob, 34, 4, 66)
advance(2.5)
check((bob.LOADS or 0) == bobLoads + 1, "standing on dry floor cleared timer")
onDock(bob)
onDock(alice)

advance(180 - (NOW - t0) + 0.05)
s = snap()
check(s.tide.stage == 2, "stage 2")
local flooded = cues(m, "PodFlooded")
check(#flooded == 1 and flooded[1].payload.podId == "Pod3" and flooded[1].payload.targetId == "WarehouseBay", "bay pod floods at 2")
check(pod(s, "Pod3").flooded and s.rescue.hookable == 2 and not has(s.crane.validTargets, "WarehouseBay"), "flooded pod not valid")
atConsole(alice)
trigger("Console", alice)
advance(0.4)
local m2 = mark()
fire("PrimaryAction", alice, "WarehouseBay")
check(deniedText(m2, alice) == "That pod is under water", "under water refused", deniedText(m2, alice))
advance(255 - (NOW - t0) + 0.05)
s = snap()
check(s.gates[1].locked and s.gates[1].state == "Opening", "stage 3 warning forces gate open", s.gates[1].state)
check(not prompt("WarehouseGate").Enabled, "gate prompt off while locked")
advance(1.1)
s = snap()
check(s.gates[1].state == "Open" and not runtime().Gates.WarehouseGateCollider.CanCollide, "forced open")
advance(GameConfig.Gate.OpenSeconds + 2)
check(snap().gates[1].state == "Open", "locked gate never auto-closes")
advance(270 - (NOW - t0) + 0.05)
s = snap()
check(s.tide.stage == 3 and s.tide.nextStageAt == nil and s.rescue.hookable == 2, "stage 3, B keeps 2")
-- hook Pod1 and stay idle so the deadline returns it to its own socket
fire("PrimaryAction", alice, "TrainingPad")
s = waitIdle()
check(pod(s, "Pod1").state == "Hooked", "Pod1 hooked before timeout")
advance(360 - (NOW - t0) + 0.05)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "OutOfTime" and s.debrief.delivered == 0, "timeout OutOfTime", s.debrief and s.debrief.result)
check(pod(s, "Pod1").state == "Ground" and pod(s, "Pod1").targetId == "TrainingPad", "round end returns hooked pod")
check(pod(s, "Pod1").flooded == false, "training socket stays dry in B at stage 3", pod(s, "Pod1").flooded)
check(s.gates[1].locked, "gate stays locked in debrief")

-- 4. Run 3, layout A via Run Again: flood mid-plan, disconnect mid-lift, everyone left --------------------
m = mark()
fire("RunAgain", bob)
advance(0.4)
s = snap()
t0 = s.startedAt
check(s.phase == "Running" and s.layoutId == "A" and not s.gates[1].locked and s.gates[1].state == "Closed", "run 3 A, gate reset")
check(s.tide.stage == 0 and s.rescue.hookable == 3 and not pod(s, "Pod1").flooded, "fresh pods and tide")
check(s.tide.riseSeconds == GameConfig.Tide.DrainSeconds and s.tide.toY == 2, "tide drains at run start")
-- bob operates, hooks Pod1, starts the drop, leaves mid-travel
atConsole(bob)
trigger("Console", bob)
advance(0.4)
fire("PrimaryAction", bob, "TrainingPad")
waitIdle()
advance(0.4)
fire("PrimaryAction", bob, "FerryPad")
advance(1.0)
check(snap().crane.busy, "drop under way")
removePlayer(bob)
s = snap()
check(pod(s, "Pod1").state == "Ground" and pod(s, "Pod1").targetId == "TrainingPad", "disconnect mid-lift returns pod to own socket")
check(s.crane.operatorUserId == nil and s.crane.hookedPodId == nil and s.phase == "Running", "crane free, run continues")
s = waitIdle()
check(not s.crane.loaded, "hook recovered empty")
-- alice delivers Pod2 then Pod1
atConsole(alice)
advance(1.2)
trigger("Console", alice)
advance(0.4)
hookAndDrop(alice, "WarehouseFloor", "FerryPad")
hookAndDrop(alice, "TrainingPad", "FerryPadLeft")
s = snap()
check(s.rescue.delivered == 2, "run 3 two delivered")
-- flood mid-plan: start a hook to PierEnd so its latch lands just after stage 3 (270 s)
advance(265.5 - (NOW - t0))
s = snap()
check(s.gates[1].locked, "gate locked at 265")
m2 = mark()
fire("PrimaryAction", alice, "PierEnd")
s = snap()
check(s.crane.hookedPodId == "Pod3", "plan names Pod3")
advance(270 - (NOW - t0) + 0.05)
check(pod(snap(), "Pod3").flooded, "Pod3 floods while hook descends")
s = waitIdle()
check(deniedText(m2, alice) == "That pod is under water", "latch fails under water", deniedText(m2, alice))
check(pod(s, "Pod3").state == "Ground" and not s.crane.loaded and s.crane.hookedPodId == nil, "pod stays ground, hook empty")
check(s.crane.operatorUserId == alice.UserId, "operator keeps console")
check(s.objective == "Two saved: pull the ferry lever", "objective lever only", s.objective)
-- lever pull finishes
atLever(alice)
advance(1.2)
m2 = mark()
trigger("FerryLever", alice)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "Rescued" and s.debrief.delivered == 2, "lever finishes Rescued")
check(#cues(m2, "LeverPulled") == 1 and cues(m2, "LeverPulled")[1].payload.name == "Alice", "LeverPulled cue")
creditTexts = {}
for _, c in s.debrief.credits do
	table.insert(creditTexts, c.name .. ":" .. c.text)
end
check(has(creditTexts, "Alice:Pulled the ferry lever") and has(creditTexts, "Bob:Hooked a pod"), "lever + left player credits", table.concat(creditTexts, ", "))
m2 = mark()
trigger("FerryLever", alice)
advance(0.1)
check(snap().debrief.result == "Rescued" and #cues(m2, "LeverPulled") == 0, "second pull does nothing")

-- 5. Everyone leaves: Cancelled ---------------------------------------------------------------------------
advance(GameConfig.DebriefSeconds + 0.1)
s = snap()
check(s.phase == "Dock" and s.layoutId == "B", "run 4 will be B")
onDock(alice)
s = startRun(alice)
local oldStart = s.startedAt
removePlayer(alice)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "Cancelled", "everyone left -> Cancelled", s.debrief and s.debrief.result)

-- 6. Stale tide callbacks: new run soon after; old run's stage-1 time passes without effect ----------------
advance(30)
local carol = addPlayer("Carol", Vector3.new(-12, 15, -6))
advance(GameConfig.DebriefSeconds)
s = snap()
check(s.phase == "Dock", "back to dock for carol")
m = mark()
s = startRun(carol)
local newStart = s.startedAt
advance(oldStart + 90 - NOW + 0.1)
s = snap()
check(NOW < newStart + 75 and s.tide.stage == 0 and #cues(m, "TideRise") == 0 and #cues(m, "TideWarning") == 0, "old run callbacks inert")

-- Pod held on the hook through its socket's flood floods when the round end returns it
check(s.layoutId == "A", "carol run is layout A", s.layoutId)
atConsole(carol)
trigger("Console", carol)
advance(0.4)
fire("PrimaryAction", carol, "PierEnd")
s = waitIdle()
check(s.crane.loaded and s.crane.hookedPodId == "Pod3", "carol holds Pod3")
m = mark()
advance(newStart + 270 - NOW + 0.1)
s = snap()
check(s.tide.stage == 3 and pod(s, "Pod3").state == "Hooked" and not pod(s, "Pod3").flooded, "hooked pod not flooded by rise")
check(#cues(m, "PodFlooded") == 0, "no flood cue for hooked pod")
advance(newStart + 360 - NOW + 0.1)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "OutOfTime", "carol run times out")
check(pod(s, "Pod3").state == "Ground" and pod(s, "Pod3").targetId == "PierEnd" and pod(s, "Pod3").flooded, "returned onto flooded socket floods")
check(#cues(m, "PodFlooded") == 1, "flood cue on return")

-- Snapshot shape -------------------------------------------------------------------------------------------
s = snap()
for _, key in { "layoutId", "layoutLabel", "rescue", "tide", "gates", "crane", "pods", "pings", "objective" } do
	check(s[key] ~= nil, "snapshot has " .. key)
end
check(#s.pods == 3, "three pods in snapshot")

-- Unexpected warnings
local unexpected = {}
for _, w in WARNINGS do
	if not string.find(w, "Baseplate", 1, true) and not string.find(w, "Theme has no colour", 1, true) then
		table.insert(unexpected, w)
	end
end
check(#unexpected == 0, "no unexpected warnings", table.concat(unexpected, " | "))

print(string.format("RESULT %d pass, %d fail", PASS, FAIL))
