#!/usr/bin/env node
// Records a cinematic gameplay clip in Studio: solo match with bots fighting, a scripted camera that
// orbits the action, flies low past the NIGHTSHIFT bike and follows a bot firefight.
//   node tools/studio/cinematic.mjs [seconds]   -> prints the video file path
import { StudioMcp } from './mcp.mjs';

const seconds = Number(process.argv[2] || 24);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, timeoutMs = 90000) => {
  for (let a = 1; ; a++) {
    try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, timeoutMs); }
    catch (e) { if (a >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(3000); }
  }
};
try {
  for (let i = 0; i < 40; i++) {
    studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
    if (studio && (studio.mode === 'Edit' || studio.mode === 'Play')) break;
    await sleep(5000);
  }
  if (!studio) throw new Error('Studio not connected');
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  console.log(await run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() if game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") ~= "Active" then return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke("/cwsolo", p.UserId)) end return "live"`));
  for (let i = 0; i < 40; i++) {
    if ((await run('Server', `return tostring(game.ReplicatedStorage.CrosswireState:GetAttribute("Phase") == "Active")`)) === 'true') break;
    await sleep(3000);
  }
  await run('Server', `local p = game.Players:GetPlayers()[1] game.ServerStorage.CrosswireDev:Invoke("/cwtime 600", p.UserId) if p.Character then Instance.new("ForceField", p.Character).Visible = false end return "ok"`);
  await sleep(6000); // let bots engage

  // Client: hide HUD, drive the camera along three shots for `seconds`.
  await run('Client', `
    local plr = game.Players.LocalPlayer
    for _, g in plr.PlayerGui:GetChildren() do if g:IsA("ScreenGui") then g.Enabled = false end end
    local cam = workspace.CurrentCamera
    cam.CameraType = Enum.CameraType.Scriptable
    local RS = game:GetService("RunService")
    local total = ${seconds}
    local t0 = os.clock()
    local function bots()
      local list = {}
      for _, b in workspace.CrosswireBots:GetChildren() do
        local r = b:FindFirstChild("HumanoidRootPart") local h = b:FindFirstChildOfClass("Humanoid")
        if r and h and h.Health > 0 then table.insert(list, r) end
      end
      return list
    end
    local function centre()
      local list, sum = bots(), Vector3.zero
      for _, r in list do sum += r.Position end
      return if #list > 0 then sum / #list else Vector3.zero
    end
    local bike
    for _, b in workspace.BlacklineVehicles:GetChildren() do bike = b break end
    local smooth = centre()
    _G.__cine = RS.RenderStepped:Connect(function()
      local t = os.clock() - t0
      if t > total then
        _G.__cine:Disconnect()
        cam.CameraType = Enum.CameraType.Custom
        for _, g in plr.PlayerGui:GetChildren() do if g:IsA("ScreenGui") then g.Enabled = true end end
        return
      end
      local shot = t / total
      smooth = smooth:Lerp(centre(), 0.03)
      cam.FieldOfView = 55
      if shot < 0.36 then
        -- Wide establishing orbit high over the fight.
        local a = t * 0.18
        cam.CFrame = CFrame.lookAt(smooth + Vector3.new(math.cos(a) * 75, 38 - t * 0.6, math.sin(a) * 75), smooth)
      elseif shot < 0.62 and bike then
        -- Low dolly past the NIGHTSHIFT bike.
        local k = (shot - 0.36) / 0.26
        local p = bike:GetPivot()
        local from = p * CFrame.new(-9 + k * 18, 2.2, -7 + k * 2)
        cam.FieldOfView = 45
        cam.CFrame = CFrame.lookAt(from.Position, p.Position + Vector3.new(0, 1.6, 0))
      else
        -- Over-the-shoulder chase on the nearest fighting bot.
        local list = bots()
        local target = list[1]
        if target then
          local look = target.CFrame.LookVector
          local eye = target.Position - look * 9 + Vector3.new(0, 4.5, 0) + target.CFrame.RightVector * 3
          cam.FieldOfView = 62
          cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(eye, target.Position + look * 30), 0.12)
        end
      end
    end)
    return "rolling"`);
  await mcp.call('video_capture', { studio_id: studio.id, datamodel_type: 'Client', is_start: true }, 60000);
  await sleep(seconds * 1000 + 500);
  const out = await mcp.call('video_capture', { studio_id: studio.id, datamodel_type: 'Client', is_start: false }, 180000);
  console.log(out);
} catch (e) {
  console.log('ERROR', e.message);
} finally {
  mcp.close();
}
