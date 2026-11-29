local env = getgenv()

if not env.__Denzero then
    env.__Denzero = {}
    env.__Denzero.UI = {}
end

local Ui = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/Ui.luau"))()

--local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()


if env.__Denzero.IsActive then
    env.__Denzero.UI.Window:Destroy()
    --MainLogic:Destroy()
    task.wait(0.5)
    Ui.Functions.CreateWindow()
    --MainLogic.init()
    Ui.Functions.Notify({
        Title = "Reset",
        Content = "The script has been reset because you executed it again.",
        Duration = 3,
        Icon = "Lucide:rotate-ccw",
    })
    return
else
    Ui.Functions.CreateWindow()
    Ui.Functions.Notify({
        Title = "Welcome",
        Content = "Welcome to Denzero! You can toggle the UI with RightControl.",
        Duration = 3,
        Icon = "Lucide:smiley",
    })
    --MainLogic.init()
    env.__Denzero.IsActive = true
end