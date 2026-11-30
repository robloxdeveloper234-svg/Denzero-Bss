local env = getgenv()

env.__Denzero = env.__Denzero or {}
env.__Denzero.UI = env.__Denzero.UI or {}

local BASE_URL = "https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/"

local function Load(fileName)
    local ok, result = pcall(function()
        return loadstring(game:HttpGet(BASE_URL .. fileName))()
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

-- NOTE: dot call, not colon (CreateWindow takes the logic instance as its argument)
local ok, UiItems = pcall(Ui.Functions.CreateWindow, Logic)

if not ok then
    warn("[Denzero] CreateWindow failed: " .. tostring(UiItems))
    Logic:Destroy()
    env.__Denzero.Logic = nil
    return
end

UiItems.Window:SelectTab(UiItems.HomeTab)
env.__Denzero.UI.Window = UiItems.Window

Logic:Init(UiItems)