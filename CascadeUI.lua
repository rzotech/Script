-- language: Lua, file: Script/CascadeUI_Steal.lua, runtime: Luau, target: Roblox Universal UI Shell
-- =============================================================================
-- RZO HUB - Stolen Cascade UI Shell (extracted from STEAL UI/AOTR.lua)
-- Framework: Cascade UI Library (smoothhubv1-prog/Cascade-UI-Library)
-- Features:
--   * Multi-Theme & Independent Accent Engine (40+ themes/accents + DeepCrimson)
--   * Animated Dynamic Island Top-Pill Loader
--   * Spring-Physics Draggable Floating Toggle Pill + Ripple
--   * Modal Mouse Unlocker + Optional Virtual Cursor (unlocked when menu is open)
--   * Blur, Dropshadow, Keybind (default K), Persistent UI Config, Clean Unload
-- =============================================================================

local ENV = (type(getgenv) == "function" and getgenv()) or _G
local safeClone = (type(cloneref) == "function") and cloneref or function(inst) return inst end

local function getService(name)
    return safeClone(game:GetService(name))
end

-- Replay / Unload Guard
if type(ENV.UNLOAD_CASCADE_UI) == "function" then
    pcall(ENV.UNLOAD_CASCADE_UI)
end

local sessionToken = {}
ENV.CASCADE_UI_TOKEN = sessionToken
local function isAlive()
    return ENV.CASCADE_UI_TOKEN == sessionToken
end

-- Services
local Players = getService("Players")
local Workspace = getService("Workspace")
local HttpService = getService("HttpService")
local UserInputService = getService("UserInputService")
local RunService = getService("RunService")
local TweenService = getService("TweenService")
local StarterGui = getService("StarterGui")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

-- Connections & Teardown Registry
local Connections = {}
local CleanupHooks = {}

local function trackConn(conn)
    if conn then
        table.insert(Connections, conn)
    end
    return conn
end

-- =============================================================================
-- PERSISTENT UI STORE (RZOHub/cascade_ui.json)
-- =============================================================================
local UI_CONFIG_PATH = "RZOHub/cascade_ui.json"
local canWrite = type(writefile) == "function"
local canRead = type(readfile) == "function" and type(isfile) == "function"

local UiState = {
    Theme = "Red",
    Accent = "Red",
    UIBlur = true,
    Dropshadow = true,
    Keybind = "K",
    ShowFloatingToggle = true,
    UnlockMouseInMenu = true,
    CustomCursor = false,
    CursorMenuOnly = true,
    CursorCenter = false,
    CursorSize = 32,
}

local function loadUiState()
    if not canRead then return end
    local ok, data = pcall(function()
        if not isfile(UI_CONFIG_PATH) then return nil end
        return HttpService:JSONDecode(readfile(UI_CONFIG_PATH))
    end)
    if ok and type(data) == "table" then
        for k, v in pairs(data) do
            if UiState[k] ~= nil and type(UiState[k]) == type(v) then
                UiState[k] = v
            end
        end
    end
end

local saveQueued = false
local function saveUiState()
    if not canWrite then return end
    if saveQueued then return end
    saveQueued = true
    task.delay(0.35, function()
        saveQueued = false
        if not isAlive() then return end
        pcall(function()
            if type(makefolder) == "function" and type(isfolder) == "function" and not isfolder("RZOHub") then
                makefolder("RZOHub")
            end
            writefile(UI_CONFIG_PATH, HttpService:JSONEncode(UiState))
        end)
    end)
end

loadUiState()

-- =============================================================================
-- CASCADE UI LIBRARY LOADER
-- =============================================================================
local okLib, Cascade = pcall(function()
    local src = game:HttpGet("https://raw.githubusercontent.com/smoothhubv1-prog/Cascade-UI-Library/refs/heads/main/Ui.luau")
    local fn, err = loadstring(src)
    if not fn then error(err or "loadstring failed") end
    return fn()
end)

if not okLib or type(Cascade) ~= "table" then
    warn("[RZO HUB] Failed to load Cascade UI:", tostring(Cascade))
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = "RZO HUB",
            Text = "Failed to load Cascade UI library.",
            Duration = 6,
        })
    end)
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

local function BindButton(btn, fn)
    local lastClick = 0
    local function run()
        if os.clock() - lastClick < 0.35 then return end
        lastClick = os.clock()
        task.spawn(fn)
    end
    pcall(function()
        if btn and btn.__instance then
            local target = btn.__instance:FindFirstChildWhichIsA("TextButton", true) or btn.__instance
            trackConn(target.MouseButton1Click:Connect(run))
        end
    end)
    return run
end

local function StyleDropdown(btn)
    pcall(function()
        local indicator = btn.__instance and btn.__instance:FindFirstChild("PullDownIndicator")
        local img = indicator and indicator:FindFirstChild("Indicators")
        if img then
            img.Image = "rbxassetid://115187614425058"
            img.ImageColor3 = Color3.fromRGB(255, 255, 255)
            img.Size = UDim2.fromOffset(18, 18)
            img.Position = UDim2.fromScale(0.5, 0.5)
            img.AnchorPoint = Vector2.new(0.5, 0.5)
        end
    end)
end

local function CopyText(text)
    pcall(function()
        if setclipboard then setclipboard(text)
        elseif toclipboard then toclipboard(text)
        elseif syn and syn.write_clipboard then syn.write_clipboard(text)
        elseif Clipboard and Clipboard.set then Clipboard.set(text) end
    end)
end

-- =============================================================================
-- MULTI-THEME & DEEP CRIMSON ACCENT ENGINE (FROM AOTR.lua)
-- =============================================================================
local AccentOrder = { "Blue", "Purple", "Pink", "Red", "Orange", "Yellow", "Green", "Graphite", "Dark" }

do
    local WindowTints = {
        Blue     = { Background = "#0F1722", View = "#121C2A", Sidebar = "#111B29", Titlebar = "#1D2D45", Menu = "#182436" },
        Purple   = { Background = "#1A1226", View = "#1F1630", Sidebar = "#1C1429", Titlebar = "#33214D", Menu = "#261A38" },
        Pink     = { Background = "#25121A", View = "#2C161F", Sidebar = "#281420", Titlebar = "#4A2133", Menu = "#361B28" },
        Red      = { Background = "#080001", View = "#0D0003", Sidebar = "#0A0002", Titlebar = "#1C0005", Menu = "#100003" },
        Orange   = { Background = "#241A0F", View = "#2B1F12", Sidebar = "#271C10", Titlebar = "#4A3317", Menu = "#35261A" },
        Yellow   = { Background = "#222010", View = "#292611", Sidebar = "#252210", Titlebar = "#453D16", Menu = "#322E18" },
        Green    = { Background = "#0F2016", View = "#12271A", Sidebar = "#112318", Titlebar = "#1D4029", Menu = "#1A3022" },
        Graphite = { Background = "#1C1C1E", View = "#1F1F21", Sidebar = "#202023", Titlebar = "#363636", Menu = "#2C2C2E" },
    }
    for accentName, tint in pairs(WindowTints) do
        pcall(function()
            local dark = Cascade.Accents[accentName].Dark
            dark.Background = Color3.fromHex(tint.Background)
            dark.View = Color3.fromHex(tint.View)
            dark.Sidebar = Color3.fromHex(tint.Sidebar)
            dark.Titlebar = Color3.fromHex(tint.Titlebar)
            dark.MenuButton = { MenuBackground = Color3.fromHex(tint.Menu) }
        end)
    end

    local ExtraAccents = {
        { "Black",      "#9A9AA0", { Background = "#000000", View = "#090909", Sidebar = "#050505", Titlebar = "#141414", Menu = "#101010" } },
        { "Midnight",   "#4C6EF5", { Background = "#05080F", View = "#0A0F1A", Sidebar = "#070B14", Titlebar = "#131C30", Menu = "#0E1524" } },
        { "Sky",        "#64D2FF" },
        { "Cyan",       "#00C7E6" },
        { "Teal",       "#30B0C7" },
        { "Turquoise",  "#40E0D0" },
        { "Aqua",       "#00E5FF" },
        { "Mint",       "#63E6BE" },
        { "Emerald",    "#10B981" },
        { "Forest",     "#2E8B57" },
        { "Lime",       "#A3E635" },
        { "Neon Green", "#39FF14" },
        { "Olive",      "#8A9A2B" },
        { "Gold",       "#FFC83D" },
        { "Amber",      "#FFA726" },
        { "Sand",       "#D9B97A" },
        { "Sunset",     "#FF7A45" },
        { "Peach",      "#FF9E80" },
        { "Coral",      "#FF6F61" },
        { "Cherry",     "#E0245E" },
        { "Maroon",     "#A52A2A" },
        { "Rose",       "#FF5C8A" },
        { "Hot Pink",   "#FF2E93" },
        { "Magenta",    "#E040FB" },
        { "Violet",     "#8B5CF6" },
        { "Lavender",   "#B39DDB" },
        { "Indigo",     "#5E5CE6" },
        { "Ocean",      "#1E88E5" },
        { "Navy",       "#3A5BA0" },
        { "Slate",      "#7C8DA6" },
        { "Silver",     "#B0B7C3" },
        { "Brown",      "#A2845E" },
    }

    local function MakeAccent(name, hex, customBg)
        local main = Color3.fromHex(hex)
        local h, s, val = main:ToHSV()
        local selection = Color3.fromHSV(h, math.min(s * 1.05, 1), math.min(val * 0.78, 0.72))
        local focused = Color3.fromHSV(h, s, math.min(val * 0.88, 0.80))
        local buttonBottom = Color3.fromHSV(h, math.min(s * 1.1, 1), math.min(val * 0.6, 0.55))
        local bgS = math.min(s * 0.6, 0.55)
        local function buildSet()
            return {
                SwitchAccent = main,
                Selection = selection,
                SelectionFocused = focused,
                Toggle = {
                    SwitchOn = main,
                    SwitchOff = Color3.fromHex("#200005"),
                    Fill = Color3.fromHex("#200005"),
                },
                Slider = {
                    Fill = main,
                    Empty = Color3.fromHex("#200005"),
                },
                Button = { FillPrimary = ColorSequence.new(focused, buttonBottom) },
            }
        end
        local dark = buildSet()
        dark.Background = Color3.fromHSV(h, bgS, 0.13)
        dark.View = Color3.fromHSV(h, bgS, 0.16)
        dark.Sidebar = Color3.fromHSV(h, bgS * 0.95, 0.15)
        dark.Titlebar = Color3.fromHSV(h, bgS * 0.85, 0.28)
        dark.MenuButton = { MenuBackground = Color3.fromHSV(h, bgS * 0.8, 0.20) }
        if customBg then
            dark.Background = Color3.fromHex(customBg.Background)
            dark.View = Color3.fromHex(customBg.View)
            dark.Sidebar = Color3.fromHex(customBg.Sidebar)
            dark.Titlebar = Color3.fromHex(customBg.Titlebar)
            dark.MenuButton = { MenuBackground = Color3.fromHex(customBg.Menu) }
        end
        Cascade.Accents[name] = { _id = name, Dark = dark, Light = buildSet() }
    end

    for _, entry in ipairs(ExtraAccents) do
        pcall(MakeAccent, entry[1], entry[2], entry[3])
        if Cascade.Accents[entry[1]] then
            table.insert(AccentOrder, entry[1])
        end
    end

    -- Signature Deep Crimson preset
    local function DeepCrimson(mainHex, glowHex, darkHex)
        local main = Color3.fromHex(mainHex)
        local glow = Color3.fromHex(glowHex)
        local dark = Color3.fromHex(darkHex)
        local function buildSet(withBg)
            local set = {
                SwitchAccent     = main,
                Selection        = dark,
                SelectionFocused = glow,
                Toggle = { SwitchOn = main, SwitchOff = Color3.fromHex("#200005"), Fill = Color3.fromHex("#200005") },
                Slider = { Fill = main, Empty = Color3.fromHex("#200005") },
                Button = {
                    FillPrimary = ColorSequence.new({
                        ColorSequenceKeypoint.new(0, glow),
                        ColorSequenceKeypoint.new(0.5, main),
                        ColorSequenceKeypoint.new(1, dark),
                    }),
                },
            }
            if withBg then
                set.Background = Color3.fromHex("#050001")
                set.View       = Color3.fromHex("#0A0002")
                set.Sidebar    = Color3.fromHex("#080001")
                set.Titlebar   = Color3.fromHex("#150003")
                set.MenuButton = { MenuBackground = Color3.fromHex("#0D0002") }
            end
            return set
        end
        return { _id = "Crimson", Dark = buildSet(true), Light = buildSet(false) }
    end

    local ultimateRed = DeepCrimson("#FF1E3C", "#FF4D66", "#8F0018")
    Cascade.Accents.Red     = ultimateRed
    Cascade.Accents.Crimson = ultimateRed
    Cascade.Accents.Blood   = ultimateRed
    if not table.find(AccentOrder, "Blood") then
        table.insert(AccentOrder, "Blood")
    end
end

-- =============================================================================
-- WINDOW INITIALIZATION
-- =============================================================================
local initialAccent = Cascade.Accents[UiState.Theme] or Cascade.Accents.Red
local App = Cascade.New({
    Name = "RZO HUB",
    WindowPill = true,
    Theme = Cascade.Themes.Dark,
    Accent = initialAccent,
})

local WindowSize = UDim2.fromOffset(720, 480)
pcall(function()
    local cam = Workspace.CurrentCamera
    if cam then
        local vp = cam.ViewportSize
        WindowSize = UDim2.fromOffset(math.clamp(vp.X - 40, 340, 760), math.clamp(vp.Y - 40, 260, 500))
    end
end)

local Window = App:Window({
    Title = "RZO HUB",
    Subtitle = "Cascade UI | Stolen Template",
    Size = WindowSize,
    Resizable = true,
    Draggable = true,
    UIBlur = UiState.UIBlur,
})
pcall(function() Window.Dropshadow = UiState.Dropshadow end)
pcall(function() Window.Maximized = false end)

-- =============================================================================
-- CATEGORIES & TABS
-- =============================================================================
local MainCategory = Cascade.Components.Section(Window, {
    Title = "Main",
    Disclosure = false,
})

local HomeTab = MainCategory:Tab({
    Title = "Home",
    Icon = Icon("houseDoorFill", "houseFill", "boltFill"),
})

local SettingsCategory = Cascade.Components.Section(Window, {
    Title = "Settings",
    Disclosure = false,
})

local WindowsTab = SettingsCategory:Tab({
    Title = "Windows",
    Icon = Icon("macwindow", "sliderHorizontal3"),
})

local CursorTab = SettingsCategory:Tab({
    Title = "Cursor",
    Icon = Icon("cursorarrow", "cursorarrowRays", "boltFill"),
})

local ServerTab = SettingsCategory:Tab({
    Title = "Server",
    Icon = Icon("globe", "network"),
})

local AllTabs = { HomeTab, WindowsTab, CursorTab, ServerTab }

-- =============================================================================
-- HOME TAB (SAMPLE SHOWCASE - REPLACE WITH YOUR SCRIPT FEATURES)
-- =============================================================================
do
    local DemoState = {
        Enabled = false,
        Range = 8.5,
        Mode = "Balanced",
    }

    local StatusSection = HomeTab:PageSection({
        Title = "Status",
        Subtitle = "Template overview and live status indicator.",
    })
    local StatusForm = StatusSection:Form()
    local StatusRow = StatusForm:Row()
    StatusRow:Left():TitleStack({ Title = "System Status", Subtitle = "Current module state." })
    local StatusLabel = StatusRow:Right():Label({ Text = "Ready" })

    local FeatureSection = HomeTab:PageSection({
        Title = "Sample Controls",
        Subtitle = "Pre-wired Cascade components ready for your logic.",
    })
    local FeatureForm = FeatureSection:Form()

    local tRow = FeatureForm:Row()
    tRow:Left():TitleStack({ Title = "Master Toggle", Subtitle = "Sample boolean switch." })
    tRow:Right():Toggle({
        Value = DemoState.Enabled,
        ValueChanged = function(_, value)
            DemoState.Enabled = value and true or false
            pcall(function()
                StatusLabel.Text = DemoState.Enabled and "Active" or "Idle"
            end)
        end,
    })

    local sRow = FeatureForm:Row()
    local sStack = sRow:Left():TitleStack({
        Title = string.format("Range (%.1f)", DemoState.Range),
        Subtitle = "Sample numeric slider (1.0 - 15.0).",
    })
    sRow:Right():Slider({
        Minimum = 1,
        Maximum = 15,
        Value = DemoState.Range,
        ValueChanged = function(_, value)
            local v = math.clamp(math.floor(value * 10 + 0.5) / 10, 1, 15)
            DemoState.Range = v
            pcall(function() sStack.Title = string.format("Range (%.1f)", v) end)
        end,
    })

    local modes = { "Safe", "Balanced", "Aggressive" }
    local dRow = FeatureForm:Row()
    dRow:Left():TitleStack({ Title = "Mode Preset", Subtitle = "Sample dropdown selector." })
    local modeBtn = dRow:Right():PullDownButton({
        Label = DemoState.Mode,
        Options = modes,
        Value = table.find(modes, DemoState.Mode) or 2,
        ValueChanged = function(self, idx)
            if modes[idx] then
                DemoState.Mode = modes[idx]
                self.Label = modes[idx]
            end
        end,
    })
    StyleDropdown(modeBtn)

    local bRow = FeatureForm:Row()
    bRow:Left():TitleStack({ Title = "Test Action", Subtitle = "Sample button with debounce." })
    local actBtn = bRow:Right():Button({ Label = "Run", Callback = function() end })
    BindButton(actBtn, function()
        pcall(function() StatusLabel.Text = "Triggered (" .. DemoState.Mode .. ")" end)
    end)
end

-- =============================================================================
-- WINDOWS TAB (THEME, ACCENT, BLUR, SHADOW, KEYBIND, UNLOAD)
-- =============================================================================
local FOLLOW_THEME = "Theme Default"
local CurrentThemeName = table.find(AccentOrder, UiState.Theme) and UiState.Theme or "Red"
local CurrentAccentName = (UiState.Accent == FOLLOW_THEME or table.find(AccentOrder, UiState.Accent)) and UiState.Accent or "Red"
local ACCENT_ONLY_KEYS = { "SwitchAccent", "Selection", "SelectionFocused", "Toggle", "Button" }

local function BuildFinalAccent()
    local base = Cascade.Accents[CurrentThemeName]
    if not base then return nil end
    if CurrentAccentName == FOLLOW_THEME then return base end
    local pick = Cascade.Accents[CurrentAccentName]
    if not pick then return base end
    local combined = { _id = "RZO_Custom" }
    for _, mode in ipairs({ "Dark", "Light" }) do
        local set = {}
        for k, v in pairs(base[mode] or {}) do set[k] = v end
        for _, k in ipairs(ACCENT_ONLY_KEYS) do
            if pick[mode] and pick[mode][k] ~= nil then
                set[k] = pick[mode][k]
            end
        end
        combined[mode] = set
    end
    Cascade.Accents.RZO_Custom = combined
    return combined
end

local function ApplyAppearance()
    local finalAccent = BuildFinalAccent()
    if not finalAccent then return end
    pcall(function() App.Accent = finalAccent end)
    pcall(function()
        if App.SetTheme then App:SetTheme(finalAccent)
        elseif Window.RefreshTheme then Window:RefreshTheme() end
    end)
    task.spawn(function()
        pcall(function() if Window.Maximized then Window.Maximized = false end end)
        for _, tab in ipairs(AllTabs) do
            if tab and tab.Selected then
                tab.Selected = false
                task.wait()
                tab.Selected = true
                break
            end
        end
    end)
end

do
    local ColorForm = WindowsTab:PageSection({
        Title = "Custom Colors",
        Subtitle = "Customize the background palette and accent highlights.",
    }):Form()

    local ColorRow = ColorForm:Row()
    ColorRow:Left():TitleStack({ Title = "Theme Color", Subtitle = "Full window background palette." })
    local ThemeBtn = ColorRow:Right():PullDownButton({
        Label = CurrentThemeName,
        Options = AccentOrder,
        Value = table.find(AccentOrder, CurrentThemeName) or 1,
        ValueChanged = function(self, idx)
            if AccentOrder[idx] and Cascade.Accents[AccentOrder[idx]] then
                CurrentThemeName = AccentOrder[idx]
                UiState.Theme = CurrentThemeName
                self.Label = CurrentThemeName
                ApplyAppearance()
                saveUiState()
            end
        end,
    })
    StyleDropdown(ThemeBtn)

    local accentOptions = { FOLLOW_THEME }
    for _, n in ipairs(AccentOrder) do table.insert(accentOptions, n) end
    local AccentRow = ColorForm:Row()
    AccentRow:Left():TitleStack({ Title = "Accent Color", Subtitle = "Switches, sliders, buttons, and highlights." })
    local AccentBtn = AccentRow:Right():PullDownButton({
        Label = CurrentAccentName,
        Options = accentOptions,
        Value = table.find(accentOptions, CurrentAccentName) or 1,
        ValueChanged = function(self, idx)
            if accentOptions[idx] then
                CurrentAccentName = accentOptions[idx]
                UiState.Accent = CurrentAccentName
                self.Label = CurrentAccentName
                ApplyAppearance()
                saveUiState()
            end
        end,
    })
    StyleDropdown(AccentBtn)
    ApplyAppearance()

    local FxForm = WindowsTab:PageSection({
        Title = "Window Effects",
        Subtitle = "Visual polish and shadow controls.",
    }):Form()

    local BlurRow = FxForm:Row()
    BlurRow:Left():TitleStack({ Title = "Blur Effect", Subtitle = "Frosted glass backdrop behind window." })
    BlurRow:Right():Toggle({
        Value = UiState.UIBlur,
        ValueChanged = function(_, value)
            UiState.UIBlur = value and true or false
            pcall(function() Window.UIBlur = UiState.UIBlur end)
            saveUiState()
        end,
    })

    local ShadowRow = FxForm:Row()
    ShadowRow:Left():TitleStack({ Title = "Shadows Effect", Subtitle = "Drop shadow around the script window." })
    ShadowRow:Right():Toggle({
        Value = UiState.Dropshadow,
        ValueChanged = function(_, value)
            UiState.Dropshadow = value and true or false
            pcall(function() Window.Dropshadow = UiState.Dropshadow end)
            saveUiState()
        end,
    })

    local InputForm = WindowsTab:PageSection({
        Title = "Input & Lifecycle",
        Subtitle = "Toggle keybind, floating icon, and clean unload.",
    }):Form()

    local currentKeybind = Enum.KeyCode[UiState.Keybind] or Enum.KeyCode.K
    local HotkeyRow = InputForm:Row()
    HotkeyRow:Left():TitleStack({ Title = "Minimize Hotkey", Subtitle = "Press to show or hide the window." })
    HotkeyRow:Right():KeybindField({
        Value = currentKeybind,
        ValueChanged = function(_, newKey)
            currentKeybind = newKey
            if typeof(newKey) == "EnumItem" then
                UiState.Keybind = newKey.Name
                saveUiState()
            end
        end,
        BindPressed = function(_, _, inputComplete, gp)
            if not inputComplete then return end
            local typing = false
            pcall(function() typing = UserInputService:GetFocusedTextBox() ~= nil end)
            if gp and typing then return end
            pcall(function() Window.Minimized = not Window.Minimized end)
        end,
    })

    local FloatRow = InputForm:Row()
    FloatRow:Left():TitleStack({ Title = "Floating Toggle Pill", Subtitle = "Draggable spring-physics button on screen." })
    local setFloatingVisible
    FloatRow:Right():Toggle({
        Value = UiState.ShowFloatingToggle,
        ValueChanged = function(_, value)
            UiState.ShowFloatingToggle = value and true or false
            if setFloatingVisible then setFloatingVisible(UiState.ShowFloatingToggle) end
            saveUiState()
        end,
    })

    local UnloadRow = InputForm:Row()
    UnloadRow:Left():TitleStack({ Title = "Unload UI", Subtitle = "Destroys window, floating pill, and restores cursor." })
    local unloadBtn = UnloadRow:Right():Button({ Label = "Unload", Callback = function() end })
    BindButton(unloadBtn, function()
        if type(ENV.UNLOAD_CASCADE_UI) == "function" then
            ENV.UNLOAD_CASCADE_UI()
        end
    end)

    -- Expose floating pill setter for toggle wiring below
    CleanupHooks.SetFloatingRef = function(fn) setFloatingVisible = fn end
end

-- =============================================================================
-- SERVER TAB
-- =============================================================================
do
    local InfoForm = ServerTab:PageSection({
        Title = "Server Information",
        Subtitle = "Current universe and server instance IDs.",
    }):Form()
    local gRow = InfoForm:Row()
    gRow:Left():TitleStack({ Title = "GameId" })
    gRow:Right():Label({ Text = tostring(game.GameId) })

    local pRow = InfoForm:Row()
    pRow:Left():TitleStack({ Title = "PlaceId" })
    pRow:Right():Label({ Text = tostring(game.PlaceId) })

    local cRow = InfoForm:Row()
    cRow:Left():TitleStack({ Title = "Copy JobId", Subtitle = "Copy current server JobId to clipboard." })
    local cBtn = cRow:Right():Button({ Label = "Copy", Callback = function() end })
    BindButton(cBtn, function() CopyText(tostring(game.JobId)) end)
end

-- =============================================================================
-- SPRING FLOATING TOGGLE PILL (STOLEN FROM AOTR.lua)
-- =============================================================================
do
    local parent = (type(gethui) == "function" and gethui()) or getService("CoreGui")
    pcall(function()
        local old = parent:FindFirstChild("RZO_CascadeToggle")
        if old then old:Destroy() end
    end)

    local gui = Instance.new("ScreenGui")
    gui.Name = "RZO_CascadeToggle"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 999998
    gui.Enabled = UiState.ShowFloatingToggle
    local okP = pcall(function() gui.Parent = parent end)
    if not okP or not gui.Parent then gui.Parent = PlayerGui end

    if CleanupHooks.SetFloatingRef then
        CleanupHooks.SetFloatingRef(function(v)
            if gui then gui.Enabled = v end
        end)
    end

    local btn = Instance.new("ImageButton")
    btn.Name = "Toggle"
    btn.Size = UDim2.fromOffset(52, 52)
    btn.Position = UDim2.new(0, 14, 0.5, -26)
    btn.BackgroundColor3 = Color3.fromRGB(12, 12, 14)
    btn.AutoButtonColor = false
    btn.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = btn

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1.6
    stroke.Color = Color3.fromRGB(255, 30, 60)
    stroke.Parent = btn

    local letter = Instance.new("TextLabel")
    letter.Size = UDim2.fromScale(1, 1)
    letter.BackgroundTransparency = 1
    letter.Text = "R"
    letter.TextColor3 = Color3.fromRGB(255, 255, 255)
    letter.Font = Enum.Font.GothamBold
    letter.TextSize = 22
    letter.Parent = btn

    local scaleObj = Instance.new("UIScale")
    scaleObj.Scale = 0
    scaleObj.Parent = btn

    local function newSpring(x, k, d) return { x = x, v = 0, t = x, k = k, d = d } end
    local function stepSpring(s, dt)
        local f = -s.k * (s.x - s.t) - s.d * s.v
        s.v = s.v + f * dt
        s.x = s.x + s.v * dt
        return s.x
    end

    local sc = newSpring(0, 170, 15)
    local rot = newSpring(0, 120, 13)
    local gl = newSpring(0, 160, 25)
    sc.t = 1

    local hover, pressed, lifted = false, false, false
    local dragging, moved, dragStart, startPos = false, false, nil, nil
    local mouseRel, pressPos = 0, nil
    local t0, lastTime = os.clock(), os.clock()

    local function ripple()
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
        rs.Thickness = 1.5
        rs.Color = Color3.new(1, 1, 1)
        rs.Transparency = 0.55
        rs.Parent = ring
        local info = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        TweenService:Create(ring, info, { Size = UDim2.fromScale(1.9, 1.9) }):Play()
        TweenService:Create(rs, info, { Transparency = 1 }):Play()
        task.delay(0.65, function() pcall(function() ring:Destroy() end) end)
    end

    local function isPress(input)
        return input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1
    end

    trackConn(RunService.RenderStepped:Connect(function()
        if not isAlive() or not gui.Parent then return end
        local now = os.clock()
        local dt = math.min(now - lastTime, 1 / 30)
        lastTime = now
        local t = now - t0

        sc.t = pressed and (lifted and 1.14 or 0.9) or (hover and 1.12 or 1)
        rot.t = (hover and not pressed) and (mouseRel * 10) or 0
        gl.t = (hover or pressed) and 1 or 0

        local s = stepSpring(sc, dt)
        local r = stepSpring(rot, dt)
        local g = math.clamp(stepSpring(gl, dt), 0, 1)
        local breathe = (1 - g) * 0.025 * math.sin(t * 1.8)

        scaleObj.Scale = math.max(0, s + breathe)
        btn.Rotation = r
    end))

    trackConn(btn.MouseEnter:Connect(function() hover = true end))
    trackConn(btn.MouseLeave:Connect(function() hover = false end))
    trackConn(btn.InputBegan:Connect(function(input)
        if isPress(input) then
            pressed, lifted = true, false
            dragging, moved = true, false
            pressPos = input.Position
            dragStart, startPos = input.Position, btn.Position
        end
    end))
    trackConn(UserInputService.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            if pressed and pressPos and (input.Position - pressPos).Magnitude > 8 then
                lifted = true
            end
            if hover and input.UserInputType == Enum.UserInputType.MouseMovement then
                local half = math.max(btn.AbsoluteSize.X / 2, 1)
                local cx = btn.AbsolutePosition.X + btn.AbsoluteSize.X / 2
                mouseRel = math.clamp((input.Position.X - cx) / half, -1, 1)
            end
            if dragging then
                local d = input.Position - dragStart
                if d.Magnitude > 8 then moved = true end
                if moved then
                    btn.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
                end
            end
        end
    end))
    trackConn(btn.InputEnded:Connect(function(input)
        if isPress(input) then
            if pressed then
                local wasLifted = lifted
                pressed, lifted = false, false
                if input.UserInputType == Enum.UserInputType.Touch then hover = false end
                if not wasLifted then ripple() end
            end
            if dragging then
                dragging = false
                if not moved then
                    pcall(function() Window.Minimized = not Window.Minimized end)
                end
            end
        end
    end))

    table.insert(CleanupHooks, function()
        pcall(function() gui:Destroy() end)
    end)
end

-- =============================================================================
-- MODAL MOUSE UNLOCKER & VIRTUAL CURSOR (STOLEN FROM AOTR.lua)
-- =============================================================================
do
    local DEFAULT_CURSOR = "rbxasset://textures/Cursors/KeyboardMouse/ArrowFarCursor.png"
    local gui = Instance.new("ScreenGui")
    gui.Name = "RZO_CascadeCursor"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 2147483647
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Enabled = false

    -- Modal button must live in PlayerGui or CoreGui to unlock camera shift-lock
    local okG = pcall(function() gui.Parent = PlayerGui end)
    if not okG or not gui.Parent then gui:Destroy() gui = nil end

    if gui then
        local modalBtn = Instance.new("TextButton")
        modalBtn.Name = "ModalUnlock"
        modalBtn.Text = ""
        modalBtn.BackgroundTransparency = 1
        modalBtn.Size = UDim2.fromOffset(1, 1)
        modalBtn.Position = UDim2.fromOffset(-10, -10)
        modalBtn.Modal = false
        modalBtn.Parent = gui

        local cursorImg = Instance.new("ImageLabel")
        cursorImg.Name = "VirtualCursor"
        cursorImg.BackgroundTransparency = 1
        cursorImg.BorderSizePixel = 0
        cursorImg.Active = false
        cursorImg.ZIndex = 1000
        cursorImg.Image = DEFAULT_CURSOR
        cursorImg.Size = UDim2.fromOffset(UiState.CursorSize, UiState.CursorSize)
        cursorImg.Visible = false
        pcall(function() cursorImg.Interactable = false end)
        cursorImg.Parent = gui

        local savedIcon, savedBehavior = nil, nil
        local lastActive = false
        local function restoreMouse()
            if savedIcon ~= nil then
                pcall(function() UserInputService.MouseIconEnabled = savedIcon end)
                savedIcon = nil
            end
            if savedBehavior ~= nil then
                pcall(function() UserInputService.MouseBehavior = savedBehavior end)
                savedBehavior = nil
            end
        end

        local touchOnly = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
        if not touchOnly then
            trackConn(RunService.RenderStepped:Connect(function()
                if not isAlive() or not gui.Parent then return end
                local okMin, minimized = pcall(function() return Window.Minimized end)
                local open = okMin and not minimized

                local show = (UiState.CustomCursor and (open or not UiState.CursorMenuOnly)) and true or false
                local wantModal = (UiState.UnlockMouseInMenu and open) and true or false
                local active = show or wantModal

                if active ~= lastActive then
                    lastActive = active
                    gui.Enabled = active
                    if active then
                        if savedIcon == nil then savedIcon = UserInputService.MouseIconEnabled end
                        if savedBehavior == nil then savedBehavior = UserInputService.MouseBehavior end
                    else
                        modalBtn.Modal = false
                        restoreMouse()
                    end
                end

                if cursorImg.Visible ~= show then cursorImg.Visible = show end
                if not active then return end

                if modalBtn.Modal ~= wantModal then modalBtn.Modal = wantModal end
                if wantModal and UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
                    UserInputService.MouseBehavior = Enum.MouseBehavior.Default
                end

                if show then
                    if UserInputService.MouseIconEnabled then UserInputService.MouseIconEnabled = false end
                    local p = UserInputService:GetMouseLocation()
                    local s = UiState.CursorSize
                    cursorImg.Size = UDim2.fromOffset(s, s)
                    cursorImg.Position = UiState.CursorCenter
                        and UDim2.fromOffset(p.X - s / 2, p.Y - s / 2)
                        or UDim2.fromOffset(p.X, p.Y)
                elseif not UserInputService.MouseIconEnabled then
                    UserInputService.MouseIconEnabled = true
                end
            end))
        end

        table.insert(CleanupHooks, function()
            restoreMouse()
            pcall(function() gui:Destroy() end)
        end)
    end

    local CursorForm = CursorTab:PageSection({
        Title = "Mouse & Cursor",
        Subtitle = "Unlock cursor while menu is open or draw a virtual cursor.",
    }):Form()

    local rUnlock = CursorForm:Row()
    rUnlock:Left():TitleStack({ Title = "Unlock Mouse In Menu", Subtitle = "Free cursor while menu is open during combat." })
    rUnlock:Right():Toggle({
        Value = UiState.UnlockMouseInMenu,
        ValueChanged = function(_, v) UiState.UnlockMouseInMenu = v and true or false; saveUiState() end,
    })

    local rCustom = CursorForm:Row()
    rCustom:Left():TitleStack({ Title = "Custom Virtual Cursor", Subtitle = "Draw an overlay cursor on top of everything." })
    rCustom:Right():Toggle({
        Value = UiState.CustomCursor,
        ValueChanged = function(_, v) UiState.CustomCursor = v and true or false; saveUiState() end,
    })

    local rMenuOnly = CursorForm:Row()
    rMenuOnly:Left():TitleStack({ Title = "Only While Menu Is Open", Subtitle = "Hide virtual cursor when menu is minimized." })
    rMenuOnly:Right():Toggle({
        Value = UiState.CursorMenuOnly,
        ValueChanged = function(_, v) UiState.CursorMenuOnly = v and true or false; saveUiState() end,
    })

    local rCenter = CursorForm:Row()
    rCenter:Left():TitleStack({ Title = "Center Hotspot", Subtitle = "Center virtual cursor on mouse coordinates." })
    rCenter:Right():Toggle({
        Value = UiState.CursorCenter,
        ValueChanged = function(_, v) UiState.CursorCenter = v and true or false; saveUiState() end,
    })

    local rSize = CursorForm:Row()
    local sizeStack = rSize:Left():TitleStack({
        Title = "Cursor Size (" .. UiState.CursorSize .. "px)",
        Subtitle = "Virtual cursor pixel size (12 - 128).",
    })
    rSize:Right():Slider({
        Minimum = 12,
        Maximum = 128,
        Value = UiState.CursorSize,
        ValueChanged = function(_, value)
            UiState.CursorSize = math.clamp(math.floor((tonumber(value) or 32) + 0.5), 12, 128)
            pcall(function() sizeStack.Title = "Cursor Size (" .. UiState.CursorSize .. "px)" end)
            saveUiState()
        end,
    })
end

-- =============================================================================
-- DYNAMIC ISLAND TOP-PILL LOADER (STOLEN FROM AOTR.lua)
-- =============================================================================
task.spawn(function()
    local parent = (type(gethui) == "function" and gethui()) or getService("CoreGui")
    pcall(function()
        local old = parent:FindFirstChild("RZO_DynamicIsland")
        if old then old:Destroy() end
    end)

    local gui = Instance.new("ScreenGui")
    gui.Name = "RZO_DynamicIsland"
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 999999
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    local okParent = pcall(function() gui.Parent = parent end)
    if not okParent or not gui.Parent then gui.Parent = PlayerGui end

    local RED_MAIN = Color3.fromHex("#FF1E3C")
    local RED_SOFT = Color3.fromHex("#FF4D66")
    local RED_GLOW = Color3.fromHex("#FF95A6")
    local RED_DEEP = Color3.fromHex("#8F0018")
    local GREEN = Color3.fromHex("#30D158")
    local WHITE = Color3.new(1, 1, 1)
    local MUTED = Color3.fromRGB(142, 142, 150)

    local W, H = 360, 114
    local TOP = 14
    local SMALL_W, SMALL_H = 92, 26
    local COMPACT_W, COMPACT_H = 198, 38
    local R_FULL, R_COMPACT, R_SMALL = 38, 19, 13
    local LOAD_DUR = 2.0

    local function tw(obj, time, props, style, dir)
        local t = TweenService:Create(obj, TweenInfo.new(time, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out), props)
        t:Play()
        return t
    end

    local function round(obj, r)
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, r)
        c.Parent = obj
        return c
    end

    local function KP(t, c) return ColorSequenceKeypoint.new(t, c) end
    local function NK(t, v) return NumberSequenceKeypoint.new(t, v) end

    local holder = Instance.new("Frame")
    holder.Name = "Island"
    holder.AnchorPoint = Vector2.new(0.5, 0)
    holder.Position = UDim2.new(0.5, 0, 0, -SMALL_H - 30)
    holder.Size = UDim2.fromOffset(SMALL_W, SMALL_H)
    holder.BackgroundTransparency = 1
    holder.BorderSizePixel = 0
    holder.Parent = gui

    local glows = {}
    for i, g in ipairs({ { 6, 0.90 }, { 14, 0.955 }, { 26, 0.98 } }) do
        local f = Instance.new("Frame")
        f.AnchorPoint = Vector2.new(0.5, 0.5)
        f.Position = UDim2.fromScale(0.5, 0.5)
        f.Size = UDim2.new(1, g[1] * 2, 1, g[1] * 2)
        f.BackgroundColor3 = RED_MAIN
        f.BackgroundTransparency = 1
        f.BorderSizePixel = 0
        f.ZIndex = 1
        f.Parent = holder
        glows[i] = { frame = f, spread = g[1], base = g[2], corner = round(f, R_SMALL + g[1]) }
    end

    local pill = Instance.new("Frame")
    pill.Name = "Pill"
    pill.Size = UDim2.fromScale(1, 1)
    pill.BackgroundColor3 = Color3.new(0, 0, 0)
    pill.BorderSizePixel = 0
    pill.ClipsDescendants = true
    pill.ZIndex = 2
    pill.Parent = holder
    local pillCorner = round(pill, R_SMALL)

    local pillGrad = Instance.new("UIGradient")
    pillGrad.Color = ColorSequence.new(Color3.new(0, 0, 0), Color3.fromRGB(22, 0, 7))
    pillGrad.Rotation = 90
    pillGrad.Parent = pill

    local rim = Instance.new("UIStroke")
    rim.Thickness = 1.4
    rim.Color = WHITE
    rim.Parent = pill
    local rimGrad = Instance.new("UIGradient")
    rimGrad.Color = ColorSequence.new({ KP(0, RED_DEEP), KP(0.5, RED_GLOW), KP(1, RED_DEEP) })
    rimGrad.Transparency = NumberSequence.new({ NK(0, 0.82), NK(0.3, 0.82), NK(0.5, 0.05), NK(0.7, 0.82), NK(1, 0.82) })
    rimGrad.Parent = rim

    local function newGroup(name, w, h)
        local g = Instance.new("CanvasGroup")
        g.Name = name
        g.AnchorPoint = Vector2.new(0.5, 0.5)
        g.Position = UDim2.new(0.5, 0, 0.5, 8)
        g.Size = UDim2.fromOffset(w, h)
        g.BackgroundTransparency = 1
        g.BorderSizePixel = 0
        g.GroupTransparency = 1
        g.ZIndex = 3
        g.Parent = pill
        return g
    end
    local full = newGroup("Expanded", W, H)
    local compact = newGroup("Compact", COMPACT_W, COMPACT_H)

    local function makeLogo(par, size)
        local box = Instance.new("Frame")
        box.BackgroundTransparency = 1
        box.Size = UDim2.fromOffset(size, size)
        box.ZIndex = 4
        box.Parent = par
        local bg = Instance.new("Frame")
        bg.Size = UDim2.fromScale(1, 1)
        bg.BackgroundColor3 = RED_MAIN
        bg.BorderSizePixel = 0
        bg.ZIndex = 5
        bg.Parent = box
        round(bg, size)
        local g = Instance.new("UIGradient")
        g.Color = ColorSequence.new(RED_SOFT, RED_DEEP)
        g.Rotation = 45
        g.Parent = bg
        local letter = Instance.new("TextLabel")
        letter.BackgroundTransparency = 1
        letter.Size = UDim2.fromScale(1, 1)
        letter.Font = Enum.Font.GothamBlack
        letter.Text = "R"
        letter.TextSize = math.floor(size * 0.55)
        letter.TextColor3 = WHITE
        letter.ZIndex = 6
        letter.Parent = bg
        return box
    end

    local logo = makeLogo(full, 46)
    logo.Position = UDim2.fromOffset(20, 16)
    local logoScale = Instance.new("UIScale")
    logoScale.Scale = 0.6
    logoScale.Parent = logo

    local ring = Instance.new("Frame")
    ring.AnchorPoint = Vector2.new(0.5, 0.5)
    ring.Position = UDim2.fromScale(0.5, 0.5)
    ring.Size = UDim2.fromOffset(58, 58)
    ring.BackgroundTransparency = 1
    ring.BorderSizePixel = 0
    ring.ZIndex = 4
    ring.Parent = logo
    round(ring, 29)
    local ringStroke = Instance.new("UIStroke")
    ringStroke.Thickness = 2
    ringStroke.Color = WHITE
    ringStroke.Parent = ring
    local ringGrad = Instance.new("UIGradient")
    ringGrad.Color = ColorSequence.new({ KP(0, RED_DEEP), KP(1, RED_GLOW) })
    ringGrad.Transparency = NumberSequence.new({ NK(0, 1), NK(0.55, 1), NK(0.56, 0.9), NK(1, 0) })
    ringGrad.Parent = ringStroke

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Position = UDim2.fromOffset(82, 18)
    title.Size = UDim2.fromOffset(195, 22)
    title.Font = Enum.Font.GothamBold
    title.Text = "RZO HUB"
    title.TextSize = 16
    title.TextColor3 = WHITE
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.ZIndex = 5
    title.Parent = full
    local base = Color3.fromRGB(214, 214, 222)
    local titleGrad = Instance.new("UIGradient")
    titleGrad.Color = ColorSequence.new({
        KP(0, base), KP(0.42, base), KP(0.5, Color3.fromRGB(255, 205, 212)), KP(0.58, base), KP(1, base),
    })
    titleGrad.Parent = title

    local sub = Instance.new("TextLabel")
    sub.BackgroundTransparency = 1
    sub.Position = UDim2.fromOffset(82, 41)
    sub.Size = UDim2.fromOffset(210, 14)
    sub.Font = Enum.Font.GothamMedium
    sub.Text = "CASCADE UI SHELL"
    sub.TextSize = 10
    sub.TextColor3 = MUTED
    sub.TextXAlignment = Enum.TextXAlignment.Left
    sub.ZIndex = 5
    sub.Parent = full

    local eqBox = Instance.new("Frame")
    eqBox.BackgroundTransparency = 1
    eqBox.Position = UDim2.fromOffset(W - 22 - 35, 26)
    eqBox.Size = UDim2.fromOffset(35, 28)
    eqBox.ZIndex = 5
    eqBox.Parent = full
    local bars = {}
    for i = 1, 5 do
        local bar = Instance.new("Frame")
        bar.AnchorPoint = Vector2.new(0.5, 0.5)
        bar.Position = UDim2.new(0, 3 + (i - 1) * 8, 0.5, 0)
        bar.Size = UDim2.fromOffset(3, 8)
        bar.BackgroundColor3 = RED_MAIN
        bar.BorderSizePixel = 0
        bar.ZIndex = 6
        bar.Parent = eqBox
        round(bar, 2)
        local bg = Instance.new("UIGradient")
        bg.Color = ColorSequence.new(RED_GLOW, RED_MAIN, RED_DEEP)
        bg.Rotation = 90
        bg.Parent = bar
        bars[i] = bar
    end

    local statusText = Instance.new("TextLabel")
    statusText.BackgroundTransparency = 1
    statusText.Position = UDim2.fromOffset(22, 74)
    statusText.Size = UDim2.fromOffset(W - 110, 14)
    statusText.Font = Enum.Font.GothamMedium
    statusText.Text = "Initializing..."
    statusText.TextSize = 11
    statusText.TextColor3 = Color3.fromRGB(235, 235, 240)
    statusText.TextXAlignment = Enum.TextXAlignment.Left
    statusText.ZIndex = 5
    statusText.Parent = full

    local percentText = Instance.new("TextLabel")
    percentText.BackgroundTransparency = 1
    percentText.AnchorPoint = Vector2.new(1, 0)
    percentText.Position = UDim2.fromOffset(W - 22, 74)
    percentText.Size = UDim2.fromOffset(60, 14)
    percentText.Font = Enum.Font.GothamMedium
    percentText.Text = "0%"
    percentText.TextSize = 11
    percentText.TextColor3 = MUTED
    percentText.TextXAlignment = Enum.TextXAlignment.Right
    percentText.ZIndex = 5
    percentText.Parent = full

    local track = Instance.new("Frame")
    track.Position = UDim2.fromOffset(22, 95)
    track.Size = UDim2.fromOffset(W - 44, 4)
    track.BackgroundColor3 = Color3.fromRGB(28, 28, 32)
    track.BorderSizePixel = 0
    track.ZIndex = 5
    track.Parent = full
    round(track, 2)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.fromScale(0, 1)
    fill.BackgroundColor3 = RED_MAIN
    fill.BorderSizePixel = 0
    fill.ClipsDescendants = true
    fill.ZIndex = 6
    fill.Parent = track
    round(fill, 2)
    local fillGrad = Instance.new("UIGradient")
    fillGrad.Color = ColorSequence.new(RED_DEEP, RED_MAIN, RED_GLOW)
    fillGrad.Parent = fill

    local fillShine = Instance.new("Frame")
    fillShine.Size = UDim2.new(0.25, 0, 1, 0)
    fillShine.Position = UDim2.new(-0.3, 0, 0, 0)
    fillShine.BackgroundColor3 = WHITE
    fillShine.BackgroundTransparency = 0.55
    fillShine.BorderSizePixel = 0
    fillShine.ZIndex = 7
    fillShine.Parent = fill

    local spark = Instance.new("Frame")
    spark.AnchorPoint = Vector2.new(0.5, 0.5)
    spark.Size = UDim2.fromOffset(8, 8)
    spark.Position = UDim2.fromScale(0, 0.5)
    spark.BackgroundColor3 = WHITE
    spark.BorderSizePixel = 0
    spark.Visible = false
    spark.ZIndex = 8
    spark.Parent = track
    round(spark, 4)
    local sparkGlow = Instance.new("UIStroke")
    sparkGlow.Thickness = 3
    sparkGlow.Color = RED_GLOW
    sparkGlow.Transparency = 0.45
    sparkGlow.Parent = spark

    local cLogo = makeLogo(compact, 24)
    cLogo.Position = UDim2.fromOffset(9, 7)

    local cTitle = Instance.new("TextLabel")
    cTitle.BackgroundTransparency = 1
    cTitle.Position = UDim2.fromOffset(42, 0)
    cTitle.Size = UDim2.fromOffset(105, COMPACT_H)
    cTitle.Font = Enum.Font.GothamBold
    cTitle.Text = "RZO HUB"
    cTitle.TextSize = 12
    cTitle.TextColor3 = Color3.fromRGB(235, 235, 240)
    cTitle.TextXAlignment = Enum.TextXAlignment.Left
    cTitle.TextYAlignment = Enum.TextYAlignment.Center
    cTitle.ZIndex = 5
    cTitle.Parent = compact

    local check = Instance.new("Frame")
    check.AnchorPoint = Vector2.new(0.5, 0.5)
    check.Position = UDim2.fromOffset(COMPACT_W - 22, COMPACT_H / 2)
    check.Size = UDim2.fromOffset(20, 20)
    check.BackgroundColor3 = GREEN
    check.BorderSizePixel = 0
    check.ZIndex = 5
    check.Parent = compact
    round(check, 10)
    local checkScale = Instance.new("UIScale")
    checkScale.Scale = 0
    checkScale.Parent = check
    local function stroke2(cx, cy, len, rot)
        local s = Instance.new("Frame")
        s.AnchorPoint = Vector2.new(0.5, 0.5)
        s.Position = UDim2.fromOffset(cx, cy)
        s.Size = UDim2.fromOffset(2, len)
        s.Rotation = rot
        s.BackgroundColor3 = WHITE
        s.BorderSizePixel = 0
        s.ZIndex = 6
        s.Parent = check
        round(s, 1)
    end
    stroke2(6.5, 11.5, 5, -45)
    stroke2(11, 9.5, 9, 43)

    local stages = {
        { 0, "Initializing..." },
        { 0.25, "Loading theme..." },
        { 0.65, "Attaching UI..." },
        { 0.90, "Finalizing..." },
    }
    local running = true
    local phase = "idle"
    local loadStart, progress = 0, 0
    local lastPct, lastStage = -1, ""
    local amp, ampTarget = 0.6, 1
    local glow, glowTarget = 0, 0
    local startTime = os.clock()
    local loopConn

    loopConn = RunService.RenderStepped:Connect(function(dt)
        if not running or not gui.Parent or not isAlive() then
            if loopConn then loopConn:Disconnect() end
            return
        end
        local now = os.clock()
        local t = now - startTime
        rimGrad.Rotation = (t * 75) % 360
        ringGrad.Rotation = (t * 240) % 360
        titleGrad.Offset = Vector2.new(-1 + ((t % 2.6) / 2.6) * 2, 0)

        amp = amp + (ampTarget - amp) * math.min(1, dt * 5)
        for i, bar in ipairs(bars) do
            local h = 4 + 20 * amp * (0.5 + 0.5 * math.sin(t * 6 + i * 1.3))
            bar.Size = UDim2.fromOffset(3, h)
        end

        glow = glow + (glowTarget - glow) * math.min(1, dt * 4)
        local breathe = 0.85 + 0.15 * math.sin(t * 2.2)
        for _, g in ipairs(glows) do
            g.frame.BackgroundTransparency = 1 - (1 - g.base) * glow * breathe
        end

        if phase == "load" then
            local x = math.clamp((now - loadStart) / LOAD_DUR, 0, 1)
            progress = x * x * (3 - 2 * x)
            fill.Size = UDim2.fromScale(progress, 1)
            spark.Position = UDim2.new(progress, 0, 0.5, 0)
            spark.Visible = progress > 0.01 and progress < 0.99
            fillShine.Position = UDim2.new(((t % 1.3) / 1.3) * 1.4 - 0.3, 0, 0, 0)
            local pct = math.floor(progress * 100)
            if pct ~= lastPct then
                lastPct = pct
                percentText.Text = pct .. "%"
            end
            local label = stages[1][2]
            for _, s in ipairs(stages) do
                if progress >= s[1] then label = s[2] end
            end
            if label ~= lastStage then
                lastStage = label
                statusText.Text = label
            end
        end
    end)

    local function finish()
        running = false
        pcall(function() if loopConn then loopConn:Disconnect() end end)
        pcall(function() gui:Destroy() end)
    end

    local function morph(w, h, r, time, style, dir)
        tw(holder, time, { Size = UDim2.fromOffset(w, h) }, style, dir)
        tw(pillCorner, time, { CornerRadius = UDim.new(0, r) })
        for _, g in ipairs(glows) do
            tw(g.corner, time, { CornerRadius = UDim.new(0, r + g.spread) })
        end
    end

    local function step(sec)
        task.wait(sec)
        if not isAlive() then
            finish()
            return false
        end
        return true
    end

    glowTarget = 0.5
    tw(holder, 0.55, { Position = UDim2.new(0.5, 0, 0, TOP) })
    if not step(0.65) then return end

    glowTarget = 1
    morph(W, H, R_FULL, 0.65, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
    if not step(0.20) then return end
    tw(full, 0.40, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 0.5, 0) })
    tw(logoScale, 0.55, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
    if not step(0.30) then return end

    phase = "load"
    loadStart = os.clock()
    if not step(LOAD_DUR + 0.1) then return end

    phase = "done"
    fill.Size = UDim2.fromScale(1, 1)
    spark.Visible = false
    percentText.Text = "100%"
    statusText.Text = "Ready"
    statusText.TextColor3 = GREEN
    ampTarget = 0.2
    if not step(0.5) then return end

    tw(full, 0.25, { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, -6) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
    morph(COMPACT_W, COMPACT_H, R_COMPACT, 0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
    if not step(0.28) then return end
    tw(compact, 0.35, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 0.5, 0) })
    tw(checkScale, 0.45, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
    if not step(1.0) then return end

    tw(compact, 0.25, { GroupTransparency = 1 })
    morph(SMALL_W, SMALL_H, R_SMALL, 0.40, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
    glowTarget = 0
    if not step(0.40) then return end
    tw(holder, 0.40, { Position = UDim2.new(0.5, 0, 0, -SMALL_H - 30) }, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
    if not step(0.45) then return end
    finish()
end)

-- =============================================================================
-- UNLOAD & CLEANUP HANDLER
-- =============================================================================
ENV.UNLOAD_CASCADE_UI = function()
    ENV.CASCADE_UI_TOKEN = nil
    for _, conn in ipairs(Connections) do
        pcall(function() conn:Disconnect() end)
    end
    for _, fn in ipairs(CleanupHooks) do
        if type(fn) == "function" then
            pcall(fn)
        end
    end
    pcall(function()
        if App and App.Destroy then
            App:Destroy()
        end
    end)
end
