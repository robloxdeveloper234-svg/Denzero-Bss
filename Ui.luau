local Ui = { Functions = {} }

local env = getgenv()

env.__Denzero = env.__Denzero or {}
env.__Denzero.UI = env.__Denzero.UI or {}

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

-- MainLogic is the shared logic INSTANCE created by the loader (MainLogic.new()).
-- Call this with a dot: Ui.Functions.CreateWindow(Logic), NOT Ui.Functions:CreateWindow(Logic)
function Ui.Functions.CreateWindow(MainLogic)
    assert(MainLogic, "[Denzero] CreateWindow requires the MainLogic instance")

    local Window = WindUI:CreateWindow({
        Title = "Denzero",
        Author = "By Anonymous Dev",
        ToggleKey = Enum.KeyCode.RightControl,
        Folder = "Denzero",
        -- KeySystem = {
        --     Title = "Access Required",
        --     Note = "Get your key at discord.gg/example",
        --
        --     KeyValidator = function(key) -- your key validation logic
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

    -- Saved immediately so the loader can clean it up even if the rest of this function errors
    env.__Denzero.UI.Window = Window

    ------------------------------------------------------------------
    -- Home
    ------------------------------------------------------------------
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
                MainLogic:StopAll()
            else
                MainLogic:ResumeAll()
            end
        end
    })

    ------------------------------------------------------------------
    -- Farming
    ------------------------------------------------------------------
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
        Flag = "FieldDropdown",
        Callback = function(selected)
            -- MainLogic:SelectField(selected)
            print(selected)
        end
    })

    FarmingSection:Toggle({
        Title = "AutoFarm",
        Flag = "AutoFarmToggle",
        Callback = function(state)
            -- MainLogic:Farm(state)
            print(state)
        end
    })

    FarmingSection:Toggle({
        Title = "AutoDig",
        Flag = "AutoDigToggle",
        Callback = function(state)
            MainLogic:Dig(state)
            print(state)
        end
    })

    FarmingSection:Toggle({
        Title = "AutoSprinkler",
        Flag = "AutoSprinklerToggle",
        Callback = function(state)
            -- MainLogic:Sprinkler(state)
            print(state)
        end
    })

    ------------------------------------------------------------------
    -- Sprouts
    ------------------------------------------------------------------
    local SproutSection = FarmingTab:Section({
        Title = "Sprouts"
    })

    local SproutToggle = SproutSection:Toggle({
        Title = "Farm Sprouts",
        Flag = "FarmSproutsToggle",
        Callback = function(state)
            -- MainLogic:SproutFarm(state)
            print("Farm Sprouts:", state)
        end
    })

    local CollectSproutTokens = SproutSection:Toggle({
        Title = "Collect Sprout Tokens",
        Flag = "CollectSproutTokensToggle",
        Callback = function(state)
            -- MainLogic:CollectSproutTokens(state)
            print("Collect Sprout Tokens:", state)
        end
    })

    local AllowedFieldsForSprouts = SproutSection:Dropdown({
        Title = "Allowed Fields:",
        Flag = "AllowedFieldsForSproutsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetAllowedFields(selected)
            print("Selected:", selected)
        end
    })

    local AllowedSproutRaritys = SproutSection:Dropdown({
        Title = "Sprout Rarity:",
        Flag = "AllowedSproutRaritysDropdown",
        Values = MainLogic.SproutRaritys,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetAllowedSproutRaritys(selected)
            print("Selected:", selected)
        end
    })

    local SproutPlantToggle = SproutSection:Toggle({
        Title = "Auto Plant Sprouts",
        Flag = "AutoPlantSproutsToggle",
        Callback = function(state)
            -- MainLogic:PlantSprouts(state)
            print("Auto Plant Sprouts:", state)
        end
    })

    local SproutDayToggle = SproutSection:Toggle({
        Title = "Plant During Day Only",
        Flag = "PlantSproutsOnDayToggle",
        Callback = function(state)
            -- MainLogic:PlantSproutsOnDay(state)
            print("Plant During Day Only:", state)
        end
    })

    local SproutNightToggle = SproutSection:Toggle({
        Title = "Plant During Night Only",
        Flag = "PlantSproutsOnNightToggle",
        Callback = function(state)
            -- MainLogic:PlantSproutsOnNight(state)
            print("Plant During Night Only:", state)
        end
    })

    local SproutsToPlant = SproutSection:Slider({
        Title = "Amount of Sprouts to Plant",
        Flag = "AmountOfSproutsToPlantSlider",
        Value = { Min = 0, Max = 100, Default = 0 },
        Step = 1,
        Callback = function(value)
            -- MainLogic:SetSproutsToPlant(value)
            print("Amount of Sprouts to Plant:", value)
        end
    })

    -- Not every WindUI build has a ProgressBar element, so don't let it kill the whole window
    local SproutsLeft
    do
        local ok, result = pcall(function()
            return SproutSection:ProgressBar({
                Title = "Sprouts Left",
                Flag = "SproutsLeftProgressBar",
                Desc = "Sprouts remaining to plant...",
                Value = {
                    Min = 0,
                    Max = 100,
                    Default = 0,
                },
            })
        end)

        if ok then
            SproutsLeft = result
        else
            warn("[Denzero] ProgressBar unavailable in this WindUI build: " .. tostring(result))
        end
    end

    ------------------------------------------------------------------
    -- Puffshrooms
    ------------------------------------------------------------------
    local PuffshroomSection = FarmingTab:Section({
        Title = "Puffshrooms"
    })

    local FarmPuffshrooms = PuffshroomSection:Toggle({
        Title = "Farm Puffshrooms",
        Flag = "FarmPuffshroomsToggle",
        Callback = function(state)
            -- MainLogic:FarmPuffshrooms(state)
            print("Farm Puffshrooms:", state)
        end
    })

    local HighLevelPriorityPuffshrooms = PuffshroomSection:Toggle({
        Title = "High Level Priority",
        Flag = "HighLevelPriorityPuffshroomsToggle",
        Callback = function(state)
            -- MainLogic:HighLevelPriority(state)
            print("High Level Priority:", state)
        end
    })

    local MinimumLevelPuffshrooms = PuffshroomSection:Slider({
        Title = "Minimum Level",
        Flag = "MinimumLevelPuffshroomsSlider",
        Value = { Min = 1, Max = 30, Default = 1 },
        Step = 1,
        Callback = function(value)
            -- MainLogic:SetPuffshroomMinimumLevel(value)
            print("Minimum Level:", value)
        end
    })

    local MaximumLevelPuffshrooms = PuffshroomSection:Slider({
        Title = "Maximum Level",
        Flag = "MaximumLevelPuffshroomsSlider",
        Value = { Min = 1, Max = 30, Default = 30 },
        Step = 1,
        Callback = function(value)
            -- MainLogic:SetPuffshroomMaximumLevel(value)
            print("Maximum Level:", value)
        end
    })

    local MinimumTimePuffshrooms = PuffshroomSection:Slider({
        Title = "Minimum Time",
        Flag = "MinimumTimePuffshroomsSlider",
        Value = { Min = 0, Max = 60, Default = 0 },
        Step = 1,
        Callback = function(value)
            -- MainLogic:SetPuffshroomMinimumTime(value)
            print("Minimum Time:", value)
        end
    })

    local MinimumRarityPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Puffshroom Rarity:",
        Flag = "MinimumRarityPuffshroomsDropdown",
        Values = MainLogic.PuffshroomRaritys,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetAllowedPuffshroomRaritys(selected)
            print("Selected:", selected)
        end
    })

    local AllowedFieldsPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Allowed Fields:",
        Flag = "AllowedFieldsPuffshroomsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetAllowedFieldsPuffshrooms(selected)
            print("Selected:", selected)
        end
    })

    local PriorityFieldsPuffshrooms = PuffshroomSection:Dropdown({
        Title = "Priority Fields:",
        Flag = "PriorityFieldsPuffshroomsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetPriorityFieldsPuffshrooms(selected)
            print("Selected:", selected)
        end
    })

    ------------------------------------------------------------------
    -- Badges
    ------------------------------------------------------------------
    local BadgeSection = FarmingTab:Section({
        Title = "Badges"
    })

    local BadgeToggle = BadgeSection:Toggle({
        Title = "Farm Badges",
        Flag = "FarmBadgesToggle",
        Callback = function(state)
            -- MainLogic:BadgeFarm(state)
            print("Farm Badges:", state)
        end
    })

    local ClaimBadgesToggle = BadgeSection:Toggle({
        Title = "Claim Badges",
        Flag = "ClaimBadgesToggle",
        Callback = function(state)
            -- MainLogic:ClaimBadges(state)
            print("Claim Badges:", state)
        end
    })

    local AllowedBadges = BadgeSection:Dropdown({
        Title = "Allowed Badges:",
        Flag = "AllowedBadgesDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetAllowedBadges(selected)
            print("Selected:", selected)
        end
    })

    local BadgePriorities = BadgeSection:Dropdown({
        Title = "Badge Priorities:",
        Flag = "BadgePrioritiesDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            -- MainLogic:SetBadgePriorities(selected)
            print("Selected:", selected)
        end
    })

    ------------------------------------------------------------------
    -- Other tabs (placeholders)
    ------------------------------------------------------------------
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

    ------------------------------------------------------------------
    -- Player
    ------------------------------------------------------------------
    local PlayerTab = Window:Tab({
        Title = "Player",
        Desc = "Player-related settings",
        Icon = "lucide:user",
        ShowTabTitle = true,
    })

    local SpeedSlider = PlayerTab:Slider({
        Title = "Speed",
        Flag = "SpeedSlider",
        Value = {
            Min = 20,
            Max = 100,
            Default = 30
        },
        Callback = function(value)
            -- MainLogic:SetSpeed(value)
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
        SproutsLeft = SproutsLeft, -- may be nil if ProgressBar isn't supported
        AllowedFieldsForSprouts = AllowedFieldsForSprouts,
        AllowedSproutRaritys = AllowedSproutRaritys,
        CollectSproutTokens = CollectSproutTokens,
        SproutPlantToggle = SproutPlantToggle,
        SproutDayToggle = SproutDayToggle,
        SproutNightToggle = SproutNightToggle,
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

return Ui