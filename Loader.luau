local env = getgenv()

env.__Denzero = env.__Denzero or {}
env.__Denzero.UI = env.__Denzero.UI or {}

local BASE_URL = "https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/"

-- Development builds: set getgenv().__Denzero.DevPath to a folder in the executor's
-- workspace (e.g. "Denzero/dev/") and the modules are read from there instead of GitHub.
local function Fetch(fileName)
    local devPath = env.__Denzero.DevPath
    if type(devPath) == "string" and readfile and isfile and isfile(devPath .. fileName) then
        return readfile(devPath .. fileName)
    end

    return game:HttpGet(BASE_URL .. fileName)
end

local function Load(fileName)
    local ok, result = pcall(function()
        return loadstring(Fetch(fileName))()
    end)

    if not ok then
        warn(("[Denzero] Failed to load %s: %s"):format(fileName, tostring(result)))
        return nil
    end

    return result
end

local function Cleanup()
    local oldLogic = env.__Denzero.Logic
    local oldWindow = env.__Denzero.UI.Window

    if oldLogic and typeof(oldLogic.Destroy) == "function" then
        local ok, err = pcall(function()
            oldLogic:Destroy()
        end)
        if not ok then
            warn("[Denzero] Logic cleanup failed: " .. tostring(err))
        end
    end

    if oldWindow and typeof(oldWindow.Destroy) == "function" then
        local ok, err = pcall(function()
            oldWindow:Destroy()
        end)
        if not ok then
            warn("[Denzero] Window cleanup failed: " .. tostring(err))
        end
    end

    env.__Denzero.Logic = nil
    env.__Denzero.UI.Window = nil
end

if env.__Denzero.UI.Window or env.__Denzero.Logic then
    Cleanup()
    task.wait(0.5)
end

local Ui = Load("Ui.luau")
local MainLogic = Load("MainLogic.luau")

if not Ui or not MainLogic then
    warn("[Denzero] Aborting: one or more modules failed to load.")
    return
end

-- One logic instance, shared by the UI and the loader
local Logic = MainLogic.new()
env.__Denzero.Logic = Logic

-- Remote control is optional: if it fails to load, everything else still runs
local RemoteModule = Load("Remote.luau")
if RemoteModule then
    local ok, remote = pcall(RemoteModule.new, Logic)
    if ok then
        Logic.Remote = remote
    else
        warn("[Denzero] Remote control disabled: " .. tostring(remote))
    end
end

-- NOTE: dot call, not colon (CreateWindow takes the logic instance as its argument)
local ok, UiItems = pcall(Ui.Functions.CreateWindow, Logic)

if not ok then
    warn("[Denzero] CreateWindow failed: " .. tostring(UiItems))
    Logic:Destroy()
    env.__Denzero.Logic = nil
    return
end

env.__Denzero.UI.Window = UiItems.Window

Logic:Init(UiItems)

if Logic.Remote then
    Logic.Remote:Start()
end

-- Open on Home. WindUI's SelectTab takes the tab's index (Home is the first tab);
-- passing the tab object errors, so keep this cosmetic call from ever blocking startup.
pcall(function()
    UiItems.Window:SelectTab(1)
end)