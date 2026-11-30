local Ui = { Functions = {} }

local env = getgenv()

env.__Denzero = env.__Denzero or {}
env.__Denzero.UI = env.__Denzero.UI or {}

local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

local function Notify(title: string, content: string)
    WindUI:Notify({ Title = title, Content = content, Duration = 4 })
end

-- Locks an element whose game data hasn't been mapped yet, so it can't silently do nothing
local function Unavailable(element)
    if element then
        pcall(function()
            element:Lock()
        end)
    end
    return element
end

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

    -- Every flagged element, so the Config tab can save and load them.
    -- WindUI doesn't register flags with a config by itself.
    local Registry = {}
    local function Track(flag: string, element)
        Registry[flag] = element
        return element
    end

    ------------------------------------------------------------------
    -- Home
    ------------------------------------------------------------------
    local HomeTab = Window:Tab({
        Title = "Home",
        Desc = "Main tab of the script",
        Icon = "lucide:house",
        ShowTabTitle = true,
    })

    local StatusParagraph = HomeTab:Paragraph({
        Title = "Status",
        Desc = "Starting...",
    })

    HomeTab:Toggle({
        Title = "Stop Everything",
        Desc = "Pauses every feature without changing its settings",
        Callback = function(state)
            if state then
                MainLogic:StopAll()
            else
                MainLogic:ResumeAll()
            end
        end,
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

    local FieldDropdown = Track("FieldDropdown", FarmingSection:Dropdown({
        Title = "Field:",
        Values = MainLogic.Fields,
        Flag = "FieldDropdown",
        Callback = function(selected)
            MainLogic:SelectField(selected)
        end,
    }))

    local AutoFarmToggle = Track("AutoFarmToggle", FarmingSection:Toggle({
        Title = "AutoFarm",
        Desc = "Walks the field, converts at the hive when full",
        Flag = "AutoFarmToggle",
        Callback = function(state)
            MainLogic:Farm(state)
        end,
    }))

    local ConvertAtSlider = Track("ConvertAtSlider", FarmingSection:Slider({
        Title = "Convert At (% of capacity)",
        Flag = "ConvertAtSlider",
        Value = { Min = 10, Max = 100, Default = 100 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("ConvertPercent", value)
        end,
    }))

    local CollectTokensToggle = Track("CollectTokensToggle", FarmingSection:Toggle({
        Title = "Collect Tokens",
        Flag = "CollectTokensToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("CollectTokens", state)
        end,
    }))

    local AutoDigToggle = Track("AutoDigToggle", FarmingSection:Toggle({
        Title = "AutoDig",
        Desc = "Always swing the collector, even when not farming",
        Flag = "AutoDigToggle",
        Callback = function(state)
            MainLogic:Dig(state)
        end,
    }))

    local canPlaceSprinklers = MainLogic:CanPlaceSprinklers()
    local AutoSprinklerToggle = FarmingSection:Toggle({
        Title = "AutoSprinkler",
        Desc = if canPlaceSprinklers then nil else "Locked: the sprinkler's active name isn't known on this game build",
        Flag = "AutoSprinklerToggle",
        Callback = function(state)
            MainLogic:Sprinkler(state)
        end,
    })
    if canPlaceSprinklers then
        Track("AutoSprinklerToggle", AutoSprinklerToggle)
    else
        Unavailable(AutoSprinklerToggle)
    end

    ------------------------------------------------------------------
    -- Sprouts
    ------------------------------------------------------------------
    local SproutSection = FarmingTab:Section({
        Title = "Sprouts",
    })

    local SproutToggle = Track("FarmSproutsToggle", SproutSection:Toggle({
        Title = "Farm Sprouts",
        Desc = "Farms the field a sprout is growing in",
        Flag = "FarmSproutsToggle",
        Callback = function(state)
            MainLogic:Set("FarmSprouts", state)
        end,
    }))

    local CollectSproutTokens = Track("CollectSproutTokensToggle", SproutSection:Toggle({
        Title = "Collect Sprout Tokens",
        Desc = "Picks up the drops after a sprout pops",
        Flag = "CollectSproutTokensToggle",
        Callback = function(state)
            MainLogic:Set("CollectSproutTokens", state)
        end,
    }))

    local AllowedFieldsForSprouts = Track("AllowedFieldsForSproutsDropdown", SproutSection:Dropdown({
        Title = "Allowed Fields:",
        Desc = "None selected means any field",
        Flag = "AllowedFieldsForSproutsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("SproutFields", selected)
        end,
    }))

    local AllowedSproutRaritys = Unavailable(SproutSection:Dropdown({
        Title = "Sprout Rarity:",
        Desc = "Locked: sprout rarity data isn't mapped on this game build yet",
        Flag = "AllowedSproutRaritysDropdown",
        Values = MainLogic.SproutRaritys,
        Multi = true,
    }))

    local SproutPlantToggle = Unavailable(SproutSection:Toggle({
        Title = "Auto Plant Sprouts",
        Desc = "Locked: the planting item's active name isn't known on this game build",
        Flag = "AutoPlantSproutsToggle",
    }))

    local SproutDayToggle = Unavailable(SproutSection:Toggle({
        Title = "Plant During Day Only",
        Desc = "Locked: depends on Auto Plant Sprouts",
        Flag = "PlantSproutsOnDayToggle",
    }))

    local SproutNightToggle = Unavailable(SproutSection:Toggle({
        Title = "Plant During Night Only",
        Desc = "Locked: depends on Auto Plant Sprouts",
        Flag = "PlantSproutsOnNightToggle",
    }))

    local SproutsToPlant = Unavailable(SproutSection:Slider({
        Title = "Amount of Sprouts to Plant",
        Desc = "Locked: depends on Auto Plant Sprouts",
        Flag = "AmountOfSproutsToPlantSlider",
        Value = { Min = 0, Max = 100, Default = 0 },
        Step = 1,
    }))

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
        end
    end

    ------------------------------------------------------------------
    -- Puffshrooms
    ------------------------------------------------------------------
    local PuffshroomSection = FarmingTab:Section({
        Title = "Puffshrooms",
    })

    local FarmPuffshrooms = Track("FarmPuffshroomsToggle", PuffshroomSection:Toggle({
        Title = "Farm Puffshrooms",
        Desc = "Stays by the nearest puffshroom so your bees attack it",
        Flag = "FarmPuffshroomsToggle",
        Callback = function(state)
            MainLogic:Set("FarmPuffshrooms", state)
        end,
    }))

    local AllowedFieldsPuffshrooms = Track("AllowedFieldsPuffshroomsDropdown", PuffshroomSection:Dropdown({
        Title = "Allowed Fields:",
        Desc = "None selected means any field",
        Flag = "AllowedFieldsPuffshroomsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("PuffshroomFields", selected)
        end,
    }))

    local PriorityFieldsPuffshrooms = Track("PriorityFieldsPuffshroomsDropdown", PuffshroomSection:Dropdown({
        Title = "Priority Fields:",
        Desc = "Puffshrooms here are farmed first",
        Flag = "PriorityFieldsPuffshroomsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("PuffshroomPriorityFields", selected)
        end,
    }))

    local puffshroomDataLocked = "Locked: puffshroom level and rarity data isn't mapped on this game build yet"

    local HighLevelPriorityPuffshrooms = Unavailable(PuffshroomSection:Toggle({
        Title = "High Level Priority",
        Desc = puffshroomDataLocked,
        Flag = "HighLevelPriorityPuffshroomsToggle",
    }))

    local MinimumLevelPuffshrooms = Unavailable(PuffshroomSection:Slider({
        Title = "Minimum Level",
        Desc = puffshroomDataLocked,
        Flag = "MinimumLevelPuffshroomsSlider",
        Value = { Min = 1, Max = 30, Default = 1 },
        Step = 1,
    }))

    local MaximumLevelPuffshrooms = Unavailable(PuffshroomSection:Slider({
        Title = "Maximum Level",
        Desc = puffshroomDataLocked,
        Flag = "MaximumLevelPuffshroomsSlider",
        Value = { Min = 1, Max = 30, Default = 30 },
        Step = 1,
    }))

    local MinimumTimePuffshrooms = Unavailable(PuffshroomSection:Slider({
        Title = "Minimum Time",
        Desc = puffshroomDataLocked,
        Flag = "MinimumTimePuffshroomsSlider",
        Value = { Min = 0, Max = 60, Default = 0 },
        Step = 1,
    }))

    local MinimumRarityPuffshrooms = Unavailable(PuffshroomSection:Dropdown({
        Title = "Puffshroom Rarity:",
        Desc = puffshroomDataLocked,
        Flag = "MinimumRarityPuffshroomsDropdown",
        Values = MainLogic.PuffshroomRaritys,
        Multi = true,
    }))

    ------------------------------------------------------------------
    -- Badges
    ------------------------------------------------------------------
    local BadgeSection = FarmingTab:Section({
        Title = "Badges",
    })

    local badgesLocked = "Locked: badge farming isn't implemented yet"

    local BadgeToggle = Unavailable(BadgeSection:Toggle({
        Title = "Farm Badges",
        Desc = badgesLocked,
        Flag = "FarmBadgesToggle",
    }))

    local ClaimBadgesToggle = Unavailable(BadgeSection:Toggle({
        Title = "Claim Badges",
        Desc = badgesLocked,
        Flag = "ClaimBadgesToggle",
    }))

    local AllowedBadges = Unavailable(BadgeSection:Dropdown({
        Title = "Allowed Badges:",
        Desc = badgesLocked,
        Flag = "AllowedBadgesDropdown",
        Values = MainLogic.Fields,
        Multi = true,
    }))

    local BadgePriorities = Unavailable(BadgeSection:Dropdown({
        Title = "Badge Priorities:",
        Desc = badgesLocked,
        Flag = "BadgePrioritiesDropdown",
        Values = MainLogic.Fields,
        Multi = true,
    }))

    ------------------------------------------------------------------
    -- Combat
    ------------------------------------------------------------------
    local CombatTab = Window:Tab({
        Title = "Combat",
        Desc = "Combat-related settings",
        Icon = "lucide:sword",
        ShowTabTitle = true,
    })

    local MobSection = CombatTab:Section({
        Title = "Mobs",
        Opened = true,
    })

    local AutoKillMobsToggle = Track("AutoKillMobsToggle", MobSection:Toggle({
        Title = "Auto Kill Mobs",
        Desc = "Visits ready spawners and keeps moving while your bees fight",
        Flag = "AutoKillMobsToggle",
        Callback = function(state)
            MainLogic:Set("AutoMobs", state)
        end,
    }))

    local MobsDropdown = Track("MobsDropdown", MobSection:Dropdown({
        Title = "Mobs:",
        Flag = "MobsDropdown",
        Values = MainLogic:GetMonsterTypes(),
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("Mobs", selected)
        end,
    }))

    local MobTimeoutSlider = Track("MobTimeoutSlider", MobSection:Slider({
        Title = "Fight Timeout (seconds)",
        Flag = "MobTimeoutSlider",
        Value = { Min = 30, Max = 300, Default = 90 },
        Step = 10,
        Callback = function(value)
            MainLogic:Set("MobFightTimeout", value)
        end,
    }))

    ------------------------------------------------------------------
    -- Quests
    ------------------------------------------------------------------
    local QuestTab = Window:Tab({
        Title = "Quests",
        Desc = "Quest-related settings",
        Icon = "lucide:clipboard",
        ShowTabTitle = true,
    })

    local QuestSection = QuestTab:Section({
        Title = "Quests",
        Opened = true,
    })

    local AutoQuestsToggle = Track("AutoQuestsToggle", QuestSection:Toggle({
        Title = "Auto Quests",
        Desc = "Accepts and hands in quests without walking to the NPC; farming does the progress",
        Flag = "AutoQuestsToggle",
        Callback = function(state)
            MainLogic:Set("AutoQuests", state)
        end,
    }))

    local QuestNPCsDropdown = Track("QuestNPCsDropdown", QuestSection:Dropdown({
        Title = "NPCs:",
        Flag = "QuestNPCsDropdown",
        Values = MainLogic.Quests,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("QuestNPCs", selected)
        end,
    }))

    ------------------------------------------------------------------
    -- Planters
    ------------------------------------------------------------------
    local PlanterTab = Window:Tab({
        Title = "Planters",
        Desc = "Planter-related settings",
        Icon = "lucide:sprout",
        ShowTabTitle = true,
    })

    local PlanterSection = PlanterTab:Section({
        Title = "Planters",
        Opened = true,
    })

    local AutoPlantersToggle = Track("AutoCollectPlantersToggle", PlanterSection:Toggle({
        Title = "Auto Collect Planters",
        Desc = "Harvests your own planters once they reach the growth below",
        Flag = "AutoCollectPlantersToggle",
        Callback = function(state)
            MainLogic:Set("AutoPlanters", state)
        end,
    }))

    local PlanterGrowthSlider = Track("PlanterGrowthSlider", PlanterSection:Slider({
        Title = "Collect At Growth (%)",
        Flag = "PlanterGrowthSlider",
        Value = { Min = 25, Max = 100, Default = 100 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("PlanterGrowth", value)
        end,
    }))

    local AutoPlacePlanters = Unavailable(PlanterSection:Dropdown({
        Title = "Auto Place Planters:",
        Desc = "Locked: planter active names aren't known on this game build",
        Flag = "AutoPlacePlantersDropdown",
        Values = MainLogic.Planters,
        Multi = true,
    }))

    ------------------------------------------------------------------
    -- Toys
    ------------------------------------------------------------------
    local ToysTab = Window:Tab({
        Title = "Toys",
        Desc = "Toys-related settings",
        Icon = "lucide:shapes",
        ShowTabTitle = true,
    })

    local ToySection = ToysTab:Section({
        Title = "Dispensers & Boosters",
        Opened = true,
    })

    local AutoToysToggle = Track("AutoToysToggle", ToySection:Toggle({
        Title = "Auto Use Toys",
        Desc = "Checks each toy's requirements and cooldown with the game's own rules; unusable toys are skipped",
        Flag = "AutoToysToggle",
        Callback = function(state)
            MainLogic:Set("AutoToys", state)
        end,
    }))

    local ToysDropdown = Track("ToysDropdown", ToySection:Dropdown({
        Title = "Toys:",
        Flag = "ToysDropdown",
        Values = MainLogic:GetAvailableToys(),
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("Toys", selected)
        end,
    }))

    ------------------------------------------------------------------
    -- RBC
    ------------------------------------------------------------------
    local RBCTab = Window:Tab({
        Title = "RBC",
        Desc = "Robo Bear Challenge-related settings",
        Icon = "lucide:sword",
        ShowTabTitle = true,
    })

    RBCTab:Paragraph({
        Title = "Not implemented",
        Desc = "Robo Bear Challenge automation isn't built yet.",
    })

    ------------------------------------------------------------------
    -- Webhook
    ------------------------------------------------------------------
    local WebhookTab = Window:Tab({
        Title = "Webhook",
        Desc = "Webhook-related settings",
        Icon = "lucide:link",
        ShowTabTitle = true,
    })

    local WebhookSection = WebhookTab:Section({
        Title = "Discord Webhook",
        Opened = true,
    })

    local WebhookUrlInput = Track("WebhookUrlInput", WebhookSection:Input({
        Title = "Webhook URL",
        Placeholder = "https://discord.com/api/webhooks/...",
        Flag = "WebhookUrlInput",
        Callback = function(text)
            MainLogic:Set("WebhookUrl", type(text) == "string" and text:match("^%s*(.-)%s*$") or "")
        end,
    }))

    local WebhookIntervalSlider = Track("WebhookIntervalSlider", WebhookSection:Slider({
        Title = "Interval (minutes)",
        Flag = "WebhookIntervalSlider",
        Value = { Min = 1, Max = 60, Default = 10 },
        Step = 1,
        Callback = function(value)
            MainLogic:Set("WebhookInterval", value)
        end,
    }))

    local WebhookToggle = Track("WebhookToggle", WebhookSection:Toggle({
        Title = "Send Status Updates",
        Flag = "WebhookToggle",
        Callback = function(state)
            MainLogic:Set("WebhookEnabled", state)
        end,
    }))

    WebhookSection:Button({
        Title = "Send Test Message",
        Callback = function()
            local ok, info = MainLogic:SendWebhook(true)
            Notify("Webhook", ok and "Test message sent." or ("Failed: " .. tostring(info)))
        end,
    })

    ------------------------------------------------------------------
    -- Config
    ------------------------------------------------------------------
    local ConfigTab = Window:Tab({
        Title = "Config",
        Desc = "Configuration settings",
        Icon = "lucide:settings",
        ShowTabTitle = true,
    })

    local ConfigSection = ConfigTab:Section({
        Title = "Configs",
        Opened = true,
    })

    local configName = "default"

    ConfigSection:Input({
        Title = "Config Name",
        Placeholder = "default",
        Callback = function(text)
            local trimmed = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
            configName = trimmed ~= "" and trimmed or "default"
        end,
    })

    local function BuildConfig()
        local config = Window.ConfigManager:CreateConfig(configName)
        for flag, element in Registry do
            config:Register(flag, element)
        end
        return config
    end

    ConfigSection:Button({
        Title = "Save Config",
        Callback = function()
            local ok, err = pcall(function()
                BuildConfig():Save()
            end)
            Notify("Config", ok and ("Saved \"" .. configName .. "\".") or ("Save failed: " .. tostring(err)))
        end,
    })

    ConfigSection:Button({
        Title = "Load Config",
        Callback = function()
            local ok, err = pcall(function()
                BuildConfig():Load()
            end)
            Notify("Config", ok and ("Loaded \"" .. configName .. "\".") or ("Load failed: " .. tostring(err)))
        end,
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

    local CustomWalkSpeedToggle = Track("CustomWalkSpeedToggle", PlayerTab:Toggle({
        Title = "Custom WalkSpeed",
        Flag = "CustomWalkSpeedToggle",
        Callback = function(state)
            MainLogic:SetCustomWalkSpeed(state)
        end,
    }))

    local SpeedSlider = Track("SpeedSlider", PlayerTab:Slider({
        Title = "Speed",
        Flag = "SpeedSlider",
        Value = {
            Min = 20,
            Max = 100,
            Default = 30,
        },
        Callback = function(value)
            MainLogic:Set("WalkSpeed", value)
        end,
    }))

    local CustomJumpPowerToggle = Track("CustomJumpPowerToggle", PlayerTab:Toggle({
        Title = "Custom JumpPower",
        Flag = "CustomJumpPowerToggle",
        Callback = function(state)
            MainLogic:SetCustomJumpPower(state)
        end,
    }))

    local JumpPowerSlider = Track("JumpPowerSlider", PlayerTab:Slider({
        Title = "JumpPower",
        Flag = "JumpPowerSlider",
        Value = { Min = 50, Max = 150, Default = 50 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("JumpPower", value)
        end,
    }))

    local TweenSpeedSlider = Track("TweenSpeedSlider", PlayerTab:Slider({
        Title = "Travel Speed (studs/s)",
        Desc = "Speed of tweened travel between fields, toys and the hive",
        Flag = "TweenSpeedSlider",
        Value = { Min = 20, Max = 120, Default = 50 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("TweenSpeed", value)
        end,
    }))

    local AntiAfkToggle = Track("AntiAfkToggle", PlayerTab:Toggle({
        Title = "Anti-AFK",
        Flag = "AntiAfkToggle",
        Callback = function(state)
            MainLogic:SetAntiAfk(state)
        end,
    }))

    return {
        Window = Window,
        Notify = function(options)
            WindUI:Notify(options)
        end,
        Registry = Registry,
        StatusParagraph = StatusParagraph,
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
        AutoFarmToggle = AutoFarmToggle,
        ConvertAtSlider = ConvertAtSlider,
        CollectTokensToggle = CollectTokensToggle,
        AutoDigToggle = AutoDigToggle,
        AutoSprinklerToggle = AutoSprinklerToggle,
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
        AutoKillMobsToggle = AutoKillMobsToggle,
        MobsDropdown = MobsDropdown,
        MobTimeoutSlider = MobTimeoutSlider,
        AutoQuestsToggle = AutoQuestsToggle,
        QuestNPCsDropdown = QuestNPCsDropdown,
        AutoPlantersToggle = AutoPlantersToggle,
        PlanterGrowthSlider = PlanterGrowthSlider,
        AutoPlacePlanters = AutoPlacePlanters,
        AutoToysToggle = AutoToysToggle,
        ToysDropdown = ToysDropdown,
        WebhookUrlInput = WebhookUrlInput,
        WebhookIntervalSlider = WebhookIntervalSlider,
        WebhookToggle = WebhookToggle,
        CustomWalkSpeedToggle = CustomWalkSpeedToggle,
        SpeedSlider = SpeedSlider,
        CustomJumpPowerToggle = CustomJumpPowerToggle,
        JumpPowerSlider = JumpPowerSlider,
        TweenSpeedSlider = TweenSpeedSlider,
        AntiAfkToggle = AntiAfkToggle,
    }
end

function Ui.Functions.Notify(Table: {})
    WindUI:Notify(Table)
end

return Ui
