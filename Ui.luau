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

    local ActivityParagraph = HomeTab:Paragraph({
        Title = "Activity",
        Desc = "Nothing yet.",
    })

    local StopToggle = HomeTab:Toggle({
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

    -- Only fields this account can reach; the logic refreshes the list as bees are added
    local unlockedFields = MainLogic:GetAccessibleFields()
    if #unlockedFields == 0 then
        unlockedFields = MainLogic.Fields
    end

    local FieldDropdown = Track("FieldDropdown", FarmingSection:Dropdown({
        Title = "Field:",
        Desc = "Lists the fields your bees have unlocked",
        Values = unlockedFields,
        Flag = "FieldDropdown",
        Callback = function(selected)
            MainLogic:SelectField(selected)
        end,
    }))

    local PatternDropdown = Track("FieldPatternDropdown", FarmingSection:Dropdown({
        Title = "Pattern:",
        Values = MainLogic.FieldPatterns,
        Value = "Snake",
        Flag = "FieldPatternDropdown",
        Callback = function(selected)
            if type(selected) == "string" and selected ~= "" then
                MainLogic:Set("FieldPattern", selected)
            end
        end,
    }))

    local AreaDropdown = Track("FieldAreaDropdown", FarmingSection:Dropdown({
        Title = "Field Area:",
        Desc = "Farm the whole field or only part of it",
        Values = MainLogic.FieldAreas,
        Value = "Full",
        Flag = "FieldAreaDropdown",
        Callback = function(selected)
            if type(selected) == "string" and selected ~= "" then
                MainLogic:Set("FieldArea", selected)
            end
        end,
    }))

    local AutoFarmToggle = Track("AutoFarmToggle", FarmingSection:Toggle({
        Title = "AutoFarm",
        Desc = "Farms the selected field. Any automation also farms it whenever its task queue is empty",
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

    local AvoidMobsToggle = Track("AvoidMobsToggle", FarmingSection:Toggle({
        Title = "Avoid Mobs",
        Desc = "Moves to the far side of the field when a mob comes close",
        Flag = "AvoidMobsToggle",
        Callback = function(state)
            MainLogic:Set("AvoidMobs", state)
        end,
    }))

    ------------------------------------------------------------------
    -- Convert
    ------------------------------------------------------------------
    local ConvertSection = FarmingTab:Section({
        Title = "Convert Settings",
    })

    local ConvertHoneyToggle = Track("ConvertHoneyToggle", ConvertSection:Toggle({
        Title = "Convert Honey",
        Desc = "Off keeps farming with a full bag",
        Flag = "ConvertHoneyToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("ConvertHoney", state)
        end,
    }))

    local WaitBeforeConvertToggle = Track("WaitBeforeConvertToggle", ConvertSection:Toggle({
        Title = "Wait Before Converting",
        Desc = "Keeps farming a little once full so bees can bring back their pollen",
        Flag = "WaitBeforeConvertToggle",
        Callback = function(state)
            MainLogic:Set("WaitBeforeConvert", state)
        end,
    }))

    local ConvertWaitSlider = Track("ConvertWaitSlider", ConvertSection:Slider({
        Title = "Time To Wait (seconds)",
        Flag = "ConvertWaitSlider",
        Value = { Min = 1, Max = 60, Default = 15 },
        Step = 1,
        Callback = function(value)
            MainLogic:Set("ConvertWaitTime", value)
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

    local JumpFromMobsToggle = Track("JumpFromMobsToggle", MobSection:Toggle({
        Title = "Jump From Mobs",
        Desc = "Keeps jumping whenever any mob is within the radius below",
        Flag = "JumpFromMobsToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("JumpFromMobs", state)
        end,
    }))

    local MobJumpRadiusSlider = Track("MobJumpRadiusSlider", MobSection:Slider({
        Title = "Jump Radius (studs)",
        Flag = "MobJumpRadiusSlider",
        Value = { Min = 10, Max = 100, Default = 40 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("MobJumpRadius", value)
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

    local ObjectiveSection = QuestTab:Section({
        Title = "Quest Objectives",
        Opened = true,
    })

    local QuestObjectivesToggle = Track("QuestObjectivesToggle", ObjectiveSection:Toggle({
        Title = "Do Quest Objectives",
        Desc = "Reads what your active quests still need and does it, ahead of normal AutoFarm",
        Flag = "QuestObjectivesToggle",
        Callback = function(state)
            MainLogic:Set("QuestObjectives", state)
        end,
    }))

    local QuestFarmPollenToggle = Track("QuestFarmPollenToggle", ObjectiveSection:Toggle({
        Title = "Farm Pollen",
        Desc = "Pollen, token and honey tasks; picks the quest's field or the best field of its colour",
        Flag = "QuestFarmPollenToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("QuestFarmPollen", state)
        end,
    }))

    local QuestFarmMobsToggle = Track("QuestFarmMobsToggle", ObjectiveSection:Toggle({
        Title = "Farm Mobs",
        Desc = "Defeat-monster tasks; uses the same retreat-on-low-health fighting as Combat",
        Flag = "QuestFarmMobsToggle",
        Callback = function(state)
            MainLogic:Set("QuestFarmMobs", state)
        end,
    }))

    local QuestUseToysToggle = Track("QuestUseToysToggle", ObjectiveSection:Toggle({
        Title = "Use Toys",
        Desc = "Use-toy tasks, when the toy's requirements and cooldown allow it",
        Flag = "QuestUseToysToggle",
        Callback = function(state)
            MainLogic:Set("QuestUseToys", state)
        end,
    }))

    local QuestFarmPuffshroomsToggle = Track("QuestFarmPuffshroomsToggle", ObjectiveSection:Toggle({
        Title = "Farm Puffshrooms",
        Desc = "Defeat-puffshroom tasks",
        Flag = "QuestFarmPuffshroomsToggle",
        Callback = function(state)
            MainLogic:Set("QuestFarmPuffshrooms", state)
        end,
    }))

    -- Empty means "work it out": the unlocked field with the highest share of that colour
    local bestFieldDropdowns = {}
    for _, color in MainLogic.PollenColors do
        local flag = "Best" .. color .. "FieldDropdown"
        bestFieldDropdowns[color] = Track(flag, ObjectiveSection:Dropdown({
            Title = ("Best %s Field:"):format(color),
            Desc = "Leave empty to pick the unlocked field with the most " .. color:lower() .. " pollen",
            Values = unlockedFields,
            Flag = flag,
            Callback = function(selected)
                if type(selected) == "table" then
                    selected = selected[1]
                end
                MainLogic:Set("Best" .. color .. "Field", if type(selected) == "string" and selected ~= "" then selected else nil)
            end,
        }))
    end

    local QuestStatusParagraph = ObjectiveSection:Paragraph({
        Title = "Quest Progress",
        Desc = "Turn on Auto Quests or Do Quest Objectives to see progress.",
    })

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

    local AutoPlacePlantersToggle = Track("AutoPlacePlantersToggle", PlanterSection:Toggle({
        Title = "Auto Place Planters",
        Desc = "Plants owned planters in the best unlocked fields, one per field, and replants after harvest",
        Flag = "AutoPlacePlantersToggle",
        Callback = function(state)
            MainLogic:Set("AutoPlacePlanters", state)
        end,
    }))

    -- Read from the game's own planter data; the static list is only a fallback
    local planterNames = MainLogic:GetPlanterNames()
    if #planterNames == 0 then
        planterNames = MainLogic.Planters
    end

    local AutoPlacePlanters = Track("AutoPlacePlantersDropdown", PlanterSection:Dropdown({
        Title = "Planters To Place:",
        Desc = "None selected means any planter you own",
        Flag = "AutoPlacePlantersDropdown",
        Values = planterNames,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("PlanterTypes", selected)
        end,
    }))

    local PlanterFieldsDropdown = Track("PlanterFieldsDropdown", PlanterSection:Dropdown({
        Title = "Planter Fields:",
        Desc = "None selected means pick the best unlocked field for each planter",
        Flag = "PlanterFieldsDropdown",
        Values = MainLogic.Fields,
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("PlanterFields", selected)
        end,
    }))

    local MaxPlantersSlider = Track("MaxPlantersSlider", PlanterSection:Slider({
        Title = "Max Planters Out",
        Desc = "Lowered automatically if the server refuses another planter",
        Flag = "MaxPlantersSlider",
        Value = { Min = 1, Max = 3, Default = 3 },
        Step = 1,
        Callback = function(value)
            MainLogic:Set("MaxPlanters", value)
        end,
    }))

    local PlanterStatusParagraph = PlanterSection:Paragraph({
        Title = "Planter Status",
        Desc = "Turn on a planter option to see your planters.",
    })

    ------------------------------------------------------------------
    -- Progression
    ------------------------------------------------------------------
    local ProgressionTab = Window:Tab({
        Title = "Progression",
        Desc = "Goal-based bee, hive slot and gear progression",
        Icon = "lucide:trending-up",
        ShowTabTitle = true,
    })

    local ProgressionSection = ProgressionTab:Section({
        Title = "Progression",
        Opened = true,
    })

    local GoalParagraph = ProgressionSection:Paragraph({
        Title = "Current Goal",
        Desc = "Auto Progression is off.",
    })

    local HiveParagraph = ProgressionSection:Paragraph({
        Title = "Hive & Gear",
        Desc = "Turn on Auto Progression to read the hive.",
    })

    local AutoProgressionToggle = Track("AutoProgressionToggle", ProgressionSection:Toggle({
        Title = "Auto Progression",
        Desc = "Picks the next goal, saves for it and buys it; farms the selected field in between",
        Flag = "AutoProgressionToggle",
        Callback = function(state)
            MainLogic:SetAutoProgression(state)
        end,
    }))

    local ProgressionFieldToggle = Track("ProgressionFieldToggle", ProgressionSection:Toggle({
        Title = "Farm Best Field For Hive",
        Desc = "Off: farm the field selected in Farming. On: farm the unlocked field richest in your bees' best colour",
        Flag = "ProgressionFieldToggle",
        Callback = function(state)
            MainLogic:Set("ProgressionField", state)
        end,
    }))

    local ProgressBeesToggle = Track("ProgressBeesToggle", ProgressionSection:Toggle({
        Title = "Bees: Buy & Hatch Eggs",
        Desc = "Hatches owned eggs into empty cells, buys Basic Eggs when none are left",
        Flag = "ProgressBeesToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("ProgressBees", state)
        end,
    }))

    local ProgressHiveSlotsToggle = Track("ProgressHiveSlotsToggle", ProgressionSection:Toggle({
        Title = "Buy Hive Slots",
        Desc = "Only once every unlocked cell holds a bee",
        Flag = "ProgressHiveSlotsToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("ProgressHiveSlots", state)
        end,
    }))

    local ProgressGearToggle = Track("ProgressGearToggle", ProgressionSection:Toggle({
        Title = "Buy Gear",
        Desc = "Next upgrade per slot; skipped when it needs items you don't have",
        Flag = "ProgressGearToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("ProgressGear", state)
        end,
    }))

    local AutoEquipGearToggle = Track("AutoEquipGearToggle", ProgressionSection:Toggle({
        Title = "Auto Equip Gear",
        Desc = "Equips the best owned item in each slot",
        Flag = "AutoEquipGearToggle",
        Value = true,
        Callback = function(state)
            MainLogic:Set("AutoEquipGear", state)
        end,
    }))

    local GearSlotsDropdown = Track("GearSlotsDropdown", ProgressionSection:Dropdown({
        Title = "Gear Slots:",
        Desc = "None selected means every slot",
        Flag = "GearSlotsDropdown",
        Values = { "Collector", "Container", "Belt", "Boots", "Hat", "Right Shoulder", "Left Shoulder", "Right Wing", "Left Wing" },
        Multi = true,
        Callback = function(selected)
            MainLogic:SetMulti("GearSlots", selected)
        end,
    }))

    local HoneyReserveInput = Track("HoneyReserveInput", ProgressionSection:Input({
        Title = "Honey Reserve",
        Desc = "Purchases never take your honey below this",
        Placeholder = "0",
        Flag = "HoneyReserveInput",
        Callback = function(text)
            local value = tonumber(type(text) == "string" and text:gsub("[,%s]", "") or nil)
            MainLogic:Set("HoneyReserve", value and math.max(math.floor(value), 0) or 0)
        end,
    }))

    local FeedTreatsToggle = Track("FeedTreatsToggle", ProgressionSection:Toggle({
        Title = "Feed Spare Treats",
        Desc = "Feeds owned Treats to your lowest-level bee, keeping the reserve below",
        Flag = "FeedTreatsToggle",
        Callback = function(state)
            MainLogic:Set("FeedTreats", state)
        end,
    }))

    local TreatReserveSlider = Track("TreatReserveSlider", ProgressionSection:Slider({
        Title = "Treats To Keep",
        Flag = "TreatReserveSlider",
        Value = { Min = 0, Max = 200, Default = 20 },
        Step = 5,
        Callback = function(value)
            MainLogic:Set("TreatReserve", value)
        end,
    }))

    ProgressionSection:Button({
        Title = "Re-evaluate Goals",
        Desc = "Rereads the account and retries goals that failed",
        Callback = function()
            MainLogic:ReevaluateProgression()
            Notify("Progression", "Goals re-evaluated.")
        end,
    })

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
    -- Remote control (credentials are kept by Remote.luau in its own file, never in a
    -- saved config, so none of these elements are tracked)
    ------------------------------------------------------------------
    local Remote = MainLogic.Remote
    local RemoteSection = ConfigTab:Section({
        Title = "Remote Control",
        Opened = true,
    })

    local RemoteStatusParagraph = RemoteSection:Paragraph({
        Title = "Dashboard Connection",
        Desc = Remote and Remote:GetStatusText() or "Remote.luau didn't load, so remote control is unavailable.",
    })

    if Remote then
        RemoteSection:Input({
            Title = "Website",
            Desc = "Only change this if you were given a different Denzero website address",
            Placeholder = Remote:GetUrl() or "https://...",
            Callback = function(text)
                if type(text) ~= "string" or text:match("^%s*$") then
                    return
                end
                local _, message = Remote:SetUrl(text)
                Notify("Remote Control", message)
            end,
        })

        RemoteSection:Input({
            Title = "API Key",
            Desc = "Log in with Discord on the website, create a key and paste it here. Stored in your executor workspace, never shown again",
            Placeholder = Remote:HasKey() and "saved (hidden)" or "paste key",
            Callback = function(text)
                if type(text) ~= "string" or text:match("^%s*$") then
                    return
                end
                local _, message = Remote:SetKey(text)
                Notify("Remote Control", message)
            end,
        })

        RemoteSection:Toggle({
            Title = "Enable Remote Control",
            Desc = "Lets the website's dashboard see status and send commands",
            Value = Remote.enabled,
            Callback = function(state)
                Remote:SetEnabled(state)
            end,
        })

        RemoteSection:Button({
            Title = "Forget API Key",
            Callback = function()
                Remote:ForgetKey()
                Notify("Remote Control", "API key removed and remote control turned off.")
            end,
        })
    else
        Unavailable(RemoteStatusParagraph)
    end

    local SessionSection = ConfigTab:Section({
        Title = "Performance & Session",
        Opened = true,
    })

    local DisableRenderingToggle = Track("DisableRenderingToggle", SessionSection:Toggle({
        Title = "Disable 3D Rendering",
        Desc = "Blank screen, much lower GPU use; farming keeps running",
        Flag = "DisableRenderingToggle",
        Callback = function(state)
            MainLogic:SetDisableRendering(state)
        end,
    }))

    local HideParticlesToggle = Track("HideParticlesToggle", SessionSection:Toggle({
        Title = "Hide Particles",
        Desc = "Turns off particle, trail and beam effects on this client",
        Flag = "HideParticlesToggle",
        Callback = function(state)
            MainLogic:SetHideParticles(state)
        end,
    }))

    local HideOtherPlayersToggle = Track("HideOtherPlayersToggle", SessionSection:Toggle({
        Title = "Hide Other Players",
        Flag = "HideOtherPlayersToggle",
        Callback = function(state)
            MainLogic:SetHideOtherPlayers(state)
        end,
    }))

    local AutoRejoinToggle = Track("AutoRejoinToggle", SessionSection:Toggle({
        Title = "Auto Rejoin",
        Desc = "Rejoins after a disconnect and reloads Denzero (settings start from defaults unless you load a config)",
        Flag = "AutoRejoinToggle",
        Callback = function(state)
            MainLogic:SetAutoRejoin(state)
        end,
    }))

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
        ActivityParagraph = ActivityParagraph,
        QuestStatusParagraph = QuestStatusParagraph,
        PatternDropdown = PatternDropdown,
        AreaDropdown = AreaDropdown,
        AvoidMobsToggle = AvoidMobsToggle,
        ConvertHoneyToggle = ConvertHoneyToggle,
        WaitBeforeConvertToggle = WaitBeforeConvertToggle,
        ConvertWaitSlider = ConvertWaitSlider,
        QuestObjectivesToggle = QuestObjectivesToggle,
        QuestFarmPollenToggle = QuestFarmPollenToggle,
        QuestFarmMobsToggle = QuestFarmMobsToggle,
        QuestUseToysToggle = QuestUseToysToggle,
        QuestFarmPuffshroomsToggle = QuestFarmPuffshroomsToggle,
        BestFieldDropdowns = bestFieldDropdowns,
        DisableRenderingToggle = DisableRenderingToggle,
        HideParticlesToggle = HideParticlesToggle,
        HideOtherPlayersToggle = HideOtherPlayersToggle,
        AutoRejoinToggle = AutoRejoinToggle,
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
        JumpFromMobsToggle = JumpFromMobsToggle,
        MobJumpRadiusSlider = MobJumpRadiusSlider,
        AutoQuestsToggle = AutoQuestsToggle,
        QuestNPCsDropdown = QuestNPCsDropdown,
        AutoPlantersToggle = AutoPlantersToggle,
        PlanterGrowthSlider = PlanterGrowthSlider,
        AutoPlacePlanters = AutoPlacePlanters,
        AutoPlacePlantersToggle = AutoPlacePlantersToggle,
        PlanterFieldsDropdown = PlanterFieldsDropdown,
        MaxPlantersSlider = MaxPlantersSlider,
        PlanterStatusParagraph = PlanterStatusParagraph,
        RemoteStatusParagraph = RemoteStatusParagraph,
        StopToggle = StopToggle,
        ProgressionTab = ProgressionTab,
        GoalParagraph = GoalParagraph,
        HiveParagraph = HiveParagraph,
        AutoProgressionToggle = AutoProgressionToggle,
        ProgressionFieldToggle = ProgressionFieldToggle,
        ProgressBeesToggle = ProgressBeesToggle,
        ProgressHiveSlotsToggle = ProgressHiveSlotsToggle,
        ProgressGearToggle = ProgressGearToggle,
        AutoEquipGearToggle = AutoEquipGearToggle,
        GearSlotsDropdown = GearSlotsDropdown,
        HoneyReserveInput = HoneyReserveInput,
        FeedTreatsToggle = FeedTreatsToggle,
        TreatReserveSlider = TreatReserveSlider,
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
