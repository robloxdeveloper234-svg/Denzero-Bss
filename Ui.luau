local Ui = {Functions = {}}

local env = getgenv()

local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

function Ui.Functions.CreateWindow()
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
        Desc = "Main tab of the script",
        Icon = "Lucide:house",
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

return Ui