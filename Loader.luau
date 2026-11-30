local env = getgenv()

if not env.__Denzero then
    env.__Denzero = {}
    env.__Denzero.UI = {}
end

local Ui = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/Ui.luau"))()

local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()


if env.__Denzero.IsActive then
    env.__Denzero.UI.Window:Destroy()
    MainLogic:Destroy()
    task.wait(0.5)
    local Window = Ui.Functions.CreateWindow()
    MainLogic.init()
    Window.Window:SelectTab(Window.HomeTab)
    
    Ui.Functions.Notify({
        Title = "Reset",
        Content = "The script has been reset because you executed it again.",
        Duration = 3,
        Icon = "lucide:rotate-ccw",
    })
    return
else
    local Window = Ui.Functions.CreateWindow()
    Ui.Functions.Notify({
        Title = "Welcome",
        Content = "Welcome to Denzero! You can toggle the UI with RightControl.",
        Duration = 3,
        Icon = "lucide:smiley",
    })
    MainLogic.init()
    Window.Window:SelectTab(Window.HomeTab)
    env.__Denzero.IsActive = true
end