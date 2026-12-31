-- core/recorder.lua
-- Responsabilidade: gravação e playback de movimento (lógica pura, sem UI)
-- Depende de: RunService, Players, RecConfig
-- Abordagem: MoveTo + Jump + WalkSpeed como base; velocity só como correção

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local RECORD_RATE = 1/60
local PLAYBACK_SPEED = 0.62
local DRIFT_THRESHOLD = 2.5
local DRIFT_EMERGENCY = 6.0

_G.Recorder = {
    _recording = false,
    _playing = false,
    _recConn = nil,
    _playConn = nil,
}

local function getChar()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return char, hrp, hum
end

function _G.Recorder.IsRecording()
    return _G.Recorder._recording
end

function _G.Recorder.IsPlaying()
    return _G.Recorder._playing
end

function _G.Recorder.StartRecording(name)
    local R = _G.Recorder
    if R._recording or R._playing then return false end
    local char, hrp, hum = getChar()
    if not hrp or not hum then return false end

    R._recording = true
    local frames = {}
    local lastTime = os.clock()
    local wasGrounded = hum.FloorMaterial ~= Enum.Material.Air

    R._recConn = RunService.Heartbeat:Connect(function()
        if not R._recording then
            if R._recConn then R._recConn:Disconnect(); R._recConn = nil end
            return
        end
        local now = os.clock()
        if now - lastTime >= RECORD_RATE then
            lastTime = now
            local c, h, hu = getChar()
            if h and hu then
                local grounded = hu.FloorMaterial ~= Enum.Material.Air
                local jumpInitiated = wasGrounded and not grounded
                wasGrounded = grounded
                table.insert(frames, {
                    pos = { h.Position.X, h.Position.Y, h.Position.Z },
                    speed = hu.WalkSpeed,
                    grounded = grounded,
                    jump = jumpInitiated,
                })
            end
        end
    end)

    R._pendingName = name or ("Rec_" .. os.date("%H%M%S"))
    R._pendingFrames = frames
    return true
end

function _G.Recorder.StopRecording()
    local R = _G.Recorder
    if not R._recording then return nil end
    R._recording = false
    if R._recConn then pcall(function() R._recConn:Disconnect() end); R._recConn = nil end

    local frames = R._pendingFrames or {}
    if #frames == 0 then
        R._pendingFrames = nil
        return nil
    end

    local id = R._pendingName
    local cfg = _G.RecConfig.Load()
    cfg.recordings[id] = { frames = frames, duration = #frames * RECORD_RATE }
    _G.RecConfig.Save(cfg)

    R._pendingFrames = nil
    R._pendingName = nil
    return id
end

function _G.Recorder.Play(id)
    local R = _G.Recorder
    if R._playing or R._recording then return false end
    local cfg = _G.RecConfig.Load()
    local data = cfg.recordings[id]
    if not data or not data.frames or #data.frames == 0 then return false end
    local char, hrp, hum = getChar()
    if not hrp or not hum then return false end

    R._playing = true
    local frames = data.frames
    local startT = os.clock()
    local duration = (#frames - 1) * RECORD_RATE
    local jumpFired = {}

    hum.AutoRotate = true

    R._playConn = RunService.Heartbeat:Connect(function(dt)
        if not R._playing then
            if R._playConn then R._playConn:Disconnect(); R._playConn = nil end
            return
        end

        local c, h, hu = getChar()
        if not h or not hu then
            _G.Recorder.StopPlayback()
            return
        end

        local elapsed = (os.clock() - startT) * PLAYBACK_SPEED
        if elapsed >= duration then
            _G.Recorder.StopPlayback()
            return
        end

        local realIdx = (elapsed / RECORD_RATE) + 1
        local idx = math.clamp(math.floor(realIdx), 1, #frames)
        local nextIdx = math.min(idx + 1, #frames)
        local alpha = realIdx - idx

        local f = frames[idx]
        local n = frames[nextIdx] or f

        local p1 = Vector3.new(f.pos[1], f.pos[2], f.pos[3])
        local p2 = Vector3.new(n.pos[1], n.pos[2], n.pos[3])
        local targetPos = p1:Lerp(p2, alpha)

        hu.WalkSpeed = f.speed or 16

        local grounded = hu.FloorMaterial ~= Enum.Material.Air
        if n.jump and not jumpFired[nextIdx] and grounded then
            hu.Jump = true
            jumpFired[nextIdx] = true
        end

        local drift = (h.Position - targetPos).Magnitude

        if drift > DRIFT_EMERGENCY then
            h.CFrame = CFrame.new(targetPos) * (h.CFrame - h.CFrame.Position)
            h.AssemblyLinearVelocity = Vector3.zero
        elseif grounded then
            hu:MoveTo(targetPos)
            if drift > DRIFT_THRESHOLD then
                local dir = (targetPos - h.Position).Unit
                local needed = dir * (drift / dt) * 0.5
                h.AssemblyLinearVelocity = Vector3.new(needed.X, h.AssemblyLinearVelocity.Y, needed.Z)
            end
        else
            local vel = (targetPos - h.Position) / dt
            h.AssemblyLinearVelocity = Vector3.new(vel.X, h.AssemblyLinearVelocity.Y, vel.Z)
        end
    end)

    return true
end

function _G.Recorder.StopPlayback()
    local R = _G.Recorder
    if not R._playing then return end
    R._playing = false
    if R._playConn then pcall(function() R._playConn:Disconnect() end); R._playConn = nil end
    local _, hrp, hum = getChar()
    if hrp then
        pcall(function()
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        end)
    end
    if hum then
        pcall(function()
            if hrp then hum:MoveTo(hrp.Position) end
            hum.AutoRotate = true
        end)
    end
end

function _G.Recorder.Delete(id)
    local cfg = _G.RecConfig.Load()
    if cfg.recordings[id] then
        cfg.recordings[id] = nil
        _G.RecConfig.Save(cfg)
        return true
    end
    return false
end

function _G.Recorder.List()
    local cfg = _G.RecConfig.Load()
    local list = {}
    for id, data in pairs(cfg.recordings) do
        list[#list + 1] = { id = id, duration = data.duration }
    end
    table.sort(list, function(a, b) return a.id:lower() < b.id:lower() end)
    return list
end
