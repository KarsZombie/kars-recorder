-- core/recorder.lua
-- Responsabilidade: gravação e playback de movimento (lógica pura, sem UI)
-- Depende de: RunService, Players, UserInputService, RecConfig
-- Abordagem: cooperar com o jogo. MoveTo + Jump + WalkSpeed.
-- Pulo: detectado por JumpRequest + StateChanged + hu.Jump + grounded->airborne
-- Sincronia: animações interpoladas entre f e n com alpha; pulo força n.anims

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer

local RECORD_RATE = 1/60
local PLAYBACK_SPEED = 0.9
local DRIFT_SOFT = 5.0
local SMOOTH_FACTOR = 0.3
local ANIM_FADE = 0.2
local ANIM_TIME_DRIFT = 0.3

_G.Recorder = {
    _recording = false,
    _playing = false,
    _recConn = nil,
    _playConn = nil,
    _animCache = {},
    _activeTracks = {},
    _jumpRequested = false,
    _stateJumped = false,
    _jumpHooks = {},
}

local function getChar()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return char, hrp, hum
end

local function getAnims(hum)
    local animator = hum:FindFirstChildOfClass("Animator")
    if not animator then return {} end
    local anims = {}
    local ok, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
    if not ok or not tracks then return anims end
    for _, track in ipairs(tracks) do
        local ok2, id = pcall(function() return track.Animation and track.Animation.AnimationId end)
        if ok2 and id and id ~= "" then
            local ok3, tp = pcall(function() return track.TimePosition end)
            local ok4, sp = pcall(function() return track.Speed end)
            local ok5, w = pcall(function() return track.WeightCurrent end)
            local ok6, pr = pcall(function() return track.Priority end)
            anims[#anims + 1] = {
                id = id,
                name = track.Name or "",
                time = ok3 and tp or 0,
                speed = ok4 and sp or 1,
                weight = ok5 and w or 1,
                priority = ok6 and tostring(pr):gsub("Enum.AnimationPriority.", "") or "Action",
            }
        end
    end
    return anims
end

local function setupJumpHooks(hum)
    local R = _G.Recorder
    R._jumpHooks = {}

    local conn1 = UserInputService.JumpRequest:Connect(function()
        R._jumpRequested = true
    end)
    R._jumpHooks[#R._jumpHooks + 1] = conn1

    local conn2 = hum.StateChanged:Connect(function(oldState, newState)
        if newState == Enum.HumanoidStateType.Jumping then
            R._stateJumped = true
        end
    end)
    R._jumpHooks[#R._jumpHooks + 1] = conn2
end

local function clearJumpHooks()
    local R = _G.Recorder
    for _, conn in ipairs(R._jumpHooks) do
        pcall(function() conn:Disconnect() end)
    end
    R._jumpHooks = {}
    R._jumpRequested = false
    R._stateJumped = false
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
    R._jumpRequested = false
    R._stateJumped = false
    setupJumpHooks(hum)

    local frames = {}
    local lastTime = os.clock()
    local wasGrounded = hum.FloorMaterial ~= Enum.Material.Air
    local wasJumpKey = hum.Jump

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
                local jumpKey = hu.Jump
                local jumpKeyPressed = (not wasJumpKey) and jumpKey
                local jumpAirborne = wasGrounded and (not grounded)
                wasGrounded = grounded
                wasJumpKey = jumpKey

                local jump = R._jumpRequested or R._stateJumped or jumpKeyPressed or jumpAirborne
                R._jumpRequested = false
                R._stateJumped = false

                local stateOk, stateVal = pcall(function() return hu:GetState().Value end)
                local vel = h.AssemblyLinearVelocity
                table.insert(frames, {
                    pos = { h.Position.X, h.Position.Y, h.Position.Z },
                    speed = hu.WalkSpeed,
                    jumpPower = hu.JumpPower,
                    hipHeight = hu.HipHeight,
                    state = stateOk and stateVal or nil,
                    grounded = grounded,
                    jump = jump,
                    velocityY = vel.Y,
                    anims = getAnims(hu),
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
    clearJumpHooks()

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

local function preloadAnims(frames)
    local R = _G.Recorder
    for _, frame in ipairs(frames) do
        for _, a in ipairs(frame.anims or {}) do
            if not R._animCache[a.id] then
                local obj = Instance.new("Animation")
                obj.AnimationId = a.id
                R._animCache[a.id] = { anim = obj, priority = a.priority or "Action" }
            end
        end
    end
end

local function syncAnims(hum, f, n, alpha, forceNext)
    local R = _G.Recorder
    local animator = hum:FindFirstChildOfClass("Animator")
    if not animator then return end

    local animsF = {}
    for _, a in ipairs(f.anims or {}) do animsF[a.id] = a end
    local animsN = {}
    for _, a in ipairs(n.anims or {}) do animsN[a.id] = a end

    local all = {}
    for id, a in pairs(animsF) do all[id] = { a = a } end
    for id, a in pairs(animsN) do
        if all[id] then
            all[id].b = a
        else
            all[id] = { b = a }
        end
    end

    for id, track in pairs(R._activeTracks) do
        if not all[id] then
            pcall(function() track:Stop(ANIM_FADE) end)
            R._activeTracks[id] = nil
        end
    end

    local w = forceNext and 1 or alpha
    for id, entry in pairs(all) do
        local a = entry.a
        local b = entry.b
        local refAnim = a or b
        local track = R._activeTracks[id]

        local expectedTime
        if a and b then
            expectedTime = a.time + (b.time - a.time) * w
        elseif a then
            expectedTime = a.time
        else
            expectedTime = b.time
        end

        if not track then
            local cacheEntry = R._animCache[id]
            if cacheEntry and cacheEntry.anim then
                local ok, t = pcall(function() return animator:LoadAnimation(cacheEntry.anim) end)
                if ok and t then
                    track = t
                    R._activeTracks[id] = track
                    pcall(function()
                        local okP, pr = pcall(function() return Enum.AnimationPriority[cacheEntry.priority or "Action"] end)
                        if okP and pr then
                            track.Priority = pr
                        end
                        track:Play(ANIM_FADE)
                        track.TimePosition = expectedTime
                        track:AdjustSpeed(refAnim.speed or 1)
                    end)
                end
            end
        else
            pcall(function()
                local currentTime = track.TimePosition
                if math.abs(currentTime - expectedTime) > ANIM_TIME_DRIFT then
                    track.TimePosition = expectedTime
                end
                if refAnim.speed and refAnim.speed > 0 then
                    track:AdjustSpeed(refAnim.speed)
                end
            end)
        end
    end
end

local function stopAllAnims()
    local R = _G.Recorder
    for id, track in pairs(R._activeTracks) do
        pcall(function() track:Stop(0.1) end)
    end
    R._activeTracks = {}
end

function _G.Recorder.Play(id)
    local R = _G.Recorder
    if R._playing or R._recording then
        print("[Recorder] Play: bloqueado")
        return false
    end
    local cfg = _G.RecConfig.Load()
    local data = cfg.recordings[id]
    if not data or not data.frames or #data.frames == 0 then
        print("[Recorder] Play: dados nao encontrados")
        return false
    end
    local char, hrp, hum = getChar()
    if not hrp or not hum then
        print("[Recorder] Play: sem personagem")
        return false
    end

    print("[Recorder] Play INICIANDO id=", id, "frames=", #data.frames)
    R._playing = true
    local frames = data.frames
    local startT = os.clock()
    local duration = (#frames - 1) * RECORD_RATE
    local jumpFired = {}
    local frameCount = 0
    local smoothedTarget = nil

    hum.AutoRotate = true
    preloadAnims(frames)

    R._playConn = RunService.Heartbeat:Connect(function(dt)
        if not R._playing then
            if R._playConn then R._playConn:Disconnect(); R._playConn = nil end
            return
        end

        frameCount = frameCount + 1

        local c, h, hu = getChar()
        if not h or not hu then
            _G.Recorder.StopPlayback()
            return
        end

        local elapsed = (os.clock() - startT) * PLAYBACK_SPEED
        if elapsed >= duration then
            print("[Recorder] Playback terminou. frames:", frameCount)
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

        if f.speed then hu.WalkSpeed = f.speed end
        if f.jumpPower then hu.JumpPower = f.jumpPower end
        if f.hipHeight then hu.HipHeight = f.hipHeight end

        local grounded = hu.FloorMaterial ~= Enum.Material.Air

        local jumpNow = false
        if (f.jump or n.jump) and not jumpFired[nextIdx] then
            local jumpVelY = f.velocityY or n.velocityY or 0
            if grounded then
                hu.Jump = true
                pcall(function() hu:ChangeState(Enum.HumanoidStateType.Jumping) end)
                if jumpVelY > 0 then
                    h.AssemblyLinearVelocity = Vector3.new(
                        h.AssemblyLinearVelocity.X,
                        jumpVelY,
                        h.AssemblyLinearVelocity.Z
                    )
                end
                jumpFired[nextIdx] = true
                jumpNow = true
            elseif jumpVelY > 0 then
                h.AssemblyLinearVelocity = Vector3.new(
                    h.AssemblyLinearVelocity.X,
                    jumpVelY,
                    h.AssemblyLinearVelocity.Z
                )
                jumpFired[nextIdx] = true
                jumpNow = true
            end
        end

        local drift = (h.Position - targetPos).Magnitude

        if frameCount == 1 or frameCount % 60 == 0 then
            print(string.format("[Recorder] frame %d: drift=%.2f grounded=%s ws=%.1f velY=%.1f",
                frameCount, drift, tostring(grounded), hu.WalkSpeed, h.AssemblyLinearVelocity.Y))
        end

        if grounded then
            if not smoothedTarget then smoothedTarget = targetPos end
            smoothedTarget = smoothedTarget:Lerp(targetPos, SMOOTH_FACTOR)
            hu:MoveTo(smoothedTarget)
            if drift > DRIFT_SOFT then
                local dir = (targetPos - h.Position).Unit
                local needed = dir * (hu.WalkSpeed * 0.5)
                h.AssemblyLinearVelocity = Vector3.new(needed.X, h.AssemblyLinearVelocity.Y, needed.Z)
            end
        else
            local vel = (targetPos - h.Position) / math.max(dt, 0.016)
            local maxVel = hu.WalkSpeed * 1.2
            if vel.Magnitude > maxVel then
                vel = vel.Unit * maxVel
            end
            h.AssemblyLinearVelocity = Vector3.new(vel.X, h.AssemblyLinearVelocity.Y, vel.Z)
        end

        syncAnims(hu, f, n, alpha, jumpNow)
    end)

    return true
end

function _G.Recorder.StopPlayback()
    local R = _G.Recorder
    if not R._playing then return end
    R._playing = false
    if R._playConn then pcall(function() R._playConn:Disconnect() end); R._playConn = nil end
    stopAllAnims()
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
