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
            if state then
                MainLogic.StopAll()
            else
                MainLogic.ResumeAll()
            end
        end
    })

    local FarmingTab = Window:Tab({
        Title = "Farming",
        Desc = "Farming-related settings",
        Icon = "lucide:activity",
        ShowTabTitle = true,
    })

    local FarmingSection = FarmingTab:Section({
        Title = "Farming Settings",
        Opened = true,
    })

    local FieldDropdown = FarmingSection:Dropdown({
        Title = "Field:",
        Values = MainLogic.Fields,
        Callback = function(selected)
            --MainLogic.SelectField(selected)
            print(selected)
        end
    })


    FarmingSection:Toggle({
        Title = "AutoFarm",
        Callback = function(state)
            --MainLogic.Farm(State)
            print(state)
        end
    })

    FarmingSection:Toggle({
        Title = "AutoDig",
        Callback = function(state)
            MainLogic.Dig(state)
            print(state)
        end
    })

    FarmingSection:Toggle({
        Title = "AutoSprinkler",
        Callback = function(state)
            --MainLogic.Sprinkler(State)
            print(state)
        end
    })

    local SproutSection = FarmingTab:Section({
        Title = "Sprouts"
    })    

    local SproutToggle = SproutSection:Toggle({
        Title = "Farm Sprouts",
        Callback = function(state)
            --MainLogic.SproutFarm(State)
            print("Farm Sprouts:", state)
        end
    })

    local CollectSproutTokens = SproutSection:Toggle({
        Title = "Collect Sprout Tokens",
        Callback = function(state)
            --MainLogic.CollectSproutTokens(State)
            print("Collect Sprout Tokens:", state)
        end
    })
    

    local AllowedFieldsForSprouts = SproutSection:Dropdown({
        Title = "Allowed Fields:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedFields(selected)
            print("Selected:", selected)
        end
    })

    local AllowedSproutRaritys = SproutSection:Dropdown({
        Title = "Sprout Rarity:",
        Values = MainLogic.SproutRaritys,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedSproutRaritys(selected)
            print("Selected:", selected)
        end
    })

    local SproutPlantToggle = SproutSection:Toggle({
        Title = "Auto Plant Sprouts",
        Callback = function(state)
            --MainLogic.PlantSprouts(State)
            print("Auto Plant Sprouts:", state)
        end
    })

    local SproutDayToggle = SproutSection:Toggle({
        Title = "Plant Durring Day Only",
        Callback = function(state)
            --MainLogic.PlantSproutsOnDay(State)
            print("Plant Durring Day Only:", state)
        end
    })

    local SproutNightToggle = SproutSection:Toggle({
        Title = "Plant Durring Night Only",
        Callback = function(state)
            --MainLogic.PlantSproutsOnNight(State)
            print("Plant Durring Night Only:", state)
        end
    })

    local SproutsToPlant = SproutSection:Slider({
        Title = "Amount of Sprouts to Plant",
        Value = { Min = 0, Max = 100, Default = 0 },
        Step = 1,
        Callback = function(value)
            --MainLogic.SetSproutsToPlant(value)
            print("Amount of Sprouts to Plant:", value)
        end
    })

    local SproutsLeft = SproutSection:ProgressBar({
        Title = "Sprouts Left",
        Desc = "Sprouts remaining to plant...",
        Value = {
            Min = 0, 
            Max = 100,
            Default = 0,
        },
    })

    local PuffshroomSection = FarmingTab:Section({
        Title = "Puffshrooms"
    })


    local FarmPuffshrooms = PuffshroomSection:Toggle({
        Title = "Farm Puffshrooms",
        Callback = function(state)
            --MainLogic.FarmPuffshrooms(State)
            print("Farm Puffshrooms:", state)
        end
    })

    local HighLevelPriorityPuffshrooms = PuffshroomSection:Toggle({
        Title = "High Level Priority",
        Callback = function(state)
            --MainLogic.HighLevelPriority(State)
            print("High Level Priority:", state)
        end
    })

    local MinimumLevelPuffshrooms = PuffshroomSection:Slider({
        Title = "Minimum Level",
        Value = { Min = 1, Max = 30, Default = 1 },
        Step = 1,
        Callback = function(value)
            --MainLogic.SetPuffshroomMinimumLevel(value)
            print("Minimum Level:", value)
        end
    })

    local MaximumLevelPuffshrooms = PuffshroomSection:Slider({
        Title = "Maximum Level",
        Value = { Min = 1, Max = 30, Default = 30 },
        Step = 1,
        Callback = function(value)
            --MainLogic.SetPuffshroomMaximumLevel(value)
            print("Maximum Level:", value)
        end
    })

    local MinimumTimePuffshrooms = PuffshroomSection:Slider({
        Title = "Minimum Time",
        Value = { Min = 0, Max = 60, Default = 0 },
        Step = 1,
        Callback = function(value)
            --MainLogic.SetPuffshroomMinimumTime(value)
            print("Minimum Time:", value)
        end
    })

    local MinimumRarityPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Puffshroom Rarity:",
        Values = MainLogic.PuffshroomRaritys,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedPuffshroomRaritys(selected)
            print("Selected:", selected)
        end
    })

    local AllowedFieldsPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Allowed Fields:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetAllowedFieldsPuffshrooms(selected)
            print("Selected:", selected)
        end
    })

    local PriorityFieldsPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Priority Fields:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.SetPriorityFieldsPuffshrooms(selected)
            print("Selected:", selected)
        end
    })

    local BadgeSection = FarmingTab:Section({
        Title = "Badges"
    })


    local BadgeToggle = BadgeSection:Toggle({
        Title = "Farm Badges",
        Callback = function(state)
            --MainLogic.BadgeFarm(State)
            print("Farm Badges:", state)
        end
    })

    local ClaimBadgesToggle = BadgeSection:Toggle({
        Title = "Claim Badges",
        Callback = function(state)
            --MainLogic.ClaimBadges(State)
            print("Claim Badges:", state)
        end
    })

    local AllowedBadges = BadgeSection:Dropdown({
        Title = "Allowed Badges:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.AllowedBadges(selected)
            print("Selected:", selected)
        end
    })

    local BadgePriorities = BadgeSection:Dropdown({
        Title = "Badge Priorities:",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            --MainLogic.BadgesPriorities(selected)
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

    return {
        Window = Window,
        HomeTab = HomeTab,
        FarmingTab = FarmingTab,
        CombatTab = CombatTab,
        QuestTab = QuestTab,
        PlanterTab = PlanterTab,
        ToysTab = ToysTab,
        RBCTab = RBCTab,
        WebhookTab = WebhookTab,
        ConfigTab = ConfigTab,
        PlayerTab = PlayerTab,
        FieldDropdown = FieldDropdown,
        SproutToggle = SproutToggle,
        SproutsToPlant = SproutsToPlant,
        SproutsLeft = SproutsLeft,
        AllowedFieldsForSprouts = AllowedFieldsForSprouts,
        AllowedSproutRaritys = AllowedSproutRaritys,
        CollectSproutTokens = CollectSproutTokens,
        SproutPlantToggle = SproutPlantToggle,
        SproutDayToggle = SproutDayToggle,
        SproutNightToggle = SproutNightToggle,
        SproutLeft = SproutsLeft,
        FarmPuffshrooms = FarmPuffshrooms,
        HighLevelPriorityPuffshrooms = HighLevelPriorityPuffshrooms,
        MinimumLevelPuffshrooms = MinimumLevelPuffshrooms,
        MaximumLevelPuffshrooms = MaximumLevelPuffshrooms,
        MinimumTimePuffshrooms = MinimumTimePuffshrooms,
        MinimumRarityPuffshrooms = MinimumRarityPuffshrooms,
        AllowedFieldsPuffshrooms = AllowedFieldsPuffshrooms,
        PriorityFieldsPuffshrooms = PriorityFieldsPuffshrooms,
        BadgeToggle = BadgeToggle,
        ClaimBadgesToggle = ClaimBadgesToggle,
        AllowedBadges = AllowedBadges,
        BadgePriorities = BadgePriorities,
        SpeedSlider = SpeedSlider,
    }
end

function Ui.Functions.Notify(Table: {})
    WindUI:Notify(Table)
end

Ui.Functions.CreateWindow()