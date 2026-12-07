-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- rzi9ahub - Untitled Boxing Game (UBG) [CASCADE UI EDITION]
-- UI Framework: Cascade UI Library (White & Obsidian Black HD Theme)
-- Systems: Packet Interception, Non-Queue Pre-Impact Auto-Dodge, Anti-Feint,
--          Auto-Counter, UBG Combo-Synced M1 Chain (Android/PC/Hardware),
--          White Ash & Ult Safe Logic, Zero-Edge Infinite Ability Energy
-- =============================================================================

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
ENV.LOADED_RZOUBG = true

-- Core Engine Services
local Players           = getService("Players")
local Workspace         = getService("Workspace")
local ReplicatedStorage = getService("ReplicatedStorage")
local UserInputService  = getService("UserInputService")
local RunService        = getService("RunService")
local HttpService       = getService("HttpService")
local Stats             = getService("Stats")
local TweenService      = getService("TweenService")
local StarterGui        = getService("StarterGui")

local function bootAlert(title, text, duration)
    warn("[" .. tostring(title) .. "] " .. tostring(text))
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = tostring(title),
            Text = tostring(text):sub(1, 120),
            Duration = duration or 5,
        })
    end)
end

if not game:IsLoaded() then
    pcall(function() game.Loaded:Wait() end)
end

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    pcall(function()
        Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    end)
    LocalPlayer = Players.LocalPlayer
end
if not LocalPlayer then
    ENV.LOADED_RZOUBG = nil
    bootAlert("rzi9ahub", "LocalPlayer unavailable at execute time.")
    return
end

local PlayerScripts = LocalPlayer:FindFirstChild("PlayerScripts") or LocalPlayer:WaitForChild("PlayerScripts", 8)
local CONFIG_FILE = "RZOHub/ubg_config.json"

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
    M1Delay = 0.23,
    M2Delay = 0.40,
    UltDelay = 0.30,
    ConfigVersion = 8,
    PingAdaptive = true,
    SmartM2StyleOffset = true,
    DetectHeldHeavy = true,
    HeavyReleaseDelay = 0.12,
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

local State = {
    isRunning = true,
    isMenuOpen = true,
    holdingM1 = false,
    holdingM2 = false,
    manualM1Clk = 0,
    manualM2Clk = 0,
    spamClk = 0,
    punchGen = 0,
    lastPunchAttempt = 0,
    lastScriptPunchClk = 0,
    heldTouchInput = nil,
    heldHardwareInput = nil,
    activeDodgeThread = nil,
    saveDebounceThread = nil,
    sessionStart = os.clock(),
    dodges = 0,
    feints = 0,
    heavies = 0,
    toggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K,
    currentCamera = Workspace.CurrentCamera,
    myChar = LocalPlayer.Character,
    myHrp = nil,
    myHum = nil,
    myState = nil,
    Occupied = nil,
    PlayerData = nil,
    CharacterData = nil,
    opp = nil,
    oppHrp = nil,
    oppName = "",
    oppStyleLower = "",
    myStyleLower = "",
    reverseInputs = false,
    stunnedObj = nil,
    hitstunObj = nil,
    ragdollObj = nil,
    dashingObj = nil,
    attackingObj = nil,
    blockingObj = nil,
    staminaObj = nil,
    blockObj = nil,
    pingMs = 60,
    Controls = nil,
    rawGetMoveVector = nil,
    activeSpoofVector = nil,
}
State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
State.myHum = State.myChar and State.myChar:FindFirstChildOfClass("Humanoid")

local Remotes = {
    RemoteEvents = nil,
    MobileEvents = nil,
    ReplicateTryAttack = nil,
    TryPunch = nil,
    TryDash = nil,
    UseSpecial = nil,
    States = nil,
    StylesModule = {},
    ready = false,
}

local Connections = {}
local PropertyLocks = {}
local API = {}
local Tabs = {}
local Cascade = nil
local App = nil
local Window = nil
local rangeCircle = nil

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

local function clearConnPrefix(prefix)
    for k, conn in pairs(Connections) do
        if type(k) == "string" and k:sub(1, #prefix) == prefix then
            pcall(function() conn:Disconnect() end)
            Connections[k] = nil
        end
    end
end

function API.notify(title, content)
    if not Config.EnableNotifications then return end
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title,
            Text = content,
            Duration = 2,
        })
    end)
end

-- Config Serialization
function API.saveConfig()
    if State.saveDebounceThread then
        pcall(task.cancel, State.saveDebounceThread)
        State.saveDebounceThread = nil
    end
    pcall(function()
        if not writefile then return end
        if makefolder and isfolder and not isfolder("RZOHub") then
            makefolder("RZOHub")
        end
        local data = {
            AutoDodge = Config.AutoDodge,
            EnforceDistance = Config.EnforceDistance,
            AutoDodgeDistance = Config.AutoDodgeDistance,
            DirectionalDodge = Config.DirectionalDodge,
            AntiFeint = Config.AntiFeint,
            AntiFeintDistance = Config.AntiFeintDistance,
            AutoCounter = Config.AutoCounter,
            AutoCounterDistance = Config.AutoCounterDistance,
            PerfectPunch = Config.PerfectPunch,
            PerfectPunchDelayMs = Config.PerfectPunchDelayMs,
            M1Delay = Config.M1Delay,
            M2Delay = Config.M2Delay,
            UltDelay = Config.UltDelay,
            ConfigVersion = 8,
            PingAdaptive = Config.PingAdaptive,
            SmartM2StyleOffset = Config.SmartM2StyleOffset,
            DetectHeldHeavy = Config.DetectHeldHeavy,
            HeavyReleaseDelay = Config.HeavyReleaseDelay,
            SmartStaminaGuard = Config.SmartStaminaGuard,
            MinStaminaToDodge = Config.MinStaminaToDodge,
            NoReverseInputs = Config.NoReverseInputs,
            InfiniteAbility = Config.InfiniteAbility,
            GhostAbilityCounter = Config.GhostAbilityCounter,
            UltSafeLogic = Config.UltSafeLogic,
            ShowRangeCircle = Config.ShowRangeCircle,
            AttackTelegraph = Config.AttackTelegraph,
            EnableFOV = Config.EnableFOV,
            FieldOfView = Config.FieldOfView,
            CameraDistance = Config.CameraDistance,
            AutoSave = Config.AutoSave,
            EnableNotifications = Config.EnableNotifications,
            ShowToggleIcon = Config.ShowToggleIcon,
            UIBlur = Config.UIBlur,
            Dropshadow = Config.Dropshadow,
            MenuKey = Config.MenuKey,
        }
        writefile(CONFIG_FILE, HttpService:JSONEncode(data))
    end)
end

function API.scheduleSave()
    if API.updateTelemetryUI and State.isMenuOpen then
        task.defer(API.updateTelemetryUI)
    end
    if State.saveDebounceThread then
        pcall(task.cancel, State.saveDebounceThread)
    end
    State.saveDebounceThread = task.delay(0.4, function()
        State.saveDebounceThread = nil
        if State.isRunning then
            API.saveConfig()
        end
    end)
end

function API.loadConfig()
    local ok, res = pcall(function()
        if not isfile or not readfile then return nil end
        if isfile(CONFIG_FILE) then
            return HttpService:JSONDecode(readfile(CONFIG_FILE))
        end
        return nil
    end)
    if ok and type(res) == "table" then
        for k, v in pairs(res) do
            if Config[k] ~= nil and type(Config[k]) == type(v) then
                Config[k] = v
            end
        end
        local ver = tonumber(res.ConfigVersion) or 0
        if ver < 3 then
            if res.M2Delay == 0.45 or res.M2Delay == 0.34 then Config.M2Delay = 0.46 end
            if res.AutoCounterDistance == 7.5 then Config.AutoCounterDistance = 6.5 end
            if res.UltDelay == 0.38 then Config.UltDelay = 0.36 end
        end
        if ver < 4 then Config.SmartStaminaGuard = false end
        if ver < 6 then Config.AutoCounter = false end
        if ver < 7 then
            if res.M1Delay == 0.30 then Config.M1Delay = 0.26 end
            if res.M2Delay == 0.46 then Config.M2Delay = 0.42 end
            if res.UltDelay == 0.36 then Config.UltDelay = 0.32 end
            if res.HeavyReleaseDelay == 0.16 then Config.HeavyReleaseDelay = 0.13 end
        end
        if ver < 8 then
            if res.M1Delay == 0.26 then Config.M1Delay = 0.23 end
            if res.M2Delay == 0.42 then Config.M2Delay = 0.40 end
            if res.UltDelay == 0.32 then Config.UltDelay = 0.30 end
            if res.HeavyReleaseDelay == 0.13 then Config.HeavyReleaseDelay = 0.12 end
        end
        Config.ConfigVersion = 8
        State.toggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K
        return true
    end
    return false
end

API.loadConfig()

-- =============================================================================
-- 1. CASCADE UI LIBRARY LOADER (MULTI-MIRROR + LOCAL CACHE)
-- =============================================================================
(function()
    local CASCADE_CACHE = "RZOHub/cascade_v140.luau"
    local CASCADE_URLS = {
        "https://raw.githubusercontent.com/smoothhubv1-prog/Cascade-UI-Library/refs/heads/main/Ui.luau",
        "https://github.com/cascadeui/Cascade/releases/latest/download/dist.luau",
        "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist.luau",
        "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist-unminified.luau",
    }

    local function compileSource(src)
        if type(src) ~= "string" or #src < 1000 then
            error("empty or short source")
        end
        local fn, err = loadstring(src)
        if not fn then error(err or "loadstring failed") end
        local lib = fn()
        if type(lib) ~= "table" or type(lib.New) ~= "function" then
            error("invalid Cascade module")
        end
        return lib
    end

    local function fetchHttp(url)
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
        error("HTTP fetch failed")
    end

    local lastErr = "unknown"
    local okCache, cachedLib = pcall(function()
        if isfile and readfile and isfile(CASCADE_CACHE) then
            return compileSource(readfile(CASCADE_CACHE))
        end
        return nil
    end)
    if okCache and type(cachedLib) == "table" then
        Cascade = cachedLib
        return
    end

    for _, url in ipairs(CASCADE_URLS) do
        local ok, res = pcall(function()
            local src = fetchHttp(url)
            local lib = compileSource(src)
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
            Cascade = res
            return
        else
            lastErr = tostring(res)
        end
    end

    bootAlert("rzi9ahub UI Error", "Cascade load failed: " .. lastErr, 8)
end)()

if type(Cascade) ~= "table" then
    ENV.LOADED_RZOUBG = nil
    return
end

local function Icon(...)
    for _, name in ipairs({ ... }) do
        if Cascade.Symbols and Cascade.Symbols[name] then
            return Cascade.Symbols[name]
        end
    end
    return Cascade.Symbols and Cascade.Symbols["boltFill"]
end

-- =============================================================================
-- 2. PROTECTED CASCADE WINDOW, THEME & HEADER CHROME (RENDERS IMMEDIATELY)
-- =============================================================================
(function()
    local WHITE_PURE    = Color3.fromHex("#FFFFFF")
    local EMERALD_PILL  = Color3.fromHex("#2C9670")
    local TOGGLE_ON     = Color3.fromHex("#E4E4E7")
    local TOGGLE_OFF    = Color3.fromHex("#3F3F46")
    local BTN_TOP       = Color3.fromHex("#27272A")
    local BTN_BOTTOM    = Color3.fromHex("#121215")

    local function buildFrostedDark()
        return {
            Background       = Color3.fromHex("#09090B"),
            View             = Color3.fromHex("#101014"),
            ViewBorder       = WHITE_PURE,
            Sidebar          = Color3.fromHex("#07070A"),
            Titlebar         = Color3.fromHex("#111115"),
            SwitchAccent     = WHITE_PURE,
            Selection        = WHITE_PURE,
            SelectionStroke  = WHITE_PURE,
            SelectionFocused = EMERALD_PILL,
            Toggle = { SwitchOn = TOGGLE_ON, SwitchOff = TOGGLE_OFF },
            Button = { FillPrimary = ColorSequence.new(BTN_TOP, BTN_BOTTOM) },
        }
    end

    local FrostedBlackWhiteAccent = {
        _id = "FrostedMonochromeHD",
        Dark = buildFrostedDark(),
        Light = buildFrostedDark(),
    }
    if Cascade.Accents then
        Cascade.Accents.FrostedMonochromeHD = FrostedBlackWhiteAccent
    end

    pcall(function()
        local darkTheme = Cascade.Themes and Cascade.Themes.Dark
        if type(darkTheme) == "table" then
            if type(darkTheme.Text) == "table" then
                if darkTheme.Text.Primary and darkTheme.Text.Primary[2] then darkTheme.Text.Primary[2].Value = 0.02 end
                if darkTheme.Text.Secondary and darkTheme.Text.Secondary[2] then darkTheme.Text.Secondary[2].Value = 0.24 end
                if darkTheme.Text.Tertiary and darkTheme.Text.Tertiary[2] then darkTheme.Text.Tertiary[2].Value = 0.42 end
            end
            if type(darkTheme.Controls) == "table" then
                if darkTheme.Controls.Background and darkTheme.Controls.Background[2] then darkTheme.Controls.Background[2].Value = 0.26 end
                if darkTheme.Controls.View and darkTheme.Controls.View[2] then darkTheme.Controls.View[2].Value = 0.22 end
                if darkTheme.Controls.Sidebar and darkTheme.Controls.Sidebar[2] then darkTheme.Controls.Sidebar[2].Value = 0.24 end
                if darkTheme.Controls.Titlebar and darkTheme.Controls.Titlebar[2] then darkTheme.Controls.Titlebar[2].Value = 0.16 end
                if darkTheme.Controls.ViewBorder and darkTheme.Controls.ViewBorder[2] then darkTheme.Controls.ViewBorder[2].Value = 0.86 end
                if darkTheme.Controls.SelectionFocused and darkTheme.Controls.SelectionFocused[2] then darkTheme.Controls.SelectionFocused[2].Value = 0.12 end
                if darkTheme.Controls.Separator and darkTheme.Controls.Separator.Background then
                    darkTheme.Controls.Separator.Background[1].Value = WHITE_PURE
                    darkTheme.Controls.Separator.Background[2].Value = 0.88
                end
            end
        end
    end)

    local function polishCascadeInstance(inst)
        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
            inst.TextStrokeTransparency = 1
        elseif inst:IsA("UIStroke") then
            if inst.Thickness < 1 then inst.Thickness = 1 end
            pcall(function() inst.ApplyStrokeMode = Enum.ApplyStrokeMode.Border end)
        end
    end

    local okApp, createdApp = pcall(function()
        return Cascade.New({
            Name = "rzi9ahub",
            WindowPill = true,
            Theme = (Cascade.Themes and Cascade.Themes.Dark) or (Cascade.Themes and Cascade.Themes.Light),
            Accent = FrostedBlackWhiteAccent,
        })
    end)
    if not okApp or type(createdApp) ~= "table" then
        bootAlert("rzi9ahub UI Error", "Cascade.New failed: " .. tostring(createdApp), 8)
        return
    end
    App = createdApp

    local WindowSize = UDim2.fromOffset(780, 495)
    pcall(function()
        local cam = Workspace.CurrentCamera
        if cam then
            local vp = cam.ViewportSize
            WindowSize = UDim2.fromOffset(
                math.clamp(math.floor(vp.X - 40), 460, 800),
                math.clamp(math.floor(vp.Y - 40), 320, 510)
            )
        end
    end)

    local okWin, createdWin = pcall(function()
        return App:Window({
            Title = "Dashboard",
            Subtitle = "Untitled Boxing Game • live session",
            Size = WindowSize,
            Searching = false,
            Resizable = true,
            Draggable = true,
            CanExit = false,
            Dropshadow = Config.Dropshadow,
            UIBlur = Config.UIBlur,
        })
    end)
    if not okWin or type(createdWin) ~= "table" then
        -- Retry cleanly without Blur/Dropshadow on constrained mobile/executors
        okWin, createdWin = pcall(function()
            return App:Window({
                Title = "Dashboard",
                Subtitle = "Untitled Boxing Game • live session",
                Size = WindowSize,
                Searching = false,
                Resizable = true,
                Draggable = true,
                CanExit = false,
                Dropshadow = false,
                UIBlur = false,
            })
        end)
    end
    if not okWin or type(createdWin) ~= "table" then
        bootAlert("rzi9ahub UI Error", "App:Window failed: " .. tostring(createdWin), 8)
        return
    end
    Window = createdWin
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

    local function makeHeaderPill(parent, layoutOrder, iconAsset, iconColor, textStr, onClick)
        local cls = onClick and "TextButton" or "Frame"
        local pill = Instance.new(cls)
        pill.Name = "HeaderPill"
        pill.LayoutOrder = layoutOrder
        pill.AutomaticSize = Enum.AutomaticSize.X
        pill.Size = UDim2.fromOffset(0, 24)
        pill.BackgroundColor3 = Color3.fromRGB(22, 22, 27)
        pill.BackgroundTransparency = 0.22
        pill.BorderSizePixel = 0
        if onClick then
            pill.AutoButtonColor = false
            pill.Text = ""
        end
        pill.Parent = parent

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 6)
        corner.Parent = pill

        local stroke = Instance.new("UIStroke")
        stroke.Thickness = 1
        stroke.Color = Color3.fromRGB(255, 255, 255)
        stroke.Transparency = 0.88
        stroke.Parent = pill

        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 8)
        pad.PaddingRight = UDim.new(0, 9)
        pad.Parent = pill

        local lay = Instance.new("UIListLayout")
        lay.FillDirection = Enum.FillDirection.Horizontal
        lay.Padding = UDim.new(0, 5)
        lay.SortOrder = Enum.SortOrder.LayoutOrder
        lay.VerticalAlignment = Enum.VerticalAlignment.Center
        lay.Parent = pill

        local ico = Instance.new("ImageLabel")
        ico.Size = UDim2.fromOffset(12, 12)
        ico.BackgroundTransparency = 1
        ico.Image = iconAsset or ""
        ico.ImageColor3 = iconColor or Color3.fromRGB(255, 255, 255)
        ico.LayoutOrder = 1
        ico.Parent = pill

        local lbl = Instance.new("TextLabel")
        lbl.AutomaticSize = Enum.AutomaticSize.X
        lbl.Size = UDim2.fromOffset(0, 16)
        lbl.BackgroundTransparency = 1
        lbl.Font = Enum.Font.GothamMedium
        lbl.TextSize = 11
        lbl.TextColor3 = Color3.fromRGB(228, 228, 231)
        lbl.Text = textStr
        lbl.LayoutOrder = 2
        lbl.Parent = pill

        if onClick then
            trackConn(nil, pill.MouseButton1Click:Connect(onClick))
        end
        return lbl
    end

    pcall(function()
        local st = Window.Structures
        if not st then return end

        local glowParent = (st.Sidebar and st.Sidebar:FindFirstChild("LayoutIgnore")) or st.SidebarMargins
        if glowParent then
            local glow = Instance.new("Frame")
            glow.Name = "WhiteAmbientGlow"
            glow.Size = UDim2.fromOffset(200, 148)
            glow.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            glow.BackgroundTransparency = 0
            glow.BorderSizePixel = 0
            glow.ZIndex = 0
            glow.Parent = glowParent

            local gc = Instance.new("UICorner")
            gc.CornerRadius = UDim.new(0, 10)
            gc.Parent = glow

            local gg = Instance.new("UIGradient")
            gg.Rotation = 45
            gg.Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.85),
                NumberSequenceKeypoint.new(0.45, 0.94),
                NumberSequenceKeypoint.new(1, 1.0),
            })
            gg.Parent = glow
        end

        if st.Toolbar then st.Toolbar.Size = UDim2.new(1, 0, 0, 40) end
        if st.SidebarList then
            st.SidebarList.Position = UDim2.fromOffset(0, 40)
            st.SidebarList.Size = UDim2.new(1, 0, 1, -40)

            local brandFrame = Instance.new("Frame")
            brandFrame.Name = "BrandHeader"
            brandFrame.LayoutOrder = -100
            brandFrame.Size = UDim2.new(1, 0, 0, 52)
            brandFrame.BackgroundTransparency = 1
            brandFrame.BorderSizePixel = 0
            brandFrame.Parent = st.SidebarList

            local brandPad = Instance.new("UIPadding")
            brandPad.PaddingLeft = UDim.new(0, 6)
            brandPad.PaddingRight = UDim.new(0, 6)
            brandPad.PaddingBottom = UDim.new(0, 6)
            brandPad.Parent = brandFrame

            local emblem = Instance.new("Frame")
            emblem.Size = UDim2.fromOffset(34, 34)
            emblem.Position = UDim2.fromOffset(0, 4)
            emblem.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            emblem.BackgroundTransparency = 0.04
            emblem.BorderSizePixel = 0
            emblem.Parent = brandFrame

            local ec = Instance.new("UICorner")
            ec.CornerRadius = UDim.new(0, 8)
            ec.Parent = emblem

            local es = Instance.new("UIStroke")
            es.Thickness = 1
            es.Color = Color3.fromRGB(255, 255, 255)
            es.Transparency = 0.35
            es.Parent = emblem

            local eg = Instance.new("UIGradient")
            eg.Rotation = 125
            eg.Color = ColorSequence.new({
                ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
                ColorSequenceKeypoint.new(1, Color3.fromRGB(205, 205, 212)),
            })
            eg.Parent = emblem

            local emblemText = Instance.new("TextLabel")
            emblemText.Size = UDim2.fromScale(1, 1)
            emblemText.BackgroundTransparency = 1
            emblemText.Font = Enum.Font.GothamBlack
            emblemText.TextSize = 15
            emblemText.TextColor3 = Color3.fromRGB(9, 9, 12)
            emblemText.Text = "r9"
            emblemText.Parent = emblem

            local brandTitle = Instance.new("TextLabel")
            brandTitle.Position = UDim2.fromOffset(44, 4)
            brandTitle.Size = UDim2.new(1, -46, 0, 18)
            brandTitle.BackgroundTransparency = 1
            brandTitle.Font = Enum.Font.GothamBold
            brandTitle.TextSize = 15
            brandTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
            brandTitle.TextXAlignment = Enum.TextXAlignment.Left
            brandTitle.TextTruncate = Enum.TextTruncate.AtEnd
            brandTitle.Text = "rzi9ahub"
            brandTitle.Parent = brandFrame

            local brandSub = Instance.new("TextLabel")
            brandSub.Position = UDim2.fromOffset(44, 22)
            brandSub.Size = UDim2.new(1, -46, 0, 14)
            brandSub.BackgroundTransparency = 1
            brandSub.Font = Enum.Font.GothamMedium
            brandSub.TextSize = 11
            brandSub.TextColor3 = Color3.fromRGB(161, 161, 170)
            brandSub.TextXAlignment = Enum.TextXAlignment.Left
            brandSub.TextTruncate = Enum.TextTruncate.AtEnd
            brandSub.Text = "Untitled Boxing Game"
            brandSub.Parent = brandFrame

            local sep = Instance.new("Frame")
            sep.AnchorPoint = Vector2.new(0, 1)
            sep.Position = UDim2.fromScale(0, 1)
            sep.Size = UDim2.new(1, 0, 0, 1)
            sep.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
            sep.BackgroundTransparency = 0.90
            sep.BorderSizePixel = 0
            sep.Parent = brandFrame
        end

        local trailing = st.Titlebar and st.Titlebar.Trailing
        if trailing then
            trailing.AutomaticSize = Enum.AutomaticSize.X
            local strip = Instance.new("Frame")
            strip.Name = "HeaderPillsStrip"
            strip.AutomaticSize = Enum.AutomaticSize.X
            strip.Size = UDim2.new(0, 0, 0, 26)
            strip.BackgroundTransparency = 1
            strip.Parent = trailing

            local stripLayout = Instance.new("UIListLayout")
            stripLayout.FillDirection = Enum.FillDirection.Horizontal
            stripLayout.Padding = UDim.new(0, 6)
            stripLayout.SortOrder = Enum.SortOrder.LayoutOrder
            stripLayout.VerticalAlignment = Enum.VerticalAlignment.Center
            stripLayout.Parent = strip

            makeHeaderPill(strip, 1, Icon("tagFill", "tag"), Color3.fromRGB(218, 175, 110), "v2.1")
            makeHeaderPill(strip, 2, Icon("link", "sparkles"), Color3.fromRGB(255, 255, 255), "rzi9ahub", function()
                API.notify("rzi9ahub", "Untitled Boxing Game active.")
            end)
            State.headerClockLbl = makeHeaderPill(strip, 3, Icon("clock", "timer"), Color3.fromRGB(161, 161, 170), "00:00:00")
        end
    end)
end)()

if not App or not Window then
    ENV.LOADED_RZOUBG = nil
    return
end

-- =============================================================================
-- 3. MODAL MOUSE UNLOCKER & FLOATING TOGGLE PILL
-- =============================================================================
(function()
    local modalGui = nil
    local modalBtn = nil
    local settingMouseState = false
    local savedMouseIconEnabled = UserInputService.MouseIconEnabled
    local savedMouseBehavior = UserInputService.MouseBehavior

    local okPg, pGui = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if okPg and pGui then
        pcall(function()
            local old = pGui:FindFirstChild("RZO_MouseUnlocker")
            if old then old:Destroy() end
        end)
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

    local function applyMouseUnlock()
        if not State.isMenuOpen then return end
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

    API.setMenuOpen = function(open)
        local wasOpen = State.isMenuOpen
        State.isMenuOpen = open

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
            if API.stopPerfectPunch then API.stopPerfectPunch() end
            applyMouseUnlock()
            task.defer(applyMouseUnlock)
            if API.updateTelemetryUI then
                task.defer(API.updateTelemetryUI)
            end
        elseif wasOpen then
            restoreMouseState()
            task.defer(restoreMouseState)
        end
    end

    API.syncMenuOpen = function()
        local body = Window.Structures and Window.Structures.Body
        if body and not body.Parent then
            if State.isMenuOpen then
                API.setMenuOpen(false)
            end
            return
        end
        local okMin, minimized = pcall(function() return Window.Minimized end)
        if okMin and type(minimized) == "boolean" then
            local open = not minimized
            if body and body.Visible == false then
                open = false
            end
            if open ~= State.isMenuOpen then
                API.setMenuOpen(open)
            elseif open then
                applyMouseUnlock()
            end
        end
    end

    API.setMenuOpen(true)

    trackConn("MouseIconLock", UserInputService:GetPropertyChangedSignal("MouseIconEnabled"):Connect(function()
        if not State.isRunning or not State.isMenuOpen or settingMouseState then return end
        if not UserInputService.MouseIconEnabled then
            savedMouseIconEnabled = false
            settingMouseState = true
            UserInputService.MouseIconEnabled = true
            settingMouseState = false
        end
    end))

    trackConn("MouseBehaviorLock", UserInputService:GetPropertyChangedSignal("MouseBehavior"):Connect(function()
        if not State.isRunning or not State.isMenuOpen or settingMouseState then return end
        local current = UserInputService.MouseBehavior
        if current ~= Enum.MouseBehavior.Default then
            savedMouseBehavior = current
            settingMouseState = true
            UserInputService.MouseBehavior = Enum.MouseBehavior.Default
            settingMouseState = false
        end
    end))

    task.spawn(function()
        while State.isRunning and ENV.LOADED_RZOUBG do
            API.syncMenuOpen()
            task.wait(0.15)
        end
    end)

    local floatingGui = nil
    local function createFloatingPill()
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
            local pGui2 = LocalPlayer:FindFirstChildOfClass("PlayerGui")
            if pGui2 then floatingGui.Parent = pGui2 end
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
        letter.Text = "r9"
        letter.TextColor3 = Color3.fromRGB(255, 255, 255)
        letter.Font = Enum.Font.GothamBlack
        letter.TextSize = 18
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
                    API.syncMenuOpen()
                end
            end
        end))
    end
    createFloatingPill()

    API.setFloatingVisible = function(visible)
        if floatingGui then
            floatingGui.Enabled = visible and true or false
        end
    end

    API.destroyUiChrome = function()
        if floatingGui then
            pcall(function() floatingGui:Destroy() end)
            floatingGui = nil
        end
        if modalGui then
            pcall(function() modalGui:Destroy() end)
            modalGui = nil
            modalBtn = nil
        end
    end
end)()

-- =============================================================================
-- 4. CORE MATH, PING, TELEGRAPH RING, PROPERTY LOCKS & CAMERA
-- =============================================================================
function API.getHorizontalDistance(posA, posB)
    local dx = posA.X - posB.X
    local dz = posA.Z - posB.Z
    return math.sqrt(dx * dx + dz * dz)
end

(function()
    local PING_RTT_FACTOR = 0.00095
    local MIN_EFFECTIVE_DELAY = 0.03
    local MIN_M2_EFFECTIVE_DELAY = 0.15

    local STYLE_M2_OFFSET = {
        ghost = -0.05, chronos = -0.05, ["hands low"] = -0.05, counter = -0.05,
        shotgun = -0.04, freedom = -0.04, kimura = -0.04, ["long guard"] = -0.04,
        trickster = -0.04, wolf = -0.04, bullet = -0.04,
        hitman = 0.04, basic = 0.05, ["switch hit"] = 0.06, hawk = 0.08,
        ["white ash"] = 0.08, corkscrew = 0.09, turtle = 0.10, charge = 0.10,
        ippo = 0.10, slugger = 0.12, hammer = 0.12, smash = 0.13, ["iron fist"] = 0.14,
    }

    local function findFirstChildByNames(parent, names)
        if not parent then return nil end
        for _, name in ipairs(names) do
            local found = parent:FindFirstChild(name)
            if found then return found end
        end
        return nil
    end

    function API.refreshPing()
        local ok, val = pcall(function()
            local net = Stats and Stats:FindFirstChild("Network")
            local items = net and net:FindFirstChild("ServerStatsItem")
            local pingItem = items and items:FindFirstChild("Data Ping")
            local v = pingItem and pingItem:GetValue()
            if type(v) == "number" and v > 0 then return v end
            if LocalPlayer and LocalPlayer.GetNetworkPing then
                return LocalPlayer:GetNetworkPing() * 2000
            end
            return nil
        end)
        if ok and type(val) == "number" and val > 0 then
            State.pingMs = val
        end
    end

    function API.getAdaptiveOffsetSec()
        if not Config.PingAdaptive or State.pingMs <= 0 then
            return 0
        end
        return math.clamp(State.pingMs * PING_RTT_FACTOR, 0.02, 0.19)
    end

    function API.getEffectiveDelay(baseDelay, isHeavyAttack)
        local adjusted = baseDelay - API.getAdaptiveOffsetSec()
        if isHeavyAttack then
            local styleOff = Config.SmartM2StyleOffset and (STYLE_M2_OFFSET[State.oppStyleLower] or 0) or 0
            return math.max(MIN_M2_EFFECTIVE_DELAY, adjusted + styleOff)
        end
        return math.max(MIN_EFFECTIVE_DELAY, adjusted)
    end

    function API.getStaminaPercent()
        if not State.staminaObj or not State.staminaObj.Parent then return nil end
        local raw = tonumber(State.staminaObj.Value)
        if not raw then return nil end
        local maxObj = State.CharacterData and findFirstChildByNames(State.CharacterData, { "MaxStamina", "MaxEnergy" })
        local maxVal = maxObj and tonumber(maxObj.Value)
        if maxVal and maxVal > 0 then
            return (raw / maxVal) * 100
        end
        if raw >= 0 and raw <= 1.05 then return raw * 100 end
        return raw
    end

    function API.syncOppStyle()
        if State.oppName == "" or not Remotes.States then
            State.oppStyleLower = ""
            return "N/A"
        end
        local oppState = Remotes.States:FindFirstChild(State.oppName)
        local oppStyle = oppState and oppState:FindFirstChild("PlayerData") and oppState.PlayerData:FindFirstChild("Style")
        local styleName = (oppStyle and oppStyle.Value and tostring(oppStyle.Value)) or "N/A"
        if styleName ~= "N/A" and styleName ~= "" then
            State.oppStyleLower = styleName:lower()
        end
        return styleName
    end

    function API.refreshOppCache()
        if (not State.Occupied or not State.Occupied.Parent) and State.myState and State.myState.Parent then
            State.Occupied = State.myState:FindFirstChild("Occupied")
        end
        local locked = State.Occupied and State.Occupied:FindFirstChild("LockedOn") and State.Occupied.LockedOn.Value
        if locked then
            if locked ~= State.opp or not State.oppHrp or not State.oppHrp.Parent then
                State.opp = locked
                State.oppName = locked.Name
                State.oppHrp = locked:FindFirstChild("HumanoidRootPart")
            end
            API.syncOppStyle()
        else
            State.opp = nil
            State.oppName = ""
            State.oppHrp = nil
            State.oppStyleLower = ""
        end
    end
end)()

-- 3D Floor Range Ring & Telegraph
(function()
    API.TELEGRAPH = {
        M1    = Color3.fromRGB(255, 225, 50),
        M2    = Color3.fromRGB(255, 145, 30),
        Hold  = Color3.fromRGB(255, 255, 190),
        Ult   = Color3.fromRGB(190, 70, 255),
        Feint = Color3.fromRGB(70, 170, 255),
    }

    rangeCircle = Instance.new("CylinderHandleAdornment")
    rangeCircle.Name = "RZORangeIndicator"
    rangeCircle.Height = 0.05
    rangeCircle.Radius = Config.AutoDodgeDistance + 0.11
    rangeCircle.InnerRadius = math.max(0.05, Config.AutoDodgeDistance - 0.11)
    rangeCircle.Color3 = Color3.fromRGB(255, 50, 50)
    rangeCircle.Transparency = 0.35
    rangeCircle.CFrame = CFrame.new(0, -2.97, 0) * CFrame.Angles(math.rad(90), 0, 0)
    rangeCircle.AlwaysOnTop = true
    rangeCircle.ZIndex = 5
    rangeCircle.Visible = false

    local COLOR_RANGE_IN     = Color3.fromRGB(50, 255, 100)
    local COLOR_RANGE_OUT    = Color3.fromRGB(255, 50, 50)
    local RING_HALF_THICK    = 0.11
    local RING_FLOOR_OFFSET  = 0.03
    local RING_FALLBACK_DROP = 2.97
    local RING_FLAT_ROT      = CFrame.Angles(math.rad(90), 0, 0)
    local RAY_DOWN_VEC       = Vector3.new(0, -10, 0)

    local telegraphUntil = 0
    local telegraphResetThread = nil
    local floorRayParams = RaycastParams.new()
    floorRayParams.FilterType = Enum.RaycastFilterType.Exclude
    floorRayParams.IgnoreWater = true
    local lastFilterChar = nil
    local lastFilterOpp = nil

    function API.syncRangeGeo(radiusOverride)
        local r = math.max(0.5, tonumber(radiusOverride) or Config.AutoDodgeDistance)
        rangeCircle.Radius = r + RING_HALF_THICK
        rangeCircle.InnerRadius = math.max(0.05, r - RING_HALF_THICK)
    end

    local function computeFloorY()
        local myHrp = State.myHrp
        if not myHrp or not myHrp.Parent then return 0 end
        local rootY = myHrp.Position.Y

        if lastFilterChar ~= State.myChar or lastFilterOpp ~= State.opp then
            lastFilterChar = State.myChar
            lastFilterOpp = State.opp
            local ignoreList = {}
            if State.myChar then table.insert(ignoreList, State.myChar) end
            if State.opp then table.insert(ignoreList, State.opp) end
            floorRayParams.FilterDescendantsInstances = ignoreList
        end

        local hit = Workspace:Raycast(myHrp.Position, RAY_DOWN_VEC, floorRayParams)
        if hit then
            local drop = rootY - hit.Position.Y
            if drop >= 1.2 and drop <= 6.5 then
                return hit.Position.Y + RING_FLOOR_OFFSET
            end
        end

        local myHum = State.myHum
        if (not myHum or not myHum.Parent) and State.myChar then
            myHum = State.myChar:FindFirstChildOfClass("Humanoid")
            State.myHum = myHum
        end
        if myHum then
            local legExtra = 0
            if myHum.RigType == Enum.HumanoidRigType.R6 then
                local leftLeg = State.myChar and State.myChar:FindFirstChild("Left Leg")
                legExtra = (leftLeg and leftLeg.Size.Y) or 2.0
            end
            local drop = math.clamp(myHum.HipHeight + (myHrp.Size.Y * 0.5) + legExtra - RING_FLOOR_OFFSET, 1.0, 8.0)
            return rootY - drop
        end

        return rootY - RING_FALLBACK_DROP
    end

    local function updateTransform()
        local myHrp = State.myHrp
        if not myHrp or not myHrp.Parent then return end
        if rangeCircle.Adornee ~= myHrp or rangeCircle.Parent ~= myHrp then
            rangeCircle.Adornee = myHrp
            rangeCircle.Parent = myHrp
        end
        local pos = myHrp.Position
        local floorY = computeFloorY()
        local worldFlatCF = CFrame.new(pos.X, floorY, pos.Z) * RING_FLAT_ROT
        rangeCircle.CFrame = myHrp.CFrame:ToObjectSpace(worldFlatCF)
    end

    function API.isTelegraphActive()
        return os.clock() < telegraphUntil
    end

    function API.cancelTelegraph()
        if telegraphResetThread then
            pcall(task.cancel, telegraphResetThread)
            telegraphResetThread = nil
        end
    end

    function API.updateRangeCircle(currentDist)
        if not Config.ShowRangeCircle or not State.myHrp or not State.myHrp.Parent or not State.opp then
            if rangeCircle.Visible then rangeCircle.Visible = false end
            return
        end
        updateTransform()
        if not rangeCircle.Visible then rangeCircle.Visible = true end
        if os.clock() < telegraphUntil then return end

        local dist = currentDist
        if dist == nil and State.oppHrp and State.oppHrp.Parent then
            dist = API.getHorizontalDistance(State.myHrp.Position, State.oppHrp.Position)
        end
        local targetColor = (dist and dist <= Config.AutoDodgeDistance) and COLOR_RANGE_IN or COLOR_RANGE_OUT
        if rangeCircle.Color3 ~= targetColor then
            rangeCircle.Color3 = targetColor
        end
    end

    function API.flashTelegraph(color, duration)
        if not Config.ShowRangeCircle or not Config.AttackTelegraph or not State.myHrp or not State.myHrp.Parent then
            return
        end
        telegraphUntil = os.clock() + duration
        updateTransform()
        rangeCircle.Visible = true
        rangeCircle.Color3 = color
        if telegraphResetThread then
            pcall(task.cancel, telegraphResetThread)
        end
        telegraphResetThread = task.delay(duration, function()
            telegraphResetThread = nil
            if State.isRunning and os.clock() >= telegraphUntil then
                API.updateRangeCircle()
            end
        end)
    end

    function API.setupRangeAdornee()
        API.syncRangeGeo(Config.AutoDodgeDistance)
        if State.myHrp and State.myHrp.Parent then
            updateTransform()
        end
    end
    API.setupRangeAdornee()

    trackConn("RangeCircleFrame", RunService.RenderStepped:Connect(function()
        if not State.isRunning or not Config.ShowRangeCircle then
            if rangeCircle.Visible then rangeCircle.Visible = false end
            return
        end
        if not State.myHrp or not State.myHrp.Parent then
            State.myChar = LocalPlayer.Character
            State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
            State.myHum = State.myChar and State.myChar:FindFirstChildOfClass("Humanoid")
        end
        if not State.myHrp or not State.myHrp.Parent or not State.opp or not State.opp.Parent then
            if rangeCircle.Visible and not API.isTelegraphActive() then
                rangeCircle.Visible = false
            end
            return
        end
        if not State.oppHrp or not State.oppHrp.Parent then
            State.oppHrp = State.opp:FindFirstChild("HumanoidRootPart")
        end
        local dist = (State.oppHrp and State.oppHrp.Parent)
            and API.getHorizontalDistance(State.myHrp.Position, State.oppHrp.Position)
            or nil
        API.updateRangeCircle(dist)
    end))
end)()

-- Combat Primitives, Zero-Edge Ability Energy, & Camera Lock
(function()
    local LOCAL_M1_LOCKOUT_SEC = 0.22
    local LOCAL_M2_LOCKOUT_SEC = 0.70

    function API.isLocalStunned()
        if State.stunnedObj and State.stunnedObj.Parent and State.stunnedObj.Value == true then return true end
        if State.hitstunObj and State.hitstunObj.Parent and State.hitstunObj.Value == true then return true end
        return false
    end

    function API.isLocalDashing()
        return (State.dashingObj and State.dashingObj.Parent and State.dashingObj.Value == true) or false
    end

    function API.isCharBusy()
        if State.holdingM2 or (os.clock() - State.manualM2Clk) < LOCAL_M2_LOCKOUT_SEC then return true end
        if API.isLocalStunned() or API.isLocalDashing() then return true end
        if State.ragdollObj and State.ragdollObj.Parent and State.ragdollObj.Value == true then return true end
        if State.attackingObj and State.attackingObj.Parent and State.attackingObj.Value == true then return true end
        if State.blockingObj and State.blockingObj.Parent and State.blockingObj.Value == true then return true end
        return false
    end

    function API.canCounterNow()
        if not State.isRunning or API.isCharBusy() then return false end
        if API.isUltHoldSuppressed and API.isUltHoldSuppressed() then return false end
        local now = os.clock()
        if (now - State.manualM1Clk) < LOCAL_M1_LOCKOUT_SEC or (now - State.lastPunchAttempt) < LOCAL_M1_LOCKOUT_SEC then
            return false
        end
        if Config.SmartStaminaGuard then
            local pct = API.getStaminaPercent()
            if pct and pct < 5 then return false end
        end
        return true
    end

    function API.fireM1Punch()
        local tryPunch = Remotes.TryPunch
        if not tryPunch then return end
        local now = os.clock()
        State.lastPunchAttempt = now
        State.lastScriptPunchClk = now
        pcall(function()
            tryPunch:Fire()
        end)
    end

    function API.canExecuteDodge()
        if API.isUltHoldSuppressed and API.isUltHoldSuppressed() then return false end
        if State.ragdollObj and State.ragdollObj.Parent and State.ragdollObj.Value == true then
            return false
        end
        if Config.SmartStaminaGuard then
            local pct = API.getStaminaPercent()
            if pct and pct < Config.MinStaminaToDodge then return false end
        end
        return true
    end

    -- Slip-Dash Execution
    local spoofToken = 0
    local function clearSpoofIfMatch(token)
        if token == spoofToken then
            State.activeSpoofVector = nil
        end
    end

    local function detectOpponentAttackHand(oppChar)
        if not oppChar then return nil end
        for _, attrName in ipairs({ "AttackingHand", "PunchHand", "Hand" }) do
            local v = oppChar:GetAttribute(attrName)
            if v ~= nil then return tostring(v):lower() end
        end
        local oppState = Remotes.States and Remotes.States:FindFirstChild(oppChar.Name)
        local oppOcc = oppState and oppState:FindFirstChild("Occupied")
        if oppOcc then
            local handVal = oppOcc:FindFirstChild("AttackingHand")
            if handVal and handVal.Value ~= nil then
                return tostring(handVal.Value):lower()
            end
        end
        local oppHum = oppChar:FindFirstChildOfClass("Humanoid")
        local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
        if oppAnim then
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

    function API.performDodge(oppChar)
        local tryDash = Remotes.TryDash
        if not tryDash then return end
        local slipDir = "Right"
        if Config.DirectionalDodge then
            local handLower = detectOpponentAttackHand(oppChar)
            slipDir = (handLower and string.find(handLower, "left", 1, true)) and "Right" or "Left"
            if State.reverseInputs then
                slipDir = (slipDir == "Right") and "Left" or "Right"
            end
        end
        spoofToken = spoofToken + 1
        local token = spoofToken
        State.activeSpoofVector = slipDir
        pcall(function() tryDash:Fire() end)
        task.delay(0.05, clearSpoofIfMatch, token)
    end

    -- Property Locks
    function API.clearPropLocks()
        for inst, entry in pairs(PropertyLocks) do
            pcall(function() entry.changed:Disconnect() end)
            pcall(function() entry.destroying:Disconnect() end)
            PropertyLocks[inst] = nil
        end
    end

    function API.setPropLock(instance, value)
        if PropertyLocks[instance] then
            pcall(function() PropertyLocks[instance].changed:Disconnect() end)
            pcall(function() PropertyLocks[instance].destroying:Disconnect() end)
            PropertyLocks[instance] = nil
        end
        if value == nil or not instance then return end
        local changedConn = instance.Changed:Connect(function(newVal)
            if newVal ~= value then instance.Value = value end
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

    -- Zero-Edge Ability Energy Watcher
    local ABILITY_ZERO_THRESHOLD = 0.01
    local ABILITY_REFILL_COOLDOWN_SEC = 0.14
    local ABILITY_VERIFY_INTERVAL_SEC = 0.18
    local ABILITY_MAX_VERIFY_PASSES = 8
    local abilityWatchInst = nil
    local abilityChangedConn = nil
    local abilityDestroyConn = nil
    local abilityVerifyThread = nil
    local lastSelfWriteClock = 0
    local lastAbilityRefillClock = 0

    local function cancelAbilityVerify()
        if abilityVerifyThread then
            pcall(task.cancel, abilityVerifyThread)
            abilityVerifyThread = nil
        end
    end

    function API.cleanupAbility()
        cancelAbilityVerify()
        if abilityChangedConn then pcall(function() abilityChangedConn:Disconnect() end); abilityChangedConn = nil end
        if abilityDestroyConn then pcall(function() abilityDestroyConn:Disconnect() end); abilityDestroyConn = nil end
        abilityWatchInst = nil
        lastSelfWriteClock = 0
    end

    local function getTargetAbilityMax(inst)
        local maxObj = (State.CharacterData and State.CharacterData:FindFirstChild("MaxAbilityEnergy"))
            or (State.PlayerData and State.PlayerData:FindFirstChild("MaxAbilityEnergy"))
        local maxNum = maxObj and tonumber(maxObj.Value)
        if maxNum and maxNum > 1 then return maxNum end
        local attrMax = inst and inst:GetAttribute("Max")
        if type(attrMax) == "number" and attrMax > 1 then return attrMax end
        return 100
    end

    local scheduleAbilityVerify

    local function refillAbilityOnce(inst)
        if not State.isRunning or not Config.InfiniteAbility then return false end
        if not inst or not inst.Parent or inst ~= abilityWatchInst then return false end
        local cur = tonumber(inst.Value)
        if cur and cur > ABILITY_ZERO_THRESHOLD then return true end
        local now = os.clock()
        lastSelfWriteClock = now
        lastAbilityRefillClock = now
        pcall(function() inst.Value = getTargetAbilityMax(inst) end)
        return (tonumber(inst.Value) or 0) > ABILITY_ZERO_THRESHOLD
    end

    scheduleAbilityVerify = function(inst, delaySec, attempt)
        cancelAbilityVerify()
        if not State.isRunning or not Config.InfiniteAbility then return end
        if not inst or not inst.Parent or inst ~= abilityWatchInst then return end
        local pass = tonumber(attempt) or 1
        abilityVerifyThread = task.delay(delaySec or ABILITY_VERIFY_INTERVAL_SEC, function()
            abilityVerifyThread = nil
            if not State.isRunning or not Config.InfiniteAbility or inst ~= abilityWatchInst or not inst.Parent then return end
            local cur = tonumber(inst.Value)
            if cur and cur > 1 then return end
            refillAbilityOnce(inst)
            local afterVal = tonumber(inst.Value)
            if not afterVal or afterVal <= 1 then
                local nextWait = (pass >= ABILITY_MAX_VERIFY_PASSES) and 0.45 or math.min(0.35, ABILITY_VERIFY_INTERVAL_SEC + (pass - 1) * 0.04)
                scheduleAbilityVerify(inst, nextWait, pass + 1)
            end
        end)
    end

    local function syncAbilityInst(abilityObj)
        if not Config.InfiniteAbility or not abilityObj or not abilityObj.Parent then
            API.cleanupAbility()
            return
        end
        if abilityWatchInst == abilityObj and abilityChangedConn then
            local cur = tonumber(abilityObj.Value)
            if cur and cur <= ABILITY_ZERO_THRESHOLD then
                if (os.clock() - lastAbilityRefillClock) >= ABILITY_REFILL_COOLDOWN_SEC then
                    refillAbilityOnce(abilityObj)
                end
                scheduleAbilityVerify(abilityObj, ABILITY_VERIFY_INTERVAL_SEC, 1)
            end
            return
        end

        API.cleanupAbility()
        abilityWatchInst = abilityObj
        local initVal = tonumber(abilityObj.Value)
        if initVal and initVal <= ABILITY_ZERO_THRESHOLD then
            refillAbilityOnce(abilityObj)
            scheduleAbilityVerify(abilityObj, ABILITY_VERIFY_INTERVAL_SEC, 1)
        end

        abilityChangedConn = abilityObj.Changed:Connect(function(rawVal)
            if not State.isRunning or not Config.InfiniteAbility or abilityWatchInst ~= abilityObj then return end
            local newNum = tonumber(rawVal)
            if not newNum then return end
            local now = os.clock()
            if newNum > 1 then
                if (now - lastSelfWriteClock) >= 0.06 then cancelAbilityVerify() end
                return
            end
            if newNum <= ABILITY_ZERO_THRESHOLD then
                if (now - lastAbilityRefillClock) >= ABILITY_REFILL_COOLDOWN_SEC then
                    lastAbilityRefillClock = now
                    task.defer(refillAbilityOnce, abilityObj)
                    scheduleAbilityVerify(abilityObj, ABILITY_VERIFY_INTERVAL_SEC, 1)
                elseif not abilityVerifyThread then
                    local waitSec = math.max(0.05, ABILITY_REFILL_COOLDOWN_SEC - (now - lastAbilityRefillClock) + 0.02)
                    scheduleAbilityVerify(abilityObj, waitSec, 1)
                end
            end
        end)

        abilityDestroyConn = abilityObj.Destroying:Connect(function()
            if abilityWatchInst == abilityObj then API.cleanupAbility() end
        end)
    end

    function API.syncCurrentAbilityWatcher()
        if not Config.InfiniteAbility then
            API.cleanupAbility()
            return
        end
        local abilityObj = (State.CharacterData and State.CharacterData:FindFirstChild("AbilityEnergy"))
            or (State.PlayerData and State.PlayerData:FindFirstChild("AbilityEnergy"))
            or (State.Occupied and State.Occupied:FindFirstChild("AbilityEnergy"))
        syncAbilityInst(abilityObj)
    end

    -- Camera Override
    local settingFOV = false
    local settingZoom = false

    local function bindCameraSignals(cam)
        if Connections.FOVLock then
            Connections.FOVLock:Disconnect()
            Connections.FOVLock = nil
        end
        if not cam then return end
        trackConn("FOVLock", cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
            if not State.isRunning or settingFOV or not Config.EnableFOV then return end
            if cam.FieldOfView ~= Config.FieldOfView then
                settingFOV = true
                cam.FieldOfView = Config.FieldOfView
                settingFOV = false
            end
        end))
    end

    function API.setFovDirect(v)
        local cam = Workspace.CurrentCamera
        if cam then
            State.currentCamera = cam
            settingFOV = true
            cam.FieldOfView = v
            settingFOV = false
        end
    end

    function API.setZoomDirect(v)
        if LocalPlayer then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = v
            settingZoom = false
        end
    end

    function API.applyCameraSettings()
        pcall(function()
            State.currentCamera = Workspace.CurrentCamera
            if State.currentCamera then
                bindCameraSignals(State.currentCamera)
                if Config.EnableFOV and State.currentCamera.FieldOfView ~= Config.FieldOfView then
                    settingFOV = true
                    State.currentCamera.FieldOfView = Config.FieldOfView
                    settingFOV = false
                elseif not Config.EnableFOV and State.currentCamera.FieldOfView ~= 70 then
                    settingFOV = true
                    State.currentCamera.FieldOfView = 70
                    settingFOV = false
                end
            end
            if LocalPlayer and LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
                settingZoom = true
                LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
                settingZoom = false
            end
        end)
    end

    function API.resetCameraOnUnload()
        pcall(function()
            local cam = Workspace.CurrentCamera
            if cam then
                settingFOV = true
                cam.FieldOfView = 70
                settingFOV = false
            end
        end)
    end

    trackConn("CameraChanged", Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        State.currentCamera = Workspace.CurrentCamera
        API.applyCameraSettings()
    end))

    trackConn("ZoomLock", LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(function()
        if not State.isRunning or settingZoom then return end
        if LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
            settingZoom = false
        end
    end))

    API.applyCameraSettings()
end)()

-- =============================================================================
-- 5. CASCADE TABS, DASHBOARD CARDS & LIVE TELEMETRY
-- =============================================================================
(function()
    local OverviewCategory = Cascade.Components.Section(Window, { Title = "Overview", Disclosure = false })
    Tabs.Dashboard = OverviewCategory:Tab({
        Title = "Dashboard",
        Icon = Icon("chartLineUptrendXyaxis", "chartBarFill"),
        Selected = true,
    })

    local UBGCategory = Cascade.Components.Section(Window, { Title = "Combat", Disclosure = false })
    Tabs.Combat  = UBGCategory:Tab({ Title = "Combat",  Icon = Icon("shieldFill", "boltFill") })
    Tabs.Timing  = UBGCategory:Tab({ Title = "Timing",  Icon = Icon("timer", "gaugeWithNeedle") })
    Tabs.Visuals = UBGCategory:Tab({ Title = "Visuals", Icon = Icon("eyeFill", "eye") })
    Tabs.Blatant = UBGCategory:Tab({ Title = "Blatant", Icon = Icon("flameFill", "sparkles") })

    local ConfigCategory = Cascade.Components.Section(Window, { Title = "System", Disclosure = false })
    Tabs.Settings = ConfigCategory:Tab({
        Title = "Settings",
        Icon = Icon("gearshapeFill", "sliderHorizontal3"),
    })

    local function setupSidebarTab(tabObj, tabTitle, badgeBg, iconAsset, iconTint)
        pcall(function()
            local st = tabObj and tabObj.Structures
            if not st then return end
            if st.Page then
                trackConn(nil, st.Page:GetPropertyChangedSignal("Parent"):Connect(function()
                    if st.Page.Parent ~= nil then
                        pcall(function()
                            Window.Title = tabTitle
                            Window.Subtitle = "Untitled Boxing Game • live session"
                        end)
                    end
                end))
            end
            if st.Body then
                trackConn(nil, st.Body.MouseButton1Click:Connect(function()
                    pcall(function()
                        Window.Title = tabTitle
                        Window.Subtitle = "Untitled Boxing Game • live session"
                    end)
                end))
            end
            if st.Leading and st.Symbol then
                st.Symbol.Visible = false
                local lay = st.Leading:FindFirstChildOfClass("UIListLayout")
                if lay then
                    lay.Padding = UDim.new(0, 8)
                    lay.VerticalAlignment = Enum.VerticalAlignment.Center
                end
                if st.Title then st.Title.Size = UDim2.new(1, -28, 0, 20) end

                local badge = Instance.new("Frame")
                badge.Name = "IconBadge"
                badge.LayoutOrder = 1
                badge.Size = UDim2.fromOffset(20, 20)
                badge.BackgroundColor3 = badgeBg
                badge.BorderSizePixel = 0
                badge.Parent = st.Leading

                local bc = Instance.new("UICorner")
                bc.CornerRadius = UDim.new(0, 5)
                bc.Parent = badge

                local glyph = Instance.new("ImageLabel")
                glyph.AnchorPoint = Vector2.new(0.5, 0.5)
                glyph.Position = UDim2.fromScale(0.5, 0.5)
                glyph.Size = UDim2.fromOffset(12, 12)
                glyph.BackgroundTransparency = 1
                glyph.Image = iconAsset or ""
                glyph.ImageColor3 = iconTint or Color3.fromRGB(255, 255, 255)
                glyph.Parent = badge
            end
        end)
    end

    setupSidebarTab(Tabs.Dashboard, "Dashboard", Color3.fromHex("#2C9670"), Icon("chartLineUptrendXyaxis", "chartBarFill"), Color3.fromRGB(255, 255, 255))
    setupSidebarTab(Tabs.Combat,    "Combat",    Color3.fromHex("#D94B4B"), Icon("shieldFill", "boltFill"), Color3.fromRGB(255, 255, 255))
    setupSidebarTab(Tabs.Timing,    "Timing",    Color3.fromHex("#D49428"), Icon("timer", "gaugeWithNeedle"), Color3.fromRGB(255, 255, 255))
    setupSidebarTab(Tabs.Visuals,   "Visuals",   Color3.fromHex("#FFFFFF"), Icon("eyeFill", "eye"), Color3.fromRGB(10, 10, 14))
    setupSidebarTab(Tabs.Blatant,   "Blatant",   Color3.fromHex("#2B8E88"), Icon("flameFill", "sparkles"), Color3.fromRGB(255, 255, 255))
    setupSidebarTab(Tabs.Settings,  "Settings",  Color3.fromHex("#FFFFFF"), Icon("gearshapeFill", "sliderHorizontal3"), Color3.fromRGB(10, 10, 14))
end)()

(function()
    local LblDashDodges, LblDashDodgesSub
    local LblDashPing, LblDashPingSub
    local LblDashFeints, LblDashFeintsSub
    local LblDashDist, LblDashDistSub

    local function makeSectionBadgeHeader(parent, layoutOrder, badgeBg, iconAsset, iconTint, titleText, subText)
        local hdr = Instance.new("Frame")
        hdr.Name = "DashHeader_" .. titleText:gsub("%s+", "")
        hdr.LayoutOrder = layoutOrder
        hdr.Size = UDim2.new(1, 0, 0, 36)
        hdr.BackgroundTransparency = 1
        hdr.Parent = parent

        local badge = Instance.new("Frame")
        badge.Size = UDim2.fromOffset(28, 28)
        badge.Position = UDim2.fromOffset(2, 4)
        badge.BackgroundColor3 = badgeBg
        badge.BorderSizePixel = 0
        badge.Parent = hdr

        local bc = Instance.new("UICorner")
        bc.CornerRadius = UDim.new(0, 7)
        bc.Parent = badge

        local glyph = Instance.new("ImageLabel")
        glyph.AnchorPoint = Vector2.new(0.5, 0.5)
        glyph.Position = UDim2.fromScale(0.5, 0.5)
        glyph.Size = UDim2.fromOffset(16, 16)
        glyph.BackgroundTransparency = 1
        glyph.Image = iconAsset or ""
        glyph.ImageColor3 = iconTint or Color3.fromRGB(255, 255, 255)
        glyph.Parent = badge

        local title = Instance.new("TextLabel")
        title.Position = UDim2.fromOffset(38, 2)
        title.Size = UDim2.new(1, -40, 0, 17)
        title.BackgroundTransparency = 1
        title.Font = Enum.Font.GothamBold
        title.TextSize = 14
        title.TextColor3 = Color3.fromRGB(255, 255, 255)
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.Text = titleText
        title.Parent = hdr

        local sub = Instance.new("TextLabel")
        sub.Position = UDim2.fromOffset(38, 19)
        sub.Size = UDim2.new(1, -40, 0, 14)
        sub.BackgroundTransparency = 1
        sub.Font = Enum.Font.GothamMedium
        sub.TextSize = 11
        sub.TextColor3 = Color3.fromRGB(161, 161, 170)
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.Text = subText
        sub.Parent = hdr
    end

    local function makeMetricRow(parent, layoutOrder)
        local row = Instance.new("Frame")
        row.Name = "MetricRow" .. tostring(layoutOrder)
        row.LayoutOrder = layoutOrder
        row.Size = UDim2.new(1, 0, 0, 96)
        row.BackgroundTransparency = 1
        row.Parent = parent

        local lay = Instance.new("UIListLayout")
        lay.FillDirection = Enum.FillDirection.Horizontal
        lay.HorizontalFlex = Enum.UIFlexAlignment.Fill
        lay.Padding = UDim.new(0, 10)
        lay.SortOrder = Enum.SortOrder.LayoutOrder
        lay.Parent = row
        return row
    end

    local function makeDashboardCard(parentRow, layoutOrder, badgeBg, iconAsset, iconTint, labelStr, accentColor, hasSparkline)
        local card = Instance.new("Frame")
        card.Name = "MetricCard_" .. tostring(layoutOrder)
        card.LayoutOrder = layoutOrder
        card.Size = UDim2.new(0.5, -5, 1, 0)
        card.BackgroundColor3 = Color3.fromRGB(19, 19, 24)
        card.BackgroundTransparency = 0.18
        card.BorderSizePixel = 0
        card.ClipsDescendants = true
        card.Parent = parentRow

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 10)
        corner.Parent = card

        local stroke = Instance.new("UIStroke")
        stroke.Thickness = 1
        stroke.Color = Color3.fromRGB(255, 255, 255)
        stroke.Transparency = 0.89
        stroke.Parent = card

        local tint = Instance.new("Frame")
        tint.Size = UDim2.fromScale(1, 1)
        tint.BackgroundColor3 = accentColor
        tint.BackgroundTransparency = 0
        tint.BorderSizePixel = 0
        tint.ZIndex = 0
        tint.Parent = card

        local tintGrad = Instance.new("UIGradient")
        tintGrad.Rotation = 38
        tintGrad.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.90),
            NumberSequenceKeypoint.new(0.55, 0.96),
            NumberSequenceKeypoint.new(1, 1.0),
        })
        tintGrad.Parent = tint

        local pad = Instance.new("UIPadding")
        pad.PaddingTop = UDim.new(0, 10)
        pad.PaddingBottom = UDim.new(0, 10)
        pad.PaddingLeft = UDim.new(0, 12)
        pad.PaddingRight = UDim.new(0, 12)
        pad.Parent = card

        local badge = Instance.new("Frame")
        badge.Size = UDim2.fromOffset(22, 22)
        badge.BackgroundColor3 = badgeBg
        badge.BorderSizePixel = 0
        badge.Parent = card

        local bc = Instance.new("UICorner")
        bc.CornerRadius = UDim.new(0, 6)
        bc.Parent = badge

        local glyph = Instance.new("ImageLabel")
        glyph.AnchorPoint = Vector2.new(0.5, 0.5)
        glyph.Position = UDim2.fromScale(0.5, 0.5)
        glyph.Size = UDim2.fromOffset(13, 13)
        glyph.BackgroundTransparency = 1
        glyph.Image = iconAsset or ""
        glyph.ImageColor3 = iconTint or Color3.fromRGB(255, 255, 255)
        glyph.Parent = badge

        local title = Instance.new("TextLabel")
        title.Position = UDim2.fromOffset(29, 3)
        title.Size = UDim2.new(1, -30, 0, 16)
        title.BackgroundTransparency = 1
        title.Font = Enum.Font.GothamMedium
        title.TextSize = 12
        title.TextColor3 = Color3.fromRGB(161, 161, 170)
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.TextTruncate = Enum.TextTruncate.AtEnd
        title.Text = labelStr
        title.Parent = card

        local valueLbl = Instance.new("TextLabel")
        valueLbl.Position = UDim2.fromOffset(0, 29)
        valueLbl.Size = UDim2.new(1, 0, 0, 26)
        valueLbl.BackgroundTransparency = 1
        valueLbl.Font = Enum.Font.GothamBold
        valueLbl.TextSize = 22
        valueLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
        valueLbl.TextXAlignment = Enum.TextXAlignment.Left
        valueLbl.TextTruncate = Enum.TextTruncate.AtEnd
        valueLbl.Text = "0"
        valueLbl.Parent = card

        local subLbl = Instance.new("TextLabel")
        subLbl.AnchorPoint = Vector2.new(0, 1)
        subLbl.Position = UDim2.fromScale(0, 1)
        subLbl.Size = UDim2.new(hasSparkline and 0.52 or 1, 0, 0, 14)
        subLbl.BackgroundTransparency = 1
        subLbl.Font = Enum.Font.GothamMedium
        subLbl.TextSize = 11
        subLbl.TextColor3 = hasSparkline and accentColor or Color3.fromRGB(161, 161, 170)
        subLbl.TextXAlignment = Enum.TextXAlignment.Left
        subLbl.TextTruncate = Enum.TextTruncate.AtEnd
        subLbl.Text = ""
        subLbl.Parent = card

        if hasSparkline then
            local spark = Instance.new("Frame")
            spark.AnchorPoint = Vector2.new(1, 1)
            spark.Position = UDim2.fromScale(1, 1)
            spark.Size = UDim2.fromOffset(82, 18)
            spark.BackgroundTransparency = 1
            spark.Parent = card

            local fill = Instance.new("Frame")
            fill.Position = UDim2.fromOffset(0, 2)
            fill.Size = UDim2.new(1, -3, 1, -2)
            fill.BackgroundColor3 = accentColor
            fill.BackgroundTransparency = 0
            fill.BorderSizePixel = 0
            fill.Parent = spark

            local fg = Instance.new("UIGradient")
            fg.Rotation = 90
            fg.Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.84),
                NumberSequenceKeypoint.new(1, 1.0),
            })
            fg.Parent = fill

            local line = Instance.new("Frame")
            line.Position = UDim2.fromOffset(0, 2)
            line.Size = UDim2.new(1, -3, 0, 2)
            line.BackgroundColor3 = accentColor
            line.BackgroundTransparency = 0.08
            line.BorderSizePixel = 0
            line.Parent = spark

            local dot = Instance.new("Frame")
            dot.AnchorPoint = Vector2.new(1, 0.5)
            dot.Position = UDim2.new(1, 0, 0, 3)
            dot.Size = UDim2.fromOffset(6, 6)
            dot.BackgroundColor3 = accentColor
            dot.BorderSizePixel = 0
            dot.Parent = spark

            local dc = Instance.new("UICorner")
            dc.CornerRadius = UDim.new(1, 0)
            dc.Parent = dot
        end

        return valueLbl, subLbl
    end

    pcall(function()
        local dashRoot = Tabs.Dashboard.__container
        makeSectionBadgeHeader(dashRoot, 1, Color3.fromHex("#2C9670"), Icon("chartLineUptrendXyaxis", "chartBarFill"), Color3.fromRGB(255, 255, 255), "This session", "Since the script started")

        local row1 = makeMetricRow(dashRoot, 2)
        LblDashDodges, LblDashDodgesSub = makeDashboardCard(row1, 1, Color3.fromHex("#2C9670"), Icon("shieldFill", "boltFill"), Color3.fromRGB(255, 255, 255), "Attacks dodged", Color3.fromHex("#34D399"), true)
        LblDashPing, LblDashPingSub     = makeDashboardCard(row1, 2, Color3.fromHex("#D49428"), Icon("timer", "gaugeWithNeedle"), Color3.fromRGB(255, 255, 255), "Ping & M2 eff", Color3.fromHex("#F59E0B"), false)

        local row2 = makeMetricRow(dashRoot, 3)
        LblDashFeints, LblDashFeintsSub = makeDashboardCard(row2, 1, Color3.fromHex("#FFFFFF"), Icon("boltFill", "flameFill"), Color3.fromRGB(10, 10, 14), "Feints countered", Color3.fromHex("#FFFFFF"), true)
        LblDashDist, LblDashDistSub     = makeDashboardCard(row2, 2, Color3.fromHex("#3B82F6"), Icon("eyeFill", "eye"), Color3.fromRGB(255, 255, 255), "Opponent • M2s", Color3.fromHex("#60A5FA"), false)

        if LblDashDodgesSub then LblDashDodgesSub.Text = "+0 this session" end
        if LblDashPingSub then LblDashPingSub.Text = string.format("M2 %.2fs", Config.M2Delay) end
        if LblDashFeintsSub then LblDashFeintsSub.Text = "M1 counter punishes" end
        if LblDashDist then LblDashDist.Text = "--" end
        if LblDashDistSub then LblDashDistSub.Text = "0 M2s • Out of Range" end
    end)

    local SessionSection = Tabs.Dashboard:PageSection({
        Title = "Session",
        Subtitle = "Live numbers & match telemetry.",
    })
    pcall(function()
        if SessionSection and SessionSection.__container then
            SessionSection.__container.LayoutOrder = 4
        end
    end)
    local TelemetryForm = SessionSection:Form()

    local function makeTelemetryRow(title)
        local row = TelemetryForm:Row()
        row:Left():TitleStack({ Title = title })
        return row:Right():Label({ Text = "N/A" })
    end

    local LblOpponent = makeTelemetryRow("State")
    pcall(function() LblOpponent.RichText = true end)
    local LblDistance = makeTelemetryRow("Distance & Gate")
    local LblStyles   = makeTelemetryRow("Styles (You / Opp)")
    local LblNetwork  = makeTelemetryRow("Ping & M2 Target")
    local LblState    = makeTelemetryRow("Stamina & Reverse")

    local TelPrev = {}

    local function formatSessionClock(sec)
        local total = math.max(0, math.floor(sec))
        local h = math.floor(total / 3600)
        local m = math.floor((total % 3600) / 60)
        local s = total % 60
        return string.format("%02d:%02d:%02d", h, m, s)
    end

    local function escapeRichText(str)
        return tostring(str):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    end

    local function setLbl(key, lbl, text)
        if lbl and text ~= TelPrev[key] then
            pcall(function() lbl.Text = text end)
            TelPrev[key] = text
        end
    end

    function API.updateTelemetryUI()
        API.refreshPing()

        if not State.myHrp or not State.myHrp.Parent then
            State.myChar = LocalPlayer.Character
            State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
            State.myHum = State.myChar and State.myChar:FindFirstChildOfClass("Humanoid")
        end

        local currentDist = nil
        local oppStyleName = "N/A"
        if State.opp then
            if not State.oppHrp or not State.oppHrp.Parent then
                State.oppHrp = State.opp:FindFirstChild("HumanoidRootPart")
            end
            if State.oppHrp and State.myHrp then
                currentDist = API.getHorizontalDistance(State.myHrp.Position, State.oppHrp.Position)
            end
            API.updateRangeCircle(currentDist)
            oppStyleName = API.syncOppStyle()
        elseif rangeCircle.Visible and not API.isTelegraphActive() then
            rangeCircle.Visible = false
        end

        if not State.isMenuOpen then return end

        setLbl("clk", State.headerClockLbl, formatSessionClock(os.clock() - State.sessionStart))

        local roundedPing = math.floor(State.pingMs / 5 + 0.5) * 5
        local pingOffsetMs = math.floor(API.getAdaptiveOffsetSec() * 1000 + 0.5)
        local pingText = Config.PingAdaptive
            and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
            or string.format("%dms (Static)", roundedPing)
        local m2Eff = API.getEffectiveDelay(Config.M2Delay, true)

        setLbl("dd", LblDashDodges, tostring(State.dodges))
        setLbl("dds", LblDashDodgesSub, string.format("+%d this session", State.dodges))
        setLbl("dp", LblDashPing, string.format("%dms", roundedPing))
        setLbl("dps", LblDashPingSub, string.format("M2 %.2fs • %s", m2Eff, Config.PingAdaptive and "Adaptive" or "Static"))
        setLbl("df", LblDashFeints, tostring(State.feints))

        local reverseStatus = State.reverseInputs and "ACTIVE" or "Clear"
        local staminaPct = API.getStaminaPercent()
        local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
        local guardText = (State.blockObj and State.blockObj.Parent)
            and string.format(" | Guard %.0f", tonumber(State.blockObj.Value) or 0)
            or ""
        local myStyleName = (State.PlayerData and State.PlayerData:FindFirstChild("Style") and State.PlayerData.Style.Value) or "N/A"

        if not State.opp then
            setLbl("dr", LblDashDist, "--")
            setLbl("drs", LblDashDistSub, string.format("%d M2s • Out of Range", State.heavies))
            local idleLabel = Remotes.ready
                and '<font color="#34D399">●</font> Idle — Waiting'
                or '<font color="#F59E0B">●</font> Connecting arena...'
            setLbl("opp", LblOpponent, idleLabel)
            setLbl("dist", LblDistance, "Out of Range")
            setLbl("sty", LblStyles, myStyleName .. " / N/A")
            setLbl("net", LblNetwork, string.format("%s | M2 %.2fs", pingText, m2Eff))
            setLbl("st", LblState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
            return
        end

        local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
        local gateFlag = (currentDist and currentDist <= Config.AutoDodgeDistance) and "IN" or "OUT"
        local distMain = roundedDist and string.format("%.1f st", roundedDist) or "--"
        local distSub  = string.format("%d M2s • Gate %s", State.heavies, gateFlag)
        local distText = roundedDist and string.format("%.1f studs (%s)", roundedDist, gateFlag) or "Out of Range"

        local mods = Remotes.StylesModule or {}
        local myShort = (mods[myStyleName] and mods[myStyleName].ShortName) or myStyleName
        local oppShort = (mods[oppStyleName] and mods[oppStyleName].ShortName) or oppStyleName

        setLbl("dr", LblDashDist, distMain)
        setLbl("drs", LblDashDistSub, distSub)
        setLbl("opp", LblOpponent, '<font color="#EF4444">●</font> Fighting — ' .. escapeRichText(State.oppName))
        setLbl("dist", LblDistance, distText)
        setLbl("sty", LblStyles, string.format("%s (%s) / %s (%s)", myStyleName, myShort, oppStyleName, oppShort))
        setLbl("net", LblNetwork, string.format("%s | M2 %.2fs", pingText, m2Eff))
        setLbl("st", LblState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
    end

    task.spawn(function()
        while State.isRunning and ENV.LOADED_RZOUBG do
            pcall(API.updateTelemetryUI)
            task.wait(0.75)
        end
    end)
end)()

-- Feature Tabs: Combat, Timing, Visuals, Blatant, Settings
(function()
    local ControlSyncList = {}

    local function addToggle(form, title, subtitle, configKey, onChanged)
        local row = form:Row()
        row:Left():TitleStack({ Title = title, Subtitle = subtitle })
        local ctrl = row:Right():Toggle({
            Value = Config[configKey],
            ValueChanged = function(_, v)
                local b = v and true or false
                Config[configKey] = b
                if onChanged then onChanged(b) end
                if Config.AutoSave then API.scheduleSave() end
            end,
        })
        ControlSyncList[configKey] = {
            Set = function(val) pcall(function() ctrl.Value = val and true or false end) end,
        }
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
                Config[configKey] = clamped
                pcall(function() stack.Title = string.format("%s (" .. fmt .. ")", baseTitle, clamped) end)
                if onChanged then onChanged(clamped) end
                if Config.AutoSave then API.scheduleSave() end
            end,
        })
        ControlSyncList[configKey] = {
            Set = function(val)
                local clamped = math.clamp(tonumber(val) or minVal, minVal, maxVal)
                pcall(function()
                    ctrl.Value = clamped
                    stack.Title = string.format("%s (" .. fmt .. ")", baseTitle, clamped)
                end)
            end,
        }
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

    -- TAB 1: COMBAT
    local CombatForm = Tabs.Combat:PageSection({
        Title = "Combat Assistance",
        Subtitle = "Core evasion, counter-punch, and combo-synced M1 chain.",
    }):Form()

    addToggle(CombatForm, "Auto Dodge", "Pre-impact non-queue dodge against incoming light, heavy & ult.", "AutoDodge")
    addToggle(CombatForm, "Directional Dodge", "Slips opposite to the opponent's attacking fist.", "DirectionalDodge")
    addToggle(CombatForm, "Anti-Feint", "Cancels pending dodge and counters enemy feints with M1.", "AntiFeint")
    addToggle(CombatForm, "Auto Counter M2", "Throws a fast M1 counter on non-ultimate heavy startup.", "AutoCounter")
    addToggle(CombatForm, "Spam M1 Chain", "Hold Light (Mobile) or M1 (PC/Controller) for synced M1 combo chain.", "PerfectPunch", function(v)
        if not v and API.stopPerfectPunch then API.stopPerfectPunch() end
    end)
    addToggle(CombatForm, "White Ash & Ult Safe", "No dash/punch vs Enemy White Ash Ult; no dash/block during your Ult.", "UltSafeLogic")
    addToggle(CombatForm, "Smart Stamina Guard", "Skips Auto Dodge when stamina drops below threshold.", "SmartStaminaGuard")
    addSlider(CombatForm, "Min Dodge Stamina", "Minimum stamina % required for Auto Dodge.", 0, 50, 1, "%.0f%%", "MinStaminaToDodge")

    local RangeForm = Tabs.Combat:PageSection({
        Title = "Activation Ranges",
        Subtitle = "Match trigger distances to the 3D floor range ring.",
    }):Form()

    addToggle(RangeForm, "Enforce Distance Gate", "Only trigger combat modules inside configured stud ranges.", "EnforceDistance")
    addSlider(RangeForm, "Auto Dodge Range", "Max distance to trigger Auto Dodge & ring radius.", 1.0, 15.0, 0.1, "%.1f", "AutoDodgeDistance", function(v)
        API.syncRangeGeo(v)
        API.updateRangeCircle()
    end)
    addSlider(RangeForm, "Anti-Feint Range", "Max distance to counter feints with M1.", 1.0, 15.0, 0.1, "%.1f", "AntiFeintDistance")
    addSlider(RangeForm, "Auto Counter Range", "Max distance to throw heavy counter punches.", 1.0, 15.0, 0.1, "%.1f", "AutoCounterDistance")

    -- TAB 2: TIMING
    local SmartTimingForm = Tabs.Timing:PageSection({
        Title = "Adaptive Timing",
        Subtitle = "Dynamic compensation for server ping and opponent style speed.",
    }):Form()

    addToggle(SmartTimingForm, "Ping-Adaptive Timing", "Subtracts excess server latency from dodge reaction waits.", "PingAdaptive")
    addToggle(SmartTimingForm, "Smart M2 Style Timing", "Auto-scales heavy delay for fast vs slow opponent styles.", "SmartM2StyleOffset")
    addToggle(SmartTimingForm, "Detect Held Heavy (Slugger)", "Waits for charged/held M2 release instead of dodging early.", "DetectHeldHeavy")

    local DelaysForm = Tabs.Timing:PageSection({
        Title = "Delay Calibration",
        Subtitle = "Fine-tune reaction windows and Perfect Punch cadence.",
    }):Form()

    addSlider(DelaysForm, "M1 Dodge Delay", "Light attack dodge compensation (seconds).", 0.05, 0.60, 0.01, "%.2fs", "M1Delay")
    addSlider(DelaysForm, "M2 Dodge Delay", "Base heavy attack windup delay (seconds).", 0.10, 1.00, 0.01, "%.2fs", "M2Delay")
    addSlider(DelaysForm, "Held Heavy Release", "Delay after charged M2 (Slugger) release (seconds).", 0.04, 0.40, 0.01, "%.2fs", "HeavyReleaseDelay")
    addSlider(DelaysForm, "Ultimate Dodge Delay", "Ultimate startup dodge delay (seconds).", 0.05, 0.60, 0.01, "%.2fs", "UltDelay")
    addSlider(DelaysForm, "Spam M1 Delay", "Extra buffer delay between M1 chain swings (0.0 - 1.0 ms).", 0.0, 1.0, 0.1, "%.1fms", "PerfectPunchDelayMs")

    local PresetsForm = Tabs.Timing:PageSection({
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
        API.syncRangeGeo(dodgeDist)

        ControlSyncList.M1Delay.Set(m1)
        ControlSyncList.M2Delay.Set(m2)
        ControlSyncList.HeavyReleaseDelay.Set(heavyRel)
        ControlSyncList.UltDelay.Set(ult)
        ControlSyncList.AutoDodgeDistance.Set(dodgeDist)
        ControlSyncList.AntiFeintDistance.Set(feintDist)
        ControlSyncList.AutoCounterDistance.Set(counterDist)
        ControlSyncList.EnforceDistance.Set(true)

        API.updateRangeCircle()
        if API.updateTelemetryUI then API.updateTelemetryUI() end
        if Config.AutoSave then API.scheduleSave() end
        API.notify("Preset Applied", label .. " active.")
    end

    addButton(PresetsForm, "Safe / Legit", "M1 0.26s | M2 0.44s | Hold 0.14s | Ult 0.34s", "Apply", function()
        applyCombatPreset("Safe / Legit", 0.26, 0.44, 0.14, 0.34, 7.5, 7.0, 6.0)
    end)
    addButton(PresetsForm, "Balanced (Default)", "M1 0.23s | M2 0.40s | Hold 0.12s | Ult 0.30s", "Apply", function()
        applyCombatPreset("Balanced", 0.23, 0.40, 0.12, 0.30, 8.5, 8.0, 6.5)
    end)
    addButton(PresetsForm, "Aggressive / Fast", "M1 0.19s | M2 0.35s | Hold 0.10s | Ult 0.26s", "Apply", function()
        applyCombatPreset("Aggressive", 0.19, 0.35, 0.10, 0.26, 9.5, 9.0, 7.5)
    end)

    -- TAB 3: VISUALS
    local RingForm = Tabs.Visuals:PageSection({
        Title = "3D Range Visualizer",
        Subtitle = "Floor distance indicator and color-coded attack telegraphs.",
    }):Form()

    addToggle(RingForm, "Show Floor Range Circle", "Red = Outside Auto Dodge range, Green = Inside range.", "ShowRangeCircle", function(v)
        if not v then rangeCircle.Visible = false else API.updateRangeCircle() end
    end)
    addToggle(RingForm, "Attack Telegraph Flash", "Yellow M1 | Orange M2 | Pale Hold | Purple Ult | Blue Feint.", "AttackTelegraph")

    local CameraForm = Tabs.Visuals:PageSection({
        Title = "POV & Camera Controls",
        Subtitle = "Event-driven FOV & zoom lock without frame jitter.",
    }):Form()

    addToggle(CameraForm, "Lock Field of View", "Prevents game dashes/ults from resetting your camera FOV.", "EnableFOV", function()
        API.applyCameraSettings()
    end)
    addSlider(CameraForm, "Field of View", "Camera viewing angle (30 - 120).", 30, 120, 1, "%.0f", "FieldOfView", function(v)
        if Config.EnableFOV then API.setFovDirect(v) end
    end)
    addSlider(CameraForm, "Camera Zoom Distance", "Max camera zoom distance (10 - 120 studs).", 10, 120, 1, "%.0f", "CameraDistance", function(v)
        API.setZoomDirect(v)
    end)

    -- TAB 4: BLATANT
    local BlatantForm = Tabs.Blatant:PageSection({
        Title = "Combat Overrides",
        Subtitle = "Direct local state locks and style automation.",
    }):Form()

    addToggle(BlatantForm, "No Reverse Inputs", "Locks ReverseInputs to false to negate Trickster flips.", "NoReverseInputs", function(v)
        if State.Occupied and State.Occupied:FindFirstChild("ReverseInputs") then
            API.setPropLock(State.Occupied.ReverseInputs, v and false or nil)
        end
    end)
    addToggle(BlatantForm, "Ghost Ability Counter", "Fires Ghost special push automatically during enemy attacks.", "GhostAbilityCounter", function(v)
        if v and State.myStyleLower ~= "ghost" then
            API.notify("Ghost Ability", "Equip Ghost style for this feature.")
        end
    end)
    addToggle(BlatantForm, "Infinite Ability Energy", "Refills AbilityEnergy to 100% cleanly once when it hits 0.", "InfiniteAbility", function()
        API.syncCurrentAbilityWatcher()
    end)

    -- TAB 5: SETTINGS
    local ConfigForm = Tabs.Settings:PageSection({
        Title = "Configuration & Preferences",
        Subtitle = "Persistent JSON config saved to RZOHub/ubg_config.json.",
    }):Form()

    addToggle(ConfigForm, "Auto-Save Settings", "Automatically saves toggles and sliders when changed.", "AutoSave")
    addToggle(ConfigForm, "Enable Notifications", "Show toast alerts for preset and config actions.", "EnableNotifications")
    addButton(ConfigForm, "Save Settings Now", "Writes current settings to disk immediately.", "Save", function()
        API.saveConfig()
        API.notify("Config Saved", "All settings saved to disk.")
    end)
    addButton(ConfigForm, "Load Saved Settings", "Restores configuration from RZOHub/ubg_config.json.", "Load", function()
        if API.loadConfig() then
            API.syncRangeGeo(Config.AutoDodgeDistance)
            for key, handle in pairs(ControlSyncList) do
                if Config[key] ~= nil and handle and handle.Set then handle.Set(Config[key]) end
            end
            if State.Occupied and State.Occupied:FindFirstChild("ReverseInputs") then
                API.setPropLock(State.Occupied.ReverseInputs, Config.NoReverseInputs and false or nil)
            end
            API.syncCurrentAbilityWatcher()
            pcall(function() Window.UIBlur = Config.UIBlur end)
            pcall(function() Window.Dropshadow = Config.Dropshadow end)
            API.setFloatingVisible(Config.ShowToggleIcon)
            API.applyCameraSettings()
            if not Config.ShowRangeCircle then rangeCircle.Visible = false else API.updateRangeCircle() end
            if API.updateTelemetryUI then API.updateTelemetryUI() end
            API.notify("Config Loaded", "Loaded saved preferences.")
        else
            API.notify("No Config", "No saved configuration file found.")
        end
    end)

    local LifecycleForm = Tabs.Settings:PageSection({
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
        API.setFloatingVisible(v)
    end)

    local HotkeyRow = LifecycleForm:Row()
    HotkeyRow:Left():TitleStack({ Title = "Menu Toggle Key", Subtitle = "Press to show or hide the UI (default K)." })
    local menuKeyCtrl = HotkeyRow:Right():KeybindField({
        Value = State.toggleKey,
        ValueChanged = function(_, newKey)
            if typeof(newKey) == "EnumItem" then
                State.toggleKey = newKey
                Config.MenuKey = newKey.Name
                if Config.AutoSave then API.scheduleSave() end
            end
        end,
        BindPressed = function(_, _, inputComplete, gp)
            if not inputComplete then return end
            local typing = false
            pcall(function() typing = UserInputService:GetFocusedTextBox() ~= nil end)
            if gp and typing then return end
            pcall(function() Window.Minimized = not Window.Minimized end)
            API.syncMenuOpen()
        end,
    })
    ControlSyncList.MenuKey = {
        Set = function(val)
            local keyEnum = (typeof(val) == "EnumItem" and val) or Enum.KeyCode[tostring(val)] or Enum.KeyCode.K
            State.toggleKey = keyEnum
            pcall(function() menuKeyCtrl.Value = keyEnum end)
        end,
    }

    addButton(LifecycleForm, "Unload Script", "Disconnects all hooks, restores camera/cursor, and destroys UI.", "Unload", function()
        if ENV.UNLOAD_RZOUBG then ENV.UNLOAD_RZOUBG() end
    end)
end)()

-- =============================================================================
-- 6. UBG COMBO-SYNCED M1 CHAIN & MULTI-DEVICE HOLD DETECTOR
-- =============================================================================
(function()
    local HOLD_TO_SPAM_DELAY_SEC        = 0.13
    local MOBILE_TOUCH_LATCH_WINDOW_SEC = 2.50
    local CHAIN_IDLE_FIRE_MIN_SEC       = 0.042
    local CHAIN_SWING_BUFFER_SEC        = 0.075
    local CHAIN_ANIM_READY_RATIO        = 0.72
    local ATTACK_IGNORED_ANIMS = {
        "idle", "walk", "run", "jump", "fall", "climb", "swim",
        "dash", "dodge", "block", "guard", "stun", "hit", "stance", "pose", "equip", "breath",
    }

    local activeTouches = {}
    local activeGamepadInputs = {}
    local heldHeavyTouchInput = nil
    local pendingArmTouchInput = nil
    local holdArmThread = nil
    local holdArmGen = 0
    local isHardwareMouseHold = false
    local lastChainAttemptClk = 0
    local hookedUiButtons = setmetatable({}, { __mode = "k" })

    local function cancelHoldArmThread()
        holdArmGen = holdArmGen + 1
        pendingArmTouchInput = nil
        if holdArmThread then
            pcall(task.cancel, holdArmThread)
            holdArmThread = nil
        end
    end

    local function clearSpamStepConns()
        clearConnPrefix("SpamStep_")
    end

    function API.stopPerfectPunch()
        State.holdingM1 = false
        State.heldTouchInput = nil
        State.heldHardwareInput = nil
        isHardwareMouseHold = false
        State.punchGen = State.punchGen + 1
        clearSpamStepConns()
        cancelHoldArmThread()
    end

    local function isHoldInputDead()
        if isHardwareMouseHold then
            local okDown, down = pcall(function()
                return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
            end)
            if okDown and not down then
                return true
            end
        end
        if State.heldTouchInput then
            local st = State.heldTouchInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                return true
            end
        end
        if State.heldHardwareInput then
            local st = State.heldHardwareInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                return true
            end
        end
        return false
    end

    local function isSwingNearComboReady()
        local myChar = State.myChar
        if not myChar then return false end
        local hum = State.myHum or myChar:FindFirstChildOfClass("Humanoid")
        local anim = hum and (hum:FindFirstChildOfClass("Animator") or hum)
        if not anim then return false end

        for _, track in ipairs(anim:GetPlayingAnimationTracks()) do
            if track.IsPlaying then
                local prio = track.Priority
                if prio ~= Enum.AnimationPriority.Core and prio ~= Enum.AnimationPriority.Idle and prio ~= Enum.AnimationPriority.Movement then
                    local lname = track.Name and track.Name:lower() or ""
                    local ignored = false
                    for _, tok in ipairs(ATTACK_IGNORED_ANIMS) do
                        if string.find(lname, tok, 1, true) then
                            ignored = true
                            break
                        end
                    end
                    if not ignored and track.Length > 0.08 then
                        if (track.TimePosition / track.Length) >= CHAIN_ANIM_READY_RATIO then
                            return true
                        end
                    end
                end
            end
        end
        return false
    end

    function API.canPerfectPunchNow()
        if isHoldInputDead() then
            API.stopPerfectPunch()
            return false
        end
        if not State.isRunning or not Config.PerfectPunch or not State.holdingM1 or State.isMenuOpen then
            return false
        end
        if not Remotes.TryPunch then return false end
        if API.isUltHoldSuppressed and API.isUltHoldSuppressed() then return false end
        if State.holdingM2 or (os.clock() - State.manualM2Clk) < 0.70 then return false end
        if API.isLocalStunned() or API.isLocalDashing() then return false end
        if State.ragdollObj and State.ragdollObj.Parent and State.ragdollObj.Value == true then return false end
        if State.blockingObj and State.blockingObj.Parent and State.blockingObj.Value == true then return false end
        if Config.SmartStaminaGuard then
            local pct = API.getStaminaPercent()
            if pct and pct < 8 then return false end
        end
        return true
    end

    function API.tryChainPunch(isRecoveryEdge)
        if not API.canPerfectPunchNow() then return end

        local now = os.clock()
        local userDelaySec = math.clamp(Config.PerfectPunchDelayMs, 0, 1.0) * 0.001
        if isRecoveryEdge then
            -- Instant trigger when Attacking flips false (zero frame stall on combo link)
            if userDelaySec > 0 and (now - State.spamClk) < userDelaySec then return end
            State.spamClk = now
            lastChainAttemptClk = now
            API.fireM1Punch()
            return
        end

        local attackingNow = State.attackingObj and State.attackingObj.Parent and State.attackingObj.Value == true
        local minInterval
        if not attackingNow then
            minInterval = math.max(CHAIN_IDLE_FIRE_MIN_SEC, userDelaySec)
        elseif isSwingNearComboReady() then
            minInterval = math.max(CHAIN_IDLE_FIRE_MIN_SEC, userDelaySec)
        else
            minInterval = math.max(CHAIN_SWING_BUFFER_SEC, userDelaySec + 0.05)
        end

        if (now - lastChainAttemptClk) < minInterval then
            return
        end
        State.spamClk = now
        lastChainAttemptClk = now
        API.fireM1Punch()
    end

    local function startChainLoop()
        State.punchGen = State.punchGen + 1
        local gen = State.punchGen
        clearSpamStepConns()

        local function stepPunch()
            if gen ~= State.punchGen or not State.isRunning or not State.holdingM1 or not Config.PerfectPunch then
                clearSpamStepConns()
                return
            end
            API.tryChainPunch(false)
        end

        trackConn("SpamStep_1", RunService.RenderStepped:Connect(stepPunch))
        trackConn("SpamStep_2", RunService.Heartbeat:Connect(stepPunch))
    end

    local function isTouchOrClick(input)
        local ut = input and input.UserInputType
        return ut == Enum.UserInputType.Touch or ut == Enum.UserInputType.MouseButton1
    end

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

    local function classifyGuiObject(guiObj, rootStop, scanDescendants)
        local role = classifyUiRoleByText(guiObj.Name:lower())
        if role then return role end
        if guiObj:IsA("TextButton") or guiObj:IsA("TextLabel") then
            role = classifyUiRoleByText(tostring(guiObj.Text or ""):lower())
            if role then return role end
        end
        if scanDescendants then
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

    -- Checks if an unnamed GuiButton lives inside UBG's combat button cluster (alongside Heavy/Block/Dash)
    local function isSiblingOfCombatButtons(btn, pg)
        local parent = btn and btn.Parent
        if not parent or parent == pg or parent:IsA("ScreenGui") then return false end
        local children = parent:GetChildren()
        if #children > 16 then return false end
        local combatSiblingHits = 0
        for _, sib in ipairs(children) do
            if sib ~= btn and sib:IsA("GuiObject") then
                local r = classifyGuiObject(sib, pg, true)
                if r == "heavy" or r == "ignored" then
                    combatSiblingHits = combatSiblingHits + 1
                end
            end
        end
        return combatSiblingHits >= 2
    end

    local function classifyTouchGuiAtPos(pos)
        local ok, pg = pcall(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end)
        if not ok or not pg then return false, false, false end
        local okObjs, objs = pcall(function() return pg:GetGuiObjectsAtPosition(pos.X, pos.Y) end)
        if not okObjs or type(objs) ~= "table" then return false, false, false end

        local foundLight = false
        for _, guiObj in ipairs(objs) do
            local isBtn = guiObj:IsA("GuiButton")
            local role = classifyGuiObject(guiObj, pg, isBtn)
            if role == "ignored" then
                return true, false, false
            elseif role == "heavy" then
                return true, false, true
            elseif role == "light" or (isBtn and isSiblingOfCombatButtons(guiObj, pg)) then
                foundLight = true
            end
        end
        return false, foundLight, false
    end

    local function activateSpamNow(touchInput, hwInput, mouseHold)
        if not State.isRunning or not Config.PerfectPunch or State.isMenuOpen then return end
        local now = os.clock()
        if State.holdingM2 or (now - State.manualM2Clk) < 0.70 then return end

        isHardwareMouseHold = mouseHold == true
        if touchInput then
            local st = touchInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then return end
            State.heldTouchInput = touchInput
            State.heldHardwareInput = nil
        elseif hwInput and not isHardwareMouseHold then
            local st = hwInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then return end
            State.heldTouchInput = nil
            State.heldHardwareInput = hwInput
        else
            State.heldTouchInput = nil
            State.heldHardwareInput = hwInput
        end

        if isHoldInputDead() then
            API.stopPerfectPunch()
            return
        end

        State.manualM1Clk = now
        if not State.holdingM1 then
            State.holdingM1 = true
            State.spamClk = 0
            lastChainAttemptClk = 0
            API.tryChainPunch(true)
            startChainLoop()
        end
    end

    local function armHoldToSpam(touchInput, hwInput, remainingWaitSec, mouseHold)
        if not State.isRunning or not Config.PerfectPunch or State.isMenuOpen or State.holdingM1 then return end
        local now = os.clock()
        if State.holdingM2 or (now - State.manualM2Clk) < 0.70 then return end

        local waitSec = tonumber(remainingWaitSec) or HOLD_TO_SPAM_DELAY_SEC
        if waitSec <= 0.01 then
            activateSpamNow(touchInput, hwInput, mouseHold)
            return
        end

        cancelHoldArmThread()
        pendingArmTouchInput = touchInput
        local armToken = holdArmGen
        holdArmThread = task.delay(waitSec, function()
            holdArmThread = nil
            pendingArmTouchInput = nil
            if armToken ~= holdArmGen or not State.isRunning or not Config.PerfectPunch or State.isMenuOpen then return end
            if touchInput and not activeTouches[touchInput] then return end
            if mouseHold then
                local okDown, down = pcall(function()
                    return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
                end)
                if okDown and not down then return end
            end
            activateSpamNow(touchInput, hwInput, mouseHold)
        end)
    end

    local function findBestHeldTouch(now)
        local bestInput, bestClock = nil, -1
        for touchObj, info in pairs(activeTouches) do
            local st = touchObj.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                activeTouches[touchObj] = nil
            elseif not info.ignored and (now - info.start) <= MOBILE_TOUCH_LATCH_WINDOW_SEC then
                if info.start > bestClock then
                    bestClock = info.start
                    bestInput = touchObj
                end
            end
        end
        return bestInput, bestClock
    end

    local function findBestGamepadInput(now)
        local bestInput, bestClock = nil, -1
        for gpObj, startClk in pairs(activeGamepadInputs) do
            local st = gpObj.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                activeGamepadInputs[gpObj] = nil
            elseif (now - startClk) <= MOBILE_TOUCH_LATCH_WINDOW_SEC then
                if startClk > bestClock then
                    bestClock = startClk
                    bestInput = gpObj
                end
            end
        end
        return bestInput, bestClock
    end

    function API.tryStartMobileM1Hold(explicitTouch)
        if not State.isRunning or not Config.PerfectPunch or State.isMenuOpen then return end
        local now = os.clock()
        if State.holdingM2 or (now - State.manualM2Clk) < 0.70 then return end

        if explicitTouch then
            local info = activeTouches[explicitTouch]
            local rem = math.max(0, HOLD_TO_SPAM_DELAY_SEC - (info and (now - info.start) or 0))
            armHoldToSpam(explicitTouch, nil, rem, false)
            return
        end

        if State.heldTouchInput and activeTouches[State.heldTouchInput] then
            if State.holdingM1 then return end
            local info = activeTouches[State.heldTouchInput]
            armHoldToSpam(State.heldTouchInput, nil, math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - info.start)), false)
            return
        end

        local bestTouch, touchClk = findBestHeldTouch(now)
        if bestTouch then
            armHoldToSpam(bestTouch, nil, math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - touchClk)), false)
            return
        end

        local bestGp, gpClk = findBestGamepadInput(now)
        if bestGp then
            armHoldToSpam(nil, bestGp, math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - gpClk)), false)
            return
        end

        local okMouse, mouseDown = pcall(function()
            return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
        end)
        if okMouse and mouseDown then
            armHoldToSpam(nil, nil, HOLD_TO_SPAM_DELAY_SEC, true)
        end
    end

    local function bindMobileCombatButton(btn)
        if not btn or hookedUiButtons[btn] or not btn:IsA("GuiButton") then return end
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        local role = classifyGuiObject(btn, pg, true)
        if role ~= "light" and role ~= "heavy" then
            if isSiblingOfCombatButtons(btn, pg) then
                role = "light"
            else
                return
            end
        end
        hookedUiButtons[btn] = true

        trackConn(nil, btn.InputBegan:Connect(function(input)
            if not State.isRunning or State.isMenuOpen or not isTouchOrClick(input) then return end
            local now = os.clock()
            if role == "heavy" then
                heldHeavyTouchInput = input
                State.holdingM2 = true
                State.manualM2Clk = now
                API.stopPerfectPunch()
                return
            end
            if input.UserInputType == Enum.UserInputType.Touch then
                activeTouches[input] = { start = now, ignored = false, isLightBtn = true, armed = true }
                State.manualM1Clk = now
                State.lastPunchAttempt = now
                if Config.PerfectPunch and not State.holdingM2 and (now - State.manualM2Clk) >= 0.70 then
                    armHoldToSpam(input, nil, HOLD_TO_SPAM_DELAY_SEC, false)
                end
            elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
                State.manualM1Clk = now
                State.lastPunchAttempt = now
                if Config.PerfectPunch and not State.holdingM2 and (now - State.manualM2Clk) >= 0.70 then
                    armHoldToSpam(nil, input, HOLD_TO_SPAM_DELAY_SEC, true)
                end
            end
        end))
    end

    local function releaseTouchInput(input)
        activeTouches[input] = nil
        if heldHeavyTouchInput == input then
            heldHeavyTouchInput = nil
            State.holdingM2 = false
        end
        if State.heldTouchInput == input then
            API.stopPerfectPunch()
        elseif pendingArmTouchInput == input or (holdArmThread and next(activeTouches) == nil and not isHardwareMouseHold) then
            cancelHoldArmThread()
        end
    end

    local function isGamepadType(ut)
        return ut == Enum.UserInputType.Gamepad1
            or ut == Enum.UserInputType.Gamepad2
            or ut == Enum.UserInputType.Gamepad3
            or ut == Enum.UserInputType.Gamepad4
    end

    do
        local okPg, pg = pcall(function()
            return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
        end)
        if okPg and pg then
            for _, inst in ipairs(pg:GetDescendants()) do
                if inst:IsA("GuiButton") then
                    bindMobileCombatButton(inst)
                end
            end
            trackConn("MobileUiScan", pg.DescendantAdded:Connect(function(inst)
                if inst:IsA("GuiButton") then
                    task.defer(bindMobileCombatButton, inst)
                end
            end))
        end
    end

    trackConn("PerfectPunchBegan", UserInputService.InputBegan:Connect(function(input, gp)
        if not State.isRunning then return end
        local now = os.clock()

        if input.UserInputType == Enum.UserInputType.Touch then
            if State.isMenuOpen then return end
            local existing = activeTouches[input]
            if existing and existing.armed then return end
            local ignored, isLightBtn, isHeavyBtn = classifyTouchGuiAtPos(input.Position)
            if isHeavyBtn then
                activeTouches[input] = { start = now, ignored = true }
                heldHeavyTouchInput = input
                State.holdingM2 = true
                State.manualM2Clk = now
                API.stopPerfectPunch()
                return
            end
            if not existing then
                activeTouches[input] = { start = now, ignored = ignored, isLightBtn = isLightBtn }
            end
            if not ignored and isLightBtn and Config.PerfectPunch and not State.holdingM2 and (now - State.manualM2Clk) >= 0.70 then
                activeTouches[input].armed = true
                State.manualM1Clk = now
                State.lastPunchAttempt = now
                armHoldToSpam(input, nil, HOLD_TO_SPAM_DELAY_SEC, false)
            end
            return
        end

        if gp or State.isMenuOpen then return end
        if input.UserInputType == Enum.UserInputType.MouseButton2 then
            State.holdingM2 = true
            State.manualM2Clk = now
            API.stopPerfectPunch()
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            State.manualM1Clk = now
            State.lastPunchAttempt = now
            if Config.PerfectPunch and not State.holdingM2 and (now - State.manualM2Clk) >= 0.70 then
                armHoldToSpam(nil, input, HOLD_TO_SPAM_DELAY_SEC, true)
            end
            return
        end
        if isGamepadType(input.UserInputType) then
            activeGamepadInputs[input] = now
        end
    end))

    trackConn("PerfectPunchEnded", UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch then
            releaseTouchInput(input)
        elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
            API.stopPerfectPunch()
        elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
            State.holdingM2 = false
        elseif isGamepadType(input.UserInputType) then
            activeGamepadInputs[input] = nil
            if State.heldHardwareInput == input then
                API.stopPerfectPunch()
            end
        end
    end))

    if UserInputService.TouchEnded then
        trackConn("PerfectPunchTouchEnd", UserInputService.TouchEnded:Connect(function(input)
            releaseTouchInput(input)
        end))
    end

    trackConn("PerfectPunchBlur", UserInputService.WindowFocusReleased:Connect(function()
        table.clear(activeTouches)
        table.clear(activeGamepadInputs)
        heldHeavyTouchInput = nil
        State.holdingM2 = false
        API.stopPerfectPunch()
    end))
end)()

-- =============================================================================
-- 7. COMBAT ENGINE (PACKET INTERCEPTION, DODGE, HELD HEAVY, ANTI-FEINT, ULT SAFE)
-- =============================================================================
(function()
    local dodgeGeneration = 0
    local feintCounterGen = 0
    local activeFeintThread = nil
    local lastCountedDodgeToken = -1
    local lastDispatchedDodgeToken = -1
    local lastAutoDashClock = 0
    local lastLocalHitClock = 0
    local lastOppFeintClock = 0
    local lastFeintCounterClock = 0
    local lastPingRefreshClock = 0
    local lastAcceptedPacketSig = nil
    local lastAcceptedPacketClock = 0
    local localUltUntil = 0
    local localUltAnimTrack = nil
    local localUltTrackStopConn = nil
    local oppPassiveUltUntil = 0
    local oppPassiveUltChar = nil
    local activeHeavyAnimConn = nil

    local MAX_FEATURE_RANGE = 15.0
    local MAX_HELD_HEAVY_SEC = 2.0
    local M1_LUNGE_GRACE_STUDS = 2.0
    local M2_LUNGE_GRACE_STUDS = 3.0
    local LOCAL_ULT_PACKET_SEC = 2.6
    local ENEMY_PASSIVE_ULT_SEC = 3.2
    local MAX_FEINT_COUNTER_WAIT_SEC = 0.22
    local DUPLICATE_PACKET_WINDOW_SEC = 0.10
    local FEINT_COUNTER_DEDUP_SEC = 0.20
    local MIN_AUTO_DASH_GAP_SEC = 0.22

    local PASSIVE_ULT_STYLES = { ["white ash"] = true, whiteash = true }
    local ULT_STATE_NAMES = {
        "Ult", "Ultimate", "UsingUlt", "UsingUltimate",
        "InUlt", "InUltimate", "UltActive", "CounterUlt", "WhiteAshUlt",
    }
    local IGNORED_ANIM_TOKENS = {
        "idle", "walk", "run", "jump", "fall", "climb", "swim",
        "dash", "dodge", "block", "guard", "stun", "hit",
        "stance", "pose", "equip", "breath",
    }

    local function isIgnoredAnimName(lowerName)
        if not lowerName or lowerName == "" then return false end
        for _, tok in ipairs(IGNORED_ANIM_TOKENS) do
            if string.find(lowerName, tok, 1, true) then return true end
        end
        return false
    end

    local function cleanupHeavyAnimConn()
        if activeHeavyAnimConn then
            pcall(function() activeHeavyAnimConn:Disconnect() end)
            activeHeavyAnimConn = nil
        end
    end

    function API.cancelDodge()
        dodgeGeneration = dodgeGeneration + 1
        if State.activeDodgeThread then
            pcall(task.cancel, State.activeDodgeThread)
            State.activeDodgeThread = nil
        end
        cleanupHeavyAnimConn()
    end

    function API.cancelFeintCounter()
        feintCounterGen = feintCounterGen + 1
        if activeFeintThread then
            pcall(task.cancel, activeFeintThread)
            activeFeintThread = nil
        end
    end

    local function isOpponentFeinting(attackerChar, oppOccupied)
        if attackerChar then
            for _, attrName in ipairs({ "Feint", "Feinting", "IsFeint", "Feinted" }) do
                if attackerChar:GetAttribute(attrName) == true then return true end
            end
        end
        if oppOccupied then
            for _, childName in ipairs({ "Feint", "Feinting", "IsFeint", "Feinted" }) do
                local child = oppOccupied:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then return true end
            end
        end
        return false
    end

    local function isActionAnimPriority(track)
        local ok, prio = pcall(function() return track.Priority end)
        if not ok or not prio then return true end
        return prio ~= Enum.AnimationPriority.Core
            and prio ~= Enum.AnimationPriority.Idle
            and prio ~= Enum.AnimationPriority.Movement
    end

    local function isUltTrackName(lowerName)
        if not lowerName or lowerName == "" then return false end
        if string.find(lowerName, "ultimate", 1, true)
            or string.find(lowerName, "counterult", 1, true)
            or string.find(lowerName, "whiteashult", 1, true)
        then
            return true
        end
        return lowerName == "ult"
            or string.find(lowerName, "^ult[%W_]") ~= nil
            or string.find(lowerName, "[%W_]ult$") ~= nil
            or string.find(lowerName, "[%W_]ult[%W_]") ~= nil
    end

    local function isUltStateFlagged(char, occFolder)
        if char then
            for _, attrName in ipairs(ULT_STATE_NAMES) do
                if char:GetAttribute(attrName) == true then return true end
            end
        end
        if occFolder then
            for _, childName in ipairs(ULT_STATE_NAMES) do
                local child = occFolder:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then return true end
            end
        end
        return false
    end

    local function hasActiveUltAnim(char)
        if not char then return false end
        local hum = char:FindFirstChildOfClass("Humanoid")
        local anim = hum and (hum:FindFirstChildOfClass("Animator") or hum)
        if not anim then return false end
        for _, track in ipairs(anim:GetPlayingAnimationTracks()) do
            if track.IsPlaying and isActionAnimPriority(track) then
                local tName = track.Name and track.Name:lower() or ""
                if isUltTrackName(tName) then return true end
            end
        end
        return false
    end

    local function clearLocalUltTrack()
        if localUltTrackStopConn then
            pcall(function() localUltTrackStopConn:Disconnect() end)
            localUltTrackStopConn = nil
        end
        localUltAnimTrack = nil
    end

    function API.onLocalUltStateFlag(active, source)
        if source == "packet" then
            if active then
                localUltUntil = os.clock() + LOCAL_ULT_PACKET_SEC
                API.cancelDodge()
                API.cancelFeintCounter()
                API.stopPerfectPunch()
            else
                localUltUntil = 0
                clearLocalUltTrack()
            end
            return
        elseif source == "flag" then
            if active then
                API.cancelDodge()
                API.cancelFeintCounter()
                API.stopPerfectPunch()
            elseif not isUltStateFlagged(State.myChar, State.Occupied) then
                localUltUntil = 0
            end
            return
        end
        localUltUntil = 0
        clearLocalUltTrack()
    end

    function API.bindLocalUltTrack(track)
        if not track or not Config.UltSafeLogic then return end
        local tName = track.Name and track.Name:lower() or ""
        if not isUltTrackName(tName) or not isActionAnimPriority(track) then return end
        clearLocalUltTrack()
        localUltAnimTrack = track
        API.cancelDodge()
        API.cancelFeintCounter()
        API.stopPerfectPunch()
        localUltTrackStopConn = track.Stopped:Connect(function()
            if localUltAnimTrack == track then
                clearLocalUltTrack()
                localUltUntil = 0
            end
        end)
    end

    local function isLocalPlayerUsingUlt()
        if not Config.UltSafeLogic then return false end
        if isUltStateFlagged(State.myChar, State.Occupied) or os.clock() < localUltUntil then
            return true
        end
        if localUltAnimTrack then
            local okP, playing = pcall(function() return localUltAnimTrack.IsPlaying end)
            if okP and playing then return true end
            clearLocalUltTrack()
        end
        return false
    end

    local function isOpponentIncapacitated(oppOccupied)
        if not oppOccupied then return false end
        local stunned = oppOccupied:FindFirstChild("Stunned")
        local ragdoll = oppOccupied:FindFirstChild("Ragdolled")
        return (stunned and stunned.Value == true) or (ragdoll and ragdoll.Value == true) or false
    end

    local function isOpponentInterrupted(oppOccupied)
        if isOpponentIncapacitated(oppOccupied) then return true end
        local dashing = oppOccupied and oppOccupied:FindFirstChild("Dashing")
        return (dashing and dashing.Value == true) or false
    end

    local function isEnemyPassiveUltActive(attackerChar, oppOccupied)
        if not Config.UltSafeLogic or not attackerChar then return false end
        if isOpponentIncapacitated(oppOccupied) then return false end

        local isCounterStyle = PASSIVE_ULT_STYLES[State.oppStyleLower] == true
        if attackerChar == oppPassiveUltChar and os.clock() < oppPassiveUltUntil then return true end
        if isCounterStyle and (isUltStateFlagged(attackerChar, oppOccupied) or hasActiveUltAnim(attackerChar)) then
            return true
        end
        if attackerChar:GetAttribute("CounterUlt") == true or attackerChar:GetAttribute("WhiteAshUlt") == true then
            return true
        end
        if oppOccupied then
            local cu = oppOccupied:FindFirstChild("CounterUlt") or oppOccupied:FindFirstChild("WhiteAshUlt")
            if cu and cu:IsA("BoolValue") and cu.Value == true then return true end
        end
        return false
    end

    function API.isUltHoldSuppressed()
        if not Config.UltSafeLogic then return false end
        if isLocalPlayerUsingUlt() then return true end
        if State.opp and State.opp.Parent and Remotes.States then
            local oppState = Remotes.States:FindFirstChild(State.opp.Name)
            local oppOcc = oppState and oppState:FindFirstChild("Occupied")
            if isEnemyPassiveUltActive(State.opp, oppOcc) then return true end
        end
        return false
    end

    local function hasHoldAttribute(obj)
        if not obj then return false end
        for _, attrName in ipairs({ "HoldingHeavy", "HeavyCharge", "HoldingM2", "HeavyHold" }) do
            local val = obj:GetAttribute(attrName)
            if val == true or (type(val) == "number" and val > 0) then return true end
        end
        return obj:GetAttribute("Charging") == true
    end

    local function hasHoldValueChild(folder)
        if not folder then return false end
        for _, child in ipairs(folder:GetChildren()) do
            local lname = child.Name:lower()
            local isHoldName = string.find(lname, "hold", 1, true)
                or (string.find(lname, "charg", 1, true) and (lname == "charging" or string.find(lname, "heavy", 1, true) or string.find(lname, "m2", 1, true)))
            if isHoldName then
                if child:IsA("BoolValue") and child.Value == true then return true
                elseif (child:IsA("NumberValue") or child:IsA("IntValue")) and child.Value > 0 then return true end
            end
        end
        return false
    end

    local function isOpponentHeavyFlagged(attackerChar, oppOccupied)
        if attackerChar then
            for _, attrName in ipairs({ "IsHeavy", "Heavy", "HeavyAttack", "HoldingHeavy" }) do
                if attackerChar:GetAttribute(attrName) == true then return true end
            end
        end
        if oppOccupied then
            for _, childName in ipairs({ "Heavy", "IsHeavy", "HeavyAttack", "HoldingHeavy" }) do
                local child = oppOccupied:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then return true end
            end
        end
        return false
    end

    local function isOpponentHoldingHeavy(attackerChar, oppState, oppOccupied, oppAnimator, trackTracker)
        if hasHoldAttribute(attackerChar) or hasHoldAttribute(oppState) or hasHoldAttribute(oppOccupied) then return true end
        if hasHoldValueChild(oppOccupied) or hasHoldValueChild(oppState) then return true end
        if oppAnimator then
            local sawSlowOrFrozen = false
            for _, track in ipairs(oppAnimator:GetPlayingAnimationTracks()) do
                if track.IsPlaying then
                    local tName = track.Name and track.Name:lower() or ""
                    if string.find(tName, "charg", 1, true) or string.find(tName, "hold", 1, true) or string.find(tName, "heavyloop", 1, true) then
                        return true
                    end
                    if not isIgnoredAnimName(tName) and isActionAnimPriority(track) then
                        if track.Speed <= 0.30 and (track.Speed <= 0.08 or track.TimePosition >= 0.04) then
                            sawSlowOrFrozen = true
                        elseif trackTracker then
                            local rec = trackTracker[track]
                            local pos = track.TimePosition
                            if rec then
                                rec.frozenFrames = (math.abs(pos - rec.pos) < 0.004) and (rec.frozenFrames + 1) or 0
                                rec.pos = pos
                                if rec.frozenFrames >= 3 then sawSlowOrFrozen = true end
                            else
                                trackTracker[track] = { pos = pos, frozenFrames = 0 }
                            end
                        end
                    end
                end
            end
            if sawSlowOrFrozen then return true end
        end
        return false
    end

    local function triggerFeintCounter(attackerCharacter, eventClock)
        if not State.isRunning or not Config.AntiFeint then return end
        local now = eventClock or os.clock()
        if (now - lastFeintCounterClock) < FEINT_COUNTER_DEDUP_SEC then return end

        local function tryInRange()
            if not attackerCharacter or not attackerCharacter.Parent then return false end
            if not State.myHrp or not State.myHrp.Parent then
                State.myChar = LocalPlayer.Character
                State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
                State.myHum = State.myChar and State.myChar:FindFirstChildOfClass("Humanoid")
                if not State.myHrp then return false end
            end
            local oppHrp = (attackerCharacter == State.opp and State.oppHrp and State.oppHrp.Parent)
                and State.oppHrp
                or attackerCharacter:FindFirstChild("HumanoidRootPart")
            if not oppHrp or not oppHrp.Parent then return false end
            if not Config.EnforceDistance then return true end
            return API.getHorizontalDistance(State.myHrp.Position, oppHrp.Position) <= Config.AntiFeintDistance
        end

        API.cancelFeintCounter()
        if not tryInRange() then return end

        if API.canCounterNow() then
            lastFeintCounterClock = os.clock()
            State.feints = State.feints + 1
            API.fireM1Punch()
            return
        end

        if State.holdingM2 or (os.clock() - State.manualM2Clk) < 0.70 then return end

        local fGen = feintCounterGen
        local startClock = os.clock()
        local oppState = Remotes.States and Remotes.States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")

        activeFeintThread = task.spawn(function()
            while State.isRunning and fGen == feintCounterGen and Config.AntiFeint do
                if (os.clock() - startClock) >= MAX_FEINT_COUNTER_WAIT_SEC then break end
                if isOpponentIncapacitated(oppOccupied) or State.holdingM2 then break end
                if not tryInRange() then break end
                if API.canCounterNow() then
                    if (os.clock() - lastFeintCounterClock) >= FEINT_COUNTER_DEDUP_SEC then
                        lastFeintCounterClock = os.clock()
                        State.feints = State.feints + 1
                        API.fireM1Punch()
                    end
                    break
                end
                RunService.Heartbeat:Wait()
            end
            if fGen == feintCounterGen then activeFeintThread = nil end
        end)
    end

    local function isOpponentRetreating(oppHrp, nowDist, startDist)
        if not State.myHrp or not oppHrp then return false end
        local vel = oppHrp.AssemblyLinearVelocity
        local toMeX = State.myHrp.Position.X - oppHrp.Position.X
        local toMeZ = State.myHrp.Position.Z - oppHrp.Position.Z
        local mag = math.sqrt(toMeX * toMeX + toMeZ * toMeZ)
        if mag < 0.05 then return false end
        local approachSpeed = (vel.X * toMeX + vel.Z * toMeZ) / mag
        local distGrew = startDist and (nowDist - startDist) or 0
        return approachSpeed < -2.8 and distGrew > 0.45
    end

    local function hasOpponentActiveSwingAnim(attackerChar)
        if not attackerChar then return false end
        local oppHum = attackerChar:FindFirstChildOfClass("Humanoid")
        local oppAnim = oppHum and (oppHum:FindFirstChildOfClass("Animator") or oppHum)
        if not oppAnim then return false end
        for _, track in ipairs(oppAnim:GetPlayingAnimationTracks()) do
            if track.IsPlaying and isActionAnimPriority(track) then
                local tName = track.Name and track.Name:lower() or ""
                if not isIgnoredAnimName(tName) then return true end
            end
        end
        return false
    end

    function API.onGotHit()
        lastLocalHitClock = os.clock()
        API.cancelDodge()
    end

    local function executeScheduledDodge(token, attackerCharacter, scheduledAt, startDist)
        State.activeDodgeThread = nil
        if token ~= dodgeGeneration or token == lastDispatchedDodgeToken or not State.isRunning or not Config.AutoDodge then
            return
        end
        if isLocalPlayerUsingUlt() then return end
        if (scheduledAt or 0) <= lastOppFeintClock or (scheduledAt or 0) < lastLocalHitClock then return end
        if State.opp and State.opp ~= attackerCharacter then return end
        if API.isLocalStunned() or API.isLocalDashing() then return end
        if State.ragdollObj and State.ragdollObj.Parent and State.ragdollObj.Value == true then return end
        if (os.clock() - lastAutoDashClock) < MIN_AUTO_DASH_GAP_SEC then return end

        local oppState = attackerCharacter and Remotes.States and Remotes.States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")
        if isEnemyPassiveUltActive(attackerCharacter, oppOccupied) then return end
        if not attackerCharacter or not attackerCharacter.Parent
            or isOpponentInterrupted(oppOccupied)
            or isOpponentFeinting(attackerCharacter, oppOccupied)
        then
            if isOpponentFeinting(attackerCharacter, oppOccupied) then
                lastOppFeintClock = os.clock()
                API.flashTelegraph(API.TELEGRAPH.Feint, 0.30)
                triggerFeintCounter(attackerCharacter, lastOppFeintClock)
            end
            return
        end

        local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
        if attackingVal and attackingVal.Value == false and not hasOpponentActiveSwingAnim(attackerCharacter) then
            return
        end

        if not State.myHrp or not State.myHrp.Parent then
            State.myChar = LocalPlayer.Character
            State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
            if not State.myHrp then return end
        end
        local oppHrp = (attackerCharacter == State.opp and State.oppHrp and State.oppHrp.Parent)
            and State.oppHrp
            or attackerCharacter:FindFirstChild("HumanoidRootPart")
        if not oppHrp or not oppHrp.Parent then return end

        local nowDist = API.getHorizontalDistance(State.myHrp.Position, oppHrp.Position)
        if isOpponentRetreating(oppHrp, nowDist, startDist) then return end
        if Config.EnforceDistance and nowDist > Config.AutoDodgeDistance then return end
        if not API.canExecuteDodge() then return end

        lastDispatchedDodgeToken = token
        dodgeGeneration = dodgeGeneration + 1
        lastAutoDashClock = os.clock()
        if token ~= lastCountedDodgeToken then
            lastCountedDodgeToken = token
            State.dodges = State.dodges + 1
        end
        API.performDodge(attackerCharacter)
    end

    local function scheduleDodge(delaySec, attackerCharacter, scheduledAt, startDist)
        API.cancelDodge()
        local token = dodgeGeneration
        State.activeDodgeThread = task.delay(delaySec, executeScheduledDodge, token, attackerCharacter, scheduledAt or os.clock(), startDist)
    end

    local function scheduleHeldHeavyWatch(normalDelaySec, attackerCharacter, startDist)
        API.cancelDodge()
        local token = dodgeGeneration
        local startTime = os.clock()

        local oppState = Remotes.States and Remotes.States:FindFirstChild(attackerCharacter.Name)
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

        State.activeDodgeThread = task.spawn(function()
            local detectedHold = false
            local holdStartClock = 0
            local sawOppAttacking = false
            local releaseConfirmed = false
            local trackTracker = {}

            while State.isRunning and token == dodgeGeneration do
                local now = os.clock()
                local elapsed = now - startTime
                if elapsed >= MAX_HELD_HEAVY_SEC then break end
                if not attackerCharacter.Parent
                    or isOpponentInterrupted(oppOccupied)
                    or startTime < lastLocalHitClock
                    or API.isLocalStunned()
                    or isLocalPlayerUsingUlt()
                    or isEnemyPassiveUltActive(attackerCharacter, oppOccupied)
                then
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    State.activeDodgeThread = nil
                    return
                end
                if startTime <= lastOppFeintClock or isOpponentFeinting(attackerCharacter, oppOccupied) then
                    if isOpponentFeinting(attackerCharacter, oppOccupied) then
                        lastOppFeintClock = now
                        API.flashTelegraph(API.TELEGRAPH.Feint, 0.30)
                        triggerFeintCounter(attackerCharacter, now)
                    end
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    State.activeDodgeThread = nil
                    return
                end

                local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
                if attackingVal and attackingVal.Value == true then sawOppAttacking = true end

                local holdingNow = isOpponentHoldingHeavy(attackerCharacter, oppState, oppOccupied, oppAnimator, (elapsed >= 0.14) and trackTracker or nil)
                if holdingNow then
                    if not detectedHold then
                        detectedHold = true
                        holdStartClock = now
                        API.flashTelegraph(API.TELEGRAPH.Hold, 0.90)
                    elseif lastSwingAnimClock > holdStartClock and (now - holdStartClock) >= 0.04 then
                        releaseConfirmed = true
                        break
                    end
                elseif detectedHold then
                    releaseConfirmed = true
                    break
                else
                    if sawOppAttacking and elapsed >= 0.18 and attackingVal and attackingVal.Value == false then
                        dodgeGeneration = dodgeGeneration + 1
                        cleanupHeavyAnimConn()
                        State.activeDodgeThread = nil
                        return
                    end
                    if elapsed >= normalDelaySec then
                        cleanupHeavyAnimConn()
                        executeScheduledDodge(token, attackerCharacter, startTime, startDist)
                        return
                    end
                end
                RunService.Heartbeat:Wait()
            end

            cleanupHeavyAnimConn()
            if not State.isRunning or token ~= dodgeGeneration then return end
            if not releaseConfirmed then
                dodgeGeneration = dodgeGeneration + 1
                State.activeDodgeThread = nil
                return
            end

            API.flashTelegraph(API.TELEGRAPH.M2, 0.35)
            local releaseWait = math.max(0.03, Config.HeavyReleaseDelay - API.getAdaptiveOffsetSec())
            State.activeDodgeThread = task.delay(releaseWait, executeScheduledDodge, token, attackerCharacter, startTime, startDist)
        end)
    end

    function API.handleAttackPacket(payload)
        if type(payload) ~= "table" then return end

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

        local attackerCharacter = payload[2]
        if not attackerCharacter then return end

        local oppState = Remotes.States and Remotes.States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")

        local isHeavy    = (string.byte(attackStr, 5) == 49) or isOpponentHeavyFlagged(attackerCharacter, oppOccupied)
        local isUltimate = (string.byte(attackStr, 6) == 49)
        local isFeint    = (string.byte(attackStr, 20) == 49) or isOpponentFeinting(attackerCharacter, oppOccupied)

        if attackerCharacter == State.myChar then
            local now = os.clock()
            if isUltimate then
                API.onLocalUltStateFlag(true, "packet")
                return
            end
            API.onLocalUltStateFlag(false, "packet")
            if isHeavy then
                State.manualM2Clk = now
                API.stopPerfectPunch()
            elseif not isFeint
                and Config.PerfectPunch
                and (now - State.lastScriptPunchClk) >= 0.12
                and not State.holdingM2
                and (now - State.manualM2Clk) >= 0.70
            then
                State.manualM1Clk = now
                if API.tryStartMobileM1Hold then API.tryStartMobileM1Hold() end
            end
            return
        end

        if not State.opp or not State.opp.Parent then API.refreshOppCache() end
        if not State.opp or attackerCharacter ~= State.opp then return end
        if State.oppStyleLower == "" then API.syncOppStyle() end

        if not State.myHrp or not State.myHrp.Parent then
            State.myChar = LocalPlayer.Character
            State.myHrp = State.myChar and State.myChar:FindFirstChild("HumanoidRootPart")
            if not State.myHrp then return end
        end

        local oppHrp = (attackerCharacter == State.opp and State.oppHrp and State.oppHrp.Parent)
            and State.oppHrp
            or attackerCharacter:FindFirstChild("HumanoidRootPart")
        if not oppHrp then return end

        local currentDistance = API.getHorizontalDistance(State.myHrp.Position, oppHrp.Position)
        local pktNow = os.clock()
        if (pktNow - lastPingRefreshClock) >= 0.50 then
            lastPingRefreshClock = pktNow
            API.refreshPing()
        end

        local pktSig = tostring(attackerCharacter) .. ":" .. (isHeavy and "1" or "0") .. (isUltimate and "1" or "0") .. (isFeint and "1" or "0")
        if pktSig == lastAcceptedPacketSig and (pktNow - lastAcceptedPacketClock) < DUPLICATE_PACKET_WINDOW_SEC then
            return
        end
        lastAcceptedPacketSig = pktSig
        lastAcceptedPacketClock = pktNow

        if isLocalPlayerUsingUlt() then
            API.cancelDodge()
            API.cancelFeintCounter()
            return
        end

        if isUltimate and PASSIVE_ULT_STYLES[State.oppStyleLower] then
            oppPassiveUltChar = attackerCharacter
            oppPassiveUltUntil = pktNow + ENEMY_PASSIVE_ULT_SEC
            API.cancelDodge()
            API.cancelFeintCounter()
            API.stopPerfectPunch()
            API.flashTelegraph(API.TELEGRAPH.Hold, 0.90)
            return
        elseif not isUltimate and not isFeint and attackerCharacter == oppPassiveUltChar then
            oppPassiveUltUntil = 0
        end

        if isEnemyPassiveUltActive(attackerCharacter, oppOccupied) then
            API.cancelDodge()
            API.cancelFeintCounter()
            API.stopPerfectPunch()
            return
        end

        if isFeint then
            lastOppFeintClock = pktNow
            API.cancelDodge()
            if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then return end
            API.flashTelegraph(API.TELEGRAPH.Feint, 0.30)
            triggerFeintCounter(attackerCharacter, pktNow)
            return
        end

        API.cancelFeintCounter()
        if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then return end

        if Config.GhostAbilityCounter and State.myStyleLower == "ghost" and Remotes.UseSpecial then
            pcall(function()
                Remotes.UseSpecial:Fire({ PushDirection = "Down" })
                Remotes.UseSpecial:Fire({ PushDirection = "Up" })
            end)
        end

        local isHeavyAttack = isHeavy and not isUltimate
        if isHeavyAttack then State.heavies = State.heavies + 1 end

        local inCounterRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoCounterDistance)
        if isHeavyAttack and Config.AutoCounter and inCounterRange and API.canCounterNow() then
            API.cancelDodge()
            API.fireM1Punch()
            API.flashTelegraph(API.TELEGRAPH.M2, 0.42)
            return
        end

        if isUltimate then
            API.flashTelegraph(API.TELEGRAPH.Ult, 0.48)
        elseif isHeavy then
            API.flashTelegraph(API.TELEGRAPH.M2, 0.42)
        else
            API.flashTelegraph(API.TELEGRAPH.M1, 0.28)
        end

        local lungeGrace = isHeavyAttack and M2_LUNGE_GRACE_STUDS or M1_LUNGE_GRACE_STUDS
        local schedRange = math.min(MAX_FEATURE_RANGE, Config.AutoDodgeDistance + lungeGrace)
        local inSchedRange = (not Config.EnforceDistance) or (currentDistance <= schedRange)
        if not Config.AutoDodge or not inSchedRange then return end

        local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
        local effDelay = API.getEffectiveDelay(baseDelay, isHeavyAttack)

        if isHeavyAttack and Config.DetectHeldHeavy then
            scheduleHeldHeavyWatch(effDelay, attackerCharacter, currentDistance)
        else
            scheduleDodge(effDelay, attackerCharacter, pktNow, currentDistance)
        end
    end
end)()

-- =============================================================================
-- 8. NON-BLOCKING ARENA RESOLVER, PLAYER STATE BINDER & CHARACTER WATCHERS
-- =============================================================================
(function()
    local LOCAL_ULT_FLAG_NAMES = {
        Ult = true, Ultimate = true, UsingUlt = true, UsingUltimate = true,
        InUlt = true, InUltimate = true, UltActive = true, CounterUlt = true, WhiteAshUlt = true,
    }

    local function bindCharacterWatchers(char)
        if not char then return end
        local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 3)
        if not hum then return end
        State.myHum = hum
        local lastHp = hum.Health
        trackConn("CharHealth", hum.HealthChanged:Connect(function(newHp)
            if newHp < (lastHp - 0.05) and API.onGotHit then
                API.onGotHit()
            end
            lastHp = newHp
        end))
        local animator = hum:FindFirstChildOfClass("Animator") or hum
        if animator and animator.AnimationPlayed then
            trackConn("LocalUltAnim", animator.AnimationPlayed:Connect(function(track)
                if API.bindLocalUltTrack then API.bindLocalUltTrack(track) end
            end))
        end
    end

    bindCharacterWatchers(State.myChar)

    trackConn("CharAdded", LocalPlayer.CharacterAdded:Connect(function(char)
        if API.cancelDodge then API.cancelDodge() end
        if API.cancelFeintCounter then API.cancelFeintCounter() end
        if API.onLocalUltStateFlag then API.onLocalUltStateFlag(false, "respawn") end
        if API.stopPerfectPunch then API.stopPerfectPunch() end
        State.holdingM2 = false
        State.manualM1Clk = 0
        State.manualM2Clk = 0
        State.spamClk = 0
        State.myChar = char
        State.myHrp = char:WaitForChild("HumanoidRootPart", 5)
        State.myHum = char:FindFirstChildOfClass("Humanoid")
        bindCharacterWatchers(char)
        API.setupRangeAdornee()
        API.applyCameraSettings()
        API.syncCurrentAbilityWatcher()
    end))

    local function bindHitCancelWatcher(connKey, child)
        if child.Value == true and API.onGotHit then API.onGotHit() end
        trackConn(connKey, child.Changed:Connect(function(isHit)
            if isHit == true and API.onGotHit then API.onGotHit() end
        end))
    end

    local function bindOccupiedChild(child)
        if child.Name == "ReverseInputs" then
            State.reverseInputs = child.Value
            trackConn("ReverseInputs", child.Changed:Connect(function(v) State.reverseInputs = v end))
            if Config.NoReverseInputs then API.setPropLock(child, false) end
        elseif child.Name == "LockedOn" then
            trackConn("LockedOn", child:GetPropertyChangedSignal("Value"):Connect(function()
                API.refreshOppCache()
                if API.updateTelemetryUI then API.updateTelemetryUI() end
            end))
            API.refreshOppCache()
        elseif child.Name == "Stunned" then
            State.stunnedObj = child
            bindHitCancelWatcher("StunWatch", child)
        elseif child.Name == "Hitstun" or child.Name == "Staggered" or child.Name == "Stun" then
            State.hitstunObj = child
            bindHitCancelWatcher("HitstunWatch", child)
        elseif child.Name == "Ragdolled" then
            State.ragdollObj = child
            bindHitCancelWatcher("RagdollWatch", child)
        elseif child.Name == "Dashing" then
            State.dashingObj = child
            trackConn("DashWatch", child.Changed:Connect(function(isDash)
                if isDash == true and API.onLocalUltStateFlag then
                    API.onLocalUltStateFlag(false, "dashing")
                end
            end))
        elseif LOCAL_ULT_FLAG_NAMES[child.Name] and child:IsA("BoolValue") then
            if API.onLocalUltStateFlag then API.onLocalUltStateFlag(child.Value == true, "flag") end
            trackConn("LocalUlt_" .. child.Name, child.Changed:Connect(function(val)
                if API.onLocalUltStateFlag then API.onLocalUltStateFlag(val == true, "flag") end
            end))
        elseif child.Name == "Attacking" then
            State.attackingObj = child
            trackConn("AttackingEnd", child.Changed:Connect(function(isAttacking)
                if isAttacking then
                    local now = os.clock()
                    if Config.PerfectPunch
                        and not State.isMenuOpen
                        and (now - State.lastScriptPunchClk) >= 0.14
                        and not State.holdingM2
                        and (now - State.manualM2Clk) >= 0.70
                        and not (State.myChar and State.myChar:GetAttribute("HoldingHeavy") == true)
                        and not (State.Occupied and State.Occupied:FindFirstChild("HoldingHeavy") and State.Occupied.HoldingHeavy.Value == true)
                    then
                        State.manualM1Clk = now
                        if API.tryStartMobileM1Hold then API.tryStartMobileM1Hold() end
                    end
                elseif State.holdingM1 and Config.PerfectPunch and API.tryChainPunch then
                    API.tryChainPunch(true)
                end
            end))
        elseif child.Name == "Blocking" then
            State.blockingObj = child
        elseif child.Name == "AbilityEnergy" then
            API.syncCurrentAbilityWatcher()
        end
    end

    local function bindCharDataChild(child)
        if child.Name == "Stamina" or child.Name == "CurrentStamina" or child.Name == "Energy" then
            State.staminaObj = child
        elseif child.Name == "BlockHealth" or child.Name == "Guard" or child.Name == "Block" or child.Name == "Shield" then
            State.blockObj = child
        elseif child.Name == "AbilityEnergy" then
            API.syncCurrentAbilityWatcher()
        end
    end

    local function attachPlayerData(folder)
        State.PlayerData = folder
        local styleVal = folder:FindFirstChild("Style")
        if styleVal then
            State.myStyleLower = tostring(styleVal.Value):lower()
            trackConn("MyStyle", styleVal.Changed:Connect(function(newStyle)
                State.myStyleLower = tostring(newStyle):lower()
            end))
        end
        if folder:FindFirstChild("AbilityEnergy") then API.syncCurrentAbilityWatcher() end
    end

    local function attachOccupied(folder)
        State.Occupied = folder
        for _, child in ipairs(folder:GetChildren()) do bindOccupiedChild(child) end
        trackConn("OccupiedAdded", folder.ChildAdded:Connect(bindOccupiedChild))
    end

    local function attachCharacterData(folder)
        State.CharacterData = folder
        State.staminaObj = nil
        State.blockObj = nil
        API.cleanupAbility()
        for _, child in ipairs(folder:GetChildren()) do bindCharDataChild(child) end
        trackConn("CharDataAdded", folder.ChildAdded:Connect(bindCharDataChild))
    end

    local function bindPlayerState(stateFolder)
        if not stateFolder then return end
        State.myState = stateFolder
        for _, key in ipairs({ "ReverseInputs", "LockedOn", "MyStyle", "OccupiedAdded", "CharDataAdded", "StateParts", "AttackingEnd", "StunWatch", "HitstunWatch", "RagdollWatch", "DashWatch" }) do
            if Connections[key] then pcall(function() Connections[key]:Disconnect() end); Connections[key] = nil end
        end
        clearConnPrefix("LocalUlt_")

        State.Occupied = stateFolder:FindFirstChild("Occupied")
        State.PlayerData = stateFolder:FindFirstChild("PlayerData")
        State.CharacterData = stateFolder:FindFirstChild("CharacterData")
        State.stunnedObj = nil
        State.hitstunObj = nil
        State.ragdollObj = nil
        State.dashingObj = nil
        State.attackingObj = nil
        State.blockingObj = nil
        State.staminaObj = nil
        State.blockObj = nil

        if State.PlayerData then attachPlayerData(State.PlayerData) end
        if State.Occupied then attachOccupied(State.Occupied) end
        if State.CharacterData then attachCharacterData(State.CharacterData) end

        trackConn("StateParts", stateFolder.ChildAdded:Connect(function(child)
            if child.Name == "PlayerData" then attachPlayerData(child)
            elseif child.Name == "Occupied" then attachOccupied(child)
            elseif child.Name == "CharacterData" then attachCharacterData(child) end
        end))

        API.refreshOppCache()
        API.syncCurrentAbilityWatcher()
        if API.updateTelemetryUI then API.updateTelemetryUI() end
    end

    local function installMoveVectorHook()
        local VEC_FORWARD  = Vector3.new(0, 0, -1)
        local VEC_BACKWARD = Vector3.new(0, 0, 1)
        local VEC_LEFT     = Vector3.new(-1, 0, 0)
        local VEC_RIGHT    = Vector3.new(1, 0, 0)
        local VEC_ZERO     = Vector3.zero

        pcall(function()
            local ps = PlayerScripts or LocalPlayer:FindFirstChild("PlayerScripts") or LocalPlayer:WaitForChild("PlayerScripts", 4)
            local pmScript = ps and ps:WaitForChild("PlayerModule", 4)
            if pmScript then
                local pm = require(pmScript)
                local controls = pm and pm:GetControls()
                if controls and controls.GetMoveVector then
                    State.Controls = controls
                    State.rawGetMoveVector = controls.GetMoveVector
                    function controls:GetMoveVector()
                        local vecDir = State.activeSpoofVector
                        if vecDir then
                            if vecDir == "Right" then return VEC_RIGHT end
                            if vecDir == "Left" then return VEC_LEFT end
                            if vecDir == "Forward" then return VEC_FORWARD end
                            if vecDir == "Backward" then return VEC_BACKWARD end
                        end
                        if self.activeController then
                            return self.activeController:GetMoveVector()
                        end
                        return VEC_ZERO
                    end
                end
            end
        end)
    end

    -- Asynchronous arena binding: never freezes the UI if executed in lobby/loading
    task.spawn(function()
        installMoveVectorHook()

        pcall(function()
            local modules = ReplicatedStorage:FindFirstChild("Modules") or ReplicatedStorage:WaitForChild("Modules", 6)
            local styles = modules and modules:FindFirstChild("Styles")
            local mod = styles and require(styles)
            if type(mod) == "table" then
                Remotes.StylesModule = mod
            end
        end)

        while State.isRunning and ENV.LOADED_RZOUBG and not Remotes.ready do
            local remEv = Remotes.RemoteEvents or ReplicatedStorage:FindFirstChild("RemoteEvents") or ReplicatedStorage:WaitForChild("RemoteEvents", 3)
            local mobEv = Remotes.MobileEvents or ReplicatedStorage:FindFirstChild("MobileEvents") or ReplicatedStorage:WaitForChild("MobileEvents", 3)
            local statesFolder = Remotes.States or Workspace:FindFirstChild("States") or Workspace:WaitForChild("States", 3)

            if remEv then
                Remotes.RemoteEvents = remEv
                Remotes.ReplicateTryAttack = remEv:FindFirstChild("ReplicateTryAttack") or remEv:WaitForChild("ReplicateTryAttack", 2)
            end
            if mobEv then
                Remotes.MobileEvents = mobEv
                Remotes.TryPunch = mobEv:FindFirstChild("TryPunch") or mobEv:WaitForChild("TryPunch", 2)
                Remotes.TryDash = mobEv:FindFirstChild("TryDash") or mobEv:WaitForChild("TryDash", 2)
                Remotes.UseSpecial = mobEv:FindFirstChild("UseSpecial") or mobEv:WaitForChild("UseSpecial", 2)
            end
            if statesFolder then
                Remotes.States = statesFolder
            end

            if Remotes.ReplicateTryAttack and Remotes.TryPunch and Remotes.TryDash and Remotes.States then
                Remotes.ready = true
                trackConn("ReplicateAttack", Remotes.ReplicateTryAttack.OnClientEvent:Connect(API.handleAttackPacket))

                if Remotes.TryPunch and Remotes.TryPunch.Event then
                    trackConn("MobileTryPunch", Remotes.TryPunch.Event:Connect(function()
                        if not State.isRunning or not Config.PerfectPunch or State.isMenuOpen then return end
                        local now = os.clock()
                        if (now - State.lastScriptPunchClk) < 0.06 then return end
                        State.manualM1Clk = now
                        State.lastPunchAttempt = now
                        if not State.holdingM2 and (now - State.manualM2Clk) >= 0.70 and API.tryStartMobileM1Hold then
                            API.tryStartMobileM1Hold()
                        end
                    end))
                end

                local myStateFolder = Remotes.States:FindFirstChild(LocalPlayer.Name) or Remotes.States:WaitForChild(LocalPlayer.Name, 2)
                if myStateFolder then
                    bindPlayerState(myStateFolder)
                end
                trackConn("StateAdded", Remotes.States.ChildAdded:Connect(function(child)
                    if child.Name == LocalPlayer.Name then
                        bindPlayerState(child)
                    end
                end))
                if API.updateTelemetryUI then task.defer(API.updateTelemetryUI) end
                break
            end
            task.wait(0.75)
        end
    end)
end)()

-- =============================================================================
-- 9. UNLOAD & CLEANUP HANDLER
-- =============================================================================
ENV.UNLOAD_RZOUBG = function()
    State.isRunning = false
    if API.stopPerfectPunch then API.stopPerfectPunch() end
    if API.setMenuOpen then API.setMenuOpen(false) end
    if API.resetCameraOnUnload then API.resetCameraOnUnload() end
    if API.cancelTelegraph then API.cancelTelegraph() end
    if State.saveDebounceThread then
        pcall(task.cancel, State.saveDebounceThread)
        State.saveDebounceThread = nil
        if Config.AutoSave then API.saveConfig() end
    end
    for _, conn in pairs(Connections) do
        pcall(function() conn:Disconnect() end)
    end
    if API.clearPropLocks then API.clearPropLocks() end
    if API.cleanupAbility then API.cleanupAbility() end
    if API.cancelDodge then API.cancelDodge() end
    if API.cancelFeintCounter then API.cancelFeintCounter() end
    if API.onLocalUltStateFlag then API.onLocalUltStateFlag(false, "unload") end
    if rangeCircle then
        pcall(function() rangeCircle:Destroy() end)
    end
    if API.destroyUiChrome then API.destroyUiChrome() end
    if State.Controls and State.rawGetMoveVector then
        State.Controls.GetMoveVector = State.rawGetMoveVector
    end
    pcall(function()
        if App and App.Destroy then
            App:Destroy()
        elseif App and App.__instance then
            App.__instance:Destroy()
        end
    end)
    ENV.LOADED_RZOUBG = nil
end

API.notify("rzi9ahub", "Untitled Boxing Game ready.")
