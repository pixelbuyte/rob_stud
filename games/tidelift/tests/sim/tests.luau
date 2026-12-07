-- Scenario tests for the TIDELIFT M2 + M3 server, driven only through remotes, prompts and snapshots (plus the
-- mocked DataStore, AnalyticsService and BindToClose for Milestone 3).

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

-- Milestone 3 helpers
local LIVE = GameConfig.Save.StoreName
local STUDIO = GameConfig.Save.StudioStoreName
local function stored(userId)
	return DATASTORES[LIVE] and DATASTORES[LIVE]["player_" .. userId]
end
local function progressOf(s, userId)
	for _, p in s.progress or {} do
		if p.userId == userId then
			return p
		end
	end
	return nil
end
local function earningOf(s, userId)
	for _, e in (s.debrief and s.debrief.earnings) or {} do
		if e.userId == userId then
			return e
		end
	end
	return nil
end
local function writesTo(userId, since)
	local count = 0
	for i = since + 1, #DS_CALLS do
		local c = DS_CALLS[i]
		if c.key == "player_" .. userId and c.wrote then
			count += 1
		end
	end
	return count
end
local function onboard(userId, field)
	local out = {}
	for _, a in ANALYTICS do
		if a.kind == "Onboarding" and a.userId == userId then
			table.insert(out, tostring(a[field or "step"]))
		end
	end
	return table.concat(out, ",")
end
local function runFlow(userId, sessionId)
	local out = {}
	for _, a in ANALYTICS do
		if a.kind == "Funnel" and a.userId == userId and a.sessionId == sessionId then
			check(a.funnelName == "RunFlow", "run funnel name", a.funnelName)
			table.insert(out, a.stepName)
		end
	end
	return table.concat(out, ",")
end
local function keyCount(list, key)
	local count = 0
	for _, k in list do
		if k == key then
			count += 1
		end
	end
	return count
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
check(#s.progress == 1 and s.progress[1].saveState == "Loading" and s.progress[1].bolts == 0, "alice profile loading at join")
check(s.crane.operatorPaint == nil, "no operator paint without an operator")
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
check((progressOf(s, alice.UserId) or {}).saveState == "Ready", "alice profile ready")
check(stored(alice.UserId) and stored(alice.UserId).lock.jobId == "sim-job", "claim writes this server's session lock")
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
local mRun1 = mark()
advance(GameConfig.DebriefDelayAfterDelivery + 0.1)
s = snap()
check(s.phase == "Debrief" and s.debrief.result == "Rescued" and s.debrief.delivered == 3, "third delivery ends run")
check(s.debrief.needed == 2 and s.debrief.layoutId == "A" and s.debrief.total == 3, "debrief fields")
-- Milestone 3: three pods pay 70; BoltsEarned, one Unlocked (Harbour Blue at 40), progress in the snapshot
local e1 = earningOf(s, alice.UserId)
check(#s.debrief.earnings == 1 and e1 and e1.bolts == 70 and e1.total == 70 and e1.saveState == "Ready", "three pods pay 70")
check(e1 and e1.name == "Alice", "earning carries the display name")
check(type(s.debrief.endedAt) == "number" and s.debrief.endedAt >= s.startedAt and s.debrief.endedAt <= NOW, "debrief endedAt")
local be1 = cues(mRun1, "BoltsEarned", alice.UserId)
check(#be1 == 1 and be1[1].payload.bolts == 70 and be1[1].payload.total == 70 and be1[1].payload.roundId == 1, "BoltsEarned cue")
local un1 = cues(mRun1, "Unlocked", alice.UserId)
check(#un1 == 1 and un1[1].payload.paintId == "paint_harbour_blue" and un1[1].payload.label == "Harbour Blue", "one Unlocked at 40")
local p1 = progressOf(s, alice.UserId) or {}
check(p1.bolts == 70 and p1.lifetimeBolts == 70 and #p1.unlockedPaints == 2, "progress after run 1", p1.bolts)
check(p1.nextPaintId == "paint_rust_red" and p1.nextUnlockAt == 120 and p1.equippedPaint == "paint_crane_yellow", "next unlock")
-- Run 1 started 0.1 s after she joined, before her profile loaded: only Joined so far; step 2 waits for a run.
check(onboard(alice.UserId) == "1", "onboarding skips steps while loading", onboard(alice.UserId))
check(runFlow(alice.UserId, "sim-job:1") == "Start,Latch,Delivery,Debrief", "RunFlow run 1", runFlow(alice.UserId, "sim-job:1"))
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
local rec1 = stored(alice.UserId)
check(rec1.bolts == 70 and rec1.lifetimeBolts == 70 and #rec1.grantedRuns == 1 and rec1.grantedRuns[1] == "sim-job:1", "run 1 grant saved")
check(rec1.stats.runs == 1 and rec1.stats.rescues == 1 and rec1.stats.pods == 3, "run 1 stats saved")
check(rec1.lock.jobId == "sim-job" and rec1.version == 1 and rec1.funnel.onboardingStep == 1, "lock kept, funnel step saved")
check((progressOf(s, alice.UserId) or {}).unsavedBolts == 0, "nothing unsaved after the save")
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

-- EquipPaint in the Dock (alice has 70 lifetime bolts)
advance(0.6)
m = mark()
fire("EquipPaint", alice, "paint_rust_red")
check(deniedText(m, alice) == "Locked: 120 lifetime bolts", "unowned paint refused", deniedText(m, alice))
advance(0.6)
m = mark()
fire("EquipPaint", alice, "paint_harbour_blue")
fire("EquipPaint", alice, "paint_crane_yellow") -- inside the cooldown: dropped
s = snap()
local eq = cues(m, "PaintEquipped", alice.UserId)
check(#eq == 1 and eq[1].payload.paintId == "paint_harbour_blue" and eq[1].payload.label == "Harbour Blue", "equip; spam dropped")
check((progressOf(s, alice.UserId) or {}).equippedPaint == "paint_harbour_blue", "progress shows the equipped paint")
check(s.crane.operatorPaint == nil, "no operator paint in the dock")

-- 3. Run 2, layout B: tide, floods, forced gate, timeout -------------------------------------------------
onDock(alice)
onDock(bob)
m = mark()
s = startRun(alice)
t0 = s.startedAt
check(s.layoutId == "B" and has(s.participants, bob.UserId) and has(s.participants, alice.UserId), "run 2 B, both crew")
advance(0.2) -- past the EquipCooldown since the last equip
local mEq = mark()
fire("EquipPaint", alice, "paint_crane_yellow")
check(deniedText(mEq, alice) == "Change paint at the dock", "no paint change during a run", deniedText(mEq, alice))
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
-- jumping neither clears nor pauses the timer (playtest 6.15): bob wet 1.5 s, then airborne with no
-- floor below; the reset comes once 3 s have passed in total, while still in the air
standAt(bob, 34, 4, 66)
local bobLoads = bob.LOADS or 0
advance(1.5)
bob.Character.HumanoidRootPart.CFrame = CFrame.new(Vector3.new(34, 4 + 3 + 3, 66)) -- airborne, feet 7 > 4.75
bob.Character.Humanoid.FloorMaterial = "Enum.Material.Air"
FLOOR_AT_SAVE = FLOOR_AT
FLOOR_AT = function() return nil end
advance(1.0)
check((bob.LOADS or 0) == bobLoads, "airborne: not reset before 3 s")
advance(0.6)
check((bob.LOADS or 0) == bobLoads + 1, "airborne time counts toward the reset", bob.LOADS)
FLOOR_AT = FLOOR_AT_SAVE
bob.Character.Humanoid.FloorMaterial = "Enum.Material.Concrete"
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
check(snap().crane.operatorPaint == "paint_harbour_blue", "operator's paint in the snapshot for the crew")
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
local ea2, eb2 = earningOf(s, alice.UserId), earningOf(s, bob.UserId)
check(#s.debrief.earnings == 2 and ea2 and ea2.bolts == 0 and ea2.total == 70 and eb2 and eb2.bolts == 0, "0 delivered pays 0")
check(#cues(m, "BoltsEarned") == 0, "no BoltsEarned cue for 0 bolts")
check(s.crane.operatorPaint == nil, "round end clears the operator paint")
check(runFlow(alice.UserId, "sim-job:2") == "Start,Latch", "RunFlow stops at the last step reached", runFlow(alice.UserId, "sim-job:2"))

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
local ea3 = earningOf(s, alice.UserId)
check(#s.debrief.earnings == 1 and ea3 and ea3.bolts == 40 and ea3.total == 110, "leaver unpaid; two pods pay 40")
-- Run 2 logged steps 2-3 (start, hook; no delivery so no debrief step), run 3 steps 4-5: once each, in order.
check(onboard(alice.UserId) == "1,2,3,4,5", "onboarding steps 1-5 in order across runs", onboard(alice.UserId))
check(onboard(alice.UserId, "stepName") == "Joined,RunStarted,FirstHook,FirstDelivery,FirstDebrief", "onboarding names")
check(onboard(bob.UserId) == "1,2,3", "bob: steps 4-5 never reached, nothing skipped ahead", onboard(bob.UserId))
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
check(#s.debrief.earnings == 0 and #s.progress == 0, "cancelled run pays nobody; leavers drop out of progress")

-- 6. Stale tide callbacks: new run soon after; old run's stage-1 time passes without effect ----------------
advance(30)
local recA = stored(alice.UserId)
check(recA.lock == nil and recA.bolts == 110 and recA.lifetimeBolts == 110 and #recA.grantedRuns == 3, "leave saves and releases")
check(recA.stats.runs == 3 and recA.stats.rescues == 2 and recA.stats.pods == 5, "alice stats", recA.stats.runs)
check(recA.equippedPaint == "paint_harbour_blue" and recA.funnel.onboardingStep == 5, "equip saved on leave")
local recB = stored(bob.UserId)
check(recB.lock == nil and recB.bolts == 0 and recB.stats.runs == 1 and recB.funnel.onboardingStep == 3, "bob released", recB.stats.runs)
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
check(#cues(m, "PodFlooded") == 0, "no flood toast on the debrief for the returned pod (playtest 6.20)")
local ec5 = earningOf(s, carol.UserId)
check(#s.debrief.earnings == 1 and ec5 and ec5.bolts == 0 and ec5.total == 0, "carol's 0-pod run pays 0")

-- Snapshot shape -------------------------------------------------------------------------------------------
s = snap()
for _, key in { "layoutId", "layoutLabel", "rescue", "tide", "gates", "crane", "pods", "pings", "objective" } do
	check(s[key] ~= nil, "snapshot has " .. key)
end
check(#s.pods == 3, "three pods in snapshot")

-- Unexpected warnings (Milestones 1-2 and the in-flow Milestone 3 checks above)
local unexpected = {}
for _, w in WARNINGS do
	if not string.find(w, "Baseplate", 1, true) and not string.find(w, "Theme has no colour", 1, true) then
		table.insert(unexpected, w)
	end
end
check(#unexpected == 0, "no unexpected warnings", table.concat(unexpected, " | "))
local M3_WARNINGS_FROM = #WARNINGS

-- ===========================================================================================================
-- Milestone 3: bolts, saves, paints, funnel (GAME.md "Simulation tests"). Parts A-D and F drive the live server
-- through remotes and prompts; part E runs isolated PlayerData "servers" against their own mocked DataStores.
-- ===========================================================================================================
local DOCK = Vector3.new(-12, 15, -6)
local aliceId = alice.UserId
local alice2, leo, dave, nia -- live-server players shared by parts A-G
local isolatedCalls = {} -- name -> calls list of each isolated DataStore (hygiene check in part G)

local function wroteSince(calls, since, key)
	local count = 0
	for i = since + 1, #calls do
		local c = calls[i]
		if c.wrote and (key == nil or c.key == key) then
			count += 1
		end
	end
	return count
end
local function callsFor(calls, key, op)
	local out = {}
	for _, c in calls do
		if c.key == key and (op == nil or c.op == op) then
			table.insert(out, c)
		end
	end
	return out
end
local function funnelWarnings(since)
	local names = {}
	for i = since + 1, #WARNINGS do
		local name = string.match(WARNINGS[i], "^%[Funnel%] (%S+) not logged")
		if name then
			table.insert(names, name)
		end
	end
	return names
end
local function distinct(list)
	local seen = {}
	for _, v in list do
		if seen[v] then
			return false
		end
		seen[v] = true
	end
	return true
end

-- M3-A. Rejoin keeps bolts: the leave released the lock, so the next join claims it at once -------------
do
	alice2 = addPlayer("Alice", DOCK, aliceId)
	s = snap()
	check((progressOf(s, aliceId) or {}).saveState == "Loading", "M3 rejoin starts Loading")
	advance(0.5)
	s = snap()
	local pa = progressOf(s, aliceId) or {}
	check(pa.saveState == "Ready" and pa.bolts == 110 and pa.lifetimeBolts == 110, "M3 rejoin keeps bolts", pa.bolts)
	check(pa.equippedPaint == "paint_harbour_blue" and pa.unsavedBolts == 0, "M3 rejoin keeps the equipped paint")
	check(stored(aliceId).lock.jobId == "sim-job", "M3 rejoin takes the lock again")
	-- Leave and rejoin in the same moment: the new session waits for the release write before it claims.
	local callsA = #DS_CALLS
	removePlayer(alice2)
	alice2 = addPlayer("Alice", DOCK, aliceId)
	advance(0.05)
	check(#callsFor({ table.unpack(DS_CALLS, callsA + 1) }, "player_" .. aliceId) == 1, "M3 quick rejoin: only the release is in flight")
	check((progressOf(snap(), aliceId) or {}).saveState == "Loading", "M3 quick rejoin waits for the release")
	advance(1)
	local quick = callsFor({ table.unpack(DS_CALLS, callsA + 1) }, "player_" .. aliceId)
	check(#quick == 2 and quick[2].at >= quick[1].doneAt, "M3 quick rejoin claims after the release finished")
	pa = progressOf(snap(), aliceId) or {}
	check(pa.saveState == "Ready" and pa.bolts == 110, "M3 quick rejoin keeps bolts", pa.saveState)
end

-- M3-B. A failed run keeps bolts; the crane shows only the operator's paint ------------------------------
do
	advance(GameConfig.DebriefSeconds)
	s = snap()
	check(s.phase == "Dock" and s.layoutId == "B", "M3 dock before the one-pod run", s.layoutId)
	onDock(alice2)
	onDock(carol)
	local mB = mark()
	s = startRun(alice2)
	local tB = s.startedAt
	local roundB = s.roundId
	check(s.phase == "Running" and has(s.participants, aliceId) and has(s.participants, carol.UserId), "M3 run with alice and carol")
	atConsole(carol)
	atConsole(alice2)
	advance(1.1)
	trigger("Console", carol)
	s = snap()
	check(s.crane.operatorUserId == carol.UserId and s.crane.operatorPaint == "paint_crane_yellow", "M3 carol operates in her own paint", s.crane.operatorPaint)
	advance(0.4)
	fire("ReleaseConsole", carol)
	check(snap().crane.operatorPaint == nil, "M3 release clears the operator paint")
	trigger("Console", alice2)
	s = snap()
	check(s.crane.operatorUserId == aliceId and s.crane.operatorPaint == "paint_harbour_blue", "M3 alice operates in Harbour Blue", s.crane.operatorPaint)
	advance(0.4)
	hookAndDrop(alice2, "TrainingPad", "FerryPad")
	check(snap().rescue.delivered == 1, "M3 one pod delivered")
	advance(tB + GameConfig.RoundSeconds - NOW + 0.1)
	s = snap()
	check(s.phase == "Debrief" and s.debrief.result == "OutOfTime" and s.debrief.delivered == 1, "M3 one-pod run times out", s.debrief and s.debrief.result)
	local ea6, ec6 = earningOf(s, aliceId), earningOf(s, carol.UserId)
	check(#s.debrief.earnings == 2 and ea6 and ea6.bolts == 20 and ea6.total == 130, "M3 OutOfTime with one pod pays 20 (alice)")
	check(ec6 and ec6.bolts == 20 and ec6.total == 20 and ec6.saveState == "Ready", "M3 OutOfTime with one pod pays 20 (carol)")
	check(s.debrief.earnings[1].userId < s.debrief.earnings[2].userId, "M3 earnings sorted by userId")
	local be6a, be6c = cues(mB, "BoltsEarned", aliceId), cues(mB, "BoltsEarned", carol.UserId)
	check(#be6a == 1 and be6a[1].payload.bolts == 20 and be6a[1].payload.total == 130 and be6a[1].payload.roundId == roundB, "M3 BoltsEarned to alice")
	check(#be6c == 1 and be6c[1].payload.total == 20, "M3 BoltsEarned to carol")
	local un6 = cues(mB, "Unlocked", aliceId)
	check(#un6 == 1 and un6[1].payload.paintId == "paint_rust_red" and un6[1].payload.label == "Rust Red", "M3 crossing 120 unlocks Rust Red")
	check(#cues(mB, "Unlocked", carol.UserId) == 0, "M3 20 lifetime bolts unlock nothing")
	check(runFlow(carol.UserId, "sim-job:" .. roundB) == "Start,Latch,Delivery,Debrief", "M3 RunFlow steps are crew-level")
	advance(GameConfig.DebriefSeconds + 0.1)
	s = snap()
	check(s.phase == "Dock", "M3 back to the dock after the failed run")
	local recA6 = stored(aliceId)
	check(recA6.bolts == 130 and recA6.lifetimeBolts == 130 and #recA6.grantedRuns == 4, "M3 failed-run bolts saved", recA6.bolts)
	check(keyCount(recA6.grantedRuns, "sim-job:" .. roundB) == 1, "M3 failed run's key stored once")
	check(recA6.stats.runs == 4 and recA6.stats.rescues == 2 and recA6.stats.pods == 6, "M3 failed run counts runs and pods, not rescues")
	local recC6 = stored(carol.UserId)
	check(recC6.bolts == 20 and recC6.stats.runs == 2 and recC6.stats.pods == 1 and recC6.stats.rescues == 0, "M3 carol's 0-pod run still counted")
	pa = progressOf(s, aliceId) or {}
	check(pa.nextPaintId == "paint_storm_grey" and pa.nextUnlockAt == 240 and #pa.unlockedPaints == 3, "M3 next unlock Storm Grey")
end

-- M3-C. EquipPaint validation through the remote --------------------------------------------------------
do
	advance(0.6)
	local mC = mark()
	fire("EquipPaint", alice2, "paint_rust_red")
	check(#cues(mC, "PaintEquipped", aliceId) == 1, "M3 newly unlocked paint can be worn")
	local function silentEquip(label, value)
		advance(0.6)
		local since = mark()
		fire("EquipPaint", alice2, value)
		advance(0)
		check(#cues(since, "PaintEquipped", aliceId) == 0 and #cues(since, "Denied", aliceId) == 0, label)
	end
	silentEquip("M3 EquipPaint drops a number", 5)
	silentEquip("M3 EquipPaint drops nil", nil)
	silentEquip("M3 EquipPaint drops a table", { id = "paint_storm_grey" })
	silentEquip("M3 EquipPaint drops a too-long string", string.rep("p", GameConfig.MaxPaintIdLength + 1))
	silentEquip("M3 EquipPaint drops an unknown id", "paint_gold")
	silentEquip("M3 EquipPaint drops an empty string", "")
	check((progressOf(snap(), aliceId) or {}).equippedPaint == "paint_rust_red", "M3 dropped requests change nothing")
	advance(0.6)
	local mSpam = mark()
	for _ = 1, 10 do
		fire("EquipPaint", alice2, "paint_harbour_blue")
	end
	advance(0)
	check(#cues(mSpam, "PaintEquipped", aliceId) == 1, "M3 a burst of equips: one accepted")
	advance(0.6)
	mSpam = mark()
	fire("EquipPaint", alice2, "paint_harbour_blue")
	advance(0)
	check(#cues(mSpam, "PaintEquipped", aliceId) == 0 and #cues(mSpam, "Denied", aliceId) == 0, "M3 equipping the worn paint does nothing")
	-- Still loading: the first claim fails, so the session is Loading during the backoff.
	table.insert(DS_FAIL, { key = "player_950", mode = "before", store = LIVE })
	leo = addPlayer("Leo", DOCK, 950)
	local mLeo = mark()
	fire("EquipPaint", leo, "paint_crane_yellow")
	advance(0)
	check(deniedText(mLeo, leo) == "Your progress is still loading", "M3 EquipPaint while loading", deniedText(mLeo, leo))
	check((progressOf(snap(), 950) or {}).saveState == "Loading", "M3 leo loading during the claim backoff")
	advance(2)
	check((progressOf(snap(), 950) or {}).saveState == "Ready", "M3 leo loads on the second claim")
end

-- M3-D. Every DataStore call failing: runs still finish; nothing is written; a NotSaving profile logs no -----
-- onboarding step; the late load merges the session's bolts exactly once.
do
	local callsD = #DS_CALLS
	DS_FAIL_ALL = true
	dave = addPlayer("Dave", DOCK)
	advance(0.5)
	check((progressOf(snap(), dave.UserId) or {}).saveState == "Loading", "M3 dave loading during the outage")
	advance(4)
	check((progressOf(snap(), dave.UserId) or {}).saveState == "NotSaving", "M3 failed load -> NotSaving")
	onDock(alice2)
	onDock(carol)
	onDock(leo)
	onDock(dave)
	s = startRun(alice2)
	local roundD = s.roundId
	check(s.phase == "Running" and #s.participants == 4, "M3 outage run starts with four crew", #s.participants)
	atConsole(alice2)
	advance(1.1)
	trigger("Console", alice2)
	advance(0.4)
	hookAndDrop(alice2, "TrainingPad", "FerryPad")
	hookAndDrop(alice2, "WarehouseFloor", "FerryPadLeft")
	atLever(alice2)
	advance(1.2)
	trigger("FerryLever", alice2)
	s = snap()
	check(s.phase == "Debrief" and s.debrief.result == "Rescued" and s.debrief.delivered == 2, "M3 outage: the run still finishes")
	local ed = earningOf(s, dave.UserId)
	check(#s.debrief.earnings == 4 and ed and ed.bolts == 40 and ed.total == 40 and ed.saveState == "NotSaving", "M3 outage: NotSaving player paid for this session")
	check((earningOf(s, aliceId) or {}).total == 170, "M3 outage: alice's total includes the run")
	local pd0 = progressOf(s, dave.UserId) or {}
	check(pd0.unsavedBolts == 40 and pd0.bolts == 40 and pd0.lifetimeBolts == 40, "M3 NotSaving bolts shown as unsaved", pd0.unsavedBolts)
	advance(GameConfig.DebriefSeconds + 0.1)
	s = snap()
	check(s.phase == "Dock", "M3 outage: back to the dock")
	check((progressOf(s, aliceId) or {}).saveState == "Retrying", "M3 outage: a loaded profile goes Retrying", (progressOf(s, aliceId) or {}).saveState)
	check(wroteSince(DS_CALLS, callsD) == 0, "M3 outage: nothing written")
	check(stored(dave.UserId) == nil, "M3 a failed load is never written")
	check(onboard(dave.UserId) == "", "M3 no onboarding step from a NotSaving profile", onboard(dave.UserId))
	check(runFlow(dave.UserId, "sim-job:" .. roundD) == "Start,Latch,Delivery,Debrief", "M3 RunFlow logs whatever the save state")
	DS_FAIL_ALL = false
	advance(GameConfig.Save.LateLoadSeconds + 10)
	s = snap()
	local pd1 = progressOf(s, dave.UserId) or {}
	check(pd1.saveState == "Ready" and pd1.bolts == 40 and pd1.unsavedBolts == 0, "M3 late load merges the session's bolts", pd1.saveState)
	local recD = stored(dave.UserId)
	check(recD and recD.bolts == 40 and recD.stats.runs == 1 and #recD.grantedRuns == 1, "M3 late load saved the grant once")
	check(recD and keyCount(recD.grantedRuns, "sim-job:" .. roundD) == 1, "M3 late load stored the run key once")
	check(onboard(dave.UserId) == "1", "M3 a late load logs Joined", onboard(dave.UserId))
	check((progressOf(s, aliceId) or {}).saveState == "Ready" and stored(aliceId).bolts == 170, "M3 Retrying profile saved once the store is back")
	check(stored(950).bolts == 40 and stored(carol.UserId).bolts == 60, "M3 every loaded profile caught up")
end

-- M3-F. AnalyticsService failing breaks nothing (each failing step warned once) ----------------------------
do
	ANALYTICS_FAIL = true
	local wF = #WARNINGS
	local analyticsBefore = #ANALYTICS
	nia = addPlayer("Nia", DOCK)
	advance(1)
	check((progressOf(snap(), nia.UserId) or {}).saveState == "Ready", "M3 nia loads with analytics failing")
	for _, p in { alice2, carol, leo, dave, nia } do
		onDock(p)
	end
	s = startRun(alice2)
	check(s.phase == "Running" and #s.participants == 5, "M3 analytics-failure run starts")
	atConsole(alice2)
	advance(1.1)
	trigger("Console", alice2)
	advance(0.4)
	hookAndDrop(alice2, "TrainingPad", "FerryPad")
	hookAndDrop(alice2, "PierHead", "FerryPadLeft")
	atLever(alice2)
	advance(1.2)
	trigger("FerryLever", alice2)
	s = snap()
	check(s.phase == "Debrief" and s.debrief.result == "Rescued" and #s.debrief.earnings == 5, "M3 analytics failing: run finishes and pays")
	check((earningOf(s, nia.UserId) or {}).bolts == 40, "M3 analytics failing: nia paid")
	local fw = funnelWarnings(wF)
	check(#fw > 0 and distinct(fw) and has(fw, "Joined") and has(fw, "RunFlow.Start"), "M3 each failing funnel step warned once", table.concat(fw, ","))
	check(#ANALYTICS == analyticsBefore, "M3 nothing logged while analytics fails")
	ANALYTICS_FAIL = false
	advance(GameConfig.DebriefSeconds + 0.1)
	check(snap().phase == "Dock", "M3 analytics failing: back to the dock")
end

-- M3-E. Isolated PlayerData servers (pure helpers, Studio, unlocks, retried saves, failed loads, locks, close) --
local PlayerDataModule = require(FOLDERS.server.PlayerData)
local RewardsModule = require(FOLDERS.server.Rewards)
local SAVE = GameConfig.Save
local fakePhase = "Dock"
local fakeRound = {
	getPhase = function()
		return fakePhase
	end,
	getRoundId = function()
		return 0
	end,
	isParticipant = function()
		return false
	end,
	credit = function() end,
}
-- opts: service (a newDataStoreService), isStudio, bindToClose, remote (wire a fake EquipPaint remote)
local function newServer(jobId, opts)
	local caster = { cues = {}, dirty = 0 }
	function caster:markDirty()
		self.dirty += 1
	end
	function caster:cueTo(player, name, payload)
		table.insert(self.cues, { userId = player.UserId, name = name, payload = payload })
	end
	local remotes = if opts.remote then { EquipPaint = Instance.new("RemoteEvent") } else nil
	local savedJob = game.JobId
	game.JobId = jobId
	local pd = PlayerDataModule.new({
		broadcaster = caster,
		round = fakeRound,
		remotes = remotes,
		dataStoreService = opts.service,
		isStudio = opts.isStudio,
		bindToClose = opts.bindToClose == true,
	})
	game.JobId = savedJob
	local server = { pd = pd, caster = caster, remotes = remotes, loaded = {} }
	server.rewards = RewardsModule.new({ playerData = pd, broadcaster = caster })
	server.close = if opts.bindToClose then CLOSE_HANDLERS[#CLOSE_HANDLERS] else nil
	pd.Loaded:Connect(function(player, state)
		table.insert(server.loaded, player.Name .. ":" .. state)
	end)
	return server
end
local function serverCues(server, name, userId)
	local out = {}
	for _, c in server.caster.cues do
		if c.name == name and (userId == nil or c.userId == userId) then
			table.insert(out, c)
		end
	end
	return out
end
local function progressIn(server, userId)
	for _, p in server.pd:getProgressSnapshot() do
		if p.userId == userId then
			return p
		end
	end
	return {}
end
local function reportFor(roundId, delivered, result, userIds)
	return {
		roundId = roundId,
		layoutId = "A",
		result = result,
		delivered = delivered,
		total = 3,
		deliveredPodIds = {},
		deliveredBy = {},
		participants = userIds,
		leftEarly = {},
		startedAt = NOW - 60,
		endedAt = NOW,
	}
end
-- The Loaded states one player went through on an isolated server (other players' sessions are ignored).
local function loadedOf(server, name)
	local out = {}
	for _, entry in server.loaded do
		local who, state = string.match(entry, "^(.-):(%a+)$")
		if who == name then
			table.insert(out, state)
		end
	end
	return out
end
local function grantBolts(server, player, runKey, bolts)
	return server.pd:grantRun(player, { runKey = runKey, roundId = 1, bolts = bolts, pods = 0, rescued = false })
end
-- Runs a BindToClose handler on its own thread; returns a function that gives its elapsed time (nil: running).
local function runClose(handler)
	local started, finished = NOW, nil
	task.spawn(function()
		handler()
		finished = NOW
	end)
	return function()
		return if finished then finished - started else nil
	end
end
local function sameList(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

-- E1. Pure helpers: bolt formula, run key, store names, schema, migration, grants, unlocks.
do
	check(RewardsModule.boltsFor(0, 3) == 0 and RewardsModule.boltsFor(1, 3) == 20, "M3 boltsFor 0 and 1 pods")
	check(RewardsModule.boltsFor(2, 3) == 40 and RewardsModule.boltsFor(3, 3) == 70, "M3 boltsFor 2 and 3 pods")
	check(RewardsModule.boltsFor(5, 3) == 70 and RewardsModule.boltsFor(-1, 3) == 0 and RewardsModule.boltsFor(0 / 0, 3) == 0, "M3 boltsFor clamps")
	check(RewardsModule.boltsFor(0, 0) == 0, "M3 boltsFor with no pods")
	check(RewardsModule.runKey("job-x", 7) == "job-x:7", "M3 run key")
	check(PlayerDataModule.storeName(true) == STUDIO and PlayerDataModule.storeName(false) == LIVE, "M3 store names")
	check(PlayerDataModule.keyFor(42) == "player_42", "M3 key format")
	local d1, d2 = PlayerDataModule.defaultProfile(), PlayerDataModule.defaultProfile()
	check(d1 ~= d2 and d1.grantedRuns ~= d2.grantedRuns and d1.stats ~= d2.stats, "M3 default profile is fresh each call")
	check(d1.version == SAVE.SchemaVersion and d1.bolts == 0 and d1.equippedPaint == GameConfig.DefaultPaint and d1.lock == nil, "M3 default profile fields")
	local n0, why0 = PlayerDataModule.normalize(nil)
	check(n0 ~= nil and why0 == nil and n0.bolts == 0, "M3 normalize nil gives the default")
	local _, whyText = PlayerDataModule.normalize("garbage")
	check(whyText == "Unreadable", "M3 normalize a string: Unreadable")
	local _, whyNew = PlayerDataModule.normalize({ version = SAVE.SchemaVersion + 1 })
	check(whyNew == "TooNew", "M3 normalize a newer schema: TooNew")
	local _, whyBad = PlayerDataModule.normalize({ version = "one" })
	check(whyBad == "Unreadable", "M3 normalize a bad version: Unreadable")
	local legacy = { bolts = 5, note = "kept" }
	local migrated = PlayerDataModule.normalize(legacy)
	check(migrated.version == 1 and migrated.bolts == 5 and migrated.lifetimeBolts == 5 and migrated.note == "kept", "M3 v0 record migrated to v1")
	check(migrated.stats.runs == 0 and migrated.funnel.onboardingStep == 0 and migrated.equippedPaint == GameConfig.DefaultPaint, "M3 migration fills defaults")
	check(legacy.version == nil and legacy.stats == nil, "M3 normalize never changes its input")
	local manyRuns = {}
	for i = 1, SAVE.GrantedRunsMax + 5 do
		table.insert(manyRuns, "k" .. i)
	end
	table.insert(manyRuns, 3, 99)
	local coerced = PlayerDataModule.normalize({
		version = 1,
		bolts = -3,
		lifetimeBolts = 1.5,
		equippedPaint = "paint_gold",
		grantedRuns = manyRuns,
		funnel = { onboardingStep = 9 },
		stats = { runs = 0 / 0, rescues = math.huge, pods = 2 },
		lock = { jobId = 5, at = 1 },
		updatedAt = -1,
	})
	check(coerced.bolts == 0 and coerced.lifetimeBolts == 0 and coerced.equippedPaint == GameConfig.DefaultPaint, "M3 normalize coerces counts and paint")
	check(#coerced.grantedRuns == SAVE.GrantedRunsMax and coerced.grantedRuns[1] == "k6" and coerced.grantedRuns[SAVE.GrantedRunsMax] == "k25", "M3 normalize keeps the newest run keys")
	check(coerced.funnel.onboardingStep == #GameConfig.Analytics.OnboardingSteps and coerced.lock == nil, "M3 normalize clamps the funnel, drops a bad lock")
	check(coerced.stats.runs == 0 and coerced.stats.rescues == 0 and coerced.stats.pods == 2 and coerced.updatedAt == 0, "M3 normalize coerces stats")
	local raised = PlayerDataModule.normalize({ version = 1, bolts = 30, lifetimeBolts = 10 })
	check(raised.lifetimeBolts == 30, "M3 lifetimeBolts raised to at least bolts")
	local prof = PlayerDataModule.defaultProfile()
	local g1 = PlayerDataModule.applyGrant(prof, { runKey = "a:1", roundId = 1, bolts = 40, pods = 2, rescued = true })
	local g2 = PlayerDataModule.applyGrant(prof, { runKey = "a:1", roundId = 1, bolts = 40, pods = 2, rescued = true })
	check(g1 and not g2 and prof.bolts == 40 and prof.lifetimeBolts == 40 and #prof.grantedRuns == 1, "M3 applyGrant once per run key")
	check(prof.stats.runs == 1 and prof.stats.rescues == 1 and prof.stats.pods == 2, "M3 applyGrant stats")
	for i = 2, SAVE.GrantedRunsMax + 3 do
		PlayerDataModule.applyGrant(prof, { runKey = "a:" .. i, roundId = i, bolts = 0, pods = 0, rescued = false })
	end
	check(#prof.grantedRuns == SAVE.GrantedRunsMax and prof.grantedRuns[1] == "a:4" and prof.stats.runs == SAVE.GrantedRunsMax + 3, "M3 grantedRuns bounded, 0-bolt runs still count")
	check(#PlayerDataModule.unlockedPaints(39) == 1 and #PlayerDataModule.unlockedPaints(40) == 2, "M3 unlocks at 39 and 40")
	check(#PlayerDataModule.unlockedPaints(119) == 2 and #PlayerDataModule.unlockedPaints(120) == 3, "M3 unlocks at 119 and 120")
	check(sameList(PlayerDataModule.unlockedPaints(240), { "paint_crane_yellow", "paint_harbour_blue", "paint_rust_red", "paint_storm_grey" }), "M3 every paint at 240")
	check(PlayerDataModule.isUnlocked("paint_storm_grey", 239) == false and PlayerDataModule.isUnlocked("paint_storm_grey", 240), "M3 isUnlocked at 239 / 240")
	check(PlayerDataModule.isUnlocked("paint_gold", 1000) == false, "M3 isUnlocked unknown id")
end

-- E2. Studio store name, Studio with API access, and Studio memory mode.
do
	check(DS_STORE_NAMES[1] == LIVE, "M3 the live server opened the live store", DS_STORE_NAMES[1])
	IS_STUDIO = true
	local wStudio = #WARNINGS
	local studioOn = newServer("", {})
	check(DS_STORE_NAMES[#DS_STORE_NAMES] == STUDIO, "M3 IS_STUDIO opens the Studio store", DS_STORE_NAMES[#DS_STORE_NAMES])
	check(string.sub(studioOn.pd:getSessionId(), 1, 5) == "guid-", "M3 empty JobId gives a GUID session id", studioOn.pd:getSessionId())
	local sam = addPlayer("Sam", DOCK, 901)
	advance(1)
	check(studioOn.pd:getState(sam) == "Ready", "M3 Studio with API access loads", studioOn.pd:getState(sam))
	local samRec = DATASTORES[STUDIO] and DATASTORES[STUDIO]["player_901"]
	check(samRec and samRec.lock.jobId == studioOn.pd:getSessionId(), "M3 Studio saves to the Studio store")
	check(#WARNINGS == wStudio, "M3 no warning with Studio API access on")
	removePlayer(sam)
	advance(1)
	check(DATASTORES[STUDIO]["player_901"].lock == nil, "M3 Studio release clears the lock")
	studioOn.pd:destroy()

	DATASTORE_DISABLED = true
	local studioOff = newServer("", { remote = true, bindToClose = true })
	local mia = addPlayer("Mia", DOCK, 902)
	advance(1)
	check(studioOff.pd:getState(mia) == "Memory", "M3 Studio without API access: Memory", studioOff.pd:getState(mia))
	local function memoryWarnings()
		local count = 0
		for i = wStudio + 1, #WARNINGS do
			if string.find(WARNINGS[i], "DataStore unavailable in Studio", 1, true) then
				count += 1
			end
		end
		return count
	end
	check(memoryWarnings() == 1, "M3 Memory mode warns once", memoryWarnings())
	local memEarn = studioOff.rewards:grantRun(reportFor(1, 2, "Rescued", { 902 }))
	check(#memEarn == 1 and memEarn[1].bolts == 40 and memEarn[1].total == 40 and memEarn[1].saveState == "Memory", "M3 Memory grant works")
	check(#serverCues(studioOff, "Unlocked", 902) == 1, "M3 Memory unlock cue")
	studioOff.remotes.EquipPaint.OnServerEvent:Fire(mia, "paint_harbour_blue")
	check(studioOff.pd:getEquippedPaint(mia) == "paint_harbour_blue" and #serverCues(studioOff, "PaintEquipped", 902) == 1, "M3 Memory equip works")
	local pm = progressIn(studioOff, 902)
	check(pm.saveState == "Memory" and pm.bolts == 40 and pm.unsavedBolts == 0, "M3 Memory progress")
	check(studioOff.pd:advanceOnboarding(mia, 1) and not studioOff.pd:advanceOnboarding(mia, 1), "M3 Memory onboarding steps once")
	local moe = addPlayer("Moe", DOCK, 903)
	advance(1)
	check(studioOff.pd:getState(moe) == "Memory" and memoryWarnings() == 1, "M3 a second Memory player: no second warning")
	check(#callsFor(DS_CALLS, "player_902", "UpdateAsync") == 1, "M3 Memory never writes (only the live server's claim)")
	local closeMem = runClose(studioOff.close)
	check(closeMem() == 0, "M3 Memory close returns at once", closeMem())
	removePlayer(mia)
	removePlayer(moe)
	advance(1)
	studioOff.pd:destroy()
	DATASTORE_DISABLED = false
	-- GetDataStore works but the probe read fails (API access off): Memory as well, one warning.
	DS_GET_FAIL = true
	local wProbe = #WARNINGS
	local studioProbe = newServer("", {})
	local pia = addPlayer("Pia", DOCK, 904)
	advance(1)
	local probeWarnings = 0
	for i = wProbe + 1, #WARNINGS do
		if string.find(WARNINGS[i], "DataStore unavailable in Studio", 1, true) then
			probeWarnings += 1
		end
	end
	check(studioProbe.pd:getState(pia) == "Memory" and probeWarnings == 1, "M3 failed Studio probe: Memory, one warning")
	removePlayer(pia)
	advance(1)
	studioProbe.pd:destroy()
	DS_GET_FAIL = false
	IS_STUDIO = false
end

-- E3. Unlock thresholds: 39 / 40 / 120 / 240 lifetime bolts, one Unlocked cue per crossing.
do
	local svcU = newDataStoreService()
	isolatedCalls.unlocks = svcU.calls
	local unl = newServer("server-U", { service = svcU })
	local uma = addPlayer("Uma", DOCK, 911)
	advance(0.5)
	check(unl.pd:getState(uma) == "Ready", "M3 uma ready")
	local u1 = grantBolts(unl, uma, "u:1", 39)
	check(u1.applied and u1.lifetimeBolts == 39 and #u1.unlocked == 0, "M3 39 lifetime bolts unlock nothing")
	check(progressIn(unl, 911).nextPaintId == "paint_harbour_blue" and progressIn(unl, 911).nextUnlockAt == 40, "M3 next unlock at 39")
	local u2 = grantBolts(unl, uma, "u:2", 1)
	check(sameList(u2.unlocked, { "paint_harbour_blue" }), "M3 40 unlocks Harbour Blue")
	local u3 = grantBolts(unl, uma, "u:3", 79)
	check(#u3.unlocked == 0 and u3.lifetimeBolts == 119, "M3 119 unlocks nothing new")
	local u4 = grantBolts(unl, uma, "u:4", 1)
	check(sameList(u4.unlocked, { "paint_rust_red" }), "M3 120 unlocks Rust Red")
	local u5 = grantBolts(unl, uma, "u:5", 120)
	check(sameList(u5.unlocked, { "paint_storm_grey" }), "M3 240 unlocks Storm Grey")
	local pu = progressIn(unl, 911)
	check(pu.nextPaintId == nil and pu.nextUnlockAt == nil and #pu.unlockedPaints == 4, "M3 all paints unlocked")
	local u6 = grantBolts(unl, uma, "u:5", 10)
	check(not u6.applied and u6.lifetimeBolts == 240, "M3 a repeated run key changes nothing")
	local ugo = addPlayer("Ugo", DOCK, 912)
	advance(0.5)
	local u7 = grantBolts(unl, ugo, "u:7", 130)
	check(sameList(u7.unlocked, { "paint_harbour_blue", "paint_rust_red" }), "M3 one grant crossing two thresholds: both, in order")
	local ivo = addPlayer("Ivo", DOCK, 913)
	advance(0.5)
	local unlockedCues = {}
	for roundId = 1, 4 do
		unl.rewards:grantRun(reportFor(roundId, 3, "Rescued", { 913 }))
		local list = serverCues(unl, "Unlocked", 913)
		table.insert(unlockedCues, #list)
	end
	local ivoCues = serverCues(unl, "Unlocked", 913)
	check(sameList(unlockedCues, { 1, 2, 2, 3 }), "M3 one Unlocked cue per crossing (70, 140, 210, 280)", table.concat(unlockedCues, ","))
	check(#ivoCues == 3 and ivoCues[1].payload.paintId == "paint_harbour_blue" and ivoCues[3].payload.label == "Storm Grey", "M3 Unlocked cue payloads")
	check(#serverCues(unl, "BoltsEarned", 913) == 4, "M3 BoltsEarned per paid run")
	advance(10)
	check(svcU.stores[LIVE]["player_913"].lifetimeBolts == 280, "M3 unlock grants saved", svcU.stores[LIVE]["player_913"].lifetimeBolts)
	for _, p in { uma, ugo, ivo } do
		removePlayer(p)
	end
	advance(1)
	unl.pd:destroy()
end

-- E4. Idempotent grant on a retried save (and a claim whose reply was lost).
do
	local svcI = newDataStoreService()
	isolatedCalls.retry = svcI.calls
	local idem = newServer("server-I", { service = svcI })
	table.insert(svcI.fail, { key = "player_921", mode = "after" })
	local ivy = addPlayer("Ivy", DOCK, 921)
	advance(0.05)
	check(idem.pd:getState(ivy) == "Loading", "M3 ivy loading")
	advance(1.5)
	check(idem.pd:getState(ivy) == "Ready" and svcI.stores[LIVE]["player_921"].lock.jobId == "server-I", "M3 lost claim reply: the retry finds its own lock")
	check(wroteSince(svcI.calls, 0, "player_921") == 2, "M3 both claims wrote (the first reply was lost)")
	table.insert(svcI.fail, { key = "player_921", mode = "after" })
	local idemReport = reportFor(1, 1, "OutOfTime", { 921 })
	local ie = idem.rewards:grantRun(idemReport)
	check(#ie == 1 and ie[1].bolts == 20 and ie[1].total == 20 and ie[1].saveState == "Ready", "M3 ivy earns 20")
	advance(10)
	local ivyRec = svcI.stores[LIVE]["player_921"]
	check(ivyRec.bolts == 20 and ivyRec.lifetimeBolts == 20 and ivyRec.stats.runs == 1, "M3 retried save granted once", ivyRec.bolts)
	check(#ivyRec.grantedRuns == 1 and keyCount(ivyRec.grantedRuns, "server-I:1") == 1, "M3 retried save stored one key")
	check(#callsFor(svcI.calls, "player_921", "UpdateAsync") == 4, "M3 the lost save reply was retried once")
	local pi = progressIn(idem, 921)
	check(pi.saveState == "Ready" and pi.bolts == 20 and pi.unsavedBolts == 0, "M3 retried save confirmed")
	local again = idem.rewards:grantRun(idemReport)
	check(#again == 1 and again[1].total == 20 and #serverCues(idem, "BoltsEarned", 921) == 1, "M3 repeat grantRun returns the cached earnings")
	local direct = idem.pd:grantRun(ivy, { runKey = "server-I:1", roundId = 1, bolts = 20, pods = 1, rescued = false })
	check(direct and not direct.applied and direct.bolts == 20, "M3 grantRun ignores a granted key")
	advance(SAVE.AutosaveSeconds + SAVE.AutosaveCheckSeconds)
	check(svcI.stores[LIVE]["player_921"].bolts == 20, "M3 later autosaves never re-grant")
	removePlayer(ivy)
	advance(1)
	check(svcI.stores[LIVE]["player_921"].lock == nil and svcI.stores[LIVE]["player_921"].bolts == 20, "M3 release keeps the single grant")
	idem.pd:destroy()
end

-- E5. A failed load never writes; the late load merges the session's grant exactly once.
do
	local svcF = newDataStoreService()
	isolatedCalls.failed = svcF.calls
	svcF.stores[LIVE] = {
		player_931 = {
			version = 1,
			bolts = 50,
			lifetimeBolts = 50,
			equippedPaint = "paint_harbour_blue",
			grantedRuns = { "old:1" },
			funnel = { onboardingStep = 5 },
			stats = { runs = 2, rescues = 1, pods = 3 },
			updatedAt = 1,
		},
		player_932 = "not a profile",
	}
	local failed = newServer("server-F", { service = svcF })
	for _ = 1, SAVE.LoadAttempts do
		table.insert(svcF.fail, { key = "player_931", mode = "before" })
	end
	local fay = addPlayer("Fay", DOCK, 931)
	advance(0.5)
	check(failed.pd:getState(fay) == "Loading", "M3 fay loading")
	advance(4)
	check(failed.pd:getState(fay) == "NotSaving" and sameList(loadedOf(failed, "Fay"), { "NotSaving" }), "M3 every claim failed: NotSaving")
	check(wroteSince(svcF.calls, 0, "player_931") == 0 and svcF.stores[LIVE]["player_931"].bolts == 50, "M3 failed load wrote nothing")
	check(not failed.pd:advanceOnboarding(fay, 1), "M3 no onboarding step while NotSaving")
	local fe = failed.rewards:grantRun(reportFor(1, 2, "Rescued", { 931 }))
	check(fe[1].total == 40 and fe[1].saveState == "NotSaving", "M3 NotSaving earning counts this session")
	local pf = progressIn(failed, 931)
	check(pf.unsavedBolts == 40 and pf.bolts == 40 and pf.lifetimeBolts == 40 and pf.saveState == "NotSaving", "M3 unsavedBolts shows the earnings")
	advance(20)
	check(wroteSince(svcF.calls, 0, "player_931") == 0, "M3 no autosave from a failed load")
	advance(SAVE.LateLoadSeconds)
	check(failed.pd:getState(fay) == "Ready" and sameList(loadedOf(failed, "Fay"), { "NotSaving", "Ready" }), "M3 late load succeeds", failed.pd:getState(fay))
	local fayRec = svcF.stores[LIVE]["player_931"]
	check(fayRec.bolts == 90 and fayRec.lifetimeBolts == 90 and #fayRec.grantedRuns == 2, "M3 late load merged the grant", fayRec.bolts)
	check(keyCount(fayRec.grantedRuns, "server-F:1") == 1 and fayRec.stats.runs == 3 and fayRec.stats.rescues == 2, "M3 late load merged once")
	check(fayRec.equippedPaint == "paint_harbour_blue" and fayRec.funnel.onboardingStep == 5, "M3 late load kept the stored paint and funnel")
	local pf2 = progressIn(failed, 931)
	check(pf2.bolts == 90 and pf2.unsavedBolts == 0 and pf2.equippedPaint == "paint_harbour_blue", "M3 view after the late load")
	advance(SAVE.AutosaveSeconds + SAVE.AutosaveCheckSeconds)
	check(svcF.stores[LIVE]["player_931"].bolts == 90, "M3 autosave after the late load keeps one grant")
	-- An unreadable record: NotSaving at once, no late loads, never replaced by defaults.
	local una = addPlayer("Una", DOCK, 932)
	advance(1)
	check(failed.pd:getState(una) == "NotSaving", "M3 unreadable record: NotSaving")
	advance(SAVE.LateLoadSeconds * SAVE.LateLoadAttempts + 10)
	check(svcF.stores[LIVE]["player_932"] == "not a profile" and #callsFor(svcF.calls, "player_932") == 1, "M3 unreadable record never written, no late loads")
	removePlayer(una)
	removePlayer(fay)
	advance(1)
	check(svcF.stores[LIVE]["player_932"] == "not a profile" and svcF.stores[LIVE]["player_931"].lock == nil, "M3 releases after a failed load")
	failed.pd:destroy()
end

-- E6. Locks: fresh foreign lock, stale lock, lock lost at save, newer schema, two servers.
do
	local svcL = newDataStoreService()
	isolatedCalls.locks = svcL.calls
	svcL.stores[LIVE] = {
		player_941 = { version = 1, bolts = 10, lifetimeBolts = 10, lock = { jobId = "server-Z", at = os.time() } },
	}
	local lockA = newServer("server-A", { service = svcL })
	local lou = addPlayer("Lou", DOCK, 941)
	advance(5)
	check(lockA.pd:getState(lou) == "NotSaving", "M3 fresh foreign lock: NotSaving", lockA.pd:getState(lou))
	check(wroteSince(svcL.calls, 0, "player_941") == 0 and svcL.stores[LIVE]["player_941"].lock.jobId == "server-Z", "M3 fresh foreign lock: no write")
	advance(SAVE.LateLoadSeconds * (SAVE.LateLoadAttempts - 1) - 5)
	check(lockA.pd:getState(lou) == "NotSaving", "M3 late loads wait while the lock is fresh")
	advance(SAVE.LateLoadSeconds + 5)
	check(lockA.pd:getState(lou) == "Ready" and svcL.stores[LIVE]["player_941"].lock.jobId == "server-A", "M3 a lock gone stale is taken by a late load")
	check(sameList(loadedOf(lockA, "Lou"), { "NotSaving", "Ready" }), "M3 Loaded fires on the failed load and on the late load")
	check(svcL.stores[LIVE]["player_941"].bolts == 10, "M3 taking a stale lock keeps the data")
	svcL.stores[LIVE]["player_942"] = {
		version = 1,
		bolts = 5,
		lifetimeBolts = 5,
		lock = { jobId = "server-Z", at = os.time() - SAVE.LockStaleSeconds - 10 },
	}
	local sol = addPlayer("Sol", DOCK, 942)
	advance(0.5)
	check(lockA.pd:getState(sol) == "Ready" and svcL.stores[LIVE]["player_942"].lock.jobId == "server-A", "M3 stale lock at join is taken")
	-- Another server takes the profile while this one holds it: the next save meets its lock and stops.
	svcL.stores[LIVE]["player_942"].lock = { jobId = "server-B", at = os.time() }
	local wLock = #WARNINGS
	lockA.rewards:grantRun(reportFor(5, 1, "OutOfTime", { 942 }))
	advance(10)
	check(lockA.pd:getState(sol) == "NotSaving", "M3 foreign lock at save: NotSaving", lockA.pd:getState(sol))
	local solRec = svcL.stores[LIVE]["player_942"]
	check(solRec.bolts == 5 and solRec.lock.jobId == "server-B" and #solRec.grantedRuns == 0, "M3 foreign lock at save: record untouched")
	local lockLostWarned = false
	for i = wLock + 1, #WARNINGS do
		if string.find(WARNINGS[i], "LockLost", 1, true) then
			lockLostWarned = true
		end
	end
	check(lockLostWarned, "M3 lock loss warned")
	local solCalls = #callsFor(svcL.calls, "player_942")
	advance(SAVE.AutosaveSeconds + SAVE.AutosaveCheckSeconds)
	removePlayer(sol)
	advance(1)
	check(#callsFor(svcL.calls, "player_942") == solCalls, "M3 after a lost lock: no autosave, no release write")
	-- A record written by a newer schema: never written, no late loads.
	svcL.stores[LIVE]["player_943"] = { version = SAVE.SchemaVersion + 1, bolts = 999, future = true }
	local tia = addPlayer("Tia", DOCK, 943)
	advance(1)
	check(lockA.pd:getState(tia) == "NotSaving", "M3 newer schema: NotSaving")
	advance(SAVE.LateLoadSeconds * SAVE.LateLoadAttempts + 10)
	removePlayer(tia)
	advance(1)
	local tiaRec = svcL.stores[LIVE]["player_943"]
	check(tiaRec.version == SAVE.SchemaVersion + 1 and tiaRec.bolts == 999 and tiaRec.future == true, "M3 newer schema never written")
	check(#callsFor(svcL.calls, "player_943") == 1, "M3 newer schema: one claim, no late loads")
	-- Two servers, one player: the first claim wins; the second server never writes.
	removePlayer(lou)
	advance(1)
	local lockB = newServer("server-B", { service = svcL })
	local max = addPlayer("Max", DOCK, 944)
	advance(5)
	check(lockA.pd:getState(max) == "Ready" and lockB.pd:getState(max) == "NotSaving", "M3 two servers: one owner")
	check(svcL.stores[LIVE]["player_944"].lock.jobId == "server-A" and wroteSince(svcL.calls, 0, "player_944") == 1, "M3 two servers: only the owner wrote")
	lockA.rewards:grantRun(reportFor(9, 2, "Rescued", { 944 }))
	lockB.rewards:grantRun(reportFor(9, 2, "Rescued", { 944 }))
	advance(10)
	check(svcL.stores[LIVE]["player_944"].bolts == 40, "M3 two servers: the owner's grant saved, the other never writes")
	removePlayer(max)
	advance(1)
	check(svcL.stores[LIVE]["player_944"].lock == nil and wroteSince(svcL.calls, 0, "player_944") == 3, "M3 two servers: owner released")
	lockA.pd:destroy()
	lockB.pd:destroy()
end

-- E7. BindToClose: releases every loaded profile, waits for a write in flight, finishes within the budget.
do
	local svcC = newDataStoreService()
	isolatedCalls.close = svcC.calls
	local closer = newServer("server-C", { service = svcC, bindToClose = true })
	local bea = addPlayer("Bea", DOCK, 951)
	local ben = addPlayer("Ben", DOCK, 952)
	advance(0.5)
	check(closer.pd:getState(bea) == "Ready" and closer.pd:getState(ben) == "Ready", "M3 close: both loaded")
	svcC.latency = 3
	closer.rewards:grantRun(reportFor(1, 3, "Rescued", { 951 }))
	advance(6)
	local beaCalls = callsFor(svcC.calls, "player_951", "UpdateAsync")
	local inFlight = beaCalls[#beaCalls]
	check(#beaCalls == 2 and not inFlight.done, "M3 close: bea's save is in flight")
	local closeStartedAt = NOW
	local closeElapsed = runClose(closer.close)
	advance(SAVE.CloseBudgetSeconds + 5)
	check(closeElapsed() ~= nil and closeElapsed() <= SAVE.CloseBudgetSeconds, "M3 close finishes within the budget", closeElapsed())
	beaCalls = callsFor(svcC.calls, "player_951", "UpdateAsync")
	check(#beaCalls == 3 and beaCalls[3].at >= beaCalls[2].doneAt, "M3 close waits for the write in flight")
	local beaRec, benRec = svcC.stores[LIVE]["player_951"], svcC.stores[LIVE]["player_952"]
	check(beaRec.bolts == 70 and beaRec.lock == nil and benRec.lock == nil, "M3 close released every loaded profile")
	check(closeStartedAt + closeElapsed() >= beaCalls[3].doneAt, "M3 close returns after the release write lands")
	local afterClose = #svcC.calls
	local cy = addPlayer("Cy", DOCK, 953)
	advance(SAVE.AutosaveSeconds * 2)
	check(#svcC.calls == afterClose and closer.pd:getState(cy) == "NotSaving", "M3 after close: no autosave, no new loads")
	local closeTwice = runClose(closer.close)
	check(closeTwice() == 0, "M3 a second close returns at once")
	for _, p in { bea, ben, cy } do
		removePlayer(p)
	end
	advance(1)
	closer.pd:destroy()
	-- A store too slow for the budget: close gives up at the budget (live) or the Studio budget.
	local function slowClose(isStudio, userId)
		local svc = newDataStoreService()
		local server = newServer("server-slow", { service = svc, isStudio = isStudio, bindToClose = true })
		local p = addPlayer("Slow" .. userId, DOCK, userId)
		advance(1)
		local ready = server.pd:getState(p) == "Ready"
		svc.latency = 60
		local elapsed = runClose(server.close)
		advance(SAVE.CloseBudgetSeconds + 2)
		local result = elapsed()
		removePlayer(p)
		advance(61)
		server.pd:destroy()
		return ready, result, svc
	end
	local wSlow = #WARNINGS
	local readyLive, slowLive = slowClose(false, 961)
	check(readyLive and slowLive ~= nil and math.abs(slowLive - SAVE.CloseBudgetSeconds) < 0.25, "M3 close gives up at the live budget", slowLive)
	local readyStudio, slowStudio, svcStudio = slowClose(true, 962)
	check(readyStudio and slowStudio ~= nil and math.abs(slowStudio - SAVE.StudioCloseBudgetSeconds) < 0.25, "M3 Studio close budget", slowStudio)
	check(svcStudio.names[1] == STUDIO, "M3 Studio server opened the Studio store")
	local budgetWarned = 0
	for i = wSlow + 1, #WARNINGS do
		if string.find(WARNINGS[i], "close budget used up", 1, true) then
			budgetWarned += 1
		end
	end
	check(budgetWarned == 2, "M3 close budget warnings", budgetWarned)
end

-- E8. Autosave: refreshes the lock on schedule and skips ticks while the request budget is low.
do
	local svcB = newDataStoreService()
	isolatedCalls.autosave = svcB.calls
	local saver = newServer("server-S", { service = svcB })
	local abe = addPlayer("Abe", DOCK, 971)
	advance(0.5)
	local lockAt0 = svcB.stores[LIVE]["player_971"].lock.at
	svcB.budget = SAVE.MinAutosaveBudget - 1
	local wroteLow = #svcB.calls
	advance(SAVE.AutosaveSeconds * 2)
	check(wroteSince(svcB.calls, wroteLow, "player_971") == 0, "M3 autosave skipped while the budget is low")
	svcB.budget = 100
	advance(SAVE.AutosaveCheckSeconds + 1)
	check(wroteSince(svcB.calls, wroteLow, "player_971") == 1, "M3 autosave resumes with budget")
	check(svcB.stores[LIVE]["player_971"].lock.at > lockAt0, "M3 autosave refreshes the lock time")
	local nAuto = #svcB.calls
	advance(SAVE.AutosaveSeconds + SAVE.AutosaveCheckSeconds)
	check(wroteSince(svcB.calls, nAuto, "player_971") == 1, "M3 one autosave per interval")
	removePlayer(abe)
	advance(1)
	saver.pd:destroy()
end

-- E9. More unsaved grants than one write may apply (GrantedRunsMax): autosave and release flush them all.
do
	local svcO = newDataStoreService()
	isolatedCalls.overflow = svcO.calls
	local over = newServer("server-O", { service = svcO })
	local ola = addPlayer("Ola", DOCK, 981)
	local oli = addPlayer("Oli", DOCK, 982)
	advance(0.5)
	check(over.pd:getState(ola) == "Ready" and over.pd:getState(oli) == "Ready", "M3 overflow: both loaded")
	svcO.failAll = true
	local runs = SAVE.GrantedRunsMax + 5
	for i = 1, runs do
		grantBolts(over, ola, "ola:" .. i, 1)
		grantBolts(over, oli, "oli:" .. i, 1)
	end
	advance(10)
	check(over.pd:getState(ola) == "Retrying" and progressIn(over, 981).unsavedBolts == runs, "M3 overflow: grants kept while saves fail")
	svcO.failAll = false
	removePlayer(oli) -- release: flush the overflow with the lock kept, then the release write
	advance(SAVE.RetrySaveSeconds + 3 * SAVE.MinSaveGapSeconds)
	local olaRec, oliRec = svcO.stores[LIVE]["player_981"], svcO.stores[LIVE]["player_982"]
	check(olaRec.bolts == runs and olaRec.stats.runs == runs and #olaRec.grantedRuns == SAVE.GrantedRunsMax, "M3 overflow: autosave flushes every grant", olaRec.bolts)
	check(progressIn(over, 981).unsavedBolts == 0 and over.pd:getState(ola) == "Ready", "M3 overflow: nothing left unsaved")
	check(oliRec.bolts == runs and oliRec.stats.runs == runs and oliRec.lock == nil, "M3 overflow: release flushes every grant", oliRec.bolts)
	removePlayer(ola)
	advance(1)
	over.pd:destroy()
end

-- E10. Carry: grants whose save and release both failed are saved by a rejoin to the same server, exactly once.
do
	local svcR = newDataStoreService()
	isolatedCalls.carry = svcR.calls
	local carrySrv = newServer("server-R", { service = svcR })
	local rex = addPlayer("Rex", DOCK, 1011)
	advance(0.5)
	check(carrySrv.pd:getState(rex) == "Ready", "M3 carry: rex loaded")
	svcR.failAll = true
	carrySrv.rewards:grantRun(reportFor(1, 3, "Rescued", { 1011 }))
	advance(10)
	check(carrySrv.pd:getState(rex) == "Retrying" and progressIn(carrySrv, 1011).unsavedBolts == 70, "M3 carry: grant kept while saves fail")
	removePlayer(rex)
	advance(10)
	local rexRec = svcR.stores[LIVE]["player_1011"]
	check(rexRec.bolts == 0 and rexRec.lock ~= nil and rexRec.lock.jobId == "server-R", "M3 carry: the release failed too")
	svcR.failAll = false
	local rex2 = addPlayer("Rex", DOCK, 1011)
	advance(0.05)
	local pr = progressIn(carrySrv, 1011)
	check(pr.saveState == "Loading" and pr.unsavedBolts == 70 and pr.bolts == 70, "M3 carry: the rejoin takes the carried grant", pr.unsavedBolts)
	advance(SAVE.MinSaveGapSeconds + 2)
	rexRec = svcR.stores[LIVE]["player_1011"]
	check(carrySrv.pd:getState(rex2) == "Ready" and rexRec.bolts == 70 and rexRec.stats.runs == 1, "M3 carry: the rejoin saved the grant", rexRec.bolts)
	check(#rexRec.grantedRuns == 1 and progressIn(carrySrv, 1011).unsavedBolts == 0, "M3 carry: one key stored, nothing unsaved")
	removePlayer(rex2)
	advance(1)
	rexRec = svcR.stores[LIVE]["player_1011"]
	check(rexRec.lock == nil and rexRec.bolts == 70 and rexRec.stats.runs == 1, "M3 carry: released after the rejoin")
	-- Release writes that committed but lost every reply: the grant is carried, and the rejoin grants it once.
	local rae = addPlayer("Rae", DOCK, 1012)
	advance(0.5)
	svcR.failAll = true
	carrySrv.rewards:grantRun(reportFor(2, 2, "Rescued", { 1012 }))
	advance(10)
	check(carrySrv.pd:getState(rae) == "Retrying", "M3 carry: rae retrying")
	svcR.failAll = false
	for _ = 1, SAVE.SaveAttempts do
		table.insert(svcR.fail, { key = "player_1012", mode = "after" })
	end
	removePlayer(rae)
	advance(10)
	local raeRec = svcR.stores[LIVE]["player_1012"]
	check(raeRec.bolts == 40 and raeRec.lock == nil and #svcR.fail == 0, "M3 carry: the release wrote, every reply lost")
	local rae2 = addPlayer("Rae", DOCK, 1012)
	advance(SAVE.MinSaveGapSeconds + 2)
	raeRec = svcR.stores[LIVE]["player_1012"]
	check(carrySrv.pd:getState(rae2) == "Ready" and raeRec.bolts == 40 and raeRec.stats.runs == 1, "M3 carry: a committed release is not granted twice", raeRec.bolts)
	check(#raeRec.grantedRuns == 1 and progressIn(carrySrv, 1012).bolts == 40 and progressIn(carrySrv, 1012).unsavedBolts == 0, "M3 carry: view and key after the rejoin")
	check(#serverCues(carrySrv, "Unlocked", 1012) == 1, "M3 carry: no repeat Unlocked cue for a grant the record holds")
	removePlayer(rae2)
	advance(1)
	carrySrv.pd:destroy()
end

-- E11. Close while a NotSaving session's late claim is in flight: close waits; the lock is cleared, the grant saved.
do
	local svcK = newDataStoreService()
	isolatedCalls.closeClaim = svcK.calls
	svcK.stores[LIVE] = {
		player_1021 = {
			version = 1,
			bolts = 10,
			lifetimeBolts = 10,
			lock = { jobId = "server-Z", at = os.time() - SAVE.LockStaleSeconds + 20 },
		},
	}
	local closing = newServer("server-K", { service = svcK, bindToClose = true })
	local kai = addPlayer("Kai", DOCK, 1021)
	advance(5)
	check(closing.pd:getState(kai) == "NotSaving", "M3 close/claim: NotSaving behind a fresh lock")
	closing.rewards:grantRun(reportFor(1, 2, "Rescued", { 1021 }))
	local claims0 = #callsFor(svcK.calls, "player_1021", "UpdateAsync")
	local steps = 0
	while #callsFor(svcK.calls, "player_1021", "UpdateAsync") == claims0 and steps < 10000 do
		advance(0.01)
		steps += 1
	end
	local kaiCalls = callsFor(svcK.calls, "player_1021", "UpdateAsync")
	check(#kaiCalls == claims0 + 1 and not kaiCalls[#kaiCalls].done, "M3 close/claim: a late claim is in flight")
	local closeStartedAt = NOW
	local closeElapsed = runClose(closing.close)
	advance(2)
	local kaiRec = svcK.stores[LIVE]["player_1021"]
	check(closeElapsed() ~= nil and closeElapsed() <= SAVE.CloseBudgetSeconds, "M3 close/claim: close finished in budget", closeElapsed())
	check(kaiRec.lock == nil and kaiRec.bolts == 50 and kaiRec.stats.runs == 1, "M3 close/claim: lock cleared, grant written", kaiRec.bolts)
	kaiCalls = callsFor(svcK.calls, "player_1021", "UpdateAsync")
	local releaseCall = kaiCalls[#kaiCalls]
	check(#kaiCalls == claims0 + 2 and releaseCall.wrote and closeStartedAt + closeElapsed() >= releaseCall.doneAt, "M3 close/claim: close returned after the release write landed")
	removePlayer(kai)
	advance(1)
	closing.pd:destroy()
end

-- E12. Unlocks without a base: no false Unlocked cues or Locked refusals; a load cues what its merge unlocked.
do
	local svcN = newDataStoreService()
	isolatedCalls.noBase = svcN.calls
	svcN.stores[LIVE] = {
		player_1031 = {
			version = 1,
			bolts = 300,
			lifetimeBolts = 300,
			equippedPaint = "paint_rust_red",
			lock = { jobId = "server-Z", at = os.time() },
		},
		player_1032 = { version = 1, bolts = 30, lifetimeBolts = 30, lock = { jobId = "server-Z", at = os.time() } },
	}
	local nb = newServer("server-N", { service = svcN, remote = true })
	local vet = addPlayer("Vet", DOCK, 1031)
	local nov = addPlayer("Nov", DOCK, 1032)
	advance(5)
	check(nb.pd:getState(vet) == "NotSaving" and nb.pd:getState(nov) == "NotSaving", "M3 no base: NotSaving behind a fresh lock")
	check(progressIn(nb, 1031).baseLoaded == false, "M3 no base: baseLoaded false while NotSaving")
	nb.rewards:grantRun(reportFor(1, 2, "Rescued", { 1031 }))
	nb.rewards:grantRun(reportFor(2, 1, "OutOfTime", { 1032 }))
	check(#serverCues(nb, "BoltsEarned", 1031) == 1 and progressIn(nb, 1031).lifetimeBolts == 40, "M3 no base: vet earns 40 this session")
	check(#serverCues(nb, "Unlocked", 1031) == 0 and #serverCues(nb, "Unlocked", 1032) == 0, "M3 no base: no Unlocked cue for session-only crossings")
	nb.remotes.EquipPaint.OnServerEvent:Fire(vet, "paint_rust_red")
	local vd = serverCues(nb, "Denied", 1031)
	local vdReason = if #vd > 0 then vd[#vd].payload.reason else nil
	check(#vd == 1 and vdReason == "Your progress did not load", "M3 no base: an owned paint is never called locked", vdReason)
	advance(1)
	nb.remotes.EquipPaint.OnServerEvent:Fire(vet, "paint_harbour_blue")
	local ve = serverCues(nb, "PaintEquipped", 1031)
	check(#ve == 1 and ve[1].payload.paintId == "paint_harbour_blue", "M3 no base: a paint this session unlocked still equips")
	-- The late loads take the lock once it goes stale; each merge cues only what it unlocked.
	advance(SAVE.LockStaleSeconds + SAVE.LateLoadSeconds)
	check(nb.pd:getState(vet) == "Ready" and nb.pd:getState(nov) == "Ready", "M3 no base: late loads succeed", nb.pd:getState(vet))
	check(#serverCues(nb, "Unlocked", 1031) == 0, "M3 no base: a merge crossing nothing new cues nothing (300 + 40)")
	local nc = serverCues(nb, "Unlocked", 1032)
	check(#nc == 1 and nc[1].payload.paintId == "paint_harbour_blue" and nc[1].payload.label == "Harbour Blue", "M3 no base: the merge cues its crossing once (30 + 20)")
	local pv = progressIn(nb, 1031)
	check(pv.baseLoaded == true and pv.lifetimeBolts == 340 and #pv.unlockedPaints == 4, "M3 no base: the loaded view", pv.lifetimeBolts)
	advance(SAVE.MinSaveGapSeconds + 1)
	check(svcN.stores[LIVE]["player_1032"].lifetimeBolts == 50 and svcN.stores[LIVE]["player_1031"].bolts == 340, "M3 no base: merged grants saved")
	-- Grants earned while Loading report no unlock; the claim that lands cues it once.
	svcN.latency = 5
	local lia = addPlayer("Lia", DOCK, 1033)
	advance(1)
	check(nb.pd:getState(lia) == "Loading", "M3 no base: lia loading")
	local lr = nb.pd:grantRun(lia, { runKey = "lia:1", roundId = 1, bolts = 70, pods = 3, rescued = true })
	check(lr ~= nil and lr.applied and #lr.unlocked == 0, "M3 no base: a Loading grant reports no unlock")
	advance(5)
	local lc = serverCues(nb, "Unlocked", 1033)
	check(nb.pd:getState(lia) == "Ready" and #lc == 1 and lc[1].payload.paintId == "paint_harbour_blue", "M3 no base: the claim cues the Loading grant's unlock once", #lc)
	svcN.latency = 0.1
	for _, p in { vet, nov, lia } do
		removePlayer(p)
	end
	advance(12)
	nb.pd:destroy()
end

-- M3-G. Store hygiene, then the live server's own BindToClose -------------------------------------------
do
	local function hygiene(calls)
		for _, c in calls do
			if c.op == "SetAsync" or c.op == "RemoveAsync" then
				return false, c.op
			end
			if c.op == "GetAsync" and c.key ~= "studio_probe" then
				return false, "GetAsync " .. tostring(c.key)
			end
		end
		return true, nil
	end
	isolatedCalls.live = DS_CALLS
	for label, calls in isolatedCalls do
		local ok, bad = hygiene(calls)
		check(ok, "M3 only UpdateAsync on player data (" .. label .. ")", bad)
	end
	check(fakePhase == "Dock" and snap().phase == "Dock", "M3 live server idle in the dock before close")
	local liveCrew = { alice2, carol, leo, dave, nia }
	local liveClose = runClose(CLOSE_HANDLERS[1])
	advance(SAVE.CloseBudgetSeconds + 1)
	check(liveClose() ~= nil and liveClose() <= SAVE.CloseBudgetSeconds, "M3 live BindToClose within the budget", liveClose())
	local allReleased = true
	for _, p in liveCrew do
		local rec = stored(p.UserId)
		if not rec or rec.lock ~= nil then
			allReleased = false
		end
	end
	check(allReleased, "M3 live BindToClose released every loaded profile")
	check(stored(aliceId).bolts == 210 and stored(aliceId).lifetimeBolts == 210, "M3 alice's bolts after close", stored(aliceId).bolts)
end

-- Milestone 3 warnings: only the expected kinds
local allowed = {
	"[PlayerData] could not load",
	"[PlayerData] save failed for",
	"this server stops saving it",
	"DataStore unavailable in Studio",
	"close budget used up",
	"[Funnel] ",
}
local strayM3 = {}
for i = M3_WARNINGS_FROM + 1, #WARNINGS do
	local known = false
	for _, pattern in allowed do
		if string.find(WARNINGS[i], pattern, 1, true) then
			known = true
			break
		end
	end
	if not known then
		table.insert(strayM3, WARNINGS[i])
	end
end
check(#strayM3 == 0, "M3 no unexpected warnings", table.concat(strayM3, " | "))

print(string.format("RESULT %d pass, %d fail", PASS, FAIL))
