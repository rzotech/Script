-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- RZO HUB - Untitled Boxing Game (UBG) [CASCADE UI LIGHT/HD EDITION]
-- UI Framework: Cascade UI Library (White & Obsidian Black HD Theme)
-- Systems: Packet Interception, Directional Auto-Dodge, Anti-Feint, Auto-Counter,
--          Perfect Punch (0.0-1.0ms M1 Chain), Ping-Adaptive & Style-Aware M2
-- Features: JSON Config Auto-Save/Load, Event-Driven POV/FOV, 3D Range Ring,
--           Modal Mouse Unlocker, Lightweight Spring/Tween Floating Toggle Pill
-- =============================================================================

-- Universal Executor Environment & sUNC Service Cloning
local ENV = (type(getgenv) == "function" and getgenv()) or _G
local safeClone = (type(cloneref) == "function") and cloneref or function(inst) return inst end

local function getService(name)
    return safeClone(game:GetService(name))
end

if ENV.LOADED_RZOUBG then
    pcall(function()
        if ENV.UNLOAD_RZOUBG then
            ENV.UNLOAD_RZOUBG()
        end
    end)
end

-- Core Engine Services
local Players = getService("Players")
local Workspace = getService("Workspace")
local ReplicatedStorage = getService("ReplicatedStorage")
local UserInputService = getService("UserInputService")
local RunService = getService("RunService")
local HttpService = getService("HttpService")
local Stats = getService("Stats")
local TweenService = getService("TweenService")
local StarterGui = getService("StarterGui")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then warn("[RZO HUB] A local player is required."); return end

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

-- Resolve game prerequisites before creating UI or changing the cursor.
local dependenciesOk, GameDependencies = pcall(resolveGameDependencies)
if not dependenciesOk then
    warn("[RZO HUB] Startup stopped:", GameDependencies)
    ENV.LOADED_RZOUBG = nil
    return
end
ENV.LOADED_RZOUBG = true
local PlayerScripts = GameDependencies.PlayerScripts
local CurrentCamera = GameDependencies.Camera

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
    AntiFeintDistance = 8.0,
    AutoCounter = false,
    AutoCounterDistance = 6.5,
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

-- Lifecycle & State Flags
local isRunning = true
local isMenuOpen = true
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
local saveDebounceThread = nil

local Connections = {}
local PropertyLocks = {}

local function trackConn(key, conn)
    if not conn then return nil end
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
        pcall(task.cancel, activeDodgeThread)
        activeDodgeThread = nil
    end
    cleanupHeavyAnimConn()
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
        if data.AutoCounterDistance == 7.5 then candidate.AutoCounterDistance = 6.5 end
        if data.UltDelay == 0.38 then candidate.UltDelay = 0.36 end
    end
    if version < 4 then candidate.SmartStaminaGuard = false end
    if version < 6 then candidate.AutoCounter = false end
    candidate.ConfigVersion = 6
    return candidate
end

local function saveConfigToDisk()
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
    end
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
        if isfile(CONFIG_FILE) then
            local previous = readfile(CONFIG_FILE)
            if type(previous) ~= "string" or #previous > MAX_CONFIG_BYTES then error("Cannot safely back up previous config.") end
            writefile(CONFIG_FILE .. ".bak", previous)
        end
        writefile(CONFIG_FILE, encoded)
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
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
    end
    if not isRunning or not Config.AutoSave or configWriteBlocked then return end
    saveDebounceThread = task.delay(0.4, function()
        saveDebounceThread = nil
        if isRunning and Config.AutoSave and not configWriteBlocked then
            local ok, failure = saveConfigToDisk()
            if not ok then warn("[RZO HUB] Auto-save failed:", failure) end
        end
    end)
end

local function loadConfigFromDisk()
    if type(isfile) ~= "function" or type(readfile) ~= "function" then
        configWriteBlocked = true
        return false, "unavailable", "Filesystem APIs are unavailable."
    end
    local existsOk, exists = pcall(isfile, CONFIG_FILE)
    if not existsOk then configWriteBlocked = true; return false, "read_error", tostring(exists) end
    if not exists then configWriteBlocked = false; return false, "missing", "No saved configuration file." end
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
    configWriteBlocked = false
    return true, "loaded"
end

local configLoaded, configLoadStatus, configLoadDetail = loadConfigFromDisk()

-- =============================================================================
-- CASCADE UI LIBRARY LOADER & WHITE/BLACK HD THEME
-- =============================================================================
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
    local size = math.floor((#source + 8) / 64 + 1) * 64
    local message = buffer.create(size)
    buffer.writestring(message, 0, source)
    buffer.writeu8(message, #source, 0x80)
    for index = 0, 7 do
        buffer.writeu8(message, size - 1 - index, math.floor((#source * 8) / 2 ^ (8 * index)) % 256)
    end
    local words = table.create(64, 0)
    local bxor, band, bnot, rotate, shift = bit32.bxor, bit32.band, bit32.bnot, bit32.rrotate, bit32.rshift
    local modulus = 4294967296
    for offset = 0, size - 1, 64 do
        for index = 1, 16 do
            local pos = offset + (index - 1) * 4
            words[index] = buffer.readu8(message, pos) * 0x1000000 + buffer.readu8(message, pos + 1) * 0x10000
                + buffer.readu8(message, pos + 2) * 0x100 + buffer.readu8(message, pos + 3)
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
    local okGet, body = pcall(function() return game:HttpGet(url) end)
    if okGet and type(body) == "string" and #body > 1000 then
        return body
    end
    local reqFn = request or http_request or (syn and syn.request)
    if type(reqFn) == "function" then
        local okReq, resp = pcall(reqFn, { Url = url, Method = "GET" })
        if okReq and type(resp) == "table" and type(resp.Body) == "string" and #resp.Body > 1000 then
            return resp.Body
        end
    end
    error("HTTP fetch failed for " .. url)
end

local uiOk, Cascade = false, nil
local lastLoadErr = "unknown error"

-- 1. Try the pinned local cache, verifying the bytes before execution.
pcall(function()
    if isfile and readfile and isfile(CASCADE_CACHE) then
        local cachedSrc = readfile(CASCADE_CACHE)
        local lib = compileCascadeSource(cachedSrc)
        uiOk = true
        Cascade = lib
    end
end)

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

if not uiOk or type(Cascade) ~= "table" then
    warn("[RZO HUB] Failed to load Cascade UI:", lastLoadErr)
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = "RZO HUB",
            Text = "Failed to load Cascade UI: " .. lastLoadErr:sub(1, 90),
            Duration = 6,
        })
    end)
    ENV.LOADED_RZOUBG = nil
    return
end

local function notifyUser(title, content, force)
    if not force and not Config.EnableNotifications then return end
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title,
            Text = content,
            Duration = 2,
        })
    end)
end

local function Icon(...)
    for _, name in ipairs({ ... }) do
        if Cascade.Symbols and Cascade.Symbols[name] then
            return Cascade.Symbols[name]
        end
    end
    return Cascade.Symbols and Cascade.Symbols["boltFill"]
end

-- Frosted Black Translucent Blur + Crisp White Glass Core (Cascade v1.4.0 Dark Theme tuned)
local FrostedBlackWhiteAccent
do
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

    FrostedBlackWhiteAccent = {
        _id = "FrostedMonochromeHD",
        Dark  = buildFrostedDark(),
        Light = buildFrostedDark(),
    }
    if Cascade.Accents then
        Cascade.Accents.FrostedMonochromeHD = FrostedBlackWhiteAccent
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
end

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

local App = Cascade.New({
    Name = "RZO HUB",
    WindowPill = true,
    Theme = (Cascade.Themes and Cascade.Themes.Dark) or (Cascade.Themes and Cascade.Themes.Light),
    Accent = FrostedBlackWhiteAccent,
})

local WindowSize = UDim2.fromOffset(660, 440)
pcall(function()
    local cam = Workspace.CurrentCamera
    if cam then
        local vp = cam.ViewportSize
        WindowSize = UDim2.fromOffset(
            math.clamp(math.floor(vp.X - 40), 420, 680),
            math.clamp(math.floor(vp.Y - 40), 300, 460)
        )
    end
end)

local Window = App:Window({
    Title = "RZO HUB",
    Subtitle = "Untitled Boxing Game",
    Size = WindowSize,
    Searching = false,
    Resizable = true,
    Draggable = true,
    Dropshadow = Config.Dropshadow,
    UIBlur = Config.UIBlur,
})
pcall(function() Window.Maximized = false end)

pcall(function()
    local rootInst = rawget(App, "__instance") or rawget(Window, "__instance")
    if typeof(rootInst) == "Instance" then
        for _, desc in ipairs(rootInst:GetDescendants()) do
            polishCascadeInstance(desc)
        end
        trackConn("CascadePolish", rootInst.DescendantAdded:Connect(polishCascadeInstance))
    end
end)

-- =============================================================================
-- MODAL MOUSE UNLOCKER (ACTIVE ONLY WHILE MENU IS OPEN)
-- =============================================================================
local currentToggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K
local modalGui = nil
local modalBtn = nil
local settingMouseState = false
local savedMouseIconEnabled = UserInputService.MouseIconEnabled
local savedMouseBehavior = UserInputService.MouseBehavior
local updateTelemetryUI = nil

do
    local ok, pGui = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if ok and pGui then
        modalGui = Instance.new("ScreenGui")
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
    if not isMenuOpen then return end
    settingMouseState = true
    pcall(function()
        UserInputService.MouseIconEnabled = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    end)
    settingMouseState = false
end

local function restoreMouseState()
    settingMouseState = true
    pcall(function()
        UserInputService.MouseIconEnabled = savedMouseIconEnabled
        UserInputService.MouseBehavior = savedMouseBehavior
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
        applyMouseUnlock()
        task.defer(applyMouseUnlock)
        if updateTelemetryUI then
            task.defer(updateTelemetryUI)
        end
    elseif wasOpen then
        restoreMouseState()
        task.defer(restoreMouseState)
    end
end

local function syncMenuOpenFromWindow()
    local okMin, minimized = pcall(function() return Window.Minimized end)
    if okMin and type(minimized) == "boolean" then
        local open = not minimized
        if open ~= isMenuOpen then
            setMenuOpenState(open)
        elseif open then
            applyMouseUnlock()
        end
    end
end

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
task.spawn(function()
    while isRunning and ENV.LOADED_RZOUBG do
        syncMenuOpenFromWindow()
        task.wait(0.15)
    end
end)

-- =============================================================================
-- LIGHTWEIGHT MONOCHROME FLOATING TOGGLE PILL (TWEEN-DRIVEN, ZERO RENDER LOOP)
-- =============================================================================
local floatingGui = nil
do
    local parent = (type(gethui) == "function" and gethui()) or getService("CoreGui")
    pcall(function()
        local old = parent:FindFirstChild("RZO_UBGFloatingPill")
        if old then old:Destroy() end
    end)

    floatingGui = Instance.new("ScreenGui")
    floatingGui.Name = "RZO_UBGFloatingPill"
    floatingGui.ResetOnSpawn = false
    floatingGui.DisplayOrder = 999998
    floatingGui.Enabled = Config.ShowToggleIcon
    local okP = pcall(function() floatingGui.Parent = parent end)
    if not okP or not floatingGui.Parent then
        local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if pGui then floatingGui.Parent = pGui end
    end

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

    local dragging, moved, dragStart, startPos = false, false, nil, nil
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
        TweenService:Create(ring, info, { Size = UDim2.fromScale(1.85, 1.85) }):Play()
        TweenService:Create(rs, info, { Transparency = 1 }):Play()
        task.delay(0.5, function() pcall(function() ring:Destroy() end) end)
    end

    trackConn(nil, btn.MouseEnter:Connect(function()
        TweenService:Create(scaleObj, hoverTween, { Scale = 1.08 }):Play()
    end))
    trackConn(nil, btn.MouseLeave:Connect(function()
        TweenService:Create(scaleObj, hoverTween, { Scale = 1.0 }):Play()
    end))
    trackConn(nil, btn.InputBegan:Connect(function(input)
        if isPress(input) then
            dragging, moved = true, false
            dragStart, startPos = input.Position, btn.Position
            TweenService:Create(scaleObj, hoverTween, { Scale = 0.92 }):Play()
        end
    end))
    trackConn(nil, UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - dragStart
            if d.Magnitude > 7 then moved = true end
            if moved then
                btn.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end))
    trackConn(nil, btn.InputEnded:Connect(function(input)
        if isPress(input) and dragging then
            dragging = false
            TweenService:Create(scaleObj, hoverTween, { Scale = 1.0 }):Play()
            if not moved then
                playRipple()
                pcall(function() Window.Minimized = not Window.Minimized end)
                syncMenuOpenFromWindow()
            end
        end
    end))
end

local function setFloatingIconVisible(visible)
    if floatingGui then
        floatingGui.Enabled = visible and true or false
    end
end

-- =============================================================================
-- REMOTES, STATE & MOVEMENT HOOK
-- =============================================================================
local ReplicateTryAttack = GameDependencies.ReplicateTryAttack
local TryPunch = GameDependencies.TryPunch
local TryDash = GameDependencies.TryDash
local UseSpecial = GameDependencies.UseSpecial
local States = GameDependencies.States
local myState = States:FindFirstChild(LocalPlayer.Name) or States:WaitForChild(LocalPlayer.Name, 2)
local Occupied = myState and myState:FindFirstChild("Occupied") or nil
local PlayerData = myState and myState:FindFirstChild("PlayerData") or nil
local CharacterData = myState and myState:FindFirstChild("CharacterData") or nil

local StylesModule = {}
do
    local ok, mod = pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local styles = modules and modules:FindFirstChild("Styles")
        return styles and require(styles) or {}
    end)
    if ok and type(mod) == "table" then
        StylesModule = mod
    end
end

-- Pre-allocated Constant Direction Vectors (Zero Runtime Allocation)
local VEC_FORWARD  = Vector3.new(0, 0, -1)
local VEC_BACKWARD = Vector3.new(0, 0, 1)
local VEC_LEFT     = Vector3.new(-1, 0, 0)
local VEC_RIGHT    = Vector3.new(1, 0, 0)
local VEC_ZERO     = Vector3.zero

-- PlayerModule Movement Vector Hook (safe pcall guard)
local Controls = nil
local rawGetMoveVector = nil
local activeSpoofVector = nil

pcall(function()
    local pmScript = PlayerScripts:WaitForChild("PlayerModule", 5)
    if pmScript then
        local pm = require(pmScript)
        Controls = pm and pm:GetControls()
        if Controls and Controls.GetMoveVector then
            rawGetMoveVector = Controls.GetMoveVector
            function Controls:GetMoveVector()
                if activeSpoofVector then
                    if activeSpoofVector == "Right" then return VEC_RIGHT end
                    if activeSpoofVector == "Left" then return VEC_LEFT end
                    if activeSpoofVector == "Forward" then return VEC_FORWARD end
                    if activeSpoofVector == "Backward" then return VEC_BACKWARD end
                end
                if self.activeController then
                    return self.activeController:GetMoveVector()
                end
                return VEC_ZERO
            end
        end
    end
end)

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

local BASELINE_PING_MS = 60
local MIN_EFFECTIVE_DELAY = 0.04
local MIN_M2_EFFECTIVE_DELAY = 0.22
local cachedPingMs = BASELINE_PING_MS

local STYLE_M2_OFFSET = {
    ghost = -0.05,
    chronos = -0.05,
    ["hands low"] = -0.05,
    counter = -0.05,
    shotgun = -0.04,
    freedom = -0.04,
    kimura = -0.04,
    ["long guard"] = -0.04,
    trickster = -0.04,
    smash = 0.13,
    ["iron fist"] = 0.14,
    slugger = 0.12,
    hammer = 0.12,
    turtle = 0.10,
}

local function findFirstChildByNames(parent, names)
    if not parent then return nil end
    for _, name in ipairs(names) do
        local found = parent:FindFirstChild(name)
        if found then return found end
    end
    return nil
end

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
    if ok and type(val) == "number" and val > 0 then
        cachedPingMs = val
    end
end

local function getAdaptiveOffsetSec()
    if not Config.PingAdaptive or cachedPingMs <= 0 then
        return 0
    end
    return math.clamp((cachedPingMs - BASELINE_PING_MS) * 0.001, 0, 0.14)
end

local function getM2StyleOffsetSec()
    if not Config.SmartM2StyleOffset then
        return 0
    end
    return STYLE_M2_OFFSET[cachedOppStyleLower] or 0
end

local function getEffectiveDelay(baseDelay, isHeavyAttack)
    local adjusted = baseDelay - getAdaptiveOffsetSec()
    if isHeavyAttack then
        adjusted = adjusted + getM2StyleOffsetSec()
        return math.max(MIN_M2_EFFECTIVE_DELAY, adjusted)
    end
    return math.max(MIN_EFFECTIVE_DELAY, adjusted)
end

local function getStaminaPercent()
    if not cachedStaminaObj or not cachedStaminaObj.Parent then
        return nil
    end
    local raw = tonumber(cachedStaminaObj.Value)
    if not raw then return nil end
    local maxObj = CharacterData and findFirstChildByNames(CharacterData, { "MaxStamina", "MaxEnergy" })
    local maxVal = maxObj and tonumber(maxObj.Value)
    if maxVal and maxVal > 0 then
        return (raw / maxVal) * 100
    end
    if raw >= 0 and raw <= 1.05 then
        return raw * 100
    end
    return raw
end

local LOCAL_M1_LOCKOUT_SEC = 0.22
local LOCAL_M2_LOCKOUT_SEC = 0.70

local function isCharacterBusy()
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return true end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return true end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return true end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then return true end
    if cachedAttackingObj and cachedAttackingObj.Parent and cachedAttackingObj.Value == true then return true end
    if cachedBlockingObj and cachedBlockingObj.Parent and cachedBlockingObj.Value == true then return true end
    return false
end

local function canCounterNow()
    if not isRunning or isCharacterBusy() then return false end
    local now = os.clock()
    if (now - lastManualM1Clock) < LOCAL_M1_LOCKOUT_SEC or (now - lastPunchAttempt) < LOCAL_M1_LOCKOUT_SEC then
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
    lastPunchAttempt = os.clock()
    pcall(function()
        TryPunch:Fire()
    end)
end

local function canExecuteDodge()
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

-- Spam M1 Chain (0.0-1.0ms rapid light-punch spam while holding M1; never stalls on server Attacking lag)
local function stopPerfectPunchChain()
    isHoldingM1 = false
    punchLoopGeneration = punchLoopGeneration + 1
end

local function canPerfectPunchNow()
    if not isRunning or not Config.PerfectPunch or not isHoldingM1 or isMenuOpen then
        return false
    end
    if activeDodgeThread ~= nil then
        return false
    end
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then
        return false
    end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return false end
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
    local chainDelaySec = math.clamp(Config.PerfectPunchDelayMs, 0, 1.0) / 1000
    local now = os.clock()
    if chainDelaySec > 0 and (now - lastSpamClock) < chainDelaySec then
        return
    end
    lastSpamClock = now
    fireM1Punch()
end

local function startPerfectPunchLoop()
    punchLoopGeneration = punchLoopGeneration + 1
    local gen = punchLoopGeneration
    task.spawn(function()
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
    if cachedOppName == "" then
        cachedOppStyleLower = ""
        return "N/A"
    end
    local oppState = States:FindFirstChild(cachedOppName)
    local oppStyle = oppState and oppState:FindFirstChild("PlayerData") and oppState.PlayerData:FindFirstChild("Style")
    local styleName = (oppStyle and oppStyle.Value and tostring(oppStyle.Value)) or "N/A"
    if styleName ~= "N/A" and styleName ~= "" then
        cachedOppStyleLower = styleName:lower()
    end
    return styleName
end

local function refreshOpponentCache()
    if (not Occupied or not Occupied.Parent) and myState and myState.Parent then
        Occupied = myState:FindFirstChild("Occupied")
    end
    local locked = Occupied and Occupied:FindFirstChild("LockedOn") and Occupied.LockedOn.Value
    if locked then
        if locked ~= cachedOpponent or not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOpponent = locked
            cachedOppName = locked.Name
            cachedOppHrp = locked:FindFirstChild("HumanoidRootPart")
        end
        syncOpponentStyle()
    else
        cachedOpponent = nil
        cachedOppName = ""
        cachedOppHrp = nil
        cachedOppStyleLower = ""
    end
end

-- =============================================================================
-- 3D FLOOR RANGE RING & TELEGRAPH VISUALIZER
-- =============================================================================
local COLOR_RANGE_IN       = Color3.fromRGB(50, 255, 100)
local COLOR_RANGE_OUT      = Color3.fromRGB(255, 50, 50)
local COLOR_TELEGRAPH_M1   = Color3.fromRGB(255, 225, 50)
local COLOR_TELEGRAPH_M2   = Color3.fromRGB(255, 145, 30)
local COLOR_TELEGRAPH_HOLD = Color3.fromRGB(255, 255, 190)
local COLOR_TELEGRAPH_ULT  = Color3.fromRGB(190, 70, 255)
local COLOR_TELEGRAPH_FEINT = Color3.fromRGB(70, 170, 255)

local telegraphUntil = 0
local telegraphResetThread = nil

local function createRangeCircle()
    local circle = Instance.new("CylinderHandleAdornment")
    circle.Name = "RZORangeIndicator"
    circle.Height = 0.05
    circle.Radius = Config.AutoDodgeDistance
    circle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
    circle.Color3 = COLOR_RANGE_OUT
    circle.Transparency = 0.35
    circle.CFrame = CFrame.new(0, -2.8, 0) * CFrame.Angles(math.rad(90), 0, 0)
    circle.AlwaysOnTop = true
    circle.ZIndex = 5
    circle.Visible = false
    return circle
end
local rangeCircle = createRangeCircle()

local function getHorizontalDistance(posA, posB)
    local dx = posA.X - posB.X
    local dz = posA.Z - posB.Z
    return math.sqrt(dx * dx + dz * dz)
end

local function updateRangeCircleColor(currentDist)
    if not Config.ShowRangeCircle or not myHrp or not cachedOpponent then
        if rangeCircle.Visible then
            rangeCircle.Visible = false
        end
        return
    end
    if not rangeCircle.Visible then
        rangeCircle.Visible = true
    end
    if os.clock() < telegraphUntil then
        return
    end
    local dist = currentDist
    if dist == nil and cachedOppHrp and cachedOppHrp.Parent then
        dist = getHorizontalDistance(myHrp.Position, cachedOppHrp.Position)
    end
    local targetColor = (dist and dist <= Config.AutoDodgeDistance) and COLOR_RANGE_IN or COLOR_RANGE_OUT
    if rangeCircle.Color3 ~= targetColor then
        rangeCircle.Color3 = targetColor
    end
end

local function flashAttackTelegraph(color, duration)
    if not Config.ShowRangeCircle or not Config.AttackTelegraph or not myHrp then
        return
    end
    telegraphUntil = os.clock() + duration
    rangeCircle.Visible = true
    rangeCircle.Color3 = color
    if telegraphResetThread then
        pcall(task.cancel, telegraphResetThread)
    end
    telegraphResetThread = task.delay(duration, function()
        telegraphResetThread = nil
        if isRunning and os.clock() >= telegraphUntil then
            updateRangeCircleColor()
        end
    end)
end

local function setupRangeCircleAdornee()
    if not myHrp or not myHrp.Parent then return end
    local function attach()
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
        rangeCircle.Adornee = myHrp
        rangeCircle.Parent = myHrp
    end
    if not pcall(attach) then
        -- Destroyed children cannot be reparented after their character is removed.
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
    spoofToken = spoofToken + 1
    local token = spoofToken
    activeSpoofVector = targetDirection
    pcall(function() TryDash:Fire() end)
    task.delay(0.05, clearSpoofIfMatch, token)
end

local function performDirectionalDodge(opponentCharacter)
    local attackingHand = opponentCharacter and opponentCharacter:GetAttribute("AttackingHand")
    local slipDir = "Right"

    if Config.DirectionalDodge then
        if attackingHand and string.find(tostring(attackingHand), "Left") then
            slipDir = "Right"
        else
            slipDir = "Left"
        end
        if cachedReverseInputs then
            slipDir = (slipDir == "Right") and "Left" or "Right"
        end
    end

    executeSlipDash(slipDir)
end

-- Property Lock Helper (auto-cleans when instance is destroyed)
local function clearPropertyLocks()
    for inst, entry in pairs(PropertyLocks) do
        pcall(function() entry.changed:Disconnect() end)
        pcall(function() entry.destroying:Disconnect() end)
        PropertyLocks[inst] = nil
    end
end

local function setPropertyLock(instance, value)
    if PropertyLocks[instance] then
        pcall(function() PropertyLocks[instance].changed:Disconnect() end)
        pcall(function() PropertyLocks[instance].destroying:Disconnect() end)
        PropertyLocks[instance] = nil
    end
    if value == nil or not instance then return end

    local changedConn = instance.Changed:Connect(function(newVal)
        if newVal ~= value then
            instance.Value = value
        end
    end)
    local destroyingConn = instance.Destroying:Connect(function()
        if PropertyLocks[instance] then
            pcall(function() PropertyLocks[instance].changed:Disconnect() end)
            pcall(function() PropertyLocks[instance].destroying:Disconnect() end)
            PropertyLocks[instance] = nil
        end
    end)
    PropertyLocks[instance] = { changed = changedConn, destroying = destroyingConn }
    instance.Value = value
end

-- Edge-Triggered Ability Energy Refill (idle at 100%; recovers cleanly after ability use or hitstun)
local ABILITY_REFILL_AFTER_USE_SEC   = 0.40
local ABILITY_REFILL_AFTER_DRAIN_SEC = 0.50
local ABILITY_REFILL_AFTER_HIT_SEC   = 0.20
local ABILITY_BOUNCE_WINDOW_SEC      = 0.25

local abilityWatchInst = nil
local abilityChangedConn = nil
local abilityDestroyConn = nil
local abilityRefillThread = nil
local isSelfAbilityWrite = false
local lastAbilityVal = nil
local lastAbilityRefillClock = 0
local abilityBounceCount = 0

local function cancelAbilityRefillTimer()
    if abilityRefillThread then
        pcall(task.cancel, abilityRefillThread)
        abilityRefillThread = nil
    end
end

local function cleanupAbilityWatcher()
    cancelAbilityRefillTimer()
    if abilityChangedConn then
        pcall(function() abilityChangedConn:Disconnect() end)
        abilityChangedConn = nil
    end
    if abilityDestroyConn then
        pcall(function() abilityDestroyConn:Disconnect() end)
        abilityDestroyConn = nil
    end
    abilityWatchInst = nil
    isSelfAbilityWrite = false
    lastAbilityVal = nil
    abilityBounceCount = 0
end

local function refillAbilityOnce(inst)
    abilityRefillThread = nil
    if not isRunning or not Config.InfiniteAbility then return end
    if not inst or not inst.Parent or inst ~= abilityWatchInst then return end

    local cur = tonumber(inst.Value)
    if cur and cur >= 100 then
        lastAbilityVal = cur
        abilityBounceCount = 0
        return
    end

    isSelfAbilityWrite = true
    pcall(function()
        inst.Value = 100
    end)
    lastAbilityVal = tonumber(inst.Value) or 100
    lastAbilityRefillClock = os.clock()
    isSelfAbilityWrite = false
end

local function scheduleAbilityRefill(abilityObj, delaySec, replaceExisting)
    if not isRunning or not Config.InfiniteAbility then return end
    if not abilityObj or not abilityObj.Parent or abilityObj ~= abilityWatchInst then return end
    if abilityRefillThread then
        if not replaceExisting then return end
        pcall(task.cancel, abilityRefillThread)
        abilityRefillThread = nil
    end
    abilityRefillThread = task.delay(delaySec, refillAbilityOnce, abilityObj)
end

local function syncAbilityWatcher(abilityObj)
    if not Config.InfiniteAbility or not abilityObj or not abilityObj.Parent then
        cleanupAbilityWatcher()
        return
    end
    if abilityWatchInst == abilityObj and abilityChangedConn then
        if (tonumber(abilityObj.Value) or 100) < 100 then
            scheduleAbilityRefill(abilityObj, ABILITY_REFILL_AFTER_HIT_SEC, false)
        end
        return
    end

    cleanupAbilityWatcher()
    abilityWatchInst = abilityObj
    lastAbilityVal = tonumber(abilityObj.Value) or 100

    if lastAbilityVal < 100 then
        refillAbilityOnce(abilityObj)
    end

    abilityChangedConn = abilityObj.Changed:Connect(function(rawVal)
        if isSelfAbilityWrite then return end
        if not isRunning or not Config.InfiniteAbility or abilityWatchInst ~= abilityObj then return end

        local newNum = tonumber(rawVal)
        if not newNum then return end

        local prev = lastAbilityVal or newNum
        lastAbilityVal = newNum

        if newNum >= 100 then
            abilityBounceCount = 0
            cancelAbilityRefillTimer()
            return
        end

        local now = os.clock()
        if (now - lastAbilityRefillClock) < ABILITY_BOUNCE_WINDOW_SEC then
            -- Hitstun or post-cast server sync pushed bar < 100 shortly after refill: back off briefly and recover instead of giving up
            abilityBounceCount = abilityBounceCount + 1
            local bounceDelay = (abilityBounceCount >= 3) and 0.65 or 0.30
            scheduleAbilityRefill(abilityObj, bounceDelay, false)
            return
        end

        abilityBounceCount = 0
        if newNum < prev then
            local settleDelay = (newNum <= 0) and ABILITY_REFILL_AFTER_USE_SEC or ABILITY_REFILL_AFTER_DRAIN_SEC
            scheduleAbilityRefill(abilityObj, settleDelay, true)
        else
            -- Energy moved up while still < 100 (e.g. passive gain from taking a hit after cast): ensure recovery to 100%
            scheduleAbilityRefill(abilityObj, ABILITY_REFILL_AFTER_HIT_SEC, false)
        end
    end)

    abilityDestroyConn = abilityObj.Destroying:Connect(function()
        if abilityWatchInst == abilityObj then
            cleanupAbilityWatcher()
        end
    end)
end

-- Event-Driven Camera Override (zero per-frame polling, zero FOV jitter)
local settingFOV = false
local settingZoom = false
local originalCameraSettings = setmetatable({}, {__mode = "k"})
local originalZoomDistance = LocalPlayer.CameraMaxZoomDistance
local lastAppliedZoom = nil

local function bindCameraSignals(cam)
    if Connections.FOVLock then
        Connections.FOVLock:Disconnect()
        Connections.FOVLock = nil
    end
    if not cam then return end
    if not originalCameraSettings[cam] then
        originalCameraSettings[cam] = {original = cam.FieldOfView}
    end
    trackConn("FOVLock", cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
        if not isRunning or settingFOV or not Config.EnableFOV then return end
        if cam.FieldOfView ~= Config.FieldOfView then
            settingFOV = true
            cam.FieldOfView = Config.FieldOfView
            originalCameraSettings[cam].applied = Config.FieldOfView
            settingFOV = false
        end
    end))
end

local function applyCameraSettings()
    pcall(function()
        CurrentCamera = Workspace.CurrentCamera
        if CurrentCamera then
            bindCameraSignals(CurrentCamera)
            if Config.EnableFOV and CurrentCamera.FieldOfView ~= Config.FieldOfView then
                settingFOV = true
                CurrentCamera.FieldOfView = Config.FieldOfView
                originalCameraSettings[CurrentCamera].applied = Config.FieldOfView
                settingFOV = false
            elseif not Config.EnableFOV and originalCameraSettings[CurrentCamera].applied ~= nil then
                settingFOV = true
                CurrentCamera.FieldOfView = originalCameraSettings[CurrentCamera].original
                originalCameraSettings[CurrentCamera].applied = nil
                settingFOV = false
            end
        end
        if LocalPlayer and LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
            lastAppliedZoom = Config.CameraDistance
            settingZoom = false
        end
    end)
end

local function restoreCameraSettings()
    settingFOV = true
    for cam, settings in pairs(originalCameraSettings) do
        pcall(function()
            if settings.applied ~= nil and cam.FieldOfView == settings.applied then
                cam.FieldOfView = settings.original
            end
        end)
    end
    settingFOV = false
    settingZoom = true
    pcall(function()
        if lastAppliedZoom ~= nil and LocalPlayer.CameraMaxZoomDistance == lastAppliedZoom then
            LocalPlayer.CameraMaxZoomDistance = originalZoomDistance
        end
    end)
    settingZoom = false
end

trackConn("CameraChanged", Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    CurrentCamera = Workspace.CurrentCamera
    applyCameraSettings()
end))

trackConn("ZoomLock", LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(function()
    if not isRunning or settingZoom then return end
    if LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
        settingZoom = true
        LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
        lastAppliedZoom = Config.CameraDistance
        settingZoom = false
    end
end))

applyCameraSettings()

-- =============================================================================
-- CASCADE UI CATEGORIES, TABS & BUILDER HELPERS
-- =============================================================================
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
        ValueChanged = function(_, v)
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
        ValueChanged = function(_, raw)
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
            if os.clock() - lastClick < 0.25 then return end
            lastClick = os.clock()
            task.spawn(fn)
        end,
    })
end

-- =============================================================================
-- TAB 1: COMBAT (TELEMETRY, ASSISTANCE, RANGES)
-- =============================================================================
local TelemetryForm = CombatTab:PageSection({
    Title = "Live Match Telemetry",
    Subtitle = "Real-time opponent tracking, range gate & network diagnostics.",
}):Form()

local function makeTelemetryRow(title)
    local row = TelemetryForm:Row()
    row:Left():TitleStack({ Title = title })
    return row:Right():Label({ Text = "N/A" })
end

local LblOpponent = makeTelemetryRow("Opponent")
local LblDistance = makeTelemetryRow("Distance & Gate")
local LblStyles   = makeTelemetryRow("Styles (You / Opp)")
local LblNetwork  = makeTelemetryRow("Ping & M2 Target")
local LblState    = makeTelemetryRow("Stamina & Reverse")

local lastTelOpp, lastTelDist, lastTelStyles, lastTelNet, lastTelState = "", "", "", "", ""

local function setLabelIfChanged(lbl, prev, text)
    if text ~= prev then
        pcall(function() lbl.Text = text end)
        return text
    end
    return prev
end

updateTelemetryUI = function()
    refreshPingCache()

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
    end
    if myHrp and (rangeCircle.Adornee ~= myHrp or rangeCircle.Parent ~= myHrp) then
        setupRangeCircleAdornee()
    end

    if not cachedOpponent then
        if rangeCircle.Visible and os.clock() >= telegraphUntil then
            rangeCircle.Visible = false
        end
        if not isMenuOpen then return end

        local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
        local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
        local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
        local pingText = Config.PingAdaptive
            and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
            or string.format("%dms (Static)", roundedPing)
        local staminaPct = getStaminaPercent()
        local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
        local guardText = (cachedBlockObj and cachedBlockObj.Parent)
            and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
            or ""
        local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"

        lastTelOpp    = setLabelIfChanged(LblOpponent, lastTelOpp, "None")
        lastTelDist   = setLabelIfChanged(LblDistance, lastTelDist, "Out of Range")
        lastTelStyles = setLabelIfChanged(LblStyles, lastTelStyles, myStyleName .. " / N/A")
        lastTelNet    = setLabelIfChanged(LblNetwork, lastTelNet, string.format("%s | M2 %.2fs", pingText, getEffectiveDelay(Config.M2Delay, true)))
        lastTelState  = setLabelIfChanged(LblState, lastTelState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
        return
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
    end

    local currentDist = (cachedOppHrp and myHrp) and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position) or nil
    updateRangeCircleColor(currentDist)
    local oppStyleName = syncOpponentStyle()
    if not isMenuOpen then return end

    local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
    local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
    local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
    local pingText = Config.PingAdaptive
        and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
        or string.format("%dms (Static)", roundedPing)
    local staminaPct = getStaminaPercent()
    local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
    local guardText = (cachedBlockObj and cachedBlockObj.Parent)
        and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
        or ""

    local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
    local distText = roundedDist and string.format("%.1f studs (%s)", roundedDist, (currentDist <= Config.AutoDodgeDistance) and "IN" or "OUT") or "Out of Range"

    local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"
    local myShort = (StylesModule[myStyleName] and StylesModule[myStyleName].ShortName) or myStyleName
    local oppShort = (StylesModule[oppStyleName] and StylesModule[oppStyleName].ShortName) or oppStyleName

    local m2Eff = getEffectiveDelay(Config.M2Delay, true)

    lastTelOpp    = setLabelIfChanged(LblOpponent, lastTelOpp, cachedOppName)
    lastTelDist   = setLabelIfChanged(LblDistance, lastTelDist, distText)
    lastTelStyles = setLabelIfChanged(LblStyles, lastTelStyles, string.format("%s (%s) / %s (%s)", myStyleName, myShort, oppStyleName, oppShort))
    lastTelNet    = setLabelIfChanged(LblNetwork, lastTelNet, string.format("%s | M2 %.2fs", pingText, m2Eff))
    lastTelState  = setLabelIfChanged(LblState, lastTelState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
end

task.spawn(function()
    while isRunning and ENV.LOADED_RZOUBG do
        pcall(updateTelemetryUI)
        task.wait(0.75)
    end
end)

local CombatForm = CombatTab:PageSection({
    Title = "Combat Assistance",
    Subtitle = "Core evasion, counter-punch, and M1 chain systems.",
}):Form()

addToggle(CombatForm, "Auto Dodge", "Automatically slip-dashes incoming light, heavy & ultimate attacks.", "AutoDodge")
addToggle(CombatForm, "Directional Dodge", "Slips opposite to the opponent's attacking fist.", "DirectionalDodge")
addToggle(CombatForm, "Anti-Feint", "Cancels pending dodge and counters enemy feints with M1.", "AntiFeint")
addToggle(CombatForm, "Auto Counter M2", "Throws a fast M1 counter on non-ultimate heavy startup.", "AutoCounter")
addToggle(CombatForm, "Spam M1 Chain", "Hold M1 to rapidly spam light punches (yields to Auto Dodge).", "PerfectPunch", function(v)
    if not v then stopPerfectPunchChain() end
end)
addToggle(CombatForm, "Smart Stamina Guard", "Skips Auto Dodge when stamina drops below threshold.", "SmartStaminaGuard")
addSlider(CombatForm, "Min Dodge Stamina", "Minimum stamina % required for Auto Dodge.", 0, 50, 1, "%.0f%%", "MinStaminaToDodge")

local RangeForm = CombatTab:PageSection({
    Title = "Activation Ranges",
    Subtitle = "Match trigger distances to the 3D floor range ring.",
}):Form()

addToggle(RangeForm, "Enforce Distance Gate", "Only trigger combat modules inside configured stud ranges.", "EnforceDistance")
addSlider(RangeForm, "Auto Dodge Range", "Max distance to trigger Auto Dodge & ring radius.", 1.0, 15.0, 0.1, "%.1f", "AutoDodgeDistance", function(v)
    rangeCircle.Radius = v
    rangeCircle.InnerRadius = math.max(0.1, v - 0.25)
    updateRangeCircleColor()
end)
addSlider(RangeForm, "Anti-Feint Range", "Max distance to counter feints with M1.", 1.0, 15.0, 0.1, "%.1f", "AntiFeintDistance")
addSlider(RangeForm, "Auto Counter Range", "Max distance to throw heavy counter punches.", 1.0, 15.0, 0.1, "%.1f", "AutoCounterDistance")

-- =============================================================================
-- TAB 2: TIMING (ADAPTIVE INTELLIGENCE, DELAYS, PRESETS)
-- =============================================================================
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

local function applyCombatPreset(label, m1, m2, heavyRel, ult, dodgeDist, feintDist, counterDist)
    Config.M1Delay = m1
    Config.M2Delay = m2
    Config.HeavyReleaseDelay = heavyRel
    Config.UltDelay = ult
    Config.AutoDodgeDistance = dodgeDist
    Config.AntiFeintDistance = feintDist
    Config.AutoCounterDistance = counterDist
    Config.EnforceDistance = true
    rangeCircle.Radius = dodgeDist
    rangeCircle.InnerRadius = math.max(0.1, dodgeDist - 0.25)

    ControlSyncList.M1Delay.Set(m1)
    ControlSyncList.M2Delay.Set(m2)
    ControlSyncList.HeavyReleaseDelay.Set(heavyRel)
    ControlSyncList.UltDelay.Set(ult)
    ControlSyncList.AutoDodgeDistance.Set(dodgeDist)
    ControlSyncList.AntiFeintDistance.Set(feintDist)
    ControlSyncList.AutoCounterDistance.Set(counterDist)
    ControlSyncList.EnforceDistance.Set(true)

    updateRangeCircleColor()
    if updateTelemetryUI then updateTelemetryUI() end
    if Config.AutoSave then scheduleSaveConfig() end
    notifyUser("Preset Applied", label .. " active.")
end

addButton(PresetsForm, "Safe / Legit", "M1 0.34s | M2 0.50s | Hold 0.18s | Ult 0.40s", "Apply", function()
    applyCombatPreset("Safe / Legit", 0.34, 0.50, 0.18, 0.40, 7.5, 7.0, 6.0)
end)
addButton(PresetsForm, "Balanced (Default)", "M1 0.30s | M2 0.46s | Hold 0.16s | Ult 0.36s", "Apply", function()
    applyCombatPreset("Balanced", 0.30, 0.46, 0.16, 0.36, 8.5, 8.0, 6.5)
end)
addButton(PresetsForm, "Aggressive / Fast", "M1 0.24s | M2 0.40s | Hold 0.13s | Ult 0.30s", "Apply", function()
    applyCombatPreset("Aggressive", 0.24, 0.40, 0.13, 0.30, 9.5, 9.0, 7.5)
end)

-- =============================================================================
-- TAB 3: VISUALS (FLOOR RING & CAMERA CONTROLS)
-- =============================================================================
local RingForm = VisualsTab:PageSection({
    Title = "3D Range Visualizer",
    Subtitle = "Floor distance indicator and color-coded attack telegraphs.",
}):Form()

addToggle(RingForm, "Show Floor Range Circle", "Red = Outside Auto Dodge range, Green = Inside range.", "ShowRangeCircle", function(v)
    if not v then
        rangeCircle.Visible = false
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
addSlider(CameraForm, "Field of View", "Camera viewing angle (30 - 120).", 30, 120, 1, "%.0f", "FieldOfView", function(v)
    if Config.EnableFOV then
        local cam = Workspace.CurrentCamera
        if cam then
            CurrentCamera = cam
            settingFOV = true
            cam.FieldOfView = v
            if originalCameraSettings[cam] then originalCameraSettings[cam].applied = v end
            settingFOV = false
        end
    end
end)
addSlider(CameraForm, "Camera Zoom Distance", "Max camera zoom distance (10 - 120 studs).", 10, 120, 1, "%.0f", "CameraDistance", function(v)
    if LocalPlayer then
        settingZoom = true
        LocalPlayer.CameraMaxZoomDistance = v
        lastAppliedZoom = v
        settingZoom = false
    end
end)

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

addToggle(BlatantForm, "Infinite Ability Energy", "Refills AbilityEnergy to 100% once after each ability use (no lock).", "InfiniteAbility", function(v)
    local abilityObj = CharacterData and CharacterData:FindFirstChild("AbilityEnergy")
    syncAbilityWatcher(v and abilityObj or nil)
end)

-- =============================================================================
-- TAB 5: SETTINGS (CONFIG, WINDOW, KEYBIND, UNLOAD)
-- =============================================================================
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
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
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
        syncAbilityWatcher(Config.InfiniteAbility and (CharacterData and CharacterData:FindFirstChild("AbilityEnergy")) or nil)
        pcall(function() Window.UIBlur = Config.UIBlur end)
        pcall(function() Window.Dropshadow = Config.Dropshadow end)
        setFloatingIconVisible(Config.ShowToggleIcon)
        applyCameraSettings()
        if not Config.ShowRangeCircle then
            rangeCircle.Visible = false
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
    setFloatingIconVisible(v)
end)

local HotkeyRow = LifecycleForm:Row()
HotkeyRow:Left():TitleStack({ Title = "Menu Toggle Key", Subtitle = "Press to show or hide the UI (default K)." })
local menuKeyCtrl = HotkeyRow:Right():KeybindField({
    Value = currentToggleKey,
    ValueChanged = function(_, newKey)
        if typeof(newKey) == "EnumItem" then
            if Config.MenuKey == newKey.Name then return end
            currentToggleKey = newKey
            Config.MenuKey = newKey.Name
            if Config.AutoSave then scheduleSaveConfig() end
        end
    end,
    BindPressed = function(_, _, inputComplete, gp)
        if not inputComplete then return end
        local typing = false
        pcall(function() typing = UserInputService:GetFocusedTextBox() ~= nil end)
        if gp and typing then return end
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

-- =============================================================================
-- PLAYER STATE BINDER & CHARACTER WATCHERS
-- =============================================================================
local function bindPlayerState(stateFolder)
    if not stateFolder then return end
    myState = stateFolder

    for _, key in ipairs({ "ReverseInputs", "LockedOn", "MyStyle", "OccupiedAdded", "CharDataAdded", "StateParts", "AttackingEnd", "StunnedEnd" }) do
        if Connections[key] then
            pcall(function() Connections[key]:Disconnect() end)
            Connections[key] = nil
        end
    end

    local function bindOccupiedChild(child)
        if child.Name == "ReverseInputs" then
            cachedReverseInputs = child.Value
            trackConn("ReverseInputs", child.Changed:Connect(function(v)
                cachedReverseInputs = v
            end))
            if Config.NoReverseInputs then
                setPropertyLock(child, false)
            end
        elseif child.Name == "LockedOn" then
            trackConn("LockedOn", child:GetPropertyChangedSignal("Value"):Connect(function()
                refreshOpponentCache()
                if updateTelemetryUI then updateTelemetryUI() end
            end))
            refreshOpponentCache()
        elseif child.Name == "Stunned" then
            cachedStunnedObj = child
            trackConn("StunnedEnd", child.Changed:Connect(function(isStunned)
                if not isStunned and Config.InfiniteAbility and abilityWatchInst and abilityWatchInst.Parent then
                    if (tonumber(abilityWatchInst.Value) or 100) < 100 then
                        scheduleAbilityRefill(abilityWatchInst, ABILITY_REFILL_AFTER_HIT_SEC, false)
                    end
                end
            end))
        elseif child.Name == "Ragdolled" then
            cachedRagdollObj = child
        elseif child.Name == "Dashing" then
            cachedDashingObj = child
        elseif child.Name == "Attacking" then
            cachedAttackingObj = child
            trackConn("AttackingEnd", child.Changed:Connect(function(isAttacking)
                if not isAttacking and isHoldingM1 and Config.PerfectPunch then
                    task.defer(tryChainPunch)
                end
            end))
        elseif child.Name == "Blocking" then
            cachedBlockingObj = child
        end
    end

    local function bindCharDataChild(child)
        if child.Name == "Stamina" or child.Name == "CurrentStamina" or child.Name == "Energy" then
            cachedStaminaObj = child
        elseif child.Name == "BlockHealth" or child.Name == "Guard" or child.Name == "Block" or child.Name == "Shield" then
            cachedBlockObj = child
        elseif child.Name == "AbilityEnergy" then
            syncAbilityWatcher(Config.InfiniteAbility and child or nil)
        end
    end

    local function attachPlayerData(folder)
        PlayerData = folder
        local styleVal = folder:FindFirstChild("Style")
        if styleVal then
            cachedMyStyleLower = tostring(styleVal.Value):lower()
            trackConn("MyStyle", styleVal.Changed:Connect(function(newStyle)
                cachedMyStyleLower = tostring(newStyle):lower()
            end))
        end
    end

    local function attachOccupied(folder)
        Occupied = folder
        for _, child in ipairs(folder:GetChildren()) do
            bindOccupiedChild(child)
        end
        trackConn("OccupiedAdded", folder.ChildAdded:Connect(bindOccupiedChild))
    end

    local function attachCharacterData(folder)
        CharacterData = folder
        cachedStaminaObj = nil
        cachedBlockObj = nil
        cleanupAbilityWatcher()
        for _, child in ipairs(folder:GetChildren()) do
            bindCharDataChild(child)
        end
        trackConn("CharDataAdded", folder.ChildAdded:Connect(bindCharDataChild))
    end

    Occupied = stateFolder:FindFirstChild("Occupied")
    PlayerData = stateFolder:FindFirstChild("PlayerData")
    CharacterData = stateFolder:FindFirstChild("CharacterData")

    cachedStunnedObj = nil
    cachedRagdollObj = nil
    cachedDashingObj = nil
    cachedAttackingObj = nil
    cachedBlockingObj = nil
    cachedStaminaObj = nil
    cachedBlockObj = nil

    if PlayerData then attachPlayerData(PlayerData) end
    if Occupied then attachOccupied(Occupied) end
    if CharacterData then attachCharacterData(CharacterData) end

    trackConn("StateParts", stateFolder.ChildAdded:Connect(function(child)
        if child.Name == "PlayerData" then
            attachPlayerData(child)
        elseif child.Name == "Occupied" then
            attachOccupied(child)
        elseif child.Name == "CharacterData" then
            attachCharacterData(child)
        end
    end))

    refreshOpponentCache()
    if updateTelemetryUI then
        updateTelemetryUI()
    end
end

bindPlayerState(myState)

trackConn("StateAdded", States.ChildAdded:Connect(function(child)
    if child.Name == LocalPlayer.Name then
        bindPlayerState(child)
    end
end))

trackConn("CharAdded", LocalPlayer.CharacterAdded:Connect(function(char)
    if not isRunning then return end
    cancelPendingDodge()
    stopPerfectPunchChain()
    isHoldingM2 = false
    lastManualM1Clock = 0
    lastManualM2Clock = 0
    lastSpamClock = 0
    myChar = char
    local root = char:WaitForChild("HumanoidRootPart", 5)
    if not isRunning or LocalPlayer.Character ~= char then return end
    myHrp = root
    setupRangeCircleAdornee()
    applyCameraSettings()
end))

-- =============================================================================
-- SPAM M1 & MANUAL INPUT HOOKS + ATTACK INTERCEPTION ENGINE
-- =============================================================================
trackConn("PerfectPunchBegan", UserInputService.InputBegan:Connect(function(input, gp)
    if not isRunning or gp or isMenuOpen then return end
    local now = os.clock()
    if input.UserInputType == Enum.UserInputType.MouseButton2 then
        isHoldingM2 = true
        lastManualM2Clock = now
        stopPerfectPunchChain()
        return
    end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        lastManualM1Clock = now
        lastPunchAttempt = now
        if Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
            isHoldingM1 = true
            lastSpamClock = now
            startPerfectPunchLoop()
        end
    end
end))

trackConn("PerfectPunchEnded", UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        stopPerfectPunchChain()
    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        isHoldingM2 = false
    end
end))

trackConn("PerfectPunchBlur", UserInputService.WindowFocusReleased:Connect(function()
    isHoldingM2 = false
    stopPerfectPunchChain()
end))

local MAX_FEATURE_RANGE = 15.0
local MAX_HELD_HEAVY_SEC = 2.0

local IGNORED_ANIM_TOKENS = {
    "idle", "walk", "run", "jump", "fall", "climb", "swim",
    "dash", "dodge", "block", "guard", "stun", "hit"
}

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
    if not obj then return false end
    for _, attrName in ipairs({ "Charging", "HoldingHeavy", "HeavyCharge", "HoldingM2", "Charge" }) do
        local val = obj:GetAttribute(attrName)
        if val == true or (type(val) == "number" and val > 0) then
            return true
        end
    end
    return false
end

local function hasHoldValueChild(folder)
    if not folder then return false end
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

local function isOpponentHoldingHeavy(attackerChar, oppState, oppOccupied, oppAnimator)
    if hasHoldAttribute(attackerChar) or hasHoldAttribute(oppState) or hasHoldAttribute(oppOccupied) then
        return true
    end
    if hasHoldValueChild(oppOccupied) or hasHoldValueChild(oppState) then
        return true
    end
    if oppAnimator then
        for _, track in ipairs(oppAnimator:GetPlayingAnimationTracks()) do
            if track.IsPlaying then
                local tName = track.Name and track.Name:lower() or ""
                if string.find(tName, "charg", 1, true) or string.find(tName, "hold", 1, true) then
                    return true
                end
                if not isIgnoredAnimName(tName) and track.Speed <= 0.22 and (track.Speed <= 0.05 or track.TimePosition >= 0.04) then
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

local function executeScheduledDodge(token, attackerCharacter, allowStunRetry)
    activeDodgeThread = nil
    if token ~= dodgeGeneration then return end
    if not isRunning or not Config.AutoDodge then return end
    if not cachedOpponent or cachedOpponent ~= attackerCharacter or not cachedOpponent.Parent then return end
    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myHrp then return end
    end
    local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
        and cachedOppHrp
        or (attackerCharacter and attackerCharacter:FindFirstChild("HumanoidRootPart"))
    if not oppHrp or not oppHrp.Parent then return end
    if Config.EnforceDistance and getHorizontalDistance(myHrp.Position, oppHrp.Position) > Config.AutoDodgeDistance then
        return
    end
    if not canExecuteDodge() then return end

    local isInHitstun = (cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true)
    performDirectionalDodge(attackerCharacter)

    -- If hitstun was ending while punched in a combo, fire one recovery retry so dash isn't swallowed
    if isInHitstun and allowStunRetry then
        activeDodgeThread = task.delay(0.06, executeScheduledDodge, token, attackerCharacter, false)
    end
end

local function scheduleDodge(delaySec, attackerCharacter)
    cancelPendingDodge()
    local token = dodgeGeneration
    activeDodgeThread = task.delay(delaySec, executeScheduledDodge, token, attackerCharacter, true)
end

local function scheduleHeldHeavyWatch(normalDelaySec, attackerCharacter)
    cancelPendingDodge()
    local token = dodgeGeneration
    local startTime = os.clock()

    local oppState = States:FindFirstChild(attackerCharacter.Name)
    local oppOccupied = oppState and oppState:FindFirstChild("Occupied")
    local oppHum = attackerCharacter:FindFirstChildOfClass("Humanoid")
    local oppAnimator = oppHum and oppHum:FindFirstChildOfClass("Animator") or oppHum

    local lastSwingAnimClock = 0
    if oppAnimator and oppAnimator.AnimationPlayed then
        activeHeavyAnimConn = oppAnimator.AnimationPlayed:Connect(function(animTrack)
            if token ~= dodgeGeneration then return end
            local tName = animTrack and animTrack.Name and animTrack.Name:lower() or ""
            if not isIgnoredAnimName(tName) then
                lastSwingAnimClock = os.clock()
            end
        end)
    end

    activeDodgeThread = task.spawn(function()
        local detectedHold = false
        local holdStartClock = 0
        while isRunning and token == dodgeGeneration do
            local now = os.clock()
            local elapsed = now - startTime
            if elapsed >= MAX_HELD_HEAVY_SEC then
                break
            end
            if not attackerCharacter.Parent or isOpponentInterrupted(oppOccupied) then
                dodgeGeneration = dodgeGeneration + 1
                cleanupHeavyAnimConn()
                activeDodgeThread = nil
                return
            end

            local holdingNow = isOpponentHoldingHeavy(attackerCharacter, oppState, oppOccupied, oppAnimator)
            if holdingNow then
                if not detectedHold then
                    detectedHold = true
                    holdStartClock = now
                    flashAttackTelegraph(COLOR_TELEGRAPH_HOLD, 0.90)
                elseif lastSwingAnimClock > holdStartClock and (now - holdStartClock) >= 0.04 then
                    -- New attack swing played while holding -> released
                    break
                end
            elseif detectedHold then
                -- Hold state/pause just released without stun/ragdoll/dash interruption
                break
            else
                local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
                if elapsed >= 0.18 and attackingVal and attackingVal.Value == false then
                    -- Heavy windup aborted early before releasing
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end
                if elapsed >= normalDelaySec then
                    -- Standard unheld heavy timing reached
                    cleanupHeavyAnimConn()
                    executeScheduledDodge(token, attackerCharacter, true)
                    return
                end
            end

            task.wait(0.02)
        end

        cleanupHeavyAnimConn()
        if not isRunning or token ~= dodgeGeneration then return end

        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.35)
        local releaseWait = math.max(0.03, Config.HeavyReleaseDelay - getAdaptiveOffsetSec())
        activeDodgeThread = task.delay(releaseWait, executeScheduledDodge, token, attackerCharacter, true)
    end)
end

trackConn("ReplicateAttack", ReplicateTryAttack.OnClientEvent:Connect(function(payload)
    if not isRunning then return end
    if type(payload) ~= "table" then return end

    local attackerCharacter = payload[2]
    if not attackerCharacter or attackerCharacter == myChar then
        return
    end

    if not cachedOpponent or not cachedOpponent.Parent then
        refreshOpponentCache()
    end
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

    local oppHrp
    if attackerCharacter == cachedOpponent then
        if not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
        end
        oppHrp = cachedOppHrp
    else
        oppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
    end
    if not oppHrp then return end

    -- Horizontal (XZ) distance matches the 2D floor range circle 1:1
    local currentDistance = getHorizontalDistance(myHrp.Position, oppHrp.Position)
    if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then
        return
    end

    -- Zero-Copy Binary Buffer String Extraction (bounds-checked)
    local rawBuf = payload[1]
    local attackStr
    if type(rawBuf) == "buffer" or typeof(rawBuf) == "buffer" then
        local bLen = buffer.len(rawBuf)
        if bLen < 6 then return end
        local strLen = buffer.readu32(rawBuf, 2)
        if strLen < 20 or (6 + strLen) > bLen then return end
        attackStr = buffer.readstring(rawBuf, 6, strLen)
    elseif type(rawBuf) == "string" then
        attackStr = rawBuf
    else
        return
    end

    if not attackStr or #attackStr < 20 then return end

    -- Zero-allocation direct byte evaluation
    local isHeavy    = (string.byte(attackStr, 5) == 49)
    local isUltimate = (string.byte(attackStr, 6) == 49)
    local isFeint    = (string.byte(attackStr, 20) == 49)

    -- Ghost Style Instant Counter Pulse (only when Ghost is equipped and attack is not a feint)
    if Config.GhostAbilityCounter and cachedMyStyleLower == "ghost" and not isFeint then
        UseSpecial:Fire({ PushDirection = "Down" })
        UseSpecial:Fire({ PushDirection = "Up" })
    end

    -- Feint Handling: cancels any queued dash/dodge and counters feints cleanly with M1 (never dashes)
    if isFeint then
        flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
        if not Config.AntiFeint then
            return
        end
        cancelPendingDodge()

        local inFeintRange = (not Config.EnforceDistance) or (currentDistance <= Config.AntiFeintDistance)
        if inFeintRange and canCounterNow() then
            fireM1Punch()
        end
        return
    end

    local isHeavyAttack = isHeavy and not isUltimate

    -- Auto Counter on Non-Ultimate Heavy Startup: strictly gated by Config.AutoCounter; falls through to AutoDodge if busy
    local inCounterRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoCounterDistance)
    if isHeavyAttack and Config.AutoCounter and inCounterRange and canCounterNow() then
        cancelPendingDodge()
        fireM1Punch()
        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
        return
    end

    -- Visual Attack Telegraph (runs after scheduling counter/dodge so it never delays reaction)
    if isUltimate then
        flashAttackTelegraph(COLOR_TELEGRAPH_ULT, 0.48)
    elseif isHeavy then
        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
    else
        flashAttackTelegraph(COLOR_TELEGRAPH_M1, 0.28)
    end

    -- Auto Dodge Gate: strictly matched to floor circle radius + Smart Stamina/Ragdoll Guard
    local inDodgeRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoDodgeDistance)
    if not Config.AutoDodge or not inDodgeRange or not canExecuteDodge() then
        return
    end

    local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
    local effDelay = getEffectiveDelay(baseDelay, isHeavyAttack)

    if isHeavyAttack and Config.DetectHeldHeavy then
        scheduleHeldHeavyWatch(effDelay, attackerCharacter)
    else
        scheduleDodge(effDelay, attackerCharacter)
    end
end))

-- =============================================================================
-- UNLOAD & CLEANUP HANDLER
-- =============================================================================
ENV.UNLOAD_RZOUBG = function()
    if not isRunning then return end
    isRunning = false
    stopPerfectPunchChain()
    setMenuOpenState(false)
    restoreCameraSettings()
    if telegraphResetThread then
        pcall(task.cancel, telegraphResetThread)
        telegraphResetThread = nil
    end
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
        if Config.AutoSave then saveConfigToDisk() end
    end
    for _, conn in pairs(Connections) do
        pcall(function() conn:Disconnect() end)
    end
    clearPropertyLocks()
    cleanupAbilityWatcher()
    cancelPendingDodge()
    if rangeCircle then
        pcall(function() rangeCircle:Destroy() end)
    end
    if floatingGui then
        pcall(function() floatingGui:Destroy() end)
        floatingGui = nil
    end
    if modalGui then
        pcall(function() modalGui:Destroy() end)
        modalGui = nil
        modalBtn = nil
    end
    if Controls and rawGetMoveVector then
        Controls.GetMoveVector = rawGetMoveVector
    end
    pcall(function()
        if App and App.Destroy then
            App:Destroy()
        elseif App and App.__instance then
            App.__instance:Destroy()
        end
    end)
    ENV.LOADED_RZOUBG = nil
    ENV.UNLOAD_RZOUBG = nil
end

-- Window close delegates to the same idempotent teardown.
pcall(function()
    local root = Window.__instance
    if root then
        trackConn("WindowDestroying", root.Destroying:Connect(function()
            if isRunning and ENV.UNLOAD_RZOUBG then ENV.UNLOAD_RZOUBG() end
        end))
    end
end)

if not configLoaded and configLoadStatus ~= "missing" then
    notifyUser("Config Not Loaded", tostring(configLoadDetail), true)
end
notifyUser("RZO HUB", "Frosted Dark HD ready.")
-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- RZO HUB - Untitled Boxing Game (UBG) [CASCADE UI LIGHT/HD EDITION]
-- UI Framework: Cascade UI Library (White & Obsidian Black HD Theme)
-- Systems: Packet Interception, Directional Auto-Dodge, Anti-Feint, Auto-Counter,
--          Perfect Punch (0.0-1.0ms M1 Chain), Ping-Adaptive & Style-Aware M2
-- Features: JSON Config Auto-Save/Load, Event-Driven POV/FOV, 3D Range Ring,
--           Modal Mouse Unlocker, Lightweight Spring/Tween Floating Toggle Pill
-- =============================================================================

-- Universal Executor Environment & sUNC Service Cloning
local ENV = (type(getgenv) == "function" and getgenv()) or _G
local safeClone = (type(cloneref) == "function") and cloneref or function(inst) return inst end

local function getService(name)
    return safeClone(game:GetService(name))
end

if ENV.LOADED_RZOUBG then
    pcall(function()
        if ENV.UNLOAD_RZOUBG then
            ENV.UNLOAD_RZOUBG()
        end
    end)
end

-- Core Engine Services
local Players = getService("Players")
local Workspace = getService("Workspace")
local ReplicatedStorage = getService("ReplicatedStorage")
local UserInputService = getService("UserInputService")
local RunService = getService("RunService")
local HttpService = getService("HttpService")
local Stats = getService("Stats")
local TweenService = getService("TweenService")
local StarterGui = getService("StarterGui")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then warn("[RZO HUB] A local player is required."); return end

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

-- Resolve game prerequisites before creating UI or changing the cursor.
local dependenciesOk, GameDependencies = pcall(resolveGameDependencies)
if not dependenciesOk then
    warn("[RZO HUB] Startup stopped:", GameDependencies)
    ENV.LOADED_RZOUBG = nil
    return
end
ENV.LOADED_RZOUBG = true
local PlayerScripts = GameDependencies.PlayerScripts
local CurrentCamera = GameDependencies.Camera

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
    AntiFeintDistance = 8.0,
    AutoCounter = false,
    AutoCounterDistance = 6.5,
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

-- Lifecycle & State Flags
local isRunning = true
local isMenuOpen = true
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
local saveDebounceThread = nil

local Connections = {}
local PropertyLocks = {}

local function trackConn(key, conn)
    if not conn then return nil end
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
        pcall(task.cancel, activeDodgeThread)
        activeDodgeThread = nil
    end
    cleanupHeavyAnimConn()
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
        if data.AutoCounterDistance == 7.5 then candidate.AutoCounterDistance = 6.5 end
        if data.UltDelay == 0.38 then candidate.UltDelay = 0.36 end
    end
    if version < 4 then candidate.SmartStaminaGuard = false end
    if version < 6 then candidate.AutoCounter = false end
    candidate.ConfigVersion = 6
    return candidate
end

local function saveConfigToDisk()
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
    end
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
        if isfile(CONFIG_FILE) then
            local previous = readfile(CONFIG_FILE)
            if type(previous) ~= "string" or #previous > MAX_CONFIG_BYTES then error("Cannot safely back up previous config.") end
            writefile(CONFIG_FILE .. ".bak", previous)
        end
        writefile(CONFIG_FILE, encoded)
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
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
    end
    if not isRunning or not Config.AutoSave or configWriteBlocked then return end
    saveDebounceThread = task.delay(0.4, function()
        saveDebounceThread = nil
        if isRunning and Config.AutoSave and not configWriteBlocked then
            local ok, failure = saveConfigToDisk()
            if not ok then warn("[RZO HUB] Auto-save failed:", failure) end
        end
    end)
end

local function loadConfigFromDisk()
    if type(isfile) ~= "function" or type(readfile) ~= "function" then
        configWriteBlocked = true
        return false, "unavailable", "Filesystem APIs are unavailable."
    end
    local existsOk, exists = pcall(isfile, CONFIG_FILE)
    if not existsOk then configWriteBlocked = true; return false, "read_error", tostring(exists) end
    if not exists then configWriteBlocked = false; return false, "missing", "No saved configuration file." end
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
    configWriteBlocked = false
    return true, "loaded"
end

local configLoaded, configLoadStatus, configLoadDetail = loadConfigFromDisk()

-- =============================================================================
-- CASCADE UI LIBRARY LOADER & WHITE/BLACK HD THEME
-- =============================================================================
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
    local size = math.floor((#source + 8) / 64 + 1) * 64
    local message = buffer.create(size)
    buffer.writestring(message, 0, source)
    buffer.writeu8(message, #source, 0x80)
    for index = 0, 7 do
        buffer.writeu8(message, size - 1 - index, math.floor((#source * 8) / 2 ^ (8 * index)) % 256)
    end
    local words = table.create(64, 0)
    local bxor, band, bnot, rotate, shift = bit32.bxor, bit32.band, bit32.bnot, bit32.rrotate, bit32.rshift
    local modulus = 4294967296
    for offset = 0, size - 1, 64 do
        for index = 1, 16 do
            local pos = offset + (index - 1) * 4
            words[index] = buffer.readu8(message, pos) * 0x1000000 + buffer.readu8(message, pos + 1) * 0x10000
                + buffer.readu8(message, pos + 2) * 0x100 + buffer.readu8(message, pos + 3)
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
    local okGet, body = pcall(function() return game:HttpGet(url) end)
    if okGet and type(body) == "string" and #body > 1000 then
        return body
    end
    local reqFn = request or http_request or (syn and syn.request)
    if type(reqFn) == "function" then
        local okReq, resp = pcall(reqFn, { Url = url, Method = "GET" })
        if okReq and type(resp) == "table" and type(resp.Body) == "string" and #resp.Body > 1000 then
            return resp.Body
        end
    end
    error("HTTP fetch failed for " .. url)
end

local uiOk, Cascade = false, nil
local lastLoadErr = "unknown error"

-- 1. Try the pinned local cache, verifying the bytes before execution.
pcall(function()
    if isfile and readfile and isfile(CASCADE_CACHE) then
        local cachedSrc = readfile(CASCADE_CACHE)
        local lib = compileCascadeSource(cachedSrc)
        uiOk = true
        Cascade = lib
    end
end)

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

if not uiOk or type(Cascade) ~= "table" then
    warn("[RZO HUB] Failed to load Cascade UI:", lastLoadErr)
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = "RZO HUB",
            Text = "Failed to load Cascade UI: " .. lastLoadErr:sub(1, 90),
            Duration = 6,
        })
    end)
    ENV.LOADED_RZOUBG = nil
    return
end

local function notifyUser(title, content, force)
    if not force and not Config.EnableNotifications then return end
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title,
            Text = content,
            Duration = 2,
        })
    end)
end

local function Icon(...)
    for _, name in ipairs({ ... }) do
        if Cascade.Symbols and Cascade.Symbols[name] then
            return Cascade.Symbols[name]
        end
    end
    return Cascade.Symbols and Cascade.Symbols["boltFill"]
end

-- Frosted Black Translucent Blur + Crisp White Glass Core (Cascade v1.4.0 Dark Theme tuned)
local FrostedBlackWhiteAccent
do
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

    FrostedBlackWhiteAccent = {
        _id = "FrostedMonochromeHD",
        Dark  = buildFrostedDark(),
        Light = buildFrostedDark(),
    }
    if Cascade.Accents then
        Cascade.Accents.FrostedMonochromeHD = FrostedBlackWhiteAccent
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
end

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

local App = Cascade.New({
    Name = "RZO HUB",
    WindowPill = true,
    Theme = (Cascade.Themes and Cascade.Themes.Dark) or (Cascade.Themes and Cascade.Themes.Light),
    Accent = FrostedBlackWhiteAccent,
})

local WindowSize = UDim2.fromOffset(660, 440)
pcall(function()
    local cam = Workspace.CurrentCamera
    if cam then
        local vp = cam.ViewportSize
        WindowSize = UDim2.fromOffset(
            math.clamp(math.floor(vp.X - 40), 420, 680),
            math.clamp(math.floor(vp.Y - 40), 300, 460)
        )
    end
end)

local Window = App:Window({
    Title = "RZO HUB",
    Subtitle = "Untitled Boxing Game",
    Size = WindowSize,
    Searching = false,
    Resizable = true,
    Draggable = true,
    Dropshadow = Config.Dropshadow,
    UIBlur = Config.UIBlur,
})
pcall(function() Window.Maximized = false end)

pcall(function()
    local rootInst = rawget(App, "__instance") or rawget(Window, "__instance")
    if typeof(rootInst) == "Instance" then
        for _, desc in ipairs(rootInst:GetDescendants()) do
            polishCascadeInstance(desc)
        end
        trackConn("CascadePolish", rootInst.DescendantAdded:Connect(polishCascadeInstance))
    end
end)

-- =============================================================================
-- MODAL MOUSE UNLOCKER (ACTIVE ONLY WHILE MENU IS OPEN)
-- =============================================================================
local currentToggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K
local modalGui = nil
local modalBtn = nil
local settingMouseState = false
local savedMouseIconEnabled = UserInputService.MouseIconEnabled
local savedMouseBehavior = UserInputService.MouseBehavior
local updateTelemetryUI = nil

do
    local ok, pGui = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if ok and pGui then
        modalGui = Instance.new("ScreenGui")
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
    if not isMenuOpen then return end
    settingMouseState = true
    pcall(function()
        UserInputService.MouseIconEnabled = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    end)
    settingMouseState = false
end

local function restoreMouseState()
    settingMouseState = true
    pcall(function()
        UserInputService.MouseIconEnabled = savedMouseIconEnabled
        UserInputService.MouseBehavior = savedMouseBehavior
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
        applyMouseUnlock()
        task.defer(applyMouseUnlock)
        if updateTelemetryUI then
            task.defer(updateTelemetryUI)
        end
    elseif wasOpen then
        restoreMouseState()
        task.defer(restoreMouseState)
    end
end

local function syncMenuOpenFromWindow()
    local okMin, minimized = pcall(function() return Window.Minimized end)
    if okMin and type(minimized) == "boolean" then
        local open = not minimized
        if open ~= isMenuOpen then
            setMenuOpenState(open)
        elseif open then
            applyMouseUnlock()
        end
    end
end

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
task.spawn(function()
    while isRunning and ENV.LOADED_RZOUBG do
        syncMenuOpenFromWindow()
        task.wait(0.15)
    end
end)

-- =============================================================================
-- LIGHTWEIGHT MONOCHROME FLOATING TOGGLE PILL (TWEEN-DRIVEN, ZERO RENDER LOOP)
-- =============================================================================
local floatingGui = nil
do
    local parent = (type(gethui) == "function" and gethui()) or getService("CoreGui")
    pcall(function()
        local old = parent:FindFirstChild("RZO_UBGFloatingPill")
        if old then old:Destroy() end
    end)

    floatingGui = Instance.new("ScreenGui")
    floatingGui.Name = "RZO_UBGFloatingPill"
    floatingGui.ResetOnSpawn = false
    floatingGui.DisplayOrder = 999998
    floatingGui.Enabled = Config.ShowToggleIcon
    local okP = pcall(function() floatingGui.Parent = parent end)
    if not okP or not floatingGui.Parent then
        local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if pGui then floatingGui.Parent = pGui end
    end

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

    local dragging, moved, dragStart, startPos = false, false, nil, nil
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
        TweenService:Create(ring, info, { Size = UDim2.fromScale(1.85, 1.85) }):Play()
        TweenService:Create(rs, info, { Transparency = 1 }):Play()
        task.delay(0.5, function() pcall(function() ring:Destroy() end) end)
    end

    trackConn(nil, btn.MouseEnter:Connect(function()
        TweenService:Create(scaleObj, hoverTween, { Scale = 1.08 }):Play()
    end))
    trackConn(nil, btn.MouseLeave:Connect(function()
        TweenService:Create(scaleObj, hoverTween, { Scale = 1.0 }):Play()
    end))
    trackConn(nil, btn.InputBegan:Connect(function(input)
        if isPress(input) then
            dragging, moved = true, false
            dragStart, startPos = input.Position, btn.Position
            TweenService:Create(scaleObj, hoverTween, { Scale = 0.92 }):Play()
        end
    end))
    trackConn(nil, UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - dragStart
            if d.Magnitude > 7 then moved = true end
            if moved then
                btn.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end))
    trackConn(nil, btn.InputEnded:Connect(function(input)
        if isPress(input) and dragging then
            dragging = false
            TweenService:Create(scaleObj, hoverTween, { Scale = 1.0 }):Play()
            if not moved then
                playRipple()
                pcall(function() Window.Minimized = not Window.Minimized end)
                syncMenuOpenFromWindow()
            end
        end
    end))
end

local function setFloatingIconVisible(visible)
    if floatingGui then
        floatingGui.Enabled = visible and true or false
    end
end

-- =============================================================================
-- REMOTES, STATE & MOVEMENT HOOK
-- =============================================================================
local ReplicateTryAttack = GameDependencies.ReplicateTryAttack
local TryPunch = GameDependencies.TryPunch
local TryDash = GameDependencies.TryDash
local UseSpecial = GameDependencies.UseSpecial
local States = GameDependencies.States
local myState = States:FindFirstChild(LocalPlayer.Name) or States:WaitForChild(LocalPlayer.Name, 2)
local Occupied = myState and myState:FindFirstChild("Occupied") or nil
local PlayerData = myState and myState:FindFirstChild("PlayerData") or nil
local CharacterData = myState and myState:FindFirstChild("CharacterData") or nil

local StylesModule = {}
do
    local ok, mod = pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local styles = modules and modules:FindFirstChild("Styles")
        return styles and require(styles) or {}
    end)
    if ok and type(mod) == "table" then
        StylesModule = mod
    end
end

-- Pre-allocated Constant Direction Vectors (Zero Runtime Allocation)
local VEC_FORWARD  = Vector3.new(0, 0, -1)
local VEC_BACKWARD = Vector3.new(0, 0, 1)
local VEC_LEFT     = Vector3.new(-1, 0, 0)
local VEC_RIGHT    = Vector3.new(1, 0, 0)
local VEC_ZERO     = Vector3.zero

-- PlayerModule Movement Vector Hook (safe pcall guard)
local Controls = nil
local rawGetMoveVector = nil
local activeSpoofVector = nil

pcall(function()
    local pmScript = PlayerScripts:WaitForChild("PlayerModule", 5)
    if pmScript then
        local pm = require(pmScript)
        Controls = pm and pm:GetControls()
        if Controls and Controls.GetMoveVector then
            rawGetMoveVector = Controls.GetMoveVector
            function Controls:GetMoveVector()
                if activeSpoofVector then
                    if activeSpoofVector == "Right" then return VEC_RIGHT end
                    if activeSpoofVector == "Left" then return VEC_LEFT end
                    if activeSpoofVector == "Forward" then return VEC_FORWARD end
                    if activeSpoofVector == "Backward" then return VEC_BACKWARD end
                end
                if self.activeController then
                    return self.activeController:GetMoveVector()
                end
                return VEC_ZERO
            end
        end
    end
end)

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

local BASELINE_PING_MS = 60
local MIN_EFFECTIVE_DELAY = 0.04
local MIN_M2_EFFECTIVE_DELAY = 0.22
local cachedPingMs = BASELINE_PING_MS

local STYLE_M2_OFFSET = {
    ghost = -0.05,
    chronos = -0.05,
    ["hands low"] = -0.05,
    counter = -0.05,
    shotgun = -0.04,
    freedom = -0.04,
    kimura = -0.04,
    ["long guard"] = -0.04,
    trickster = -0.04,
    smash = 0.13,
    ["iron fist"] = 0.14,
    slugger = 0.12,
    hammer = 0.12,
    turtle = 0.10,
}

local function findFirstChildByNames(parent, names)
    if not parent then return nil end
    for _, name in ipairs(names) do
        local found = parent:FindFirstChild(name)
        if found then return found end
    end
    return nil
end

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
    if ok and type(val) == "number" and val > 0 then
        cachedPingMs = val
    end
end

local function getAdaptiveOffsetSec()
    if not Config.PingAdaptive or cachedPingMs <= 0 then
        return 0
    end
    return math.clamp((cachedPingMs - BASELINE_PING_MS) * 0.001, 0, 0.14)
end

local function getM2StyleOffsetSec()
    if not Config.SmartM2StyleOffset then
        return 0
    end
    return STYLE_M2_OFFSET[cachedOppStyleLower] or 0
end

local function getEffectiveDelay(baseDelay, isHeavyAttack)
    local adjusted = baseDelay - getAdaptiveOffsetSec()
    if isHeavyAttack then
        adjusted = adjusted + getM2StyleOffsetSec()
        return math.max(MIN_M2_EFFECTIVE_DELAY, adjusted)
    end
    return math.max(MIN_EFFECTIVE_DELAY, adjusted)
end

local function getStaminaPercent()
    if not cachedStaminaObj or not cachedStaminaObj.Parent then
        return nil
    end
    local raw = tonumber(cachedStaminaObj.Value)
    if not raw then return nil end
    local maxObj = CharacterData and findFirstChildByNames(CharacterData, { "MaxStamina", "MaxEnergy" })
    local maxVal = maxObj and tonumber(maxObj.Value)
    if maxVal and maxVal > 0 then
        return (raw / maxVal) * 100
    end
    if raw >= 0 and raw <= 1.05 then
        return raw * 100
    end
    return raw
end

local LOCAL_M1_LOCKOUT_SEC = 0.22
local LOCAL_M2_LOCKOUT_SEC = 0.70

local function isCharacterBusy()
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return true end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return true end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return true end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then return true end
    if cachedAttackingObj and cachedAttackingObj.Parent and cachedAttackingObj.Value == true then return true end
    if cachedBlockingObj and cachedBlockingObj.Parent and cachedBlockingObj.Value == true then return true end
    return false
end

local function canCounterNow()
    if not isRunning or isCharacterBusy() then return false end
    local now = os.clock()
    if (now - lastManualM1Clock) < LOCAL_M1_LOCKOUT_SEC or (now - lastPunchAttempt) < LOCAL_M1_LOCKOUT_SEC then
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
    lastPunchAttempt = os.clock()
    pcall(function()
        TryPunch:Fire()
    end)
end

local function canExecuteDodge()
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

-- Spam M1 Chain (0.0-1.0ms rapid light-punch spam while holding M1; never stalls on server Attacking lag)
local function stopPerfectPunchChain()
    isHoldingM1 = false
    punchLoopGeneration = punchLoopGeneration + 1
end

local function canPerfectPunchNow()
    if not isRunning or not Config.PerfectPunch or not isHoldingM1 or isMenuOpen then
        return false
    end
    if activeDodgeThread ~= nil then
        return false
    end
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then
        return false
    end
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return false end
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
    local chainDelaySec = math.clamp(Config.PerfectPunchDelayMs, 0, 1.0) / 1000
    local now = os.clock()
    if chainDelaySec > 0 and (now - lastSpamClock) < chainDelaySec then
        return
    end
    lastSpamClock = now
    fireM1Punch()
end

local function startPerfectPunchLoop()
    punchLoopGeneration = punchLoopGeneration + 1
    local gen = punchLoopGeneration
    task.spawn(function()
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
    if cachedOppName == "" then
        cachedOppStyleLower = ""
        return "N/A"
    end
    local oppState = States:FindFirstChild(cachedOppName)
    local oppStyle = oppState and oppState:FindFirstChild("PlayerData") and oppState.PlayerData:FindFirstChild("Style")
    local styleName = (oppStyle and oppStyle.Value and tostring(oppStyle.Value)) or "N/A"
    if styleName ~= "N/A" and styleName ~= "" then
        cachedOppStyleLower = styleName:lower()
    end
    return styleName
end

local function refreshOpponentCache()
    if (not Occupied or not Occupied.Parent) and myState and myState.Parent then
        Occupied = myState:FindFirstChild("Occupied")
    end
    local locked = Occupied and Occupied:FindFirstChild("LockedOn") and Occupied.LockedOn.Value
    if locked then
        if locked ~= cachedOpponent or not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOpponent = locked
            cachedOppName = locked.Name
            cachedOppHrp = locked:FindFirstChild("HumanoidRootPart")
        end
        syncOpponentStyle()
    else
        cachedOpponent = nil
        cachedOppName = ""
        cachedOppHrp = nil
        cachedOppStyleLower = ""
    end
end

-- =============================================================================
-- 3D FLOOR RANGE RING & TELEGRAPH VISUALIZER
-- =============================================================================
local COLOR_RANGE_IN       = Color3.fromRGB(50, 255, 100)
local COLOR_RANGE_OUT      = Color3.fromRGB(255, 50, 50)
local COLOR_TELEGRAPH_M1   = Color3.fromRGB(255, 225, 50)
local COLOR_TELEGRAPH_M2   = Color3.fromRGB(255, 145, 30)
local COLOR_TELEGRAPH_HOLD = Color3.fromRGB(255, 255, 190)
local COLOR_TELEGRAPH_ULT  = Color3.fromRGB(190, 70, 255)
local COLOR_TELEGRAPH_FEINT = Color3.fromRGB(70, 170, 255)

local telegraphUntil = 0
local telegraphResetThread = nil

local function createRangeCircle()
    local circle = Instance.new("CylinderHandleAdornment")
    circle.Name = "RZORangeIndicator"
    circle.Height = 0.05
    circle.Radius = Config.AutoDodgeDistance
    circle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
    circle.Color3 = COLOR_RANGE_OUT
    circle.Transparency = 0.35
    circle.CFrame = CFrame.new(0, -2.8, 0) * CFrame.Angles(math.rad(90), 0, 0)
    circle.AlwaysOnTop = true
    circle.ZIndex = 5
    circle.Visible = false
    return circle
end
local rangeCircle = createRangeCircle()

local function getHorizontalDistance(posA, posB)
    local dx = posA.X - posB.X
    local dz = posA.Z - posB.Z
    return math.sqrt(dx * dx + dz * dz)
end

local function updateRangeCircleColor(currentDist)
    if not Config.ShowRangeCircle or not myHrp or not cachedOpponent then
        if rangeCircle.Visible then
            rangeCircle.Visible = false
        end
        return
    end
    if not rangeCircle.Visible then
        rangeCircle.Visible = true
    end
    if os.clock() < telegraphUntil then
        return
    end
    local dist = currentDist
    if dist == nil and cachedOppHrp and cachedOppHrp.Parent then
        dist = getHorizontalDistance(myHrp.Position, cachedOppHrp.Position)
    end
    local targetColor = (dist and dist <= Config.AutoDodgeDistance) and COLOR_RANGE_IN or COLOR_RANGE_OUT
    if rangeCircle.Color3 ~= targetColor then
        rangeCircle.Color3 = targetColor
    end
end

local function flashAttackTelegraph(color, duration)
    if not Config.ShowRangeCircle or not Config.AttackTelegraph or not myHrp then
        return
    end
    telegraphUntil = os.clock() + duration
    rangeCircle.Visible = true
    rangeCircle.Color3 = color
    if telegraphResetThread then
        pcall(task.cancel, telegraphResetThread)
    end
    telegraphResetThread = task.delay(duration, function()
        telegraphResetThread = nil
        if isRunning and os.clock() >= telegraphUntil then
            updateRangeCircleColor()
        end
    end)
end

local function setupRangeCircleAdornee()
    if not myHrp or not myHrp.Parent then return end
    local function attach()
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
        rangeCircle.Adornee = myHrp
        rangeCircle.Parent = myHrp
    end
    if not pcall(attach) then
        -- Destroyed children cannot be reparented after their character is removed.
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
    spoofToken = spoofToken + 1
    local token = spoofToken
    activeSpoofVector = targetDirection
    pcall(function() TryDash:Fire() end)
    task.delay(0.05, clearSpoofIfMatch, token)
end

local function performDirectionalDodge(opponentCharacter)
    local attackingHand = opponentCharacter and opponentCharacter:GetAttribute("AttackingHand")
    local slipDir = "Right"

    if Config.DirectionalDodge then
        if attackingHand and string.find(tostring(attackingHand), "Left") then
            slipDir = "Right"
        else
            slipDir = "Left"
        end
        if cachedReverseInputs then
            slipDir = (slipDir == "Right") and "Left" or "Right"
        end
    end

    executeSlipDash(slipDir)
end

-- Property Lock Helper (auto-cleans when instance is destroyed)
local function clearPropertyLocks()
    for inst, entry in pairs(PropertyLocks) do
        pcall(function() entry.changed:Disconnect() end)
        pcall(function() entry.destroying:Disconnect() end)
        PropertyLocks[inst] = nil
    end
end

local function setPropertyLock(instance, value)
    if PropertyLocks[instance] then
        pcall(function() PropertyLocks[instance].changed:Disconnect() end)
        pcall(function() PropertyLocks[instance].destroying:Disconnect() end)
        PropertyLocks[instance] = nil
    end
    if value == nil or not instance then return end

    local changedConn = instance.Changed:Connect(function(newVal)
        if newVal ~= value then
            instance.Value = value
        end
    end)
    local destroyingConn = instance.Destroying:Connect(function()
        if PropertyLocks[instance] then
            pcall(function() PropertyLocks[instance].changed:Disconnect() end)
            pcall(function() PropertyLocks[instance].destroying:Disconnect() end)
            PropertyLocks[instance] = nil
        end
    end)
    PropertyLocks[instance] = { changed = changedConn, destroying = destroyingConn }
    instance.Value = value
end

-- Edge-Triggered Ability Energy Refill (idle at 100%; recovers cleanly after ability use or hitstun)
local ABILITY_REFILL_AFTER_USE_SEC   = 0.40
local ABILITY_REFILL_AFTER_DRAIN_SEC = 0.50
local ABILITY_REFILL_AFTER_HIT_SEC   = 0.20
local ABILITY_BOUNCE_WINDOW_SEC      = 0.25

local abilityWatchInst = nil
local abilityChangedConn = nil
local abilityDestroyConn = nil
local abilityRefillThread = nil
local isSelfAbilityWrite = false
local lastAbilityVal = nil
local lastAbilityRefillClock = 0
local abilityBounceCount = 0

local function cancelAbilityRefillTimer()
    if abilityRefillThread then
        pcall(task.cancel, abilityRefillThread)
        abilityRefillThread = nil
    end
end

local function cleanupAbilityWatcher()
    cancelAbilityRefillTimer()
    if abilityChangedConn then
        pcall(function() abilityChangedConn:Disconnect() end)
        abilityChangedConn = nil
    end
    if abilityDestroyConn then
        pcall(function() abilityDestroyConn:Disconnect() end)
        abilityDestroyConn = nil
    end
    abilityWatchInst = nil
    isSelfAbilityWrite = false
    lastAbilityVal = nil
    abilityBounceCount = 0
end

local function refillAbilityOnce(inst)
    abilityRefillThread = nil
    if not isRunning or not Config.InfiniteAbility then return end
    if not inst or not inst.Parent or inst ~= abilityWatchInst then return end

    local cur = tonumber(inst.Value)
    if cur and cur >= 100 then
        lastAbilityVal = cur
        abilityBounceCount = 0
        return
    end

    isSelfAbilityWrite = true
    pcall(function()
        inst.Value = 100
    end)
    lastAbilityVal = tonumber(inst.Value) or 100
    lastAbilityRefillClock = os.clock()
    isSelfAbilityWrite = false
end

local function scheduleAbilityRefill(abilityObj, delaySec, replaceExisting)
    if not isRunning or not Config.InfiniteAbility then return end
    if not abilityObj or not abilityObj.Parent or abilityObj ~= abilityWatchInst then return end
    if abilityRefillThread then
        if not replaceExisting then return end
        pcall(task.cancel, abilityRefillThread)
        abilityRefillThread = nil
    end
    abilityRefillThread = task.delay(delaySec, refillAbilityOnce, abilityObj)
end

local function syncAbilityWatcher(abilityObj)
    if not Config.InfiniteAbility or not abilityObj or not abilityObj.Parent then
        cleanupAbilityWatcher()
        return
    end
    if abilityWatchInst == abilityObj and abilityChangedConn then
        if (tonumber(abilityObj.Value) or 100) < 100 then
            scheduleAbilityRefill(abilityObj, ABILITY_REFILL_AFTER_HIT_SEC, false)
        end
        return
    end

    cleanupAbilityWatcher()
    abilityWatchInst = abilityObj
    lastAbilityVal = tonumber(abilityObj.Value) or 100

    if lastAbilityVal < 100 then
        refillAbilityOnce(abilityObj)
    end

    abilityChangedConn = abilityObj.Changed:Connect(function(rawVal)
        if isSelfAbilityWrite then return end
        if not isRunning or not Config.InfiniteAbility or abilityWatchInst ~= abilityObj then return end

        local newNum = tonumber(rawVal)
        if not newNum then return end

        local prev = lastAbilityVal or newNum
        lastAbilityVal = newNum

        if newNum >= 100 then
            abilityBounceCount = 0
            cancelAbilityRefillTimer()
            return
        end

        local now = os.clock()
        if (now - lastAbilityRefillClock) < ABILITY_BOUNCE_WINDOW_SEC then
            -- Hitstun or post-cast server sync pushed bar < 100 shortly after refill: back off briefly and recover instead of giving up
            abilityBounceCount = abilityBounceCount + 1
            local bounceDelay = (abilityBounceCount >= 3) and 0.65 or 0.30
            scheduleAbilityRefill(abilityObj, bounceDelay, false)
            return
        end

        abilityBounceCount = 0
        if newNum < prev then
            local settleDelay = (newNum <= 0) and ABILITY_REFILL_AFTER_USE_SEC or ABILITY_REFILL_AFTER_DRAIN_SEC
            scheduleAbilityRefill(abilityObj, settleDelay, true)
        else
            -- Energy moved up while still < 100 (e.g. passive gain from taking a hit after cast): ensure recovery to 100%
            scheduleAbilityRefill(abilityObj, ABILITY_REFILL_AFTER_HIT_SEC, false)
        end
    end)

    abilityDestroyConn = abilityObj.Destroying:Connect(function()
        if abilityWatchInst == abilityObj then
            cleanupAbilityWatcher()
        end
    end)
end

-- Event-Driven Camera Override (zero per-frame polling, zero FOV jitter)
local settingFOV = false
local settingZoom = false
local originalCameraSettings = setmetatable({}, {__mode = "k"})
local originalZoomDistance = LocalPlayer.CameraMaxZoomDistance
local lastAppliedZoom = nil

local function bindCameraSignals(cam)
    if Connections.FOVLock then
        Connections.FOVLock:Disconnect()
        Connections.FOVLock = nil
    end
    if not cam then return end
    if not originalCameraSettings[cam] then
        originalCameraSettings[cam] = {original = cam.FieldOfView}
    end
    trackConn("FOVLock", cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
        if not isRunning or settingFOV or not Config.EnableFOV then return end
        if cam.FieldOfView ~= Config.FieldOfView then
            settingFOV = true
            cam.FieldOfView = Config.FieldOfView
            originalCameraSettings[cam].applied = Config.FieldOfView
            settingFOV = false
        end
    end))
end

local function applyCameraSettings()
    pcall(function()
        CurrentCamera = Workspace.CurrentCamera
        if CurrentCamera then
            bindCameraSignals(CurrentCamera)
            if Config.EnableFOV and CurrentCamera.FieldOfView ~= Config.FieldOfView then
                settingFOV = true
                CurrentCamera.FieldOfView = Config.FieldOfView
                originalCameraSettings[CurrentCamera].applied = Config.FieldOfView
                settingFOV = false
            elseif not Config.EnableFOV and originalCameraSettings[CurrentCamera].applied ~= nil then
                settingFOV = true
                CurrentCamera.FieldOfView = originalCameraSettings[CurrentCamera].original
                originalCameraSettings[CurrentCamera].applied = nil
                settingFOV = false
            end
        end
        if LocalPlayer and LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
            lastAppliedZoom = Config.CameraDistance
            settingZoom = false
        end
    end)
end

local function restoreCameraSettings()
    settingFOV = true
    for cam, settings in pairs(originalCameraSettings) do
        pcall(function()
            if settings.applied ~= nil and cam.FieldOfView == settings.applied then
                cam.FieldOfView = settings.original
            end
        end)
    end
    settingFOV = false
    settingZoom = true
    pcall(function()
        if lastAppliedZoom ~= nil and LocalPlayer.CameraMaxZoomDistance == lastAppliedZoom then
            LocalPlayer.CameraMaxZoomDistance = originalZoomDistance
        end
    end)
    settingZoom = false
end

trackConn("CameraChanged", Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    CurrentCamera = Workspace.CurrentCamera
    applyCameraSettings()
end))

trackConn("ZoomLock", LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(function()
    if not isRunning or settingZoom then return end
    if LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
        settingZoom = true
        LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
        lastAppliedZoom = Config.CameraDistance
        settingZoom = false
    end
end))

applyCameraSettings()

-- =============================================================================
-- CASCADE UI CATEGORIES, TABS & BUILDER HELPERS
-- =============================================================================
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
        ValueChanged = function(_, v)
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
        ValueChanged = function(_, raw)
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
            if os.clock() - lastClick < 0.25 then return end
            lastClick = os.clock()
            task.spawn(fn)
        end,
    })
end

-- =============================================================================
-- TAB 1: COMBAT (TELEMETRY, ASSISTANCE, RANGES)
-- =============================================================================
local TelemetryForm = CombatTab:PageSection({
    Title = "Live Match Telemetry",
    Subtitle = "Real-time opponent tracking, range gate & network diagnostics.",
}):Form()

local function makeTelemetryRow(title)
    local row = TelemetryForm:Row()
    row:Left():TitleStack({ Title = title })
    return row:Right():Label({ Text = "N/A" })
end

local LblOpponent = makeTelemetryRow("Opponent")
local LblDistance = makeTelemetryRow("Distance & Gate")
local LblStyles   = makeTelemetryRow("Styles (You / Opp)")
local LblNetwork  = makeTelemetryRow("Ping & M2 Target")
local LblState    = makeTelemetryRow("Stamina & Reverse")

local lastTelOpp, lastTelDist, lastTelStyles, lastTelNet, lastTelState = "", "", "", "", ""

local function setLabelIfChanged(lbl, prev, text)
    if text ~= prev then
        pcall(function() lbl.Text = text end)
        return text
    end
    return prev
end

updateTelemetryUI = function()
    refreshPingCache()

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
    end
    if myHrp and (rangeCircle.Adornee ~= myHrp or rangeCircle.Parent ~= myHrp) then
        setupRangeCircleAdornee()
    end

    if not cachedOpponent then
        if rangeCircle.Visible and os.clock() >= telegraphUntil then
            rangeCircle.Visible = false
        end
        if not isMenuOpen then return end

        local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
        local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
        local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
        local pingText = Config.PingAdaptive
            and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
            or string.format("%dms (Static)", roundedPing)
        local staminaPct = getStaminaPercent()
        local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
        local guardText = (cachedBlockObj and cachedBlockObj.Parent)
            and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
            or ""
        local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"

        lastTelOpp    = setLabelIfChanged(LblOpponent, lastTelOpp, "None")
        lastTelDist   = setLabelIfChanged(LblDistance, lastTelDist, "Out of Range")
        lastTelStyles = setLabelIfChanged(LblStyles, lastTelStyles, myStyleName .. " / N/A")
        lastTelNet    = setLabelIfChanged(LblNetwork, lastTelNet, string.format("%s | M2 %.2fs", pingText, getEffectiveDelay(Config.M2Delay, true)))
        lastTelState  = setLabelIfChanged(LblState, lastTelState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
        return
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
    end

    local currentDist = (cachedOppHrp and myHrp) and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position) or nil
    updateRangeCircleColor(currentDist)
    local oppStyleName = syncOpponentStyle()
    if not isMenuOpen then return end

    local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
    local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
    local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
    local pingText = Config.PingAdaptive
        and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
        or string.format("%dms (Static)", roundedPing)
    local staminaPct = getStaminaPercent()
    local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
    local guardText = (cachedBlockObj and cachedBlockObj.Parent)
        and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
        or ""

    local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
    local distText = roundedDist and string.format("%.1f studs (%s)", roundedDist, (currentDist <= Config.AutoDodgeDistance) and "IN" or "OUT") or "Out of Range"

    local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"
    local myShort = (StylesModule[myStyleName] and StylesModule[myStyleName].ShortName) or myStyleName
    local oppShort = (StylesModule[oppStyleName] and StylesModule[oppStyleName].ShortName) or oppStyleName

    local m2Eff = getEffectiveDelay(Config.M2Delay, true)

    lastTelOpp    = setLabelIfChanged(LblOpponent, lastTelOpp, cachedOppName)
    lastTelDist   = setLabelIfChanged(LblDistance, lastTelDist, distText)
    lastTelStyles = setLabelIfChanged(LblStyles, lastTelStyles, string.format("%s (%s) / %s (%s)", myStyleName, myShort, oppStyleName, oppShort))
    lastTelNet    = setLabelIfChanged(LblNetwork, lastTelNet, string.format("%s | M2 %.2fs", pingText, m2Eff))
    lastTelState  = setLabelIfChanged(LblState, lastTelState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
end

task.spawn(function()
    while isRunning and ENV.LOADED_RZOUBG do
        pcall(updateTelemetryUI)
        task.wait(0.75)
    end
end)

local CombatForm = CombatTab:PageSection({
    Title = "Combat Assistance",
    Subtitle = "Core evasion, counter-punch, and M1 chain systems.",
}):Form()

addToggle(CombatForm, "Auto Dodge", "Automatically slip-dashes incoming light, heavy & ultimate attacks.", "AutoDodge")
addToggle(CombatForm, "Directional Dodge", "Slips opposite to the opponent's attacking fist.", "DirectionalDodge")
addToggle(CombatForm, "Anti-Feint", "Cancels pending dodge and counters enemy feints with M1.", "AntiFeint")
addToggle(CombatForm, "Auto Counter M2", "Throws a fast M1 counter on non-ultimate heavy startup.", "AutoCounter")
addToggle(CombatForm, "Spam M1 Chain", "Hold M1 to rapidly spam light punches (yields to Auto Dodge).", "PerfectPunch", function(v)
    if not v then stopPerfectPunchChain() end
end)
addToggle(CombatForm, "Smart Stamina Guard", "Skips Auto Dodge when stamina drops below threshold.", "SmartStaminaGuard")
addSlider(CombatForm, "Min Dodge Stamina", "Minimum stamina % required for Auto Dodge.", 0, 50, 1, "%.0f%%", "MinStaminaToDodge")

local RangeForm = CombatTab:PageSection({
    Title = "Activation Ranges",
    Subtitle = "Match trigger distances to the 3D floor range ring.",
}):Form()

addToggle(RangeForm, "Enforce Distance Gate", "Only trigger combat modules inside configured stud ranges.", "EnforceDistance")
addSlider(RangeForm, "Auto Dodge Range", "Max distance to trigger Auto Dodge & ring radius.", 1.0, 15.0, 0.1, "%.1f", "AutoDodgeDistance", function(v)
    rangeCircle.Radius = v
    rangeCircle.InnerRadius = math.max(0.1, v - 0.25)
    updateRangeCircleColor()
end)
addSlider(RangeForm, "Anti-Feint Range", "Max distance to counter feints with M1.", 1.0, 15.0, 0.1, "%.1f", "AntiFeintDistance")
addSlider(RangeForm, "Auto Counter Range", "Max distance to throw heavy counter punches.", 1.0, 15.0, 0.1, "%.1f", "AutoCounterDistance")

-- =============================================================================
-- TAB 2: TIMING (ADAPTIVE INTELLIGENCE, DELAYS, PRESETS)
-- =============================================================================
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

local function applyCombatPreset(label, m1, m2, heavyRel, ult, dodgeDist, feintDist, counterDist)
    Config.M1Delay = m1
    Config.M2Delay = m2
    Config.HeavyReleaseDelay = heavyRel
    Config.UltDelay = ult
    Config.AutoDodgeDistance = dodgeDist
    Config.AntiFeintDistance = feintDist
    Config.AutoCounterDistance = counterDist
    Config.EnforceDistance = true
    rangeCircle.Radius = dodgeDist
    rangeCircle.InnerRadius = math.max(0.1, dodgeDist - 0.25)

    ControlSyncList.M1Delay.Set(m1)
    ControlSyncList.M2Delay.Set(m2)
    ControlSyncList.HeavyReleaseDelay.Set(heavyRel)
    ControlSyncList.UltDelay.Set(ult)
    ControlSyncList.AutoDodgeDistance.Set(dodgeDist)
    ControlSyncList.AntiFeintDistance.Set(feintDist)
    ControlSyncList.AutoCounterDistance.Set(counterDist)
    ControlSyncList.EnforceDistance.Set(true)

    updateRangeCircleColor()
    if updateTelemetryUI then updateTelemetryUI() end
    if Config.AutoSave then scheduleSaveConfig() end
    notifyUser("Preset Applied", label .. " active.")
end

addButton(PresetsForm, "Safe / Legit", "M1 0.34s | M2 0.50s | Hold 0.18s | Ult 0.40s", "Apply", function()
    applyCombatPreset("Safe / Legit", 0.34, 0.50, 0.18, 0.40, 7.5, 7.0, 6.0)
end)
addButton(PresetsForm, "Balanced (Default)", "M1 0.30s | M2 0.46s | Hold 0.16s | Ult 0.36s", "Apply", function()
    applyCombatPreset("Balanced", 0.30, 0.46, 0.16, 0.36, 8.5, 8.0, 6.5)
end)
addButton(PresetsForm, "Aggressive / Fast", "M1 0.24s | M2 0.40s | Hold 0.13s | Ult 0.30s", "Apply", function()
    applyCombatPreset("Aggressive", 0.24, 0.40, 0.13, 0.30, 9.5, 9.0, 7.5)
end)

-- =============================================================================
-- TAB 3: VISUALS (FLOOR RING & CAMERA CONTROLS)
-- =============================================================================
local RingForm = VisualsTab:PageSection({
    Title = "3D Range Visualizer",
    Subtitle = "Floor distance indicator and color-coded attack telegraphs.",
}):Form()

addToggle(RingForm, "Show Floor Range Circle", "Red = Outside Auto Dodge range, Green = Inside range.", "ShowRangeCircle", function(v)
    if not v then
        rangeCircle.Visible = false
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
addSlider(CameraForm, "Field of View", "Camera viewing angle (30 - 120).", 30, 120, 1, "%.0f", "FieldOfView", function(v)
    if Config.EnableFOV then
        local cam = Workspace.CurrentCamera
        if cam then
            CurrentCamera = cam
            settingFOV = true
            cam.FieldOfView = v
            if originalCameraSettings[cam] then originalCameraSettings[cam].applied = v end
            settingFOV = false
        end
    end
end)
addSlider(CameraForm, "Camera Zoom Distance", "Max camera zoom distance (10 - 120 studs).", 10, 120, 1, "%.0f", "CameraDistance", function(v)
    if LocalPlayer then
        settingZoom = true
        LocalPlayer.CameraMaxZoomDistance = v
        lastAppliedZoom = v
        settingZoom = false
    end
end)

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

addToggle(BlatantForm, "Infinite Ability Energy", "Refills AbilityEnergy to 100% once after each ability use (no lock).", "InfiniteAbility", function(v)
    local abilityObj = CharacterData and CharacterData:FindFirstChild("AbilityEnergy")
    syncAbilityWatcher(v and abilityObj or nil)
end)

-- =============================================================================
-- TAB 5: SETTINGS (CONFIG, WINDOW, KEYBIND, UNLOAD)
-- =============================================================================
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
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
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
        syncAbilityWatcher(Config.InfiniteAbility and (CharacterData and CharacterData:FindFirstChild("AbilityEnergy")) or nil)
        pcall(function() Window.UIBlur = Config.UIBlur end)
        pcall(function() Window.Dropshadow = Config.Dropshadow end)
        setFloatingIconVisible(Config.ShowToggleIcon)
        applyCameraSettings()
        if not Config.ShowRangeCircle then
            rangeCircle.Visible = false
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
    setFloatingIconVisible(v)
end)

local HotkeyRow = LifecycleForm:Row()
HotkeyRow:Left():TitleStack({ Title = "Menu Toggle Key", Subtitle = "Press to show or hide the UI (default K)." })
local menuKeyCtrl = HotkeyRow:Right():KeybindField({
    Value = currentToggleKey,
    ValueChanged = function(_, newKey)
        if typeof(newKey) == "EnumItem" then
            if Config.MenuKey == newKey.Name then return end
            currentToggleKey = newKey
            Config.MenuKey = newKey.Name
            if Config.AutoSave then scheduleSaveConfig() end
        end
    end,
    BindPressed = function(_, _, inputComplete, gp)
        if not inputComplete then return end
        local typing = false
        pcall(function() typing = UserInputService:GetFocusedTextBox() ~= nil end)
        if gp and typing then return end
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

-- =============================================================================
-- PLAYER STATE BINDER & CHARACTER WATCHERS
-- =============================================================================
local function bindPlayerState(stateFolder)
    if not stateFolder then return end
    myState = stateFolder

    for _, key in ipairs({ "ReverseInputs", "LockedOn", "MyStyle", "OccupiedAdded", "CharDataAdded", "StateParts", "AttackingEnd", "StunnedEnd" }) do
        if Connections[key] then
            pcall(function() Connections[key]:Disconnect() end)
            Connections[key] = nil
        end
    end

    local function bindOccupiedChild(child)
        if child.Name == "ReverseInputs" then
            cachedReverseInputs = child.Value
            trackConn("ReverseInputs", child.Changed:Connect(function(v)
                cachedReverseInputs = v
            end))
            if Config.NoReverseInputs then
                setPropertyLock(child, false)
            end
        elseif child.Name == "LockedOn" then
            trackConn("LockedOn", child:GetPropertyChangedSignal("Value"):Connect(function()
                refreshOpponentCache()
                if updateTelemetryUI then updateTelemetryUI() end
            end))
            refreshOpponentCache()
        elseif child.Name == "Stunned" then
            cachedStunnedObj = child
            trackConn("StunnedEnd", child.Changed:Connect(function(isStunned)
                if not isStunned and Config.InfiniteAbility and abilityWatchInst and abilityWatchInst.Parent then
                    if (tonumber(abilityWatchInst.Value) or 100) < 100 then
                        scheduleAbilityRefill(abilityWatchInst, ABILITY_REFILL_AFTER_HIT_SEC, false)
                    end
                end
            end))
        elseif child.Name == "Ragdolled" then
            cachedRagdollObj = child
        elseif child.Name == "Dashing" then
            cachedDashingObj = child
        elseif child.Name == "Attacking" then
            cachedAttackingObj = child
            trackConn("AttackingEnd", child.Changed:Connect(function(isAttacking)
                if not isAttacking and isHoldingM1 and Config.PerfectPunch then
                    task.defer(tryChainPunch)
                end
            end))
        elseif child.Name == "Blocking" then
            cachedBlockingObj = child
        end
    end

    local function bindCharDataChild(child)
        if child.Name == "Stamina" or child.Name == "CurrentStamina" or child.Name == "Energy" then
            cachedStaminaObj = child
        elseif child.Name == "BlockHealth" or child.Name == "Guard" or child.Name == "Block" or child.Name == "Shield" then
            cachedBlockObj = child
        elseif child.Name == "AbilityEnergy" then
            syncAbilityWatcher(Config.InfiniteAbility and child or nil)
        end
    end

    local function attachPlayerData(folder)
        PlayerData = folder
        local styleVal = folder:FindFirstChild("Style")
        if styleVal then
            cachedMyStyleLower = tostring(styleVal.Value):lower()
            trackConn("MyStyle", styleVal.Changed:Connect(function(newStyle)
                cachedMyStyleLower = tostring(newStyle):lower()
            end))
        end
    end

    local function attachOccupied(folder)
        Occupied = folder
        for _, child in ipairs(folder:GetChildren()) do
            bindOccupiedChild(child)
        end
        trackConn("OccupiedAdded", folder.ChildAdded:Connect(bindOccupiedChild))
    end

    local function attachCharacterData(folder)
        CharacterData = folder
        cachedStaminaObj = nil
        cachedBlockObj = nil
        cleanupAbilityWatcher()
        for _, child in ipairs(folder:GetChildren()) do
            bindCharDataChild(child)
        end
        trackConn("CharDataAdded", folder.ChildAdded:Connect(bindCharDataChild))
    end

    Occupied = stateFolder:FindFirstChild("Occupied")
    PlayerData = stateFolder:FindFirstChild("PlayerData")
    CharacterData = stateFolder:FindFirstChild("CharacterData")

    cachedStunnedObj = nil
    cachedRagdollObj = nil
    cachedDashingObj = nil
    cachedAttackingObj = nil
    cachedBlockingObj = nil
    cachedStaminaObj = nil
    cachedBlockObj = nil

    if PlayerData then attachPlayerData(PlayerData) end
    if Occupied then attachOccupied(Occupied) end
    if CharacterData then attachCharacterData(CharacterData) end

    trackConn("StateParts", stateFolder.ChildAdded:Connect(function(child)
        if child.Name == "PlayerData" then
            attachPlayerData(child)
        elseif child.Name == "Occupied" then
            attachOccupied(child)
        elseif child.Name == "CharacterData" then
            attachCharacterData(child)
        end
    end))

    refreshOpponentCache()
    if updateTelemetryUI then
        updateTelemetryUI()
    end
end

bindPlayerState(myState)

trackConn("StateAdded", States.ChildAdded:Connect(function(child)
    if child.Name == LocalPlayer.Name then
        bindPlayerState(child)
    end
end))

trackConn("CharAdded", LocalPlayer.CharacterAdded:Connect(function(char)
    if not isRunning then return end
    cancelPendingDodge()
    stopPerfectPunchChain()
    isHoldingM2 = false
    lastManualM1Clock = 0
    lastManualM2Clock = 0
    lastSpamClock = 0
    myChar = char
    local root = char:WaitForChild("HumanoidRootPart", 5)
    if not isRunning or LocalPlayer.Character ~= char then return end
    myHrp = root
    setupRangeCircleAdornee()
    applyCameraSettings()
end))

-- =============================================================================
-- SPAM M1 & MANUAL INPUT HOOKS + ATTACK INTERCEPTION ENGINE
-- =============================================================================
trackConn("PerfectPunchBegan", UserInputService.InputBegan:Connect(function(input, gp)
    if not isRunning or gp or isMenuOpen then return end
    local now = os.clock()
    if input.UserInputType == Enum.UserInputType.MouseButton2 then
        isHoldingM2 = true
        lastManualM2Clock = now
        stopPerfectPunchChain()
        return
    end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        lastManualM1Clock = now
        lastPunchAttempt = now
        if Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
            isHoldingM1 = true
            lastSpamClock = now
            startPerfectPunchLoop()
        end
    end
end))

trackConn("PerfectPunchEnded", UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        stopPerfectPunchChain()
    elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
        isHoldingM2 = false
    end
end))

trackConn("PerfectPunchBlur", UserInputService.WindowFocusReleased:Connect(function()
    isHoldingM2 = false
    stopPerfectPunchChain()
end))

local MAX_FEATURE_RANGE = 15.0
local MAX_HELD_HEAVY_SEC = 2.0

local IGNORED_ANIM_TOKENS = {
    "idle", "walk", "run", "jump", "fall", "climb", "swim",
    "dash", "dodge", "block", "guard", "stun", "hit"
}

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
    if not obj then return false end
    for _, attrName in ipairs({ "Charging", "HoldingHeavy", "HeavyCharge", "HoldingM2", "Charge" }) do
        local val = obj:GetAttribute(attrName)
        if val == true or (type(val) == "number" and val > 0) then
            return true
        end
    end
    return false
end

local function hasHoldValueChild(folder)
    if not folder then return false end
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

local function isOpponentHoldingHeavy(attackerChar, oppState, oppOccupied, oppAnimator)
    if hasHoldAttribute(attackerChar) or hasHoldAttribute(oppState) or hasHoldAttribute(oppOccupied) then
        return true
    end
    if hasHoldValueChild(oppOccupied) or hasHoldValueChild(oppState) then
        return true
    end
    if oppAnimator then
        for _, track in ipairs(oppAnimator:GetPlayingAnimationTracks()) do
            if track.IsPlaying then
                local tName = track.Name and track.Name:lower() or ""
                if string.find(tName, "charg", 1, true) or string.find(tName, "hold", 1, true) then
                    return true
                end
                if not isIgnoredAnimName(tName) and track.Speed <= 0.22 and (track.Speed <= 0.05 or track.TimePosition >= 0.04) then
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

local function executeScheduledDodge(token, attackerCharacter, allowStunRetry)
    activeDodgeThread = nil
    if token ~= dodgeGeneration then return end
    if not isRunning or not Config.AutoDodge then return end
    if not cachedOpponent or cachedOpponent ~= attackerCharacter or not cachedOpponent.Parent then return end
    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myHrp then return end
    end
    local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
        and cachedOppHrp
        or (attackerCharacter and attackerCharacter:FindFirstChild("HumanoidRootPart"))
    if not oppHrp or not oppHrp.Parent then return end
    if Config.EnforceDistance and getHorizontalDistance(myHrp.Position, oppHrp.Position) > Config.AutoDodgeDistance then
        return
    end
    if not canExecuteDodge() then return end

    local isInHitstun = (cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true)
    performDirectionalDodge(attackerCharacter)

    -- If hitstun was ending while punched in a combo, fire one recovery retry so dash isn't swallowed
    if isInHitstun and allowStunRetry then
        activeDodgeThread = task.delay(0.06, executeScheduledDodge, token, attackerCharacter, false)
    end
end

local function scheduleDodge(delaySec, attackerCharacter)
    cancelPendingDodge()
    local token = dodgeGeneration
    activeDodgeThread = task.delay(delaySec, executeScheduledDodge, token, attackerCharacter, true)
end

local function scheduleHeldHeavyWatch(normalDelaySec, attackerCharacter)
    cancelPendingDodge()
    local token = dodgeGeneration
    local startTime = os.clock()

    local oppState = States:FindFirstChild(attackerCharacter.Name)
    local oppOccupied = oppState and oppState:FindFirstChild("Occupied")
    local oppHum = attackerCharacter:FindFirstChildOfClass("Humanoid")
    local oppAnimator = oppHum and oppHum:FindFirstChildOfClass("Animator") or oppHum

    local lastSwingAnimClock = 0
    if oppAnimator and oppAnimator.AnimationPlayed then
        activeHeavyAnimConn = oppAnimator.AnimationPlayed:Connect(function(animTrack)
            if token ~= dodgeGeneration then return end
            local tName = animTrack and animTrack.Name and animTrack.Name:lower() or ""
            if not isIgnoredAnimName(tName) then
                lastSwingAnimClock = os.clock()
            end
        end)
    end

    activeDodgeThread = task.spawn(function()
        local detectedHold = false
        local holdStartClock = 0
        while isRunning and token == dodgeGeneration do
            local now = os.clock()
            local elapsed = now - startTime
            if elapsed >= MAX_HELD_HEAVY_SEC then
                break
            end
            if not attackerCharacter.Parent or isOpponentInterrupted(oppOccupied) then
                dodgeGeneration = dodgeGeneration + 1
                cleanupHeavyAnimConn()
                activeDodgeThread = nil
                return
            end

            local holdingNow = isOpponentHoldingHeavy(attackerCharacter, oppState, oppOccupied, oppAnimator)
            if holdingNow then
                if not detectedHold then
                    detectedHold = true
                    holdStartClock = now
                    flashAttackTelegraph(COLOR_TELEGRAPH_HOLD, 0.90)
                elseif lastSwingAnimClock > holdStartClock and (now - holdStartClock) >= 0.04 then
                    -- New attack swing played while holding -> released
                    break
                end
            elseif detectedHold then
                -- Hold state/pause just released without stun/ragdoll/dash interruption
                break
            else
                local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
                if elapsed >= 0.18 and attackingVal and attackingVal.Value == false then
                    -- Heavy windup aborted early before releasing
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end
                if elapsed >= normalDelaySec then
                    -- Standard unheld heavy timing reached
                    cleanupHeavyAnimConn()
                    executeScheduledDodge(token, attackerCharacter, true)
                    return
                end
            end

            task.wait(0.02)
        end

        cleanupHeavyAnimConn()
        if not isRunning or token ~= dodgeGeneration then return end

        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.35)
        local releaseWait = math.max(0.03, Config.HeavyReleaseDelay - getAdaptiveOffsetSec())
        activeDodgeThread = task.delay(releaseWait, executeScheduledDodge, token, attackerCharacter, true)
    end)
end

trackConn("ReplicateAttack", ReplicateTryAttack.OnClientEvent:Connect(function(payload)
    if not isRunning then return end
    if type(payload) ~= "table" then return end

    local attackerCharacter = payload[2]
    if not attackerCharacter or attackerCharacter == myChar then
        return
    end

    if not cachedOpponent or not cachedOpponent.Parent then
        refreshOpponentCache()
    end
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

    local oppHrp
    if attackerCharacter == cachedOpponent then
        if not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
        end
        oppHrp = cachedOppHrp
    else
        oppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
    end
    if not oppHrp then return end

    -- Horizontal (XZ) distance matches the 2D floor range circle 1:1
    local currentDistance = getHorizontalDistance(myHrp.Position, oppHrp.Position)
    if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then
        return
    end

    -- Zero-Copy Binary Buffer String Extraction (bounds-checked)
    local rawBuf = payload[1]
    local attackStr
    if type(rawBuf) == "buffer" or typeof(rawBuf) == "buffer" then
        local bLen = buffer.len(rawBuf)
        if bLen < 6 then return end
        local strLen = buffer.readu32(rawBuf, 2)
        if strLen < 20 or (6 + strLen) > bLen then return end
        attackStr = buffer.readstring(rawBuf, 6, strLen)
    elseif type(rawBuf) == "string" then
        attackStr = rawBuf
    else
        return
    end

    if not attackStr or #attackStr < 20 then return end

    -- Zero-allocation direct byte evaluation
    local isHeavy    = (string.byte(attackStr, 5) == 49)
    local isUltimate = (string.byte(attackStr, 6) == 49)
    local isFeint    = (string.byte(attackStr, 20) == 49)

    -- Ghost Style Instant Counter Pulse (only when Ghost is equipped and attack is not a feint)
    if Config.GhostAbilityCounter and cachedMyStyleLower == "ghost" and not isFeint then
        UseSpecial:Fire({ PushDirection = "Down" })
        UseSpecial:Fire({ PushDirection = "Up" })
    end

    -- Feint Handling: cancels any queued dash/dodge and counters feints cleanly with M1 (never dashes)
    if isFeint then
        flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
        if not Config.AntiFeint then
            return
        end
        cancelPendingDodge()

        local inFeintRange = (not Config.EnforceDistance) or (currentDistance <= Config.AntiFeintDistance)
        if inFeintRange and canCounterNow() then
            fireM1Punch()
        end
        return
    end

    local isHeavyAttack = isHeavy and not isUltimate

    -- Auto Counter on Non-Ultimate Heavy Startup: strictly gated by Config.AutoCounter; falls through to AutoDodge if busy
    local inCounterRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoCounterDistance)
    if isHeavyAttack and Config.AutoCounter and inCounterRange and canCounterNow() then
        cancelPendingDodge()
        fireM1Punch()
        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
        return
    end

    -- Visual Attack Telegraph (runs after scheduling counter/dodge so it never delays reaction)
    if isUltimate then
        flashAttackTelegraph(COLOR_TELEGRAPH_ULT, 0.48)
    elseif isHeavy then
        flashAttackTelegraph(COLOR_TELEGRAPH_M2, 0.42)
    else
        flashAttackTelegraph(COLOR_TELEGRAPH_M1, 0.28)
    end

    -- Auto Dodge Gate: strictly matched to floor circle radius + Smart Stamina/Ragdoll Guard
    local inDodgeRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoDodgeDistance)
    if not Config.AutoDodge or not inDodgeRange or not canExecuteDodge() then
        return
    end

    local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
    local effDelay = getEffectiveDelay(baseDelay, isHeavyAttack)

    if isHeavyAttack and Config.DetectHeldHeavy then
        scheduleHeldHeavyWatch(effDelay, attackerCharacter)
    else
        scheduleDodge(effDelay, attackerCharacter)
    end
end))

-- =============================================================================
-- UNLOAD & CLEANUP HANDLER
-- =============================================================================
ENV.UNLOAD_RZOUBG = function()
    if not isRunning then return end
    isRunning = false
    stopPerfectPunchChain()
    setMenuOpenState(false)
    restoreCameraSettings()
    if telegraphResetThread then
        pcall(task.cancel, telegraphResetThread)
        telegraphResetThread = nil
    end
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
        if Config.AutoSave then saveConfigToDisk() end
    end
    for _, conn in pairs(Connections) do
        pcall(function() conn:Disconnect() end)
    end
    clearPropertyLocks()
    cleanupAbilityWatcher()
    cancelPendingDodge()
    if rangeCircle then
        pcall(function() rangeCircle:Destroy() end)
    end
    if floatingGui then
        pcall(function() floatingGui:Destroy() end)
        floatingGui = nil
    end
    if modalGui then
        pcall(function() modalGui:Destroy() end)
        modalGui = nil
        modalBtn = nil
    end
    if Controls and rawGetMoveVector then
        Controls.GetMoveVector = rawGetMoveVector
    end
    pcall(function()
        if App and App.Destroy then
            App:Destroy()
        elseif App and App.__instance then
            App.__instance:Destroy()
        end
    end)
    ENV.LOADED_RZOUBG = nil
    ENV.UNLOAD_RZOUBG = nil
end

-- Window close delegates to the same idempotent teardown.
pcall(function()
    local root = Window.__instance
    if root then
        trackConn("WindowDestroying", root.Destroying:Connect(function()
            if isRunning and ENV.UNLOAD_RZOUBG then ENV.UNLOAD_RZOUBG() end
        end))
    end
end)

if not configLoaded and configLoadStatus ~= "missing" then
    notifyUser("Config Not Loaded", tostring(configLoadDetail), true)
end
notifyUser("RZO HUB", "Frosted Dark HD ready.")
