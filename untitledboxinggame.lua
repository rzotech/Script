-- language: Lua, file: Script/untitledboxinggame.lua, runtime: Luau, target: Untitled Boxing Game (Roblox)
-- =============================================================================
-- RZO HUB - Untitled Boxing Game (UBG) [PERSISTENT CONFIG & RANGE VISUALIZER]
-- UI Framework: WindUI (https://github.com/Footagesus/WindUI)
-- Systems: Packet Interception, Directional Auto-Dodge, Anti-Feint, Auto-Counter
-- Features: JSON Config Auto-Save/Load, POV Camera Controls, 3D Floor Range Ring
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

local LocalPlayer = Players.LocalPlayer
local PlayerScripts = LocalPlayer:WaitForChild("PlayerScripts")
local CurrentCamera = Workspace.CurrentCamera or Workspace:WaitForChild("Camera")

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
    AutoCounter = true,
    AutoCounterDistance = 7.5,
    M1Delay = 0.30,
    M2Delay = 0.34,
    UltDelay = 0.36,
    ConfigVersion = 2,
    PingAdaptive = true,
    SmartStaminaGuard = true,
    MinStaminaToDodge = 15,
    NoReverseInputs = false,
    InfiniteAbility = false,
    GhostAbilityCounter = false,
    -- New Settings
    ShowRangeCircle = true,
    AttackTelegraph = true,
    EnableFOV = true,
    FieldOfView = 70,
    CameraDistance = 25,
    AutoSave = true,
    EnableNotifications = false,
    ShowToggleIcon = true,
}

-- Lifecycle & Debounce State
local isRunning = true
local saveDebounceThread = nil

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
            M1Delay = Config.M1Delay,
            M2Delay = Config.M2Delay,
            UltDelay = Config.UltDelay,
            ConfigVersion = 2,
            PingAdaptive = Config.PingAdaptive,
            SmartStaminaGuard = Config.SmartStaminaGuard,
            MinStaminaToDodge = Config.MinStaminaToDodge,
            NoReverseInputs = Config.NoReverseInputs,
            InfiniteAbility = Config.InfiniteAbility,
            GhostAbilityCounter = Config.GhostAbilityCounter,
            ShowRangeCircle = Config.ShowRangeCircle,
            AttackTelegraph = Config.AttackTelegraph,
            EnableFOV = Config.EnableFOV,
            FieldOfView = Config.FieldOfView,
            CameraDistance = Config.CameraDistance,
            AutoSave = Config.AutoSave,
            EnableNotifications = Config.EnableNotifications,
            ShowToggleIcon = Config.ShowToggleIcon,
        }
        writefile(CONFIG_FILE, HttpService:JSONEncode(data))
    end)
end

-- Debounced config save prevents disk I/O stutter during slider drags
local function scheduleSaveConfig()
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
        -- Migrate untouched legacy v1 M2Delay (0.45s) to faster v2 tuning (0.34s)
        if not res.ConfigVersion then
            if res.M2Delay == 0.45 then Config.M2Delay = 0.34 end
            if res.UltDelay == 0.38 then Config.UltDelay = 0.36 end
            Config.ConfigVersion = 2
        end
        return true
    end
    return false
end

-- Attempt Auto-Load on startup
loadConfigFromDisk()

-- External UI Framework (fail-closed if HttpGet / loadstring fails)
local uiOk, WindUI = pcall(function()
    local src = game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua")
    local fn, err = loadstring(src)
    if not fn then error(err or "loadstring failed") end
    return fn()
end)
if not uiOk or type(WindUI) ~= "table" then
    warn("[RZO HUB] Failed to load WindUI:", tostring(WindUI))
    ENV.LOADED_RZOUBG = nil
    return
end

-- Compact Notification Helper
local function notifyUser(title, content, icon)
    if not Config.EnableNotifications then return end
    pcall(function()
        WindUI:Notify({
            Title = title,
            Content = content,
            Icon = icon or "info",
            Duration = 1.2,
        })
    end)
end

-- Window Initialization (Acrylic disabled for lightweight FPS performance)
local OPEN_BTN_GRADIENT = ColorSequence.new(
    Color3.fromRGB(235, 55, 75),
    Color3.fromRGB(255, 165, 50)
)

local Window = WindUI:CreateWindow({
    Title = "RZO HUB",
    SubTitle = "Untitled Boxing Game",
    Author = "RZO",
    Icon = "swords",
    Folder = "RZOHub_UBG",
    Size = UDim2.fromOffset(540, 420),
    Transparent = true,
    Theme = "Dark",
    Acrylic = false,
    HideSearchBar = true,
    Resizable = true,
    SideBarWidth = 155,
    ToggleKey = Enum.KeyCode.K,
    OpenButton = {
        Title = "RZO",
        Icon = "swords",
        CornerRadius = UDim.new(1, 0),
        StrokeThickness = 2,
        OnlyMobile = false,
        Draggable = true,
        Enabled = Config.ShowToggleIcon,
        Scale = 0.9,
        Color = OPEN_BTN_GRADIENT,
    },
})

local function applyOpenButtonState(enabled)
    pcall(function()
        Window:EditOpenButton({
            Title = "RZO",
            Icon = "swords",
            CornerRadius = UDim.new(1, 0),
            StrokeThickness = 2,
            OnlyMobile = false,
            Draggable = true,
            Enabled = enabled,
            Color = OPEN_BTN_GRADIENT,
        })
    end)
end
applyOpenButtonState(Config.ShowToggleIcon)

-- Connection Storage for Clean Lifecycle
local Connections = {}
local PropertyLocks = {}

-- Menu Open/Close State & Mouse Unlocker (frees cursor only while UI is open; restores game state on close)
local isMenuOpen = false
local currentToggleKey = Enum.KeyCode.K
local modalGui = nil
local modalBtn = nil
local settingMouseState = false
local lastHookChangeTime = 0

local savedMouseIconEnabled = UserInputService.MouseIconEnabled
local savedMouseBehavior = UserInputService.MouseBehavior

do
    local ok, pGui = pcall(function()
        return LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 5)
    end)
    if ok and pGui then
        modalGui = Instance.new("ScreenGui")
        modalGui.Name = "RZO_MouseUnlocker"
        modalGui.ResetOnSpawn = false
        modalGui.IgnoreGuiInset = true
        modalGui.DisplayOrder = 999999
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
    lastHookChangeTime = os.clock()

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
        applyMouseUnlock()
        task.defer(applyMouseUnlock)
    elseif wasOpen then
        restoreMouseState()
        task.defer(restoreMouseState)
    end
end

local function readWindUIOpenState()
    if type(Window) ~= "table" then return nil end
    local closedFlag = rawget(Window, "Closed")
    if type(closedFlag) == "boolean" then
        return not closedFlag
    end
    local openedFlag = rawget(Window, "Opened")
    if type(openedFlag) == "boolean" then
        return openedFlag
    end
    local uiElems = rawget(Window, "UIElements")
    if type(uiElems) == "table" then
        local mainFrame = uiElems.Main or uiElems.Window or uiElems.Container
        if typeof(mainFrame) == "Instance" then
            local screenGui = mainFrame:FindFirstAncestorWhichIsA("ScreenGui")
            if screenGui and not screenGui.Enabled then
                return false
            end
            if mainFrame:IsA("GuiObject") then
                return mainFrame.Visible
            end
        end
    end
    return nil
end

pcall(function()
    Window:OnOpen(function()
        setMenuOpenState(true)
    end)
end)
pcall(function()
    Window:OnClose(function()
        setMenuOpenState(false)
    end)
end)

-- Also watch WindUI's underlying Main frame & ScreenGui visibility directly if exposed
pcall(function()
    local uiElems = type(Window) == "table" and rawget(Window, "UIElements")
    local mainFrame = type(uiElems) == "table" and (uiElems.Main or uiElems.Window or uiElems.Container)
    if typeof(mainFrame) == "Instance" then
        if mainFrame:IsA("GuiObject") then
            Connections.MainFrameVis = mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
                setMenuOpenState(mainFrame.Visible)
            end)
        end
        local screenGui = mainFrame:FindFirstAncestorWhichIsA("ScreenGui")
        if screenGui then
            Connections.MainGuiEnabled = screenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
                if not screenGui.Enabled then
                    setMenuOpenState(false)
                else
                    local actual = readWindUIOpenState()
                    setMenuOpenState(actual ~= false)
                end
            end)
        end
    end
end)

setMenuOpenState(true)

-- Tabs Declaration: Organized by Function
local Tabs = {
    Combat = Window:Tab({
        Title = "Combat",
        Icon = "swords",
    }),
    Visuals = Window:Tab({
        Title = "Visuals",
        Icon = "eye",
    }),
    Blatant = Window:Tab({
        Title = "Blatant",
        Icon = "flame",
    }),
    Settings = Window:Tab({
        Title = "Settings",
        Icon = "settings",
    }),
}

-- Remotes & Replication References
local RemoteEvents = ReplicatedStorage:WaitForChild("RemoteEvents")
local MobileEvents = ReplicatedStorage:WaitForChild("MobileEvents")
local ReplicateTryAttack = RemoteEvents:WaitForChild("ReplicateTryAttack")

local TryPunch = MobileEvents:WaitForChild("TryPunch")
local TryDash = MobileEvents:WaitForChild("TryDash")
local UseSpecial = MobileEvents:WaitForChild("UseSpecial")

-- State References (non-blocking: if player is still loading, States.ChildAdded binds automatically)
local States = Workspace:WaitForChild("States")
local myState = States:FindFirstChild(LocalPlayer.Name) or States:WaitForChild(LocalPlayer.Name, 2)
local Occupied = myState and myState:FindFirstChild("Occupied") or nil
local PlayerData = myState and myState:FindFirstChild("PlayerData") or nil
local CharacterData = myState and myState:FindFirstChild("CharacterData") or nil

-- Styles Module (safe pcall fallback for partial-sUNC executors)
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

-- Cached Opponent, Local Style & Smart System References
local cachedOpponent = nil
local cachedOppHrp = nil
local cachedOppName = ""
local cachedReverseInputs = false
local cachedMyStyleLower = ""

local cachedStaminaObj = nil
local cachedBlockObj = nil
local cachedStunnedObj = nil
local cachedRagdollObj = nil
local cachedDashingObj = nil
local cachedAttackingObj = nil

local BASELINE_PING_MS = 60
local MIN_EFFECTIVE_DELAY = 0.04
local cachedPingMs = BASELINE_PING_MS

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
            return LocalPlayer:GetNetworkPing() * 2000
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
    -- Compensate excess RTT above baseline without ever adding extra delay at low ping
    return math.clamp((cachedPingMs - BASELINE_PING_MS) * 0.001, 0, 0.22)
end

local function getEffectiveDelay(baseDelay)
    return math.max(MIN_EFFECTIVE_DELAY, baseDelay - getAdaptiveOffsetSec())
end

local function canCounterNow()
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then
        return false
    end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then
        return false
    end
    if cachedDashingObj and cachedDashingObj.Parent and cachedDashingObj.Value == true then
        return false
    end
    if cachedAttackingObj and cachedAttackingObj.Parent and cachedAttackingObj.Value == true then
        return false
    end
    return true
end

local function canExecuteDodge()
    if cachedStunnedObj and cachedStunnedObj.Parent and cachedStunnedObj.Value == true then
        return false
    end
    if cachedRagdollObj and cachedRagdollObj.Parent and cachedRagdollObj.Value == true then
        return false
    end
    if Config.SmartStaminaGuard and cachedStaminaObj and cachedStaminaObj.Parent then
        if tonumber(cachedStaminaObj.Value) and cachedStaminaObj.Value < Config.MinStaminaToDodge then
            return false
        end
    end
    return true
end

local function refreshOpponentCache()
    local locked = Occupied and Occupied:FindFirstChild("LockedOn") and Occupied.LockedOn.Value
    if locked and locked ~= cachedOpponent then
        cachedOpponent = locked
        cachedOppName = locked.Name
        cachedOppHrp = locked:FindFirstChild("HumanoidRootPart")
    elseif not locked then
        cachedOpponent = nil
        cachedOppName = ""
        cachedOppHrp = nil
    end
end

-- Floor Range Ring Adornment & Telegraph Colors
local COLOR_RANGE_IN       = Color3.fromRGB(50, 255, 100)
local COLOR_RANGE_OUT      = Color3.fromRGB(255, 50, 50)
local COLOR_TELEGRAPH_M1   = Color3.fromRGB(255, 225, 50)
local COLOR_TELEGRAPH_M2   = Color3.fromRGB(255, 145, 30)
local COLOR_TELEGRAPH_ULT  = Color3.fromRGB(190, 70, 255)
local COLOR_TELEGRAPH_FEINT = Color3.fromRGB(70, 170, 255)

local telegraphUntil = 0
local telegraphResetThread = nil

local rangeCircle = Instance.new("CylinderHandleAdornment")
rangeCircle.Name = "RZORangeIndicator"
rangeCircle.Height = 0.05
rangeCircle.Radius = Config.AutoDodgeDistance
rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
rangeCircle.Color3 = COLOR_RANGE_OUT
rangeCircle.Transparency = 0.35
rangeCircle.CFrame = CFrame.new(0, -2.8, 0) * CFrame.Angles(math.rad(90), 0, 0)
rangeCircle.AlwaysOnTop = true
rangeCircle.ZIndex = 5
rangeCircle.Visible = false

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
    if myHrp then
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
        rangeCircle.Adornee = myHrp
        rangeCircle.Parent = myHrp
    end
end
setupRangeCircleAdornee()

-- Slip-Dash Execution (Immediate Fire & Atomic Reset)
local function executeSlipDash(targetDirection)
    activeSpoofVector = targetDirection
    TryDash:Fire()
    task.defer(function()
        activeSpoofVector = nil
    end)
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

-- Event-Driven Camera Override (zero per-frame polling, zero FOV oscillation/jitter)
local settingFOV = false
local settingZoom = false

local function bindCameraSignals(cam)
    if Connections.FOVLock then
        Connections.FOVLock:Disconnect()
        Connections.FOVLock = nil
    end
    if not cam then return end
    Connections.FOVLock = cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
        if not isRunning or settingFOV or not Config.EnableFOV then return end
        if cam.FieldOfView ~= Config.FieldOfView then
            settingFOV = true
            cam.FieldOfView = Config.FieldOfView
            settingFOV = false
        end
    end)
end

local function applyCameraSettings()
    pcall(function()
        CurrentCamera = Workspace.CurrentCamera
        if CurrentCamera then
            bindCameraSignals(CurrentCamera)
            if Config.EnableFOV and CurrentCamera.FieldOfView ~= Config.FieldOfView then
                settingFOV = true
                CurrentCamera.FieldOfView = Config.FieldOfView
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

Connections.CameraChanged = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    CurrentCamera = Workspace.CurrentCamera
    applyCameraSettings()
end)

Connections.ZoomLock = LocalPlayer:GetPropertyChangedSignal("CameraMaxZoomDistance"):Connect(function()
    if not isRunning or settingZoom then return end
    if LocalPlayer.CameraMaxZoomDistance ~= Config.CameraDistance then
        settingZoom = true
        LocalPlayer.CameraMaxZoomDistance = Config.CameraDistance
        settingZoom = false
    end
end)

-- Keep cursor unlocked only while UI is open; track game's desired mouse state so closing restores it cleanly
Connections.MouseIconLock = UserInputService:GetPropertyChangedSignal("MouseIconEnabled"):Connect(function()
    if not isRunning or not isMenuOpen or settingMouseState then return end
    if not UserInputService.MouseIconEnabled then
        savedMouseIconEnabled = false
        settingMouseState = true
        UserInputService.MouseIconEnabled = true
        settingMouseState = false
    end
end)

Connections.MouseBehaviorLock = UserInputService:GetPropertyChangedSignal("MouseBehavior"):Connect(function()
    if not isRunning or not isMenuOpen or settingMouseState then return end
    local current = UserInputService.MouseBehavior
    if current ~= Enum.MouseBehavior.Default then
        savedMouseBehavior = current
        settingMouseState = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        settingMouseState = false
    end
end)

-- Sync menu state on toggle key (checks after WindUI animation/state flip)
Connections.MenuToggleSync = UserInputService.InputBegan:Connect(function(input)
    if not isRunning then return end
    if input.KeyCode ~= currentToggleKey then return end
    local pressTime = os.clock()
    local function syncFromWindow()
        if not isRunning then return end
        local actualOpen = readWindUIOpenState()
        if actualOpen ~= nil then
            if actualOpen ~= isMenuOpen then
                setMenuOpenState(actualOpen)
            elseif actualOpen then
                applyMouseUnlock()
            end
        elseif lastHookChangeTime < pressTime then
            setMenuOpenState(not isMenuOpen)
        end
    end
    task.defer(syncFromWindow)
    task.delay(0.25, syncFromWindow)
end)

applyCameraSettings()

-- =============================================================================
-- UI: MATCH TELEMETRY & LIVE RANGE
-- =============================================================================

Tabs.Combat:Section({ Title = "Live Match Telemetry" })

local TelemetryParagraph = Tabs.Combat:Paragraph({
    Title = "Combat Status",
    Desc = "Opponent: None\nDistance: Out of Range\nRange Gate: Waiting\nYour Style: N/A\nOpponent Style: N/A\nReverse Inputs: Clear",
})

local lastTelemetryDesc = ""

local function updateTelemetryUI()
    refreshPingCache()

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
    end

    if not cachedOpponent then
        if rangeCircle.Visible and os.clock() >= telegraphUntil then
            rangeCircle.Visible = false
        end
        if isMenuOpen then
            local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
            local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
            local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
            local pingText = Config.PingAdaptive
                and string.format("%dms (%+dms comp)", roundedPing, -pingOffsetMs)
                or string.format("%dms (Static)", roundedPing)
            local staminaText = (cachedStaminaObj and cachedStaminaObj.Parent)
                and string.format("%.0f", tonumber(cachedStaminaObj.Value) or 0)
                or "N/A"
            local guardText = (cachedBlockObj and cachedBlockObj.Parent)
                and string.format(" | Guard: %.0f", tonumber(cachedBlockObj.Value) or 0)
                or ""
            local idleDesc = string.format(
                "Opponent: None\nDistance: Out of Range\nRange Gate: Waiting\nYour Style: N/A\nOpponent Style: N/A\nPing: %s | Stamina: %s%s\nReverse Inputs: %s",
                pingText,
                staminaText,
                guardText,
                reverseStatus
            )
            if lastTelemetryDesc ~= idleDesc then
                lastTelemetryDesc = idleDesc
                TelemetryParagraph:SetDesc(idleDesc)
            end
        end
        return
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = cachedOpponent:FindFirstChild("HumanoidRootPart")
    end

    local currentDist = (cachedOppHrp and myHrp) and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position) or nil

    -- Always keep lightweight 3D Floor Ring updated; skip WindUI text layout rebuilds while menu is hidden
    updateRangeCircleColor(currentDist)
    if not isMenuOpen then
        return
    end

    local reverseStatus = cachedReverseInputs and "ACTIVE" or "Clear"
    local roundedPing = math.floor(cachedPingMs / 5 + 0.5) * 5
    local pingOffsetMs = math.floor(getAdaptiveOffsetSec() * 1000 + 0.5)
    local pingText = Config.PingAdaptive
        and string.format("%dms (%+dms comp)", roundedPing, -pingOffsetMs)
        or string.format("%dms (Static)", roundedPing)
    local staminaText = (cachedStaminaObj and cachedStaminaObj.Parent)
        and string.format("%.0f", tonumber(cachedStaminaObj.Value) or 0)
        or "N/A"
    local guardText = (cachedBlockObj and cachedBlockObj.Parent)
        and string.format(" | Guard: %.0f", tonumber(cachedBlockObj.Value) or 0)
        or ""

    local roundedDist = currentDist and (math.floor(currentDist * 2 + 0.5) * 0.5) or nil
    local distText = roundedDist and string.format("%.1f studs", roundedDist) or "Out of Range"
    local inDodgeRange = currentDist and (currentDist <= Config.AutoDodgeDistance)
    local gateStatus = inDodgeRange and "IN RANGE" or "OUT OF RANGE"

    local myStyleName = (PlayerData and PlayerData:FindFirstChild("Style") and PlayerData.Style.Value) or "N/A"
    local myShort = (StylesModule[myStyleName] and StylesModule[myStyleName].ShortName) or myStyleName

    local oppState = States:FindFirstChild(cachedOppName)
    local oppStyleName = (oppState and oppState:FindFirstChild("PlayerData") and oppState.PlayerData:FindFirstChild("Style") and oppState.PlayerData.Style.Value) or "N/A"
    local oppShort = (StylesModule[oppStyleName] and StylesModule[oppStyleName].ShortName) or oppStyleName

    local newDesc = string.format(
        "Opponent: %s\nDistance: %s\nRange Gate: %s\nYour Style: %s (%s)\nOpponent Style: %s (%s)\nPing: %s | Stamina: %s%s\nReverse Inputs: %s",
        cachedOppName,
        distText,
        gateStatus,
        myStyleName,
        myShort,
        oppStyleName,
        oppShort,
        pingText,
        staminaText,
        guardText,
        reverseStatus
    )

    if newDesc ~= lastTelemetryDesc then
        lastTelemetryDesc = newDesc
        TelemetryParagraph:SetDesc(newDesc)
    end
end

-- Throttled UI Telemetry Loop (0.75s saves frame budget; local flag prevents double-loop on reload)
task.spawn(function()
    while isRunning and ENV.LOADED_RZOUBG do
        pcall(updateTelemetryUI)
        task.wait(0.75)
    end
end)

-- State Binder (handles initial bind and state-folder recreation on round reset)
local function bindPlayerState(stateFolder)
    if not stateFolder then return end
    myState = stateFolder
    Occupied = stateFolder:WaitForChild("Occupied", 5)
    PlayerData = stateFolder:WaitForChild("PlayerData", 5)
    CharacterData = stateFolder:WaitForChild("CharacterData", 5)

    if Connections.ReverseInputs then
        Connections.ReverseInputs:Disconnect()
        Connections.ReverseInputs = nil
    end
    if Connections.LockedOn then
        Connections.LockedOn:Disconnect()
        Connections.LockedOn = nil
    end
    if Connections.MyStyle then
        Connections.MyStyle:Disconnect()
        Connections.MyStyle = nil
    end

    if PlayerData then
        local styleVal = PlayerData:FindFirstChild("Style")
        if styleVal then
            cachedMyStyleLower = tostring(styleVal.Value):lower()
            Connections.MyStyle = styleVal.Changed:Connect(function(newStyle)
                cachedMyStyleLower = tostring(newStyle):lower()
            end)
        end
    end

    if Occupied then
        local rev = Occupied:FindFirstChild("ReverseInputs")
        if rev then
            cachedReverseInputs = rev.Value
            Connections.ReverseInputs = rev.Changed:Connect(function(v)
                cachedReverseInputs = v
            end)
            if Config.NoReverseInputs then
                setPropertyLock(rev, false)
            end
        end

        local locked = Occupied:FindFirstChild("LockedOn")
        if locked then
            Connections.LockedOn = locked:GetPropertyChangedSignal("Value"):Connect(function()
                refreshOpponentCache()
                updateTelemetryUI()
            end)
        end

        cachedStunnedObj = Occupied:FindFirstChild("Stunned")
        cachedRagdollObj = Occupied:FindFirstChild("Ragdolled")
        cachedDashingObj = Occupied:FindFirstChild("Dashing")
        cachedAttackingObj = Occupied:FindFirstChild("Attacking")
    else
        cachedStunnedObj = nil
        cachedRagdollObj = nil
        cachedDashingObj = nil
        cachedAttackingObj = nil
    end

    if CharacterData then
        cachedStaminaObj = findFirstChildByNames(CharacterData, { "Stamina", "CurrentStamina", "Energy" })
        cachedBlockObj = findFirstChildByNames(CharacterData, { "BlockHealth", "Guard", "Block", "Shield" })
        if Config.InfiniteAbility then
            local energy = CharacterData:FindFirstChild("AbilityEnergy")
            if energy then
                setPropertyLock(energy, 100)
            end
        end
    else
        cachedStaminaObj = nil
        cachedBlockObj = nil
    end

    refreshOpponentCache()
    updateTelemetryUI()
end

bindPlayerState(myState)

Connections.StateAdded = States.ChildAdded:Connect(function(child)
    if child.Name == LocalPlayer.Name then
        bindPlayerState(child)
    end
end)

-- Character Watcher
Connections.CharAdded = LocalPlayer.CharacterAdded:Connect(function(char)
    myChar = char
    myHrp = char:WaitForChild("HumanoidRootPart", 5)
    setupRangeCircleAdornee()
    applyCameraSettings()
end)

-- =============================================================================
-- UI: COMBAT TOGGLES
-- =============================================================================

Tabs.Combat:Section({ Title = "Combat Assistance" })

local ToggleAutoDodge = Tabs.Combat:Toggle({
    Title = "Auto Dodge",
    Desc = "Automatically dodges incoming light, heavy, and ultimate attacks",
    Value = Config.AutoDodge,
    Callback = function(v)
        Config.AutoDodge = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local ToggleDirDodge = Tabs.Combat:Toggle({
    Title = "Directional Dodge",
    Desc = "Slips in the optimal direction based on opponent's attacking fist",
    Value = Config.DirectionalDodge,
    Callback = function(v)
        Config.DirectionalDodge = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local ToggleAntiFeint = Tabs.Combat:Toggle({
    Title = "Anti-Feint",
    Desc = "Prevents dodging feinted punches and punishes heavy feints instantly",
    Value = Config.AntiFeint,
    Callback = function(v)
        Config.AntiFeint = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local ToggleAutoCounter = Tabs.Combat:Toggle({
    Title = "Auto Counter M2",
    Desc = "Instantly punches on incoming heavy attack startup frames",
    Value = Config.AutoCounter,
    Callback = function(v)
        Config.AutoCounter = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local ToggleStaminaGuard = Tabs.Combat:Toggle({
    Title = "Smart Stamina Guard",
    Desc = "Skips Auto Dodge when stunned or stamina drops below threshold",
    Value = Config.SmartStaminaGuard,
    Callback = function(v)
        Config.SmartStaminaGuard = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderMinStamina = Tabs.Combat:Slider({
    Title = "Min Dodge Stamina",
    Desc = "Minimum stamina required before Auto Dodge triggers (0 - 50)",
    Step = 1,
    Value = {
        Min = 0,
        Max = 50,
        Default = Config.MinStaminaToDodge,
    },
    Callback = function(v)
        Config.MinStaminaToDodge = math.clamp(math.floor((tonumber(v) or 15) + 0.5), 0, 50)
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

-- =============================================================================
-- UI: ACTIVATION RANGES
-- =============================================================================
Tabs.Combat:Section({ Title = "Activation Ranges (Studs)" })

local ToggleEnforceDist = Tabs.Combat:Toggle({
    Title = "Enforce Distance Gate",
    Desc = "Only trigger combat modules when opponent is within configured range",
    Value = Config.EnforceDistance,
    Callback = function(v)
        Config.EnforceDistance = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderAutoDodgeDist = Tabs.Combat:Slider({
    Title = "Auto Dodge Max Range",
    Desc = "Maximum opponent distance to trigger Auto Dodge (1.0 - 15.0 studs)",
    Step = 0.1,
    Value = {
        Min = 1.0,
        Max = 15.0,
        Default = Config.AutoDodgeDistance,
    },
    Callback = function(v)
        Config.AutoDodgeDistance = tonumber(string.format("%.1f", v)) or v
        rangeCircle.Radius = Config.AutoDodgeDistance
        rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderAntiFeintDist = Tabs.Combat:Slider({
    Title = "Anti-Feint Max Range",
    Desc = "Maximum opponent distance to trigger Anti-Feint (1.0 - 15.0 studs)",
    Step = 0.1,
    Value = {
        Min = 1.0,
        Max = 15.0,
        Default = Config.AntiFeintDistance,
    },
    Callback = function(v)
        Config.AntiFeintDistance = tonumber(string.format("%.1f", v)) or v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderAutoCounterDist = Tabs.Combat:Slider({
    Title = "Auto Counter Max Range",
    Desc = "Maximum opponent distance to trigger Auto Counter M2 (1.0 - 15.0 studs)",
    Step = 0.1,
    Value = {
        Min = 1.0,
        Max = 15.0,
        Default = Config.AutoCounterDistance,
    },
    Callback = function(v)
        Config.AutoCounterDistance = tonumber(string.format("%.1f", v)) or v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

-- =============================================================================
-- UI: TIMING CALIBRATION
-- =============================================================================
Tabs.Combat:Section({ Title = "Timing Calibration (Seconds)" })

local TogglePingAdaptive = Tabs.Combat:Toggle({
    Title = "Ping-Adaptive Timing",
    Desc = "Automatically compensates dodge delays using live server ping",
    Value = Config.PingAdaptive,
    Callback = function(v)
        Config.PingAdaptive = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderM1 = Tabs.Combat:Slider({
    Title = "M1 Dodge Delay",
    Desc = "Latency compensation for standard light attacks",
    Step = 0.01,
    Value = {
        Min = 0.05,
        Max = 0.60,
        Default = Config.M1Delay,
    },
    Callback = function(v)
        Config.M1Delay = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderM2 = Tabs.Combat:Slider({
    Title = "M2 Dodge Delay",
    Desc = "Latency compensation for heavy windup attacks",
    Step = 0.01,
    Value = {
        Min = 0.05,
        Max = 0.60,
        Default = Config.M2Delay,
    },
    Callback = function(v)
        Config.M2Delay = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderUlt = Tabs.Combat:Slider({
    Title = "Ultimate Dodge Delay",
    Desc = "Latency compensation for ultimate attacks",
    Step = 0.01,
    Value = {
        Min = 0.05,
        Max = 0.60,
        Default = Config.UltDelay,
    },
    Callback = function(v)
        Config.UltDelay = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

-- =============================================================================
-- UI: VISUALS & CAMERA SETTINGS
-- =============================================================================
Tabs.Visuals:Section({ Title = "3D Range Visualizer" })

local ToggleRangeCircle = Tabs.Visuals:Toggle({
    Title = "Show Floor Range Circle",
    Desc = "Floor ring around character: Red = Outside range, Green = Inside range",
    Value = Config.ShowRangeCircle,
    Callback = function(v)
        Config.ShowRangeCircle = v
        if not v then
            rangeCircle.Visible = false
        else
            updateRangeCircleColor()
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local ToggleAttackTelegraph = Tabs.Visuals:Toggle({
    Title = "Attack Telegraph Flash",
    Desc = "Flashes ring by attack type (Yellow M1 / Orange M2 / Purple Ult / Blue Feint)",
    Value = Config.AttackTelegraph,
    Callback = function(v)
        Config.AttackTelegraph = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

Tabs.Visuals:Section({ Title = "POV & Camera Controls" })

local ToggleEnableFOV = Tabs.Visuals:Toggle({
    Title = "Lock Field of View",
    Desc = "Prevents the game from resetting camera FOV during dashes, punches, or ultimates",
    Value = Config.EnableFOV,
    Callback = function(v)
        Config.EnableFOV = v
        if v then
            applyCameraSettings()
        elseif CurrentCamera then
            CurrentCamera.FieldOfView = 70
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderFOV = Tabs.Visuals:Slider({
    Title = "Field of View (FOV)",
    Desc = "Adjust camera viewing angle (30 - 120)",
    Step = 1,
    Value = {
        Min = 30,
        Max = 120,
        Default = Config.FieldOfView,
    },
    Callback = function(v)
        local fov = math.clamp(math.floor((tonumber(v) or 70) + 0.5), 30, 120)
        Config.FieldOfView = fov
        if Config.EnableFOV then
            local cam = Workspace.CurrentCamera
            if cam then
                CurrentCamera = cam
                settingFOV = true
                cam.FieldOfView = fov
                settingFOV = false
            end
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

local SliderCamZoom = Tabs.Visuals:Slider({
    Title = "Camera Zoom Distance",
    Desc = "Maximum camera distance from character (10 - 120 studs)",
    Step = 1,
    Value = {
        Min = 10,
        Max = 120,
        Default = Config.CameraDistance,
    },
    Callback = function(v)
        local dist = math.clamp(math.floor((tonumber(v) or 25) + 0.5), 10, 120)
        Config.CameraDistance = dist
        if LocalPlayer then
            settingZoom = true
            LocalPlayer.CameraMaxZoomDistance = dist
            settingZoom = false
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

-- =============================================================================
-- UI: SETTINGS, PRESETS & LIFECYCLE
-- =============================================================================

-- Forward-declared toggles so Load/Preset callbacks can sync them
local ToggleNoReverse, ToggleGhostCounter, ToggleInfiniteAbility, ToggleFloatingIcon

local function applyCombatPreset(label, m1, m2, ult, dodgeDist, feintDist, counterDist)
    Config.M1Delay = m1
    Config.M2Delay = m2
    Config.UltDelay = ult
    Config.AutoDodgeDistance = dodgeDist
    Config.AntiFeintDistance = feintDist
    Config.AutoCounterDistance = counterDist
    Config.EnforceDistance = true
    rangeCircle.Radius = dodgeDist
    rangeCircle.InnerRadius = math.max(0.1, dodgeDist - 0.25)
    pcall(function()
        SliderM1:SetValue(m1)
        SliderM2:SetValue(m2)
        SliderUlt:SetValue(ult)
        SliderAutoDodgeDist:SetValue(dodgeDist)
        SliderAntiFeintDist:SetValue(feintDist)
        SliderAutoCounterDist:SetValue(counterDist)
        ToggleEnforceDist:SetValue(true)
    end)
    if Config.AutoSave then scheduleSaveConfig() end
    notifyUser("Preset Applied", label .. " timings & ranges active.", "zap")
end

Tabs.Settings:Section({ Title = "Combat Presets" })

Tabs.Settings:Button({
    Title = "Safe / Legit Preset",
    Desc = "Natural reaction delays (M1 0.34s / M2 0.38s) and tighter range",
    Callback = function()
        applyCombatPreset("Safe / Legit", 0.34, 0.38, 0.40, 7.5, 7.0, 6.5)
    end,
})

Tabs.Settings:Button({
    Title = "Balanced (Default Preset)",
    Desc = "Standard factory timings (M1 0.30s / M2 0.34s / Ult 0.36s)",
    Callback = function()
        applyCombatPreset("Balanced", 0.30, 0.34, 0.36, 8.5, 8.0, 7.5)
    end,
})

Tabs.Settings:Button({
    Title = "Aggressive / Fast Preset",
    Desc = "Snappy dodge & max counter reach (M1 0.24s / M2 0.28s)",
    Callback = function()
        applyCombatPreset("Aggressive", 0.24, 0.28, 0.30, 9.5, 9.0, 8.5)
    end,
})

Tabs.Settings:Section({ Title = "Configuration & Preferences" })

local ToggleAutoSave = Tabs.Settings:Toggle({
    Title = "Auto-Save Settings",
    Desc = "Automatically saves toggles and sliders when changed",
    Value = Config.AutoSave,
    Callback = function(v)
        Config.AutoSave = v
        if v then scheduleSaveConfig() end
    end,
})

local ToggleNotifications = Tabs.Settings:Toggle({
    Title = "Enable Alert Notifications",
    Desc = "Silences popups when disabled to keep screen clean",
    Value = Config.EnableNotifications,
    Callback = function(v)
        Config.EnableNotifications = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

Tabs.Settings:Button({
    Title = "Save Settings Now",
    Desc = "Saves current configuration to RZOHub/ubg_config.json",
    Callback = function()
        saveConfigToDisk()
        notifyUser("Config Saved", "All settings saved successfully to disk.", "check")
    end,
})

Tabs.Settings:Button({
    Title = "Load Saved Settings",
    Desc = "Restores configuration from RZOHub/ubg_config.json",
    Callback = function()
        if loadConfigFromDisk() then
            rangeCircle.Radius = Config.AutoDodgeDistance
            rangeCircle.InnerRadius = math.max(0.1, Config.AutoDodgeDistance - 0.25)
            pcall(function()
                ToggleAutoDodge:SetValue(Config.AutoDodge)
                ToggleDirDodge:SetValue(Config.DirectionalDodge)
                ToggleAntiFeint:SetValue(Config.AntiFeint)
                ToggleAutoCounter:SetValue(Config.AutoCounter)
                ToggleStaminaGuard:SetValue(Config.SmartStaminaGuard)
                TogglePingAdaptive:SetValue(Config.PingAdaptive)
                ToggleRangeCircle:SetValue(Config.ShowRangeCircle)
                ToggleAttackTelegraph:SetValue(Config.AttackTelegraph)
                ToggleEnforceDist:SetValue(Config.EnforceDistance)
                ToggleEnableFOV:SetValue(Config.EnableFOV)
                ToggleAutoSave:SetValue(Config.AutoSave)
                ToggleNotifications:SetValue(Config.EnableNotifications)
                if ToggleFloatingIcon then ToggleFloatingIcon:SetValue(Config.ShowToggleIcon) end
                if ToggleNoReverse then ToggleNoReverse:SetValue(Config.NoReverseInputs) end
                if ToggleGhostCounter then ToggleGhostCounter:SetValue(Config.GhostAbilityCounter) end
                if ToggleInfiniteAbility then ToggleInfiniteAbility:SetValue(Config.InfiniteAbility) end
                SliderMinStamina:SetValue(Config.MinStaminaToDodge)
                SliderAutoDodgeDist:SetValue(Config.AutoDodgeDistance)
                SliderAntiFeintDist:SetValue(Config.AntiFeintDistance)
                SliderAutoCounterDist:SetValue(Config.AutoCounterDistance)
                SliderFOV:SetValue(Config.FieldOfView)
                SliderCamZoom:SetValue(Config.CameraDistance)
                SliderM1:SetValue(Config.M1Delay)
                SliderM2:SetValue(Config.M2Delay)
                SliderUlt:SetValue(Config.UltDelay)
            end)
            if Occupied and Occupied:FindFirstChild("ReverseInputs") then
                setPropertyLock(Occupied.ReverseInputs, Config.NoReverseInputs and false or nil)
            end
            if CharacterData and CharacterData:FindFirstChild("AbilityEnergy") then
                setPropertyLock(CharacterData.AbilityEnergy, Config.InfiniteAbility and 100 or nil)
            end
            applyCameraSettings()
            applyOpenButtonState(Config.ShowToggleIcon)
            notifyUser("Config Loaded", "Loaded saved preferences.", "folder")
        else
            notifyUser("No Config", "No saved configuration file found.", "alert-triangle")
        end
    end,
})

Tabs.Settings:Section({ Title = "Menu & Lifecycle" })

ToggleFloatingIcon = Tabs.Settings:Toggle({
    Title = "Floating Toggle Icon",
    Desc = "Draggable button on screen to open or close the menu",
    Value = Config.ShowToggleIcon,
    Callback = function(v)
        Config.ShowToggleIcon = v
        applyOpenButtonState(v)
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

Tabs.Settings:Keybind({
    Title = "Menu Toggle Key",
    Desc = "Change the keybind used to show or hide the hub",
    Value = "K",
    Callback = function(v)
        pcall(function()
            local key = typeof(v) == "EnumItem" and v or Enum.KeyCode[tostring(v)]
            if key then
                currentToggleKey = key
                Window:SetToggleKey(key)
            end
        end)
    end,
})

Tabs.Settings:Button({
    Title = "Unload Script",
    Desc = "Disconnects all hooks, restores camera/movement, and closes the UI",
    Callback = function()
        if ENV.UNLOAD_RZOUBG then
            ENV.UNLOAD_RZOUBG()
        end
    end,
})

-- =============================================================================
-- UI CONFIGURATION: TAB 2 (BLATANT)
-- =============================================================================

Tabs.Blatant:Section({ Title = "Combat Overrides" })

ToggleNoReverse = Tabs.Blatant:Toggle({
    Title = "No Reverse Inputs",
    Desc = "Locks ReverseInputs to false to eliminate Trickster confusion",
    Value = Config.NoReverseInputs,
    Callback = function(v)
        Config.NoReverseInputs = v
        if Occupied and Occupied:FindFirstChild("ReverseInputs") then
            setPropertyLock(Occupied.ReverseInputs, v and false or nil)
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

ToggleGhostCounter = Tabs.Blatant:Toggle({
    Title = "Ghost Ability Counter",
    Desc = "Automatically fires Ghost style special push during attacks",
    Value = Config.GhostAbilityCounter,
    Callback = function(v)
        if v and cachedMyStyleLower ~= "ghost" then
            notifyUser("Ghost Ability", "Equip Ghost style for this feature.", "alert-triangle")
        end
        Config.GhostAbilityCounter = v
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

ToggleInfiniteAbility = Tabs.Blatant:Toggle({
    Title = "Infinite Ability Energy (Client)",
    Desc = "Freezes local AbilityEnergy value to 100%",
    Value = Config.InfiniteAbility,
    Callback = function(v)
        Config.InfiniteAbility = v
        if CharacterData and CharacterData:FindFirstChild("AbilityEnergy") then
            setPropertyLock(CharacterData.AbilityEnergy, v and 100 or nil)
        end
        if Config.AutoSave then scheduleSaveConfig() end
    end,
})

-- =============================================================================
-- HIGH-PERFORMANCE ATTACK INTERCEPTION ENGINE
-- =============================================================================

local activeDodgeThread = nil
local dodgeGeneration = 0
local HEAVY_COUNTER_ARGS = { IsHeavy = true }
local MAX_FEATURE_RANGE = 15.0

local function cancelPendingDodge()
    dodgeGeneration = dodgeGeneration + 1
    if activeDodgeThread then
        pcall(task.cancel, activeDodgeThread)
        activeDodgeThread = nil
    end
end

local function executeScheduledDodge(token, attackerCharacter)
    activeDodgeThread = nil
    if token ~= dodgeGeneration then return end
    if not isRunning or not Config.AutoDodge then return end
    if not cachedOpponent or cachedOpponent ~= attackerCharacter then return end
    if not myHrp or not myHrp.Parent or not cachedOppHrp or not cachedOppHrp.Parent then return end
    if Config.EnforceDistance and getHorizontalDistance(myHrp.Position, cachedOppHrp.Position) > Config.AutoDodgeDistance then
        return
    end
    if not canExecuteDodge() then return end
    performDirectionalDodge(attackerCharacter)
end

local function scheduleDodge(delaySec, attackerCharacter)
    cancelPendingDodge()
    local token = dodgeGeneration
    activeDodgeThread = task.delay(delaySec, executeScheduledDodge, token, attackerCharacter)
end

Connections.ReplicateAttack = ReplicateTryAttack.OnClientEvent:Connect(function(payload)
    if type(payload) ~= "table" then return end

    local attackerCharacter = payload[2]
    if not attackerCharacter or attackerCharacter ~= cachedOpponent then
        return
    end

    if not myHrp or not myHrp.Parent then
        myChar = LocalPlayer.Character
        myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myHrp then return end
    end

    if not cachedOppHrp or not cachedOppHrp.Parent then
        cachedOppHrp = attackerCharacter:FindFirstChild("HumanoidRootPart")
        if not cachedOppHrp then return end
    end

    -- Horizontal (XZ) distance matches the 2D floor range circle 1:1
    local currentDistance = getHorizontalDistance(myHrp.Position, cachedOppHrp.Position)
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

    -- Feint Handling: only intercepts when AntiFeint is enabled; never auto-punishes if AutoCounter is off
    if isFeint then
        flashAttackTelegraph(COLOR_TELEGRAPH_FEINT, 0.30)
        if not Config.AntiFeint then
            return
        end
        cancelPendingDodge()

        local inFeintRange = (not Config.EnforceDistance) or (currentDistance <= Config.AntiFeintDistance)
        local inDodgeRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoDodgeDistance)
        if inFeintRange then
            if isHeavy and Config.AutoCounter and canCounterNow() then
                TryPunch:Fire(cachedReverseInputs and HEAVY_COUNTER_ARGS or nil)
            elseif (not isHeavy) and Config.AutoDodge and inDodgeRange and canExecuteDodge() then
                scheduleDodge(getEffectiveDelay(Config.M1Delay), attackerCharacter)
            end
        end
        return
    end

    -- Auto Counter on Heavy Windup Startup: strictly gated by Config.AutoCounter; falls through to AutoDodge if busy
    local inCounterRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoCounterDistance)
    if isHeavy and Config.AutoCounter and inCounterRange and canCounterNow() then
        cancelPendingDodge()
        TryPunch:Fire(cachedReverseInputs and HEAVY_COUNTER_ARGS or nil)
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

    -- Auto Dodge Gate: strictly matched to floor circle radius + Smart Stamina/Stunned Guard
    local inDodgeRange = (not Config.EnforceDistance) or (currentDistance <= Config.AutoDodgeDistance)
    if not Config.AutoDodge or not inDodgeRange or not canExecuteDodge() then
        return
    end

    local baseDelay = isUltimate and Config.UltDelay or (isHeavy and Config.M2Delay or Config.M1Delay)
    scheduleDodge(getEffectiveDelay(baseDelay), attackerCharacter)
end)

-- Unload & Cleanup Handler
ENV.UNLOAD_RZOUBG = function()
    isRunning = false
    setMenuOpenState(false)
    pcall(function()
        local cam = Workspace.CurrentCamera
        if cam then
            settingFOV = true
            cam.FieldOfView = 70
            settingFOV = false
        end
    end)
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
    cancelPendingDodge()
    if rangeCircle then
        pcall(function() rangeCircle:Destroy() end)
    end
    if modalGui then
        pcall(function() modalGui:Destroy() end)
        modalGui = nil
        modalBtn = nil
    end
    if Controls and rawGetMoveVector then
        Controls.GetMoveVector = rawGetMoveVector
    end
    pcall(function() Window:Destroy() end)
    ENV.LOADED_RZOUBG = nil
end

notifyUser("RZO HUB", "Ready.", "zap")
