local env = getgenv()

env.__Denzero = env.__Denzero or {}
env.__Denzero.UI = env.__Denzero.UI or {}

local Ui = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/Ui.luau"))()

local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()

local function ResetUI()
    local oldWindow = env.__Denzero.UI.Window

    if oldWindow then
        oldWindow:Destroy()
    end
    MainLogic:Destroy()

    env.__Denzero.UI.Window = nil

    task.wait(0.5)

    local UiItems = Ui.Functions:CreateWindow()
    UiItems.Window:SelectTab(UiItems.HomeTab)

    MainLogic.init(UiItems)
end

if env.__Denzero.UI.Window then
    ResetUI()
else
    local UiItems = Ui.Functions:CreateWindow()
    UiItems.Window:SelectTab(UiItems.HomeTab)

    MainLogic.init(UiItems)
end
