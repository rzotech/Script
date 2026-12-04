-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- rzi9ahub - Untitled Boxing Game (UBG) [CASCADE UI EDITION]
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
ENV.LOADED_RZOUBG = true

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
if not LocalPlayer then
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    LocalPlayer = Players.LocalPlayer
end
local PlayerScripts = LocalPlayer:WaitForChild("PlayerScripts", 10)
local CurrentCamera = Workspace.CurrentCamera or Workspace:WaitForChild("Camera", 5)

-- Character & RootPart Pointer Caching
local myChar = LocalPlayer.Character
local myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")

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
local lastScriptPunchFireClock = 0
local heldTouchInput = nil
local heldHardwareInput = nil
local cancelHoldArmThread = nil
local tryStartMobileM1Hold = nil
local syncCurrentAbilityWatcher = nil
local activeDodgeThread = nil
local saveDebounceThread = nil
local sessionStartClock = os.clock()
local sessionDodges = 0
local sessionFeints = 0
local sessionHeavies = 0
local updateTelemetryUI = nil
local cancelPendingDodge = nil
local cancelPendingFeintCounter = nil
local onLocalPlayerGotHit = nil
local isUltHoldSuppressed = nil
local onLocalUltStateFlag = nil
local bindLocalUltTrack = nil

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
local function saveConfigToDisk()
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
        saveDebounceThread = nil
    end
    pcall(function()
        if not writefile then return end
        if makefolder and not isfolder("RZOHub") then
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

-- Debounced config save prevents disk I/O stutter during slider drags
local function scheduleSaveConfig()
    if updateTelemetryUI and isMenuOpen then
        task.defer(updateTelemetryUI)
    end
    if saveDebounceThread then
        pcall(task.cancel, saveDebounceThread)
    end
    saveDebounceThread = task.delay(0.4, function()
        saveDebounceThread = nil
        if isRunning then
            saveConfigToDisk()
        end
    end)
end

local function loadConfigFromDisk()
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
        if ver < 4 then
            Config.SmartStaminaGuard = false
        end
        if ver < 6 then
            Config.AutoCounter = false
        end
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
        return true
    end
    return false
end

loadConfigFromDisk()

-- =============================================================================
-- CASCADE UI LIBRARY LOADER & WHITE/BLACK HD THEME
-- =============================================================================
local Cascade = nil
do
    local CASCADE_CACHE = "RZOHub/cascade_v140.luau"
    local CASCADE_URLS = {
        "https://github.com/cascadeui/Cascade/releases/latest/download/dist.luau",
        "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist.luau",
        "https://github.com/cascadeui/Cascade/releases/download/v1.4.0/dist-unminified.luau",
    }

    local function compileCascadeSource(src)
        if type(src) ~= "string" or #src < 1000 then
            error("empty or short source")
        end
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

    local lastLoadErr = "unknown error"

    -- 1. Try verified local disk cache first for instant load
    local okCache, cachedLib = pcall(function()
        if isfile and readfile and isfile(CASCADE_CACHE) then
            return compileCascadeSource(readfile(CASCADE_CACHE))
        end
        return nil
    end)
    if okCache and type(cachedLib) == "table" then
        Cascade = cachedLib
    end

    -- 2. Otherwise fetch from official Cascade v1.4.0 release mirrors and cache on success
    if not Cascade then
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
                Cascade = res
                break
            else
                lastLoadErr = tostring(res)
            end
        end
    end

    if type(Cascade) ~= "table" then
        warn("[rzi9ahub] Failed to load Cascade UI:", lastLoadErr)
        pcall(function()
            StarterGui:SetCore("SendNotification", {
                Title = "rzi9ahub",
                Text = "Failed to load Cascade UI: " .. lastLoadErr:sub(1, 90),
                Duration = 6,
            })
        end)
    end
end

if not Cascade then
    ENV.LOADED_RZOUBG = nil
    return
end

local function notifyUser(title, content)
    if not Config.EnableNotifications then return end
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

local App, Window
local HeaderClockLbl = nil

do
    -- Frosted Obsidian Glass + Crisp White Accents & Emerald Active Pill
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
            Toggle = {
                SwitchOn  = TOGGLE_ON,
                SwitchOff = TOGGLE_OFF,
            },
            Button = {
                FillPrimary = ColorSequence.new(BTN_TOP, BTN_BOTTOM),
            },
        }
    end

    local FrostedBlackWhiteAccent = {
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
                    darkTheme.Controls.Background[2].Value = 0.26
                end
                if darkTheme.Controls.View and darkTheme.Controls.View[2] then
                    darkTheme.Controls.View[2].Value = 0.22
                end
                if darkTheme.Controls.Sidebar and darkTheme.Controls.Sidebar[2] then
                    darkTheme.Controls.Sidebar[2].Value = 0.24
                end
                if darkTheme.Controls.Titlebar and darkTheme.Controls.Titlebar[2] then
                    darkTheme.Controls.Titlebar[2].Value = 0.16
                end
                if darkTheme.Controls.ViewBorder and darkTheme.Controls.ViewBorder[2] then
                    darkTheme.Controls.ViewBorder[2].Value = 0.86
                end
                if darkTheme.Controls.SelectionFocused and darkTheme.Controls.SelectionFocused[2] then
                    darkTheme.Controls.SelectionFocused[2].Value = 0.12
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

    App = Cascade.New({
        Name = "rzi9ahub",
        WindowPill = true,
        Theme = (Cascade.Themes and Cascade.Themes.Dark) or (Cascade.Themes and Cascade.Themes.Light),
        Accent = FrostedBlackWhiteAccent,
    })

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

    Window = App:Window({
        Title = "Dashboard",
        Subtitle = "Untitled Boxing Game • live session",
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
            glow.Position = UDim2.fromOffset(0, 0)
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

        if st.Toolbar then
            st.Toolbar.Size = UDim2.new(1, 0, 0, 40)
        end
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

            makeHeaderPill(strip, 1, Icon("tagFill", "tag"), Color3.fromRGB(218, 175, 110), "v2.0")
            makeHeaderPill(strip, 2, Icon("link", "sparkles"), Color3.fromRGB(255, 255, 255), "rzi9ahub", function()
                notifyUser("rzi9ahub", "Untitled Boxing Game active.")
            end)
            HeaderClockLbl = makeHeaderPill(strip, 3, Icon("clock", "timer"), Color3.fromRGB(161, 161, 170), "00:00:00")
        end
    end)
end

-- =============================================================================
-- MODAL MOUSE UNLOCKER & FLOATING TOGGLE PILL
-- =============================================================================
local currentToggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.K
local setMenuOpenState, syncMenuOpenFromWindow, setFloatingIconVisible, destroyUiChrome

do
    local modalGui = nil
    local modalBtn = nil
    local settingMouseState = false
    local savedMouseIconEnabled = UserInputService.MouseIconEnabled
    local savedMouseBehavior = UserInputService.MouseBehavior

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

    setMenuOpenState = function(open)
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

    syncMenuOpenFromWindow = function()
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

    task.spawn(function()
        while isRunning and ENV.LOADED_RZOUBG do
            syncMenuOpenFromWindow()
            task.wait(0.15)
        end
    end)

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
                    syncMenuOpenFromWindow()
                end
            end
        end))
    end

    setFloatingIconVisible = function(visible)
        if floatingGui then
            floatingGui.Enabled = visible and true or false
        end
    end

    destroyUiChrome = function()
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
end

-- =============================================================================
-- REMOTES, STATE & MOVEMENT HOOK
-- =============================================================================
local RemoteEvents = ReplicatedStorage:WaitForChild("RemoteEvents")
local MobileEvents = ReplicatedStorage:WaitForChild("MobileEvents")
local ReplicateTryAttack = RemoteEvents:WaitForChild("ReplicateTryAttack")

local TryPunch = MobileEvents:WaitForChild("TryPunch")
local TryDash = MobileEvents:WaitForChild("TryDash")
local UseSpecial = MobileEvents:WaitForChild("UseSpecial")

local States = Workspace:WaitForChild("States")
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

-- PlayerModule Movement Vector Hook (safe pcall guard)
local Controls = nil
local rawGetMoveVector = nil
local activeSpoofVector = nil

do
    local VEC_FORWARD  = Vector3.new(0, 0, -1)
    local VEC_BACKWARD = Vector3.new(0, 0, 1)
    local VEC_LEFT     = Vector3.new(-1, 0, 0)
    local VEC_RIGHT    = Vector3.new(1, 0, 0)
    local VEC_ZERO     = Vector3.zero

    pcall(function()
        local pmScript = PlayerScripts and PlayerScripts:WaitForChild("PlayerModule", 5)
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
end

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
local cachedHitstunObj = nil
local cachedRagdollObj = nil
local cachedDashingObj = nil
local cachedAttackingObj = nil
local cachedBlockingObj = nil

local cachedPingMs = 60
local refreshPingCache, getAdaptiveOffsetSec, getEffectiveDelay, getStaminaPercent

do
    local PING_RTT_FACTOR = 0.00095
    local MIN_EFFECTIVE_DELAY = 0.03
    local MIN_M2_EFFECTIVE_DELAY = 0.15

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
        wolf = -0.04,
        bullet = -0.04,
        hitman = 0.04,
        basic = 0.05,
        ["switch hit"] = 0.06,
        hawk = 0.08,
        ["white ash"] = 0.08,
        corkscrew = 0.09,
        turtle = 0.10,
        charge = 0.10,
        ippo = 0.10,
        slugger = 0.12,
        hammer = 0.12,
        smash = 0.13,
        ["iron fist"] = 0.14,
    }

    local function findFirstChildByNames(parent, names)
        if not parent then return nil end
        for _, name in ipairs(names) do
            local found = parent:FindFirstChild(name)
            if found then return found end
        end
        return nil
    end

    refreshPingCache = function()
        local ok, val = pcall(function()
            local net = Stats and Stats:FindFirstChild("Network")
            local items = net and net:FindFirstChild("ServerStatsItem")
            local pingItem = items and items:FindFirstChild("Data Ping")
            local v = pingItem and pingItem:GetValue()
            if type(v) == "number" and v > 0 then
                return v
            end
            if LocalPlayer and LocalPlayer.GetNetworkPing then
                return LocalPlayer:GetNetworkPing() * 2000
            end
            return nil
        end)
        if ok and type(val) == "number" and val > 0 then
            cachedPingMs = val
        end
    end

    getAdaptiveOffsetSec = function()
        if not Config.PingAdaptive or cachedPingMs <= 0 then
            return 0
        end
        return math.clamp(cachedPingMs * PING_RTT_FACTOR, 0.02, 0.19)
    end

    local function getM2StyleOffsetSec()
        if not Config.SmartM2StyleOffset then
            return 0
        end
        return STYLE_M2_OFFSET[cachedOppStyleLower] or 0
    end

    getEffectiveDelay = function(baseDelay, isHeavyAttack)
        local adjusted = baseDelay - getAdaptiveOffsetSec()
        if isHeavyAttack then
            adjusted = adjusted + getM2StyleOffsetSec()
            return math.max(MIN_M2_EFFECTIVE_DELAY, adjusted)
        end
        return math.max(MIN_EFFECTIVE_DELAY, adjusted)
    end

    getStaminaPercent = function()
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
end

local LOCAL_M1_LOCKOUT_SEC = 0.22
local LOCAL_M2_LOCKOUT_SEC = 0.70

local function isLocalPlayerStunned()
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then return true end
    if cachedHitstunObj and cachedHitstunObj.Parent and cachedHitstunObj.Value == true then return true end
    return false
end

local function isLocalPlayerDashing()
    return (cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true) or false
end

local function isCharacterBusy()
    if isUltHoldSuppressed and isUltHoldSuppressed() then
        return false
    end
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return true end
    if isLocalPlayerStunned() then return true end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return true end
    if isLocalPlayerDashing() then return true end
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
    if isUltHoldSuppressed and isUltHoldSuppressed() then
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
    local now = os.clock()
    lastPunchAttempt = now
    lastScriptPunchFireClock = now
    pcall(function()
        TryPunch:Fire()
    end)
end

local function canExecuteDodge()
    if isUltHoldSuppressed and isUltHoldSuppressed() then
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

-- Spam M1 Chain (max-speed triple-phase engine spam on Hold-Press >= 0.13s across Android Light UI, PC Mouse, and Controller)
local function clearSpamStepConns()
    for _, key in ipairs({ "SpamStep1", "SpamStep2", "SpamStep3" }) do
        if Connections[key] then
            pcall(function() Connections[key]:Disconnect() end)
            Connections[key] = nil
        end
    end
end

local function stopPerfectPunchChain()
    isHoldingM1 = false
    heldTouchInput = nil
    heldHardwareInput = nil
    punchLoopGeneration = punchLoopGeneration + 1
    clearSpamStepConns()
    if cancelHoldArmThread then
        cancelHoldArmThread()
    end
end

local function isPunchHoldInputDead()
    if heldTouchInput then
        local st = heldTouchInput.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            return true
        end
    end
    if heldHardwareInput then
        local st = heldHardwareInput.UserInputState
        if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
            return true
        end
    end
    return false
end

local function canPerfectPunchNow()
    if isPunchHoldInputDead() then
        stopPerfectPunchChain()
        return false
    end
    if not isRunning or not Config.PerfectPunch or not isHoldingM1 or isMenuOpen then
        return false
    end
    if isUltHoldSuppressed and isUltHoldSuppressed() then
        return false
    end
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then
        return false
    end
    if isLocalPlayerStunned() or isLocalPlayerDashing() then return false end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then return false end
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
    if chainDelaySec > 0 then
        local now = os.clock()
        if (now - lastSpamClock) < chainDelaySec then
            return
        end
        lastSpamClock = now
    end
    fireM1Punch()
end

local function startPerfectPunchLoop()
    punchLoopGeneration = punchLoopGeneration + 1
    local gen = punchLoopGeneration
    clearSpamStepConns()

    local function stepPunch()
        if gen ~= punchLoopGeneration or not isRunning or not isHoldingM1 or not Config.PerfectPunch then
            clearSpamStepConns()
            return
        end
        tryChainPunch()
    end

    trackConn("SpamStep1", RunService.RenderStepped:Connect(stepPunch))
    trackConn("SpamStep2", RunService.Stepped:Connect(stepPunch))
    trackConn("SpamStep3", RunService.Heartbeat:Connect(stepPunch))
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
local TELEGRAPH = {
    M1    = Color3.fromRGB(255, 225, 50),
    M2    = Color3.fromRGB(255, 145, 30),
    Hold  = Color3.fromRGB(255, 255, 190),
    Ult   = Color3.fromRGB(190, 70, 255),
    Feint = Color3.fromRGB(70, 170, 255),
}

local rangeCircle = Instance.new("CylinderHandleAdornment")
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

local function getHorizontalDistance(posA, posB)
    local dx = posA.X - posB.X
    local dz = posA.Z - posB.Z
    return math.sqrt(dx * dx + dz * dz)
end

local updateRangeCircleColor, flashAttackTelegraph, setupRangeCircleAdornee, syncRangeCircleGeometry, isTelegraphActive, cancelTelegraphThread
do
    local COLOR_RANGE_IN      = Color3.fromRGB(50, 255, 100)
    local COLOR_RANGE_OUT     = Color3.fromRGB(255, 50, 50)
    local RING_HALF_THICK     = 0.11
    local RING_FLOOR_OFFSET   = 0.03
    local RING_FALLBACK_DROP  = 2.97
    local RING_FLAT_ROT       = CFrame.Angles(math.rad(90), 0, 0)
    local RAY_DOWN_VEC        = Vector3.new(0, -10, 0)

    local telegraphUntil = 0
    local telegraphResetThread = nil
    local floorRayParams = RaycastParams.new()
    floorRayParams.FilterType = Enum.RaycastFilterType.Exclude
    floorRayParams.IgnoreWater = true
    local lastFilterChar = nil
    local lastFilterOpp = nil

    syncRangeCircleGeometry = function(radiusOverride)
        local r = math.max(0.5, tonumber(radiusOverride) or Config.AutoDodgeDistance)
        rangeCircle.Radius = r + RING_HALF_THICK
        rangeCircle.InnerRadius = math.max(0.05, r - RING_HALF_THICK)
    end

    local function computeFloorY()
        if not myHrp or not myHrp.Parent then return 0 end
        local rootY = myHrp.Position.Y

        if lastFilterChar ~= myChar or lastFilterOpp ~= cachedOpponent then
            lastFilterChar = myChar
            lastFilterOpp = cachedOpponent
            local ignoreList = {}
            if myChar then table.insert(ignoreList, myChar) end
            if cachedOpponent then table.insert(ignoreList, cachedOpponent) end
            floorRayParams.FilterDescendantsInstances = ignoreList
        end

        local hit = Workspace:Raycast(myHrp.Position, RAY_DOWN_VEC, floorRayParams)
        if hit then
            local drop = rootY - hit.Position.Y
            if drop >= 1.2 and drop <= 6.5 then
                return hit.Position.Y + RING_FLOOR_OFFSET
            end
        end

        if not myHum or not myHum.Parent then
            myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
        end
        if myHum then
            local legExtra = 0
            if myHum.RigType == Enum.HumanoidRigType.R6 then
                local leftLeg = myChar and myChar:FindFirstChild("Left Leg")
                legExtra = (leftLeg and leftLeg.Size.Y) or 2.0
            end
            local drop = math.clamp(myHum.HipHeight + (myHrp.Size.Y * 0.5) + legExtra - RING_FLOOR_OFFSET, 1.0, 8.0)
            return rootY - drop
        end

        return rootY - RING_FALLBACK_DROP
    end

    local function updateRangeCircleTransform()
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

    isTelegraphActive = function()
        return os.clock() < telegraphUntil
    end

    cancelTelegraphThread = function()
        if telegraphResetThread then
            pcall(task.cancel, telegraphResetThread)
            telegraphResetThread = nil
        end
    end

    updateRangeCircleColor = function(currentDist)
        if not Config.ShowRangeCircle or not myHrp or not myHrp.Parent or not cachedOpponent then
            if rangeCircle.Visible then
                rangeCircle.Visible = false
            end
            return
        end
        updateRangeCircleTransform()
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

    flashAttackTelegraph = function(color, duration)
        if not Config.ShowRangeCircle or not Config.AttackTelegraph or not myHrp or not myHrp.Parent then
            return
        end
        telegraphUntil = os.clock() + duration
        updateRangeCircleTransform()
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

    setupRangeCircleAdornee = function()
        syncRangeCircleGeometry(Config.AutoDodgeDistance)
        if myHrp and myHrp.Parent then
            updateRangeCircleTransform()
        end
    end
    setupRangeCircleAdornee()

    trackConn("RangeCircleFrame", RunService.RenderStepped:Connect(function()
        if not isRunning or not Config.ShowRangeCircle then
            if rangeCircle.Visible then
                rangeCircle.Visible = false
            end
            return
        end
        if not myHrp or not myHrp.Parent then
            myChar = LocalPlayer.Character
            myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
            myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
        end
        if not myHrp or not myHrp.Parent or not cachedOpponent or not cachedOpponent.Parent then
            if rangeCircle.Visible and not isTelegraphActive() then
                rangeCircle.Visible = false
            end
            return
        end
        if not cachedOppHrp or not cachedOppHrp.Parent then
            cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
        end
        local dist = cachedOppHrp and cachedOppHrp.Parent
            and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position)
            or nil
        updateRangeCircleColor(dist)
    end))
end

-- Slip-Dash Execution (keeps spoof alive briefly for Deferred SignalBehavior)
local performDirectionalDodge
do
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

    local function detectOpponentAttackHand(opponentCharacter)
        if not opponentCharacter then return nil end
        for _, attrName in ipairs({ "AttackingHand", "PunchHand", "Hand" }) do
            local v = opponentCharacter:GetAttribute(attrName)
            if v ~= nil then
                return tostring(v):lower()
            end
        end
        local oppState = States:FindFirstChild(opponentCharacter.Name)
        local oppOcc = oppState and oppState:FindFirstChild("Occupied")
        if oppOcc then
            local handVal = oppOcc:FindFirstChild("AttackingHand")
            if handVal and handVal.Value ~= nil then
                return tostring(handVal.Value):lower()
            end
        end
        local oppHum = opponentCharacter:FindFirstChildOfClass("Humanoid")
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

    performDirectionalDodge = function(opponentCharacter)
        local slipDir = "Right"

        if Config.DirectionalDodge then
            local handLower = detectOpponentAttackHand(opponentCharacter)
            if handLower and string.find(handLower, "left", 1, true) then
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

-- Zero-Edge Ability Energy Refill (stays idle while > 1; refills to 100% cleanly at <= 0.01 without locking)
local cleanupAbilityWatcher, syncAbilityWatcher
do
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

    cleanupAbilityWatcher = function()
        cancelAbilityVerify()
        if abilityChangedConn then
            pcall(function() abilityChangedConn:Disconnect() end)
            abilityChangedConn = nil
        end
        if abilityDestroyConn then
            pcall(function() abilityDestroyConn:Disconnect() end)
            abilityDestroyConn = nil
        end
        abilityWatchInst = nil
        lastSelfWriteClock = 0
    end

    local function getTargetAbilityMax(inst)
        local maxObj = (CharacterData and CharacterData:FindFirstChild("MaxAbilityEnergy"))
            or (PlayerData and PlayerData:FindFirstChild("MaxAbilityEnergy"))
        local maxNum = maxObj and tonumber(maxObj.Value)
        if maxNum and maxNum > 1 then
            return maxNum
        end
        local attrMax = inst and inst:GetAttribute("Max")
        if type(attrMax) == "number" and attrMax > 1 then
            return attrMax
        end
        return 100
    end

    local scheduleAbilityVerify

    local function refillAbilityOnce(inst)
        if not isRunning or not Config.InfiniteAbility then return false end
        if not inst or not inst.Parent or inst ~= abilityWatchInst then return false end

        local cur = tonumber(inst.Value)
        if cur and cur > ABILITY_ZERO_THRESHOLD then
            return true
        end

        local targetMax = getTargetAbilityMax(inst)
        local now = os.clock()
        lastSelfWriteClock = now
        lastAbilityRefillClock = now
        pcall(function()
            inst.Value = targetMax
        end)
        return (tonumber(inst.Value) or 0) > ABILITY_ZERO_THRESHOLD
    end

    scheduleAbilityVerify = function(inst, delaySec, attempt)
        cancelAbilityVerify()
        if not isRunning or not Config.InfiniteAbility then return end
        if not inst or not inst.Parent or inst ~= abilityWatchInst then return end

        local pass = tonumber(attempt) or 1
        abilityVerifyThread = task.delay(delaySec or ABILITY_VERIFY_INTERVAL_SEC, function()
            abilityVerifyThread = nil
            if not isRunning or not Config.InfiniteAbility or inst ~= abilityWatchInst or not inst.Parent then
                return
            end
            local cur = tonumber(inst.Value)
            if cur and cur > 1 then
                return
            end
            refillAbilityOnce(inst)
            local afterVal = tonumber(inst.Value)
            if not afterVal or afterVal <= 1 then
                local nextWait = (pass >= ABILITY_MAX_VERIFY_PASSES) and 0.45 or math.min(0.35, ABILITY_VERIFY_INTERVAL_SEC + (pass - 1) * 0.04)
                scheduleAbilityVerify(inst, nextWait, pass + 1)
            end
        end)
    end

    syncAbilityWatcher = function(abilityObj)
        if not Config.InfiniteAbility or not abilityObj or not abilityObj.Parent then
            cleanupAbilityWatcher()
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

        cleanupAbilityWatcher()
        abilityWatchInst = abilityObj

        local initVal = tonumber(abilityObj.Value)
        if initVal and initVal <= ABILITY_ZERO_THRESHOLD then
            refillAbilityOnce(abilityObj)
            scheduleAbilityVerify(abilityObj, ABILITY_VERIFY_INTERVAL_SEC, 1)
        end

        abilityChangedConn = abilityObj.Changed:Connect(function(rawVal)
            if not isRunning or not Config.InfiniteAbility or abilityWatchInst ~= abilityObj then return end

            local newNum = tonumber(rawVal)
            if not newNum then return end

            local now = os.clock()
            if newNum > 1 then
                if (now - lastSelfWriteClock) >= 0.06 then
                    cancelAbilityVerify()
                end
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
            if abilityWatchInst == abilityObj then
                cleanupAbilityWatcher()
            end
        end)
    end

    syncCurrentAbilityWatcher = function()
        if not Config.InfiniteAbility then
            cleanupAbilityWatcher()
            return
        end
        local abilityObj = (CharacterData and CharacterData:FindFirstChild("AbilityEnergy"))
            or (PlayerData and PlayerData:FindFirstChild("AbilityEnergy"))
            or (Occupied and Occupied:FindFirstChild("AbilityEnergy"))
        syncAbilityWatcher(abilityObj)
    end
end

-- Event-Driven Camera Override (zero per-frame polling, zero FOV jitter)
local applyCameraSettings, setCameraFOVDirect, setCameraZoomDirect, resetCameraOnUnload
do
    local settingFOV = false
    local settingZoom = false

    local function bindCameraSignals(cam)
        if Connections.FOVLock then
            Connections.FOVLock:Disconnect()
            Connections.FOVLock = nil
        end
        if not cam then return end
        trackConn("FOVLock", cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
            if not isRunning or settingFOV or not Config.EnableFOV then return end
            if cam.FieldOfView ~= Config.FieldOfView then
                settingFOV = true
                cam.FieldOfView = Config.FieldOfView
                settingFOV = false
            end
        end))
    end

    setCameraFOVDirect = function(v)
        local cam = Workspace.CurrentCamera
        if cam then
            CurrentCamera = cam
            settingFOV = true
            cam.FieldOfView = v
            settingFOV = false
        end
    end

    setCameraZoomDirect = function(v)
        if LocalPlayer then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = v
            settingZoom = false
        end
    end

    applyCameraSettings = function()
        pcall(function()
            CurrentCamera = Workspace.CurrentCamera
            if CurrentCamera then
                bindCameraSignals(CurrentCamera)
                if Config.EnableFOV and CurrentCamera.FieldOfView ~= Config.FieldOfView then
                    settingFOV = true
                    CurrentCamera.FieldOfView = Config.FieldOfView
                    settingFOV = false
                elseif not Config.EnableFOV and CurrentCamera.FieldOfView ~= 70 then
                    settingFOV = true
                    CurrentCamera.FieldOfView = 70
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

    resetCameraOnUnload = function()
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
        CurrentCamera = Workspace.CurrentCamera
        applyCameraSettings()
    end))

    trackConn("ZoomLock", LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(function()
        if not isRunning or settingZoom then return end
        if LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
            settingZoom = false
        end
    end))

    applyCameraSettings()
end

-- =============================================================================
-- CASCADE UI CATEGORIES, TABS, DASHBOARD CARDS & LIVE TELEMETRY
-- =============================================================================
local Tabs = {}

do
    local OverviewCategory = Cascade.Components.Section(Window, {
        Title = "Overview",
        Disclosure = false,
    })
    Tabs.Dashboard = OverviewCategory:Tab({
        Title = "Dashboard",
        Icon = Icon("chartLineUptrendXyaxis", "chartBarFill"),
        Selected = true,
    })

    local UBGCategory = Cascade.Components.Section(Window, {
        Title = "Combat",
        Disclosure = false,
    })
    Tabs.Combat  = UBGCategory:Tab({ Title = "Combat",  Icon = Icon("shieldFill", "boltFill") })
    Tabs.Timing  = UBGCategory:Tab({ Title = "Timing",  Icon = Icon("timer", "gaugeWithNeedle") })
    Tabs.Visuals = UBGCategory:Tab({ Title = "Visuals", Icon = Icon("eyeFill", "eye") })
    Tabs.Blatant = UBGCategory:Tab({ Title = "Blatant", Icon = Icon("flameFill", "sparkles") })

    local ConfigCategory = Cascade.Components.Section(Window, {
        Title = "System",
        Disclosure = false,
    })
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
                if st.Title then
                    st.Title.Size = UDim2.new(1, -28, 0, 20)
                end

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
end

do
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
        badge.Position = UDim2.fromOffset(0, 0)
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
        if LblDashPingSub then LblDashPingSub.Text = "M2 0.46s" end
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

    updateTelemetryUI = function()
        refreshPingCache()

        if not myHrp or not myHrp.Parent then
            myChar = LocalPlayer.Character
            myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
            myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
        end

        local currentDist = nil
        local oppStyleName = "N/A"
        if cachedOpponent then
            if not cachedOppHrp or not cachedOppHrp.Parent then
                cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
            end
            if cachedOppHrp and myHrp then
                currentDist = getHorizontalDistance(myHrp.Position, cachedOppHrp.Position)
            end
            updateRangeCircleColor(currentDist)
            oppStyleName = syncOpponentStyle()
        elseif rangeCircle.Visible and not isTelegraphActive() then
            rangeCircle.Visible = false
        end

        if not isMenuOpen then return end

        setLbl("clk", HeaderClockLbl, formatSessionClock(os.clock() - sessionStartClock))

        local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
        local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
        local pingText = Config.PingAdaptive
            and string.format("%dms (%+dms)", roundedPing, -pingOffsetMs)
            or string.format("%dms (Static)", roundedPing)
        local m2Eff = getEffectiveDelay(Config.M2Delay, true)

        setLbl("dd", LblDashDodges, tostring(sessionDodges))
        setLbl("dds", LblDashDodgesSub, string.format("+%d this session", sessionDodges))
        setLbl("dp", LblDashPing, string.format("%dms", roundedPing))
        setLbl("dps", LblDashPingSub, string.format("M2 %.2fs • %s", m2Eff, Config.PingAdaptive and "Adaptive" or "Static"))
        setLbl("df", LblDashFeints, tostring(sessionFeints))

        local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
        local staminaPct = getStaminaPercent()
        local staminaText = staminaPct and string.format("%.0f%%", staminaPct) or "N/A"
        local guardText = (cachedBlockObj and cachedBlockObj.Parent)
            and string.format(" | Guard %.0f", tonumber(cachedBlockObj.Value) or 0)
            or ""
        local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"

        if not cachedOpponent then
            setLbl("dr", LblDashDist, "--")
            setLbl("drs", LblDashDistSub, string.format("%d M2s • Out of Range", sessionHeavies))
            setLbl("opp", LblOpponent, '<font color="#34D399">●</font> Idle — Waiting')
            setLbl("dist", LblDistance, "Out of Range")
            setLbl("sty", LblStyles, myStyleName .. " / N/A")
            setLbl("net", LblNetwork, string.format("%s | M2 %.2fs", pingText, m2Eff))
            setLbl("st", LblState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
            return
        end

        local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
        local gateFlag = (currentDist and currentDist <= Config.AutoDodgeDistance) and "IN" or "OUT"
        local distMain = roundedDist and string.format("%.1f st", roundedDist) or "--"
        local distSub  = string.format("%d M2s • Gate %s", sessionHeavies, gateFlag)
        local distText = roundedDist and string.format("%.1f studs (%s)", roundedDist, gateFlag) or "Out of Range"

        local myShort = (StylesModule[myStyleName] and StylesModule[myStyleName].ShortName) or myStyleName
        local oppShort = (StylesModule[oppStyleName] and StylesModule[oppStyleName].ShortName) or oppStyleName

        setLbl("dr", LblDashDist, distMain)
        setLbl("drs", LblDashDistSub, distSub)
        setLbl("opp", LblOpponent, '<font color="#EF4444">●</font> Fighting — ' .. escapeRichText(cachedOppName))
        setLbl("dist", LblDistance, distText)
        setLbl("sty", LblStyles, string.format("%s (%s) / %s (%s)", myStyleName, myShort, oppStyleName, oppShort))
        setLbl("net", LblNetwork, string.format("%s | M2 %.2fs", pingText, m2Eff))
        setLbl("st", LblState, string.format("%s%s | Rev: %s", staminaText, guardText, reverseStatus))
    end

    task.spawn(function()
        while isRunning and ENV.LOADED_RZOUBG do
            pcall(updateTelemetryUI)
            task.wait(0.75)
        end
    end)
end

-- =============================================================================
-- FEATURE TABS: COMBAT, TIMING, VISUALS, BLATANT, SETTINGS
-- =============================================================================
do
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
                if Config.AutoSave then scheduleSaveConfig() end
            end,
        })
        ControlSyncList[configKey] = {
            Set = function(val)
                pcall(function() ctrl.Value = val and true or false end)
            end,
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
                pcall(function()
                    stack.Title = string.format("%s (" .. fmt .. ")", baseTitle, clamped)
                end)
                if onChanged then onChanged(clamped) end
                if Config.AutoSave then scheduleSaveConfig() end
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
        Subtitle = "Core evasion, counter-punch, and M1 chain systems.",
    }):Form()

    addToggle(CombatForm, "Auto Dodge", "Automatically slip-dashes incoming light, heavy & ultimate attacks.", "AutoDodge")
    addToggle(CombatForm, "Directional Dodge", "Slips opposite to the opponent's attacking fist.", "DirectionalDodge")
    addToggle(CombatForm, "Anti-Feint", "Cancels pending dodge and counters enemy feints with M1.", "AntiFeint")
    addToggle(CombatForm, "Auto Counter M2", "Throws a fast M1 counter on non-ultimate heavy startup.", "AutoCounter")
    addToggle(CombatForm, "Spam M1 Chain", "Press & hold Light (Mobile) or M1 (PC/Controller) to spam punches.", "PerfectPunch", function(v)
        if not v then stopPerfectPunchChain() end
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
        syncRangeCircleGeometry(v)
        updateRangeCircleColor()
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
    addSlider(DelaysForm, "Spam M1 Delay", "Interval between spammed M1 punches (0.0 - 1.0 ms).", 0.0, 1.0, 0.1, "%.1fms", "PerfectPunchDelayMs")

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
        syncRangeCircleGeometry(dodgeDist)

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
        if not v then
            rangeCircle.Visible = false
        else
            updateRangeCircleColor()
        end
    end)
    addToggle(RingForm, "Attack Telegraph Flash", "Yellow M1 | Orange M2 | Pale Hold | Purple Ult | Blue Feint.", "AttackTelegraph")

    local CameraForm = Tabs.Visuals:PageSection({
        Title = "POV & Camera Controls",
        Subtitle = "Event-driven FOV & zoom lock without frame jitter.",
    }):Form()

    addToggle(CameraForm, "Lock Field of View", "Prevents game dashes/ults from resetting your camera FOV.", "EnableFOV", function()
        applyCameraSettings()
    end)
    addSlider(CameraForm, "Field of View", "Camera viewing angle (30 - 120).", 30, 120, 1, "%.0f", "FieldOfView", function(v)
        if Config.EnableFOV then
            setCameraFOVDirect(v)
        end
    end)
    addSlider(CameraForm, "Camera Zoom Distance", "Max camera zoom distance (10 - 120 studs).", 10, 120, 1, "%.0f", "CameraDistance", function(v)
        setCameraZoomDirect(v)
    end)

    -- TAB 4: BLATANT
    local BlatantForm = Tabs.Blatant:PageSection({
        Title = "Combat Overrides",
        Subtitle = "Direct local state locks and style automation.",
    }):Form()

    addToggle(BlatantForm, "No Reverse Inputs", "Locks ReverseInputs to false to negate Trickster flips.", "NoReverseInputs", function(v)
        if Occupied and Occupied:FindFirstChild("ReverseInputs") then
            setPropertyLock(Occupied.ReverseInputs, v and false or nil)
        end
    end)

    addToggle(BlatantForm, "Ghost Ability Counter", "Fires Ghost special push automatically during enemy attacks.", "GhostAbilityCounter", function(v)
        if v and cachedMyStyleLower ~= "ghost" then
            notifyUser("Ghost Ability", "Equip Ghost style for this feature.")
        end
    end)

    addToggle(BlatantForm, "Infinite Ability Energy", "Immediately refills AbilityEnergy to 100% once when it hits 0.", "InfiniteAbility", function()
        syncCurrentAbilityWatcher()
    end)

    -- TAB 5: SETTINGS
    local ConfigForm = Tabs.Settings:PageSection({
        Title = "Configuration & Preferences",
        Subtitle = "Persistent JSON config saved to RZOHub/ubg_config.json.",
    }):Form()

    addToggle(ConfigForm, "Auto-Save Settings", "Automatically saves toggles and sliders when changed.", "AutoSave")
    addToggle(ConfigForm, "Enable Notifications", "Show toast alerts for preset and config actions.", "EnableNotifications")

    addButton(ConfigForm, "Save Settings Now", "Writes current settings to disk immediately.", "Save", function()
        saveConfigToDisk()
        notifyUser("Config Saved", "All settings saved to disk.")
    end)

    addButton(ConfigForm, "Load Saved Settings", "Restores configuration from RZOHub/ubg_config.json.", "Load", function()
        if loadConfigFromDisk() then
            syncRangeCircleGeometry(Config.AutoDodgeDistance)
            for key, handle in pairs(ControlSyncList) do
                if Config[key] ~= nil and handle and handle.Set then
                    handle.Set(Config[key])
                end
            end
            if Occupied and Occupied:FindFirstChild("ReverseInputs") then
                setPropertyLock(Occupied.ReverseInputs, Config.NoReverseInputs and false or nil)
            end
            syncCurrentAbilityWatcher()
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
            notifyUser("Config Loaded", "Loaded saved preferences.")
        else
            notifyUser("No Config", "No saved configuration file found.")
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
        setFloatingIconVisible(v)
    end)

    local HotkeyRow = LifecycleForm:Row()
    HotkeyRow:Left():TitleStack({ Title = "Menu Toggle Key", Subtitle = "Press to show or hide the UI (default K)." })
    local menuKeyCtrl = HotkeyRow:Right():KeybindField({
        Value = currentToggleKey,
        ValueChanged = function(_, newKey)
            if typeof(newKey) == "EnumItem" then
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
end

-- =============================================================================
-- PLAYER STATE BINDER & CHARACTER WATCHERS
-- =============================================================================
local function bindPlayerState(stateFolder)
    if not stateFolder then return end
    myState = stateFolder

    for _, key in ipairs({ "ReverseInputs", "LockedOn", "MyStyle", "OccupiedAdded", "CharDataAdded", "StateParts", "AttackingEnd", "StunWatch", "HitstunWatch", "RagdollWatch", "DashWatch" }) do
        if Connections[key] then
            pcall(function() Connections[key]:Disconnect() end)
            Connections[key] = nil
        end
    end
    for key in pairs(Connections) do
        if type(key) == "string" and key:sub(1, 9) == "LocalUlt_" then
            pcall(function() Connections[key]:Disconnect() end)
            Connections[key] = nil
        end
    end

    local LOCAL_ULT_FLAG_NAMES = {
        Ult = true,
        Ultimate = true,
        UsingUlt = true,
        UsingUltimate = true,
        InUlt = true,
        InUltimate = true,
        UltActive = true,
        CounterUlt = true,
        WhiteAshUlt = true,
    }

    local function bindHitCancelWatcher(connKey, child)
        if child.Value == true and onLocalPlayerGotHit then
            onLocalPlayerGotHit()
        end
        trackConn(connKey, child.Changed:Connect(function(isHit)
            if isHit == true and onLocalPlayerGotHit then
                onLocalPlayerGotHit()
            end
        end))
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
            bindHitCancelWatcher("StunWatch", child)
        elseif child.Name == "Hitstun" or child.Name == "Staggered" or child.Name == "Stun" then
            cachedHitstunObj = child
            bindHitCancelWatcher("HitstunWatch", child)
        elseif child.Name == "Ragdolled" then
            cachedRagdollObj = child
            bindHitCancelWatcher("RagdollWatch", child)
        elseif child.Name == "Dashing" then
            cachedDashingObj = child
            trackConn("DashWatch", child.Changed:Connect(function(isDash)
                if isDash == true and onLocalUltStateFlag then
                    onLocalUltStateFlag(false, "dashing")
                end
            end))
        elseif LOCAL_ULT_FLAG_NAMES[child.Name] and child:IsA("BoolValue") then
            if onLocalUltStateFlag then
                onLocalUltStateFlag(child.Value == true, "flag")
            end
            trackConn("LocalUlt_" .. child.Name, child.Changed:Connect(function(val)
                if onLocalUltStateFlag then
                    onLocalUltStateFlag(val == true, "flag")
                end
            end))
        elseif child.Name == "Attacking" then
            cachedAttackingObj = child
            trackConn("AttackingEnd", child.Changed:Connect(function(isAttacking)
                if isAttacking then
                    local now = os.clock()
                    if Config.PerfectPunch
                        and not isMenuOpen
                        and (now - lastScriptPunchFireClock) >= 0.14
                        and not isHoldingM2
                        and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC
                        and not (myChar and myChar:GetAttribute("HoldingHeavy") == true)
                        and not (Occupied and Occupied:FindFirstChild("HoldingHeavy") and Occupied.HoldingHeavy.Value == true)
                    then
                        lastManualM1Clock = now
                        if tryStartMobileM1Hold then
                            tryStartMobileM1Hold()
                        end
                    end
                elseif isHoldingM1 and Config.PerfectPunch then
                    tryChainPunch()
                end
            end))
        elseif child.Name == "Blocking" then
            cachedBlockingObj = child
        elseif child.Name == "AbilityEnergy" then
            syncCurrentAbilityWatcher()
        end
    end

    local function bindCharDataChild(child)
        if child.Name == "Stamina" or child.Name == "CurrentStamina" or child.Name == "Energy" then
            cachedStaminaObj = child
        elseif child.Name == "BlockHealth" or child.Name == "Guard" or child.Name == "Block" or child.Name == "Shield" then
            cachedBlockObj = child
        elseif child.Name == "AbilityEnergy" then
            syncCurrentAbilityWatcher()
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
        if folder:FindFirstChild("AbilityEnergy") then
            syncCurrentAbilityWatcher()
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
    cachedHitstunObj = nil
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
    syncCurrentAbilityWatcher()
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

local function bindCharacterHealthWatcher(char)
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 3)
    if not hum then return end
    myHum = hum
    local lastHp = hum.Health
    trackConn("CharHealth", hum.HealthChanged:Connect(function(newHp)
        if newHp < (lastHp - 0.05) and onLocalPlayerGotHit then
            onLocalPlayerGotHit()
        end
        lastHp = newHp
    end))
    local animator = hum:FindFirstChildOfClass("Animator") or hum
    if animator and animator.AnimationPlayed then
        trackConn("LocalUltAnim", animator.AnimationPlayed:Connect(function(track)
            if bindLocalUltTrack then
                bindLocalUltTrack(track)
            end
        end))
    end
end
bindCharacterHealthWatcher(myChar)

trackConn("CharAdded", LocalPlayer.CharacterAdded:Connect(function(char)
    if cancelPendingDodge then cancelPendingDodge() end
    if cancelPendingFeintCounter then cancelPendingFeintCounter() end
    if onLocalUltStateFlag then onLocalUltStateFlag(false, "respawn") end
    stopPerfectPunchChain()
    isHoldingM2 = false
    lastManualM1Clock = 0
    lastManualM2Clock = 0
    lastSpamClock = 0
    myChar = char
    myHrp = char:WaitForChild("HumanoidRootPart", 5)
    myHum = char:FindFirstChildOfClass("Humanoid")
    bindCharacterHealthWatcher(char)
    setupRangeCircleAdornee()
    applyCameraSettings()
    syncCurrentAbilityWatcher()
end))

-- =============================================================================
-- SPAM M1 HOLD-CHAIN (ANDROID TOUCH / LIGHT UI, PC MOUSE, HARDWARE CONTROLLER)
-- =============================================================================
(function()
    local HOLD_TO_SPAM_DELAY_SEC = 0.13
    local MOBILE_TOUCH_LATCH_WINDOW_SEC = 2.00

    local activeTouches = {}
    local activeGamepadInputs = {}
    local heldHeavyTouchInput = nil
    local pendingArmTouchInput = nil
    local holdArmThread = nil
    local holdArmGen = 0
    local hookedUiButtons = setmetatable({}, { __mode = "k" })

    cancelHoldArmThread = function()
        holdArmGen = holdArmGen + 1
        pendingArmTouchInput = nil
        if holdArmThread then
            pcall(task.cancel, holdArmThread)
            holdArmThread = nil
        end
    end

    local function isTouchLikeOrClick(input)
        local ut = input and input.UserInputType
        return ut == Enum.UserInputType.Touch
            or ut == Enum.UserInputType.MouseButton1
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

    local function classifyTouchGuiAtPos(pos)
        local ok, playerGui = pcall(function()
            return LocalPlayer:FindFirstChildOfClass("PlayerGui")
        end)
        if not ok or not playerGui then
            return false, false, false
        end

        local okObjs, objs = pcall(function()
            return playerGui:GetGuiObjectsAtPosition(pos.X, pos.Y)
        end)
        if not okObjs or type(objs) ~= "table" then
            return false, false, false
        end

        local foundLight = false
        for _, guiObj in ipairs(objs) do
            local role = classifyGuiObject(guiObj, playerGui, guiObj:IsA("GuiButton"))
            if role == "ignored" then
                return true, false, false
            elseif role == "heavy" then
                return true, false, true
            elseif role == "light" then
                foundLight = true
            end
        end
        return false, foundLight, false
    end

    local function activateSpamNow(touchInput, hwInput)
        if not isRunning or not Config.PerfectPunch or isMenuOpen then return end
        local now = os.clock()
        if isHoldingM2 or (now - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return end

        if touchInput then
            local st = touchInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                return
            end
            heldTouchInput = touchInput
            heldHardwareInput = nil
        elseif hwInput then
            local st = hwInput.UserInputState
            if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
                return
            end
            heldTouchInput = nil
            heldHardwareInput = hwInput
        else
            heldTouchInput = nil
            heldHardwareInput = nil
        end

        if isPunchHoldInputDead() then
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

    local function armHoldToSpam(touchInput, hwInput, remainingWaitSec)
        if not isRunning or not Config.PerfectPunch or isMenuOpen or isHoldingM1 then return end
        local now = os.clock()
        if isHoldingM2 or (now - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return end

        local waitSec = tonumber(remainingWaitSec) or HOLD_TO_SPAM_DELAY_SEC
        if waitSec <= 0.01 then
            activateSpamNow(touchInput, hwInput)
            return
        end

        cancelHoldArmThread()
        pendingArmTouchInput = touchInput
        local armToken = holdArmGen
        holdArmThread = task.delay(waitSec, function()
            holdArmThread = nil
            pendingArmTouchInput = nil
            if armToken ~= holdArmGen or not isRunning or not Config.PerfectPunch or isMenuOpen then
                return
            end
            if touchInput and not activeTouches[touchInput] then
                return
            end
            activateSpamNow(touchInput, hwInput)
        end)
    end

    local function findBestHeldTouch(now)
        local bestInput = nil
        local bestClock = -1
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
        local bestInput = nil
        local bestClock = -1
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

    tryStartMobileM1Hold = function(explicitTouch)
        if not isRunning or not Config.PerfectPunch or isMenuOpen then return end
        local now = os.clock()
        if isHoldingM2 or (now - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then return end

        if explicitTouch then
            local info = activeTouches[explicitTouch]
            local heldSec = info and (now - info.start) or 0
            local rem = math.max(0, HOLD_TO_SPAM_DELAY_SEC - heldSec)
            armHoldToSpam(explicitTouch, nil, rem)
            return
        end

        if heldTouchInput and activeTouches[heldTouchInput] then
            if isHoldingM1 then return end
            local info = activeTouches[heldTouchInput]
            armHoldToSpam(heldTouchInput, nil, math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - info.start)))
            return
        end

        local bestTouch, touchClk = findBestHeldTouch(now)
        if bestTouch then
            local rem = math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - touchClk))
            armHoldToSpam(bestTouch, nil, rem)
            return
        end

        local bestGp, gpClk = findBestGamepadInput(now)
        if bestGp then
            local rem = math.max(0, HOLD_TO_SPAM_DELAY_SEC - (now - gpClk))
            armHoldToSpam(nil, bestGp, rem)
        end
    end

    local function bindMobileCombatButton(btn)
        if not btn or hookedUiButtons[btn] or not btn:IsA("GuiButton") then return end
        local role = classifyGuiObject(btn, LocalPlayer:FindFirstChildOfClass("PlayerGui"), true)
        if role ~= "light" and role ~= "heavy" then return end
        hookedUiButtons[btn] = true

        trackConn(nil, btn.InputBegan:Connect(function(input)
            if not isRunning or isMenuOpen or not isTouchLikeOrClick(input) then return end
            local now = os.clock()
            if role == "heavy" then
                heldHeavyTouchInput = input
                isHoldingM2 = true
                lastManualM2Clock = now
                stopPerfectPunchChain()
                return
            end
            if input.UserInputType == Enum.UserInputType.Touch then
                activeTouches[input] = { start = now, ignored = false, isLightBtn = true, armed = true }
                lastManualM1Clock = now
                lastPunchAttempt = now
                if Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
                    armHoldToSpam(input, nil, HOLD_TO_SPAM_DELAY_SEC)
                end
            elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
                lastManualM1Clock = now
                lastPunchAttempt = now
                if Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
                    armHoldToSpam(nil, input, HOLD_TO_SPAM_DELAY_SEC)
                end
            end
        end))
    end

    do
        local okPg, pg = pcall(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5) end)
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

    local function releaseTouchInput(input)
        activeTouches[input] = nil
        if heldHeavyTouchInput == input then
            heldHeavyTouchInput = nil
            isHoldingM2 = false
        end
        if heldTouchInput == input then
            stopPerfectPunchChain()
        elseif pendingArmTouchInput == input or (holdArmThread and next(activeTouches) == nil) then
            cancelHoldArmThread()
        end
    end

    local function isGamepadType(ut)
        return ut == Enum.UserInputType.Gamepad1
            or ut == Enum.UserInputType.Gamepad2
            or ut == Enum.UserInputType.Gamepad3
            or ut == Enum.UserInputType.Gamepad4
    end

    trackConn("PerfectPunchBegan", UserInputService.InputBegan:Connect(function(input, gp)
        if not isRunning then return end
        local now = os.clock()

        if input.UserInputType == Enum.UserInputType.Touch then
            if isMenuOpen then return end
            local existing = activeTouches[input]
            if existing and existing.armed then
                return
            end
            local ignored, isLightBtn, isHeavyBtn = classifyTouchGuiAtPos(input.Position)
            if isHeavyBtn then
                activeTouches[input] = { start = now, ignored = true }
                heldHeavyTouchInput = input
                isHoldingM2 = true
                lastManualM2Clock = now
                stopPerfectPunchChain()
                return
            end
            if not existing then
                activeTouches[input] = { start = now, ignored = ignored, isLightBtn = isLightBtn }
            end
            if not ignored and isLightBtn and Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
                activeTouches[input].armed = true
                lastManualM1Clock = now
                lastPunchAttempt = now
                armHoldToSpam(input, nil, HOLD_TO_SPAM_DELAY_SEC)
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
            if Config.PerfectPunch and not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
                armHoldToSpam(nil, input, HOLD_TO_SPAM_DELAY_SEC)
            end
            return
        end
        if isGamepadType(input.UserInputType) then
            activeGamepadInputs[input] = now
        end
    end))

    if TryPunch and TryPunch.Event then
        trackConn("MobileTryPunch", TryPunch.Event:Connect(function()
            if not isRunning or not Config.PerfectPunch or isMenuOpen then return end
            local now = os.clock()
            if (now - lastScriptPunchFireClock) < 0.06 then return end
            lastManualM1Clock = now
            lastPunchAttempt = now
            if not isHoldingM2 and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC then
                tryStartMobileM1Hold()
            end
        end))
    end

    trackConn("PerfectPunchEnded", UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch then
            releaseTouchInput(input)
        elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
            stopPerfectPunchChain()
        elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
            isHoldingM2 = false
        elseif isGamepadType(input.UserInputType) then
            activeGamepadInputs[input] = nil
            if heldHardwareInput == input then
                stopPerfectPunchChain()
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
        isHoldingM2 = false
        stopPerfectPunchChain()
    end))
end)()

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

    local PASSIVE_ULT_STYLES = {
        ["white ash"] = true,
        whiteash = true,
    }

    local ULT_STATE_NAMES = {
        "Ult", "Ultimate", "UsingUlt", "UsingUltimate",
        "InUlt", "InUltimate", "UltActive", "CounterUlt", "WhiteAshUlt",
    }

    local IGNORED_ANIM_TOKENS = {
        "idle", "walk", "run", "jump", "fall", "climb", "swim",
        "dash", "dodge", "block", "guard", "stun", "hit",
        "stance", "pose", "equip", "breath"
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

    local function cleanupHeavyAnimConn()
        if activeHeavyAnimConn then
            pcall(function() activeHeavyAnimConn:Disconnect() end)
            activeHeavyAnimConn = nil
        end
    end

    cancelPendingDodge = function()
        dodgeGeneration = dodgeGeneration + 1
        if activeDodgeThread then
            pcall(task.cancel, activeDodgeThread)
            activeDodgeThread = nil
        end
        cleanupHeavyAnimConn()
    end

    cancelPendingFeintCounter = function()
        feintCounterGen = feintCounterGen + 1
        if activeFeintThread then
            pcall(task.cancel, activeFeintThread)
            activeFeintThread = nil
        end
    end

    local function isOpponentFeinting(attackerChar, oppOccupied)
        if attackerChar then
            for _, attrName in ipairs({ "Feint", "Feinting", "IsFeint", "Feinted" }) do
                if attackerChar:GetAttribute(attrName) == true then
                    return true
                end
            end
        end
        if oppOccupied then
            for _, childName in ipairs({ "Feint", "Feinting", "IsFeint", "Feinted" }) do
                local child = oppOccupied:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then
                    return true
                end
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
                if char:GetAttribute(attrName) == true then
                    return true
                end
            end
        end
        if occFolder then
            for _, childName in ipairs(ULT_STATE_NAMES) do
                local child = occFolder:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then
                    return true
                end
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
                if isUltTrackName(tName) then
                    return true
                end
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

    onLocalUltStateFlag = function(active, source)
        if source == "packet" then
            if active then
                localUltUntil = os.clock() + LOCAL_ULT_PACKET_SEC
                cancelPendingDodge()
                cancelPendingFeintCounter()
                stopPerfectPunchChain()
            else
                localUltUntil = 0
                clearLocalUltTrack()
            end
            return
        elseif source == "flag" then
            if active then
                cancelPendingDodge()
                cancelPendingFeintCounter()
                stopPerfectPunchChain()
            elseif not isUltStateFlagged(myChar, Occupied) then
                localUltUntil = 0
            end
            return
        end

        -- Full reset (dashing, regular attack, respawn, unload)
        localUltUntil = 0
        clearLocalUltTrack()
    end

    bindLocalUltTrack = function(track)
        if not track or not Config.UltSafeLogic then return end
        local tName = track.Name and track.Name:lower() or ""
        if not isUltTrackName(tName) or not isActionAnimPriority(track) then
            return
        end
        clearLocalUltTrack()
        localUltAnimTrack = track
        cancelPendingDodge()
        cancelPendingFeintCounter()
        stopPerfectPunchChain()
        localUltTrackStopConn = track.Stopped:Connect(function()
            if localUltAnimTrack == track then
                clearLocalUltTrack()
                localUltUntil = 0
            end
        end)
    end

    local function isLocalPlayerUsingUlt()
        if not Config.UltSafeLogic then return false end
        if isUltStateFlagged(myChar, Occupied) or os.clock() < localUltUntil then
            return true
        end
        if localUltAnimTrack then
            local okPlaying, playing = pcall(function() return localUltAnimTrack.IsPlaying end)
            if okPlaying and playing then
                return true
            end
            clearLocalUltTrack()
        end
        return false
    end

    local function isEnemyPassiveUltActive(attackerChar, oppOccupied)
        if not Config.UltSafeLogic or not attackerChar then return false end
        if isOpponentIncapacitated(oppOccupied) then return false end

        local isCounterStyle = PASSIVE_ULT_STYLES[cachedOppStyleLower] == true
        if attackerChar == oppPassiveUltChar and os.clock() < oppPassiveUltUntil then
            return true
        end
        if isCounterStyle then
            if isUltStateFlagged(attackerChar, oppOccupied) or hasActiveUltAnim(attackerChar) then
                return true
            end
        end
        if attackerChar:GetAttribute("CounterUlt") == true or attackerChar:GetAttribute("WhiteAshUlt") == true then
            return true
        end
        if oppOccupied then
            local cu = oppOccupied:FindFirstChild("CounterUlt") or oppOccupied:FindFirstChild("WhiteAshUlt")
            if cu and cu:IsA("BoolValue") and cu.Value == true then
                return true
            end
        end
        return false
    end

    isUltHoldSuppressed = function()
        if not Config.UltSafeLogic then return false end
        if isLocalPlayerUsingUlt() then return true end
        if cachedOpponent and cachedOpponent.Parent then
            local oppState = States:FindFirstChild(cachedOpponent.Name)
            local oppOcc = oppState and oppState:FindFirstChild("Occupied")
            if isEnemyPassiveUltActive(cachedOpponent, oppOcc) then
                return true
            end
        end
        return false
    end

    local function hasHoldAttribute(obj)
        if not obj then return false end
        for _, attrName in ipairs({ "HoldingHeavy", "HeavyCharge", "HoldingM2", "HeavyHold" }) do
            local val = obj:GetAttribute(attrName)
            if val == true or (type(val) == "number" and val > 0) then
                return true
            end
        end
        if obj:GetAttribute("Charging") == true then
            return true
        end
        return false
    end

    local function hasHoldValueChild(folder)
        if not folder then return false end
        for _, child in ipairs(folder:GetChildren()) do
            local lname = child.Name:lower()
            local isHoldName = string.find(lname, "hold", 1, true)
                or (string.find(lname, "charg", 1, true) and (lname == "charging" or string.find(lname, "heavy", 1, true) or string.find(lname, "m2", 1, true)))
            if isHoldName then
                if child:IsA("BoolValue") and child.Value == true then
                    return true
                elseif (child:IsA("NumberValue") or child:IsA("IntValue")) and child.Value > 0 then
                    return true
                end
            end
        end
        return false
    end

    local function isOpponentHeavyFlagged(attackerChar, oppOccupied)
        if attackerChar then
            for _, attrName in ipairs({ "IsHeavy", "Heavy", "HeavyAttack", "HoldingHeavy" }) do
                local val = attackerChar:GetAttribute(attrName)
                if val == true then
                    return true
                end
            end
        end
        if oppOccupied then
            for _, childName in ipairs({ "Heavy", "IsHeavy", "HeavyAttack", "HoldingHeavy" }) do
                local child = oppOccupied:FindFirstChild(childName)
                if child and child:IsA("BoolValue") and child.Value == true then
                    return true
                end
            end
        end
        return false
    end

    local function isOpponentHoldingHeavy(attackerChar, oppState, oppOccupied, oppAnimator, trackTracker)
        if hasHoldAttribute(attackerChar) or hasHoldAttribute(oppState) or hasHoldAttribute(oppOccupied) then
            return true
        end
        if hasHoldValueChild(oppOccupied) or hasHoldValueChild(oppState) then
            return true
        end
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
                                local delta = math.abs(pos - rec.pos)
                                if delta < 0.004 then
                                    rec.frozenFrames = rec.frozenFrames + 1
                                else
                                    rec.frozenFrames = 0
                                end
                                rec.pos = pos
                                if rec.frozenFrames >= 3 then
                                    sawSlowOrFrozen = true
                                end
                            else
                                trackTracker[track] = { pos = pos, frozenFrames = 0 }
                            end
                        end
                    end
                end
            end
            if sawSlowOrFrozen then
                return true
            end
        end
        return false
    end

    local function isOpponentIncapacitated(oppOccupied)
        if not oppOccupied then return false end
        local stunned = oppOccupied:FindFirstChild("Stunned")
        local ragdoll = oppOccupied:FindFirstChild("Ragdolled")
        if (stunned and stunned.Value == true) or (ragdoll and ragdoll.Value == true) then
            return true
        end
        return false
    end

    local function isOpponentInterrupted(oppOccupied)
        if isOpponentIncapacitated(oppOccupied) then return true end
        local dashing = oppOccupied and oppOccupied:FindFirstChild("Dashing")
        if dashing and dashing.Value == true then
            return true
        end
        return false
    end

    local function triggerFeintCounter(attackerCharacter, eventClock)
        if not isRunning or not Config.AntiFeint then return end
        local now = eventClock or os.clock()
        if (now - lastFeintCounterClock) < FEINT_COUNTER_DEDUP_SEC then
            return
        end

        local function tryInRange()
            if not attackerCharacter or not attackerCharacter.Parent then return false end
            if not myHrp or not myHrp.Parent then
                myChar = LocalPlayer.Character
                myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
                myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
                if not myHrp then return false end
            end
            local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
                and cachedOppHrp
                or attackerCharacter:FindFirstChild("HumanoidRootPart")
            if not oppHrp or not oppHrp.Parent then return false end
            if not Config.EnforceDistance then return true end
            return getHorizontalDistance(myHrp.Position, oppHrp.Position) <= Config.AntiFeintDistance
        end

        cancelPendingFeintCounter()
        if not tryInRange() then return end

        if canCounterNow() then
            lastFeintCounterClock = os.clock()
            sessionFeints = sessionFeints + 1
            fireM1Punch()
            return
        end

        if isUltHoldSuppressed and isUltHoldSuppressed() then
        return false
    end
    if isHoldingM2 or (os.clock() - lastManualM2Clock) < LOCAL_M2_LOCKOUT_SEC then
            return
        end

        local fGen = feintCounterGen
        local startClock = os.clock()
        local oppState = States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")

        activeFeintThread = task.spawn(function()
            while isRunning and fGen == feintCounterGen and Config.AntiFeint do
                if (os.clock() - startClock) >= MAX_FEINT_COUNTER_WAIT_SEC then
                    break
                end
                if isOpponentIncapacitated(oppOccupied) or isHoldingM2 then
                    break
                end
                if not tryInRange() then
                    break
                end
                if canCounterNow() then
                    if (os.clock() - lastFeintCounterClock) >= FEINT_COUNTER_DEDUP_SEC then
                        lastFeintCounterClock = os.clock()
                        sessionFeints = sessionFeints + 1
                        fireM1Punch()
                    end
                    break
                end
                RunService.Heartbeat:Wait()
            end
            if fGen == feintCounterGen then
                activeFeintThread = nil
            end
        end)
    end

    local function isOpponentRetreating(oppHrp, nowDist, startDist)
        if not myHrp or not oppHrp then return false end
        local vel = oppHrp.AssemblyLinearVelocity
        local toMeX = myHrp.Position.X - oppHrp.Position.X
        local toMeZ = myHrp.Position.Z - oppHrp.Position.Z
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
                if not isIgnoredAnimName(tName) then
                    return true
                end
            end
        end
        return false
    end

    onLocalPlayerGotHit = function()
        lastLocalHitClock = os.clock()
        cancelPendingDodge()
    end

    local function executeScheduledDodge(token, attackerCharacter, scheduledAt, startDist)
        if activeDodgeThread then
            activeDodgeThread = nil
        end
        if token ~= dodgeGeneration or token == lastDispatchedDodgeToken or not isRunning or not Config.AutoDodge then
            return
        end
        if isLocalPlayerUsingUlt() then
            return
        end
        if (scheduledAt or 0) <= lastOppFeintClock or (scheduledAt or 0) < lastLocalHitClock then
            return
        end
        if cachedOpponent and cachedOpponent ~= attackerCharacter then
            return
        end
        if isLocalPlayerStunned() or isLocalPlayerDashing() then
            return
        end
        if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then
            return
        end
        if (os.clock() - lastAutoDashClock) < MIN_AUTO_DASH_GAP_SEC then
            return
        end

        local oppState = attackerCharacter and States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")
        if isEnemyPassiveUltActive(attackerCharacter, oppOccupied) then
            return
        end
        if not attackerCharacter or not attackerCharacter.Parent
            or isOpponentInterrupted(oppOccupied)
            or isOpponentFeinting(attackerCharacter, oppOccupied)
        then
            if isOpponentFeinting(attackerCharacter, oppOccupied) then
                lastOppFeintClock = os.clock()
                flashAttackTelegraph(TELEGRAPH.Feint, 0.30)
                triggerFeintCounter(attackerCharacter, lastOppFeintClock)
            end
            return
        end

        local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
        if attackingVal and attackingVal.Value == false and not hasOpponentActiveSwingAnim(attackerCharacter) then
            return
        end

        if not myHrp or not myHrp.Parent then
            myChar = LocalPlayer.Character
            myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
            if not myHrp then return end
        end
        local oppHrp = (attackerCharacter == cachedOpponent and cachedOppHrp and cachedOppHrp.Parent)
            and cachedOppHrp
            or attackerCharacter:FindFirstChild("HumanoidRootPart")
        if not oppHrp or not oppHrp.Parent then return end

        local nowDist = getHorizontalDistance(myHrp.Position, oppHrp.Position)
        if isOpponentRetreating(oppHrp, nowDist, startDist) then
            return
        end
        if Config.EnforceDistance and nowDist > Config.AutoDodgeDistance then
            return
        end
        if not canExecuteDodge() then return end

        lastDispatchedDodgeToken = token
        dodgeGeneration = dodgeGeneration + 1
        lastAutoDashClock = os.clock()
        if token ~= lastCountedDodgeToken then
            lastCountedDodgeToken = token
            sessionDodges = sessionDodges + 1
        end
        performDirectionalDodge(attackerCharacter)
    end

    local function scheduleDodge(delaySec, attackerCharacter, scheduledAt, startDist)
        cancelPendingDodge()
        local token = dodgeGeneration
        activeDodgeThread = task.delay(delaySec, executeScheduledDodge, token, attackerCharacter, scheduledAt or os.clock(), startDist)
    end

    local function scheduleHeldHeavyWatch(normalDelaySec, attackerCharacter, startDist)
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
            local sawOppAttacking = false
            local releaseConfirmed = false
            local trackTracker = {}

            while isRunning and token == dodgeGeneration do
                local now = os.clock()
                local elapsed = now - startTime
                if elapsed >= MAX_HELD_HEAVY_SEC then
                    break
                end
                if not attackerCharacter.Parent or isOpponentInterrupted(oppOccupied) or startTime < lastLocalHitClock or isLocalPlayerStunned() or isLocalPlayerUsingUlt() or isEnemyPassiveUltActive(attackerCharacter, oppOccupied) then
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end
                if startTime <= lastOppFeintClock or isOpponentFeinting(attackerCharacter, oppOccupied) then
                    if isOpponentFeinting(attackerCharacter, oppOccupied) then
                        lastOppFeintClock = now
                        flashAttackTelegraph(TELEGRAPH.Feint, 0.30)
                        triggerFeintCounter(attackerCharacter, now)
                    end
                    dodgeGeneration = dodgeGeneration + 1
                    cleanupHeavyAnimConn()
                    activeDodgeThread = nil
                    return
                end

                local attackingVal = oppOccupied and oppOccupied:FindFirstChild("Attacking")
                if attackingVal and attackingVal.Value == true then
                    sawOppAttacking = true
                end

                local holdingNow = isOpponentHoldingHeavy(attackerCharacter, oppState, oppOccupied, oppAnimator, (elapsed >= 0.14) and trackTracker or nil)
                if holdingNow then
                    if not detectedHold then
                        detectedHold = true
                        holdStartClock = now
                        flashAttackTelegraph(TELEGRAPH.Hold, 0.90)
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
                        activeDodgeThread = nil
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
            if not isRunning or token ~= dodgeGeneration then return end
            if not releaseConfirmed then
                dodgeGeneration = dodgeGeneration + 1
                activeDodgeThread = nil
                return
            end

            flashAttackTelegraph(TELEGRAPH.M2, 0.35)
            local releaseWait = math.max(0.03, Config.HeavyReleaseDelay - getAdaptiveOffsetSec())
            activeDodgeThread = task.delay(releaseWait, executeScheduledDodge, token, attackerCharacter, startTime, startDist)
        end)
    end

    trackConn("ReplicateAttack", ReplicateTryAttack.OnClientEvent:Connect(function(payload)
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

        local oppState = States:FindFirstChild(attackerCharacter.Name)
        local oppOccupied = oppState and oppState:FindFirstChild("Occupied")

        local isHeavy    = (string.byte(attackStr, 5) == 49) or isOpponentHeavyFlagged(attackerCharacter, oppOccupied)
        local isUltimate = (string.byte(attackStr, 6) == 49)
        local isFeint    = (string.byte(attackStr, 20) == 49) or isOpponentFeinting(attackerCharacter, oppOccupied)

        if attackerCharacter == myChar then
            local now = os.clock()
            if isUltimate then
                if onLocalUltStateFlag then
                    onLocalUltStateFlag(true, "packet")
                end
                return
            end
            if onLocalUltStateFlag then
                onLocalUltStateFlag(false, "packet")
            end
            if isHeavy and not isUltimate then
                lastManualM2Clock = now
                stopPerfectPunchChain()
            elseif not isHeavy and not isUltimate and not isFeint
                and Config.PerfectPunch
                and (now - lastScriptPunchFireClock) >= 0.12
                and not isHoldingM2
                and (now - lastManualM2Clock) >= LOCAL_M2_LOCKOUT_SEC
            then
                lastManualM1Clock = now
                if tryStartMobileM1Hold then
                    tryStartMobileM1Hold()
                end
            end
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

        local currentDistance = getHorizontalDistance(myHrp.Position, oppHrp.Position)
        local pktNow = os.clock()
        if (pktNow - lastPingRefreshClock) >= 0.50 then
            lastPingRefreshClock = pktNow
            refreshPingCache()
        end
        local pktSig = tostring(attackerCharacter) .. ":" .. (isHeavy and "1" or "0") .. (isUltimate and "1" or "0") .. (isFeint and "1" or "0")
        if pktSig == lastAcceptedPacketSig and (pktNow - lastAcceptedPacketClock) < DUPLICATE_PACKET_WINDOW_SEC then
            return
        end
        lastAcceptedPacketSig = pktSig
        lastAcceptedPacketClock = pktNow

        if Config.UltSafeLogic and isLocalPlayerUsingUlt() then
            cancelPendingDodge()
            cancelPendingFeintCounter()
            return
        end

        if isUltimate and PASSIVE_ULT_STYLES[cachedOppStyleLower] then
            oppPassiveUltChar = attackerCharacter
            oppPassiveUltUntil = pktNow + ENEMY_PASSIVE_ULT_SEC
            cancelPendingDodge()
            cancelPendingFeintCounter()
            stopPerfectPunchChain()
            flashAttackTelegraph(TELEGRAPH.Hold, 0.90)
            return
        elseif not isUltimate and not isFeint and attackerCharacter == oppPassiveUltChar then
            oppPassiveUltUntil = 0
        end

        if isEnemyPassiveUltActive(attackerCharacter, oppOccupied) then
            cancelPendingDodge()
            cancelPendingFeintCounter()
            stopPerfectPunchChain()
            return
        end

        if isFeint then
            lastOppFeintClock = pktNow
            cancelPendingDodge()
            if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then
                return
            end
            flashAttackTelegraph(TELEGRAPH.Feint, 0.30)
            triggerFeintCounter(attackerCharacter, pktNow)
            return
        end

        cancelPendingFeintCounter()
        if Config.EnforceDistance and currentDistance > MAX_FEATURE_RANGE then
            return
        end

        if Config.GhostAbilityCounter and cachedMyStyleLower == "ghost" then
            UseSpecial:Fire({ PushDirection = "Down" })
            UseSpecial:Fire({ PushDirection = "Up" })
        end

        local isHeavyAttack = isHeavy and not isUltimate
        if isHeavyAttack then
            sessionHeavies = sessionHeavies + 1
        end

        local inCounterRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoCounterDistance)
        if isHeavyAttack and Config.AutoCounter and inCounterRange and canCounterNow() then
            cancelPendingDodge()
            fireM1Punch()
            flashAttackTelegraph(TELEGRAPH.M2, 0.42)
            return
        end

        if isUltimate then
            flashAttackTelegraph(TELEGRAPH.Ult, 0.48)
        elseif isHeavy then
            flashAttackTelegraph(TELEGRAPH.M2, 0.42)
        else
            flashAttackTelegraph(TELEGRAPH.M1, 0.28)
        end

        local lungeGrace = isHeavyAttack and M2_LUNGE_GRACE_STUDS or M1_LUNGE_GRACE_STUDS
        local schedRange = math.min(MAX_FEATURE_RANGE, Config.AutoDodgeDistance + lungeGrace)
        local inSchedRange = (not Config.EnforceDistance) or (currentDistance <= schedRange)
        if not Config.AutoDodge or not inSchedRange then
            return
        end

        local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
        local effDelay = getEffectiveDelay(baseDelay, isHeavyAttack)

        if isHeavyAttack and Config.DetectHeldHeavy then
            scheduleHeldHeavyWatch(effDelay, attackerCharacter, currentDistance)
        else
            scheduleDodge(effDelay, attackerCharacter, pktNow, currentDistance)
        end
    end))
end)()

-- =============================================================================
-- UNLOAD & CLEANUP HANDLER
-- =============================================================================
ENV.UNLOAD_RZOUBG = function()
    isRunning = false
    stopPerfectPunchChain()
    setMenuOpenState(false)
    resetCameraOnUnload()
    cancelTelegraphThread()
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
    if cancelPendingDodge then cancelPendingDodge() end
    if cancelPendingFeintCounter then cancelPendingFeintCounter() end
    if onLocalUltStateFlag then onLocalUltStateFlag(false, "unload") end
    if rangeCircle then
        pcall(function() rangeCircle:Destroy() end)
    end
    destroyUiChrome()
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
end

notifyUser("rzi9ahub", "Untitled Boxing Game ready.")
