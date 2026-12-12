#!/usr/bin/env node
// Ember Isle solo playtest with bots through Studio's MCP server.
//
//   node tools/emberisle/playtest_emberisle.mjs [--studio <id|name>] [--keep] [--skip-walk] [--walks-only] [--walks from:to,...] [--interior] [--props]
//
// Needs the arena in ServerStorage.CrosswireArenas.EmberIsle (build_emberisle.mjs) and "EmberIsle" in the place's
// Config.Arenas.Rotation. Starts play, forces the map (/cwmap emberisle), queues a solo match with bots, then checks:
//   - invisible walls (collidable or queryable parts that are nearly see-through) and queryable skins
//   - shot blocking: 72 horizontal rays from inside every building, counted as wall hits or escapes (openings)
//   - pathfinding from each team's spawn to every floor and roof, and spawn to spawn (route lengths and times)
//   - a real character walking the paths (stairs, ladders, roof hatches) to five targets
//   - bots moving and fighting over 60+ s
// Prints a JSON report and writes it to docs/blackline/maps/emberisle/playtest/report.json. Never saves the place.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { StudioMcp } from '../studio/mcp.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.join(HERE, '..', '..', 'docs', 'blackline', 'maps', 'emberisle', 'playtest', process.argv.includes('--interior') ? 'report_interior.json' : process.argv.includes('--props') ? 'report_props.json' : process.argv.includes('--walks-only') ? 'report_walks.json' : 'report.json');
const args = process.argv.slice(2);
const opt = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : undefined; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const mcp = await new StudioMcp().init();
let studios = [];
for (let i = 0; i < 15 && studios.length === 0; i++) {
  studios = JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [];
  if (studios.length === 0) await sleep(2000);
}
const studio = opt('--studio') ? studios.find((s) => s.id === opt('--studio') || s.name === opt('--studio')) : studios[0];
if (!studio) { console.error('No Studio connected'); process.exit(1); }
const run = async (dm, code, timeout = 60000) => {
  for (let a = 1; ; a++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, timeout); }
    catch (e) { if (a >= 4 || !/not reachable|No OnInvoke|timed out|DataModel/i.test(e.message)) throw e; await sleep(2500); }
  }
};
// Runs a server job in a thread (long single calls time out over MCP) and polls _G.__ei[key].
const job = async (key, body, maxSec = 240) => {
  await run('Server', `_G.__ei = _G.__ei or {}; _G.__ei.${key} = nil
task.spawn(function()
  local ok, res = pcall(function() ${body} end)
  _G.__ei.${key} = game:GetService("HttpService"):JSONEncode(ok and res or { error = tostring(res) })
end) return "started"`);
  for (let t = 0; t < maxSec; t += 3) {
    await sleep(3000);
    const r = await run('Server', `return _G.__ei and _G.__ei.${key} or ""`);
    if (r) return JSON.parse(r);
  }
  throw new Error(`${key} timed out`);
};

// World points (feet), from the built model: floor top + 3.
const P = {
  red_floor: [5570, 29.5, 200], red_upper: [5560, 43.5, 200], red_roof: [5575, 57.5, 175],
  blue_floor: [6430, 29.5, 200], blue_upper: [6440, 43.5, 200], blue_roof: [6425, 57.5, 175],
  relay_floor: [6000, 23.5, 62], relay_upper: [6004, 35.5, 62], relay_roof: [5995, 47.5, 62],
  wh_floor: [5605, 9.5, -120], wh_mezz: [5605, 21.5, -99],
  resort_lobby: [6365, 13.5, -185], resort_upper: [6360, 27.5, -185], resort_roof: [6370, 41.5, -185],
  houseA_floor: [6290, 15.5, -10], houseA_upper: [6287, 27.5, -10], houseA_roof: [6292, 39.5, -10],
  houseB_floor: [6375, 15.5, -5], houseC_floor: [6289, 15.5, -95], houseB_upper: [6372, 27.5, -5], houseB_roof: [6379, 39.5, -5], houseC_upper: [6288, 27.5, -95], houseC_roof: [6281, 39.5, -95], houseD_floor: [6396, 15.5, -82], houseD_upper: [6395, 27.5, -82], houseD_roof: [6388, 39.5, -82],
  // Volcano interior (cave centre = volcano centre (6115, -283); floors L1 12, L2 30, L3 48; summit station 122).
  cave_w: [6059, 15, -307], cave_e: [6171, 15, -259], cave_l2w: [6065, 33, -303], cave_l2e: [6165, 33, -263], cave_l3: [6115, 51, -263],
  mine_mouth: [5939, 19, -220], blast_mouth: [6295, 15.5, -283], summit: [6135, 125, -229],
};
// --interior: only the volcano cave's routes and walks.
const INTERIOR_ROUTES = [
  ['red_spawn', 'mine_mouth'], ['mine_mouth', 'cave_w'], ['blue_spawn', 'blast_mouth'], ['blast_mouth', 'cave_e'],
  ['cave_w', 'cave_e'], ['cave_w', 'cave_l2w'], ['cave_l2w', 'cave_l3'], ['cave_e', 'cave_l2e'], ['cave_l2e', 'cave_l3'],
  ['cave_l2w', 'cave_l2e'], ['red_spawn', 'cave_l3'], ['blue_spawn', 'cave_l3'], ['summit', 'blue_spawn'],
];
const INTERIOR_WALKS = [['mine_mouth', 'cave_w'], ['cave_w', 'cave_e'], ['cave_w', 'cave_l2w'], ['cave_l2w', 'cave_l3'], ['cave_e', 'cave_l2e'], ['cave_l2e', 'cave_l2w']];
const v3 = (p) => `Vector3.new(${p.join(',')})`;
const report = { studio: studio.name, date: new Date().toISOString(), checks: {} };

try {
  // The arena must sit in ServerStorage for ArenaSystem to register it.
  console.log(await run('Edit', `
    local a = workspace:FindFirstChild("EmberIsle")
    if a then a.Parent = game.ServerStorage.CrosswireArenas end
    return game.ServerStorage.CrosswireArenas:FindFirstChild("EmberIsle") and "arena ready" or "ARENA MISSING"`));

  if (studio.mode !== 'Play') {
    await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {});
    await sleep(10000);
  }
  console.log(await run('Server', `
    local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
    local dev = game.ServerStorage:WaitForChild("CrosswireDev")
    local a = tostring(dev:Invoke("/cwmap emberisle", p.UserId))
    local b = tostring(dev:Invoke("/cwsolo", p.UserId))
    return a .. " | " .. b`));

  let live = '';
  for (let i = 0; i < 50; i++) {
    live = await run('Server', `
      local st = game.ReplicatedStorage.CrosswireState
      local p = game.Players:GetPlayers()[1]
      local h = p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
      return tostring(st:GetAttribute("Phase") == "Active" and h ~= nil and h.Health > 0) .. " " .. tostring(st:GetAttribute("Phase")) .. " " .. tostring(st:GetAttribute("ArenaId"))`);
    if (live.startsWith('true')) break;
    await sleep(3000);
  }
  report.checks.live = live;
  console.log('live:', live);
  if (!live.startsWith('true')) throw new Error('match never went live');

  // Long timer, invulnerable tester, spawn position, team.
  report.checks.spawn = JSON.parse(await run('Server', `
    local p = game.Players:GetPlayers()[1]
    game.ServerStorage.CrosswireDev:Invoke("/cwtime 900", p.UserId)
    if not p.Character:FindFirstChildOfClass("ForceField") then Instance.new("ForceField", p.Character).Visible = false end
    local r = p.Character.HumanoidRootPart.Position
    local bots = workspace:FindFirstChild("CrosswireBots")
    return game:GetService("HttpService"):JSONEncode({ team = p.Team and p.Team.Name, pos = { math.floor(r.X), math.floor(r.Y), math.floor(r.Z) },
      bots = bots and #bots:GetChildren() or 0, arena = workspace:FindFirstChild("EmberIsle") ~= nil })`));
  console.log('spawn:', report.checks.spawn);

  // Bot snapshot 1.
  const botSnap = `
    local t = {}
    for _, b in (workspace:FindFirstChild("CrosswireBots") or Instance.new("Folder")):GetChildren() do
      local r = b:FindFirstChild("HumanoidRootPart") local h = b:FindFirstChildOfClass("Humanoid")
      if r and h then t[b.Name] = { r.Position.X, r.Position.Y, r.Position.Z, h.Health, b:GetAttribute("CrosswireTeam") } end
    end
    local st = game.ReplicatedStorage.CrosswireState
    local attrs = {}
    for k, v in st:GetAttributes() do if typeof(v) == "number" and (k:find("Score") or k:find("Kill")) then attrs[k] = v end end
    return game:GetService("HttpService"):JSONEncode({ bots = t, state = attrs, clock = os.clock() })`;
  const bots0 = JSON.parse(await run('Server', botSnap));

  // --props: walk a real character straight into one of each prop that has invisible Colliders. It passes when
  // the character moved and its body was never inside a Collider box below the box's top: sliding round a thin
  // collider and stepping up onto a low one (a rock, a plinth) are fine, walking through one is not. Also:
  // through a tunnel portal and under both swing bars (it must get through), and standing on a flat spot of the
  // props players can get on top of (it must stay there).
  if (args.includes('--props')) {
    report.checks.props = await job('props', `
      local a = workspace.EmberIsle
      local p = game.Players:GetPlayers()[1]
      local ch = p.Character
      local hum, root = ch:FindFirstChildOfClass("Humanoid"), ch.HumanoidRootPart
      hum.WalkSpeed = 16
      local params = RaycastParams.new()
      params.FilterType = Enum.RaycastFilterType.Exclude
      params.FilterDescendantsInstances = { ch, workspace:FindFirstChild("CrosswireBots") }
      params.IgnoreWater = true
      local flat = Vector3.new(1, 0, 1)
      local function r1(v) return { math.floor(v.X), math.floor(v.Y), math.floor(v.Z) } end
      local function put(cf)
        ch:PivotTo(cf)
        root.AssemblyLinearVelocity = Vector3.zero
        hum:Move(Vector3.zero)
        hum:MoveTo(root.Position) -- drop the last walk's target, or the humanoid heads back to it
      end
      local function walk(from, to, secs)
        put(CFrame.lookAt(from, Vector3.new(to.X, from.Y, to.Z)))
        task.wait(0.4)
        hum:MoveTo(to)
        local track, t = {}, os.clock()
        while os.clock() - t < secs do
          table.insert(track, root.Position)
          if ((root.Position - to) * flat).Magnitude < 2 then break end
          task.wait(0.05)
        end
        hum:MoveTo(root.Position)
        return track
      end
      local function inBox(c, pos)
        local l = c.CFrame:PointToObjectSpace(pos)
        return math.abs(l.X) < c.Size.X / 2 and math.abs(l.Y) < c.Size.Y / 2 and math.abs(l.Z) < c.Size.Z / 2
      end
      -- Was the character's body ever inside a collider, below its top? Checked in the box's own space, over the
      -- box's footprint shrunk by a stud (a character stepping up onto a low box dips into its edge for a moment),
      -- 8 points per track step (so a thin fence can't be skipped). Feet at or above the top (within 0.6) mean it
      -- is standing on the box, and a body wholly under the box is not in it.
      local feetOff = hum.HipHeight + root.Size.Y / 2
      local function entered(cols, track)
        for i = 2, #track do
          for k = 0, 8 do
            local pos = track[i - 1]:Lerp(track[i], k / 8)
            for _, c in cols do
              local l = c.CFrame:PointToObjectSpace(pos)
              if math.abs(l.X) < math.max(0.1, c.Size.X / 2 - 1) and math.abs(l.Z) < math.max(0.1, c.Size.Z / 2 - 1)
                and l.Y - feetOff < c.Size.Y / 2 - 0.6 and l.Y + 2 > -c.Size.Y / 2 + 0.3 then
                return true
              end
            end
          end
        end
        return false
      end
      local out = {}
      local function propTest(name, which)
        local tried = 0
        local fallback
        for _, m in a:GetDescendants() do
          if m.Name == name and m:IsA("Model") and m:FindFirstChild("Collider") then
            tried += 1
            if tried > 6 then break end
            local cols, orig = {}, {}
            for _, d in m:GetChildren() do if d.Name == "Collider" then table.insert(cols, d) orig[d] = d.CanQuery d.CanQuery = true end end
            -- which: the collider to try first, by index, or "see" for the first one shots pass through
            local first = if type(which) == "number" then which else 1
            if which == "see" then
              for i, d in cols do if d:HasTag("ShotThrough") then first = i break end end
            end
            for ci = 1, math.min(#cols, 12) do
            local c = cols[(first - 1 + ci - 1) % #cols + 1]
            local bottom = c.Position.Y - c.Size.Y / 2
            -- straight at the thin side first, then the long side, then the compass
            local lx, lz = (c.CFrame.RightVector * flat).Unit, (c.CFrame.LookVector * flat).Unit
            local thin, long, hThin, hLong = lz, lx, c.Size.Z / 2, c.Size.X / 2
            if c.Size.X < c.Size.Z then thin, long, hThin, hLong = lx, lz, c.Size.X / 2, c.Size.Z / 2 end
            local dirs = { { thin, hThin }, { -thin, hThin }, { long, hLong }, { -long, hLong } }
            for k = 0, 7 do
              local d = Vector3.new(math.cos(math.rad(k * 45 + 22.5)), 0, math.sin(math.rad(k * 45 + 22.5)))
              table.insert(dirs, { d, math.max(hThin, hLong) })
            end
            for _, dd in dirs do
              local dir, reach = dd[1], dd[2] + 6
              local s = c.Position * flat + dir * reach
              local g = workspace:Raycast(Vector3.new(s.X, bottom + 8, s.Z), Vector3.new(0, -16, 0), params)
              if g and (g.Instance.Name ~= "Collider" or (g.Instance.Parent == m and g.Instance ~= c)) then
                local start = g.Position + Vector3.new(0, 3, 0)
                local low = Vector3.new(c.Position.X, math.min(c.Position.Y, g.Position.Y + 1.2), c.Position.Z)
                local h = workspace:Raycast(g.Position + Vector3.new(0, 1.2, 0), (low - g.Position - Vector3.new(0, 1.2, 0)) * 1.2, params)
                local cand = { m = m, cols = cols, orig = orig, start = start, dir = dir, reach = reach, c = c,
                  first = h and h.Instance.Name or "nothing", direct = h ~= nil and h.Instance.Name == "Collider" and h.Instance:IsDescendantOf(m) }
                if cand.direct then
                  if fallback and fallback.m ~= m then for d, q in fallback.orig do d.CanQuery = q end end
                  fallback = cand
                  break
                end
                fallback = fallback or cand
              end
            end
            if fallback and fallback.direct then break end
            end
            if fallback and fallback.direct then break end
            if not (fallback and fallback.m == m) then for d, q in orig do d.CanQuery = q end end
          end
        end
        if fallback == nil then
          table.insert(out, { test = "blocked", prop = name, pass = false, error = "no standing spot beside it" })
          return
        end
        local f = fallback
        local aim = Vector3.new(f.c.Position.X, f.start.Y, f.c.Position.Z)
        local far = aim - f.dir * f.reach
        local track = walk(f.start, far, 4)
        local last = track[#track]
        local went = ((last - f.start) * flat).Magnitude
        local pen = entered(f.cols, track)
        for d, q in f.orig do d.CanQuery = q end
        table.insert(out, { test = "blocked", prop = name, from = r1(f.start), stoppedAt = r1(last), walked = math.floor(went * 10) / 10,
          firstHit = f.first, wentRound = ((last - far) * flat).Magnitude < 3, enteredCollider = pen,
          pass = not pen and went > 1.5, note = if f.direct then nil else "collider is behind " .. f.first })
      end
      for _, n in { "freight_lift", "watchtower", "lava_channel", "sulfur_rock", "harbor_crane", "floodlight_tower", "chain_fence",
        "street_lamp", "palm", "blast_door", "vault_door", "beacon", "planter", "hydrant", "traffic_cone" } do
        propTest(n, 1)
        task.wait()
      end
      propTest("pylon_top", "see") -- starts with the frame on the deck (its see-through box), walked into from the deck
      propTest("tunnel_portal", 1)
      -- through a tunnel portal: from 14 outside the red tunnel's north mouth to 14 inside
      for _, pair in { { Vector3.new(5485, 0, 133), Vector3.new(5485, 0, 105) } } do
        local function ground(v) local g = workspace:Raycast(Vector3.new(v.X, 37, v.Z), Vector3.new(0, -30, 0), params) return g.Position + Vector3.new(0, 3, 0) end -- under the tunnel ceiling (mouth floor 29)
        local s, e = ground(pair[1]), ground(pair[2])
        local track = walk(s, e, 6)
        local last = track[#track]
        table.insert(out, { test = "passes", what = "tunnel_red portal", stoppedAt = r1(last), pass = ((last - e) * flat).Magnitude < 3 })
      end
      -- under each swing bar, across it (the swing direction)
      for _, bar in game:GetService("CollectionService"):GetTagged("SwingBar") do
        if bar:IsDescendantOf(a) then
          local side = bar.CFrame.RightVector:Cross(Vector3.yAxis).Unit
          local function ground(v) local g = workspace:Raycast(v + Vector3.new(0, 30, 0), Vector3.new(0, -60, 0), params) return g.Position + Vector3.new(0, 3, 0) end
          local s, e = ground(bar.Position + side * 8), ground(bar.Position - side * 8)
          local track = walk(s, e, 5)
          local last = track[#track]
          table.insert(out, { test = "passes", what = bar.Parent.Name, barAboveGround = math.floor((bar.Position.Y - (s.Y - 3)) * 10) / 10, stoppedAt = r1(last), pass = ((last - e) * flat).Magnitude < 3 })
        end
      end
      -- stand on the props players can get on top of: the lowest flat spot of the model's colliders
      for _, n in { "pylon_top", "patrol_boat", "sulfur_rock", "planter", "lava_channel" } do
        for _, m in a:GetDescendants() do
          if m.Name == n and m:IsA("Model") and m:FindFirstChild("Collider") then
            local cols, orig = {}, {}
            for _, d in m:GetChildren() do if d.Name == "Collider" then table.insert(cols, d) orig[d] = d.CanQuery d.CanQuery = true end end
            local only = RaycastParams.new()
            only.FilterType = Enum.RaycastFilterType.Include
            only.FilterDescendantsInstances = cols
            local cf, size = m:GetBoundingBox()
            local down = Vector3.new(0, -(size.Y + 8), 0)
            local step = math.clamp(math.min(size.X, size.Z) / 8, 0.4, 1.5)
            local rim = math.min(step, 0.6) -- the spot must be level this far out on all four sides
            local spot
            for dx = -size.X / 2 + step, size.X / 2 - step, step do
              for dz = -size.Z / 2 + step, size.Z / 2 - step, step do
                local top = (cf * CFrame.new(dx, size.Y / 2 + 3, dz)).Position
                local h = workspace:Raycast(top, down, only)
                if h and h.Normal.Y > 0.9 then
                  local level = true
                  for _, o in { Vector3.new(rim, 0, 0), Vector3.new(-rim, 0, 0), Vector3.new(0, 0, rim), Vector3.new(0, 0, -rim) } do
                    local h2 = workspace:Raycast(top + o, down, only)
                    if not h2 or math.abs(h2.Position.Y - h.Position.Y) > 0.4 then level = false end
                  end
                  if level and (spot == nil or h.Position.Y < spot.Y - 0.2) then spot = h.Position end
                end
              end
            end
            for d, q in orig do d.CanQuery = q end
            if spot == nil then
              table.insert(out, { test = "stands", what = n, pass = false, error = "no flat spot on its colliders" })
            else
              put(CFrame.new(spot + Vector3.new(0, feetOff + 0.3, 0)))
              task.wait(2.5)
              local drift = ((root.Position - spot) * flat).Magnitude
              table.insert(out, { test = "stands", what = n, surfaceY = math.floor(spot.Y * 10) / 10, rootY = math.floor(root.Position.Y * 10) / 10,
                feetAbove = math.floor((root.Position.Y - feetOff - spot.Y) * 10) / 10, drift = math.floor(drift * 10) / 10,
                pass = math.abs(root.Position.Y - feetOff - spot.Y) < 0.7 and drift < 3 })
            end
            break
          end
        end
      end
      return out`, 400);
    for (const t of report.checks.props) console.log(`${t.test} ${t.prop ?? t.what}: ${t.pass ? 'PASS' : 'FAIL'} ${JSON.stringify(t)}`);
  }

  // Static checks.
  if (!args.includes("--walks-only") && !args.includes("--props")) report.checks.static = await job('static', `
    local a = workspace.EmberIsle
    local invisible, querySkins, parts, lights, meshes = {}, {}, 0, 0, 0
    for _, d in a:GetDescendants() do
      if d:IsA("BasePart") then
        parts += 1
        if d:IsA("MeshPart") then meshes += 1 end
        -- prop Colliders and SwingBars are invisible by design (EmberIsleBuilder COLLIDERS / swingGantry)
        if d.Transparency >= 0.9 and (d.CanCollide or d.CanQuery) and not d:IsA("SpawnLocation") and d.Name ~= "SpectatorView" and d.Name ~= "Collider" and d.Name ~= "SwingBar" then
          table.insert(invisible, d:GetFullName():gsub("^Workspace%.EmberIsle%.", "") .. (d.CanCollide and " [collide]" or " [query]"))
        end
        if d:GetAttribute("Skin") ~= nil or d.Name:find("Skin") then
          if d.CanQuery or d.CanCollide then table.insert(querySkins, d:GetFullName()) end
        end
      elseif d:IsA("Light") then lights += 1 end
    end
    -- shot blocking: 72 rays from the middle of each ground floor
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ex = { workspace:FindFirstChild("CrosswireBots") }
    for _, pl in game.Players:GetPlayers() do if pl.Character then table.insert(ex, pl.Character) end end
    params.FilterDescendantsInstances = ex
    params.IgnoreWater = true
    local shots = {}
    local origins = { RedBase = ${v3(P.red_floor)}, BlueBase = ${v3(P.blue_floor)}, RelayStation = ${v3(P.relay_floor)},
      Warehouse = ${v3(P.wh_floor)}, Resort = ${v3(P.resort_lobby)}, HouseA = ${v3(P.houseA_floor)} }
    for name, o in origins do
      local b = a.Buildings[name]
      local own, other, escape, seeThrough = 0, 0, 0, 0
      for i = 0, 71 do
        local ang = math.rad(i * 5)
        local r = workspace:Raycast(o + Vector3.new(0, 1.5, 0), Vector3.new(math.cos(ang), 0, math.sin(ang)) * 90, params)
        if r == nil then escape += 1
        elseif r.Instance:IsDescendantOf(b) then own += 1 if r.Instance.Transparency >= 0.9 then seeThrough += 1 end
        else other += 1 end
      end
      shots[name] = { wall = own, other = other, escape = escape, invisibleHits = seeThrough }
    end
    return { parts = parts, meshParts = meshes, lights = lights, invisible = invisible, queryableSkins = querySkins, shots = shots }`);
  console.log('static:', JSON.stringify(report.checks.static));

  // Pathfinding routes.
  const routes = args.includes('--interior') ? INTERIOR_ROUTES : [
    ['red_spawn', 'red_floor'], ['red_spawn', 'red_upper'], ['red_spawn', 'red_roof'],
    ['blue_spawn', 'blue_floor'], ['blue_spawn', 'blue_upper'], ['blue_spawn', 'blue_roof'],
    ['red_spawn', 'relay_roof'], ['blue_spawn', 'relay_roof'], ['red_spawn', 'relay_upper'],
    ['red_spawn', 'wh_floor'], ['red_spawn', 'wh_mezz'], ['blue_spawn', 'wh_mezz'],
    ['blue_spawn', 'resort_lobby'], ['blue_spawn', 'resort_upper'], ['blue_spawn', 'resort_roof'], ['red_spawn', 'resort_upper'],
    ['blue_spawn', 'houseA_floor'], ['blue_spawn', 'houseA_upper'], ['blue_spawn', 'houseA_roof'],
    ['blue_spawn', 'houseB_upper'], ['blue_spawn', 'houseB_roof'], ['blue_spawn', 'houseC_upper'], ['blue_spawn', 'houseC_roof'], ['blue_spawn', 'houseD_floor'], ['blue_spawn', 'houseD_upper'], ['blue_spawn', 'houseD_roof'],
    ['red_spawn', 'blue_spawn'],
  ];
  const pts = Object.entries(P).map(([k, p]) => `${k} = ${v3(p)}`).join(', ');
  if (!args.includes("--walks-only") && !args.includes("--props")) report.checks.paths = await job('paths', `
    local PFS = game:GetService("PathfindingService")
    local pts = { ${pts} }
    for _, s in workspace.EmberIsle.Spawns:GetChildren() do
      local k = if s.TeamColor == BrickColor.new("Deep orange") then "red_spawn" else "blue_spawn"
      if not pts[k] then pts[k] = s.Position + Vector3.new(0, 3, 0) end
    end
    local out = {}
    for _, r in { ${routes.map(([a, b]) => `{"${a}","${b}"}`).join(',')} } do
      local path = PFS:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, AgentCanClimb = true, WaypointSpacing = 4 })
      local ok = pcall(function() path:ComputeAsync(pts[r[1]], pts[r[2]]) end)
      local len, climbs, jumps = 0, 0, 0
      local wps = ok and path.Status == Enum.PathStatus.Success and path:GetWaypoints() or {}
      for i = 2, #wps do len += (wps[i].Position - wps[i-1].Position).Magnitude
        if wps[i].Action == Enum.PathWaypointAction.Jump then jumps += 1 end
        if wps[i].Label == "Climb" or wps[i].Action == Enum.PathWaypointAction.Custom then climbs += 1 end end
      local last = wps[#wps]
      table.insert(out, { from = r[1], to = r[2], status = ok and path.Status.Name or "error", length = math.floor(len),
        seconds = math.floor(len / 16 * 10) / 10, endGap = last and math.floor((last.Position - pts[r[2]]).Magnitude) or -1, jumps = jumps, climbs = climbs })
      task.wait()
    end
    return out`, 300);
  for (const r of report.checks.paths ?? []) console.log(`path ${r.from} -> ${r.to}: ${r.status} ${r.length} studs (${r.seconds}s walk) gap ${r.endGap}`);

  // A real character walks the stairs, the house ladder + roof hatch, the mezzanine and the relay stairs.
  if (!args.includes('--skip-walk') && !args.includes('--props')) {
    const walks = opt('--walks') ? opt('--walks').split(',').map((w) => w.split(':')) : args.includes('--interior') ? INTERIOR_WALKS : [['red_spawn', 'red_roof'], ['blue_spawn', 'blue_roof'], ['red_spawn', 'wh_mezz'], ['resort_lobby', 'resort_upper'], ['resort_upper', 'resort_roof'], ['houseA_floor', 'houseA_upper'], ['houseA_upper', 'houseA_roof'], ['houseB_floor', 'houseB_upper'], ['houseB_upper', 'houseB_roof'], ['houseC_floor', 'houseC_upper'], ['houseC_upper', 'houseC_roof'], ['houseD_floor', 'houseD_upper'], ['houseD_upper', 'houseD_roof'], ['relay_upper', 'relay_roof']];
    report.checks.walks = await job('walks', `
      local PFS = game:GetService("PathfindingService")
      local pts = { ${pts} }
      for _, s in workspace.EmberIsle.Spawns:GetChildren() do
        local k = if s.TeamColor == BrickColor.new("Deep orange") then "red_spawn" else "blue_spawn"
        if not pts[k] then pts[k] = s.Position + Vector3.new(0, 3, 0) end
      end
      local p = game.Players:GetPlayers()[1]
      local out = {}
      for _, w in { ${walks.map(([a, b]) => `{"${a}","${b}"}`).join(',')} } do
        local ch = p.Character
        local hum, root = ch:FindFirstChildOfClass("Humanoid"), ch.HumanoidRootPart
        hum.Health = hum.MaxHealth
        hum.WalkSpeed = 24
        ch:PivotTo(CFrame.new(pts[w[1]] + Vector3.new(0, 2, 0)))
        task.wait(0.5)
        local path = PFS:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true, AgentCanClimb = true, WaypointSpacing = 4 })
        path:ComputeAsync(root.Position, pts[w[2]])
        local t0, stuck, stuckAt, maxOut = os.clock(), 0, {}, 0
        if path.Status == Enum.PathStatus.Success then for _, wp in path:GetWaypoints() do local d = Vector3.new(wp.Position.X - pts[w[1]].X, 0, wp.Position.Z - pts[w[1]].Z).Magnitude if d > maxOut then maxOut = d end end end
        if path.Status == Enum.PathStatus.Success then
          for _, wp in path:GetWaypoints() do
            if wp.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
            hum:MoveTo(wp.Position)
            local done = false
            local c = hum.MoveToFinished:Connect(function() done = true end)
            local t = os.clock()
            while not done and os.clock() - t < 4 do task.wait(0.1) end
            c:Disconnect()
            if not done then stuck += 1 hum.Jump = true if #stuckAt < 6 then table.insert(stuckAt, { math.floor(root.Position.X), math.floor(root.Position.Y), math.floor(root.Position.Z), math.floor(wp.Position.X), math.floor(wp.Position.Y), math.floor(wp.Position.Z) }) end end
            if os.clock() - t0 > 90 then break end
          end
        else
          -- No path (navmesh climbing is unreliable): climb by hand. Walk into the nearest truss, hold the
          -- climb to its top, then walk toward the target.
          local best, bd = nil, 40
          for _, d in workspace.EmberIsle:GetDescendants() do
            if d:IsA("TrussPart") and (d.Position - root.Position).Magnitude < bd then best, bd = d, (d.Position - root.Position).Magnitude end
          end
          if best then
            local top = best.Position.Y + best.Size.Y / 2
            local foot = Vector3.new(best.Position.X, root.Position.Y, best.Position.Z)
            local away = Vector3.new(pts[w[2]].X - foot.X, 0, pts[w[2]].Z - foot.Z)
            local side = if away.Magnitude > 0.1 then -away.Unit else Vector3.xAxis
            hum:MoveTo(foot + side * 2.5) hum.MoveToFinished:Wait()
            local t = os.clock()
            while os.clock() - t < 12 and root.Position.Y < top + 1 do hum:Move(-side) task.wait(0.1) end
            local t2 = os.clock()
            while os.clock() - t2 < 4 do hum:MoveTo(pts[w[2]]) task.wait(0.2) end
            hum:Move(Vector3.zero)
            table.insert(stuckAt, { "manual climb", math.floor(top) })
          end
        end
        task.wait(0.5)
        local gap = (root.Position - pts[w[2]]).Magnitude
        table.insert(out, { from = w[1], to = w[2], status = path.Status.Name, seconds = math.floor((os.clock() - t0) * 10) / 10,
          gap = math.floor(gap), y = math.floor(root.Position.Y), targetY = math.floor(pts[w[2]].Y), stuckWaypoints = stuck, stuckAt = stuckAt, maxOut = math.floor(maxOut), reached = gap < 8 })
      end
      p.Character.Humanoid.WalkSpeed = 16
      return out`, 420);
    for (const w of report.checks.walks) console.log(`walk ${w.from} -> ${w.to}: ${w.reached ? 'REACHED' : 'MISSED'} gap ${w.gap} y ${w.y}/${w.targetY} in ${w.seconds}s (stuck ${w.stuckWaypoints})`);
  }

  // Bots after the run.
  const bots1 = JSON.parse(await run('Server', botSnap));
  let moved = 0, total = 0;
  const still = [];
  for (const [n, b] of Object.entries(bots1.bots)) {
    total++;
    const a = bots0.bots[n];
    if (!a) { moved++; continue; } // respawned
    const d = Math.hypot(b[0] - a[0], b[2] - a[2]);
    if (d > 10) moved++; else still.push(`${n} ${d.toFixed(1)}`);
  }
  report.checks.bots = { total, moved, still, seconds: Math.round(bots1.clock - bots0.clock), stateBefore: bots0.state, stateAfter: bots1.state };
  console.log('bots:', JSON.stringify(report.checks.bots));
} catch (e) {
  report.error = String(e.message || e);
  console.error('ERROR', report.error);
} finally {
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, JSON.stringify(report, null, 2));
  if (!args.includes('--keep')) {
    await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }, 120000).catch(() => {});
  }
  console.log(`report: ${OUT}`);
  process.exit(report.error ? 1 : 0);
}
