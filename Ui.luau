local Ui = {Functions = {}}

local env = getgenv()

local MainLogic = nil

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

local function CreateWindow()
    local Window = WindUI:CreateWindow({
        Title = "Denzero",
        Author = "By Anonymous Dev",
    -- KeySystem = {
    --     Title = "Access Required",
    --    Note = "Get your key at discord.gg/example",
    --      
    --    KeyValidator = function(key) -- your key validation logic
    --         local validKeys = {"key1", "key2", "key3"}
    --         return table.find(validKeys, key) ~= nil
    --     end,
    --        
    --     SaveKey = true,
    --        
    --     Thumbnail = {
    --         Image = "rbxassetid://1234567890",
    --         Title = "Premium Member",
    --     }
    -- }
    })

    env.__Denzero.UI.Window = Window

    local HomeTab = Window:Tab({
        Title = "Home",
    })

    HomeTab:Toggle({
        Title = "Stop Everything",
        Callback = function(state)
            --MainLogic.Toggle(State)
            print(state)
        end
    })
 

end

function Ui.Functions.Notify(Table: {})
    WindUI:Notify(Table)
end

function Ui.Functions.Init()
    if env.__Denzero.UI.IsActive then
        env.__Denzero.UI.Window:Destroy()
        --MainLogic:Destroy()
        task.wait(0.5)
        CreateWindow()
        --MainLogic.init()
        WindUI:Notify({
            Title = "Reset",
            Content = "The script has been reset because you executed it again.",
            Duration = 3,
            Icon = "lucide:rotate-ccw",
        })
        return
    end

    CreateWindow()
    --MainLogic.init()
    env.__Denzero.UI.IsActive = true
end

Ui.Functions.Init()
--return Ui