-- core/recorder.lua
-- Responsabilidade: gravação e playback de movimento (lógica pura, sem UI)
-- Depende de: RunService, Players, RecConfig

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local RECORD_RATE = 1/60
local PLAYBACK_SPEED = 0.62
local WALK_TIMEOUT = 15
local HOLD_DURATION = 1.2

_G.Recorder = {
    _recording = false,
    _playing = false,
    _currentFrames = nil,
    _playConn = nil,
    _recConn = nil,
    _anchor = nil,
    _weld = nil,
}

local function getChar()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return char, hrp, hum
end

local function clearAnchor()
    local R = _G.Recorder
    if R._weld then pcall(function() R._weld:Destroy() end); R._weld = nil end
    if R._anchor then pcall(function() R._anchor:Destroy() end); R._anchor = nil end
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
    local maxWS = 16
    local minWS = 16
    local lastTime = os.clock()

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
                local ws = hu.WalkSpeed
                if ws > maxWS then maxWS = ws end
                if ws < minWS and ws > 10 then minWS = ws end
                table.insert(frames, {
                    c = { h.CFrame:GetComponents() },
                    s = hu:GetState().Value,
                    w = ws,
                })
            end
        end
    end)

    R._pendingName = name or ("Rec_" .. os.date("%H%M%S"))
    R._pendingFrames = frames
    R._pendingMaxWS = function() return maxWS end
    R._pendingMinWS = function() return minWS end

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

    local maxWS = R._pendingMaxWS and R._pendingMaxWS() or 16
    local minWS = R._pendingMinWS and R._pendingMinWS() or 16
    local fixedSpeed = maxWS
    if maxWS - minWS > 30 then
        local freq = {}
        for _, f in ipairs(frames) do
            local ws = math.floor(f.w / 5) * 5
            freq[ws] = (freq[ws] or 0) + 1
        end
        local mode = minWS
        local maxFreq = 0
        for ws, count in pairs(freq) do
            if count > maxFreq then maxFreq = count; mode = ws end
        end
        fixedSpeed = mode + 5
    end
    for i = 1, #frames do frames[i].w = fixedSpeed end

    local id = R._pendingName
    local cfg = _G.RecConfig.Load()
    cfg.recordings[id] = {
        frames = frames,
        fixedSpeed = fixedSpeed,
        duration = #frames * RECORD_RATE,
    }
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
    R._currentFrames = data.frames

    local anchor = Instance.new("Part")
    anchor.Size = Vector3.new(1, 1, 1)
    anchor.Transparency = 1
    anchor.CanCollide = false
    anchor.Anchored = true
    anchor.CFrame = hrp.CFrame
    anchor.Parent = workspace
    R._anchor = anchor

    local weld = Instance.new("WeldConstraint")
    weld.Part0 = hrp
    weld.Part1 = anchor
    weld.Parent = hrp
    R._weld = weld

    hrp.Anchored = false

    local frames = data.frames
    local startT = os.clock()
    local duration = (#frames - 1) * RECORD_RATE
    local lastPos = anchor.Position

    R._playConn = RunService.Heartbeat:Connect(function(dt)
        if not R._playing then
            if R._playConn then R._playConn:Disconnect(); R._playConn = nil end
            return
        end

        local elapsed = (os.clock() - startT) * PLAYBACK_SPEED
        if elapsed >= duration then
            _G.Recorder.StopPlayback()
            return
        end

        local realIdx = (elapsed / RECORD_RATE) + 1
        local idx = math.clamp(math.floor(realIdx), 1, #frames - 1)
        local nextIdx = idx + 1
        local alpha = realIdx - idx

        local f = frames[idx]
        local n = frames[nextIdx] or f
        if f and n and R._anchor then
            local cf1 = CFrame.new(unpack(f.c or f))
            local cf2 = CFrame.new(unpack(n.c or n))
            R._anchor.CFrame = cf1:Lerp(cf2, alpha)

            local currentPos = R._anchor.Position
            local vel = (currentPos - lastPos) / dt
            local _, h2, hu2 = getChar()
            if h2 then
                h2.AssemblyLinearVelocity = vel
            end

            if f.s and hu2 then
                pcall(function()
                    if hu2:GetState().Value ~= f.s then
                        hu2:ChangeState(f.s)
                    end
                end)
            end

            lastPos = currentPos
        end
    end)

    return true
end

function _G.Recorder.StopPlayback()
    local R = _G.Recorder
    if not R._playing then return end
    R._playing = false
    if R._playConn then pcall(function() R._playConn:Disconnect() end); R._playConn = nil end
    clearAnchor()
    local _, hrp = getChar()
    if hrp then
        pcall(function()
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        end)
    end
    R._currentFrames = nil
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
        list[#list + 1] = { id = id, duration = data.duration, fixedSpeed = data.fixedSpeed }
    end
    table.sort(list, function(a, b) return a.id:lower() < b.id:lower() end)
    return list
end
