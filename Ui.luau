local Ui = {Functions = {}}

local env = getgenv()

local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

function Ui.Functions.CreateWindow()
    local Window = WindUI:CreateWindow({
        Title = "Denzero",
        Author = "By Anonymous Dev",
        ToggleKey = Enum.KeyCode.RightControl,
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
        Icon = "lucide:house",
        ShowTabTitle = true,
    })

    HomeTab:Toggle({
        Title = "Stop Everything",
        Callback = function(state)
            --MainLogic.Toggle(State)
            print(state)
        end
    })

    local FarmingTab = Window:Tab({
        Title = "Farming",
        Desc = "Farming-related settings",
        Icon = "lucide:activity",
        ShowTabTitle = true,
    })

    FarmingTab:Paragraph({
        Title = "Main Farming Settings",
    })

    FarmingTab:Space({ Columns = 1 })

    local FieldDropdown = FarmingTab:Dropdown({
        Title = "Field:",
        Values = MainLogic.Fields,
        Callback = function(selected)
            --MainLogic.SelectField(selected)
            print(selected)
        end
    })


    FarmingTab:Toggle({
        Title = "AutoFarm",
        Callback = function(state)
            --MainLogic.Farm(State)
            print(state)
        end
    })

    FarmingTab:Toggle({
        Title = "AutoDig",
        Callback = function(state)
            --MainLogic.Dig(State)
            print(state)
        end
    })

    FarmingTab:Toggle({
        Title = "AutoSprinkler",
        Callback = function(state)
            --MainLogic.Sprinkler(State)
            print(state)
        end
    })

    FarmingTab:Divider()

    FarmingTab:Paragraph({
        Title = "Sprout Settings",
    })
    
    FarmingTab:Space({ Columns = 1 })

    local SproutToggle = FarmingTab:Toggle({
        Title = "Farm Sprouts",
        Callback = function(state)
            --MainLogic.SproutFarm(State)
            print("Farm Sprouts:", state)
        end
    })

    local AllowedFieldsForSprouts = FarmingTab:Dropdown({
        Title = "Allowed Fields:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedFields(selected)
            print("Selected:", selected)
        end
    })

    local AllowedSproutRaritys = FarmingTab:Dropdown({
        Title = "Sprout Rarity:",
        Values = MainLogic.SproutRaritys,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedSproutRaritys(selected)
            print("Selected:", selected)
        end
    })

    

    
    

    local CombatTab = Window:Tab({
        Title = "Combat",
        Desc = "Combat-related settings",
        Icon = "lucide:sword",
        ShowTabTitle = true,
    })

    local QuestTab = Window:Tab({
        Title = "Quests",
        Desc = "Quest-related settings",
        Icon = "lucide:clipboard",
        ShowTabTitle = true,
    })

    local PlanterTab = Window:Tab({
        Title = "Planters",
        Desc = "Planter-related settings",
        Icon = "lucide:sprout",
        ShowTabTitle = true,
    })

    local ToysTab = Window:Tab({
        Title = "Toys",
        Desc = "Toys-related settings",
        Icon = "lucide:shapes",
        ShowTabTitle = true,
    })

    local RBCTab = Window:Tab({
        Title = "RBC",
        Desc = "Robo Bear Challenge-related settings",
        Icon = "lucide:sword",
        ShowTabTitle = true,
    })

    local WebhookTab = Window:Tab({
        Title = "Webhook",
        Desc = "Webhook-related settings",
        Icon = "lucide:link",
        ShowTabTitle = true,
    })

    local ConfigTab = Window:Tab({
        Title = "Config",
        Desc = "Configuration settings",
        Icon = "lucide:settings",
        ShowTabTitle = true,
    })

    local PlayerTab = Window:Tab({
        Title = "Player",
        Desc = "Player-related settings",
        Icon = "lucide:user",
        ShowTabTitle = true,
    })

    local SpeedSlider = PlayerTab:Slider({
        Title = "Speed",
        Value = {
            Min = 20,
            Max = 100,
            Default = 30
        },
        Callback = function(value)
            --MainLogic.SetSpeed(value)
            print("Speed:", value)
        end
    })


end

function Ui.Functions.Notify(Table: {})
    WindUI:Notify(Table)
end

Ui.Functions.CreateWindow()