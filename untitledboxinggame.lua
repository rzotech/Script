-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- RZO HUB - Untitled Boxing Game (UBG) [CASCADE UI LIGHT/HD EDITION]
-- UI Framework: Cascade UI Library (White & Obsidian Black HD Theme)
-- Systems: Packet Interception, Directional Auto-Dodge, Anti-Feint, Auto-Counter,
--          Perfect Punch (Combo-Synced M1 Chain), Ping-Adaptive & Style-Aware M2
-- Features: JSON Config Auto-Save/Load, Event-Driven POV/FOV, 3D Range Ring,
--           Modal Mouse Unlocker, Lightweight Spring/Tween Floating Toggle Pill
-- =============================================================================

-- Universal Executor Environment & sUNC Service Cloning
local ENV = (type(getgenv) == "function" and getgenv()) or _G
local function safeClone(inst)
    if type(cloneref) == "function" then
        local ok, cloned = pcall(cloneref, inst)
        if ok and cloned ~= nil then
            return cloned
        end
    end
    return inst
end

local function getService(name)
    return safeClone(game:GetService(name))
end

local function newCleanupScope()
    local scope = {active = true, cleanups = {}, threads = {}}
    function scope:Add(cleanup)
        if not self.active then pcall(cleanup); return end
        table.insert(self.cleanups, cleanup)
    end
    function scope:Connect(signal, callback)
        if not self.active then return nil end
        local conn = signal:Connect(function(...)
            if self.active then callback(...) end
        end)
        self:Add(function() conn:Disconnect() end)
        return conn
    end
    function scope:Cancel(thread)
        if not thread then return end
        local token = self.threads[thread]
        if token then token.canceled = true end
        self.threads[thread] = nil
        if thread ~= coroutine.running() then pcall(task.cancel, thread) end
    end
    function scope:Start(kind, duration, callback, ...)
        if not self.active then return nil end
        local args, thread, finished = table.pack(...), nil, false
        local token = {canceled = false}
        local function run()
            local ok, failure = true, nil
            if self.active and not token.canceled then ok, failure = pcall(callback, table.unpack(args, 1, args.n)) end
            finished = true
            if thread then self.threads[thread] = nil end
            if not ok then warn("[RZO HUB] Task failed:", failure) end
        end
        if kind == "delay" then thread = task.delay(duration, run)
        elseif kind == "defer" then thread = task.defer(run)
        else thread = task.spawn(run) end
        if finished then return nil end
        self.threads[thread] = token
        if not self.active then
            self:Cancel(thread)
            return nil
        end
        return thread
    end
    function scope:Delay(duration, callback, ...) return self:Start("delay", duration, callback, ...) end
    function scope:Defer(callback, ...) return self:Start("defer", 0, callback, ...) end
    function scope:Spawn(callback, ...) return self:Start("spawn", 0, callback, ...) end
    function scope:Destroy()
        if not self.active then return end
        self.active = false
        if self.onStop then pcall(self.onStop) end
        for thread in pairs(self.threads) do self:Cancel(thread) end
        table.clear(self.threads)
        for index = #self.cleanups, 1, -1 do
            local ok, failure = pcall(self.cleanups[index])
            if not ok then warn("[RZO HUB] Cleanup failed:", failure) end
        end
        table.clear(self.cleanups)
    end
    return scope
end

if type(ENV.UNLOAD_RZOUBG) == "function" then
    local ok, failure = pcall(ENV.UNLOAD_RZOUBG)
    if not ok then warn("[RZO HUB] Previous cleanup failed:", failure); return end
end

local Session = newCleanupScope()
ENV.RZOUBG_SESSION = Session
ENV.LOADED_RZOUBG = true
ENV.UNLOAD_RZOUBG = function() Session:Destroy() end
Session:Add(function()
    if ENV.RZOUBG_SESSION == Session then
        ENV.RZOUBG_SESSION, ENV.LOADED_RZOUBG, ENV.UNLOAD_RZOUBG = nil, nil, nil
    end
end)

local BASELINE_PING_MS = 25

local HOLDABLE_HEAVY_STYLES = {
    slugger = true,
    ["iron fist"] = true,
    hammer = true,
    smash = true,
    charge = true,
    ippo = true,
}

local STYLE_M2_OFFSET = {
    -- Fast M2 windup styles
    ghost = -0.05,
    chronos = -0.05,
    ["hands low"] = -0.05,
    counter = -0.05,
    bullet = -0.05,
    surgeon = -0.04,
    shotgun = -0.04,
    freedom = -0.04,
    kimura = -0.04,
    ["long guard"] = -0.04,
    trickster = -0.04,
    wolf = -0.03,
    hitman = -0.03,
    hawk = -0.03,
    ["white ash"] = -0.03,
    whiteash = -0.03,
    -- Slow / heavy M2 windup styles
    ippo = 0.06,
    charge = 0.07,
    joe = 0.08,
    deimos = 0.09,
    turtle = 0.10,
    slugger = 0.12,
    hammer = 0.12,
    smash = 0.13,
    ["iron fist"] = 0.14,
}

local PASSIVE_ULT_STYLES = {
    ["white ash"] = true,
    whiteash = true,
}

local COLOR_RANGE_IN       = Color3.fromRGB(50, 255, 100)
local COLOR_RANGE_OUT      = Color3.fromRGB(255, 50, 50)
local COLOR_TELEGRAPH_M1   = Color3.fromRGB(255, 225, 50)
local COLOR_TELEGRAPH_M2   = Color3.fromRGB(255, 145, 30)
local COLOR_TELEGRAPH_HOLD = Color3.fromRGB(255, 255, 190)
local COLOR_TELEGRAPH_ULT  = Color3.fromRGB(190, 70, 255)
local COLOR_TELEGRAPH_FEINT = Color3.fromRGB(70, 170, 255)

local IGNORED_ANIM_TOKENS = {
    "idle", "walk", "run", "jump", "fall", "climb", "swim",
    "dash", "dodge", "block", "guard", "stun", "hit",
    "feint", "stance", "pose", "equip", "breath", "emote", "taunt", "stagger", "knockback", "recovery",
}

local function findFirstChildByNames(parent, names)
    if not parent then return nil end
    for _, name in ipairs(names) do
        local found = parent:FindFirstChild(name)
        if found then return found end
    end
    return nil
end

-- Oriented Horizontal Box (Square) distance: Chebyshev L-infinity in character-local XZ space.
-- Matches the 3D floor square 1:1 so enemies on our left/right sides & corners are detected accurately.
local function getHorizontalDistance(posA, posB, refCFrame)
    local dx = posB.X - posA.X
    local dz = posB.Z - posA.Z
    if refCFrame and refCFrame.RightVector and refCFrame.LookVector then
        local r = refCFrame.RightVector
        local l = refCFrame.LookVector
        local rMag = math.sqrt(r.X * r.X + r.Z * r.Z)
        local lMag = math.sqrt(l.X * l.X + l.Z * l.Z)
        if rMag >= 0.05 and lMag >= 0.05 then
            local localX = math.abs((dx * r.X + dz * r.Z) / rMag)
            local localZ = math.abs((dx * l.X + dz * l.Z) / lMag)
            return math.max(localX, localZ)
        end
    end
    return math.max(math.abs(dx), math.abs(dz))
end

local function isIgnoredAnimName(lowerName)
    if not lowerName or lowerName == "" then return false end
    for _, tok in ipairs(IGNORED_ANIM_TOKENS) do
        if string.find(lowerName, tok, 1, true) then
            return true
        end
    end
    return false
end

local function hasHoldAttribute(obj)
    if not obj or type(obj.GetAttribute) ~= "function" then return false end
    for _, attrName in ipairs({ "Charging", "HoldingHeavy", "HeavyCharge", "HoldingM2", "Charge" }) do
        local val = obj:GetAttribute(attrName)
        if val == true or (type(val) == "number" and val > 0) then
            return true
        end
    end
    return false
end

local function hasHoldValueChild(folder)
    if not folder or type(folder.GetChildren) ~= "function" then return false end
    for _, child in ipairs(folder:GetChildren()) do
        local lname = child.Name:lower()
        if string.find(lname, "charg", 1, true) or string.find(lname, "hold", 1, true) then
            if child:IsA("BoolValue") and child.Value == true then
                return true
            elseif (child:IsA("NumberValue") or child:IsA("IntValue")) and child.Value > 0 then
                return true
            end
        end
    end
    return false
end

local function isOpponentHoldingHeavy(attackerChar, oppState, oppOccupied, oppAnimator, oppStyleLower)
    if hasHoldAttribute(attackerChar) or hasHoldAttribute(oppState) or hasHoldAttribute(oppOccupied) then
        return true
    end
    if hasHoldValueChild(oppOccupied) or hasHoldValueChild(oppState) then
        return true
    end
    local allowSpeedHeuristic = (not oppStyleLower) or oppStyleLower == "" or HOLDABLE_HEAVY_STYLES[oppStyleLower] == true
    if oppAnimator then
        for _, track in ipairs(oppAnimator:GetPlayingAnimationTracks()) do
            if track.IsPlaying then
                local tName = track.Name and track.Name:lower() or ""
                if string.find(tName, "charg", 1, true) or string.find(tName, "hold", 1, true) then
                    return true
                end
                if allowSpeedHeuristic and not isIgnoredAnimName(tName) and track.Speed <= 0.22 and (track.Speed <= 0.05 or track.TimePosition >= 0.04) then
                    return true
                end
            end
        end
    end
    return false
end

local function isOpponentInterrupted(oppOccupied)
    if not oppOccupied then return false end
    local stunned = oppOccupied:FindFirstChild("Stunned")
    local ragdoll = oppOccupied:FindFirstChild("Ragdolled")
    local dashing = oppOccupied:FindFirstChild("Dashing")
    if (stunned and stunned.Value == true) or (ragdoll and ragdoll.Value == true) or (dashing and dashing.Value == true) then
        return true
    end
    return false
end

local function initialize()
-- Core Engine Services
local Players = getService("Players")
local Workspace = getService("Workspace")
local ReplicatedStorage = getService("ReplicatedStorage")
local UserInputService = getService("UserInputService")
local HttpService = getService("HttpService")
local Stats = getService("Stats")
local TweenService = getService("TweenService")
local StarterGui = getService("StarterGui")

local function bootNotify(title, message, duration)
    warn("[" .. tostring(title) .. "] " .. tostring(message))
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = tostring(title),
            Text = tostring(message):sub(1, 140),
            Duration = duration or 6,
        })
    end)
end

if type(game.IsLoaded) == "function" and not game:IsLoaded() then
    pcall(function() game.Loaded:Wait() end)
end

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    pcall(function()
        local deadline = os.clock() + 8
        while not Players.LocalPlayer and os.clock() < deadline do
            task.wait(0.1)
        end
    end)
    LocalPlayer = Players.LocalPlayer
end
if not LocalPlayer then bootNotify("RZO HUB", "LocalPlayer unavailable at execute time."); return false end

local function resolveGameDependencies()
    local deadline = os.clock() + 15
    local function required(parent, name)
        local child = parent:FindFirstChild(name)
        if not child then
            local remaining = deadline - os.clock()
            if remaining <= 0 then error("Game dependencies timed out at " .. name) end
            child = parent:WaitForChild(name, remaining)
        end
        if not child then error("Missing game dependency: " .. name) end
        return child
    end
    local remotes = required(ReplicatedStorage, "RemoteEvents")
    local mobile = required(ReplicatedStorage, "MobileEvents")
    return {
        PlayerScripts = required(LocalPlayer, "PlayerScripts"),
        Camera = Workspace.CurrentCamera or required(Workspace, "Camera"),
        RemoteEvents = remotes, MobileEvents = mobile,
        ReplicateTryAttack = required(remotes, "ReplicateTryAttack"),
        TryPunch = required(mobile, "TryPunch"), TryDash = required(mobile, "TryDash"),
        UseSpecial = required(mobile, "UseSpecial"), States = required(Workspace, "States"),
    }
end

-- Fast non-blocking snapshot so UI renders immediately even in lobby or during loading.
local GameDependencies = {}
do
    local remotes = ReplicatedStorage:FindFirstChild("RemoteEvents")
    local mobile = ReplicatedStorage:FindFirstChild("MobileEvents")
    local ps = LocalPlayer:FindFirstChild("PlayerScripts")
    local states = Workspace:FindFirstChild("States")
    local rta = remotes and remotes:FindFirstChild("ReplicateTryAttack")
    local tp = mobile and mobile:FindFirstChild("TryPunch")
    local td = mobile and mobile:FindFirstChild("TryDash")
    local us = mobile and mobile:FindFirstChild("UseSpecial")
    if ps and rta and tp and td and us and states then
        GameDependencies = {
            PlayerScripts = ps,
            Camera = Workspace.CurrentCamera or Workspace:FindFirstChild("Camera"),
            RemoteEvents = remotes, MobileEvents = mobile,
            ReplicateTryAttack = rta,
            TryPunch = tp, TryDash = td,
            UseSpecial = us, States = states,
        }
    end
end
if not Session.active then return false end
local PlayerScripts = GameDependencies.PlayerScripts
local CurrentCamera = GameDependencies.Camera or Workspace.CurrentCamera

-- Character & RootPart Pointer Caching
local myChar = LocalPlayer.Character
local myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")

-- Configuration Persistence Path
local CONFIG_FILE = "RZOHub/ubg_config.json"

-- Feature Configuration Flags & Presets
local Config = {
    AutoDodge = false,
    EnforceDistance = true,
    AutoDodgeDistance = 8.5,
    DirectionalDodge = true,
    AntiFeint = true,
    AntiFeintDistance = 8.5,
    AutoCounter = false,
    AutoCounterDistance = 8.5,
    PerfectPunch = false,
    PerfectPunchDelayMs = 0.0,
    M1Delay = 0.30,
    M2Delay = 0.46,
    UltDelay = 0.36,
    ConfigVersion = 6,
    PingAdaptive = true,
    SmartM2StyleOffset = true,
    DetectHeldHeavy = true,
    HeavyReleaseDelay = 0.16,
    SmartStaminaGuard = false,
    MinStaminaToDodge = 15,
    NoReverseInputs = false,
    InfiniteAbility = false,
    GhostAbilityCounter = false,
    UltSafeLogic = true,
    -- Visuals & UI
    ShowRangeCircle = true,
    AttackTelegraph = true,
    EnableFOV = true,
    FieldOfView = 70,
    CameraDistance = 25,
    AutoSave = true,
    EnableNotifications = false,
    ShowToggleIcon = true,
    UIBlur = true,
    Dropshadow = true,
    MenuKey = "K",
}
local ConfigDefaults = table.clone(Config)
local ConfigRanges = {
    AutoDodgeDistance = {1, 15}, AntiFeintDistance = {1, 15}, AutoCounterDistance = {1, 15},
    PerfectPunchDelayMs = {0, 1}, M1Delay = {0.05, 0.60}, M2Delay = {0.10, 1},
    UltDelay = {0.05, 0.60}, HeavyReleaseDelay = {0.04, 0.40}, MinStaminaToDodge = {0, 50},
    FieldOfView = {30, 120}, CameraDistance = {10, 120},
}
local MAX_CONFIG_BYTES = 32768
local configWriteBlocked = false
local lastConfigBytes = nil

-- Lifecycle & State Flags
local isRunning = true
local isMenuOpen = true
local isWindowFocused = true
local isHoldingM1 = false
local isHoldingM2 = false
local lastManualM1Clock = 0
local lastManualM2Clock = 0
local lastSpamClock = 0
local punchLoopGeneration = 0
local lastPunchAttempt = 0
local activeDodgeThread = nil
local dodgeGeneration = 0
local activeHeavyAnimConn = nil
local DashState = {
    lastDashClk = 0,
    lastHitClk = 0,
    lastFeintClk = 0,
    lastFeintCounterClk = 0,
    lastFeintChar = nil,
    lastDispatchedToken = -1,
    lastPktSig = "",
    lastPktClk = 0,
    -- Cross-type feint & active attack tracking (M2->M1 / M1->M2)
    attackSeq = 0,
    lastAtkClk = 0,
    lastAtkHeavy = nil,
    lastAtkChar = nil,
    lastAtkLanded = false,
    lastAtkRawStr = nil,
    lastAtkTrackId = nil,
    lastPingRefreshClk = 0,
    oppAttackDroppedClk = 0,
    oppMonitorScope = nil,
    oppMonitorChar = nil,
    pendingDodge = nil,
    pendingFeintCounter = nil,
    rangeBoxEdges = {},
    rangeBoxYOff = -2.8,
    -- Local hitstun / health drop tracking
    hitstunObj = nil,
    localStunActive = false,
    healthConn = nil,
    lastHealth = nil,
    staminaObj = nil,
    staminaMax = nil,
    -- Ultimate safe state (Enemy White Ash passive counter-ult & Self-Ult protection)
    oppPassiveUltChar = nil,
    oppPassiveUltUntil = 0,
    localUltActive = false,
    localUltUntil = 0,
    -- Live session telemetry counters
    statDodges = 0,
    statCounters = 0,
    statFeints = 0,
    -- Multi-device combo-synced M1 chain state
    m1HoldArmThread = nil,
    m1HoldArmGen = 0,
    m1ArmTouch = nil,
    m1ArmGamepad = nil,
    m1ArmMouse = false,
    m1MouseHeld = false,
    m1HeldTouch = nil,
    m1HeldGamepad = nil,
    m1HeavyTouch = nil,
    m1LastScriptPunchClk = 0,
    m1ActiveTouches = {},
    m1ActiveGamepads = {},
    m1HookedButtons = setmetatable({}, { __mode = "k" }),
    m1ButtonConns = {},
    -- Timing constants stored here to keep initialize() register count well below 200
    DODGE_STUN_GRACE_SEC = 0.20,
    DODGE_STUN_POLL_SEC = 0.02,
    FEINT_STUN_GRACE_SEC = 0.18,
    POST_FEINT_LOCKOUT_SEC = 0.32,
    FEINT_COUNTER_GAP_SEC = 0.22,
    FEINT_M1_LOCKOUT_SEC = 0.10,
    COUNTER_M2_LOCKOUT_SEC = 0.12,
    COUNTER_POST_M2_LOCK_SEC = 0.45,
    FEINT_M2_TO_M1_SEC = 0.62,
    FEINT_M1_TO_M2_SEC = 0.24,
    REACTION_LEAD_M1_SEC = 0.12,
    REACTION_LEAD_M2_SEC = 0.14,
    REACTION_LEAD_ULT_SEC = 0.09,
    FEINT_RIM_TOLERANCE_STUDS = 0.35,
    DASH_COOLDOWN_SEC = 0.21,
    MAX_HELD_HEAVY_SEC = 2.0,
    ENEMY_PASSIVE_ULT_SEC = 7.5,
    LOCAL_ULT_MAX_SEC = 8.0,
    HOLD_TO_SPAM_SEC = 0.13,
    CHAIN_IDLE_MIN_SEC = 0.042,
    CHAIN_SWING_BUF_SEC = 0.075,
    CHAIN_ANIM_READY_RATIO = 0.72,
    LOCAL_M1_LOCKOUT_SEC = 0.22,
    LOCAL_M2_LOCKOUT_SEC = 0.70,
    MIN_EFFECTIVE_DELAY = 0.015,
    MIN_M2_EFFECTIVE_DELAY = 0.08,
}
Session:Add(function()
    if DashState.oppMonitorScope then
        pcall(function() DashState.oppMonitorScope:Destroy() end)
        DashState.oppMonitorScope = nil
        DashState.oppMonitorChar = nil
    end
    if DashState.healthConn then
        pcall(function() DashState.healthConn:Disconnect() end)
        DashState.healthConn = nil
    end
    if DashState.m1ButtonConns then
        for btn, list in pairs(DashState.m1ButtonConns) do
            for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
            DashState.m1ButtonConns[btn] = nil
        end
    end
end)
local saveDebounceThread = nil

local Connections = {}
local PropertyLocks = {}
Session.onStop = function()
    isRunning, isMenuOpen, isHoldingM1, isHoldingM2 = false, false, false, false
    punchLoopGeneration, dodgeGeneration = punchLoopGeneration + 1, dodgeGeneration + 1
end
Session:Add(function()
    for _, conn in pairs(Connections) do pcall(function() conn:Disconnect() end) end
    table.clear(Connections)
end)

local function trackConn(key, conn)
    if not conn then return nil end
    if not isRunning then pcall(function() conn:Disconnect() end); return nil end
    if key then
        if Connections[key] then
            pcall(function() Connections[key]:Disconnect() end)
        end
        Connections[key] = conn
    else
        table.insert(Connections, conn)
    end
    return conn
end

-- Owned visual tweens
local Tweens = {}
local function clearTweens()
    for tween, conn in pairs(Tweens) do
        pcall(function() conn:Disconnect() end)
        pcall(function() tween:Cancel() end)
        pcall(function() tween:Destroy() end)
    end
    table.clear(Tweens)
end

local function playTween(target, info, properties)
    if not isRunning or not Session.active then return nil end
    local tween = TweenService:Create(target, info, properties)
    local conn
    conn = tween.Completed:Connect(function()
        Tweens[tween] = nil
        if conn then conn:Disconnect() end
        pcall(function() tween:Destroy() end)
    end)
    Tweens[tween] = conn
    tween:Play()
    return tween
end
Session:Add(clearTweens)
-- End owned visual tweens

-- Config Storage Routines
local function cleanupHeavyAnimConn()
    if activeHeavyAnimConn then
        pcall(function() activeHeavyAnimConn:Disconnect() end)
        activeHeavyAnimConn = nil
    end
end

local function cancelPendingDodge()
    dodgeGeneration = dodgeGeneration + 1
    if activeDodgeThread then
        Session:Cancel(activeDodgeThread)
        activeDodgeThread = nil
    end
    if DashState then
        DashState.pendingDodge = nil
    end
    cleanupHeavyAnimConn()
end
Session:Add(cancelPendingDodge)

local function isCombatActive()
    local focusedBox = type(UserInputService.GetFocusedTextBox) == "function"
        and UserInputService:GetFocusedTextBox()
        or nil
    return isRunning and not isMenuOpen and isWindowFocused and focusedBox == nil
end

local function validateConfig(data)
    if type(data) ~= "table" then return nil, "Configuration must be a JSON object." end
    local version = data.ConfigVersion
    if version == nil then version = 0 end
    if type(version) ~= "number" or version ~= version or version % 1 ~= 0 or version < 0 or version > 6 then
        return nil, "Unsupported configuration version."
    end
    local candidate = table.clone(ConfigDefaults)
    for key, value in pairs(data) do
        if type(key) ~= "string" then return nil, "Configuration must be an object with named settings." end
        local default = ConfigDefaults[key]
        if default ~= nil then
            if type(value) ~= type(default) then return nil, "Invalid type for " .. key end
            if type(value) == "number" then
                if value ~= value or math.abs(value) == math.huge then return nil, "Non-finite value for " .. key end
                local range = ConfigRanges[key]
                if range and (value < range[1] or value > range[2]) then return nil, "Out-of-range value for " .. key end
            elseif key == "MenuKey" then
                local ok, enumKey = pcall(function() return Enum.KeyCode[value] end)
                if not ok or not enumKey or enumKey == Enum.KeyCode.Unknown then return nil, "Unknown menu key." end
            end
            candidate[key] = value
        end
    end
    if version < 3 then
        if data.M2Delay == 0.45 or data.M2Delay == 0.34 then candidate.M2Delay = 0.46 end
        if data.UltDelay == 0.38 then candidate.UltDelay = 0.36 end
    end
    if version < 4 then candidate.SmartStaminaGuard = false end
    if version < 6 then candidate.AutoCounter = false end
    candidate.AntiFeintDistance = candidate.AutoDodgeDistance
    candidate.AutoCounterDistance = candidate.AutoDodgeDistance
    candidate.ConfigVersion = 6
    return candidate
end

local function cancelPendingSave()
    if saveDebounceThread then
        Session:Cancel(saveDebounceThread)
        saveDebounceThread = nil
    end
end

local function saveConfigToDisk()
    cancelPendingSave()
    if configWriteBlocked then return false, "Original config is protected. Repair or rename it, then Load again." end
    if type(writefile) ~= "function" or type(isfile) ~= "function" or type(readfile) ~= "function" then
        return false, "Filesystem APIs are unavailable."
    end
    local data, invalid = validateConfig(Config)
    if not data then return false, invalid end
    local ok, failure = pcall(function()
        if type(makefolder) == "function" and type(isfolder) == "function" and not isfolder("RZOHub") then
            makefolder("RZOHub")
        end
        local encoded = HttpService:JSONEncode(data)
        if #encoded > MAX_CONFIG_BYTES then error("Configuration exceeds size limit.") end
        local previous = nil
        if isfile(CONFIG_FILE) then
            previous = readfile(CONFIG_FILE)
            if type(previous) ~= "string" then error("Cannot read existing config.") end
        end
        if previous ~= lastConfigBytes then error("Config changed on disk. Load it again before saving.") end
        if previous then
            local backup = CONFIG_FILE .. ".bak"
            writefile(backup, previous)
            if readfile(backup) ~= previous then error("Backup verification failed. Save canceled.") end
        end
        writefile(CONFIG_FILE, encoded)
        if readfile(CONFIG_FILE) ~= encoded then error("Saved file failed verification.") end
        lastConfigBytes = encoded
    end)
    if not ok then
        -- A failed write may have truncated the destination. Preserve the backup.
        configWriteBlocked = true
        return false, tostring(failure)
    end
    return true
end

-- Debounced config save prevents disk I/O stutter during slider drags
local function scheduleSaveConfig()
    cancelPendingSave()
    if not isRunning or not Config.AutoSave or configWriteBlocked then return end
    saveDebounceThread = Session:Delay(0.4, function()
        saveDebounceThread = nil
        if isRunning and Config.AutoSave and not configWriteBlocked then
            local ok, failure = saveConfigToDisk()
            if not ok then warn("[RZO HUB] Auto-save failed:", failure) end
        end
    end)
end

local function loadConfigFromDisk()
    cancelPendingSave()
    if type(isfile) ~= "function" or type(readfile) ~= "function" then
        configWriteBlocked = true
        return false, "unavailable", "Filesystem APIs are unavailable."
    end
    local existsOk, exists = pcall(isfile, CONFIG_FILE)
    if not existsOk then configWriteBlocked = true; return false, "read_error", tostring(exists) end
    if not exists then
        lastConfigBytes, configWriteBlocked = nil, false
        return false, "missing", "No saved configuration file."
    end
    local readOk, raw = pcall(readfile, CONFIG_FILE)
    if not readOk or type(raw) ~= "string" or #raw > MAX_CONFIG_BYTES then
        configWriteBlocked = true
        return false, "read_error", "Cannot read config safely (maximum 32 KiB)."
    end
    if raw:match("^%s*%[") then
        configWriteBlocked = true
        return false, "invalid", "A JSON array is not a configuration object."
    end
    local decodeOk, data = pcall(function() return HttpService:JSONDecode(raw) end)
    local candidate, invalid
    if decodeOk then candidate, invalid = validateConfig(data) end
    if not candidate then
        configWriteBlocked = true
        return false, "invalid", invalid or "Invalid JSON. Original file is protected."
    end
    for key, value in pairs(candidate) do Config[key] = value end
    lastConfigBytes = raw
    configWriteBlocked = false
    return true, "loaded"
end

local configLoaded
do
    local ok, st, dt = loadConfigFromDisk()
    configLoaded = ok
    DashState.configLoadStatus = st
    DashState.configLoadDetail = dt
end
Session:Add(function()
    if saveDebounceThread and Config.AutoSave then saveConfigToDisk() end
    saveDebounceThread = nil
end)

-- =============================================================================
-- CASCADE UI LIBRARY LOADER & WHITE/BLACK HD THEME
-- =============================================================================
local function loadCascadeLibrary()
local CASCADE_CACHE = "RZOHub/cascade_v140.luau"
local CASCADE_URLS = {
    "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist.luau",
    "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist-unminified.luau",
}
local CASCADE_HASHES = {
    ["96bb9860f13e0f69f6d311877b6b8f8970fc2865a150f8db8eea7aa733a87cc9"] = true,
    ["a777ac99c2c811ca6b49d739484d63d694acc9f9b06a227beb69d9c08873ea29"] = true,
}

-- Verify cached and downloaded code before loadstring; no executor crypto API is required.
local function sha256(source)
    local constants = {
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
        0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
        0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
        0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
        0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
        0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
        0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
    }
    local state = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}
    local srcLen = #source
    local size = math.floor((srcLen + 8) / 64 + 1) * 64
    local readByte
    if type(buffer) == "table" and type(buffer.create) == "function" then
        local message = buffer.create(size)
        buffer.writestring(message, 0, source)
        buffer.writeu8(message, srcLen, 0x80)
        for index = 0, 7 do
            buffer.writeu8(message, size - 1 - index, math.floor((srcLen * 8) / 2 ^ (8 * index)) % 256)
        end
        readByte = function(pos) return buffer.readu8(message, pos) end
    else
        local bytes = table.create(size, 0)
        local chunk = 4096
        for startIdx = 1, srcLen, chunk do
            local endIdx = math.min(startIdx + chunk - 1, srcLen)
            for i = startIdx, endIdx do
                bytes[i] = string.byte(source, i)
            end
        end
        bytes[srcLen + 1] = 0x80
        for index = 0, 7 do
            bytes[size - index] = math.floor((srcLen * 8) / 2 ^ (8 * index)) % 256
        end
        readByte = function(pos) return bytes[pos + 1] end
    end
    local words = table.create(64, 0)
    local bxor, band, bnot, rotate, shift = bit32.bxor, bit32.band, bit32.bnot, bit32.rrotate, bit32.rshift
    local modulus = 4294967296
    for offset = 0, size - 1, 64 do
        for index = 1, 16 do
            local pos = offset + (index - 1) * 4
            words[index] = readByte(pos) * 0x1000000 + readByte(pos + 1) * 0x10000
                + readByte(pos + 2) * 0x100 + readByte(pos + 3)
        end
        for index = 17, 64 do
            local x, y = words[index - 15], words[index - 2]
            local s0 = bxor(rotate(x, 7), rotate(x, 18), shift(x, 3))
            local s1 = bxor(rotate(y, 17), rotate(y, 19), shift(y, 10))
            words[index] = (words[index - 16] + s0 + words[index - 7] + s1) % modulus
        end
        local a, b, c, d, e, f, g, h = table.unpack(state)
        for index = 1, 64 do
            local sum1 = bxor(rotate(e, 6), rotate(e, 11), rotate(e, 25))
            local choice = bxor(band(e, f), band(bnot(e), g))
            local temp1 = (h + sum1 + choice + constants[index] + words[index]) % modulus
            local sum0 = bxor(rotate(a, 2), rotate(a, 13), rotate(a, 22))
            local majority = bxor(band(a, b), band(a, c), band(b, c))
            local temp2 = (sum0 + majority) % modulus
            h, g, f, e, d, c, b, a = g, f, e, (d + temp1) % modulus, c, b, a, (temp1 + temp2) % modulus
        end
        local result = {a, b, c, d, e, f, g, h}
        for index = 1, 8 do state[index] = (state[index] + result[index]) % modulus end
    end
    local hex = table.create(8)
    for index = 1, 8 do hex[index] = string.format("%08x", state[index]) end
    return table.concat(hex)
end

local function compileCascadeSource(src)
    if not Session.active then error("Session ended during library load.") end
    if type(src) ~= "string" or #src < 1000 or #src > 1048576 then
        error("Cascade source size is invalid (maximum 1 MiB).")
    end
    if not CASCADE_HASHES[sha256(src)] then error("Cascade integrity check failed; source was not executed.") end
    local fn, err = loadstring(src)
    if not fn then
        error(err or "loadstring failed")
    end
    local lib = fn()
    if type(lib) ~= "table" or type(lib.New) ~= "function" then
        error("invalid Cascade module")
    end
    return lib
end

local function fetchCascadeHttp(url)
    local okGet, body = pcall(function() return game:HttpGet(url, true) end)
    if okGet and type(body) == "string" and #body > 1000 then
        return body
    end
    okGet, body = pcall(function() return game:HttpGet(url) end)
    if okGet and type(body) == "string" and #body > 1000 then
        return body
    end
    local reqFn = request or http_request or (syn and syn.request) or (http and http.request) or (fluxus and fluxus.request)
    if type(reqFn) == "function" then
        local okReq, resp = pcall(reqFn, {
            Url = url,
            Method = "GET",
            Headers = { ["User-Agent"] = "Roblox/WinInet" },
        })
        if okReq and type(resp) == "table" and type(resp.Body) == "string" and #resp.Body > 1000 then
            return resp.Body
        end
    end
    error("HTTP fetch failed for " .. url)
end

local uiOk, Cascade, cacheLoadErr, lastLoadErr = false, nil, nil, "unknown error"
-- 1. Try the pinned local cache, verifying the bytes before execution.
local cacheOk, cacheRes = pcall(function()
    if isfile and readfile and isfile(CASCADE_CACHE) then
        local cachedSrc = readfile(CASCADE_CACHE)
        return compileCascadeSource(cachedSrc)
    end
    return nil
end)
if cacheOk and type(cacheRes) == "table" then
    uiOk = true
    Cascade = cacheRes
elseif not cacheOk then
    cacheLoadErr = tostring(cacheRes)
end

-- 2. Otherwise fetch from official Cascade v1.4.0 release mirrors and cache on success
if not uiOk then
    for _, url in ipairs(CASCADE_URLS) do
        local ok, res = pcall(function()
            local src = fetchCascadeHttp(url)
            local lib = compileCascadeSource(src)
            pcall(function()
                if writefile then
                    if makefolder and isfolder and not isfolder("RZOHub") then
                        makefolder("RZOHub")
                    end
                    writefile(CASCADE_CACHE, src)
                end
            end)
            return lib
        end)
        if ok and type(res) == "table" then
            uiOk = true
            Cascade = res
            break
        else
            lastLoadErr = tostring(res)
        end
    end
end
local detail = cacheLoadErr and ("cache: " .. cacheLoadErr .. " | http: " .. lastLoadErr) or lastLoadErr
return uiOk, Cascade, detail
end

local Cascade
do
    local uiOk, lib, cascadeLoadDetail = loadCascadeLibrary()
    if not uiOk or type(lib) ~= "table" then
        bootNotify("RZO HUB", "Failed to load Cascade UI: " .. tostring(cascadeLoadDetail), 8)
        return false
    end
    Cascade = lib
end
if not Session.active then return false end

local function notifyUser(title, content, force)
    if not isRunning then return end
    if not force and not Config.EnableNotifications then return end
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title,
            Text = content,
            Duration = 2,
        })
    end)
end

local App, Window
Session:Add(function()
    if App then
        if App.Destroy then App:Destroy() elseif App.__instance then App.__instance:Destroy() end
        App = nil
    end
end)

local function mountScreenGui(gui, oldName)
    if not gui then return false end
    local function tryParent(target)
        if not target then return false end
        if oldName then
            pcall(function()
                local old = target:FindFirstChild(oldName)
                if old and old ~= gui then old:Destroy() end
            end)
        end
        local ok = pcall(function() gui.Parent = target end)
        return ok and gui.Parent ~= nil
    end
    local okHui, hui = pcall(function()
        return type(gethui) == "function" and gethui() or nil
    end)
    if okHui and tryParent(hui) then return true end
    local okCore, core = pcall(function()
        return getService("CoreGui")
    end)
    if okCore and tryParent(core) then return true end
    local okPg, pg = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if okPg and tryParent(pg) then return true end
    return false
end

;(function()
    -- Frosted Black Translucent Blur + Crisp White Glass Core (Cascade v1.4.0 Dark Theme tuned)
    local WHITE_PURE   = Color3.fromHex("#FFFFFF")
    local WHITE_SOFT   = Color3.fromHex("#E4E4E7")
    local TOGGLE_ON    = Color3.fromHex("#D4D4D8")
    local TOGGLE_OFF   = Color3.fromHex("#3F3F46")
    local BTN_TOP      = Color3.fromHex("#27272A")
    local BTN_BOTTOM   = Color3.fromHex("#121215")

    local function buildFrostedDark()
        return {
            Background       = Color3.fromHex("#09090B"),
            View             = Color3.fromHex("#101014"),
            ViewBorder       = WHITE_PURE,
            Sidebar          = Color3.fromHex("#07070A"),
            Titlebar         = Color3.fromHex("#121216"),
            SwitchAccent     = WHITE_PURE,
            Selection        = WHITE_SOFT,
            SelectionStroke  = WHITE_PURE,
            SelectionFocused = WHITE_PURE,
            Toggle = {
                SwitchOn  = TOGGLE_ON,
                SwitchOff = TOGGLE_OFF,
            },
            Button = {
                FillPrimary = ColorSequence.new(BTN_TOP, BTN_BOTTOM),
            },
        }
    end

    local frostedAccent = {
        _id = "FrostedMonochromeHD",
        Dark  = buildFrostedDark(),
        Light = buildFrostedDark(),
    }
    if Cascade.Accents then
        Cascade.Accents.FrostedMonochromeHD = frostedAccent
    end

    -- Tune Cascade v1.4.0 Dark Theme translucency (frosted black glass + sharp HD white text/borders)
    pcall(function()
        local darkTheme = Cascade.Themes and Cascade.Themes.Dark
        if type(darkTheme) == "table" then
            if type(darkTheme.Text) == "table" then
                if darkTheme.Text.Primary and darkTheme.Text.Primary[2] then
                    darkTheme.Text.Primary[2].Value = 0.02
                end
                if darkTheme.Text.Secondary and darkTheme.Text.Secondary[2] then
                    darkTheme.Text.Secondary[2].Value = 0.24
                end
                if darkTheme.Text.Tertiary and darkTheme.Text.Tertiary[2] then
                    darkTheme.Text.Tertiary[2].Value = 0.42
                end
            end
            if type(darkTheme.Controls) == "table" then
                if darkTheme.Controls.Background and darkTheme.Controls.Background[2] then
                    darkTheme.Controls.Background[2].Value = 0.28
                end
                if darkTheme.Controls.View and darkTheme.Controls.View[2] then
                    darkTheme.Controls.View[2].Value = 0.22
                end
                if darkTheme.Controls.Sidebar and darkTheme.Controls.Sidebar[2] then
                    darkTheme.Controls.Sidebar[2].Value = 0.26
                end
                if darkTheme.Controls.Titlebar and darkTheme.Controls.Titlebar[2] then
                    darkTheme.Controls.Titlebar[2].Value = 0.18
                end
                if darkTheme.Controls.ViewBorder and darkTheme.Controls.ViewBorder[2] then
                    darkTheme.Controls.ViewBorder[2].Value = 0.84
                end
                if darkTheme.Controls.Separator and darkTheme.Controls.Separator.Background then
                    darkTheme.Controls.Separator.Background[1].Value = WHITE_PURE
                    darkTheme.Controls.Separator.Background[2].Value = 0.88
                end
            end
        end
    end)

    -- Crisp HD Text & Glass Border Polish
    local function polishCascadeInstance(inst)
        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
            inst.TextStrokeTransparency = 1
        elseif inst:IsA("UIStroke") then
            if inst.Thickness < 1 then
                inst.Thickness = 1
            end
            pcall(function()
                inst.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
            end)
        end
    end

    local okApp, createdApp = pcall(function()
        return Cascade.New({
            Name = "RZO HUB",
            WindowPill = true,
            Theme = (Cascade.Themes and Cascade.Themes.Dark) or (Cascade.Themes and Cascade.Themes.Light),
            Accent = frostedAccent,
        })
    end)
    if not okApp or type(createdApp) ~= "table" then
        error("Cascade.New failed: " .. tostring(createdApp))
    end
    App = createdApp

    local fallbackGui = nil
    local function ensureFallbackGui()
        if fallbackGui and fallbackGui.Parent then return fallbackGui end
        fallbackGui = Instance.new("ScreenGui")
        fallbackGui.Name = "RZO HUB"
        fallbackGui.ResetOnSpawn = false
        fallbackGui.IgnoreGuiInset = true
        fallbackGui.DisplayOrder = 200
        pcall(function() fallbackGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling end)
        fallbackGui.Enabled = true
        Session:Add(function()
            if fallbackGui then pcall(function() fallbackGui:Destroy() end); fallbackGui = nil end
        end)
        mountScreenGui(fallbackGui)
        return fallbackGui
    end

    local function isInstanceLike(v)
        if typeof(v) == "Instance" then return true end
        return type(v) == "table" and type(v.IsA) == "function" and v:IsA("Instance")
    end

    -- Recover when Cascade's utility.ProtectUI fails on blocked CoreGui without falling back to PlayerGui
    pcall(function()
        local rawApp = App.__instance
        local appInst = (type(rawApp) == "table" and rawApp.__instance) or rawApp
        if isInstanceLike(appInst) then
            if appInst.Parent == nil then
                mountScreenGui(appInst)
            end
            pcall(function() appInst.Enabled = true end)
        elseif rawApp ~= nil or type(App.Structures) == "table" then
            local host = ensureFallbackGui()
            App.__container = host
            local pill = App.Structures and App.Structures.WindowPill
            local pillInst = (type(pill) == "table" and pill.__instance) or pill
            if isInstanceLike(pillInst) and pillInst.Parent == nil then
                pcall(function() pillInst.Parent = host end)
            end
        end
    end)

    local WindowSize = UDim2.fromOffset(660, 440)
    pcall(function()
        local cam = Workspace.CurrentCamera
        if cam then
            local vp = cam.ViewportSize
            if not vp or vp.X < 280 or vp.Y < 200 then return end
            WindowSize = UDim2.fromOffset(
                math.clamp(math.floor(vp.X - 24), 320, 680),
                math.clamp(math.floor(vp.Y - 24), 240, 460)
            )
        end
    end)

    local function buildWindow(useBlur, useShadow)
        return App:Window({
            Title = "RZO HUB",
            Subtitle = "Untitled Boxing Game",
            Size = WindowSize,
            Searching = false,
            Resizable = true,
            Draggable = true,
            Dropshadow = useShadow,
            UIBlur = useBlur,
        })
    end

    local okWin, createdWin = pcall(buildWindow, Config.UIBlur, Config.Dropshadow)
    if (not okWin or type(createdWin) ~= "table") and (Config.UIBlur or Config.Dropshadow) then
        warn("[RZO HUB] Window init failed with blur/shadow, retrying safe mode:", createdWin)
        okWin, createdWin = pcall(buildWindow, false, false)
    end
    if not okWin or type(createdWin) ~= "table" then
        error("App:Window failed: " .. tostring(createdWin))
    end
    Window = createdWin

    -- Avoid Cascade's Minimized=false setter right after create (originalPosition2 is nil)
    pcall(function()
        if Window.Maximized == true then Window.Maximized = false end
        if Window.Minimized == true then Window.Minimized = false end
        local structs = Window.Structures
        local body = structs and structs.Body
        local bodyInst = (type(body) == "table" and body.__instance) or body
        if isInstanceLike(bodyInst) then
            bodyInst.Visible = true
            local winFrame = bodyInst.Parent
            if isInstanceLike(winFrame) and winFrame.Parent == nil then
                pcall(function() winFrame.Parent = ensureFallbackGui() end)
            end
        end
        local scale = structs and structs.Scale
        if scale then pcall(function() scale.Scale = 1 end) end
    end)

    pcall(function()
        local rawRoot = fallbackGui or App.__instance or Window.__instance
        local rootInst = (type(rawRoot) == "table" and rawRoot.__instance) or rawRoot
        if isInstanceLike(rootInst) then
            for _, desc in ipairs(rootInst:GetDescendants()) do
                polishCascadeInstance(desc)
            end
            trackConn("CascadePolish", rootInst.DescendantAdded:Connect(polishCascadeInstance))
        end
    end)
end)()

-- =============================================================================
-- MODAL MOUSE UNLOCKER (ACTIVE ONLY WHILE MENU IS OPEN)
-- =============================================================================
local currentToggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K
local modalGui = nil
local modalBtn = nil
local settingMouseState = false
local menuOwnsMouse = false
local savedMouseIconEnabled = UserInputService.MouseIconEnabled
local savedMouseBehavior = UserInputService.MouseBehavior
local updateTelemetryUI = nil

do
    local ok, pGui = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if ok and pGui then
        modalGui = Instance.new("ScreenGui")
        Session:Add(function()
            if modalGui then modalGui:Destroy(); modalGui, modalBtn = nil, nil end
        end)
        modalGui.Name = "RZO_MouseUnlocker"
        modalGui.ResetOnSpawn = false
        modalGui.IgnoreGuiInset = true
        modalGui.DisplayOrder = 2147483647
        modalGui.Enabled = true

        modalBtn = Instance.new("TextButton")
        modalBtn.Name = "ModalAnchor"
        modalBtn.Size = UDim2.fromOffset(1, 1)
        modalBtn.Position = UDim2.fromOffset(-10, -10)
        modalBtn.BackgroundTransparency = 1
        modalBtn.Text = ""
        modalBtn.Selectable = false
        modalBtn.Active = false
        modalBtn.Visible = true
        modalBtn.Modal = true
        modalBtn.Parent = modalGui

        modalGui.Parent = pGui
    end
end

local function applyMouseUnlock()
    if not isRunning or not isMenuOpen then return end
    menuOwnsMouse = true
    settingMouseState = true
    pcall(function()
        UserInputService.MouseIconEnabled = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    end)
    settingMouseState = false
end

local function restoreMouseState()
    if not menuOwnsMouse then return end
    menuOwnsMouse = false
    settingMouseState = true
    pcall(function()
        if UserInputService.MouseIconEnabled then UserInputService.MouseIconEnabled = savedMouseIconEnabled end
        if UserInputService.MouseBehavior == Enum.MouseBehavior.Default then
            UserInputService.MouseBehavior = savedMouseBehavior
        end
    end)
    settingMouseState = false
end

local function setMenuOpenState(open)
    local wasOpen = isMenuOpen
    isMenuOpen = open

    if open and not wasOpen then
        pcall(function()
            savedMouseIconEnabled = UserInputService.MouseIconEnabled
            savedMouseBehavior = UserInputService.MouseBehavior
        end)
    end

    if modalBtn then
        modalBtn.Visible = open
        modalBtn.Modal = open
    end
    if modalGui then
        modalGui.Enabled = open
    end

    if open then
        isHoldingM1 = false
        punchLoopGeneration = punchLoopGeneration + 1
        if DashState and DashState.pauseCombat then DashState.pauseCombat() end
        applyMouseUnlock()
        Session:Defer(applyMouseUnlock)
        if updateTelemetryUI then
            Session:Defer(updateTelemetryUI)
        end
    elseif wasOpen then
        restoreMouseState()
    end
end

local function syncMenuOpenFromWindow()
    local body = Window.Structures and Window.Structures.Body
    if body and not body.Parent then
        if isMenuOpen then
            setMenuOpenState(false)
        end
        return
    end
    local okMin, minimized = pcall(function() return Window.Minimized end)
    if okMin and type(minimized) == "boolean" then
        local open = not minimized
        if body and body.Visible == false then
            open = false
        end
        if open ~= isMenuOpen then
            setMenuOpenState(open)
        elseif open then
            applyMouseUnlock()
        end
    end
end

Session:Add(restoreMouseState)
setMenuOpenState(true)

trackConn("MouseIconLock", UserInputService:GetPropertyChangedSignal("MouseIconEnabled"):Connect(function()
    if not isRunning or not isMenuOpen or settingMouseState then return end
    if not UserInputService.MouseIconEnabled then
        savedMouseIconEnabled = false
        settingMouseState = true
        UserInputService.MouseIconEnabled = true
        settingMouseState = false
    end
end))

trackConn("MouseBehaviorLock", UserInputService:GetPropertyChangedSignal("MouseBehavior"):Connect(function()
    if not isRunning or not isMenuOpen or settingMouseState then return end
    local current = UserInputService.MouseBehavior
    if current ~= Enum.MouseBehavior.Default then
        savedMouseBehavior = current
        settingMouseState = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        settingMouseState = false
    end
end))

-- Lightweight 0.15s watcher catches native titlebar minimize/close clicks with negligible CPU
Session:Spawn(function()
    while isRunning and Session.active do
        syncMenuOpenFromWindow()
        task.wait(0.15)
    end
end)

-- =============================================================================
-- LIGHTWEIGHT MONOCHROME FLOATING TOGGLE PILL (TWEEN-DRIVEN, ZERO RENDER LOOP)
-- =============================================================================
local floatingGui = nil
;(function()
    floatingGui = Instance.new("ScreenGui")
    Session:Add(function() if floatingGui then floatingGui:Destroy(); floatingGui = nil end end)
    floatingGui.Name = "RZO_UBGFloatingPill"
    floatingGui.ResetOnSpawn = false
    floatingGui.DisplayOrder = 999998
    floatingGui.Enabled = Config.ShowToggleIcon
    mountScreenGui(floatingGui, "RZO_UBGFloatingPill")

    local btn = Instance.new("ImageButton")
    btn.Name = "Toggle"
    btn.Size = UDim2.fromOffset(48, 48)
    btn.Position = UDim2.new(0, 14, 0.5, -24)
    btn.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
    btn.BackgroundTransparency = 0.14
    btn.AutoButtonColor = false
    btn.Parent = floatingGui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = btn

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1.8
    stroke.Color = Color3.fromRGB(255, 255, 255)
    stroke.Transparency = 0.18
    stroke.Parent = btn

    local letter = Instance.new("TextLabel")
    letter.Size = UDim2.fromScale(1, 1)
    letter.BackgroundTransparency = 1
    letter.Text = "R"
    letter.TextColor3 = Color3.fromRGB(255, 255, 255)
    letter.Font = Enum.Font.GothamBlack
    letter.TextSize = 21
    letter.TextStrokeTransparency = 1
    letter.Parent = btn

    local scaleObj = Instance.new("UIScale")
    scaleObj.Scale = 1
    scaleObj.Parent = btn

    local pressInput, moved, dragStart, startPos = nil, false, nil, nil
    local hoverTween = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

    local function isPress(input)
        return input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1
    end

    local function playRipple()
        local ring = Instance.new("Frame")
        ring.AnchorPoint = Vector2.new(0.5, 0.5)
        ring.Position = UDim2.fromScale(0.5, 0.5)
        ring.Size = UDim2.fromScale(1, 1)
        ring.BackgroundTransparency = 1
        ring.BorderSizePixel = 0
        ring.Parent = btn
        local rc = Instance.new("UICorner")
        rc.CornerRadius = UDim.new(1, 0)
        rc.Parent = ring
        local rs = Instance.new("UIStroke")
        rs.Thickness = 1.6
        rs.Color = Color3.fromRGB(255, 255, 255)
        rs.Transparency = 0.35
        rs.Parent = ring
        local info = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        playTween(ring, info, { Size = UDim2.fromScale(1.85, 1.85) })
        playTween(rs, info, { Transparency = 1 })
        Session:Delay(0.5, function() pcall(function() ring:Destroy() end) end)
    end

    trackConn(nil, btn.MouseEnter:Connect(function()
        playTween(scaleObj, hoverTween, { Scale = 1.08 })
    end))
    trackConn(nil, btn.MouseLeave:Connect(function()
        playTween(scaleObj, hoverTween, { Scale = 1.0 })
    end))
    trackConn(nil, btn.InputBegan:Connect(function(input)
        if isPress(input) and not pressInput then
            pressInput, moved = input, false
            dragStart, startPos = input.Position, btn.Position
            playTween(scaleObj, hoverTween, { Scale = 0.92 })
        end
    end))
    local function fitButton(position)
        local bounds = floatingGui and floatingGui.AbsoluteSize
        if not bounds or bounds.X < 1 or bounds.Y < 1 then return end
        local bSize = btn.AbsoluteSize
        local bw = (bSize and bSize.X > 0) and bSize.X or 48
        local bh = (bSize and bSize.Y > 0) and bSize.Y or 48
        local x = bounds.X * position.X.Scale + position.X.Offset
        local y = bounds.Y * position.Y.Scale + position.Y.Offset
        btn.Position = UDim2.fromOffset(
            math.clamp(math.round(x), 6, math.max(6, bounds.X - bw - 6)),
            math.clamp(math.round(y), 6, math.max(6, bounds.Y - bh - 6))
        )
    end
    local function cancelPress()
        if not pressInput then return end
        pressInput = nil
        playTween(scaleObj, hoverTween, { Scale = 1.0 })
    end
    pcall(function()
        trackConn(nil, floatingGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
            cancelPress()
            fitButton(btn.Position)
        end))
    end)
    if UserInputService.WindowFocusReleased then
        trackConn(nil, UserInputService.WindowFocusReleased:Connect(cancelPress))
    end
    trackConn(nil, UserInputService.InputChanged:Connect(function(input)
        if pressInput and (input == pressInput or (pressInput.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseMovement)) then
            local d = input.Position - dragStart
            if d.Magnitude > 7 then moved = true end
            if moved then
                local nx = startPos.X.Offset + d.X
                local ny = startPos.Y.Offset + d.Y
                fitButton(UDim2.new(startPos.X.Scale, nx, startPos.Y.Scale, ny))
            end
        end
    end))
    trackConn(nil, UserInputService.InputEnded:Connect(function(input)
        if pressInput and (input == pressInput or (pressInput.UserInputType == Enum.UserInputType.MouseButton1
            and input.UserInputType == Enum.UserInputType.MouseButton1)) then
            cancelPress()
            if not moved and input.UserInputState ~= Enum.UserInputState.Cancel
                and (input.Position - dragStart).Magnitude <= 7 then
                playRipple()
                pcall(function() Window.Minimized = not Window.Minimized end)
                syncMenuOpenFromWindow()
            end
        end
    end))
end)()

function DashState.setFloatingIconVisible(visible)
    if floatingGui then
        floatingGui.Enabled = visible and true or false
    end
end

-- =============================================================================
-- REMOTES, STATE & MOVEMENT HOOK
-- =============================================================================
local ReplicateTryAttack, TryPunch, TryDash, UseSpecial, States
do
    if not PlayerScripts then
        PlayerScripts = LocalPlayer:FindFirstChild("PlayerScripts")
        if PlayerScripts then GameDependencies.PlayerScripts = PlayerScripts end
    end
    local rta = GameDependencies.ReplicateTryAttack
    local tp = GameDependencies.TryPunch
    local td = GameDependencies.TryDash
    local us = GameDependencies.UseSpecial
    local states = GameDependencies.States
    if not (rta and tp and td and us and states) then
        local remotes = ReplicatedStorage:FindFirstChild("RemoteEvents")
        local mobile = ReplicatedStorage:FindFirstChild("MobileEvents")
        states = states or Workspace:FindFirstChild("States")
        rta = rta or (remotes and remotes:FindFirstChild("ReplicateTryAttack"))
        tp = tp or (mobile and mobile:FindFirstChild("TryPunch"))
        td = td or (mobile and mobile:FindFirstChild("TryDash"))
        us = us or (mobile and mobile:FindFirstChild("UseSpecial"))
    end
    if PlayerScripts and rta and tp and td and us and states then
        ReplicateTryAttack, TryPunch, TryDash, UseSpecial, States = rta, tp, td, us, states
    end
end
local myState = States and (States:FindFirstChild(LocalPlayer.Name) or States:WaitForChild(LocalPlayer.Name, 2)) or nil
local Occupied = myState and myState:FindFirstChild("Occupied") or nil
local PlayerData = myState and myState:FindFirstChild("PlayerData") or nil
local CharacterData = myState and myState:FindFirstChild("CharacterData") or nil

DashState.stylesModule = {}
function DashState.loadStylesModule()
    local ok, mod = pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local styles = modules and modules:FindFirstChild("Styles")
        return styles and require(styles) or {}
    end)
    if ok and type(mod) == "table" then
        DashState.stylesModule = mod
    end
end
DashState.loadStylesModule()

-- Pre-allocated Constant Direction Vectors (Zero Runtime Allocation)
local VEC_FORWARD  = Vector3.new(0, 0, -1)
local VEC_BACKWARD = Vector3.new(0, 0, 1)
local VEC_LEFT     = Vector3.new(-1, 0, 0)
local VEC_RIGHT    = Vector3.new(1, 0, 0)

-- PlayerModule Movement Vector Hook (safe pcall guard)
local Controls = nil
local rawGetMoveVector = nil
local activeSpoofVector = nil
local ownedGetMoveVector = nil
Session:Add(function()
    activeSpoofVector = nil
    if Controls and Controls.GetMoveVector == ownedGetMoveVector then Controls.GetMoveVector = rawGetMoveVector end
end)

local function installMoveVectorHook()
    if not Session.active or Controls or not PlayerScripts then return end
    local pmScript = PlayerScripts:FindFirstChild("PlayerModule")
    if not pmScript then
        if not Connections.PlayerModuleAdded then
            trackConn("PlayerModuleAdded", PlayerScripts.ChildAdded:Connect(function(child)
                if child.Name == "PlayerModule" then Session:Spawn(installMoveVectorHook) end
            end))
        end
        return
    end
    pcall(function()
        local pm = require(pmScript)
        if not Session.active or Controls then return end
        local controls = pm and pm:GetControls()
        if not Session.active or Controls then return end
        if controls and type(controls.GetMoveVector) == "function" then
            Controls = controls
            rawGetMoveVector = controls.GetMoveVector
            ownedGetMoveVector = function(self)
                if activeSpoofVector then
                    if activeSpoofVector == "Right" then return VEC_RIGHT end
                    if activeSpoofVector == "Left" then return VEC_LEFT end
                    if activeSpoofVector == "Forward" then return VEC_FORWARD end
                    if activeSpoofVector == "Backward" then return VEC_BACKWARD end
                end
                return rawGetMoveVector(self)
            end
            Controls.GetMoveVector = ownedGetMoveVector
            if Connections.PlayerModuleAdded then
                Connections.PlayerModuleAdded:Disconnect()
                Connections.PlayerModuleAdded = nil
            end
        end
    end)
end
installMoveVectorHook()
if not Session.active then return false end

-- =============================================================================
-- SMART COMBAT CACHING & HELPERS
-- =============================================================================
local cachedOpponent = nil
local cachedOppHrp = nil
local cachedOppName = ""
local cachedOppStyleLower = ""
local cachedReverseInputs = false
local cachedMyStyleLower = ""

local cachedStaminaObj = nil
local cachedBlockObj = nil
local cachedStunnedObj = nil
local cachedRagdollObj = nil
local cachedDashingObj = nil
local cachedAttackingObj = nil
local cachedBlockingObj = nil
local resetMatchVisuals = nil

local cachedPingMs = nil

local function refreshPingCache()
    local ok, val = pcall(function()
        local net = Stats and Stats:FindFirstChild("Network")
        local items = net and net:FindFirstChild("ServerStatsItem")
        local pingItem = items and items:FindFirstChild("Data Ping")
        local v = pingItem and pingItem:GetValue()
        if type(v) == "number" and v > 0 then
            return v
        end
        if LocalPlayer and LocalPlayer.GetNetworkPing then
            return LocalPlayer:GetNetworkPing() * 1000
        end
        return nil
    end)
    if ok and type(val) == "number" and val > 0 and val < math.huge then
        cachedPingMs = val
    else
        cachedPingMs = nil
    end
    if DashState then DashState.lastPingRefreshClk = os.clock() end
end

local function getAdaptiveOffsetSec()
    if not Config.PingAdaptive or type(cachedPingMs) ~= "number" or cachedPingMs <= 0 then
        return 0
    end
    return math.clamp((cachedPingMs - BASELINE_PING_MS) * 0.001, 0, 0.26)
end

local function formatPingTelemetry()
    if type(cachedPingMs) ~= "number" then return "N/A" end
    local rounded = math.floor(cachedPingMs / 5 + 0.5) * 5
    if Config.PingAdaptive then
        return string.format("%dms (%+dms)", rounded, -math.floor(getAdaptiveOffsetSec() * 1000 + 0.5))
    end
    return string.format("%dms (Static)", rounded)
end

local function getM2StyleOffsetSec()
    if not Config.SmartM2StyleOffset then
        return 0
    end
    return STYLE_M2_OFFSET[cachedOppStyleLower] or 0
end

local function getEffectiveDelay(baseDelay, isHeavyAttack, isUltimate)
    local lead
    if isUltimate then
        lead = (DashState and DashState.REACTION_LEAD_ULT_SEC) or 0.09
    elseif isHeavyAttack then
        lead = (DashState and DashState.REACTION_LEAD_M2_SEC) or 0.14
    else
        lead = (DashState and DashState.REACTION_LEAD_M1_SEC) or 0.12
    end
    local adjusted = baseDelay - lead - getAdaptiveOffsetSec()
    if isHeavyAttack then
        adjusted = adjusted + getM2StyleOffsetSec()
        return math.max((DashState and DashState.MIN_M2_EFFECTIVE_DELAY) or 0.08, adjusted)
    end
    return math.max((DashState and DashState.MIN_EFFECTIVE_DELAY) or 0.015, adjusted)
end

local function getStaminaPercent()
    if not cachedStaminaObj or not cachedStaminaObj.Parent then
        return nil
    end
    local raw = tonumber(cachedStaminaObj.Value)
    if not raw or raw ~= raw or math.abs(raw) == math.huge then return nil end
    if DashState.staminaObj ~= cachedStaminaObj then
        DashState.staminaObj, DashState.staminaMax = cachedStaminaObj, nil
    end
    local maxObj = CharacterData and findFirstChildByNames(CharacterData, { "MaxStamina", "MaxEnergy" })
    local maxVal = maxObj and tonumber(maxObj.Value)
    if maxVal and maxVal > 0 and maxVal < math.huge then
        DashState.staminaMax = maxVal
    elseif not DashState.staminaMax or (DashState.staminaMax == 1 and raw > 1.05) then
        DashState.staminaMax = (raw >= 0 and raw <= 1.05) and 1 or 100
    end
    return math.clamp((raw / DashState.staminaMax) * 100, 0, 100)
end

local function isCharacterBusy()
    if isHoldingM2 and DashState and DashState.m1HeavyTouch then
        local st = DashState.m1HeavyTouch.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            DashState.m1HeavyTouch = nil
            isHoldingM2 = false
        end
    end
    local m2Lock = (DashState and DashState.LOCAL_M2_LOCKOUT_SEC) or 0.70
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < m2Lock then return true end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return true end
    if DashState and DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true then return true end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return true end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then return true end
    if cachedAttackingObj and cachedAttackingObj.Parent and cachedAttackingObj.Value == true then return true end
    if cachedBlockingObj and cachedBlockingObj.Parent and cachedBlockingObj.Value == true then return true end
    return false
end

local function canCounterNow()
    if not isCombatActive() or isCharacterBusy() then return false end
    if DashState and DashState.isUltSuppressed and DashState.isUltSuppressed() then return false end
    local now = os.clock()
    local m1Lock = (DashState and DashState.LOCAL_M1_LOCKOUT_SEC) or 0.22
    if (now - lastManualM1Clock) < m1Lock or (now - lastPunchAttempt) < m1Lock then
        return false
    end
    if Config.SmartStaminaGuard then
        local staminaPct = getStaminaPercent()
        if staminaPct and staminaPct < 5 then
            return false
        end
    end
    return true
end

-- Always fires plain light attack (nil args); never sends { IsHeavy = true }
local function fireM1Punch()
    if not TryPunch or not isCombatActive() then return false end
    local now = os.clock()
    local previousAttempt = lastPunchAttempt
    local previousScriptPunch = DashState and DashState.m1LastScriptPunchClk
    lastPunchAttempt = now
    if DashState then DashState.m1LastScriptPunchClk = now end
    local ok, failure = pcall(function()
        TryPunch:Fire()
    end)
    if not ok then
        if lastPunchAttempt == now then lastPunchAttempt = previousAttempt end
        if DashState and DashState.m1LastScriptPunchClk == now then
            DashState.m1LastScriptPunchClk = previousScriptPunch
        end
        warn("[RZO HUB] Punch dispatch failed:", failure)
    end
    return ok
end

local function canExecuteDodge()
    if not isCombatActive() then return false end
    if DashState and DashState.isUltSuppressed and DashState.isUltSuppressed() then
        return false
    end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then
        return false
    end
    if DashState and DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true then
        return false
    end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then
        return false
    end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then
        return false
    end
    if Config.SmartStaminaGuard then
        local staminaPct = getStaminaPercent()
        if staminaPct and staminaPct < Config.MinStaminaToDodge then
            return false
        end
    end
    return true
end

-- Combo-Synced Multi-Device M1 Chain (PC Mouse, Android/Mobile Light Button, Gamepad)
function DashState.cancelM1HoldArm()
    DashState.m1HoldArmGen = DashState.m1HoldArmGen + 1
    DashState.m1ArmTouch, DashState.m1ArmGamepad, DashState.m1ArmMouse = nil, nil, false
    if DashState.m1HoldArmThread then
        Session:Cancel(DashState.m1HoldArmThread)
        DashState.m1HoldArmThread = nil
    end
end

local function stopPerfectPunchChain()
    isHoldingM1 = false
    punchLoopGeneration = punchLoopGeneration + 1
    if DashState then
        DashState.m1MouseHeld = false
        DashState.m1HeldTouch = nil
        DashState.m1HeldGamepad = nil
        if DashState.cancelM1HoldArm then DashState.cancelM1HoldArm() end
    end
end

function DashState.pauseCombat()
    cancelPendingDodge()
    DashState.pendingFeintCounter = nil
    stopPerfectPunchChain()
    isHoldingM2 = false
    activeSpoofVector = nil
    DashState.m1HeavyTouch = nil
    table.clear(DashState.m1ActiveTouches)
    table.clear(DashState.m1ActiveGamepads)
end

function DashState.isM1HoldDead()
    if DashState.m1MouseHeld then
        local okDown, down = pcall(function()
            return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
        end)
        if okDown and not down then
            return true
        end
    end
    if DashState.m1HeldTouch then
        local st = DashState.m1HeldTouch.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            return true
        end
    end
    if DashState.m1HeldGamepad then
        local st = DashState.m1HeldGamepad.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            return true
        end
    end
    return false
end

function DashState.isSwingNearComboReady()
    if not myChar or type(myChar.FindFirstChildOfClass) ~= "function" then return false end
    local hum = myChar:FindFirstChildOfClass("Humanoid")
    local anim = hum and (hum:FindFirstChildOfClass("Animator") or hum)
    if not anim or type(anim.GetPlayingAnimationTracks) ~= "function" then return false end
    for _, track in ipairs(anim:GetPlayingAnimationTracks()) do
        if DashState.isActionTrack and DashState.isActionTrack(track) then
            local len = tonumber(track.Length) or 0
            local pos = tonumber(track.TimePosition) or 0
            if len > 0.08 and (pos / len) >= DashState.CHAIN_ANIM_READY_RATIO then
                return true
            end
        end
    end
    return false
end

local function canPerfectPunchNow()
    if DashState and DashState.isM1HoldDead and DashState.isM1HoldDead() then
        stopPerfectPunchChain()
        return false
    end
    if not isCombatActive() or not Config.PerfectPunch or not isHoldingM1 then
        return false
    end
    if DashState and DashState.isUltSuppressed and DashState.isUltSuppressed() then
        return false
    end
    if activeDodgeThread ~= nil then
        return false
    end
    if isHoldingM2 and DashState and DashState.m1HeavyTouch then
        local st = DashState.m1HeavyTouch.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            DashState.m1HeavyTouch = nil
            isHoldingM2 = false
        end
    end
    local m2Lock = (DashState and DashState.LOCAL_M2_LOCKOUT_SEC) or 0.70
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < m2Lock then
        return false
    end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return false end
    if DashState and DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true then return false end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return false end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then return false end
    if cachedBlockingObj and cachedBlockingObj.Parent and cachedBlockingObj.Value == true then return false end
    if Config.SmartStaminaGuard then
        local staminaPct = getStaminaPercent()
        if staminaPct and staminaPct < 8 then
            return false
        end
    end
    return true
end

local function tryChainPunch()
    if not canPerfectPunchNow() then return end
    local userDelaySec = math.clamp(Config.PerfectPunchDelayMs, 0, 1.0) / 1000
    local now = os.clock()
    local attackingNow = cachedAttackingObj and cachedAttackingObj.Parent and cachedAttackingObj.Value == true
    local idleMin = (DashState and DashState.CHAIN_IDLE_MIN_SEC) or 0.042
    local swingBuf = (DashState and DashState.CHAIN_SWING_BUF_SEC) or 0.075
    local minInterval
    if not attackingNow then
        minInterval = math.max(idleMin, userDelaySec)
    elseif DashState and DashState.isSwingNearComboReady and DashState.isSwingNearComboReady() then
        minInterval = math.max(idleMin, userDelaySec)
    else
        minInterval = math.max(swingBuf, userDelaySec + 0.05)
    end
    if (now - lastSpamClock) < minInterval then
        return
    end
    lastSpamClock = now
    fireM1Punch()
end

local function startPerfectPunchLoop()
    punchLoopGeneration = punchLoopGeneration + 1
    local gen = punchLoopGeneration
    Session:Spawn(function()
        while isRunning and isHoldingM1 and Config.PerfectPunch and gen == punchLoopGeneration do
            local chainDelaySec = math.clamp(Config.PerfectPunchDelayMs, 0, 1.0) / 1000
            if chainDelaySec > 0 then
                task.wait(chainDelaySec)
            else
                task.wait()
            end
            if gen ~= punchLoopGeneration or not isHoldingM1 or not Config.PerfectPunch then
                break
            end
            tryChainPunch()
        end
    end)
end

local function syncOpponentStyle()
    if cachedOppName == "" or not States then
        cachedOppStyleLower = ""
        return "N/A"
    end
    local oppState = States:FindFirstChild(cachedOppName)
    local oppStyle = oppState and oppState:FindFirstChild("PlayerData") and oppState.PlayerData:FindFirstChild("Style")
    local styleName = (oppStyle and oppStyle.Value and tostring(oppStyle.Value)) or "N/A"
    cachedOppStyleLower = (styleName ~= "N/A" and styleName ~= "") and styleName:lower() or ""
    return styleName
end

local function refreshOpponentCache()
    local occupied = myState and myState.Parent and myState:FindFirstChild("Occupied")
    local lockedValue = occupied and occupied:FindFirstChild("LockedOn")
    local locked = lockedValue and lockedValue.Value
    if locked and not locked.Parent then locked = nil end
    if locked ~= cachedOpponent then
        cancelPendingDodge()
        if DashState then DashState.pendingFeintCounter = nil end
        stopPerfectPunchChain()
        activeSpoofVector = nil
        cachedOppStyleLower = ""
        if resetMatchVisuals then resetMatchVisuals() end
    end
    if locked then
        if locked ~= cachedOpponent or not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOpponent = locked
            cachedOppName = locked.Name
            cachedOppHrp = locked:FindFirstChild("HumanoidRootPart")
        end
        syncOpponentStyle()
        if DashState and DashState.bindOpponentMonitor then DashState.bindOpponentMonitor(locked) end
    else
        cachedOpponent = nil
        cachedOppName = ""
        cachedOppHrp = nil
        cachedOppStyleLower = ""
        if DashState and DashState.bindOpponentMonitor then DashState.bindOpponentMonitor(nil) end
    end
end

-- =============================================================================
-- 3D FLOOR RANGE BOX (SQUARE) & TELEGRAPH VISUALIZER
-- =============================================================================
DashState.telegraphUntil = 0
DashState.telegraphResetThread = nil

local BOX_BORDER_THICK = 0.24
local BOX_BORDER_HEIGHT = 0.06

local function createRangeCircle()
    local edge = Instance.new("BoxHandleAdornment")
    edge.Name = "RZORangeIndicator"
    local half = Config.AutoDodgeDistance
    if Vector3 then
        edge.Size = Vector3.new(half * 2 + 0.24, 0.06, 0.24)
    end
    edge.Color3 = COLOR_RANGE_OUT
    edge.Transparency = 0.35
    edge.CFrame = CFrame.new(0, -2.8, -half)
    edge.AlwaysOnTop = true
    edge.ZIndex = 5
    edge.Visible = false
    return edge
end
local rangeCircle = createRangeCircle()

function DashState.destroyRangeBoxExtras()
    if not DashState.rangeBoxEdges then return end
    for i, edge in pairs(DashState.rangeBoxEdges) do
        pcall(function() edge:Destroy() end)
        DashState.rangeBoxEdges[i] = nil
    end
end

function DashState.ensureRangeBoxEdges()
    if not DashState.rangeBoxEdges then DashState.rangeBoxEdges = {} end
    for i = 1, 3 do
        local edge = DashState.rangeBoxEdges[i]
        if not edge or not edge.Parent then
            if edge then pcall(function() edge:Destroy() end) end
            local ok, created = pcall(function()
                local b = Instance.new("BoxHandleAdornment")
                b.Name = "RZORangeBoxEdge_" .. tostring(i)
                b.Color3 = rangeCircle and rangeCircle.Color3 or COLOR_RANGE_OUT
                b.Transparency = 0.35
                b.AlwaysOnTop = true
                b.ZIndex = 5
                b.Visible = rangeCircle and rangeCircle.Visible or false
                return b
            end)
            if ok and created then
                DashState.rangeBoxEdges[i] = created
            end
        end
    end
end

function DashState.syncRangeBox(yOffOverride)
    if not rangeCircle then return end
    if type(yOffOverride) == "number" then
        DashState.rangeBoxYOff = yOffOverride
    end
    local yOff = DashState.rangeBoxYOff or -2.8
    local half = Config.AutoDodgeDistance
    local span = half * 2
    pcall(function()
        if Vector3 then
            rangeCircle.Size = Vector3.new(span + BOX_BORDER_THICK, BOX_BORDER_HEIGHT, BOX_BORDER_THICK)
        end
        rangeCircle.CFrame = CFrame.new(0, yOff, -half)
        if myHrp and myHrp.Parent then
            DashState.ensureRangeBoxEdges()
            local south = DashState.rangeBoxEdges[1]
            local west  = DashState.rangeBoxEdges[2]
            local east  = DashState.rangeBoxEdges[3]
            if south then
                if Vector3 then south.Size = Vector3.new(span + BOX_BORDER_THICK, BOX_BORDER_HEIGHT, BOX_BORDER_THICK) end
                south.CFrame = CFrame.new(0, yOff, half)
                south.Adornee = myHrp
                south.Parent = myHrp
            end
            if west then
                if Vector3 then west.Size = Vector3.new(BOX_BORDER_THICK, BOX_BORDER_HEIGHT, span) end
                west.CFrame = CFrame.new(-half, yOff, 0)
                west.Adornee = myHrp
                west.Parent = myHrp
            end
            if east then
                if Vector3 then east.Size = Vector3.new(BOX_BORDER_THICK, BOX_BORDER_HEIGHT, span) end
                east.CFrame = CFrame.new(half, yOff, 0)
                east.Adornee = myHrp
                east.Parent = myHrp
            end
        end
    end)
end

function DashState.setRangeBoxVisible(visible)
    local vis = visible and true or false
    if rangeCircle and rangeCircle.Visible ~= vis then
        rangeCircle.Visible = vis
    end
    if DashState.rangeBoxEdges then
        for _, edge in pairs(DashState.rangeBoxEdges) do
            pcall(function()
                if edge.Visible ~= vis then edge.Visible = vis end
            end)
        end
    end
end

function DashState.setRangeBoxColor(color)
    if rangeCircle and rangeCircle.Color3 ~= color then
        rangeCircle.Color3 = color
    end
    if DashState.rangeBoxEdges then
        for _, edge in pairs(DashState.rangeBoxEdges) do
            pcall(function()
                if edge.Color3 ~= color then edge.Color3 = color end
            end)
        end
    end
end

Session:Add(function()
    DashState.destroyRangeBoxExtras()
    if rangeCircle then rangeCircle:Destroy(); rangeCircle = nil end
end)

-- Dynamic R6 / R15 & Ground-Raycast Y offset so the 3D floor box sits flush on arena floor
function DashState.syncFloorRingOffset()
    if not rangeCircle or not myHrp or not myHrp.Parent then return end
    pcall(function()
        local yOff = -2.8
        local hum = myChar and type(myChar.FindFirstChildOfClass) == "function" and myChar:FindFirstChildOfClass("Humanoid")
        if hum and type(hum.HipHeight) == "number" then
            local hrpHalf = (myHrp.Size and type(myHrp.Size.Y) == "number") and (myHrp.Size.Y * 0.5) or 1.0
            local rigFloor = -(hum.HipHeight + hrpHalf)
            if hum.RigType == Enum.HumanoidRigType.R6 and hum.HipHeight == 0 then
                rigFloor = -2.95
            end
            yOff = math.clamp(rigFloor + 0.05, -6.0, -1.2)
        end
        if type(Workspace.Raycast) == "function" and RaycastParams and myHrp.Position then
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            local excluded = {}
            if myChar then table.insert(excluded, myChar) end
            if cachedOpponent then table.insert(excluded, cachedOpponent) end
            params.FilterDescendantsInstances = excluded
            local hit = Workspace:Raycast(myHrp.Position, Vector3.new(0, -9, 0), params)
            if hit and hit.Position then
                local rayOff = (hit.Position.Y - myHrp.Position.Y) + 0.05
                if rayOff >= -7.5 and rayOff <= -0.8 then
                    yOff = rayOff
                end
            end
        end
        DashState.syncRangeBox(yOff)
    end)
end

local function updateRangeCircleColor(currentDist)
    if not Config.ShowRangeCircle or not myHrp or not cachedOpponent then
        DashState.setRangeBoxVisible(false)
        return
    end
    if DashState and DashState.syncFloorRingOffset then
        DashState.syncFloorRingOffset()
    end
    DashState.setRangeBoxVisible(true)
    if os.clock() < (DashState.telegraphUntil or 0) then
        return
    end
    local dist = currentDist
    if dist == nil and cachedOppHrp and cachedOppHrp.Parent then
        dist = getHorizontalDistance(myHrp.Position, cachedOppHrp.Position, myHrp.CFrame)
    end
    local targetColor = (dist and dist <= Config.AutoDodgeDistance) and COLOR_RANGE_IN or COLOR_RANGE_OUT
    DashState.setRangeBoxColor(targetColor)
end

local function flashAttackTelegraph(color, duration)
    if not Config.ShowRangeCircle or not Config.AttackTelegraph or not myHrp then
        return
    end
    DashState.telegraphUntil = os.clock() + duration
    DashState.setRangeBoxVisible(true)
    DashState.setRangeBoxColor(color)
    if DashState.telegraphResetThread then
        Session:Cancel(DashState.telegraphResetThread)
    end
    DashState.telegraphResetThread = Session:Delay(duration, function()
        DashState.telegraphResetThread = nil
        if isRunning and os.clock() >= (DashState.telegraphUntil or 0) then
            updateRangeCircleColor()
        end
    end)
end

local function setupRangeCircleAdornee()
    if not myHrp or not myHrp.Parent then return end
    local function attach()
        local half = Config.AutoDodgeDistance
        if Vector3 then
            rangeCircle.Size = Vector3.new(half * 2 + 0.24, 0.06, 0.24)
        end
        rangeCircle.CFrame = CFrame.new(0, (DashState and DashState.rangeBoxYOff) or -2.8, -half)
        rangeCircle.Adornee = myHrp
        rangeCircle.Parent = myHrp
        if DashState and DashState.syncRangeBox then
            DashState.syncRangeBox()
        end
    end
    if not pcall(attach) then
        -- Destroyed children cannot be reparented after their character is removed.
        if DashState and DashState.destroyRangeBoxExtras then DashState.destroyRangeBoxExtras() end
        pcall(function() rangeCircle:Destroy() end)
        rangeCircle = createRangeCircle()
        attach()
    end
end
setupRangeCircleAdornee()

-- Slip-Dash Execution (keeps spoof alive briefly for Deferred SignalBehavior)
local spoofToken = 0
local function clearSpoofIfMatch(token)
    if token == spoofToken then
        activeSpoofVector = nil
    end
end

local function executeSlipDash(targetDirection)
    if not TryDash or not isCombatActive() then return false end
    spoofToken = spoofToken + 1
    local token = spoofToken
    activeSpoofVector = targetDirection
    local ok, failure = pcall(function() TryDash:Fire() end)
    if not ok then
        clearSpoofIfMatch(token)
        warn("[RZO HUB] Dash dispatch failed:", failure)
        return false
    end
    Session:Delay(0.05, clearSpoofIfMatch, token)
    return true
end

resetMatchVisuals = function()
    spoofToken = spoofToken + 1
    activeSpoofVector = nil
    DashState.telegraphUntil = 0
    if DashState.telegraphResetThread then Session:Cancel(DashState.telegraphResetThread); DashState.telegraphResetThread = nil end
    if DashState and DashState.setRangeBoxVisible then
        DashState.setRangeBoxVisible(false)
        DashState.setRangeBoxColor(COLOR_RANGE_OUT)
    elseif rangeCircle then
        rangeCircle.Visible = false
        rangeCircle.Color3 = COLOR_RANGE_OUT
    end
end

function DashState.detectAttackHand(oppChar): string?
    if not oppChar then return nil end
    if type(oppChar.GetAttribute) == "function" then
        for _, attrName in ipairs({ "AttackingHand", "PunchHand", "Hand" }) do
            local v = oppChar:GetAttribute(attrName)
            if v ~= nil then
                return string.lower(tostring(v))
            end
        end
    end
    local oppState = States and oppChar.Name and States:FindFirstChild(oppChar.Name)
    local oppOcc = oppState and oppState:FindFirstChild("Occupied")
    local handVal = oppOcc and oppOcc:FindFirstChild("AttackingHand")
    if handVal and handVal.Value ~= nil then
        return string.lower(tostring(handVal.Value))
    end
    local oppHum = type(oppChar.FindFirstChildOfClass) == "function" and oppChar:FindFirstChildOfClass("Humanoid")
    local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
    if oppAnim and type(oppAnim.GetPlayingAnimationTracks) == "function" then
        for _, track in ipairs(oppAnim:GetPlayingAnimationTracks()) do
            if track.IsPlaying and track.Name then
                local lname = track.Name:lower()
                if string.find(lname, "left", 1, true) then return "left" end
                if string.find(lname, "right", 1, true) then return "right" end
            end
        end
    end
    return nil
end

function DashState.reset()
    if DashState.bindOpponentMonitor then DashState.bindOpponentMonitor(nil) end
    DashState.pendingDodge = nil
    DashState.pendingFeintCounter = nil
    DashState.lastDashClk = 0
    DashState.lastHitClk = 0
    DashState.lastFeintClk = 0
    DashState.lastFeintCounterClk = 0
    DashState.lastFeintChar = nil
    DashState.lastDispatchedToken = -1
    DashState.lastPktSig = ""
    DashState.lastPktClk = 0
    DashState.attackSeq = (DashState.attackSeq or 0) + 1
    DashState.lastAtkClk = 0
    DashState.lastAtkHeavy = nil
    DashState.lastAtkChar = nil
    DashState.lastAtkLanded = false
    DashState.lastAtkRawStr = nil
    DashState.lastAtkTrackId = nil
    DashState.oppAttackDroppedClk = 0
    DashState.hitstunObj = nil
    DashState.localStunActive = false
    DashState.oppPassiveUltChar = nil
    DashState.oppPassiveUltUntil = 0
    DashState.localUltActive = false
    DashState.localUltUntil = 0
end

function DashState.isEnemyPassiveUltActive(attackerChar, oppOccupied)
    if not Config.UltSafeLogic or not attackerChar then return false end
    if DashState.oppPassiveUltChar == attackerChar and os.clock() < DashState.oppPassiveUltUntil then
        return true
    end
    if type(attackerChar.GetAttribute) == "function" then
        for _, attr in ipairs({ "WhiteAshUlt", "PassiveUlt", "CounterUlt" }) do
            if attackerChar:GetAttribute(attr) == true then return true end
        end
        if PASSIVE_ULT_STYLES[cachedOppStyleLower] and attackerChar:GetAttribute("UltimateActive") == true then
            return true
        end
    end
    if oppOccupied and type(oppOccupied.FindFirstChild) == "function" then
        for _, childName in ipairs({ "WhiteAshUlt", "PassiveUlt", "CounterUlt" }) do
            local c = oppOccupied:FindFirstChild(childName)
            if c and c.Value == true then return true end
        end
        if PASSIVE_ULT_STYLES[cachedOppStyleLower] then
            for _, childName in ipairs({ "Ultimate", "UsingUltimate", "InUltimate", "UltActive" }) do
                local c = oppOccupied:FindFirstChild(childName)
                if c and c.Value == true then return true end
            end
        end
    end
    return false
end

function DashState.isLocalUsingUlt()
    if not Config.UltSafeLogic then return false end
    if DashState.localUltActive then
        if os.clock() < DashState.localUltUntil then
            return true
        end
        DashState.localUltActive = false
    end
    if Occupied and type(Occupied.FindFirstChild) == "function" then
        for _, childName in ipairs({ "Ultimate", "UsingUltimate", "InUltimate", "UltActive", "Cutscene", "InCutscene" }) do
            local c = Occupied:FindFirstChild(childName)
            if c and c.Value == true then return true end
        end
    end
    if myChar and type(myChar.FindFirstChildOfClass) == "function" then
        local hum = myChar:FindFirstChildOfClass("Humanoid")
        local anim = hum and (hum:FindFirstChildOfClass("Animator") or hum)
        if anim and type(anim.GetPlayingAnimationTracks) == "function" then
            for _, track in ipairs(anim:GetPlayingAnimationTracks()) do
                if track.IsPlaying and track.Name then
                    local lname = track.Name:lower()
                    if string.find(lname, "ult", 1, true)
                        or string.find(lname, "cutscene", 1, true)
                        or string.find(lname, "finisher", 1, true)
                    then
                        return true
                    end
                end
            end
        end
    end
    return false
end

function DashState.isUltSuppressed()
    if not Config.UltSafeLogic then return false end
    if DashState.isLocalUsingUlt() then return true end
    if cachedOpponent then
        local oppState = States and cachedOppName ~= "" and States:FindFirstChild(cachedOppName)
        local oppOcc = oppState and oppState:FindFirstChild("Occupied")
        if DashState.isEnemyPassiveUltActive(cachedOpponent, oppOcc) then
            return true
        end
    end
    return false
end

function DashState.onLocalHit()
    DashState.lastHitClk = os.clock()
    DashState.lastAtkLanded = true
    DashState.oppAttackDroppedClk = 0
    DashState.pendingFeintCounter = nil
    DashState.attackSeq = (DashState.attackSeq or 0) + 1
    cancelPendingDodge()
    if stopPerfectPunchChain then stopPerfectPunchChain() end
end

function DashState.onLateHealthDrop()
    local now = os.clock()
    -- If a brand-new attack just began winding up (<0.16s Heavy / <0.08s Light), HealthChanged is
    -- late damage replication from the PREVIOUS hit; do not cancel the new Heavy dodge or feint tracking.
    if DashState.lastAtkChar and DashState.lastAtkChar == cachedOpponent and not DashState.lastAtkLanded then
        local windupAge = now - (DashState.lastAtkClk or 0)
        local minImpact = (DashState.lastAtkHeavy == true) and 0.16 or 0.08
        if windupAge >= 0 and windupAge < minImpact then
            return
        end
    end
    DashState.onLocalHit()
end

function DashState.onLocalStun()
    local active = (cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true)
        or (DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true)
        or (cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true)
    local wasActive = DashState.localStunActive
    DashState.localStunActive = active and true or false
    if active and not wasActive then
        DashState.onLocalHit()
    elseif not active and wasActive then
        if DashState.flushPendingCombatOnReady then
            DashState.flushPendingCombatOnReady()
        end
    end
end

function DashState.bindCharHealth(char)
    DashState.healthBindGeneration = (DashState.healthBindGeneration or 0) + 1
    local generation = DashState.healthBindGeneration
    for _, key in ipairs({"HealthChildAdded", "HealthChildRemoved"}) do
        if Connections[key] then
            Connections[key]:Disconnect()
            Connections[key] = nil
        end
    end
    if DashState.healthConn then
        pcall(function() DashState.healthConn:Disconnect() end)
        DashState.healthConn = nil
    end
    DashState.lastHealth = nil
    if not char or type(char.FindFirstChildOfClass) ~= "function" then return end
    local function onHumanoidChanged(child)
        if not isRunning or myChar ~= char or DashState.healthBindGeneration ~= generation then return end
        if child:IsA("Humanoid") then DashState.bindCharHealth(char) end
    end
    if char.ChildAdded then
        trackConn("HealthChildAdded", char.ChildAdded:Connect(onHumanoidChanged))
    end
    if char.ChildRemoved then
        trackConn("HealthChildRemoved", char.ChildRemoved:Connect(onHumanoidChanged))
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    DashState.lastHealth = tonumber(hum.Health)
    if hum.HealthChanged then
        local conn
        conn = hum.HealthChanged:Connect(function(newHealth)
            if not isRunning or myChar ~= char or DashState.healthConn ~= conn then return end
            local num = tonumber(newHealth)
            if not num then return end
            local prev = DashState.lastHealth
            DashState.lastHealth = num
            if prev and num < (prev - 0.1) then
                if DashState.onLateHealthDrop then
                    DashState.onLateHealthDrop()
                else
                    DashState.onLocalHit()
                end
            end
        end)
        DashState.healthConn = conn
    end
end
DashState.bindCharHealth(myChar)

local function performDirectionalDodge(opponentCharacter)
    local slipDir = "Right"

    if Config.DirectionalDodge then
        local handLower = DashState.detectAttackHand(opponentCharacter)
        if type(handLower) == "string" and string.find(handLower, "left", 1, true) then
            slipDir = "Right"
        else
            slipDir = "Left"
        end
        if cachedReverseInputs then
            slipDir = (slipDir == "Right") and "Left" or "Right"
        end
    end

    return executeSlipDash(slipDir)
end

-- Property Lock Helper (auto-cleans when instance is destroyed)
local function releasePropertyLock(instance, restore)
    local entry = PropertyLocks[instance]
    if not entry then return end
    PropertyLocks[instance] = nil
    pcall(function() entry.changed:Disconnect() end)
    pcall(function() entry.destroying:Disconnect() end)
    if restore then
        local ok, failure = pcall(function()
            if instance.Value == entry.value then instance.Value = entry.original end
        end)
        if not ok then warn("[RZO HUB] Property restore failed:", failure) end
    end
end

local function clearPropertyLocks()
    for inst in pairs(PropertyLocks) do
        releasePropertyLock(inst, true)
    end
end

local function setPropertyLock(instance, value)
    releasePropertyLock(instance, true)
    if value == nil or not instance then return end

    local entry = {original = instance.Value, value = value}
    local changedConn = instance.Changed:Connect(function(newVal)
        if not isRunning or PropertyLocks[instance] ~= entry then return end
        if newVal ~= value then
            entry.original = newVal
            instance.Value = value
        end
    end)
    local destroyingConn = instance.Destroying:Connect(function()
        if PropertyLocks[instance] == entry then
            releasePropertyLock(instance, false)
        end
    end)
    entry.changed, entry.destroying = changedConn, destroyingConn
    PropertyLocks[instance] = entry
    instance.Value = value
end
Session:Add(clearPropertyLocks)

-- Edge-Triggered Ability Energy Refill (one-shot event-driven, zero polling loop, hard anti-bounce stop)
local ABILITY_REFILL_AFTER_HIT_SEC = 0.15
local AbilityState = {
    watchInst = nil,
    changedConn = nil,
    destroyConn = nil,
    refillThread = nil,
    pendingFireAt = 0,
    selfWrite = false,
    lastVal = nil,
    maxCap = nil,
    lastRefillClk = 0,
    bounceCount = 0,
    loopStopped = false,
    AFTER_USE_SEC = 0.25,
    AFTER_DRAIN_SEC = 0.35,
    BOUNCE_WINDOW_SEC = 0.30,
    MAX_BOUNCE_RETRIES = 1,
}

local function getAbilityMaxCap(inst)
    local maxObj = (CharacterData and findFirstChildByNames(CharacterData, { "MaxAbilityEnergy", "MaxSpecial", "MaxAbility", "MaxFocus" }))
        or (Occupied and findFirstChildByNames(Occupied, { "MaxAbilityEnergy", "MaxSpecial", "MaxAbility", "MaxFocus" }))
    local maxVal = maxObj and tonumber(maxObj.Value)
    if maxVal and maxVal > 0 and maxVal < math.huge then
        if AbilityState.watchInst == inst then AbilityState.maxCap = maxVal end
        return maxVal
    end
    if inst and type(inst.GetAttribute) == "function" then
        local attrMax = tonumber(inst:GetAttribute("Max") or inst:GetAttribute("MaxValue"))
        if attrMax and attrMax > 0 and attrMax < math.huge then
            if AbilityState.watchInst == inst then AbilityState.maxCap = attrMax end
            return attrMax
        end
    end
    local cur = inst and tonumber(inst.Value)
    if cur and (cur ~= cur or math.abs(cur) == math.huge) then cur = nil end
    if AbilityState.watchInst == inst and AbilityState.maxCap then
        -- Auto-upgrade scale if a 0..100 bar was first observed at <= 1.0 and later climbed above 1.05
        if cur and cur > AbilityState.maxCap then
            AbilityState.maxCap = (cur <= 100) and 100 or cur
        elseif AbilityState.maxCap == 1.0 and cur and cur > 1.05 then
            AbilityState.maxCap = 100
        end
        return AbilityState.maxCap
    end
    if cur and cur > 0 and cur <= 1.0 then
        return 1.0
    end
    if cur and cur > 100 then
        return cur
    end
    return 100
end

local function cancelAbilityRefillTimer()
    AbilityState.pendingFireAt = 0
    if AbilityState.refillThread then
        Session:Cancel(AbilityState.refillThread)
        AbilityState.refillThread = nil
    end
end

local function cleanupAbilityWatcher()
    cancelAbilityRefillTimer()
    if AbilityState.changedConn then
        pcall(function() AbilityState.changedConn:Disconnect() end)
        AbilityState.changedConn = nil
    end
    if AbilityState.destroyConn then
        pcall(function() AbilityState.destroyConn:Disconnect() end)
        AbilityState.destroyConn = nil
    end
    AbilityState.watchInst = nil
    AbilityState.selfWrite = false
    AbilityState.lastVal = nil
    AbilityState.maxCap = nil
    AbilityState.bounceCount = 0
    AbilityState.loopStopped = false
end

local function refillAbilityOnce(inst)
    AbilityState.refillThread = nil
    AbilityState.pendingFireAt = 0
    if not isRunning or not Config.InfiniteAbility then return end
    if not inst or not inst.Parent or inst ~= AbilityState.watchInst then return end

    local cap = getAbilityMaxCap(inst)
    local cur = tonumber(inst.Value)
    if cur and cur == cur and cur >= cap then
        AbilityState.lastVal = cur
        AbilityState.bounceCount = 0
        AbilityState.loopStopped = false
        return
    end

    AbilityState.selfWrite = true
    pcall(function()
        inst.Value = cap
    end)
    AbilityState.lastVal = tonumber(inst.Value) or cap
    AbilityState.lastRefillClk = os.clock()
    AbilityState.selfWrite = false
end

local function scheduleAbilityRefill(abilityObj, delaySec, replaceExisting)
    if not isRunning or not Config.InfiniteAbility then return end
    if not abilityObj or not abilityObj.Parent or abilityObj ~= AbilityState.watchInst then return end
    local now = os.clock()
    local targetAt = now + delaySec
    if AbilityState.refillThread then
        if not replaceExisting or (AbilityState.pendingFireAt > now and targetAt >= AbilityState.pendingFireAt) then
            return
        end
        Session:Cancel(AbilityState.refillThread)
        AbilityState.refillThread = nil
    end
    AbilityState.pendingFireAt = targetAt
    AbilityState.refillThread = Session:Delay(delaySec, refillAbilityOnce, abilityObj)
end

local function syncAbilityWatcher(abilityObj)
    if not Config.InfiniteAbility or not abilityObj or not abilityObj.Parent then
        cleanupAbilityWatcher()
        return
    end
    local cap = getAbilityMaxCap(abilityObj)
    if AbilityState.watchInst == abilityObj and AbilityState.changedConn then
        if not AbilityState.loopStopped and (tonumber(abilityObj.Value) or cap) < cap then
            scheduleAbilityRefill(abilityObj, ABILITY_REFILL_AFTER_HIT_SEC, false)
        end
        return
    end

    cleanupAbilityWatcher()
    AbilityState.watchInst = abilityObj
    AbilityState.maxCap = cap
    AbilityState.lastVal = tonumber(abilityObj.Value) or cap

    if AbilityState.lastVal < cap then
        refillAbilityOnce(abilityObj)
    end

    AbilityState.changedConn = abilityObj.Changed:Connect(function(rawVal)
        if AbilityState.selfWrite then return end
        if not isRunning or not Config.InfiniteAbility or AbilityState.watchInst ~= abilityObj then return end

        local newNum = tonumber(rawVal)
        if not newNum or newNum ~= newNum or math.abs(newNum) == math.huge then return end

        local prevCap = AbilityState.maxCap
        local targetCap = getAbilityMaxCap(abilityObj)
        local prev = AbilityState.lastVal or newNum
        AbilityState.lastVal = newNum

        if newNum >= targetCap then
            AbilityState.bounceCount = 0
            AbilityState.loopStopped = false
            cancelAbilityRefillTimer()
            return
        end

        local now = os.clock()
        -- Hard anti-loop breaker: if the game/server reverts our write repeatedly, stop immediately instead of looping
        if (now - AbilityState.lastRefillClk) < AbilityState.BOUNCE_WINDOW_SEC then
            AbilityState.bounceCount = AbilityState.bounceCount + 1
            if AbilityState.bounceCount > AbilityState.MAX_BOUNCE_RETRIES then
                AbilityState.loopStopped = true
                cancelAbilityRefillTimer()
                return
            end
            scheduleAbilityRefill(abilityObj, 0.35, false)
            return
        end

        -- While paused by the anti-loop breaker, stay completely quiet until energy reaches 0 (ability finished)
        if AbilityState.loopStopped then
            if newNum <= 0 then
                AbilityState.loopStopped = false
                AbilityState.bounceCount = 0
                scheduleAbilityRefill(abilityObj, AbilityState.AFTER_USE_SEC, true)
            end
            return
        end

        AbilityState.bounceCount = 0
        if newNum <= 0 or (prevCap and targetCap > prevCap) then
            scheduleAbilityRefill(abilityObj, AbilityState.AFTER_USE_SEC, true)
        elseif newNum < prev then
            scheduleAbilityRefill(abilityObj, AbilityState.AFTER_DRAIN_SEC, false)
        end
    end)

    AbilityState.destroyConn = abilityObj.Destroying:Connect(function()
        if AbilityState.watchInst == abilityObj then
            cleanupAbilityWatcher()
        end
    end)
end

-- Event-Driven Camera Override (zero per-frame polling, zero FOV jitter)
Session:Add(cleanupAbilityWatcher)
local function findAbilityEnergyObj()
    return findFirstChildByNames(CharacterData, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter", "Ability", "Special" })
        or findFirstChildByNames(Occupied, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter" })
        or findFirstChildByNames(myState, { "AbilityEnergy" })
end
local settingFOV = false
local settingZoom = false
local originalFOV, appliedFOV = nil, nil
local originalZoomDistance = LocalPlayer.CameraMaxZoomDistance
local lastAppliedZoom = nil

local function releaseFOV()
    local original, applied = originalFOV, appliedFOV
    originalFOV, appliedFOV = nil, nil
    if CurrentCamera and applied ~= nil and CurrentCamera.FieldOfView == applied then
        settingFOV = true
        local ok, err = pcall(function() CurrentCamera.FieldOfView = original end)
        settingFOV = false
        if not ok then warn("[RZO HUB] Cannot restore FOV:", err) end
    end
end

local function updateFOV()
    if not isRunning or settingFOV or not CurrentCamera then return end
    if not Config.EnableFOV then releaseFOV(); return end
    local current = CurrentCamera.FieldOfView
    if current == Config.FieldOfView then return end
    if current ~= appliedFOV then originalFOV = current end
    settingFOV = true
    local ok, err = pcall(function() CurrentCamera.FieldOfView = Config.FieldOfView end)
    settingFOV = false
    if ok then appliedFOV = CurrentCamera.FieldOfView else warn("[RZO HUB] Cannot set FOV:", err) end
end

local function updateZoom()
    if not isRunning or settingZoom then return end
    local current = LocalPlayer.CameraMaxZoomDistance
    local minZoom = tonumber(LocalPlayer.CameraMinZoomDistance) or 0.5
    local desired = math.max(Config.CameraDistance, minZoom)
    if current == desired then return end
    if current ~= lastAppliedZoom then originalZoomDistance = current end
    settingZoom = true
    local ok, err = pcall(function() LocalPlayer.CameraMaxZoomDistance = desired end)
    settingZoom = false
    if ok then lastAppliedZoom = LocalPlayer.CameraMaxZoomDistance else warn("[RZO HUB] Cannot set zoom:", err) end
end

local function applyCameraSettings()
    if not isRunning then return end
    local cam = Workspace.CurrentCamera
    if cam ~= CurrentCamera then
        if Connections.FOVLock then
            Connections.FOVLock:Disconnect()
            Connections.FOVLock = nil
        end
        releaseFOV()
        CurrentCamera = cam
    end
    if cam and not Connections.FOVLock then
        trackConn("FOVLock", cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
            if cam == Workspace.CurrentCamera then updateFOV() end
        end))
    end
    updateFOV()
    updateZoom()
end

local function restoreCameraSettings()
    releaseFOV()
    settingZoom = true
    pcall(function()
        if lastAppliedZoom ~= nil and LocalPlayer.CameraMaxZoomDistance == lastAppliedZoom then
            LocalPlayer.CameraMaxZoomDistance = originalZoomDistance
        end
    end)
    settingZoom = false
end

Session:Add(restoreCameraSettings)
trackConn("CameraChanged", Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(applyCameraSettings))
trackConn("ZoomLock", LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(updateZoom))
pcall(function()
    trackConn("ZoomMinimum", LocalPlayer:GetPropertyChangedSignal("CameraMinZoomDistance"):Connect(updateZoom))
end)

applyCameraSettings()

-- =============================================================================
-- CASCADE UI CATEGORIES, TABS & BUILDER HELPERS
-- =============================================================================
;(function()
local function Icon(...)
    for _, name in ipairs({ ... }) do
        if Cascade.Symbols and Cascade.Symbols[name] then
            return Cascade.Symbols[name]
        end
    end
    return Cascade.Symbols and Cascade.Symbols["boltFill"]
end

local UBGCategory = Cascade.Components.Section(Window, {
    Title = "UBG",
    Disclosure = false,
})

local CombatTab = UBGCategory:Tab({
    Title = "Combat",
    Icon = Icon("boltFill", "flameFill"),
})

local TimingTab = UBGCategory:Tab({
    Title = "Timing",
    Icon = Icon("timer", "gauge", "boltFill"),
})

local VisualsTab = UBGCategory:Tab({
    Title = "Visuals",
    Icon = Icon("eyeFill", "eye"),
})

local BlatantTab = UBGCategory:Tab({
    Title = "Blatant",
    Icon = Icon("flameFill", "exclamationmarkTriangleFill"),
})

local ConfigCategory = Cascade.Components.Section(Window, {
    Title = "System",
    Disclosure = false,
})

local SettingsTab = ConfigCategory:Tab({
    Title = "Settings",
    Icon = Icon("gearshapeFill", "sliderHorizontal3"),
})

-- Shared UI Control Helpers (avoids duplicated widget boilerplate & keeps sync clean)
local ControlSyncList = {}

local function addToggle(form, title, subtitle, configKey, onChanged)
    local row = form:Row()
    row:Left():TitleStack({ Title = title, Subtitle = subtitle })
    local ctrl = row:Right():Toggle({
        Value = Config[configKey],
        ValueChanged = function(control, v)
            if not isRunning or control.Value ~= v then return end
            local b = v and true or false
            if Config[configKey] == b then return end
            Config[configKey] = b
            if onChanged then onChanged(b) end
            if configKey == "AutoSave" and not b then
                local ok, failure = saveConfigToDisk()
                if not ok then warn("[RZO HUB] Cannot persist Auto-Save preference:", failure) end
            elseif Config.AutoSave then
                scheduleSaveConfig()
            end
        end,
    })
    local handle = {
        Set = function(val)
            pcall(function() ctrl.Value = val and true or false end)
        end,
    }
    ControlSyncList[configKey] = handle
    return handle
end

local function addSlider(form, baseTitle, subtitle, minVal, maxVal, step, fmt, configKey, onChanged)
    local row = form:Row()
    local stack = row:Left():TitleStack({
        Title = string.format("%s (" .. fmt .. ")", baseTitle, Config[configKey]),
        Subtitle = subtitle,
    })
    local ctrl = row:Right():Slider({
        Minimum = minVal,
        Maximum = maxVal,
        Value = Config[configKey],
        ValueChanged = function(control, raw)
            if not isRunning or control.Value ~= raw or Config[configKey] == raw then return end
            local snapped = math.floor((tonumber(raw) or minVal) / step + 0.5) * step
            local clamped = math.clamp(tonumber(string.format("%.3f", snapped)) or minVal, minVal, maxVal)
            if Config[configKey] == clamped then return end
            Config[configKey] = clamped
            pcall(function()
                stack.Title = string.format("%s (" .. fmt .. ")", baseTitle, clamped)
            end)
            if onChanged then onChanged(clamped) end
            if Config.AutoSave then scheduleSaveConfig() end
        end,
    })
    local handle = {
        Set = function(val)
            local clamped = math.clamp(tonumber(val) or minVal, minVal, maxVal)
            pcall(function()
                ctrl.Value = clamped
                stack.Title = string.format("%s (" .. fmt .. ")", baseTitle, clamped)
            end)
        end,
    }
    ControlSyncList[configKey] = handle
    return handle
end

local function addButton(form, title, subtitle, btnLabel, fn)
    local row = form:Row()
    row:Left():TitleStack({ Title = title, Subtitle = subtitle })
    local lastClick = 0
    return row:Right():Button({
        Label = btnLabel,
        State = "Primary",
        Pushed = function()
            if not isRunning then return end
            if os.clock() - lastClick < 0.25 then return end
            lastClick = os.clock()
            Session:Spawn(fn)
        end,
    })
end

-- =============================================================================
-- TAB 1: COMBAT (TELEMETRY, ASSISTANCE, RANGES)
-- =============================================================================
local LblOpponent, LblDistance, LblStyles, LblNetwork, LblState
do
local TelemetryForm = CombatTab:PageSection({
    Title = "Live Match Telemetry",
    Subtitle = "Real-time opponent tracking, range gate & network diagnostics.",
}):Form()

local function makeTelemetryRow(title)
    local row = TelemetryForm:Row()
    row:Left():TitleStack({ Title = title })
    return row:Right():Label({ Text = "N/A" })
end

LblOpponent = makeTelemetryRow("Opponent")
LblDistance = makeTelemetryRow("Distance & Gate")
LblStyles   = makeTelemetryRow("Styles (You / Opp)")
LblNetwork  = makeTelemetryRow("Ping & M2 Target")
LblState    = makeTelemetryRow("Stamina & Reverse")
end

DashState.tel = { opp = "", dist = "", styles = "", net = "", state = "" }

local function setLabelIfChanged(lbl, prev, text)
    if text ~= prev then
        local ok = pcall(function() lbl.Text = text end)
        if ok then return text end
    end
    return prev
end

updateTelemetryUI = function()
    if not isRunning then return end
    refreshOpponentCache()
    refreshPingCache()

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
    end
    if myHrp and (rangeCircle.Adornee ~= myHrp or rangeCircle.Parent ~= myHrp) then
        setupRangeCircleAdornee()
    end

    local tel = DashState.tel
    local statsSuffix = string.format(" | D:%d C:%d F:%d", DashState.statDodges, DashState.statCounters, DashState.statFeints)
    local ultBadge = (DashState.isUltSuppressed and DashState.isUltSuppressed()) and " [ULT SAFE]" or ""

    if not cachedOpponent then
        if rangeCircle.Visible and os.clock() >= (DashState.telegraphUntil or 0) then
            DashState.setRangeBoxVisible(false)
        end
        if not isMenuOpen then return end

        local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
        local pingText = formatPingTelemetry()
        local staminaPct = getStaminaPercent()
        local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
        local guardText = (cachedBlockObj and cachedBlockObj.Parent)
            and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
            or ""
        local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"

        tel.opp    = setLabelIfChanged(LblOpponent, tel.opp, (States and "None" or "Waiting for arena...") .. ultBadge)
        tel.dist   = setLabelIfChanged(LblDistance, tel.dist, (States and "Out of Range" or "Remotes Pending") .. statsSuffix)
        tel.styles = setLabelIfChanged(LblStyles, tel.styles, myStyleName .. " / N/A")
        tel.net    = setLabelIfChanged(LblNetwork, tel.net, string.format("%s | M2 %.2fs", pingText, getEffectiveDelay(Config.M2Delay, true)))
        tel.state  = setLabelIfChanged(LblState, tel.state, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
        return
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
    end

    local currentDist = (cachedOppHrp and myHrp) and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position, myHrp.CFrame) or nil
    updateRangeCircleColor(currentDist)
    local oppStyleName = syncOpponentStyle()
    if not isMenuOpen then return end

    local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
    local pingText = formatPingTelemetry()
    local staminaPct = getStaminaPercent()
    local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
    local guardText = (cachedBlockObj and cachedBlockObj.Parent)
        and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
        or ""

    local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
    local distText = roundedDist and string.format("%.1f studs (%s)%s", roundedDist, (currentDist <= Config.AutoDodgeDistance) and "IN" or "OUT", statsSuffix) or ("N/A" .. statsSuffix)

    local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"
    local myShort = DashState.stylesModule[myStyleName] and DashState.stylesModule[myStyleName].ShortName
    local oppShort = DashState.stylesModule[oppStyleName] and DashState.stylesModule[oppStyleName].ShortName
    local myLabel = (myShort and myShort ~= "" and myShort ~= myStyleName)
        and string.format("%s (%s)", myStyleName, myShort) or myStyleName
    local oppLabel = (oppShort and oppShort ~= "" and oppShort ~= oppStyleName)
        and string.format("%s (%s)", oppStyleName, oppShort) or oppStyleName

    local m2Eff = getEffectiveDelay(Config.M2Delay, true)

    tel.opp    = setLabelIfChanged(LblOpponent, tel.opp, cachedOppName .. ultBadge)
    tel.dist   = setLabelIfChanged(LblDistance, tel.dist, distText)
    tel.styles = setLabelIfChanged(LblStyles, tel.styles, myLabel .. " / " .. oppLabel)
    tel.net    = setLabelIfChanged(LblNetwork, tel.net, string.format("%s | M2 %.2fs", pingText, m2Eff))
    tel.state  = setLabelIfChanged(LblState, tel.state, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
end

Session:Spawn(function()
    while isRunning and Session.active do
        pcall(updateTelemetryUI)
        task.wait(0.75)
    end
end)

do
local CombatForm = CombatTab:PageSection({
    Title = "Combat Assistance",
    Subtitle = "Core evasion, counter-punch, and M1 chain systems.",
}):Form()

addToggle(CombatForm, "Auto Dodge", "Automatically slip-dashes incoming light, heavy & ultimate attacks.", "AutoDodge")
addToggle(CombatForm, "Directional Dodge", "Slips opposite to the opponent's attacking fist.", "DirectionalDodge")
addToggle(CombatForm, "Anti-Feint", "Cancels pending dodge and counters enemy feints with M1.", "AntiFeint")
addToggle(CombatForm, "Auto Counter M2", "Throws a fast M1 counter on non-ultimate heavy startup.", "AutoCounter")
addToggle(CombatForm, "Spam M1 Chain", "Hold Light (Mobile) or M1 (PC/Gamepad) for combo-synced M1 chain.", "PerfectPunch", function(v)
    if not v then stopPerfectPunchChain() end
end)
addToggle(CombatForm, "White Ash & Ult Safe", "No dash/punch vs Enemy White Ash Ult; pauses automation during your Ult.", "UltSafeLogic")
addToggle(CombatForm, "Smart Stamina Guard", "Skips Auto Dodge when stamina drops below threshold.", "SmartStaminaGuard")
addSlider(CombatForm, "Min Dodge Stamina", "Minimum stamina % required for Auto Dodge.", 0, 50, 1, "%.0f%%", "MinStaminaToDodge")

local RangeForm = CombatTab:PageSection({
    Title = "Activation Range (Square Box)",
    Subtitle = "Unified square box shared across Auto Dodge, Anti-Feint, Counter M2 & 3D floor box.",
}):Form()

addToggle(RangeForm, "Enforce Distance Gate", "Only trigger combat modules inside configured square box range.", "EnforceDistance")
addSlider(RangeForm, "Combat Box Range (Dodge / Feint / Counter)", "Half-size of square detection box (front, back & sides).", 1.0, 15.0, 0.1, "%.1f", "AutoDodgeDistance", function(v)
    Config.AntiFeintDistance = v
    Config.AutoCounterDistance = v
    DashState.syncRangeBox()
    updateRangeCircleColor()
end)
end

-- =============================================================================
-- TAB 2: TIMING (ADAPTIVE INTELLIGENCE, DELAYS, PRESETS)
-- =============================================================================
do
local SmartTimingForm = TimingTab:PageSection({
    Title = "Adaptive Timing",
    Subtitle = "Dynamic compensation for server ping and opponent style speed.",
}):Form()

addToggle(SmartTimingForm, "Ping-Adaptive Timing", "Subtracts excess server latency from dodge reaction waits.", "PingAdaptive")
addToggle(SmartTimingForm, "Smart M2 Style Timing", "Auto-scales heavy delay for fast vs slow opponent styles.", "SmartM2StyleOffset")
addToggle(SmartTimingForm, "Detect Held Heavy (Slugger)", "Waits for charged/held M2 release instead of dodging early.", "DetectHeldHeavy")

local DelaysForm = TimingTab:PageSection({
    Title = "Delay Calibration",
    Subtitle = "Fine-tune reaction windows and Perfect Punch cadence.",
}):Form()

addSlider(DelaysForm, "M1 Dodge Delay", "Light attack dodge compensation (seconds).", 0.05, 0.60, 0.01, "%.2fs", "M1Delay")
addSlider(DelaysForm, "M2 Dodge Delay", "Base heavy attack windup delay (seconds).", 0.10, 1.00, 0.01, "%.2fs", "M2Delay")
addSlider(DelaysForm, "Held Heavy Release", "Delay after charged M2 (Slugger) release (seconds).", 0.04, 0.40, 0.01, "%.2fs", "HeavyReleaseDelay")
addSlider(DelaysForm, "Ultimate Dodge Delay", "Ultimate startup dodge delay (seconds).", 0.05, 0.60, 0.01, "%.2fs", "UltDelay")
addSlider(DelaysForm, "Spam M1 Delay", "Interval between spammed M1 punches (0.0 - 1.0 ms).", 0.0, 1.0, 0.1, "%.1fms", "PerfectPunchDelayMs")

local PresetsForm = TimingTab:PageSection({
    Title = "Combat Presets",
    Subtitle = "One-click profiles for timings and activation ranges.",
}):Form()

local function applyCombatPreset(label, m1, m2, heavyRel, ult, combatDist)
    Config.M1Delay = m1
    Config.M2Delay = m2
    Config.HeavyReleaseDelay = heavyRel
    Config.UltDelay = ult
    Config.AutoDodgeDistance = combatDist
    Config.AntiFeintDistance = combatDist
    Config.AutoCounterDistance = combatDist
    Config.EnforceDistance = true
    DashState.syncRangeBox()

    ControlSyncList.M1Delay.Set(m1)
    ControlSyncList.M2Delay.Set(m2)
    ControlSyncList.HeavyReleaseDelay.Set(heavyRel)
    ControlSyncList.UltDelay.Set(ult)
    ControlSyncList.AutoDodgeDistance.Set(combatDist)
    ControlSyncList.EnforceDistance.Set(true)

    updateRangeCircleColor()
    if updateTelemetryUI then updateTelemetryUI() end
    if Config.AutoSave then scheduleSaveConfig() end
    notifyUser("Preset Applied", label .. " active.")
end

addButton(PresetsForm, "Safe / Legit", "M1 0.28s | M2 0.42s | Hold 0.14s | Ult 0.34s | Range 7.5", "Apply", function()
    applyCombatPreset("Safe / Legit", 0.28, 0.42, 0.14, 0.34, 7.5)
end)
addButton(PresetsForm, "Balanced (Default)", "M1 0.24s | M2 0.38s | Hold 0.12s | Ult 0.30s | Range 8.5", "Apply", function()
    applyCombatPreset("Balanced", 0.24, 0.38, 0.12, 0.30, 8.5)
end)
addButton(PresetsForm, "Aggressive / Fast", "M1 0.18s | M2 0.32s | Hold 0.08s | Ult 0.24s | Range 9.5", "Apply", function()
    applyCombatPreset("Aggressive", 0.18, 0.32, 0.08, 0.24, 9.5)
end)
end

-- =============================================================================
-- TAB 3: VISUALS (3D FLOOR BOX & CAMERA CONTROLS)
-- =============================================================================
do
local RingForm = VisualsTab:PageSection({
    Title = "3D Box Range Visualizer",
    Subtitle = "Square floor box indicator (accurate sides & corners) + attack telegraphs.",
}):Form()

addToggle(RingForm, "Show Floor Range Box", "Red = Outside combat box, Green = Inside combat box.", "ShowRangeCircle", function(v)
    if not v then
        DashState.setRangeBoxVisible(false)
    else
        updateRangeCircleColor()
    end
end)
addToggle(RingForm, "Attack Telegraph Flash", "Yellow M1 | Orange M2 | Pale Hold | Purple Ult | Blue Feint.", "AttackTelegraph")

local CameraForm = VisualsTab:PageSection({
    Title = "POV & Camera Controls",
    Subtitle = "Event-driven FOV & zoom lock without frame jitter.",
}):Form()

addToggle(CameraForm, "Lock Field of View", "Prevents game dashes/ults from resetting your camera FOV.", "EnableFOV", function()
    applyCameraSettings()
end)
addSlider(CameraForm, "Field of View", "Camera viewing angle (30 - 120).", 30, 120, 1, "%.0f", "FieldOfView", applyCameraSettings)
addSlider(CameraForm, "Camera Zoom Distance", "Max camera zoom distance (10 - 120 studs).", 10, 120, 1, "%.0f", "CameraDistance", updateZoom)
end

-- =============================================================================
-- TAB 4: BLATANT (COMBAT OVERRIDES)
-- =============================================================================
local BlatantForm = BlatantTab:PageSection({
    Title = "Combat Overrides",
    Subtitle = "Direct local state locks and style automation.",
}):Form()

addToggle(BlatantForm, "No Reverse Inputs", "Locks ReverseInputs to false to negate Trickster flips.", "NoReverseInputs", function(v)
    if Occupied and Occupied:FindFirstChild("ReverseInputs") then
        local lockValue = nil
        if v then lockValue = false end
        setPropertyLock(Occupied.ReverseInputs, lockValue)
    end
end)

addToggle(BlatantForm, "Ghost Ability Counter", "Fires Ghost special push automatically during enemy attacks.", "GhostAbilityCounter", function(v)
    if v and cachedMyStyleLower ~= "ghost" then
        notifyUser("Ghost Ability", "Equip Ghost style for this feature.")
    end
end)

addToggle(BlatantForm, "Infinite Ability Energy", "Recovers AbilityEnergy back to max after each ability use or drain.", "InfiniteAbility", function(v)
    syncAbilityWatcher(v and findAbilityEnergyObj() or nil)
end)

-- =============================================================================
-- TAB 5: SETTINGS (CONFIG, WINDOW, KEYBIND, UNLOAD)
-- =============================================================================
do
local ConfigForm = SettingsTab:PageSection({
    Title = "Configuration & Preferences",
    Subtitle = "Persistent JSON config saved to RZOHub/ubg_config.json.",
}):Form()

addToggle(ConfigForm, "Auto-Save Settings", "Automatically saves toggles and sliders when changed.", "AutoSave")
addToggle(ConfigForm, "Enable Notifications", "Show toast alerts for preset and config actions.", "EnableNotifications")

addButton(ConfigForm, "Save Settings Now", "Writes current settings to disk immediately.", "Save", function()
    local ok, failure = saveConfigToDisk()
    if ok then
        notifyUser("Config Saved", "Settings saved; the previous file is backed up when present.", true)
    else
        notifyUser("Save Failed", tostring(failure), true)
    end
end)

addButton(ConfigForm, "Load Saved Settings", "Restores configuration from RZOHub/ubg_config.json.", "Load", function()
    local ok, status, failure = loadConfigFromDisk()
    if ok then
        DashState.syncRangeBox()
        for key, handle in pairs(ControlSyncList) do
            if Config[key] ~= nil and handle and handle.Set then
                handle.Set(Config[key])
            end
        end
        if Occupied and Occupied:FindFirstChild("ReverseInputs") then
            local lockValue = nil
            if Config.NoReverseInputs then lockValue = false end
            setPropertyLock(Occupied.ReverseInputs, lockValue)
        end
        syncAbilityWatcher(Config.InfiniteAbility and findAbilityEnergyObj() or nil)
        pcall(function() Window.UIBlur = Config.UIBlur end)
        pcall(function() Window.Dropshadow = Config.Dropshadow end)
        DashState.setFloatingIconVisible(Config.ShowToggleIcon)
        applyCameraSettings()
        if not Config.ShowRangeCircle then
            DashState.setRangeBoxVisible(false)
        else
            updateRangeCircleColor()
        end
        if updateTelemetryUI then updateTelemetryUI() end
        notifyUser("Config Loaded", "Loaded validated preferences.", true)
    else
        notifyUser(status == "missing" and "No Config" or "Load Failed", tostring(failure), true)
    end
end)

local LifecycleForm = SettingsTab:PageSection({
    Title = "Window & Lifecycle",
    Subtitle = "Frosted blur, shadows, toggle keybind, floating pill & teardown.",
}):Form()

addToggle(LifecycleForm, "Frosted Glass Blur", "Translucent blur backdrop behind the dark window.", "UIBlur", function(v)
    pcall(function() Window.UIBlur = v end)
end)

addToggle(LifecycleForm, "Shadows Effect", "Drop shadow around the Cascade window.", "Dropshadow", function(v)
    pcall(function() Window.Dropshadow = v end)
end)

addToggle(LifecycleForm, "Floating Toggle Pill", "Draggable translucent black/white button on screen.", "ShowToggleIcon", function(v)
    DashState.setFloatingIconVisible(v)
end)

local HotkeyRow = LifecycleForm:Row()
HotkeyRow:Left():TitleStack({ Title = "Menu Toggle Key", Subtitle = "Press to show or hide the UI (default K)." })
local pendingMenuKey = nil
if UserInputService.WindowFocusReleased then
    trackConn(nil, UserInputService.WindowFocusReleased:Connect(function() pendingMenuKey = nil end))
end
if UserInputService.TextBoxFocused then
    trackConn(nil, UserInputService.TextBoxFocused:Connect(function() pendingMenuKey = nil end))
end
local menuKeyCtrl = HotkeyRow:Right():KeybindField({
    Value = currentToggleKey,
    ValueChanged = function(control, newKey)
        if not isRunning or control.Value ~= newKey then return end
        if typeof(newKey) == "EnumItem" then
            if Config.MenuKey == newKey.Name then return end
            currentToggleKey = newKey
            Config.MenuKey = newKey.Name
            if Config.AutoSave then scheduleSaveConfig() end
        end
    end,
    BindPressed = function(_, key, inputComplete, gp)
        if not isRunning then return end
        local available = not gp and UserInputService:GetFocusedTextBox() == nil
        if not inputComplete then
            pendingMenuKey = available and key or nil
            return
        end
        local pressed = pendingMenuKey
        pendingMenuKey = nil
        if not available or pressed ~= key then return end
        pcall(function() Window.Minimized = not Window.Minimized end)
        syncMenuOpenFromWindow()
    end,
})
ControlSyncList.MenuKey = {
    Set = function(val)
        local keyEnum = (typeof(val) == "EnumItem" and val) or Enum.KeyCode[tostring(val)] or Enum.KeyCode.K
        currentToggleKey = keyEnum
        pcall(function() menuKeyCtrl.Value = keyEnum end)
    end,
}

addButton(LifecycleForm, "Unload Script", "Disconnects all hooks, restores camera/cursor, and destroys UI.", "Unload", function()
    if ENV.UNLOAD_RZOUBG then
        ENV.UNLOAD_RZOUBG()
    end
end)
end
end)()

-- =============================================================================
-- PLAYER STATE BINDER & CHARACTER WATCHERS
-- =============================================================================
local stateScopes = {}
local function dropStateScope(key)
    if stateScopes[key] then stateScopes[key]:Destroy(); stateScopes[key] = nil end
end

local function replaceStateScope(key)
    dropStateScope(key)
    local scope = newCleanupScope()
    stateScopes[key] = scope
    return scope
end

local function clearPlayerStateBindings()
    for key in pairs(stateScopes) do dropStateScope(key) end
    clearPropertyLocks()
    cleanupAbilityWatcher()
    myState, Occupied, PlayerData, CharacterData = nil, nil, nil, nil
    cachedReverseInputs, cachedMyStyleLower = false, ""
    cachedStaminaObj, cachedBlockObj, cachedStunnedObj, cachedRagdollObj = nil, nil, nil, nil
    cachedDashingObj, cachedAttackingObj, cachedBlockingObj = nil, nil, nil
    cancelPendingDodge()
    stopPerfectPunchChain()
    isHoldingM2 = false
    lastManualM1Clock, lastManualM2Clock, lastSpamClock, lastPunchAttempt = 0, 0, 0, 0
    if DashState and DashState.reset then
        DashState.reset()
    end
    activeSpoofVector = nil
    refreshOpponentCache()
end

local function bindPlayerState(stateFolder)
    clearPlayerStateBindings()
    if not isRunning or not stateFolder or not stateFolder.Parent then return end
    myState = stateFolder
    local rootScope = replaceStateScope("Root")

    local function attachPlayerData(folder)
        dropStateScope("StyleValue")
        dropStateScope("PlayerData")
        PlayerData, cachedMyStyleLower = folder, ""
        if not folder then return end
        local scope = replaceStateScope("PlayerData")
        local function reconcileStyle()
            dropStateScope("StyleValue")
            local values = replaceStateScope("StyleValue")
            local style = folder:FindFirstChild("Style")
            cachedMyStyleLower = style and tostring(style.Value):lower() or ""
            if style then
                values:Connect(style.Changed, function(value) cachedMyStyleLower = tostring(value):lower() end)
            end
        end
        scope:Connect(folder.ChildAdded, reconcileStyle)
        scope:Connect(folder.ChildRemoved, reconcileStyle)
        reconcileStyle()
    end

    local function attachOccupied(folder)
        dropStateScope("OccupiedValues")
        dropStateScope("Occupied")
        Occupied = folder
        local function reconcileValues()
            local values = replaceStateScope("OccupiedValues")
            clearPropertyLocks()
            cachedReverseInputs = false
            cachedStunnedObj, cachedRagdollObj, cachedDashingObj, cachedAttackingObj, cachedBlockingObj = nil, nil, nil, nil, nil
            if DashState then DashState.hitstunObj = nil end
            if folder then
                local reverse = folder:FindFirstChild("ReverseInputs")
                if reverse then
                    cachedReverseInputs = reverse.Value == true
                    values:Connect(reverse.Changed, function(value) cachedReverseInputs = value == true end)
                    if Config.NoReverseInputs then setPropertyLock(reverse, false) end
                end
                local locked = folder:FindFirstChild("LockedOn")
                if locked then
                    values:Connect(locked:GetPropertyChangedSignal("Value"), function()
                        refreshOpponentCache()
                        if updateTelemetryUI then updateTelemetryUI() end
                    end)
                end
                cachedStunnedObj = folder:FindFirstChild("Stunned")
                cachedRagdollObj = folder:FindFirstChild("Ragdolled")
                cachedDashingObj = folder:FindFirstChild("Dashing")
                cachedAttackingObj = folder:FindFirstChild("Attacking")
                cachedBlockingObj = folder:FindFirstChild("Blocking")
                if DashState then
                    DashState.hitstunObj = findFirstChildByNames(folder, { "Hitstun", "Staggered", "Stun" })
                end
                local function onStunStateChanged(inStun)
                    if DashState and DashState.onLocalStun then DashState.onLocalStun() end
                    if inStun ~= true and Config.InfiniteAbility and AbilityState and not AbilityState.loopStopped then
                        local abilInst = AbilityState.watchInst
                        if abilInst and abilInst.Parent then
                            local cap = getAbilityMaxCap(abilInst)
                            if (tonumber(abilInst.Value) or cap) < cap then
                                scheduleAbilityRefill(abilInst, ABILITY_REFILL_AFTER_HIT_SEC, false)
                            end
                        end
                    end
                end
                if cachedStunnedObj then
                    values:Connect(cachedStunnedObj.Changed, onStunStateChanged)
                end
                if cachedDashingObj then
                    values:Connect(cachedDashingObj.Changed, function(dashing)
                        if dashing == true and DashState then
                            DashState.localUltActive = false
                        elseif dashing ~= true and DashState and DashState.flushPendingCombatOnReady then
                            DashState.flushPendingCombatOnReady()
                        end
                    end)
                end
                if DashState and DashState.hitstunObj then
                    values:Connect(DashState.hitstunObj.Changed, onStunStateChanged)
                end
                if cachedRagdollObj then
                    values:Connect(cachedRagdollObj.Changed, onStunStateChanged)
                end
                if cachedAttackingObj then
                    values:Connect(cachedAttackingObj.Changed, function(attacking)
                        if attacking == true then
                            local now = os.clock()
                            local m2Lock = (DashState and DashState.LOCAL_M2_LOCKOUT_SEC) or 0.70
                            if Config.PerfectPunch and not isMenuOpen and not isHoldingM2
                                and (now - lastManualM2Clock) >= m2Lock
                                and (not DashState or (now - DashState.m1LastScriptPunchClk) >= 0.14)
                            then
                                lastManualM1Clock = now
                                if DashState and DashState.tryStartMobileM1Hold then
                                    DashState.tryStartMobileM1Hold()
                                end
                            end
                        end
                    end)
                end
            end
            if DashState and DashState.onLocalStun then DashState.onLocalStun() end
            local abilityObj = findFirstChildByNames(CharacterData, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter", "Ability", "Special" })
                or findFirstChildByNames(Occupied, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter" })
                or findFirstChildByNames(myState, { "AbilityEnergy" })
            syncAbilityWatcher(Config.InfiniteAbility and abilityObj or nil)
            refreshOpponentCache()
        end
        if folder then
            local scope = replaceStateScope("Occupied")
            scope:Connect(folder.ChildAdded, reconcileValues)
            scope:Connect(folder.ChildRemoved, reconcileValues)
        end
        reconcileValues()
    end

    local function attachCharacterData(folder)
        dropStateScope("CharacterDataValues")
        dropStateScope("CharacterData")
        CharacterData = folder
        local function reconcileValues()
            local cVals = replaceStateScope("CharacterDataValues")
            cachedStaminaObj, cachedBlockObj = nil, nil
            cachedStaminaObj = folder and findFirstChildByNames(folder, {"Stamina", "CurrentStamina", "Energy"})
            cachedBlockObj = folder and findFirstChildByNames(folder, {"BlockHealth", "Guard", "Block", "Shield"})
            if cachedBlockObj and cachedBlockObj.Changed then
                local prevGuard = tonumber(cachedBlockObj.Value)
                cVals:Connect(cachedBlockObj.Changed, function(rawGuard)
                    local num = tonumber(rawGuard)
                    if num and prevGuard and num < (prevGuard - 0.05) and DashState then
                        -- Enemy attack landed on our guard; mark it landed so a follow-up M1->M2 combo is never misread as feint
                        DashState.lastAtkLanded = true
                    end
                    prevGuard = num
                end)
            end
            local abilObj = findFirstChildByNames(folder, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter", "Ability", "Special" })
                or findFirstChildByNames(Occupied, { "AbilityEnergy", "SpecialEnergy", "AbilityMeter" })
                or findFirstChildByNames(myState, { "AbilityEnergy" })
            syncAbilityWatcher(Config.InfiniteAbility and abilObj or nil)
        end
        if folder then
            local scope = replaceStateScope("CharacterData")
            scope:Connect(folder.ChildAdded, reconcileValues)
            scope:Connect(folder.ChildRemoved, reconcileValues)
        end
        reconcileValues()
    end

    local function reconcileParts()
        local data = stateFolder:FindFirstChild("PlayerData")
        local occupied = stateFolder:FindFirstChild("Occupied")
        local character = stateFolder:FindFirstChild("CharacterData")
        if data ~= PlayerData then attachPlayerData(data) end
        if occupied ~= Occupied then attachOccupied(occupied) end
        if character ~= CharacterData then attachCharacterData(character) end
        refreshOpponentCache()
        if updateTelemetryUI then updateTelemetryUI() end
    end
    rootScope:Connect(stateFolder.ChildAdded, reconcileParts)
    rootScope:Connect(stateFolder.ChildRemoved, reconcileParts)
    rootScope:Connect(stateFolder.AncestryChanged, function()
        if not stateFolder.Parent then bindPlayerState(nil) end
    end)
    reconcileParts()
end

Session:Add(clearPlayerStateBindings)
bindPlayerState(myState)

local function bindStatesFolder()
    if not States then return end
    if not myState then
        bindPlayerState(States:FindFirstChild(LocalPlayer.Name))
    end
trackConn("StateAdded", States.ChildAdded:Connect(function(child)
    if not isRunning then return end
    if child.Name == LocalPlayer.Name then
        bindPlayerState(child)
    end
end))
trackConn("StateRemoved", States.ChildRemoved:Connect(function(child)
    if isRunning and child == myState then bindPlayerState(nil) end
end))
end
bindStatesFolder()

trackConn("CharRemoving", LocalPlayer.CharacterRemoving:Connect(function(char)
    if not isRunning or char ~= myChar then return end
    if DashState and DashState.bindCharHealth then
        DashState.bindCharHealth(nil)
    end
    myChar, myHrp = nil, nil
    bindPlayerState(nil)
    if resetMatchVisuals then resetMatchVisuals() end
end))

trackConn("CharAdded", LocalPlayer.CharacterAdded:Connect(function(char)
    if not isRunning or LocalPlayer.Character ~= char then return end
    cancelPendingDodge()
    stopPerfectPunchChain()
    isHoldingM2 = false
    lastManualM1Clock = 0
    lastManualM2Clock = 0
    lastSpamClock = 0
    if DashState and DashState.reset then
        DashState.reset()
    end
    myChar, myHrp = char, nil
    local root = char:WaitForChild("HumanoidRootPart", 5)
    if not isRunning or LocalPlayer.Character ~= char then return end
    myHrp = root
    if DashState and DashState.bindCharHealth then
        DashState.bindCharHealth(char)
    end
    if States then bindPlayerState(States:FindFirstChild(LocalPlayer.Name)) end
    setupRangeCircleAdornee()
    applyCameraSettings()
end))

-- =============================================================================
-- SPAM M1 (PC / ANDROID MOBILE / GAMEPAD) + ATTACK INTERCEPTION ENGINE
-- =============================================================================
do
    local function classifyUiRoleByText(textLower)
        if not textLower or textLower == "" then return nil end
        if string.find(textLower, "thumbstick", 1, true)
            or string.find(textLower, "joystick", 1, true)
            or string.find(textLower, "jump", 1, true)
            or string.find(textLower, "dash", 1, true)
            or string.find(textLower, "dodge", 1, true)
            or string.find(textLower, "block", 1, true)
            or string.find(textLower, "guard", 1, true)
            or string.find(textLower, "feint", 1, true)
            or string.find(textLower, "special", 1, true)
            or string.find(textLower, "ability", 1, true)
            or string.find(textLower, "ult", 1, true)
            or string.find(textLower, "emote", 1, true)
            or string.find(textLower, "chat", 1, true)
        then
            return "ignored"
        end
        if string.find(textLower, "heavy", 1, true) or string.find(textLower, "m2", 1, true) then
            return "heavy"
        end
        if string.find(textLower, "light", 1, true)
            or string.find(textLower, "punch", 1, true)
            or string.find(textLower, "m1", 1, true)
            or string.find(textLower, "jab", 1, true)
            or string.find(textLower, "attack", 1, true)
        then
            return "light"
        end
        return nil
    end

    local function classifyGuiObject(guiObj, rootStop, scanDesc)
        local role = classifyUiRoleByText(guiObj.Name:lower())
        if role then return role end
        if guiObj:IsA("TextButton") or guiObj:IsA("TextLabel") then
            role = classifyUiRoleByText(tostring(guiObj.Text or ""):lower())
            if role then return role end
        end
        if scanDesc then
            for _, desc in ipairs(guiObj:GetDescendants()) do
                local dRole = classifyUiRoleByText(desc.Name:lower())
                if dRole then return dRole end
                if desc:IsA("TextLabel") or desc:IsA("TextButton") then
                    dRole = classifyUiRoleByText(tostring(desc.Text or ""):lower())
                    if dRole then return dRole end
                end
            end
        end
        local cur = guiObj.Parent
        for _ = 1, 3 do
            if not cur or cur == rootStop or cur:IsA("ScreenGui") then break end
            local pRole = classifyUiRoleByText(cur.Name:lower())
            if pRole then return pRole end
            cur = cur.Parent
        end
        return nil
    end

    local function isSiblingOfCombatButtons(btn, pg)
        local parent = btn and btn.Parent
        if not parent or parent == pg or parent:IsA("ScreenGui") then return false end
        local children = parent:GetChildren()
        if #children > 16 then return false end
        local hits = 0
        for _, sib in ipairs(children) do
            if sib ~= btn and sib:IsA("GuiObject") then
                local r = classifyGuiObject(sib, pg, true)
                if r == "heavy" or r == "ignored" then
                    hits = hits + 1
                end
            end
        end
        return hits >= 2
    end

    local function classifyTouchAtPos(pos)
        local ok, pg = pcall(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end)
        if not ok or not pg or type(pg.GetGuiObjectsAtPosition) ~= "function" then
            return false, false, false
        end
        local okObjs, objs = pcall(function() return pg:GetGuiObjectsAtPosition(pos.X, pos.Y) end)
        if not okObjs or type(objs) ~= "table" then return false, false, false end
        local foundLight = false
        for _, guiObj in ipairs(objs) do
            local isBtn = guiObj:IsA("GuiButton")
            local role = classifyGuiObject(guiObj, pg, isBtn)
            if role == "ignored" then return true, false, false
            elseif role == "heavy" then return true, false, true
            elseif role == "light" or (isBtn and isSiblingOfCombatButtons(guiObj, pg)) then
                foundLight = true
            end
        end
        return false, foundLight, false
    end

    local function activateM1HoldNow(touchObj, gpObj, mouseHold)
        if not isCombatActive() or not Config.PerfectPunch then return end
        local now = os.clock()
        if isHoldingM2 or now < lastManualM2Clock + DashState.LOCAL_M2_LOCKOUT_SEC then return end
        DashState.m1MouseHeld = (mouseHold == true)
        DashState.m1HeldTouch = touchObj
        DashState.m1HeldGamepad = gpObj
        if DashState.isM1HoldDead() then
            stopPerfectPunchChain()
            return
        end
        lastManualM1Clock = now
        if not isHoldingM1 then
            isHoldingM1 = true
            lastSpamClock = 0
            tryChainPunch()
            startPerfectPunchLoop()
        end
    end

    local function armHoldToSpam(touchObj, gpObj, waitSec, mouseHold)
        if not isCombatActive() or not Config.PerfectPunch or isHoldingM1 then return end
        local now = os.clock()
        if isHoldingM2 or (now - lastManualM2Clock) < DashState.LOCAL_M2_LOCKOUT_SEC then return end
        if DashState.m1HoldArmThread and DashState.m1ArmTouch == touchObj
            and DashState.m1ArmGamepad == gpObj and DashState.m1ArmMouse == (mouseHold == true)
        then return end
        local delaySec = tonumber(waitSec) or DashState.HOLD_TO_SPAM_SEC
        if delaySec <= 0 then
            DashState.cancelM1HoldArm()
            activateM1HoldNow(touchObj, gpObj, mouseHold)
            return
        end
        DashState.cancelM1HoldArm()
        DashState.m1ArmTouch, DashState.m1ArmGamepad, DashState.m1ArmMouse = touchObj, gpObj, mouseHold == true
        local armGen = DashState.m1HoldArmGen
        DashState.m1HoldArmThread = Session:Delay(delaySec, function()
            if armGen ~= DashState.m1HoldArmGen then return end
            DashState.m1HoldArmThread = nil
            DashState.m1ArmTouch, DashState.m1ArmGamepad, DashState.m1ArmMouse = nil, nil, false
            if not isCombatActive() or not Config.PerfectPunch then return end
            if touchObj and not DashState.m1ActiveTouches[touchObj] then return end
            if mouseHold then
                local okDown, down = pcall(function()
                    return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
                end)
                if okDown and not down then return end
            end
            activateM1HoldNow(touchObj, gpObj, mouseHold)
        end)
    end

    function DashState.tryStartMobileM1Hold(explicitTouch, confirmedOnly)
        if not isCombatActive() or not Config.PerfectPunch or isHoldingM1 then return end
        local now = os.clock()
        if isHoldingM2 then return end
        if explicitTouch and DashState.m1ActiveTouches[explicitTouch] then
            local rec = DashState.m1ActiveTouches[explicitTouch]
            armHoldToSpam(explicitTouch, nil, math.max(0, DashState.HOLD_TO_SPAM_SEC - (now - rec.start)), false)
            return
        end
        local bestTouch, bestClk = nil, -1
        for tObj, rec in pairs(DashState.m1ActiveTouches) do
            local st = tObj.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                DashState.m1ActiveTouches[tObj] = nil
            elseif not rec.ignored and (rec.armed or (not confirmedOnly and (now - rec.start) <= 2.5))
                and rec.start > bestClk then
                bestTouch, bestClk = tObj, rec.start
            end
        end
        if bestTouch then
            armHoldToSpam(bestTouch, nil, math.max(0, DashState.HOLD_TO_SPAM_SEC - (now - bestClk)), false)
            return
        end
        local bestGp, gpClk = nil, -1
        for gpObj, sClk in pairs(DashState.m1ActiveGamepads) do
            local st = gpObj.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                DashState.m1ActiveGamepads[gpObj] = nil
            elseif not confirmedOnly and (now - sClk) <= 2.5 and sClk > gpClk then
                bestGp, gpClk = gpObj, sClk
            end
        end
        if bestGp then
            armHoldToSpam(nil, bestGp, math.max(0, DashState.HOLD_TO_SPAM_SEC - (now - gpClk)), false)
            return
        end
        local okMouse, mouseDown = pcall(function()
            return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
        end)
        if okMouse and mouseDown then
            armHoldToSpam(nil, nil, DashState.HOLD_TO_SPAM_SEC, true)
        end
    end

    local function disconnectCombatUiButton(btn)
        local list = DashState.m1ButtonConns and DashState.m1ButtonConns[btn]
        if list then
            DashState.m1ButtonConns[btn] = nil
            for _, c in ipairs(list) do pcall(function() c:Disconnect() end) end
        end
        if DashState.m1HookedButtons then DashState.m1HookedButtons[btn] = nil end
    end

    local function bindCombatUiButton(btn)
        if not isRunning or not btn or not btn.Parent or DashState.m1HookedButtons[btn] or not btn:IsA("GuiButton") then return end
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        local role = classifyGuiObject(btn, pg, true)
        if role == "ignored" then return end
        if role ~= "light" and role ~= "heavy" then
            if isSiblingOfCombatButtons(btn, pg) then
                role = "light"
            else
                return
            end
        end
        DashState.m1HookedButtons[btn] = true
        local conns = {}
        DashState.m1ButtonConns[btn] = conns
        table.insert(conns, btn.InputBegan:Connect(function(input)
            if not isCombatActive() then return end
            local ut = input and input.UserInputType
            if ut ~= Enum.UserInputType.Touch and ut ~= Enum.UserInputType.MouseButton1 then return end
            local now = os.clock()
            if role == "heavy" then
                DashState.m1HeavyTouch = input
                isHoldingM2 = true
                lastManualM2Clock = now
                stopPerfectPunchChain()
                return
            end
            lastManualM1Clock = now
            lastPunchAttempt = now
            if ut == Enum.UserInputType.Touch then
                DashState.m1ActiveTouches[input] = { start = now, ignored = false, armed = true }
                if Config.PerfectPunch and not isHoldingM2 then
                    armHoldToSpam(input, nil, DashState.HOLD_TO_SPAM_SEC, false)
                end
            else
                if Config.PerfectPunch and not isHoldingM2 then
                    armHoldToSpam(nil, nil, DashState.HOLD_TO_SPAM_SEC, true)
                end
            end
        end))
        if role == "heavy" and btn.InputEnded then
            table.insert(conns, btn.InputEnded:Connect(function(input)
                if DashState.m1HeavyTouch == input then
                    DashState.m1HeavyTouch = nil
                    isHoldingM2 = false
                end
            end))
        end
        if btn.Destroying then
            table.insert(conns, btn.Destroying:Connect(function()
                if role == "heavy" and DashState.m1HeavyTouch ~= nil then
                    DashState.m1HeavyTouch = nil
                    isHoldingM2 = false
                end
                disconnectCombatUiButton(btn)
            end))
        end
    end

    local function attachPlayerGuiScan(pg)
        if not isRunning or not pg then return end
        for _, inst in ipairs(pg:GetDescendants()) do
            if inst:IsA("GuiButton") then bindCombatUiButton(inst) end
        end
        trackConn("MobileUiScan", pg.DescendantAdded:Connect(function(inst)
            if inst:IsA("GuiButton") then Session:Defer(bindCombatUiButton, inst) end
        end))
    end

    pcall(function()
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if pg then
            attachPlayerGuiScan(pg)
        elseif LocalPlayer.ChildAdded then
            trackConn("MobilePlayerGuiWait", LocalPlayer.ChildAdded:Connect(function(child)
                if child:IsA("PlayerGui") then
                    if Connections.MobilePlayerGuiWait then
                        Connections.MobilePlayerGuiWait:Disconnect()
                        Connections.MobilePlayerGuiWait = nil
                    end
                    attachPlayerGuiScan(child)
                end
            end))
        end
    end)

    local function releaseTouch(input)
        DashState.m1ActiveTouches[input] = nil
        if DashState.m1HeavyTouch == input then
            DashState.m1HeavyTouch = nil
            isHoldingM2 = false
        end
        if DashState.m1HeldTouch == input then
            stopPerfectPunchChain()
        elseif DashState.m1HoldArmThread and DashState.m1ArmTouch == input then
            DashState.cancelM1HoldArm()
        end
    end

    local function isGamepad(ut)
        return ut == Enum.UserInputType.Gamepad1
            or ut == Enum.UserInputType.Gamepad2
            or ut == Enum.UserInputType.Gamepad3
            or ut == Enum.UserInputType.Gamepad4
    end

    trackConn("PerfectPunchBegan", UserInputService.InputBegan:Connect(function(input, gp)
        if not isCombatActive() then return end
        local now = os.clock()
        if input.UserInputType == Enum.UserInputType.Touch then
            if isMenuOpen then return end
            local existing = DashState.m1ActiveTouches[input]
            if existing and existing.armed then return end
            local ignored, isLight, isHeavyBtn = classifyTouchAtPos(input.Position)
            if isHeavyBtn then
                DashState.m1ActiveTouches[input] = { start = now, ignored = true }
                DashState.m1HeavyTouch = input
                isHoldingM2 = true
                lastManualM2Clock = now
                stopPerfectPunchChain()
                return
            end
            if not existing then
                DashState.m1ActiveTouches[input] = { start = now, ignored = ignored }
            end
            if not ignored and isLight and Config.PerfectPunch and not isHoldingM2 then
                DashState.m1ActiveTouches[input].armed = true
                lastManualM1Clock = now
                lastPunchAttempt = now
                armHoldToSpam(input, nil, DashState.HOLD_TO_SPAM_SEC, false)
            end
            return
        end

        if gp or isMenuOpen then return end
        if input.UserInputType == Enum.UserInputType.MouseButton2 then
            isHoldingM2 = true
            lastManualM2Clock = now
            stopPerfectPunchChain()
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            lastManualM1Clock = now
            lastPunchAttempt = now
            if Config.PerfectPunch and not isHoldingM2 then
                armHoldToSpam(nil, nil, DashState.HOLD_TO_SPAM_SEC, true)
            end
            return
        end
        if isGamepad(input.UserInputType) then
            DashState.m1ActiveGamepads[input] = now
        end
    end))

    trackConn("PerfectPunchEnded", UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch then
            releaseTouch(input)
        elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
            if DashState.m1HeavyTouch and (DashState.m1HeavyTouch == input
                or DashState.m1HeavyTouch.UserInputType == Enum.UserInputType.MouseButton1)
            then
                DashState.m1HeavyTouch = nil
                isHoldingM2 = false
            end
            stopPerfectPunchChain()
        elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
            isHoldingM2 = false
        elseif isGamepad(input.UserInputType) then
            DashState.m1ActiveGamepads[input] = nil
            if DashState.m1HeldGamepad == input then
                stopPerfectPunchChain()
            end
        end
    end))

    if UserInputService.TouchEnded then
        trackConn("PerfectPunchTouchEnd", UserInputService.TouchEnded:Connect(releaseTouch))
    end

    if UserInputService.WindowFocusReleased then
        trackConn("PerfectPunchBlur", UserInputService.WindowFocusReleased:Connect(function()
            isWindowFocused = false
            DashState.pauseCombat()
        end))
    end
    if UserInputService.WindowFocused then
        trackConn("CombatFocus", UserInputService.WindowFocused:Connect(function() isWindowFocused = true end))
    end
    if UserInputService.TextBoxFocused then
        trackConn("CombatTyping", UserInputService.TextBoxFocused:Connect(DashState.pauseCombat))
    end
end

local MAX_FEATURE_RANGE = 15.0

local FEINT_FLAG_NAMES = { "Feint", "Feinting", "IsFeinting", "FeintActive", "DidFeint" }
local FEINT_FLAG_LOOKUP = {
    Feint = true, Feinting = true, IsFeinting = true, FeintActive = true, DidFeint = true,
}

function DashState.classifyAnimAttackKind(lowerName)
    if not lowerName or lowerName == "" then return nil end
    if string.find(lowerName, "feint", 1, true) or string.find(lowerName, "cancel", 1, true) then
        return "feint"
    end
    if string.find(lowerName, "heavy", 1, true) or string.find(lowerName, "m2", 1, true) then
        return "heavy"
    end
    if string.find(lowerName, "light", 1, true)
        or string.find(lowerName, "jab", 1, true)
        or string.find(lowerName, "m1", 1, true)
    then
        return "light"
    end
    return nil
end

function DashState.isActionTrack(track)
    if not track or not track.IsPlaying then return false end
    local prio = track.Priority
    if prio and Enum and Enum.AnimationPriority then
        if prio == Enum.AnimationPriority.Core
            or prio == Enum.AnimationPriority.Idle
            or prio == Enum.AnimationPriority.Movement
        then
            return false
        end
    end
    local tName = track.Name and track.Name:lower() or ""
    if isIgnoredAnimName(tName) then
        return false
    end
    return true
end

function DashState.isFeinting(attackerChar, oppOccupied, oppState)
    if not attackerChar then return false end
    for _, target in ipairs({ attackerChar, oppOccupied, oppState }) do
        if target and type(target.GetAttribute) == "function" then
            for _, attrName in ipairs(FEINT_FLAG_NAMES) do
                if target:GetAttribute(attrName) == true then
                    return true
                end
            end
        end
    end
    for _, folder in ipairs({ oppOccupied, oppState }) do
        if folder and type(folder.FindFirstChild) == "function" then
            for _, childName in ipairs(FEINT_FLAG_NAMES) do
                local child = folder:FindFirstChild(childName)
                if child and child.Value == true then
                    return true
                end
            end
        end
    end
    local oppHum = type(attackerChar.FindFirstChildOfClass) == "function" and attackerChar:FindFirstChildOfClass("Humanoid")
    local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
    if oppAnim and type(oppAnim.GetPlayingAnimationTracks) == "function" then
        local now = os.clock()
        local dt = now - (DashState.lastAtkClk or 0)
        local checkSwap = DashState.lastAtkChar == attackerChar
            and DashState.lastAtkHeavy ~= nil
            and not DashState.lastAtkLanded
            and (DashState.lastDashClk or 0) < (DashState.lastAtkClk or 0)
        local m1Max = DashState.FEINT_M1_TO_M2_SEC or 0.24
        local m2Max = DashState.FEINT_M2_TO_M1_SEC or 0.60
        for _, track in ipairs(oppAnim:GetPlayingAnimationTracks()) do
            if track.IsPlaying and track.Name then
                local kind = DashState.classifyAnimAttackKind(track.Name:lower())
                if kind == "feint" then
                    return true
                elseif checkSwap and ((DashState.lastAtkHeavy == true and kind == "light" and dt < m2Max)
                    or (DashState.lastAtkHeavy == false and kind == "heavy" and dt < m1Max))
                then
                    return true
                end
            end
        end
    end
    return false
end

function DashState.canCounterCombatNow(isFeintMode)
    if not isCombatActive() then return false end
    if DashState.isUltSuppressed and DashState.isUltSuppressed() then return false end
    if isHoldingM2 and DashState.m1HeavyTouch then
        local st = DashState.m1HeavyTouch.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            DashState.m1HeavyTouch = nil
            isHoldingM2 = false
        end
    end
    local now = os.clock()
    local postM2Lock = DashState.COUNTER_POST_M2_LOCK_SEC or 0.45
    if isHoldingM2 or (now - lastManualM2Clock) < postM2Lock then return false end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return false end
    if DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true then return false end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return false end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then return false end
    -- Intentionally allows countering out of Block (cachedBlockingObj == true) because M1 drops Block in UBG!
    local m1Lock = isFeintMode and (DashState.FEINT_M1_LOCKOUT_SEC or 0.10) or (DashState.COUNTER_M2_LOCKOUT_SEC or 0.12)
    if (now - lastPunchAttempt) < m1Lock then
        return false
    end
    if not isFeintMode and (now - lastManualM1Clock) < m1Lock then
        return false
    end
    if Config.SmartStaminaGuard then
        local staminaPct = getStaminaPercent()
        if staminaPct and staminaPct < 5 then
            return false
        end
    end
    return true
end

function DashState.dispatchFeintCounter(attackerCharacter, detectedAt)
    if not Config.AntiFeint or not isCombatActive() or not attackerCharacter then return false end
    if DashState.isUltSuppressed and DashState.isUltSuppressed() then return false end
    local now = detectedAt or os.clock()
    local gapSec = DashState.FEINT_COUNTER_GAP_SEC or 0.22
    if (now - (DashState.lastFeintCounterClk or 0)) < gapSec then
        return false
    end

    if Config.EnforceDistance then
        if not myHrp or not myHrp.Parent then
            myChar = LocalPlayer.Character
            myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
            if not myHrp then return false end
        end
        local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
            and cachedOppHrp
            or (attackerCharacter and attackerCharacter:FindFirstChild("HumanoidRootPart"))
        if not oppHrp or not oppHrp.Parent then return false end
        local dist = getHorizontalDistance(myHrp.Position, oppHrp.Position, myHrp.CFrame)
        local rimTol = DashState.FEINT_RIM_TOLERANCE_STUDS or 0.35
        if dist > (Config.AutoDodgeDistance + rimTol) then
            return false
        end
    end

    if not (canCounterNow() or DashState.canCounterCombatNow(true)) then
        -- If momentarily stunned/hitstunned/dashing, hand off for 0ms instant counter the moment stun/dash clears
        local stunnedNow = (cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true)
            or (DashState.hitstunObj and DashState.hitstunObj.Parent and DashState.hitstunObj.Value == true)
            or (cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true)
            or (cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true)
        if stunnedNow then
            DashState.pendingFeintCounter = {
                attackerCharacter = attackerCharacter,
                detectedAt = now,
                expireAt = now + (DashState.FEINT_STUN_GRACE_SEC or 0.18),
            }
        end
        return false
    end
    DashState.pendingFeintCounter = nil
    if fireM1Punch() ~= false then
        DashState.lastFeintCounterClk = now
        DashState.statCounters = (DashState.statCounters or 0) + 1
        return true
    end
    return false
end

function DashState.onOpponentFeint(attackerCharacter, nowClk, shouldCounter)
    if not attackerCharacter then return end
    local now = nowClk or os.clock()
    DashState.attackSeq = (DashState.attackSeq or 0) + 1
    DashState.lastFeintClk = now
    DashState.lastFeintChar = attackerCharacter
    DashState.lastAtkHeavy = nil
    DashState.lastAtkChar = nil
    DashState.lastAtkLanded = false
    DashState.lastAtkRawStr = nil
    DashState.lastAtkTrackId = nil
    DashState.oppAttackDroppedClk = 0
    if shouldCounter ~= false then
        DashState.statFeints = (DashState.statFeints or 0) + 1
    end
    cancelPendingDodge()
    flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
    if Config.AntiFeint and shouldCounter ~= false then
        DashState.dispatchFeintCounter(attackerCharacter, now)
    end
end

function DashState.captureActiveTrackId(oppChar)
    if not oppChar or type(oppChar.FindFirstChildOfClass) ~= "function" then return nil end
    local oppHum = oppChar:FindFirstChildOfClass("Humanoid")
    local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
    if not oppAnim or type(oppAnim.GetPlayingAnimationTracks) ~= "function" then return nil end
    local bestId, bestPos = nil, math.huge
    for _, track in ipairs(oppAnim:GetPlayingAnimationTracks()) do
        if DashState.isActionTrack(track) then
            local pos = tonumber(track.TimePosition) or 0
            if pos >= 0 and pos <= 0.14 and pos < bestPos then
                local ok, id = pcall(function() return track.Animation and track.Animation.AnimationId end)
                if ok and type(id) == "string" and id ~= "" then
                    bestId, bestPos = id, pos
                end
            end
        end
    end
    return bestId
end

function DashState.bindOpponentMonitor(oppChar)
    if DashState.oppMonitorChar == oppChar and DashState.oppMonitorScope and DashState.oppMonitorScope.active then
        return
    end
    if DashState.oppMonitorScope then
        pcall(function() DashState.oppMonitorScope:Destroy() end)
        DashState.oppMonitorScope = nil
    end
    DashState.oppMonitorChar = oppChar
    DashState.oppAttackDroppedClk = 0
    if not oppChar or not isRunning then return end

    local scope = newCleanupScope()
    DashState.oppMonitorScope = scope
    local watched = setmetatable({}, { __mode = "k" })

    local function claimWatch(inst)
        if not inst or watched[inst] then return false end
        watched[inst] = true
        return true
    end

    local function triggerLiveFeint()
        if not isCombatActive() or cachedOpponent ~= oppChar or not oppChar.Parent then return end
        if DashState.isUltSuppressed and DashState.isUltSuppressed() then return end
        local now = os.clock()
        if DashState.lastFeintChar == oppChar and (now - (DashState.lastFeintClk or 0)) < 0.08 then
            return
        end
        DashState.onOpponentFeint(oppChar, now, true)
    end

    local function watchFeintAttributes(inst)
        if inst and inst.AttributeChanged then
            pcall(function()
                scope:Connect(inst.AttributeChanged, function(attrName)
                    if FEINT_FLAG_LOOKUP[attrName] and inst:GetAttribute(attrName) == true then
                        triggerLiveFeint()
                    end
                end)
            end)
        end
    end

    local function watchFeintChild(child)
        if not child or not child.Name or not claimWatch(child) then return end
        if FEINT_FLAG_LOOKUP[child.Name] and child.Changed then
            pcall(function()
                scope:Connect(child.Changed, function(val)
                    if val == true then triggerLiveFeint() end
                end)
            end)
        elseif child.Name == "Attacking" and child.Changed then
            pcall(function()
                scope:Connect(child.Changed, function(val)
                    if val == false
                        and DashState.lastAtkChar == oppChar and not DashState.lastAtkLanded
                        and (activeDodgeThread ~= nil or (os.clock() - (DashState.lastAtkClk or 0)) < 0.80)
                    then
                        DashState.oppAttackDroppedClk = os.clock()
                    end
                end)
            end)
        end
    end

    local function getTrackAssetId(track)
        if not track then return nil end
        local ok, id = pcall(function()
            return track.Animation and track.Animation.AnimationId
        end)
        if ok and type(id) == "string" and id ~= "" then return id end
        return nil
    end

    local function watchAnimator(anim)
        if not anim or not anim.AnimationPlayed or not claimWatch(anim) then return end
        pcall(function()
            scope:Connect(anim.AnimationPlayed, function(track)
                if not isCombatActive() or cachedOpponent ~= oppChar then return end
                local tName = track and track.Name and track.Name:lower() or ""
                local kind = DashState.classifyAnimAttackKind(tName)
                if kind == "feint" then
                    triggerLiveFeint()
                    return
                end
                if DashState.lastAtkChar == oppChar
                    and DashState.lastAtkHeavy ~= nil
                    and not DashState.lastAtkLanded
                    and (DashState.lastDashClk or 0) < (DashState.lastAtkClk or 0)
                then
                    local dt = os.clock() - (DashState.lastAtkClk or 0)
                    local m2Max = DashState.FEINT_M2_TO_M1_SEC or 0.62
                    local m1Max = DashState.FEINT_M1_TO_M2_SEC or 0.24
                    if kind and ((DashState.lastAtkHeavy == true and kind == "light" and dt < m2Max)
                        or (DashState.lastAtkHeavy == false and kind == "heavy" and dt < m1Max))
                    then
                        triggerLiveFeint()
                        return
                    end
                    -- Name-independent Track-ID swap during an unheld Heavy M2 windup (catches generic "Animation" tracks!)
                    if DashState.lastAtkHeavy == true and DashState.isActionTrack(track) then
                        local tid = getTrackAssetId(track)
                        if tid then
                            if not DashState.lastAtkTrackId and dt <= 0.10 then
                                DashState.lastAtkTrackId = tid
                            elseif DashState.lastAtkTrackId and tid ~= DashState.lastAtkTrackId
                                and dt >= 0.05 and dt < 0.52
                                and not HOLDABLE_HEAVY_STYLES[cachedOppStyleLower]
                            then
                                triggerLiveFeint()
                                return
                            end
                        end
                    end
                end
            end)
        end)
    end

    local function watchFeintSound(soundObj, triggerIfImmediate)
        if not soundObj or not soundObj.Name then return end
        if not string.find(soundObj.Name:lower(), "feint", 1, true) then return end
        if not claimWatch(soundObj) then return end
        local function onSoundTriggered()
            if not isCombatActive() or cachedOpponent ~= oppChar then return end
            local hasActiveAttack = activeDodgeThread ~= nil
                or (DashState.lastAtkChar == oppChar and not DashState.lastAtkLanded
                    and (os.clock() - (DashState.lastAtkClk or 0)) < 0.80)
            if hasActiveAttack then
                triggerLiveFeint()
            end
        end
        if triggerIfImmediate then
            onSoundTriggered()
        end
        if soundObj.Played then
            pcall(function() scope:Connect(soundObj.Played, onSoundTriggered) end)
        end
    end

    if claimWatch(oppChar) then watchFeintAttributes(oppChar) end
    pcall(function()
        local hum = type(oppChar.FindFirstChildOfClass) == "function" and oppChar:FindFirstChildOfClass("Humanoid")
        local anim = hum and (hum:FindFirstChildOfClass("Animator") or hum)
        if anim then watchAnimator(anim) end
        if type(oppChar.GetDescendants) == "function" then
            for _, desc in ipairs(oppChar:GetDescendants()) do
                if desc:IsA("Sound") then
                    watchFeintSound(desc, false)
                end
            end
        end
        if oppChar.DescendantAdded then
            scope:Connect(oppChar.DescendantAdded, function(desc)
                if not isRunning or cachedOpponent ~= oppChar then return end
                if desc:IsA("Animator") then
                    watchAnimator(desc)
                elseif desc:IsA("Sound") then
                    watchFeintSound(desc, isCombatActive())
                end
            end)
        end
    end)

    local function attachOppOccupied(oppOcc)
        if not oppOcc then return end
        local fresh = claimWatch(oppOcc)
        if fresh then watchFeintAttributes(oppOcc) end
        if type(oppOcc.GetChildren) == "function" then
            for _, c in ipairs(oppOcc:GetChildren()) do watchFeintChild(c) end
        end
        if fresh and oppOcc.ChildAdded then
            pcall(function() scope:Connect(oppOcc.ChildAdded, watchFeintChild) end)
        end
    end

    local function attachOppState(oppState)
        if not oppState then return end
        local fresh = claimWatch(oppState)
        if fresh then watchFeintAttributes(oppState) end
        attachOppOccupied(oppState:FindFirstChild("Occupied"))
        if fresh and oppState.ChildAdded then
            pcall(function()
                scope:Connect(oppState.ChildAdded, function(c)
                    if c and c.Name == "Occupied" then attachOppOccupied(c) end
                end)
            end)
        end
    end

    pcall(function()
        if not States or not oppChar.Name then return end
        local oppState = States:FindFirstChild(oppChar.Name)
        if oppState then
            attachOppState(oppState)
        end
        if States.ChildAdded then
            scope:Connect(States.ChildAdded, function(c)
                if c and c.Name == oppChar.Name then attachOppState(c) end
            end)
        end
    end)
end

-- Detects M2->M1, M1->M2 rapid feint-cancels, impossible rapid 2nd M2 / changed-buffer cancel,
-- dropped-attack cancel bounces, and trailing packets of an active feint.
-- Returns: isFeintDetected (boolean), shouldFireCounter (boolean)
function DashState.classifyFeintTransition(attackerChar, isHeavy, isUltimate, oppOccupied, pktNow, oppState, attackStr)
    local gapSec = DashState.FEINT_COUNTER_GAP_SEC or 0.22
    if DashState.isFeinting(attackerChar, oppOccupied, oppState) then
        local canEmit = (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
        return true, canEmit
    end
    -- Post-feint tail suppression: ignore companion/follow-up packet fired right after a feint
    if DashState.lastFeintChar == attackerChar
        and (pktNow - (DashState.lastFeintClk or 0)) < (DashState.POST_FEINT_LOCKOUT_SEC or 0.32)
    then
        return true, false
    end
    -- Cross-type rapid cancel (M2 -> M1 or M1 -> M2), impossible rapid 2nd M2, or mid-windup Attacking cancel bounce.
    -- Never treat a follow-up combo attack as a feint if we already dodged or absorbed the previous attack.
    if not isUltimate
        and DashState.lastAtkChar == attackerChar
        and DashState.lastAtkHeavy ~= nil
        and not DashState.lastAtkLanded
        and (DashState.lastDashClk or 0) < (DashState.lastAtkClk or 0)
    then
        local dt = pktNow - (DashState.lastAtkClk or 0)
        local styleOff = STYLE_M2_OFFSET[cachedOppStyleLower] or 0
        if DashState.lastAtkHeavy ~= isHeavy then
            if DashState.lastAtkHeavy == true and isHeavy == false then
                -- M2 -> M1 feint cancel (never shrunk by fast styleOff; extended for slow/held M2 styles)
                local m2Window = (DashState.FEINT_M2_TO_M1_SEC or 0.62) + math.clamp(styleOff, 0, 0.25)
                if activeDodgeThread ~= nil or dt < m2Window then
                    return true, (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
                end
            elseif DashState.lastAtkHeavy == false and isHeavy == true then
                -- M1 -> M2 feint cancel ONLY during early M1 startup (<0.24s); >=0.25s is a genuine M1->M2 combo!
                local m1Window = DashState.FEINT_M1_TO_M2_SEC or 0.24
                if dt < m1Window or (activeDodgeThread ~= nil and dt < (m1Window + 0.02)) then
                    return true, (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
                end
            end
        elseif DashState.lastAtkHeavy == true and isHeavy == true
            and dt >= 0.06 and dt < ((DashState.FEINT_M2_TO_M1_SEC or 0.62) - 0.07)
        then
            -- Impossible to throw two genuine Heavy M2s within 0.55s while the first M2 hasn't landed/been dodged -> FEINT!
            return true, (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
        elseif DashState.lastAtkHeavy == false and isHeavy == false
            and attackStr and DashState.lastAtkRawStr and attackStr ~= DashState.lastAtkRawStr
            and dt >= 0.06 and dt < 0.20
        then
            -- Rapid changed-bitmask packet mid-M1 windup (<0.20s, faster than any real M1->M1 chain) -> FEINT!
            return true, (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
        elseif DashState.oppAttackDroppedClk
            and DashState.oppAttackDroppedClk > (DashState.lastAtkClk or 0)
            and (pktNow - DashState.oppAttackDroppedClk) <= 0.20
            and dt < 0.32
        then
            -- Previous unlanded attack canceled (Attacking -> false) and immediately replaced mid-windup
            return true, (pktNow - (DashState.lastFeintCounterClk or 0)) >= gapSec
        end
    end
    return false, false
end

local function executeScheduledDodge(token, attackerCharacter, scheduledAt, startDist, watchSeq, expireAt)
    if token ~= dodgeGeneration then return end
    activeDodgeThread = nil
    if DashState and token == DashState.lastDispatchedToken then return end
    if DashState and type(watchSeq) == "number" and watchSeq ~= DashState.attackSeq then return end
    if not isCombatActive() or not Config.AutoDodge then return end
    if DashState and DashState.isUltSuppressed and DashState.isUltSuppressed() then return end
    if not cachedOpponent or cachedOpponent ~= attackerCharacter or not cachedOpponent.Parent then return end
    if DashState and type(scheduledAt) == "number" and (scheduledAt <= DashState.lastFeintClk or scheduledAt < DashState.lastHitClk) then
        return
    end
    local nowClk = os.clock()
    if type(expireAt) == "number" and nowClk > expireAt then return end
    if DashState and DashState.lastFeintChar == attackerCharacter and DashState.lastFeintClk > 0
        and (nowClk - DashState.lastFeintClk) < DashState.POST_FEINT_LOCKOUT_SEC
    then
        return
    end
    local oppState = (States and attackerCharacter.Name) and States:FindFirstChild(attackerCharacter.Name) or nil
    local oppOccupied = oppState and oppState:FindFirstChild("Occupied") or nil
    if DashState and DashState.isFeinting and DashState.isFeinting(attackerCharacter, oppOccupied, oppState) then
        if DashState.onOpponentFeint then
            DashState.onOpponentFeint(attackerCharacter, nowClk, true)
        else
            DashState.attackSeq = (DashState.attackSeq or 0) + 1
            DashState.lastFeintClk = nowClk
            DashState.lastFeintChar = attackerCharacter
            DashState.lastAtkHeavy = nil
            DashState.lastAtkChar = nil
            DashState.lastAtkLanded = false
            DashState.statFeints = (DashState.statFeints or 0) + 1
            flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
            if Config.AntiFeint and (nowClk - (DashState.lastFeintCounterClk or 0)) >= (DashState.FEINT_COUNTER_GAP_SEC or 0.25) then
                local oppHrpChk = cachedOppHrp or attackerCharacter:FindFirstChild("HumanoidRootPart")
                local inRangeChk = (not Config.EnforceDistance)
                    or (myHrp and oppHrpChk and getHorizontalDistance(myHrp.Position, oppHrpChk.Position, myHrp.CFrame) <= Config.AutoDodgeDistance)
                if inRangeChk and canCounterNow() and fireM1Punch() ~= false then
                    DashState.lastFeintCounterClk = nowClk
                    DashState.statCounters = (DashState.statCounters or 0) + 1
                end
            end
        end
        return
    end
    if oppOccupied then
        if isOpponentInterrupted and isOpponentInterrupted(oppOccupied) then
            return
        end
        local attackingVal = oppOccupied:FindFirstChild("Attacking")
        if attackingVal and attackingVal.Value == false then
            local hasSwingAnim = false
            local oppHum = type(attackerCharacter.FindFirstChildOfClass) == "function" and attackerCharacter:FindFirstChildOfClass("Humanoid")
            local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
            if oppAnim and type(oppAnim.GetPlayingAnimationTracks) == "function" then
                for _, track in ipairs(oppAnim:GetPlayingAnimationTracks()) do
                    if DashState and DashState.isActionTrack then
                        if DashState.isActionTrack(track) then
                            hasSwingAnim = true
                            break
                        end
                    elseif track.IsPlaying then
                        local tName = track.Name and track.Name:lower() or ""
                        if not (isIgnoredAnimName and isIgnoredAnimName(tName)) then
                            hasSwingAnim = true
                            break
                        end
                    end
                end
            end
            if not hasSwingAnim then
                return
            end
        end
    end

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myHrp then return end
    end
    local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
        and cachedOppHrp
        or (attackerCharacter and attackerCharacter:FindFirstChild("HumanoidRootPart"))
    if not oppHrp or not oppHrp.Parent then return end

    local nowDist = getHorizontalDistance(myHrp.Position, oppHrp.Position, myHrp.CFrame)
    if Config.EnforceDistance and nowDist > Config.AutoDodgeDistance then
        return
    end
    if myHrp.Position and myHrp.Position.X and oppHrp.Position and oppHrp.Position.X then
        local toMeX = myHrp.Position.X - oppHrp.Position.X
        local toMeZ = myHrp.Position.Z - oppHrp.Position.Z
        local mag = math.sqrt(toMeX * toMeX + toMeZ * toMeZ)
        if mag >= 0.05 then
            local dirX, dirZ = toMeX / mag, toMeZ / mag
            -- Box edge facing guard: only skip if opponent is turned away (>90 deg on rim, or facing completely away)
            if oppHrp.CFrame and oppHrp.CFrame.LookVector and oppHrp.CFrame.LookVector.X then
                local look = oppHrp.CFrame.LookVector
                local lookMag = math.sqrt(look.X * look.X + look.Z * look.Z)
                if lookMag >= 0.05 then
                    local facingDot = (look.X * dirX + look.Z * dirZ) / lookMag
                    local onRim = Config.EnforceDistance and nowDist >= math.max(0, Config.AutoDodgeDistance - 1.5)
                    if (onRim and facingDot < 0.0) or facingDot < -0.25 then
                        return
                    end
                end
            end
            if type(startDist) == "number" and oppHrp.AssemblyLinearVelocity then
                local vel = oppHrp.AssemblyLinearVelocity
                local approachSpeed = vel.X * dirX + vel.Z * dirZ
                if approachSpeed < -2.8 and (nowDist - startDist) > 0.45 then
                    return
                end
                -- On the outer edge of the box, abort if opponent is pulling back/spacing rather than committing
                if Config.EnforceDistance and nowDist >= math.max(0, Config.AutoDodgeDistance - 0.55)
                    and (approachSpeed < -0.8 or (nowDist - startDist) > 0.20)
                then
                    return
                end
            end
        end
    end
    local coolingDown = DashState and (nowClk - DashState.lastDashClk) < DashState.DASH_COOLDOWN_SEC
    if coolingDown or not canExecuteDodge() then
        -- Hold active attack for 0ms instant dispatch the moment prior hitstun/dash clears (capped strictly by expireAt)
        local graceDeadline = expireAt or (nowClk + ((DashState and DashState.DODGE_STUN_GRACE_SEC) or 0.20))
        if nowClk < graceDeadline then
            if DashState then
                DashState.pendingDodge = {
                    token = token,
                    attackerCharacter = attackerCharacter,
                    scheduledAt = scheduledAt,
                    startDist = startDist,
                    watchSeq = watchSeq,
                    expireAt = graceDeadline,
                }
            end
            local pollSec = (DashState and DashState.DODGE_STUN_POLL_SEC) or 0.02
            local retryDelay = math.min(pollSec, graceDeadline - nowClk)
            activeDodgeThread = Session:Delay(retryDelay, executeScheduledDodge,
                token, attackerCharacter, scheduledAt, startDist, watchSeq, graceDeadline)
        elseif DashState then
            DashState.pendingDodge = nil
        end
        return
    end

    if DashState then DashState.pendingDodge = nil end
    dodgeGeneration = dodgeGeneration + 1
    if DashState then
        DashState.lastDispatchedToken = token
    end
    if performDirectionalDodge(attackerCharacter) and DashState then
        DashState.lastDashClk = nowClk
        DashState.lastAtkLanded = true
        DashState.lastAtkHeavy = nil
        DashState.statDodges = (DashState.statDodges or 0) + 1
    end
end

function DashState.flushPendingCombatOnReady()
    if not isCombatActive() then return end
    local now = os.clock()
    local pf = DashState.pendingFeintCounter
    if pf then
        DashState.pendingFeintCounter = nil
        if now <= pf.expireAt and pf.attackerCharacter == cachedOpponent and pf.attackerCharacter.Parent
            and (DashState.lastHitClk or 0) <= pf.detectedAt
        then
            if DashState.dispatchFeintCounter and DashState.dispatchFeintCounter(pf.attackerCharacter, now) then
                return
            end
        end
    end
    local pd = DashState.pendingDodge
    if pd then
        DashState.pendingDodge = nil
        if pd.token == dodgeGeneration and now <= pd.expireAt then
            if activeDodgeThread then
                Session:Cancel(activeDodgeThread)
                activeDodgeThread = nil
            end
            executeScheduledDodge(pd.token, pd.attackerCharacter, pd.scheduledAt, pd.startDist, pd.watchSeq, pd.expireAt)
        end
    end
end

local function scheduleDodge(delaySec, attackerCharacter, scheduledAt, startDist, watchSeq)
    cancelPendingDodge()
    local token = dodgeGeneration
    local now = os.clock()
    local grace = (DashState and DashState.DODGE_STUN_GRACE_SEC) or 0.20
    local expireAt = now + delaySec + grace
    if delaySec <= 0.025 then
        -- Zero-latency synchronous dispatch (avoids an extra Heartbeat frame delay on high ping / fast M1)
        executeScheduledDodge(token, attackerCharacter, scheduledAt or now, startDist, watchSeq, expireAt)
        return
    end
    activeDodgeThread = Session:Delay(delaySec, executeScheduledDodge,
        token, attackerCharacter, scheduledAt or now, startDist, watchSeq, expireAt)
end

local function scheduleHeldHeavyWatch(normalDelaySec, attackerCharacter, scheduledAt, startDist, watchSeq)
    cancelPendingDodge()
    local token = dodgeGeneration
    local startTime = os.clock()
    local watchScheduledAt = scheduledAt or startTime
    local maxHeldSec = (DashState and DashState.MAX_HELD_HEAVY_SEC) or 2.0

    local oppState = States and States:FindFirstChild(attackerCharacter.Name)
    local oppOccupied = oppState and oppState:FindFirstChild("Occupied")
    local oppHum = attackerCharacter:FindFirstChildOfClass("Humanoid")
    local oppAnimator = oppHum and oppHum:FindFirstChildOfClass("Animator") or oppHum

    local lastSwingAnimClock = 0
    local feintDetectedByAnim = false
    if oppAnimator and oppAnimator.AnimationPlayed then
        activeHeavyAnimConn = oppAnimator.AnimationPlayed:Connect(function(animTrack)
            if token ~= dodgeGeneration then return end
            local tName = animTrack and animTrack.Name and animTrack.Name:lower() or ""
            local animKind = DashState and DashState.classifyAnimAttackKind and DashState.classifyAnimAttackKind(tName) or nil
            -- Heavy -> Light or explicit Feint/Cancel track during M2 watch is a feint, NEVER a Slugger release!
            if animKind == "feint" or animKind == "light" then
                feintDetectedByAnim = true
                if DashState and DashState.onOpponentFeint then
                    DashState.onOpponentFeint(attackerCharacter, os.clock(), true)
                else
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                end
                return
            end
            if DashState and DashState.isActionTrack then
                if DashState.isActionTrack(animTrack) then
                    lastSwingAnimClock = os.clock()
                end
            else
                if not isIgnoredAnimName(tName) then
                    lastSwingAnimClock = os.clock()
                end
            end
        end)
    end

    activeDodgeThread = Session:Spawn(function()
        local detectedHold = false
        local holdStartClock = 0
        while isRunning and token == dodgeGeneration do
            local now = os.clock()
            local elapsed = now - startTime
            if feintDetectedByAnim then
                dodgeGeneration = dodgeGeneration + 1
                cleanupHeavyAnimConn()
                activeDodgeThread = nil
                return
            end
            if elapsed >= maxHeldSec then
                dodgeGeneration = dodgeGeneration + 1
                cleanupHeavyAnimConn()
                activeDodgeThread = nil
                return
            end
            if (DashState and type(watchSeq) == "number" and watchSeq ~= DashState.attackSeq)
                or not Config.AutoDodge or not isCombatActive()
                or (DashState and DashState.isUltSuppressed and DashState.isUltSuppressed())
                or (DashState and (DashState.lastFeintClk >= watchScheduledAt or DashState.lastHitClk > watchScheduledAt))
                or not attackerCharacter.Parent
                or isOpponentInterrupted(oppOccupied)
            then
                dodgeGeneration = dodgeGeneration + 1
                cleanupHeavyAnimConn()
                activeDodgeThread = nil
                return
            end
            if DashState and DashState.isFeinting and DashState.isFeinting(attackerCharacter, oppOccupied, oppState) then
                cleanupHeavyAnimConn()
                if DashState.onOpponentFeint then
                    DashState.onOpponentFeint(attackerCharacter, now, true)
                else
                    dodgeGeneration = dodgeGeneration + 1
                    activeDodgeThread = nil
                    DashState.attackSeq = (DashState.attackSeq or 0) + 1
                    DashState.lastFeintClk = now
                    DashState.lastFeintChar = attackerCharacter
                    DashState.lastAtkHeavy = nil
                    DashState.lastAtkChar = nil
                    DashState.lastAtkLanded = false
                    DashState.statFeints = (DashState.statFeints or 0) + 1
                    flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
                    if Config.AntiFeint and (now - (DashState.lastFeintCounterClk or 0)) >= (DashState.FEINT_COUNTER_GAP_SEC or 0.25) then
                        local oppHrpChk = cachedOppHrp or attackerCharacter:FindFirstChild("HumanoidRootPart")
                        local inRangeChk = (not Config.EnforceDistance)
                            or (myHrp and oppHrpChk and getHorizontalDistance(myHrp.Position, oppHrpChk.Position, myHrp.CFrame) <= Config.AutoDodgeDistance)
                        if inRangeChk and canCounterNow() and fireM1Punch() ~= false then
                            DashState.lastFeintCounterClk = now
                            DashState.statCounters = (DashState.statCounters or 0) + 1
                        end
                    end
                end
                return
            end

            local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
            local holdingNow = isOpponentHoldingHeavy(attackerCharacter, oppState, oppOccupied, oppAnimator, cachedOppStyleLower)
            if holdingNow then
                if not detectedHold then
                    detectedHold = true
                    holdStartClock = now
                    flashAttackTelegraph(COLOR_TELEGRAPH_HOLD, 0.90)
                elseif lastSwingAnimClock > holdStartClock and (now - holdStartClock) >= 0.04 then
                    -- New heavy release swing played while holding -> released
                    break
                end
            elseif detectedHold then
                -- If Attacking already flipped false without a new heavy swing, treat as canceled/feinted
                if attackingVal and attackingVal.Value == false and lastSwingAnimClock <= holdStartClock then
                    if DashState then DashState.oppAttackDroppedClk = now end
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end
                break
            else
                if elapsed >= 0.18 and attackingVal and attackingVal.Value == false then
                    -- Heavy windup aborted early before releasing
                    if DashState then DashState.oppAttackDroppedClk = now end
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end
                if elapsed >= normalDelaySec then
                    -- Standard unheld heavy timing reached
                    cleanupHeavyAnimConn()
                    local grace = (DashState and DashState.DODGE_STUN_GRACE_SEC) or 0.20
                    executeScheduledDodge(token, attackerCharacter, watchScheduledAt, startDist, watchSeq,
                        startTime + normalDelaySec + grace)
                    return
                end
            end

            task.wait(0.01)
        end

        cleanupHeavyAnimConn()
        if not isRunning or token ~= dodgeGeneration or feintDetectedByAnim then return end
        if DashState and DashState.isFeinting and DashState.isFeinting(attackerCharacter, oppOccupied, oppState) then
            if DashState.onOpponentFeint then
                DashState.onOpponentFeint(attackerCharacter, os.clock(), true)
            else
                dodgeGeneration = dodgeGeneration + 1
                activeDodgeThread = nil
            end
            return
        end
        if DashState and type(watchSeq) == "number" and watchSeq ~= DashState.attackSeq then
            return
        end

        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.35)
        local releaseWait = math.max(0.03, Config.HeavyReleaseDelay - getAdaptiveOffsetSec())
        local releaseNow = os.clock()
        local grace = (DashState and DashState.DODGE_STUN_GRACE_SEC) or 0.20
        activeDodgeThread = Session:Delay(releaseWait, executeScheduledDodge,
            token, attackerCharacter, watchScheduledAt, startDist, watchSeq, releaseNow + releaseWait + grace)
    end)
end

local function bindAttackListener()
    if UseSpecial and UseSpecial.Event then
        trackConn("SpecialAbilityUsed", UseSpecial.Event:Connect(function()
            if not isRunning or not Config.InfiniteAbility then return end
            local abilInst = AbilityState and AbilityState.watchInst
            if not abilInst or not abilInst.Parent then
                abilInst = findAbilityEnergyObj()
                if abilInst then syncAbilityWatcher(abilInst) end
            end
            if abilInst and abilInst.Parent then
                AbilityState.loopStopped = false
                AbilityState.bounceCount = 0
                scheduleAbilityRefill(abilInst, AbilityState.AFTER_USE_SEC, false)
            end
        end))
    end
    if TryPunch and TryPunch.Event then
        trackConn("MobileTryPunch", TryPunch.Event:Connect(function()
            if not isCombatActive() or not Config.PerfectPunch then return end
            local now = os.clock()
            if DashState and (now - DashState.m1LastScriptPunchClk) < 0.06 then return end
            lastManualM1Clock = now
            lastPunchAttempt = now
            local m2Lock = (DashState and DashState.LOCAL_M2_LOCKOUT_SEC) or 0.70
            if not isHoldingM2 and (now - lastManualM2Clock) >= m2Lock and DashState and DashState.tryStartMobileM1Hold then
                DashState.tryStartMobileM1Hold()
            end
        end))
    end
    -- Optional secondary feint remotes (if the arena exposes a dedicated Feint/Cancel RemoteEvent)
    pcall(function()
        local remFolder = ReplicatedStorage and ReplicatedStorage:FindFirstChild("RemoteEvents")
        if not remFolder then return end
        for _, rem in ipairs(remFolder:GetChildren()) do
            if rem ~= ReplicateTryAttack and rem:IsA("RemoteEvent") and rem.Name then
                local rLow = rem.Name:lower()
                if string.find(rLow, "feint", 1, true) then
                    trackConn("ExtraFeint_" .. rem.Name, rem.OnClientEvent:Connect(function(...)
                        if not isCombatActive() or not cachedOpponent then return end
                        local args = table.pack(...)
                        local matched = false
                        for i = 1, args.n do
                            local a = args[i]
                            if a == cachedOpponent or a == cachedOppName then
                                matched = true
                                break
                            elseif type(a) == "table" and (a[1] == cachedOpponent or a[2] == cachedOpponent or a.Character == cachedOpponent) then
                                matched = true
                                break
                            end
                        end
                        if matched and DashState and DashState.onOpponentFeint then
                            if DashState.isUltSuppressed and DashState.isUltSuppressed() then return end
                            DashState.onOpponentFeint(cachedOpponent, os.clock(), true)
                        end
                    end))
                end
            end
        end
    end)
    if not ReplicateTryAttack then return end
trackConn("ReplicateAttack", ReplicateTryAttack.OnClientEvent:Connect(function(payload)
    if not isCombatActive() then return end
    if type(payload) ~= "table" then return end

    local attackerCharacter = payload[2]
    if not attackerCharacter then
        return
    end

    -- Zero-Copy Binary Buffer String Extraction (bounds-checked)
    local rawBuf: any = payload[1]
    local attackStr
    if type(rawBuf) == "buffer" then
        local bLen = buffer.len(rawBuf)
        if bLen < 6 then return end
        local strLen = buffer.readu32(rawBuf, 2)
        if strLen < 4 or (6 + strLen) > bLen then return end
        attackStr = buffer.readstring(rawBuf, 6, strLen)
    elseif type(rawBuf) == "string" then
        attackStr = rawBuf
    else
        return
    end

    local payloadFeintFlag = (payload.Feint == true) or (payload.IsFeint == true)
        or (payload[3] == true)
        or (type(payload[3]) == "string" and string.find(payload[3]:lower(), "feint", 1, true) ~= nil)
    if not attackStr then return end
    local strHasFeint = string.find(attackStr:lower(), "feint", 1, true) ~= nil
    if #attackStr < 20 and not strHasFeint and not payloadFeintFlag then return end

    -- Zero-allocation direct byte evaluation + resilient feint bit/flag detection
    local isHeavy    = (#attackStr >= 5) and (string.byte(attackStr, 5) == 49) or false
    local isUltimate = (#attackStr >= 6) and (string.byte(attackStr, 6) == 49) or false
    local b20        = (#attackStr >= 20) and string.byte(attackStr, 20) or nil
    local isFeint    = (b20 == 49) or (b20 == 1) or strHasFeint or payloadFeintFlag

    -- Authoritative Self-Packet Awareness (Local Ult Safe, Mobile Heavy Lockout & Mobile Light Hold)
    if attackerCharacter == myChar then
        local now = os.clock()
        if DashState then
            if isUltimate and Config.UltSafeLogic then
                DashState.localUltActive = true
                DashState.localUltUntil = now + (DashState.LOCAL_ULT_MAX_SEC or 8.0)
                cancelPendingDodge()
                stopPerfectPunchChain()
                return
            end
            DashState.localUltActive = false
            if isHeavy and not isFeint then
                lastManualM2Clock = now
                stopPerfectPunchChain()
            elseif not isFeint and Config.PerfectPunch
                and (now - (DashState.m1LastScriptPunchClk or 0)) >= 0.12
                and not isHoldingM2
                and (now - lastManualM2Clock) >= (DashState.LOCAL_M2_LOCKOUT_SEC or 0.70)
            then
                lastManualM1Clock = now
                if DashState.tryStartMobileM1Hold then DashState.tryStartMobileM1Hold() end
            end
        end
        return
    end

    refreshOpponentCache()
    if not cachedOpponent or attackerCharacter ~= cachedOpponent then
        return
    end
    if cachedOppStyleLower == "" then
        syncOpponentStyle()
    end

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myHrp then return end
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
    end
    local oppHrp = cachedOppHrp
    if not oppHrp then return end

    -- Horizontal Square Box (Chebyshev XZ) distance matches the 3D floor square 1:1 (accurate on sides & corners).
    -- Always track Ult Safe and feint transitions even when Packet #1 starts outside the box edge.
    local currentDistance = getHorizontalDistance(myHrp.Position, oppHrp.Position, myHrp.CFrame)
    local pktNow = os.clock()

    -- Ult Safe Guard: pause dodge/counter during our own Ult or against Enemy White Ash Counter-Ult
    if DashState and Config.UltSafeLogic then
        if DashState.isLocalUsingUlt and DashState.isLocalUsingUlt() then
            cancelPendingDodge()
            return
        end
        local oppStateUlt = States and attackerCharacter.Name and States:FindFirstChild(attackerCharacter.Name)
        local oppOccUlt = oppStateUlt and oppStateUlt:FindFirstChild("Occupied")
        if isUltimate and (cachedOppStyleLower == "white ash" or cachedOppStyleLower == "whiteash") then
            DashState.oppPassiveUltChar = attackerCharacter
            DashState.oppPassiveUltUntil = pktNow + (DashState.ENEMY_PASSIVE_ULT_SEC or 7.5)
            cancelPendingDodge()
            stopPerfectPunchChain()
            flashAttackTelegraph(COLOR_TELEGRAPH_HOLD, 0.90)
            return
        elseif not isUltimate and not isFeint and attackerCharacter == DashState.oppPassiveUltChar then
            DashState.oppPassiveUltUntil = 0
        end
        if DashState.isEnemyPassiveUltActive and DashState.isEnemyPassiveUltActive(attackerCharacter, oppOccUlt) then
            cancelPendingDodge()
            stopPerfectPunchChain()
            return
        end
    end

    local shouldCounterFeint = true
    if DashState then
        if not isFeint then
            local oppState = States and attackerCharacter.Name and States:FindFirstChild(attackerCharacter.Name)
            local oppOcc = oppState and oppState:FindFirstChild("Occupied")
            if DashState.classifyFeintTransition then
                local feintHit, emitCounter = DashState.classifyFeintTransition(attackerCharacter, isHeavy, isUltimate, oppOcc, pktNow, oppState, attackStr)
                if feintHit then
                    isFeint = true
                    shouldCounterFeint = emitCounter
                end
            end
        else
            shouldCounterFeint = (pktNow - (DashState.lastFeintCounterClk or 0)) >= (DashState.FEINT_COUNTER_GAP_SEC or 0.22)
        end

        if not isFeint then
            local pktSig = tostring(attackerCharacter) .. ":" .. (isHeavy and "1" or "0") .. (isUltimate and "1" or "0")
            if pktSig == DashState.lastPktSig and (pktNow - DashState.lastPktClk) < 0.06 then
                return
            end
            DashState.lastPktSig = pktSig
            DashState.lastPktClk = pktNow
        end
    end

    -- Strict 1:1 square box range for Auto Dodge & Auto Counter M2 (never auto-dash outside the visible 3D floor box)
    local effectiveRange = math.min(Config.AutoDodgeDistance, MAX_FEATURE_RANGE)
    local inCombatRange = (not Config.EnforceDistance) or (currentDistance <= effectiveRange)

    -- Ghost Style Instant Counter Pulse (only inside combat range and never on feints)
    if Config.GhostAbilityCounter and cachedMyStyleLower == "ghost" and not isFeint and inCombatRange and UseSpecial then
        UseSpecial:Fire({ PushDirection = "Down" })
        UseSpecial:Fire({ PushDirection = "Up" })
    end

    -- Priority 1: Feint (explicit byte 20/flag, feint state/anim/sound, OR rapid M2->M1 / M1->M2 cancel)
    if isFeint then
        if DashState and DashState.onOpponentFeint then
            DashState.onOpponentFeint(attackerCharacter, pktNow, shouldCounterFeint)
            return
        end
        if DashState then
            DashState.attackSeq = (DashState.attackSeq or 0) + 1
            DashState.lastFeintClk = pktNow
            DashState.lastFeintChar = attackerCharacter
            DashState.lastAtkHeavy = nil
            DashState.lastAtkChar = nil
            DashState.lastAtkLanded = false
            DashState.oppAttackDroppedClk = 0
            if shouldCounterFeint then
                DashState.statFeints = (DashState.statFeints or 0) + 1
            end
        end
        cancelPendingDodge()
        flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
        if not Config.AntiFeint or not shouldCounterFeint then
            return
        end
        if inCombatRange and canCounterNow() and fireM1Punch() ~= false then
            if DashState then
                DashState.lastFeintCounterClk = pktNow
                DashState.statCounters = (DashState.statCounters or 0) + 1
            end
        end
        return
    end

    -- Record clean non-feint attack for cross-type feint detection & sequence invalidation
    local watchSeq = nil
    if DashState then
        DashState.attackSeq = (DashState.attackSeq or 0) + 1
        watchSeq = DashState.attackSeq
        DashState.lastAtkClk = pktNow
        DashState.lastAtkHeavy = if isUltimate then nil else isHeavy
        DashState.lastAtkChar = attackerCharacter
        DashState.lastAtkLanded = false
        DashState.lastAtkRawStr = attackStr
        DashState.lastAtkTrackId = (isHeavy and not isUltimate and DashState.captureActiveTrackId)
            and DashState.captureActiveTrackId(attackerCharacter)
            or nil
        DashState.oppAttackDroppedClk = 0
    end

    local isHeavyAttack = isHeavy and not isUltimate

    -- Priority 2: Counter M2 (works even out of Block); dispatch failures fall through to Auto Dodge.
    local m2CounterReady = canCounterNow()
        or (DashState and DashState.canCounterCombatNow and DashState.canCounterCombatNow(false))
    if isHeavyAttack and Config.AutoCounter and inCombatRange and m2CounterReady then
        cancelPendingDodge()
        if fireM1Punch() then
            if DashState then DashState.statCounters = (DashState.statCounters or 0) + 1 end
            flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
            return
        end
    end

    -- Visual Attack Telegraph (runs after scheduling counter/dodge so it never delays reaction)
    if isUltimate then
        flashAttackTelegraph(COLOR_TELEGRAPH_ULT, 0.48)
    elseif isHeavy then
        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
    else
        flashAttackTelegraph(COLOR_TELEGRAPH_M1, 0.28)
    end

    -- Priority 3: Auto Dodge Gate (always schedule during prior hitstun so post-hit Heavy M2 dodges right on time)
    if not Config.AutoDodge or not inCombatRange then
        return
    end

    if refreshPingCache and (cachedPingMs == nil or (DashState and (pktNow - (DashState.lastPingRefreshClk or 0)) > 1.5)) then
        refreshPingCache()
    end
    local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
    local effDelay = getEffectiveDelay(baseDelay, isHeavyAttack, isUltimate)

    if isHeavyAttack and Config.DetectHeldHeavy then
        scheduleHeldHeavyWatch(effDelay, attackerCharacter, pktNow, currentDistance, watchSeq)
    else
        scheduleDodge(effDelay, attackerCharacter, pktNow, currentDistance, watchSeq)
    end
end))
end
bindAttackListener()

-- Async retry keeps UI visible immediately if executed in lobby or before arena remotes replicate.
if not ReplicateTryAttack or not TryPunch or not TryDash or not UseSpecial or not States then
    Session:Spawn(function()
        while isRunning and Session.active do
            local okDep, deps = pcall(resolveGameDependencies)
            if okDep and type(deps) == "table" and isRunning and Session.active then
                GameDependencies = deps
                PlayerScripts = deps.PlayerScripts
                ReplicateTryAttack = deps.ReplicateTryAttack
                TryPunch = deps.TryPunch
                TryDash = deps.TryDash
                UseSpecial = deps.UseSpecial
                States = deps.States
                DashState.loadStylesModule()
                installMoveVectorHook()
                bindStatesFolder()
                bindAttackListener()
                if updateTelemetryUI then pcall(updateTelemetryUI) end
                notifyUser("RZO HUB", "Arena remotes connected.", true)
                return
            end
            task.wait(1.0)
        end
    end)
end

-- =============================================================================
-- UNLOAD & CLEANUP HANDLER
-- =============================================================================
if not Session.active then return false end
ENV.UNLOAD_RZOUBG = function()
    if not isRunning then return end
    isRunning = false
    Session:Destroy()
end

-- Window close delegates to the same idempotent teardown.
pcall(function()
    local root = Window.__instance
    local function onDestroy()
        if isRunning and ENV.RZOUBG_SESSION == Session and ENV.UNLOAD_RZOUBG then ENV.UNLOAD_RZOUBG() end
    end
    if root then
        trackConn("WindowDestroying", root.Destroying:Connect(onDestroy))
    end
    local body = Window.Structures and Window.Structures.Body
    if body and body ~= root and body.Destroying then
        trackConn("WindowBodyDestroying", body.Destroying:Connect(onDestroy))
    end
end)

if not configLoaded and DashState.configLoadStatus ~= "missing" then
    notifyUser("Config Not Loaded", tostring(DashState.configLoadDetail), true)
end
notifyUser("RZO HUB", "Frosted Dark HD ready.")
return true
end

local initialized, failure = xpcall(initialize, function(message) return tostring(message) end)
if not initialized or failure == false then
    Session:Destroy()
    if not initialized then
        warn("[RZO HUB] Initialization failed:", failure)
        pcall(function()
            local sg = getService("StarterGui")
            sg:SetCore("SendNotification", {
                Title = "RZO HUB Error",
                Text = tostring(failure):sub(1, 140),
                Duration = 8,
            })
        end)
    end
end
