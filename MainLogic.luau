local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local VirtualUser = game:GetService("VirtualUser")
local GuiService = game:GetService("GuiService")
local TeleportService = game:GetService("TeleportService")

local LocalPlayer = Players.LocalPlayer

------------------------------------------------------------------
-- Minimal signal so there's no external dependency
------------------------------------------------------------------
local Signal = {}
Signal.__index = Signal

function Signal.new()
    return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn)
    local handler = { fn = fn }
    table.insert(self._handlers, handler)

    return {
        Disconnect = function()
            local index = table.find(self._handlers, handler)
            if index then
                table.remove(self._handlers, index)
            end
        end,
    }
end

function Signal:Fire(...)
    for _, handler in table.clone(self._handlers) do
        task.spawn(handler.fn, ...)
    end
end

function Signal:Destroy()
    table.clear(self._handlers)
end

------------------------------------------------------------------
-- Executor functions, looked up once so a missing one degrades instead of erroring
------------------------------------------------------------------
local Executor = {}
do
    local env = getfenv(0)
    Executor.Request = env.request or env.http_request
    Executor.SetIdentity = env.setthreadidentity or env.set_thread_identity
    Executor.GetUpvalues = env.getupvalues
    Executor.QueueOnTeleport = env.queue_on_teleport
end

-- Re-run after an auto-rejoin
local REJOIN_LOADER =
    'loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/Loader.luau"))()'

------------------------------------------------------------------
-- Game build data
------------------------------------------------------------------
-- Verified live on place 1537690962 (player stats Version 35.3) by decompiling the client
-- code named on each line. Re-check these first after a game update.
local GAME = {
    Remotes = {
        ToolCollect = "ToolCollect", -- Collectors.LocalCollect: no arguments
        HiveCommand = "PlayerHiveCommand", -- Activatables.Hives: ("ToggleHoneyMaking")
        ToyEvent = "ToyEvent", -- Activatables.Toys.ButtonEffect: (toyName)
        GiveQuest = "GiveQuest", -- PlayerGui.Camera.Controllers.NPC: (questName)
        CompleteQuest = "CompleteQuest", -- same controller: (questName)
        GiveQuestFromPool = "GiveQuestFromPool", -- same controller: (poolName)
        CompleteQuestFromPool = "CompleteQuestFromPool", -- same controller: (poolName)
        PlanterCollect = "PlanterModelCollect", -- LocalPlanters.PromptCollect: (actorId)
        PlayerActives = "PlayerActivesCommand", -- PlayerActives.ClientActivate: ({ Name = activeName })
        RetrievePlayerStats = "RetrievePlayerStats", -- RemoteFunction, returns the server's copy of the stats
        -- RemoteFunction. Camera.Controllers.Shop buyButtonPress: ("Purchase", pack) and
        -- ("Equip", pack), pack = { Category, Type, Amount? } from the shop item's values.
        -- Returns true on success. Equip verified live from 333 studs away.
        ItemPackage = "ItemPackageEvent",
        -- RemoteFunction. HoneycombTools.BuildEditor ConstructCell:
        -- (x, y, itemType, amount, confirmAll, mythicChoice) -> (newCount, success, honeycomb, discoveredBees, eggUses)
        HatchCell = "ConstructHiveCellFromEgg",
    },

    HoneyArgument = "ToggleHoneyMaking",

    -- Activatables.Hives hivePhase(): "Idle" shows "Make Honey"; every other phase shows
    -- "Stop Making Honey". ToggleHoneyMaking is a toggle, so it is only pressed while Idle.
    HiveIdlePhase = "Idle",

    -- The game's LocalScripts run at identity 2. Game modules that require() other modules
    -- refuse when called from the executor's identity, so those calls are made at this one.
    GameIdentity = 2,

    -- The sprinkler's active is "Sprinkler Builder" (EggTypes "SprinklerBuilder": "Use while
    -- standing in flowers to place a Sprinkler"). Left nil because sprinkler placement is not
    -- implemented yet; setting it only unlocks the toggle.
    SprinklerActiveName = nil,

    -- Shop item categories (workspace.Shops.*.Items.*.ItemCategory) the gear manager buys
    GearCategories = { Collector = true, Accessory = true },
}

-- Tuning. Speeds and timeouts are uncalibrated starting points.
local FARM_CONFIG = {
    TweenHeight = 3, -- studs above a destination when tweening to it
    WalkRange = 60, -- destinations farther than this are tweened to instead of walked to
    ArriveRadius = 2.5, -- horizontal distance that counts as arrived when walking
    RoamStep = 12, -- spacing between sweep waypoints inside a field
    EdgePadding = 6, -- keep this far inside the field border
    TokenRadius = 40, -- only chase tokens this close
    TokenWalkTimeout = 3,
    TokenSweepAfterEvent = 6, -- seconds spent picking up tokens after a sprout or puffshroom ends
    EventWanderRadius = 14, -- how far from a sprout or puffshroom to wander while farming it
    SchedulerIdle = 0.25,
    IdleDelay = 1,
    DigInterval = 0.1,
    ConvertStallTimeout = 15, -- pollen not dropping for this long counts as one stall
    ConvertMaxStalls = 4, -- stalls in a row before the attempt is abandoned and retried
    ConvertMaxPresses = 4, -- Make Honey presses per attempt (only ever pressed while Idle)
    ConvertPressSettle = 3, -- seconds after a press before an Idle phase counts as "didn't start"
    ConvertPadRadius = 8, -- leaving the pad stops conversion, so stay this close
    ConvertTravelAttempts = 3,
    ConvertRetryDelay = 5, -- seconds between failed attempts while a conversion is still owed
    ConvertPollDelay = 0.5,
    ConvertServerCheckInterval = 2, -- the client animates CoreStats.Pollen, so a 0 is confirmed with the server
    ConvertSettleMax = 180, -- hard cap on waiting for honey to stop rising after the bag is empty
    ConvertHoneyStableTime = 4, -- honey unchanged this long = bees done (it rose in ~2 s steps)
    ProgressionInterval = 3, -- seconds between goal re-evaluations
    GoalSwitchRatio = 0.5, -- switch goals only when another is this much cheaper (weighted)
    PurchaseRetryCooldown = 300, -- seconds to skip a goal after a failed purchase or hatch
    PurchaseMaxFailures = 3, -- failures before a goal is skipped for the rest of the session
    PurchaseVerifyTimeout = 6,
    PlanterPlaceTimeout = 6, -- seconds to wait for a placed planter to load in
    PlanterCollectTimeout = 6, -- seconds to wait for a harvested planter to unload
    PlanterPlaceCooldown = 120, -- seconds to skip a planter type after a failed placement
    PlanterCollectRadius = 8, -- LocalPlanters harvests within 12 studs; stand closer than that
    MaxPlantersCap = 3, -- UI slider maximum; the server's real limit isn't readable client-side
    ActivateSettleDelay = 0.6, -- wait after arriving before using a toy or the hive
    ToyRewardDelay = 2.5, -- wait before asking the server whether a toy use registered
    ToyRetryCooldown = 600, -- seconds to skip a toy the server refused
    ToyRequirementCacheTime = 60, -- seconds to reuse the game's requirement verdict per toy
    QuestInterval = 5,
    QuestActionCooldown = 15, -- per NPC, so a stale client cache can't spam the server
    MobSearchRadius = 80,
    MobLeashRadius = 30, -- kite inside this radius of the spawner so the mob stays engaged
    MobKiteStep = 10,
    MobSpawnWait = 10, -- seconds to wait for a ready spawner to produce its mob
    MobRetryCooldown = 120,
    MobStartHealth = 0.8, -- don't start a fight below this fraction of max health
    MobRetreatHealth = 0.6, -- leave a fight below this; one ladybug hit took ~14% on a new account
    MobRetreatCooldown = 600, -- seconds to leave a spawner alone after retreating from it
    PlanterRetryCooldown = 60,
    PlayerApplyInterval = 0.5,
    StatusInterval = 1,
    WebhookCheckInterval = 5,
    AvoidMobRadius = 25, -- while farming, a mob this close sends us to the far side of the field
    MobJumpInterval = 0.1, -- seconds between mob checks for Jump From Mobs
    QuestPlanInterval = 2, -- seconds between re-reading quest progress
    GateCacheTime = 60, -- seconds to reuse the gate verdicts
    FieldListRefresh = 30, -- seconds between refreshing the unlocked-field dropdown
    LogLines = 12, -- activity lines kept for the Home tab
    RejoinDelay = 5, -- seconds after a disconnect message before rejoining
    PatternRandomPoints = 24,
}

local function DefaultSettings()
    -- Each default must match its UI element's default: WindUI does not fire toggle or
    -- slider callbacks when the element is created.
    return {
        AutoFarm = false,
        AutoDig = false,
        CollectTokens = true,
        ConvertPercent = 100,
        AutoSprinkler = false,
        FarmSprouts = false,
        CollectSproutTokens = false,
        SproutFields = {},
        FarmPuffshrooms = false,
        PuffshroomFields = {},
        PuffshroomPriorityFields = {},
        AutoToys = false,
        Toys = {},
        AutoQuests = false,
        QuestNPCs = {},
        AutoMobs = false,
        Mobs = {},
        MobFightTimeout = 90,
        AutoPlanters = false,
        PlanterGrowth = 100,
        AutoPlacePlanters = false,
        PlanterTypes = {}, -- planter active names; empty = any owned planter
        PlanterFields = {}, -- empty = pick the best unlocked field
        MaxPlanters = 3,
        AutoProgression = false,
        ProgressBees = true, -- buy Basic Eggs and hatch owned eggs into empty cells
        ProgressHiveSlots = true,
        ProgressGear = true,
        AutoEquipGear = true,
        FeedTreats = false,
        TreatReserve = 20,
        GearSlots = {}, -- "Collector" and accessory slot names; empty = all
        HoneyReserve = 0,
        ProgressionField = false, -- opt-in: farm the hive's best field instead of the selected one
        CustomWalkSpeed = false,
        WalkSpeed = 30,
        CustomJumpPower = false,
        JumpPower = 50,
        TweenSpeed = 50,
        AntiAfk = false,
        WebhookEnabled = false,
        WebhookUrl = "",
        WebhookInterval = 10,
        FieldPattern = "Snake",
        FieldArea = "Full",
        AvoidMobs = false,
        JumpFromMobs = true,
        MobJumpRadius = 40, -- studs; uncalibrated
        ConvertHoney = true,
        WaitBeforeConvert = false,
        ConvertWaitTime = 15,
        QuestObjectives = false,
        QuestFarmPollen = true,
        QuestFarmMobs = false,
        QuestUseToys = false,
        QuestFarmPuffshrooms = false,
        DisableRendering = false,
        HideParticles = false,
        HideOtherPlayers = false,
        AutoRejoin = false,
    }
end

-- Settings that may legitimately be nil ("unset") and so never appear in DefaultSettings
local NULLABLE_SETTINGS = {
    Field = true,
    BestBlueField = true,
    BestRedField = true,
    BestWhiteField = true,
}

------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------
local function GetEvent(name: string): Instance?
    local events = ReplicatedStorage:FindFirstChild("Events")
    if not events then
        return nil
    end

    local remote = events:FindFirstChild(name)
    if remote and (remote:IsA("RemoteEvent") or remote:IsA("RemoteFunction")) then
        return remote
    end

    return nil
end

local function SafeRequire(module: Instance?): any
    if not module or not module:IsA("ModuleScript") then
        return nil
    end

    local ok, result = pcall(require, module)
    if ok then
        return result
    end

    return nil
end

-- Works for BaseParts and Models alike
local function GetWorldPosition(instance: Instance?): Vector3?
    if not instance then
        return nil
    end

    if instance:IsA("BasePart") then
        return instance.Position
    end

    if instance:IsA("Model") then
        if instance.PrimaryPart then
            return instance.PrimaryPart.Position
        end

        local ok, pivot = pcall(function()
            return instance:GetPivot().Position
        end)
        if ok and pivot then
            return pivot
        end

        local part = instance:FindFirstChildWhichIsA("BasePart", true)
        if part then
            return part.Position
        end
    end

    return nil
end

-- Top surface of a part in world space. Size.Y alone is wrong for rotated parts: the hive
-- pad is a cylinder lying on its side, so its Size.Y (25.4) is the diameter, not the height.
local function GetTopSurface(part: BasePart): Vector3
    local cframe, size = part.CFrame, part.Size
    local halfHeight = 0.5
        * (math.abs(cframe.RightVector.Y) * size.X + math.abs(cframe.UpVector.Y) * size.Y + math.abs(cframe.LookVector.Y) * size.Z)

    return part.Position + Vector3.new(0, halfHeight, 0)
end

-- Multi-select dropdowns hand back an array; settings store a set
local function ToSet(selected: any): { [string]: boolean }
    local set = {}

    if type(selected) == "table" then
        for key, value in selected do
            if type(key) == "number" and type(value) == "string" then
                set[value] = true
            elseif type(key) == "string" and value == true then
                set[key] = true
            end
        end
    elseif type(selected) == "string" and selected ~= "" then
        set[selected] = true
    end

    return set
end

local function IsEmptySet(set: { [string]: boolean }): boolean
    return next(set) == nil
end

local function FormatNumber(value: number): string
    local whole = math.floor(value + 0.5)
    local digits = tostring(math.abs(whole))
    local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()

    if grouped:sub(1, 1) == "," then
        grouped = grouped:sub(2)
    end

    return (whole < 0 and "-" or "") .. grouped
end

local function Normalize(text: string): string
    return (text:lower():gsub("%s+", ""))
end

------------------------------------------------------------------
-- Static data
------------------------------------------------------------------
local MainLogic = {
    -- Field names as they appear in workspace.FlowerZones on place 1537690962. Hub Field,
    -- Ant Field and the four Brick fields are left out: they sit in separate challenge
    -- and event areas rather than on the main map.
    Fields = {
        "Sunflower Field",
        "Dandelion Field",
        "Mushroom Field",
        "Blue Flower Field",
        "Clover Field",
        "Strawberry Field",
        "Spider Field",
        "Bamboo Field",
        "Pineapple Patch",
        "Stump Field",
        "Cactus Field",
        "Pumpkin Patch",
        "Pine Tree Forest",
        "Rose Field",
        "Mountain Top Field",
        "Coconut Field",
        "Pepper Patch",
    },

    SproutRaritys = {
        "Common",
        "Uncommon",
        "Rare",
        "Epic",
        "Legendary",
        "Supreme",
    },

    PuffshroomRaritys = {
        "Common",
        "Uncommon",
        "Rare",
        "Epic",
        "Legendary",
        "Mythic",
    },

    -- NPCs whose quests use GiveQuest/CompleteQuest ("Single Quest") or the pool variants
    -- ("Repeat Quest"), per NPCs.Get(name).Events. Riley Bee, Bucko Bee and Stick Bug use
    -- "Options" dialogs, which go through SelectNPCOption and are not automated.
    Quests = {
        "Black Bear",
        "Brown Bear",
        "Polar Bear",
        "Mother Bear",
        "Panda Bear",
        "Science Bear",
        "Spirit Bear",
        "Honey Bee",
        "Dapper Bear",
        "Gummy Bear",
        "Onett",
    },

    Planters = {
        "Plastic Planter",
        "Candy Planter",
        "Red Clay Planter",
        "Blue Clay Planter",
    },

    -- Free timed toys from workspace.Toys (ServerEffect plus a Cooldown). Left out: toys that
    -- consume items (amulet generators, memory match, the ticket Royal Jelly Dispenser),
    -- cannons and portals, and the Glue Dispenser, whose platform sits 25,000 studs up.
    Toys = {
        "Wealth Clock",
        "Honey Dispenser",
        "Treat Dispenser",
        "Blueberry Dispenser",
        "Strawberry Dispenser",
        "Coconut Dispenser",
        "Free Royal Jelly Dispenser",
        "Free Ant Pass Dispenser",
        "Free Robo Pass Dispenser",
        "Blue Field Booster",
        "Red Field Booster",
        "Field Booster",
        "Honeystorm",
        "Sprout Summoner",
    },

    FieldPatterns = { "Snake", "Square", "Diamond", "Random" },
    FieldAreas = { "Full", "Center", "Left", "Right", "Top", "Bottom" },
    PollenColors = { "Blue", "Red", "White" },

    -- Fallback only, for when workspace.FlowerZones is missing a field
    FieldPositions = {
        ["Dandelion Field"] = Vector3.new(-32, 4, 222),
        ["Mushroom Field"] = Vector3.new(-90, 4, 113),
        ["Sunflower Field"] = Vector3.new(-212, 4, 182),
        ["Clover Field"] = Vector3.new(153, 34, 198),
        -- Read from workspace.FlowerZones on place 1537690962
        ["Blue Flower Field"] = Vector3.new(146.9, 2.1, 99.3),
    },
}

function MainLogic.new()
    local self = setmetatable({}, { __index = MainLogic })

    self.StopSignal = Signal.new()
    self.stopRequested = false
    self.Settings = DefaultSettings()
    self.UiItems = nil

    self.threads = {}
    self.afkConnection = nil
    self.activeTween = nil
    self.task = "Idle"
    self.digWhileFarming = false

    self.farmField = nil
    self.farmWaypoints = nil
    self.farmWaypointIndex = 1
    self.zoneCache = {}
    self.tokenTried = setmetatable({}, { __mode = "k" })

    self.currentEvent = nil
    self.sweep = nil

    self.toyBlockedUntil = {}
    self.toyRequirementCache = {}
    self.questLastAction = {}
    self.mobRetryAt = {}
    self.planterRetryAt = {}
    self.planterPlaceRetryAt = {}
    self.planterCapDetected = nil -- set when the server refuses a placement below MaxPlanters
    self.warnedOnce = {}

    -- Conversion: `conversion` is the running attempt (re-entry guard); `conversionPending`
    -- stays set from the moment a conversion is owed until one is verified complete.
    self.conversion = nil
    self.conversionPending = false
    self.conversionRequested = false -- set by progression to convert early for a purchase
    self.nextConversionAttempt = 0
    self.lastConversion = nil

    -- Scheduler: FIFO task queue and the idle-farming default state
    self.Remote = nil -- Remote.luau instance, attached by the loader when it loads
    self.taskQueue = {}
    self.queuedKeys = {}
    self.activeTask = nil
    self.idleFarm = nil -- { Field, Since, Paused }

    -- Progression
    self.progress = nil -- last snapshot, read by the status loop
    self.progressAt = 0
    self.currentGoal = nil
    self.goals = nil
    self.goalRetryAt = {}
    self.goalFailures = {}
    self.gameModules = {}
    self.shopCatalog = nil

    self.savedWalkSpeed = nil
    self.savedJumpPower = nil

    self.fullSince = nil
    self.farmRouteKey = nil
    self.gateCache = nil
    self.questPlan = nil
    self.questPlanAt = 0
    self.questObjective = nil
    self.logLines = {}
    self.particleStates = setmetatable({}, { __mode = "k" })
    self.antiLagConnections = {}
    self.rejoinConnection = nil
    self.fieldListShown = nil

    self.sessionStartHoney = nil
    self.sessionStartClock = os.clock()
    self.lastWebhook = os.clock()

    return self
end

function MainLogic:Init(UiItems)
    self.UiItems = UiItems

    local stats = self:GetStats()
    self.sessionStartHoney = stats and stats.Honey or nil

    self:StartThread("Scheduler", function()
        self:RunScheduler()
    end)
    self:StartThread("Dig", function()
        self:RunDigLoop()
    end)
    self:StartThread("Quests", function()
        self:RunQuestLoop()
    end)
    self:StartThread("MobJump", function()
        self:RunMobJumpLoop()
    end)
    self:StartThread("Player", function()
        self:RunPlayerLoop()
    end)
    self:StartThread("Webhook", function()
        self:RunWebhookLoop()
    end)
    self:StartThread("Status", function()
        self:RunStatusLoop()
    end)
end

-- Loops restart after an error instead of dying silently
function MainLogic:StartThread(name: string, body: () -> ())
    self.threads[name] = task.spawn(function()
        while true do
            local ok, err = pcall(body)
            if ok then
                return
            end

            warn(("[Denzero] %s loop error: %s"):format(name, tostring(err)))
            task.wait(1)
        end
    end)
end

function MainLogic:Notify(title: string, content: string)
    local notify = self.UiItems and self.UiItems.Notify
    if notify then
        pcall(notify, { Title = title, Content = content, Duration = 5 })
    else
        warn(("[Denzero] %s: %s"):format(title, content))
    end
end

function MainLogic:WarnOnce(key: string, title: string, content: string)
    if self.warnedOnce[key] then
        return
    end

    self.warnedOnce[key] = true
    self:Notify(title, content)
end

function MainLogic:Log(text: string)
    table.insert(self.logLines, os.date("%H:%M:%S") .. "  " .. text)

    while #self.logLines > FARM_CONFIG.LogLines do
        table.remove(self.logLines, 1)
    end
end

function MainLogic:SetTask(text: string)
    if text ~= self.task then
        self.task = text
        self:Log(text)
    end
end

------------------------------------------------------------------
-- Settings
------------------------------------------------------------------
function MainLogic:Set(key: string, value: any)
    if self.Settings[key] == nil and not NULLABLE_SETTINGS[key] and DefaultSettings()[key] == nil then
        warn("[Denzero] unknown setting " .. tostring(key))
        return
    end

    self.Settings[key] = value
end

function MainLogic:SetMulti(key: string, selected: any)
    self:Set(key, ToSet(selected))
end

function MainLogic:ShouldStop(): boolean
    return self.stopRequested == true
end

function MainLogic:StopAll()
    if self.stopRequested then
        return
    end

    self.stopRequested = true

    if self.activeTween then
        pcall(function()
            self.activeTween:Cancel()
        end)
    end

    local humanoid = self:GetHumanoid()
    local root = self:GetRoot()
    if humanoid and root then
        humanoid:MoveTo(root.Position)
    end

    self.StopSignal:Fire()
end

function MainLogic:ResumeAll()
    self.stopRequested = false
end

function MainLogic:Dig(state: boolean)
    self:Set("AutoDig", state == true)
end

function MainLogic:Farm(state: boolean)
    self:Set("AutoFarm", state == true)

    if not state then
        self.farmWaypoints = nil
        self.farmField = nil
    end
end

function MainLogic:SelectField(selected: any)
    local fieldName = selected

    -- A multi-select dropdown hands back a table
    if type(fieldName) == "table" then
        fieldName = fieldName[1]
    end

    if type(fieldName) ~= "string" or fieldName == "" then
        self.Settings.Field = nil
    else
        self.Settings.Field = fieldName
    end

    -- Dropped so the farm loop rebuilds the route for the new field
    self.farmWaypoints = nil
    self.farmField = nil
    self.farmWaypointIndex = 1
end

function MainLogic:SetAutoProgression(state: boolean)
    self:Set("AutoProgression", state == true)

    if state then
        -- Start from a fresh read and give previously failed goals another chance
        self.progressAt = 0
        table.clear(self.goalRetryAt)
        table.clear(self.goalFailures)
    else
        self.currentGoal = nil
        self.goals = nil
        self.conversionRequested = false
    end
end

function MainLogic:ReevaluateProgression()
    self.currentGoal = nil
    table.clear(self.goalRetryAt)
    table.clear(self.goalFailures)
    self.planterCapDetected = nil
    table.clear(self.planterPlaceRetryAt)
    self:UpdateProgress(true)
end

function MainLogic:CanPlaceSprinklers(): boolean
    return GAME.SprinklerActiveName ~= nil
end

function MainLogic:Sprinkler(state: boolean)
    if state and not self:CanPlaceSprinklers() then
        self:Notify("AutoSprinkler", "The sprinkler's active name is unknown on this game build, so placement is disabled.")
        self:Set("AutoSprinkler", false)
        return
    end

    self:Set("AutoSprinkler", state == true)
end

------------------------------------------------------------------
-- Game state
------------------------------------------------------------------
function MainLogic:GetStats(): { [string]: any }?
    if not self.statCache then
        self.statCache = SafeRequire(ReplicatedStorage:FindFirstChild("ClientStatCache"))
    end

    local cache = self.statCache
    if not cache then
        return nil
    end

    local ok, stats = pcall(function()
        return cache:Get()
    end)

    if ok and type(stats) == "table" then
        return stats
    end

    return nil
end

-- The server's own copy, for confirming that an action registered
function MainLogic:GetServerStats(): { [string]: any }?
    local remote = GetEvent(GAME.Remotes.RetrievePlayerStats)
    if not remote or not remote:IsA("RemoteFunction") then
        return nil
    end

    local ok, stats = pcall(function()
        return remote:InvokeServer()
    end)

    if ok and type(stats) == "table" then
        return stats
    end

    return nil
end

-- Game time as the game's own cooldown checks see it
function MainLogic:OsTime(): number
    if self.osTimeFn == nil then
        self.osTimeFn = SafeRequire(ReplicatedStorage:FindFirstChild("OsTime")) or false
    end

    if type(self.osTimeFn) == "function" then
        local ok, now = pcall(self.osTimeFn)
        if ok and type(now) == "number" then
            return now
        end
    end

    return os.time()
end

-- Runs a game function at the game's identity so its nested require() calls are allowed
function MainLogic:CallAsGame(fn: (...any) -> ...any, ...: any): (boolean, ...any)
    if not Executor.SetIdentity then
        return pcall(fn, ...)
    end

    local args = table.pack(...)
    local result = nil

    local thread = task.spawn(function()
        Executor.SetIdentity(GAME.GameIdentity)
        result = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
    end)

    local deadline = os.clock() + 3
    while result == nil and os.clock() < deadline do
        task.wait()
    end

    if result == nil then
        pcall(task.cancel, thread)
        return false, "timed out"
    end

    return table.unpack(result, 1, result.n)
end

-- require() at the game's identity, cached. `path` is a dotted path under ReplicatedStorage.
function MainLogic:RequireGame(path: string): any
    local cached = self.gameModules[path]
    if cached ~= nil then
        return cached or nil
    end

    local instance: Instance? = ReplicatedStorage
    for part in path:gmatch("[^%.]+") do
        instance = instance and instance:FindFirstChild(part)
    end

    local module = nil
    if instance and instance:IsA("ModuleScript") then
        local ok, result = self:CallAsGame(require, instance)
        if ok then
            module = result
        end
    end

    -- false marks "tried and failed" so a missing module isn't required every tick
    self.gameModules[path] = module or false
    return module
end

-- Refetch the client stat cache from the server, as the game does after a purchase
function MainLogic:RefreshStatCache()
    local cache = self:RequireGame("ClientStatCache")
    if type(cache) == "table" and type(cache.Update) == "function" then
        self:CallAsGame(function()
            cache:Update()
        end)
    end
end

function MainLogic:GetCharacter(): Model?
    local character = LocalPlayer.Character
    if not character or not character.Parent then
        return nil
    end

    return character
end

function MainLogic:GetRoot(): BasePart?
    local character = self:GetCharacter()
    if not character then
        return nil
    end

    return character:FindFirstChild("HumanoidRootPart")
end

function MainLogic:GetHumanoid(): Humanoid?
    local character = self:GetCharacter()
    if not character then
        return nil
    end

    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if humanoid and humanoid.Health > 0 then
        return humanoid
    end

    return nil
end

-- Pollen / Capacity live under the local player CoreStats folder
function MainLogic:GetPollen(): (number, number)
    local coreStats = LocalPlayer:FindFirstChild("CoreStats")
    if not coreStats then
        return 0, 0
    end

    local pollen = coreStats:FindFirstChild("Pollen")
    local capacity = coreStats:FindFirstChild("Capacity")

    return (pollen and pollen.Value) or 0, (capacity and capacity.Value) or 0
end

function MainLogic:GetHoney(): number?
    local coreStats = LocalPlayer:FindFirstChild("CoreStats")
    local honey = coreStats and coreStats:FindFirstChild("Honey")

    if honey then
        return honey.Value
    end

    return nil
end

function MainLogic:IsBackpackFull(): boolean
    local pollen, capacity = self:GetPollen()

    if capacity <= 0 then
        return false
    end

    return pollen >= capacity * (self.Settings.ConvertPercent / 100)
end

function MainLogic:FireToolCollect(): boolean
    local remote = GetEvent(GAME.Remotes.ToolCollect)
    if not remote then
        return false
    end

    return pcall(function()
        remote:FireServer()
    end)
end

------------------------------------------------------------------
-- Movement
------------------------------------------------------------------
-- Instant CFrame jumps get flagged, so long trips are tweened at Settings.TweenSpeed
function MainLogic:TweenTo(position: Vector3): boolean
    local root = self:GetRoot()
    local character = root and root.Parent
    if not root or not character then
        return false
    end

    local distance = (root.Position - position).Magnitude
    if distance < 1 then
        return true
    end

    local rotation = root.CFrame - root.CFrame.Position
    local duration = distance / math.max(self.Settings.TweenSpeed, 1)

    -- Collisions off for the trip so the straight-line path can pass through terrain
    local savedCollisions = {}
    for _, part in character:GetDescendants() do
        if part:IsA("BasePart") then
            savedCollisions[part] = part.CanCollide
        end
    end

    local steady = RunService.Stepped:Connect(function()
        for part in savedCollisions do
            if part.Parent then
                part.CanCollide = false
            end
        end

        if root.Parent then
            root.AssemblyLinearVelocity = Vector3.zero
        end
    end)

    local tween = TweenService:Create(root, TweenInfo.new(duration, Enum.EasingStyle.Linear), {
        CFrame = CFrame.new(position) * rotation,
    })

    local state = nil
    local completed = tween.Completed:Connect(function(playbackState)
        state = playbackState
    end)

    self.activeTween = tween
    tween:Play()

    local ok, err = pcall(function()
        while state == nil do
            if self:ShouldStop() or not root.Parent or not self:GetHumanoid() then
                tween:Cancel()
                break
            end

            task.wait()
        end
    end)

    completed:Disconnect()
    steady:Disconnect()
    self.activeTween = nil

    for part, canCollide in savedCollisions do
        if part.Parent then
            part.CanCollide = canCollide
        end
    end

    if not ok then
        warn("[Denzero] tween failed: " .. tostring(err))
        return false
    end

    return state == Enum.PlaybackState.Completed
end

-- Short moves walk like a player would
function MainLogic:WalkTo(position: Vector3, timeout: number?): boolean
    local humanoid = self:GetHumanoid()
    local root = self:GetRoot()
    if not humanoid or not root then
        return false
    end

    local function Horizontal(point: Vector3): Vector3
        return Vector3.new(point.X, 0, point.Z)
    end

    local distance = (Horizontal(root.Position) - Horizontal(position)).Magnitude
    if distance <= FARM_CONFIG.ArriveRadius then
        return true
    end

    local limit = timeout or (distance / math.max(humanoid.WalkSpeed, 8)) * 1.6 + 1
    local deadline = os.clock() + limit
    local reissueAt = 0

    while os.clock() < deadline do
        if self:ShouldStop() or not root.Parent or humanoid.Health <= 0 then
            if root.Parent then
                humanoid:MoveTo(root.Position)
            end
            return false
        end

        -- MoveTo gives up on its own after 8 seconds, so keep re-issuing it
        if os.clock() >= reissueAt then
            humanoid:MoveTo(position)
            reissueAt = os.clock() + 2
        end

        if (Horizontal(root.Position) - Horizontal(position)).Magnitude <= FARM_CONFIG.ArriveRadius then
            return true
        end

        task.wait(0.05)
    end

    return false
end

function MainLogic:GoTo(position: Vector3): boolean
    local root = self:GetRoot()
    if not root then
        return false
    end

    if (root.Position - position).Magnitude > FARM_CONFIG.WalkRange then
        return self:TweenTo(position + Vector3.new(0, FARM_CONFIG.TweenHeight, 0))
    end

    return self:WalkTo(position)
end

------------------------------------------------------------------
-- Fields
------------------------------------------------------------------
-- Field parts carry their real position AND size, so prefer them over FieldPositions
function MainLogic:GetFieldPart(fieldName: string): BasePart?
    local cached = self.zoneCache[fieldName]
    if cached and cached.Parent then
        return cached
    end

    local zones = workspace:FindFirstChild("FlowerZones")
    if not zones then
        return nil
    end

    local exact = zones:FindFirstChild(fieldName)
    if exact and exact:IsA("BasePart") then
        self.zoneCache[fieldName] = exact
        return exact
    end

    -- Zone names do not always match the dropdown spelling, so compare with
    -- case and spaces ignored ("Blueflower Field" vs the real "Blue Flower Field")
    local needle = Normalize(fieldName)

    for _, zone in zones:GetChildren() do
        if zone:IsA("BasePart") and Normalize(zone.Name) == needle then
            self.zoneCache[fieldName] = zone
            return zone
        end
    end

    -- Last resort: match on the name without its "Field" suffix
    local shortNeedle = Normalize((fieldName:gsub("%s*Field$", "")))

    if shortNeedle ~= "" then
        for _, zone in zones:GetChildren() do
            if zone:IsA("BasePart") and Normalize(zone.Name):find(shortNeedle, 1, true) then
                self.zoneCache[fieldName] = zone
                return zone
            end
        end
    end

    return nil
end

-- Horizontal containment in the zone's own frame, so rotated fields work too
function MainLogic:IsInsideZone(zone: BasePart, position: Vector3, margin: number?): boolean
    local localPoint = zone.CFrame:PointToObjectSpace(position)
    local pad = margin or 0

    return math.abs(localPoint.X) <= zone.Size.X / 2 + pad
        and math.abs(localPoint.Z) <= zone.Size.Z / 2 + pad
        and math.abs(localPoint.Y) <= 40
end

function MainLogic:FindFieldAt(position: Vector3): (string?, BasePart?)
    for _, fieldName in MainLogic.Fields do
        local zone = self:GetFieldPart(fieldName)
        if zone and self:IsInsideZone(zone, position, 2) then
            return fieldName, zone
        end
    end

    return nil, nil
end

function MainLogic:GetFieldSurface(fieldName: string): (Vector3?, BasePart?)
    local zone = self:GetFieldPart(fieldName)
    if zone then
        return GetTopSurface(zone), zone
    end

    return MainLogic.FieldPositions[fieldName], nil
end

------------------------------------------------------------------
-- Unlocked fields
------------------------------------------------------------------
-- Bee count is the number of filled cells in the stats Honeycomb grid
function MainLogic:GetBeeCount(): number
    local stats = self:GetStats()
    local grid = stats and stats.Honeycomb
    local count = 0

    if type(grid) == "table" then
        for _, column in grid do
            if type(column) == "table" then
                for _, cell in column do
                    if type(cell) == "table" and cell.Type then
                        count += 1
                    end
                end
            end
        end
    end

    return count
end

-- Whether any bee gate is open for this account, by the gates' own Requirements modules
-- through StatReqs (the same check GateManager uses to make a door passable)
function MainLogic:AnyGateOpen(): boolean
    local cache = self.gateCache
    if cache and os.clock() < cache.Expires then
        return cache.Open
    end

    local open = false
    local gates = workspace:FindFirstChild("Gates")
    local stats = self:GetStats()

    if not self.statReqs then
        self.statReqs = SafeRequire(ReplicatedStorage:FindFirstChild("StatReqs"))
    end

    if gates and stats and type(self.statReqs) == "table" then
        for _, gate in gates:GetChildren() do
            if gate.Name:match("^%d+ Bee Gate$") then
                local list = SafeRequire(gate:FindFirstChild("Requirements"))
                if list then
                    local ok, passed = self:CallAsGame(self.statReqs.Check, stats, list)
                    if ok and passed then
                        open = true
                        break
                    end
                end
            end
        end
    end

    self.gateCache = { Open = open, Expires = os.clock() + FARM_CONFIG.GateCacheTime }
    return open
end

-- Starting Zone fields (tagged by the game's own ZoneGroup value) are always open. Fields
-- are not linked to specific gates in game data, so once any bee gate opens they all show.
function MainLogic:IsFieldAccessible(fieldName: string): boolean
    local zone = self:GetFieldPart(fieldName)
    if not zone then
        return false
    end

    local group = zone:FindFirstChild("ZoneGroup")
    if group and group:IsA("StringValue") and group.Value == "Starting Zone" then
        return true
    end

    return self:AnyGateOpen()
end

function MainLogic:GetAccessibleFields(): { string }
    local fields = {}

    for _, fieldName in MainLogic.Fields do
        if self:IsFieldAccessible(fieldName) then
            table.insert(fields, fieldName)
        end
    end

    return fields
end

-- Highest share of a pollen colour among unlocked fields, from each zone's colour values
function MainLogic:BestFieldForColor(color: string): string?
    local chosen = self.Settings["Best" .. color .. "Field"]
    if chosen and self:IsFieldAccessible(chosen) then
        return chosen
    end

    local best, bestShare = nil, -1
    for _, fieldName in self:GetAccessibleFields() do
        local zone = self:GetFieldPart(fieldName)
        local share = zone and zone:FindFirstChild(color)
        if share and share:IsA("NumberValue") and share.Value > bestShare then
            best, bestShare = fieldName, share.Value
        end
    end

    return best
end

------------------------------------------------------------------
-- Field routes
------------------------------------------------------------------
-- Part of the field to farm, as a centre offset and half extents in the zone's frame
local function FieldSubArea(halfX: number, halfZ: number, area: string): (number, number, number, number)
    if area == "Center" then
        return 0, 0, halfX * 0.5, halfZ * 0.5
    elseif area == "Left" then
        return -halfX * 0.5, 0, halfX * 0.5, halfZ
    elseif area == "Right" then
        return halfX * 0.5, 0, halfX * 0.5, halfZ
    elseif area == "Top" then
        return 0, -halfZ * 0.5, halfX, halfZ * 0.5
    elseif area == "Bottom" then
        return 0, halfZ * 0.5, halfX, halfZ * 0.5
    end

    return 0, 0, halfX, halfZ
end

-- Points in the zone's local XZ plane for each pattern
local function PatternPoints(pattern: string, cx: number, cz: number, hx: number, hz: number, step: number): { Vector2 }
    local points = {}

    if pattern == "Square" then
        -- Concentric rectangles, outermost first
        local inset = 0
        while inset < math.min(hx, hz) do
            local x0, x1 = cx - hx + inset, cx + hx - inset
            local z0, z1 = cz - hz + inset, cz + hz - inset
            table.insert(points, Vector2.new(x0, z0))
            table.insert(points, Vector2.new(x1, z0))
            table.insert(points, Vector2.new(x1, z1))
            table.insert(points, Vector2.new(x0, z1))
            inset += step
        end
    elseif pattern == "Diamond" then
        -- Rhombus loops shrinking towards the centre
        for _, scale in { 1, 0.66, 0.33 } do
            table.insert(points, Vector2.new(cx, cz - hz * scale))
            table.insert(points, Vector2.new(cx + hx * scale, cz))
            table.insert(points, Vector2.new(cx, cz + hz * scale))
            table.insert(points, Vector2.new(cx - hx * scale, cz))
        end
    elseif pattern == "Random" then
        for _ = 1, FARM_CONFIG.PatternRandomPoints do
            table.insert(points, Vector2.new(cx + (math.random() * 2 - 1) * hx, cz + (math.random() * 2 - 1) * hz))
        end
    else
        -- Snake: columns, reversing every other one so the path never jumps across
        local columns = math.max(1, math.ceil(hx * 2 / step))
        local rows = math.max(1, math.ceil(hz * 2 / step))

        for column = 0, columns do
            local x = cx - hx + column * (hx * 2) / columns
            for row = 0, rows do
                local travelled = row * (hz * 2) / rows
                local z = if column % 2 == 0 then cz - hz + travelled else cz + hz - travelled
                table.insert(points, Vector2.new(x, z))
            end
        end
    end

    return points
end

function MainLogic:BuildFieldWaypoints(fieldName: string): { Vector3 }?
    local zone = self:GetFieldPart(fieldName)
    if not zone then
        return nil
    end

    local surfaceY = GetTopSurface(zone).Y
    local halfX = math.max(zone.Size.X / 2 - FARM_CONFIG.EdgePadding, 1)
    local halfZ = math.max(zone.Size.Z / 2 - FARM_CONFIG.EdgePadding, 1)

    local cx, cz, hx, hz = FieldSubArea(halfX, halfZ, self.Settings.FieldArea)
    local points = PatternPoints(self.Settings.FieldPattern, cx, cz, hx, hz, FARM_CONFIG.RoamStep)

    local waypoints = {}
    for _, point in points do
        local world = zone.CFrame:PointToWorldSpace(Vector3.new(point.X, 0, point.Y))
        table.insert(waypoints, Vector3.new(world.X, surfaceY, world.Z))
    end

    return waypoints
end

------------------------------------------------------------------
-- Tokens
------------------------------------------------------------------
function MainLogic:FindNearestToken(zone: BasePart?, from: Vector3, radius: number): BasePart?
    local folder = workspace:FindFirstChild("Collectibles")
    if not folder then
        return nil
    end

    local best, bestDistance = nil, nil

    for _, token in folder:GetChildren() do
        if token:IsA("BasePart") and token.Transparency < 0.6 and not self.tokenTried[token] then
            local distance = (token.Position - from).Magnitude

            if distance <= radius
                and (not zone or self:IsInsideZone(zone, token.Position, 2))
                and (bestDistance == nil or distance < bestDistance)
            then
                best, bestDistance = token, distance
            end
        end
    end

    return best
end

-- One token per call, so the scheduler can still preempt between pickups.
-- Tokens that survive a visit belong to someone else and are skipped from then on.
function MainLogic:CollectNearestToken(zone: BasePart?, radius: number): boolean
    local root = self:GetRoot()
    if not root then
        return false
    end

    local token = self:FindNearestToken(zone, root.Position, radius)
    if not token then
        return false
    end

    self.tokenTried[token] = true
    self:WalkTo(token.Position, FARM_CONFIG.TokenWalkTimeout)

    return true
end

------------------------------------------------------------------
-- Field farming
------------------------------------------------------------------
function MainLogic:FarmStep(fieldName: string)
    local surface, zone = self:GetFieldSurface(fieldName)
    if not surface then
        self:WarnOnce("field:" .. fieldName, "AutoFarm", ("No position known for %s"):format(fieldName))
        task.wait(FARM_CONFIG.IdleDelay)
        return
    end

    local root = self:GetRoot()
    if not root then
        return
    end

    local inside = if zone then self:IsInsideZone(zone, root.Position, 4) else (root.Position - surface).Magnitude < 30
    self.digWhileFarming = inside

    if not inside then
        self:TweenTo(surface + Vector3.new(0, FARM_CONFIG.TweenHeight, 0))
        return
    end

    local routeKey = ("%s|%s|%s"):format(fieldName, self.Settings.FieldPattern, self.Settings.FieldArea)
    if self.farmWaypoints == nil or self.farmRouteKey ~= routeKey then
        local built = self:BuildFieldWaypoints(fieldName)
        if not built or #built == 0 then
            self:WarnOnce("route:" .. fieldName, "AutoFarm", ("Could not build a route for %s"):format(fieldName))
            task.wait(FARM_CONFIG.IdleDelay)
            return
        end

        -- Start the sweep at the waypoint nearest to where we entered
        local nearest, nearestDistance = 1, math.huge
        for index, point in built do
            local distance = (point - root.Position).Magnitude
            if distance < nearestDistance then
                nearest, nearestDistance = index, distance
            end
        end

        self.farmWaypoints = built
        self.farmField = fieldName
        self.farmRouteKey = routeKey
        self.farmWaypointIndex = nearest
    end

    -- A mob close by: head for the waypoint farthest from it instead of the next one
    if self.Settings.AvoidMobs then
        local monster = self:FindMonsterNear(root.Position, FARM_CONFIG.AvoidMobRadius)
        local monsterPosition = monster and GetWorldPosition(monster)

        if monsterPosition then
            local farthest, farthestDistance = nil, -1
            for _, point in self.farmWaypoints do
                local distance = (point - monsterPosition).Magnitude
                if distance > farthestDistance then
                    farthest, farthestDistance = point, distance
                end
            end

            if farthest then
                self:WalkTo(farthest, 3)
                return
            end
        end
    end

    if self.Settings.CollectTokens and self:CollectNearestToken(zone, FARM_CONFIG.TokenRadius) then
        return
    end

    local waypoints = self.farmWaypoints
    local index = self.farmWaypointIndex
    if index > #waypoints then
        index = 1
    end

    self.farmWaypointIndex = index + 1
    self:WalkTo(waypoints[index])
end

------------------------------------------------------------------
-- Honey conversion
------------------------------------------------------------------
function MainLogic:GetHive(): Instance?
    local reference = LocalPlayer:FindFirstChild("Honeycomb")
    if reference and reference:IsA("ObjectValue") and reference.Value then
        return reference.Value
    end

    local honeycombs = workspace:FindFirstChild("Honeycombs")
    if not honeycombs then
        return nil
    end

    for _, hive in honeycombs:GetChildren() do
        local owner = hive:FindFirstChild("Owner")
        if owner and owner.Value == LocalPlayer then
            return hive
        end
    end

    return nil
end

-- The "Make Honey" button appears on the hive's pad in workspace.HivePlatforms. The hive's
-- Platform ObjectValue points at a pad Model whose walkable surface is its "Platform" Part.
function MainLogic:GetHiveStandPosition(): Vector3?
    local hive = self:GetHive()
    local platformRef = hive and hive:FindFirstChild("Platform")
    local pad = platformRef and platformRef:IsA("ObjectValue") and platformRef.Value
    local surface = pad and (if pad:IsA("BasePart") then pad else pad:FindFirstChild("Platform"))

    if surface and surface:IsA("BasePart") then
        return GetTopSurface(surface) + Vector3.new(0, 3, 0)
    end

    local spawnPos = LocalPlayer:FindFirstChild("SpawnPos")
    if spawnPos and spawnPos:IsA("CFrameValue") then
        return spawnPos.Value.Position + Vector3.new(0, 3, 0)
    end

    return nil
end

-- Same source as the hive button's hivePhase(): the hive's Phase value. Live values seen:
-- "Idle", and "ProducingHoney" for as long as honey-making is switched on.
function MainLogic:GetHivePhase(): string?
    local hive = self:GetHive()
    local phase = hive and hive:FindFirstChild("Phase")

    if phase and phase:IsA("StringValue") then
        return phase.Value
    end

    return nil
end

-- Conversion is one blocking job inside the scheduler, so nothing else can move the
-- character while it runs. Its stages:
--   Travel   -> reach the hive pad (retried)
--   Start    -> press Make Honey, but only while the hive is Idle (the button is a toggle)
--   Convert  -> hold the pad while pollen drops; re-press if the hive falls back to Idle
--   Settle   -> bag confirmed empty by the server; wait until honey stops rising
--   Verify   -> server pollen is 0 and server honey went up
-- A failed attempt leaves conversionPending set, so farming cannot resume on a half-
-- converted bag; the scheduler retries after ConvertRetryDelay.

function MainLogic:SetConversionStage(conv: { [string]: any }, stage: string)
    conv.Stage = stage
    conv.StageSince = os.clock()
    self:SetTask("Converting: " .. stage)
end

function MainLogic:GetServerPollenAndHoney(): (number?, number?)
    local server = self:GetServerStats()
    if not server then
        return nil, nil
    end

    return tonumber(server.Pollen), tonumber(server.Honey)
end

-- Stay on the pad: leaving it stops conversion. Returns false when the character is gone.
function MainLogic:HoldHivePad(standAt: Vector3): boolean
    local root = self:GetRoot()
    if not root or not self:GetHumanoid() then
        return false
    end

    if (root.Position - standAt).Magnitude > FARM_CONFIG.ConvertPadRadius then
        return self:TweenTo(standAt)
    end

    return true
end

-- Presses Make Honey only when the hive reports Idle, so a press can never switch an
-- active conversion off. Returns true if it pressed.
function MainLogic:PressMakeHoney(conv: { [string]: any }, remote: Instance): boolean
    if self:GetHivePhase() ~= GAME.HiveIdlePhase then
        return false
    end

    if conv.Presses >= FARM_CONFIG.ConvertMaxPresses then
        return false
    end

    if os.clock() - (conv.LastPress or 0) < FARM_CONFIG.ConvertPressSettle then
        return false
    end

    conv.Presses += 1
    conv.LastPress = os.clock()

    pcall(function()
        (remote :: RemoteEvent):FireServer(GAME.HoneyArgument)
    end)

    return true
end

function MainLogic:RunConversion(conv: { [string]: any }): (boolean, string)
    local remote = GetEvent(GAME.Remotes.HiveCommand)
    if not remote then
        self:WarnOnce("nohivecommand", "Convert", GAME.Remotes.HiveCommand .. " remote is missing.")
        return false, "remote missing"
    end

    -- Travel
    self:SetConversionStage(conv, "travelling to hive")

    local standAt = nil
    for _ = 1, FARM_CONFIG.ConvertTravelAttempts do
        standAt = self:GetHiveStandPosition()
        if not standAt then
            self:WarnOnce("nohive", "Convert", "No hive found. Claim a hive first.")
            return false, "no hive"
        end

        if self:TweenTo(standAt) then
            break
        end

        if self:ShouldStop() or not self:GetHumanoid() then
            return false, "interrupted while travelling"
        end

        task.wait(1)
    end

    local root = self:GetRoot()
    if not standAt or not root or (root.Position - standAt).Magnitude > FARM_CONFIG.ConvertPadRadius then
        return false, "could not reach the hive"
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    -- The server's numbers are the reference; the client animates CoreStats
    local serverPollen, serverHoney = self:GetServerPollenAndHoney()
    local clientPollen = self:GetPollen()
    conv.StartPollen = serverPollen or clientPollen
    conv.StartHoney = serverHoney or self:GetHoney()

    if conv.StartPollen <= 0 then
        return true, "bag already empty"
    end

    -- Start
    self:SetConversionStage(conv, "starting")
    self:PressMakeHoney(conv, remote)

    -- Convert
    self:SetConversionStage(conv, "converting")

    local lastPollen = clientPollen
    local lastProgress = os.clock()
    local stalls = 0
    local nextServerCheck = 0

    while true do
        if self:ShouldStop() then
            return false, "stopped"
        end

        task.wait(FARM_CONFIG.ConvertPollDelay)

        local travelled = false
        local before = self:GetRoot()
        if before and (before.Position - standAt).Magnitude > FARM_CONFIG.ConvertPadRadius then
            travelled = true
        end

        if not self:HoldHivePad(standAt) then
            return false, "character lost"
        end

        if travelled then
            -- Time spent walking back isn't a stall
            lastProgress = os.clock()
        end

        local pollen = self:GetPollen()

        -- Moving off the pad (or a refused press) drops the hive back to Idle
        if pollen > 0 then
            self:PressMakeHoney(conv, remote)
        end

        if pollen <= 0 and os.clock() >= nextServerCheck then
            nextServerCheck = os.clock() + FARM_CONFIG.ConvertServerCheckInterval

            local confirmed = self:GetServerPollenAndHoney()
            if confirmed ~= nil and confirmed <= 0 then
                break
            end

            if confirmed ~= nil then
                pollen = confirmed
            end
        end

        if pollen < lastPollen then
            lastPollen = pollen
            lastProgress = os.clock()
            stalls = 0
        elseif os.clock() - lastProgress > FARM_CONFIG.ConvertStallTimeout then
            stalls += 1
            lastProgress = os.clock()

            if stalls >= FARM_CONFIG.ConvertMaxStalls then
                return false, ("pollen stuck at %s"):format(FormatNumber(pollen))
            end

            self:Log(("Convert: no progress for %ds (phase %s), checking again"):format(
                FARM_CONFIG.ConvertStallTimeout,
                tostring(self:GetHivePhase())
            ))
        end
    end

    -- Settle: an empty bag isn't the end, the bees are still turning their load into
    -- honey, and leaving now hands the unconverted part back (seen: 96 of 200).
    self:SetConversionStage(conv, "bees finishing")

    local settleDeadline = os.clock() + FARM_CONFIG.ConvertSettleMax
    local lastHoney = self:GetHoney()
    local stableSince = os.clock()

    while os.clock() < settleDeadline do
        if self:ShouldStop() then
            return false, "stopped while settling"
        end

        if not self:HoldHivePad(standAt) then
            return false, "character lost while settling"
        end

        local honey = self:GetHoney()
        if honey ~= lastHoney then
            lastHoney = honey
            stableSince = os.clock()
        elseif os.clock() - stableSince >= FARM_CONFIG.ConvertHoneyStableTime then
            break
        end

        task.wait(0.25)
    end

    -- Verify with the server
    self:SetConversionStage(conv, "verifying")

    local finalPollen, finalHoney = self:GetServerPollenAndHoney()
    if finalPollen == nil then
        -- No server read available; the client values are the best evidence left
        finalPollen = self:GetPollen()
        finalHoney = self:GetHoney()
    end

    if finalPollen > 0 then
        return false, ("bag refilled or not converted (%s pollen left)"):format(FormatNumber(finalPollen))
    end

    conv.Gained = (finalHoney and conv.StartHoney) and (finalHoney - conv.StartHoney) or nil
    if conv.Gained ~= nil and conv.Gained <= 0 then
        return false, "pollen gone but no honey received"
    end

    return true, "verified"
end

function MainLogic:ConvertHoney(): boolean
    -- Re-entry guard: one conversion at a time
    if self.conversion then
        return false
    end

    local conv: { [string]: any } = { Stage = "start", StageSince = os.clock(), StartedAt = os.clock(), Presses = 0 }
    self.conversion = conv

    local ok, success, reason = pcall(self.RunConversion, self, conv)
    self.conversion = nil

    if not ok then
        warn("[Denzero] conversion error: " .. tostring(success))
        success, reason = false, "error"
    end

    local elapsed = os.clock() - conv.StartedAt
    self.lastConversion = {
        Ok = success,
        Reason = reason,
        Pollen = conv.StartPollen,
        Gained = conv.Gained,
        Seconds = elapsed,
        At = os.clock(),
    }

    if success and conv.Gained then
        self:Log(("Converted %s pollen into +%s honey (%ds)"):format(
            FormatNumber(conv.StartPollen or 0),
            FormatNumber(conv.Gained),
            math.floor(elapsed)
        ))
    elseif not success then
        self:Log("Convert failed: " .. tostring(reason))
    end

    return success == true
end

------------------------------------------------------------------
-- Toys
------------------------------------------------------------------
function MainLogic:GetAvailableToys(): { string }
    local toys = workspace:FindFirstChild("Toys")
    local available = {}

    for _, name in MainLogic.Toys do
        local toy = toys and toys:FindFirstChild(name)
        if toy and toy:FindFirstChild("ServerEffect") and toy:FindFirstChild("Platform") then
            table.insert(available, name)
        end
    end

    return available
end

-- The game's own requirement check (Activatables.Toys.checkReqs -> StatReqs.Check)
function MainLogic:CheckToyRequirements(toy: Instance, stats: { [string]: any }): boolean
    local requirements = toy:FindFirstChild("Requirements")
    if not requirements then
        return true
    end

    if not self.statReqs then
        self.statReqs = SafeRequire(ReplicatedStorage:FindFirstChild("StatReqs"))
    end

    local list = SafeRequire(requirements)
    if type(self.statReqs) ~= "table" or type(self.statReqs.Check) ~= "function" or not list then
        return false
    end

    local ok, passed = self:CallAsGame(self.statReqs.Check, stats, list)
    return ok and passed == true
end

-- Mirrors Activatables.Toys: cooldown first because it's cheap, then requirements
function MainLogic:IsToyReady(toy: Instance, stats: { [string]: any }): boolean
    if (self.toyBlockedUntil[toy.Name] or 0) > os.clock() then
        return false
    end

    local busy = toy:FindFirstChild("Busy")
    if busy and busy:IsA("BoolValue") and busy.Value then
        return false
    end

    local cooldown = toy:FindFirstChild("Cooldown")
    local toyTimes = stats.ToyTimes or {}
    if cooldown and self:OsTime() - (toyTimes[toy.Name] or 0) < cooldown.Value then
        return false
    end

    -- Requirements (bee count, badges, group) change slowly, so the result is cached briefly
    local cached = self.toyRequirementCache[toy.Name]
    if cached and os.clock() < cached.Expires then
        return cached.Passed
    end

    local passed = self:CheckToyRequirements(toy, stats)
    self.toyRequirementCache[toy.Name] = { Passed = passed, Expires = os.clock() + FARM_CONFIG.ToyRequirementCacheTime }

    return passed
end

function MainLogic:NextReadyToy(): Instance?
    local toys = workspace:FindFirstChild("Toys")
    local stats = self:GetStats()
    if not toys or not stats or IsEmptySet(self.Settings.Toys) then
        return nil
    end

    for name in self.Settings.Toys do
        local toy = toys:FindFirstChild(name)
        if toy and toy:FindFirstChild("Platform") and self:IsToyReady(toy, stats) then
            return toy
        end
    end

    return nil
end

function MainLogic:UseToy(toy: Instance): boolean
    local platform = toy:FindFirstChild("Platform")
    local remote = GetEvent(GAME.Remotes.ToyEvent)
    if not platform or not platform:IsA("BasePart") or not remote then
        self.toyBlockedUntil[toy.Name] = os.clock() + FARM_CONFIG.ToyRetryCooldown
        return false
    end

    local standAt = GetTopSurface(platform) + Vector3.new(0, 3, 0)
    if not self:TweenTo(standAt) then
        return false
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    pcall(function()
        remote:FireServer(toy.Name)
    end)

    task.wait(FARM_CONFIG.ToyRewardDelay)

    -- The game records ToyTimes client-side when its own button is pressed; we bypass the
    -- button, so copy the server's value into the cache. Unchanged means it was refused.
    local server = self:GetServerStats()
    local serverTime = server and server.ToyTimes and server.ToyTimes[toy.Name]
    local stats = self:GetStats()

    if stats and serverTime then
        stats.ToyTimes = stats.ToyTimes or {}
        stats.ToyTimes[toy.Name] = serverTime
    end

    local registered = serverTime ~= nil and self:OsTime() - serverTime < 30
    if not registered then
        self.toyBlockedUntil[toy.Name] = os.clock() + FARM_CONFIG.ToyRetryCooldown
    end

    -- Pick up anything the toy dropped nearby
    if self.Settings.CollectTokens then
        local deadline = os.clock() + 3
        repeat
            local picked = self:CollectNearestToken(nil, 25)
            task.wait()
        until not picked or os.clock() >= deadline
    end

    return registered
end

------------------------------------------------------------------
-- Quests
------------------------------------------------------------------
function MainLogic:QuestTick()
    if IsEmptySet(self.Settings.QuestNPCs) then
        return
    end

    if not self.npcModule then
        self.npcModule = SafeRequire(ReplicatedStorage:FindFirstChild("NPCs"))
    end

    local npcs = self.npcModule
    if not npcs or type(npcs.ResolveEventPhase) ~= "function" or type(npcs.Get) ~= "function" then
        self:WarnOnce("npcmodule", "Quests", "The NPCs module is missing or changed.")
        return
    end

    for name in self.Settings.QuestNPCs do
        if self:ShouldStop() or not self.Settings.AutoQuests then
            return
        end

        if os.clock() - (self.questLastAction[name] or 0) >= FARM_CONFIG.QuestActionCooldown then
            local okPhase, eventName, phase = self:CallAsGame(npcs.ResolveEventPhase, name)
            local okDef, definition = self:CallAsGame(npcs.Get, name)
            local event = okPhase and okDef and type(definition) == "table" and definition.Events and definition.Events[eventName]

            if type(event) == "table" then
                local remoteName, argument = nil, nil

                -- Same branches as the NPC controller's updateMenu
                if event.Type == "Single Quest" and event.Quest then
                    if phase == "Start" then
                        remoteName, argument = GAME.Remotes.GiveQuest, event.Quest
                    elseif phase == "Finish" then
                        remoteName, argument = GAME.Remotes.CompleteQuest, event.Quest
                    end
                elseif event.Type == "Repeat Quest" and event.QuestPool then
                    if phase == "Start" then
                        remoteName, argument = GAME.Remotes.GiveQuestFromPool, event.QuestPool
                    elseif phase == "Finish" then
                        remoteName, argument = GAME.Remotes.CompleteQuestFromPool, event.QuestPool
                    end
                end

                if remoteName then
                    local remote = GetEvent(remoteName)
                    if remote then
                        self.questLastAction[name] = os.clock()
                        pcall(function()
                            remote:FireServer(argument)
                        end)
                    end
                end
            end
        end
    end
end

function MainLogic:RunQuestLoop()
    while true do
        task.wait(FARM_CONFIG.QuestInterval)

        if self.Settings.AutoQuests and not self:ShouldStop() then
            self:QuestTick()
        end
    end
end

------------------------------------------------------------------
-- Quest objectives: work out what the active quests still need and do it
------------------------------------------------------------------
function MainLogic:GetQuestsModule(): any
    if not self.questsModule then
        self.questsModule = SafeRequire(ReplicatedStorage:FindFirstChild("Quests"))
    end

    return self.questsModule
end

-- Incomplete tasks of every active quest, through the game's own Quests module. Its
-- methods take an implicit self (Quests:Get, Quests:Progress) except ResolveTasks.
function MainLogic:GetQuestPlan(): { { [string]: any } }
    if self.questPlan and os.clock() - self.questPlanAt < FARM_CONFIG.QuestPlanInterval then
        return self.questPlan
    end

    local plan = {}
    local Quests = self:GetQuestsModule()
    local stats = self:GetStats()
    local active = stats and stats.Quests and stats.Quests.Active

    if type(Quests) == "table" and type(active) == "table" then
        for _, entry in active do
            local name = type(entry) == "table" and entry.Name or nil

            if type(name) == "string" then
                local okDefinition, definition = self:CallAsGame(function()
                    return Quests:Get(name)
                end)

                local okTasks, tasks = false, nil
                if okDefinition and type(definition) == "table" then
                    okTasks, tasks = self:CallAsGame(Quests.ResolveTasks, definition, stats)
                end

                local okProgress, progress = self:CallAsGame(function()
                    return Quests:Progress(name, stats)
                end)

                if okTasks and type(tasks) == "table" and okProgress and type(progress) == "table" then
                    for index, taskData in tasks do
                        local step = progress[index]
                        if type(taskData) == "table" and type(step) == "table" and (step[1] or 0) < 1 then
                            table.insert(plan, {
                                Quest = name,
                                Task = taskData,
                                Fraction = step[1] or 0,
                                Done = step[2],
                                Goal = step[3],
                            })
                        end
                    end
                end
            end
        end
    end

    self.questPlan = plan
    self.questPlanAt = os.clock()
    return plan
end

-- First task we can act on, in quest order. Task parameters (Zone, Color, MonsterType,
-- Toy) are the fields the game's own quest definitions use.
function MainLogic:GetQuestObjective(): { [string]: any }?
    local settings = self.Settings

    for _, step in self:GetQuestPlan() do
        local taskData = step.Task
        local kind = taskData.Type
        local label = ("%s %d%%"):format(tostring(kind), math.floor(step.Fraction * 100))

        if kind == "Collect Pollen" and settings.QuestFarmPollen then
            local field = nil

            if type(taskData.Zone) == "string" then
                -- A specific field: only if we can actually get there
                if self:IsFieldAccessible(taskData.Zone) then
                    field = taskData.Zone
                end
            elseif type(taskData.Color) == "string" then
                field = self:BestFieldForColor(taskData.Color)
            else
                field = settings.Field or self:GetAccessibleFields()[1]
            end

            if field then
                return { Kind = "Field", Field = field, Label = label, Quest = step.Quest }
            end
        elseif (kind == "Collect Tokens" or kind == "Convert Pollen" or kind == "Make Honey") and settings.QuestFarmPollen then
            local field = settings.Field or self:GetAccessibleFields()[1]
            if field then
                return { Kind = "Field", Field = field, Label = label, Quest = step.Quest }
            end
        elseif kind == "Defeat Monsters" and settings.QuestFarmMobs then
            local wanted = {}
            if type(taskData.MonsterType) == "string" then
                wanted[taskData.MonsterType] = true
            end
            if type(taskData.MonsterTypes) == "table" then
                for _, monsterType in taskData.MonsterTypes do
                    wanted[tostring(monsterType)] = true
                end
            end

            local spawner = self:NextReadySpawner(wanted)
            if spawner then
                return { Kind = "Mob", Spawner = spawner, Label = label, Quest = step.Quest }
            end
        elseif kind == "Use Toy" and settings.QuestUseToys and type(taskData.Toy) == "string" then
            local toys = workspace:FindFirstChild("Toys")
            local toy = toys and toys:FindFirstChild(taskData.Toy)
            local stats = self:GetStats()

            if toy and stats and toy:FindFirstChild("Platform") and self:IsToyReady(toy, stats) then
                return { Kind = "Toy", Toy = toy, Label = label, Quest = step.Quest }
            end
        elseif kind == "Defeat Puffshrooms" and settings.QuestFarmPuffshrooms then
            local happenings = workspace:FindFirstChild("Happenings")
            local target, field, zone = self:FindEventTarget(happenings and happenings:FindFirstChild("Puffshrooms"), {}, nil)

            if target then
                return { Kind = "Event", Target = target, Field = field, Zone = zone, Label = label, Quest = step.Quest }
            end
        end
    end

    return nil
end

function MainLogic:GetQuestSummary(): string
    local plan = self:GetQuestPlan()
    if #plan == 0 then
        return "No unfinished quest tasks."
    end

    local lines = {}
    for index, step in plan do
        if index > 6 then
            table.insert(lines, ("...and %d more"):format(#plan - 6))
            break
        end

        local description = step.Task.Description
        if type(description) ~= "string" then
            description = tostring(step.Task.Type)
        end

        table.insert(lines, ("%s: %s (%d%%)"):format(step.Quest, description, math.floor(step.Fraction * 100)))
    end

    return table.concat(lines, "\n")
end

------------------------------------------------------------------
-- Planters
------------------------------------------------------------------
-- Catalogue built from game data, as EggTypes builds it: for each name in
-- PlanterTypes.INVENTORY_ORDER the inventory item is `name .. "Planter"`, and that
-- EggTypes entry's PlayerActive is the active fired through PlayerActivesCommand.
-- Verified live: "Red Clay" -> item "Red ClayPlanter" -> active "Red Clay Planter".
function MainLogic:GetPlanterCatalog(): { { [string]: any } }
    if self.planterCatalog then
        return self.planterCatalog
    end

    local catalog = {}
    local planterTypes = self:RequireGame("PlanterTypes")
    local eggTypes = self:RequireGame("EggTypes")

    if type(planterTypes) == "table" and type(planterTypes.INVENTORY_ORDER) == "table" and type(eggTypes) == "table" then
        for _, typeName in planterTypes.INVENTORY_ORDER do
            local itemType = typeName .. "Planter"
            local okDef, definition = pcall(planterTypes.Get, typeName)
            local okEgg, egg = pcall(eggTypes.Get, itemType)
            local active = okEgg and type(egg) == "table" and egg.PlayerActive

            if okDef and type(definition) == "table" and type(active) == "table" and type(active.Name) == "string" then
                table.insert(catalog, {
                    Name = active.Name,
                    TypeName = typeName,
                    ItemType = itemType,
                    Definition = definition,
                    MaxGrowth = tonumber(definition.MaxGrowth) or 0,
                    Capacity = tonumber(definition.PollenCapacity) or 0,
                    Reusable = definition.Reusable == true,
                })
            end
        end
    end

    -- Biggest pollen capacity first: the game's own tiering of planters
    table.sort(catalog, function(a, b)
        return a.Capacity > b.Capacity
    end)

    if #catalog > 0 then
        self.planterCatalog = catalog
    end

    return catalog
end

function MainLogic:GetPlanterNames(): { string }
    local names = {}
    for _, info in self:GetPlanterCatalog() do
        table.insert(names, info.Name)
    end
    return names
end

-- LocalPlanters keeps every loaded planter in a table that PromptCollect closes over
function MainLogic:GetPlanterTable(): { [any]: any }?
    if not Executor.GetUpvalues then
        return nil
    end

    if not self.localPlanters then
        self.localPlanters = self:RequireGame("LocalPlanters")
    end

    local module = self.localPlanters
    if type(module) ~= "table" or type(module.PromptCollect) ~= "function" then
        return nil
    end

    local ok, upvalues = pcall(Executor.GetUpvalues, module.PromptCollect)
    local planters = ok and type(upvalues) == "table" and upvalues[1]

    if type(planters) == "table" then
        return planters
    end

    return nil
end

-- Our planters that are still in the world
function MainLogic:GetMyPlanters(): { { [string]: any } }
    local list = {}
    local planters = self:GetPlanterTable()
    if not planters then
        return list
    end

    for id, planter in planters do
        if type(planter) == "table" and planter.IsMine == true and planter.Active and typeof(planter.Pos) == "Vector3" then
            table.insert(list, {
                Id = id,
                Planter = planter,
                Type = planter.Type,
                Growth = tonumber(planter.GrowthPercent) or 0,
                Pos = planter.Pos,
                Field = self:FindFieldAt(planter.Pos),
            })
        end
    end

    return list
end

-- True once the planter is gone from the world (PlanterModelUnload) or flagged collected
local function PlanterIsGone(planter: { [string]: any }): boolean
    return not planter.Active
end

function MainLogic:CollectPlanter(id: any, planter: { [string]: any }): boolean
    self.planterRetryAt[id] = os.clock() + FARM_CONFIG.PlanterRetryCooldown

    local remote = GetEvent(GAME.Remotes.PlanterCollect)
    if not remote then
        self:WarnOnce("noplantercollect", "Planters", GAME.Remotes.PlanterCollect .. " remote is missing.")
        return false
    end

    -- LocalPlanters only offers the harvest within 12 studs, so stand next to it
    if not self:GoTo(planter.Pos) then
        return false
    end

    local root = self:GetRoot()
    if not root or (root.Position - planter.Pos).Magnitude > FARM_CONFIG.PlanterCollectRadius + 4 then
        self:WalkTo(planter.Pos, 4)
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    pcall(function()
        (remote :: RemoteEvent):FireServer(id)
    end)

    local deadline = os.clock() + FARM_CONFIG.PlanterCollectTimeout
    while os.clock() < deadline and not PlanterIsGone(planter) do
        task.wait(0.2)
    end

    local collected = PlanterIsGone(planter)
    if collected then
        -- Same bookkeeping LocalPlanters.PromptCollect does
        planter.Collected = true
        self:Log(("Harvested %s planter"):format(tostring(planter.Type)))

        if self.Settings.CollectTokens then
            local sweepDeadline = os.clock() + 4
            repeat
                local picked = self:CollectNearestToken(nil, 25)
                task.wait()
            until not picked or os.clock() >= sweepDeadline
        end
    else
        self:Log(("Harvest of %s planter not confirmed; retrying in %ds"):format(
            tostring(planter.Type),
            FARM_CONFIG.PlanterRetryCooldown
        ))
    end

    return collected
end

-- Fields worth growing a planter in, scored by the planter's own growth and pollen
-- multipliers against the field's colour mix, biased toward the hive's colour
function MainLogic:ScorePlanterField(info: { [string]: any }, fieldName: string, hiveColor: string?): number
    local zone = self:GetFieldPart(fieldName)
    if not zone then
        return -1
    end

    local definition = info.Definition
    local growth = definition.GrowthMultipliers or {}
    local pollen = definition.PollenMultipliers or {}
    local growthColors = growth.Colors or {}
    local pollenColors = pollen.Colors or {}

    local growthScore, pollenScore, total = 0, 0, 0
    local shares = {}

    for _, color in MainLogic.PollenColors do
        local value = zone:FindFirstChild(color)
        local share = (value and value:IsA("NumberValue")) and value.Value or 0
        shares[color] = share
        total += share
        growthScore += share * (tonumber(growthColors[color]) or 1)
        pollenScore += share * (tonumber(pollenColors[color]) or 1)
    end

    if total <= 0 then
        growthScore, pollenScore, total = 1, 1, 1
    end

    local zoneGrowth = type(growth.Zones) == "table" and tonumber(growth.Zones[fieldName]) or 1
    local zonePollen = type(pollen.Zones) == "table" and tonumber(pollen.Zones[fieldName]) or 1

    local score = (growthScore / total) * zoneGrowth * (pollenScore / total) * zonePollen

    if hiveColor and shares[hiveColor] then
        score *= 1 + shares[hiveColor] / total
    end

    return score
end

function MainLogic:GetPlanterLimit(): number
    local limit = math.clamp(math.floor(self.Settings.MaxPlanters or 0), 0, FARM_CONFIG.MaxPlantersCap)
    if self.planterCapDetected then
        limit = math.min(limit, self.planterCapDetected)
    end
    return limit
end

-- The next planter to put down and where, or nil when nothing should be placed
function MainLogic:NextPlanterPlacement(): ({ [string]: any }?, string?)
    local stats = self:GetStats()
    if not stats or type(stats.Eggs) ~= "table" then
        return nil, nil
    end

    local mine = self:GetMyPlanters()
    if #mine >= self:GetPlanterLimit() then
        return nil, nil
    end

    -- One planter per field, so harvests and placements never target the same spot
    local occupied = {}
    for _, entry in mine do
        if entry.Field then
            occupied[entry.Field] = true
        end
    end

    local allowedTypes = self.Settings.PlanterTypes
    local allowedFields = self.Settings.PlanterFields
    local hiveColor = self.progress and self.progress.HiveColor or nil

    for _, info in self:GetPlanterCatalog() do
        local owned = tonumber(stats.Eggs[info.ItemType]) or 0

        if owned > 0
            and (IsEmptySet(allowedTypes) or allowedTypes[info.Name])
            and os.clock() >= (self.planterPlaceRetryAt[info.Name] or 0)
        then
            local bestField, bestScore = nil, -1

            for _, fieldName in self:GetAccessibleFields() do
                if not occupied[fieldName] and (IsEmptySet(allowedFields) or allowedFields[fieldName]) then
                    local score = self:ScorePlanterField(info, fieldName, hiveColor)
                    if score > bestScore then
                        bestField, bestScore = fieldName, score
                    end
                end
            end

            if bestField then
                return info, bestField
            end
        end
    end

    return nil, nil
end

function MainLogic:PlacePlanter(info: { [string]: any }, fieldName: string): boolean
    self.planterPlaceRetryAt[info.Name] = os.clock() + FARM_CONFIG.PlanterPlaceCooldown

    local remote = GetEvent(GAME.Remotes.PlayerActives)
    if not remote then
        self:WarnOnce("noplayeractives", "Planters", GAME.Remotes.PlayerActives .. " remote is missing.")
        return false
    end

    local surface, zone = self:GetFieldSurface(fieldName)
    if not surface or not zone then
        return false
    end

    -- Travel in, then walk a little so we stand on flowers rather than hover
    local root = self:GetRoot()
    if root and not self:IsInsideZone(zone, root.Position, 0) then
        if not self:TweenTo(surface + Vector3.new(0, FARM_CONFIG.TweenHeight, 0)) then
            return false
        end
    end
    self:WalkTo(surface, 3)

    root = self:GetRoot()
    if not root or not self:IsInsideZone(zone, root.Position, 0) then
        self:Log(("Planter: couldn't stand inside %s"):format(fieldName))
        return false
    end

    local before = {}
    local countBefore = 0
    for _, entry in self:GetMyPlanters() do
        before[entry.Id] = true
        countBefore += 1
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    pcall(function()
        (remote :: RemoteEvent):FireServer({ Name = info.Name })
    end)

    local deadline = os.clock() + FARM_CONFIG.PlanterPlaceTimeout
    while os.clock() < deadline do
        for _, entry in self:GetMyPlanters() do
            if not before[entry.Id] then
                self:Log(("Placed %s in %s"):format(info.Name, fieldName))
                self:RefreshStatCache()
                return true
            end
        end

        task.wait(0.25)
    end

    -- Refused while we already had planters out: treat the current count as the server's cap
    if countBefore > 0 then
        self.planterCapDetected = countBefore
        self:Log(("Planter placement refused with %d out; limiting to %d"):format(countBefore, countBefore))
    else
        self:Log(("Placing %s in %s was not confirmed"):format(info.Name, fieldName))
    end

    return false
end

function MainLogic:GetPlanterSummary(): string
    local lines = {}
    local mine = self:GetMyPlanters()

    if not Executor.GetUpvalues then
        return "This executor has no getupvalues, so planters can't be read."
    end

    for _, entry in mine do
        table.insert(lines, ("%s in %s: %.1f%%"):format(
            tostring(entry.Type),
            entry.Field or "?",
            entry.Growth * 100
        ))
    end

    if #lines == 0 then
        table.insert(lines, "No planters out.")
    end

    local stats = self:GetStats()
    if stats and type(stats.Eggs) == "table" then
        local owned = {}
        for _, info in self:GetPlanterCatalog() do
            local count = tonumber(stats.Eggs[info.ItemType]) or 0
            if count > 0 then
                table.insert(owned, ("%s x%d"):format(info.Name, count))
            end
        end
        table.insert(lines, "Owned: " .. (#owned > 0 and table.concat(owned, ", ") or "none"))
    end

    table.insert(lines, ("Limit: %d%s"):format(self:GetPlanterLimit(), self.planterCapDetected and " (server refused more)" or ""))

    return table.concat(lines, "\n")
end

------------------------------------------------------------------
-- Progression: tracking
------------------------------------------------------------------
-- Every cost, ownership and requirement check goes through the game's own ItemPackages,
-- StatReqs, Accessories, Collectors and BeeTypes modules, so nothing here hardcodes a
-- price. Verified live on place 1537690962: Basic Egg 2,500 (rising per egg bought),
-- Hive Slot 3,000,000 (ItemPackages.HiveSlot.hiveSlotCost), hive grid 5 x 10.

-- How strongly each kind of goal is preferred: a goal's honey cost is divided by its
-- weight before goals are compared. Uncalibrated starting points.
local GOAL_WEIGHTS = {
    Bee = 2.0, -- an extra bee raises every source of pollen at once
    Container = 1.5, -- backpack capacity: fewer trips to the hive
    Collector = 1.2,
    HiveSlot = 1.0,
    Gear = 1.0, -- other accessory slots
}

-- Hatchable eggs tried best first; anything else with TrueEgg set is tried after these
local EGG_PREFERENCE = { "Mythic", "Diamond", "Gold", "Silver", "Basic" }

-- workspace.Shops: every item with its pack, built once (the shops are static)
function MainLogic:GetShopCatalog(): { { [string]: any } }
    if self.shopCatalog then
        return self.shopCatalog
    end

    local catalog = {}
    local shops = workspace:FindFirstChild("Shops")
    if not shops then
        return catalog
    end

    local placeType = "Main"
    local placeInfo = ReplicatedFirst:FindFirstChild("PlaceInfo")
    if placeInfo then
        local ok, info = self:CallAsGame(require, placeInfo)
        if ok and type(info) == "table" and type(info.PlaceType) == "string" then
            placeType = info.PlaceType
        end
    end

    for _, shop in shops:GetChildren() do
        -- Same filter Activatables.Shops.Search uses
        local shopPlace = shop:FindFirstChild("PlaceType")
        local items = shop:FindFirstChild("Items")

        if items and (not shopPlace or shopPlace.Value == placeType) then
            for _, item in items:GetChildren() do
                local category = item:FindFirstChild("ItemCategory")
                local itemType = item:FindFirstChild("ItemType")
                local amount = item:FindFirstChild("ItemAmount")

                if category and itemType and category.Value ~= "" and itemType.Value ~= "" then
                    table.insert(catalog, {
                        Shop = shop,
                        Item = item,
                        Pack = {
                            Category = category.Value,
                            Type = itemType.Value,
                            Amount = amount and amount.Value or nil,
                        },
                    })
                end
            end
        end
    end

    if #catalog > 0 then
        self.shopCatalog = catalog
    end

    return catalog
end

function MainLogic:FindShopEntry(category: string, itemType: string, amount: number?): { [string]: any }?
    for _, entry in self:GetShopCatalog() do
        local pack = entry.Pack
        if pack.Category == category and pack.Type == itemType and (amount == nil or pack.Amount == amount) then
            return entry
        end
    end

    return nil
end

-- Where to stand so the game counts us as inside the shop (Activatables.Shops.Search:
-- inside the Floor part's box up to 14 studs above it, or inside the Terrain part)
function MainLogic:GetShopStandPosition(entry: { [string]: any }): Vector3?
    local shop = entry.Shop
    local floor = shop:FindFirstChild("Floor")
    local floorPart = floor and (if floor:IsA("ObjectValue") then floor.Value else floor)

    if floorPart and floorPart:IsA("BasePart") then
        return GetTopSurface(floorPart) + Vector3.new(0, 3, 0)
    end

    local terrain = shop:FindFirstChild("Terrain")
    local terrainPart = terrain and (if terrain:IsA("ObjectValue") then terrain.Value else terrain)
    if terrainPart and terrainPart:IsA("BasePart") then
        return terrainPart.Position
    end

    local item = entry.Item
    if item and item:IsA("BasePart") then
        return item.Position
    end

    return nil
end

-- Everything that needs the game's modules, in one pass at the game's identity. Pure reads,
-- no yields: CallAsGame gives up after 3 seconds.
local function EvaluateWithGameModules(stats: { [string]: any }, catalog: { { [string]: any } }): { [string]: any }
    local RS: any = game:GetService("ReplicatedStorage")
    local requireModule: any = require
    local ItemPackages = requireModule(RS.ItemPackages)
    local StatReqs = requireModule(RS.StatReqs)
    local Accessories = requireModule(RS.Accessories)
    local Collectors = requireModule(RS.Collectors)
    local BeeTypes = requireModule(RS.BeeTypes)
    local BeeStats = requireModule(RS.BeeStats)
    local EggTypes = requireModule(RS.EggTypes)
    local HoneycombTools = requireModule(RS.HoneycombTools)

    local result = { Items = {}, Bees = {}, EmptyCells = {}, LockedCells = 0, Gear = {}, Eggs = {} }

    -- Hive grid
    local hive = HoneycombTools.GetLocalPlayerHoneycomb()
    local cells = hive and hive:FindFirstChild("Cells")
    local grid = stats.Honeycomb or {}
    local sizeX, sizeY = HoneycombTools.GetSizeX(), HoneycombTools.GetSizeY()
    result.HiveFound = cells ~= nil

    for x = 1, sizeX do
        for y = 1, sizeY do
            local cell = cells and cells:FindFirstChild(("C%d,%d"):format(x, y))
            local lockedValue = cell and cell:FindFirstChild("CellLocked")
            local column = grid["x" .. x]
            local file = column and column["y" .. y]

            if type(file) == "table" and file.Type then
                local okDef, definition = pcall(function()
                    return BeeTypes:Get(file.Type)
                end)
                definition = okDef and type(definition) == "table" and definition or {}

                local okGifted, gifted = pcall(BeeStats.HasTrait, file, "Gifted")

                table.insert(result.Bees, {
                    X = x,
                    Y = y,
                    Type = file.Type,
                    Level = tonumber(file.Lvl) or 1,
                    Gifted = okGifted and gifted == true,
                    Rarity = definition.Rarity,
                    Color = definition.ColorType,
                    RedBonus = tonumber(definition.RedGatherBonus) or 1,
                    BlueBonus = tonumber(definition.BlueGatherBonus) or 1,
                    WhiteBonus = tonumber(definition.WhiteGatherBonus) or 1,
                })
            elseif lockedValue and lockedValue.Value then
                result.LockedCells += 1
            elseif cell and lockedValue then
                table.insert(result.EmptyCells, { X = x, Y = y })
            end
        end
    end

    -- Hatchable and feedable items the player owns
    for itemType, count in stats.Eggs or {} do
        if type(count) == "number" and count > 0 then
            local definition = EggTypes.Get(itemType)
            if type(definition) == "table" then
                result.Eggs[itemType] = {
                    Count = count,
                    TrueEgg = definition.TrueEgg == true,
                    Treat = tonumber(definition.TreatValue),
                    Name = definition.DisplayName or itemType,
                }
            end
        end
    end

    -- Gear: what each owned or equipped item is worth on the game's own price ladder
    local function GearDef(category: string, itemType: string): { [string]: any }?
        local ok, definition
        if category == "Collector" then
            ok, definition = pcall(Collectors.Get, itemType)
        else
            ok, definition = pcall(Accessories.Get, itemType)
        end
        return ok and type(definition) == "table" and definition or nil
    end

    local function SlotOf(category: string, itemType: string): string?
        if category == "Collector" then
            return "Collector"
        end
        local definition = GearDef(category, itemType)
        return definition and definition.Slot or nil
    end

    local equipped = {}
    if type(stats.EquippedCollector) == "string" then
        local definition = GearDef("Collector", stats.EquippedCollector)
        equipped.Collector = { Type = stats.EquippedCollector, Value = definition and tonumber(definition.Cost) or 0 }
    end
    for slot, itemType in stats.EquippedAccessories or {} do
        if type(itemType) == "string" then
            local definition = GearDef("Accessory", itemType)
            equipped[slot] = { Type = itemType, Value = definition and tonumber(definition.Cost) or 0 }
        end
    end
    result.Equipped = equipped

    local owned = {}
    for _, itemType in stats.Collectors or {} do
        local definition = GearDef("Collector", itemType)
        table.insert(owned, { Category = "Collector", Type = itemType, Slot = "Collector", Value = definition and tonumber(definition.Cost) or 0 })
    end
    for _, itemType in stats.Accessories or {} do
        local definition = GearDef("Accessory", itemType)
        if definition and definition.Slot then
            table.insert(owned, { Category = "Accessory", Type = itemType, Slot = definition.Slot, Value = tonumber(definition.Cost) or 0 })
        end
    end
    result.OwnedGear = owned

    -- Shop items
    for index, entry in catalog do
        local pack = entry.Pack
        local record = { Index = index, Category = pack.Category, Type = pack.Type, Amount = pack.Amount }

        local okCost, cost = pcall(ItemPackages.GetCost, pack, stats)
        if okCost and type(cost) == "table" then
            local components = if cost[1] then cost else { cost }
            local honey = 0
            local missing = {}
            local affordable = true

            for _, component in components do
                if component.Category == "Honey" then
                    honey += tonumber(component.Amount) or math.huge
                end

                local okHas, has = pcall(ItemPackages.PlayerHas, component, stats)
                if not (okHas and has) then
                    affordable = false
                    if component.Category ~= "Honey" then
                        local okTitle, title = pcall(ItemPackages.Title, component, false)
                        table.insert(missing, okTitle and type(title) == "string" and title or tostring(component.Type))
                    end
                end
            end

            record.Honey = honey
            record.Missing = missing
            record.Affordable = affordable
        end

        local okCan, canPurchase = pcall(ItemPackages.CanPurchase, pack, stats)
        record.CanPurchase = okCan and canPurchase ~= false

        local okGive, canGive = pcall(ItemPackages.CanGive, pack, stats)
        record.CanGive = okGive and canGive ~= false

        local okReqs, requirements = pcall(ItemPackages.PurchaseRequirements, pack)
        if okReqs and requirements then
            local okCheck, passed = pcall(StatReqs.Check, stats, requirements)
            record.RequirementsMet = okCheck and passed == true
            local okDesc, description = pcall(StatReqs.Desc, requirements)
            record.RequirementsText = okDesc and description or nil
        else
            record.RequirementsMet = true
        end

        local okOwned, ownedAlready = pcall(ItemPackages.PlayerHas, pack, stats)
        record.Owned = okOwned and ownedAlready == true

        if pack.Category == "Collector" or pack.Category == "Accessory" then
            record.Slot = SlotOf(pack.Category, pack.Type)
            local definition = GearDef(pack.Category, pack.Type)
            record.Value = definition and tonumber(definition.Cost) or record.Honey
        end

        result.Items[index] = record
    end

    -- Next bee gate (the gates' own Requirements modules)
    local gates = workspace:FindFirstChild("Gates")
    local nextGate = nil
    if gates then
        for _, gate in gates:GetChildren() do
            local bees = tonumber(gate.Name:match("^(%d+) Bee Gate$"))
            local list = bees and gate:FindFirstChild("Requirements")
            if list and list:IsA("ModuleScript") then
                local okList, requirements = pcall(require, list)
                if okList then
                    local okCheck, passed = pcall(StatReqs.Check, stats, requirements)
                    if okCheck and not passed and (nextGate == nil or bees < nextGate.Bees) then
                        local okDesc, description = pcall(StatReqs.Desc, requirements)
                        nextGate = { Bees = bees, Text = okDesc and description or nil }
                    end
                end
            end
        end
    end
    result.NextGate = nextGate

    return result
end

-- Snapshot of where the account stands, refreshed every ProgressionInterval
function MainLogic:UpdateProgress(force: boolean?): { [string]: any }?
    if not force and self.progress and os.clock() - self.progressAt < FARM_CONFIG.ProgressionInterval then
        return self.progress
    end

    local stats = self:GetStats()
    if not stats then
        return self.progress
    end

    local catalog = self:GetShopCatalog()
    local ok, evaluation = self:CallAsGame(EvaluateWithGameModules, stats, catalog)
    if not ok or type(evaluation) ~= "table" then
        self:WarnOnce("progresseval", "Progression", "Couldn't read progression data: " .. tostring(evaluation))
        return self.progress
    end

    local pollen, capacity = self:GetPollen()

    -- The hive's colour: whichever pollen colour its bees gather best
    local totals = { Red = 0, Blue = 0, White = 0 }
    local colorCounts = { Red = 0, Blue = 0, None = 0 }
    local gifted, levelSum = 0, 0
    for _, bee in evaluation.Bees do
        totals.Red += bee.RedBonus
        totals.Blue += bee.BlueBonus
        totals.White += bee.WhiteBonus
        local color = bee.Color == "Red" and "Red" or bee.Color == "Blue" and "Blue" or "None"
        colorCounts[color] += 1
        if bee.Gifted then
            gifted += 1
        end
        levelSum += bee.Level
    end

    local hiveColor, best, tie = nil, -1, false
    for color, total in totals do
        if total > best then
            hiveColor, best, tie = color, total, false
        elseif total == best then
            tie = true
        end
    end
    if tie then
        hiveColor = nil
    end

    local progress = {
        At = os.clock(),
        Honey = tonumber(stats.Honey) or 0,
        Pollen = pollen,
        Capacity = capacity,
        UnlockedCells = tonumber(stats.UnlockedCells) or 0,
        Bees = evaluation.Bees,
        BeeCount = #evaluation.Bees,
        EmptyCells = evaluation.EmptyCells,
        LockedCells = evaluation.LockedCells,
        HiveFound = evaluation.HiveFound,
        ColorCounts = colorCounts,
        Gifted = gifted,
        AverageLevel = #evaluation.Bees > 0 and levelSum / #evaluation.Bees or 0,
        HiveColor = hiveColor,
        Eggs = evaluation.Eggs,
        Items = evaluation.Items,
        Equipped = evaluation.Equipped,
        OwnedGear = evaluation.OwnedGear,
        NextGate = evaluation.NextGate,
        Catalog = catalog,
    }

    if self.Settings.AutoQuests or self.Settings.QuestObjectives then
        progress.QuestTasks = #self:GetQuestPlan()
    end

    self.progress = progress
    self.progressAt = os.clock()
    return progress
end

------------------------------------------------------------------
-- Progression: goals
------------------------------------------------------------------
-- A goal: { Id, Kind, Title, Free, Honey, Effective, Blocked?, ... }. Kinds:
--   Hatch, FeedTreat, Equip            free actions with owned items
--   BuyEgg, HiveSlot, Gear             honey purchases
local function GoalWeight(kind: string, slot: string?): number
    if kind == "BuyEgg" then
        return GOAL_WEIGHTS.Bee
    elseif kind == "HiveSlot" then
        return GOAL_WEIGHTS.HiveSlot
    elseif slot == "Container" then
        return GOAL_WEIGHTS.Container
    elseif slot == "Collector" then
        return GOAL_WEIGHTS.Collector
    end
    return GOAL_WEIGHTS.Gear
end

function MainLogic:BuildGoals(progress: { [string]: any }): { { [string]: any } }
    local settings = self.Settings
    local goals = {}

    local function PaidGoal(kind: string, index: number, title: string, slot: string?)
        local record = progress.Items[index]
        local entry = progress.Catalog[index]
        if not record or not entry or not record.Honey or record.Honey == math.huge then
            return nil
        end

        local goal = {
            Id = ("%s:%s:%s"):format(kind, record.Category, record.Type),
            Kind = kind,
            Title = title,
            Free = false,
            Honey = record.Honey,
            Effective = record.Honey / GoalWeight(kind, slot),
            Entry = entry,
            Record = record,
            Slot = slot,
        }

        if #record.Missing > 0 then
            goal.Blocked = "needs " .. table.concat(record.Missing, ", ")
        elseif not record.RequirementsMet then
            goal.Blocked = record.RequirementsText or "requirements not met"
        elseif not record.CanPurchase or not record.CanGive then
            goal.Blocked = "the game won't sell it now"
        end

        return goal
    end

    -- Bees: hatch owned eggs first, buy Basic Eggs only when none are owned
    if settings.ProgressBees and #progress.EmptyCells > 0 then
        local eggType = nil
        for _, preferred in EGG_PREFERENCE do
            local egg = progress.Eggs[preferred]
            if egg and egg.TrueEgg then
                eggType = preferred
                break
            end
        end
        if not eggType then
            for itemType, egg in progress.Eggs do
                if egg.TrueEgg then
                    eggType = itemType
                    break
                end
            end
        end

        if eggType then
            local cell = progress.EmptyCells[1]
            table.insert(goals, {
                Id = "Hatch:" .. eggType,
                Kind = "Hatch",
                Title = ("Hatch a %s"):format(progress.Eggs[eggType].Name),
                Free = true,
                Honey = 0,
                Effective = 0,
                EggType = eggType,
                Cell = cell,
            })
        else
            for index, entry in progress.Catalog do
                if entry.Pack.Category == "Eggs" and entry.Pack.Type == "Basic" and (entry.Pack.Amount or 1) == 1 then
                    local goal = PaidGoal("BuyEgg", index, "Buy a Basic Egg")
                    if goal then
                        table.insert(goals, goal)
                    end
                    break
                end
            end
        end
    end

    if settings.ProgressBees and settings.FeedTreats then
        local treats = progress.Eggs.Treat
        if treats and treats.Count > settings.TreatReserve and #progress.Bees > 0 then
            local lowest = progress.Bees[1]
            for _, bee in progress.Bees do
                if bee.Level < lowest.Level then
                    lowest = bee
                end
            end

            table.insert(goals, {
                Id = "FeedTreat",
                Kind = "FeedTreat",
                Title = ("Feed a Treat to %s Bee (Lvl %d)"):format(tostring(lowest.Type), lowest.Level),
                Free = true,
                Honey = 0,
                Effective = 0,
                Cell = { X = lowest.X, Y = lowest.Y },
                EggType = "Treat",
            })
        end
    end

    -- Hive slots once every unlocked cell holds a bee
    if settings.ProgressHiveSlots and progress.HiveFound and #progress.EmptyCells == 0 then
        for index, entry in progress.Catalog do
            if entry.Pack.Category == "HiveSlot" and (entry.Pack.Amount or 1) == 1 then
                local goal = PaidGoal("HiveSlot", index, "Buy a Hive Slot")
                if goal then
                    goal.SlotsBefore = progress.UnlockedCells
                    table.insert(goals, goal)
                end
                break
            end
        end
    end

    -- Gear: the next rung up in each slot, on the game's own price ladder
    local slotsAllowed = settings.GearSlots
    local function SlotAllowed(slot: string?): boolean
        return slot ~= nil and (IsEmptySet(slotsAllowed) or slotsAllowed[slot] == true)
    end

    if settings.AutoEquipGear then
        local bestOwned = {}
        for _, item in progress.OwnedGear do
            local current = bestOwned[item.Slot]
            if current == nil or item.Value > current.Value then
                bestOwned[item.Slot] = item
            end
        end

        for slot, item in bestOwned do
            local equipped = progress.Equipped[slot]
            if SlotAllowed(slot) and (equipped == nil or (item.Value > equipped.Value and item.Type ~= equipped.Type)) then
                table.insert(goals, {
                    Id = ("Equip:%s:%s"):format(item.Category, item.Type),
                    Kind = "Equip",
                    Title = ("Equip %s"):format(item.Type),
                    Free = true,
                    Honey = 0,
                    Effective = 0,
                    Pack = { Category = item.Category, Type = item.Type },
                    Slot = slot,
                })
            end
        end
    end

    if settings.ProgressGear then
        local nextRung = {}
        for index, entry in progress.Catalog do
            local record = progress.Items[index]
            if record and GAME.GearCategories[entry.Pack.Category] and SlotAllowed(record.Slot) and not record.Owned then
                local equipped = progress.Equipped[record.Slot]
                local equippedValue = equipped and equipped.Value or -1

                -- Also skip rungs at or below gear we own but haven't equipped
                local ownedBest = -1
                for _, item in progress.OwnedGear do
                    if item.Slot == record.Slot and item.Value > ownedBest then
                        ownedBest = item.Value
                    end
                end

                local value = record.Value or record.Honey
                if value and value > math.max(equippedValue, ownedBest) then
                    local current = nextRung[record.Slot]
                    if current == nil or value < current.Value then
                        nextRung[record.Slot] = { Index = index, Value = value }
                    end
                end
            end
        end

        for slot, rung in nextRung do
            local record = progress.Items[rung.Index]
            local goal = PaidGoal("Gear", rung.Index, ("Buy %s (%s)"):format(record.Type, slot), slot)
            if goal then
                table.insert(goals, goal)
            end
        end
    end

    -- Free actions first, then cheapest weighted cost
    table.sort(goals, function(a, b)
        if a.Free ~= b.Free then
            return a.Free
        end
        if (a.Blocked ~= nil) ~= (b.Blocked ~= nil) then
            return a.Blocked == nil
        end
        return a.Effective < b.Effective
    end)

    return goals
end

function MainLogic:IsGoalSelectable(goal: { [string]: any }): boolean
    return goal.Blocked == nil and os.clock() >= (self.goalRetryAt[goal.Id] or 0)
end

-- Keeps the current goal unless it's done, invalid, or something is clearly better
function MainLogic:SelectGoal(goals: { { [string]: any } }): { [string]: any }?
    local best = nil
    for _, goal in goals do
        if self:IsGoalSelectable(goal) then
            best = goal
            break
        end
    end

    local current = self.currentGoal
    if current and best and not best.Free and current.Id ~= best.Id then
        for _, goal in goals do
            if goal.Id == current.Id and self:IsGoalSelectable(goal) then
                if best.Effective >= goal.Effective * FARM_CONFIG.GoalSwitchRatio then
                    return goal
                end
                break
            end
        end
    end

    return best
end

function MainLogic:RecordGoalFailure(goal: { [string]: any }, reason: string)
    local failures = (self.goalFailures[goal.Id] or 0) + 1
    self.goalFailures[goal.Id] = failures

    if failures >= FARM_CONFIG.PurchaseMaxFailures then
        self.goalRetryAt[goal.Id] = math.huge
        self:Notify("Progression", ("Giving up on \"%s\" this session: %s"):format(goal.Title, reason))
    else
        self.goalRetryAt[goal.Id] = os.clock() + FARM_CONFIG.PurchaseRetryCooldown
    end

    self:Log(("Goal failed: %s (%s)"):format(goal.Title, reason))
    self.currentGoal = nil
end

function MainLogic:CompleteGoal(goal: { [string]: any }, message: string)
    self.goalFailures[goal.Id] = nil
    self.goalRetryAt[goal.Id] = nil
    self.currentGoal = nil
    self:Log(message)

    -- Bees and gear change field access, capacity and the next goal
    self.gateCache = nil
    self.nextFieldRefresh = 0
    self:RefreshStatCache()
    self:UpdateProgress(true)
end

------------------------------------------------------------------
-- Progression: actions
------------------------------------------------------------------
function MainLogic:InvokeItemPackage(action: string, pack: { [string]: any }): (boolean, any)
    local remote = GetEvent(GAME.Remotes.ItemPackage)
    if not remote or not remote:IsA("RemoteFunction") then
        return false, GAME.Remotes.ItemPackage .. " remote is missing"
    end

    local ok, result = pcall(function()
        return (remote :: RemoteFunction):InvokeServer(action, pack)
    end)

    if not ok then
        return false, tostring(result)
    end

    return result == true, result
end

-- Polls the server until `check(serverStats)` passes
function MainLogic:WaitForServer(check: ({ [string]: any }) -> boolean): boolean
    local deadline = os.clock() + FARM_CONFIG.PurchaseVerifyTimeout
    repeat
        local server = self:GetServerStats()
        if server and check(server) then
            return true
        end
        task.wait(0.5)
    until os.clock() >= deadline

    return false
end

local function ListContains(list: any, value: string): boolean
    if type(list) ~= "table" then
        return false
    end
    for _, item in list do
        if item == value then
            return true
        end
    end
    return false
end

function MainLogic:EquipGear(pack: { [string]: any }, slot: string?): boolean
    local ok, info = self:InvokeItemPackage("Equip", pack)
    if not ok then
        self:Log(("Equip %s refused: %s"):format(pack.Type, tostring(info)))
        return false
    end

    local verified = self:WaitForServer(function(server)
        if pack.Category == "Collector" then
            return server.EquippedCollector == pack.Type
        end
        local equipped = server.EquippedAccessories
        return type(equipped) == "table" and slot ~= nil and equipped[slot] == pack.Type
    end)

    return verified
end

function MainLogic:BuyGoal(goal: { [string]: any }): boolean
    local entry = goal.Entry
    local pack = table.clone(entry.Pack)

    -- Re-check affordability against the server's numbers right before spending
    local server = self:GetServerStats()
    if not server then
        self:RecordGoalFailure(goal, "couldn't read server stats")
        return false
    end

    local serverHoney = tonumber(server.Honey) or 0
    if serverHoney - goal.Honey < (self.Settings.HoneyReserve or 0) then
        -- Not a failure: the client cache ran ahead. Back off briefly instead of hammering.
        self.goalRetryAt[goal.Id] = os.clock() + 30
        self.currentGoal = nil
        return false
    end

    local standAt = self:GetShopStandPosition(entry)
    if not standAt then
        self:RecordGoalFailure(goal, "shop position unknown")
        return false
    end

    self:SetTask(("Progression: travelling to %s"):format(entry.Shop.Name))
    if not self:TweenTo(standAt) then
        if not self:ShouldStop() then
            self:RecordGoalFailure(goal, "couldn't reach " .. entry.Shop.Name)
        end
        return false
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    local before = {
        Honey = serverHoney,
        Eggs = table.clone(type(server.Eggs) == "table" and server.Eggs or {}),
        UnlockedCells = tonumber(server.UnlockedCells) or 0,
    }

    self:SetTask("Progression: " .. goal.Title)
    local ok, info = self:InvokeItemPackage("Purchase", pack)
    if not ok then
        self:RecordGoalFailure(goal, "purchase refused (" .. tostring(info) .. ")")
        return false
    end

    local verified = self:WaitForServer(function(after)
        if pack.Category == "Accessory" then
            return ListContains(after.Accessories, pack.Type)
        elseif pack.Category == "Collector" then
            return ListContains(after.Collectors, pack.Type)
        elseif pack.Category == "Eggs" then
            local eggs = type(after.Eggs) == "table" and after.Eggs or {}
            return (tonumber(eggs[pack.Type]) or 0) >= (tonumber(before.Eggs[pack.Type]) or 0) + (pack.Amount or 1)
        elseif pack.Category == "HiveSlot" then
            return (tonumber(after.UnlockedCells) or 0) > before.UnlockedCells
        end
        return (tonumber(after.Honey) or math.huge) < before.Honey
    end)

    if not verified then
        self:RecordGoalFailure(goal, "server didn't confirm the purchase")
        return false
    end

    self:CompleteGoal(goal, ("Bought %s for %s honey"):format(pack.Type, FormatNumber(goal.Honey)))

    if (pack.Category == "Collector" or pack.Category == "Accessory") and self.Settings.AutoEquipGear then
        if self:EquipGear(pack, goal.Slot) then
            self:Log("Equipped " .. pack.Type)
            self:RefreshStatCache()
        else
            self:Log("Bought " .. pack.Type .. " but equipping wasn't confirmed")
        end
    end

    return true
end

-- Hatching and treat feeding: the same call the hive editor makes when an item is dropped
-- on a cell. The game also tweens to nothing here, so the trip to the hive is for safety.
function MainLogic:UseItemOnCell(goal: { [string]: any }): boolean
    local remote = GetEvent(GAME.Remotes.HatchCell)
    if not remote or not remote:IsA("RemoteFunction") then
        self:RecordGoalFailure(goal, GAME.Remotes.HatchCell .. " remote is missing")
        return false
    end

    local standAt = self:GetHiveStandPosition()
    if standAt then
        self:SetTask("Progression: travelling to hive")
        if not self:TweenTo(standAt) then
            if not self:ShouldStop() then
                self:RecordGoalFailure(goal, "couldn't reach the hive")
            end
            return false
        end
    end

    local cell = goal.Cell
    self:SetTask("Progression: " .. goal.Title)

    local ok, newCount, success, honeycomb, discovered, eggUses = pcall(function()
        return (remote :: RemoteFunction):InvokeServer(cell.X, cell.Y, goal.EggType, 1, false, nil)
    end)

    if not ok or not success then
        self:RecordGoalFailure(goal, ok and "the game refused" or tostring(newCount))
        return false
    end

    -- Mirror the hive editor's cache updates so the client sees the new bee immediately
    local cache = self:RequireGame("ClientStatCache")
    if type(cache) == "table" and type(cache.Set) == "function" then
        self:CallAsGame(function()
            cache:Set({ "Eggs", goal.EggType }, newCount)
            if honeycomb ~= nil then
                cache:Set("Honeycomb", honeycomb)
            end
            if discovered ~= nil then
                cache:Set("DiscoveredBees", discovered)
            end
            if eggUses ~= nil then
                cache:Set({ "Totals", "EggUses" }, eggUses)
            end
        end)
    end

    local gateManager = self:RequireGame("GateManager")
    if type(gateManager) == "table" and type(gateManager.UpdateGateColors) == "function" then
        self:CallAsGame(gateManager.UpdateGateColors)
    end

    if goal.Kind == "Hatch" then
        local verified = self:WaitForServer(function(server)
            local column = type(server.Honeycomb) == "table" and server.Honeycomb["x" .. cell.X]
            local file = type(column) == "table" and column["y" .. cell.Y]
            return type(file) == "table" and file.Type ~= nil
        end)

        if not verified then
            self:RecordGoalFailure(goal, "server shows the cell still empty")
            return false
        end
    end

    self:CompleteGoal(goal, goal.Kind == "Hatch" and ("Hatched a bee at cell %d,%d"):format(cell.X, cell.Y) or goal.Title)
    return true
end

function MainLogic:ExecuteGoal(goal: { [string]: any }): boolean
    if goal.Kind == "Hatch" or goal.Kind == "FeedTreat" then
        return self:UseItemOnCell(goal)
    elseif goal.Kind == "Equip" then
        self:SetTask("Progression: " .. goal.Title)
        if self:EquipGear(goal.Pack, goal.Slot) then
            self:CompleteGoal(goal, "Equipped " .. goal.Pack.Type)
            return true
        end
        self:RecordGoalFailure(goal, "equip not confirmed")
        return false
    end

    return self:BuyGoal(goal)
end

-- Decides the current goal and returns it when it can be acted on right now (a free action,
-- or a purchase that's affordable). Reads only; the queue runs the action.
function MainLogic:ProgressionNextAction(): { [string]: any }?
    local progress = self:UpdateProgress(false)
    if not progress then
        return nil
    end

    local goals = self:BuildGoals(progress)
    self.goals = goals

    local goal = self:SelectGoal(goals)
    if goal and (not self.currentGoal or self.currentGoal.Id ~= goal.Id) then
        self:Log("New goal: " .. goal.Title)
    end
    self.currentGoal = goal

    if not goal then
        return nil
    end

    if goal.Free then
        return goal
    end

    local reserve = self.Settings.HoneyReserve or 0
    local honey = progress.Honey

    if goal.Record.Affordable and honey - goal.Honey >= reserve then
        return goal
    end

    -- Pollen in the bag would close the gap: convert now rather than at a full bag
    if progress.Pollen > 0 and honey + progress.Pollen >= goal.Honey + reserve then
        self.conversionRequested = true
    end

    return nil
end

-- Field AutoFarm should use: the unlocked field richest in the colour the hive gathers best
function MainLogic:GetProgressionField(): string?
    local settings = self.Settings
    if not settings.AutoProgression or not settings.ProgressionField then
        return settings.Field
    end

    local progress = self.progress
    local color = progress and progress.HiveColor
    if color then
        local field = self:BestFieldForColor(color)
        if field then
            return field
        end
    end

    return settings.Field
end

------------------------------------------------------------------
-- Progression: summaries for the UI
------------------------------------------------------------------
function MainLogic:GetGoalSummary(): string
    local progress = self.progress
    if not self.Settings.AutoProgression then
        return "Auto Progression is off."
    end
    if not progress then
        return "Reading progression data..."
    end

    local lines = {}
    local goal = self.currentGoal

    if goal then
        if goal.Free then
            table.insert(lines, "Now: " .. goal.Title)
        else
            local missing = math.max(goal.Honey + (self.Settings.HoneyReserve or 0) - progress.Honey, 0)
            table.insert(lines, ("Goal: %s for %s honey"):format(goal.Title, FormatNumber(goal.Honey)))
            if missing > 0 then
                table.insert(lines, ("Need %s more honey (%d%%)"):format(
                    FormatNumber(missing),
                    math.floor(math.clamp(progress.Honey / math.max(goal.Honey, 1), 0, 1) * 100)
                ))
            else
                table.insert(lines, "Affordable: buying on the next pass")
            end
        end
    else
        table.insert(lines, "No reachable goal right now.")
    end

    local field = self:GetProgressionField()
    if field then
        table.insert(lines, "Farming: " .. field .. (progress.HiveColor and (" (" .. progress.HiveColor:lower() .. " hive)") or ""))
    end

    -- The rest of the queue, including what's blocked and why
    local queue = {}
    for _, other in self.goals or {} do
        if not goal or other.Id ~= goal.Id then
            local note
            if other.Blocked then
                note = "blocked: " .. other.Blocked
            elseif (self.goalRetryAt[other.Id] or 0) > os.clock() then
                note = (self.goalRetryAt[other.Id] == math.huge) and "given up" or "retrying later"
            elseif other.Free then
                note = "free"
            else
                note = FormatNumber(other.Honey) .. " honey"
            end
            table.insert(queue, ("- %s (%s)"):format(other.Title, note))
            if #queue >= 6 then
                break
            end
        end
    end
    if #queue > 0 then
        table.insert(lines, "Next:")
        for _, line in queue do
            table.insert(lines, line)
        end
    end

    return table.concat(lines, "\n")
end

function MainLogic:GetHiveSummary(): string
    local progress = self.progress
    if not progress then
        return "Turn on Auto Progression to read the hive."
    end

    local counts = progress.ColorCounts
    local lines = {
        ("Bees: %d / %d unlocked cells (%d empty, %d locked)"):format(
            progress.BeeCount,
            progress.UnlockedCells,
            #progress.EmptyCells,
            progress.LockedCells
        ),
        ("Colours: %d red, %d blue, %d colorless; %d gifted; avg level %.1f"):format(
            counts.Red,
            counts.Blue,
            counts.None,
            progress.Gifted,
            progress.AverageLevel
        ),
    }

    if progress.NextGate then
        table.insert(lines, ("Next zone: %s"):format(progress.NextGate.Text or (progress.NextGate.Bees .. " bees")))
    end

    local gear = {}
    for slot, item in progress.Equipped do
        table.insert(gear, slot .. ": " .. item.Type)
    end
    table.sort(gear)
    if #gear > 0 then
        table.insert(lines, "Gear: " .. table.concat(gear, ", "))
    end

    if progress.QuestTasks then
        table.insert(lines, ("Quest tasks open: %d"):format(progress.QuestTasks))
    end

    return table.concat(lines, "\n")
end

------------------------------------------------------------------
-- Mobs
------------------------------------------------------------------
function MainLogic:GetMonsterTypes(): { string }
    local spawners = workspace:FindFirstChild("MonsterSpawners")
    local seen, types = {}, {}

    if spawners then
        for _, spawner in spawners:GetChildren() do
            local monsterType = spawner:FindFirstChild("MonsterType")
            if monsterType and monsterType:IsA("StringValue") and monsterType.Value ~= "" and not seen[monsterType.Value] then
                seen[monsterType.Value] = true
                table.insert(types, monsterType.Value)
            end
        end
    end

    table.sort(types)
    return types
end

-- Nearest ready spawner of the given monster types (default: the Mobs setting)
function MainLogic:NextReadySpawner(types: { [string]: boolean }?): BasePart?
    local wanted = types or self.Settings.Mobs
    local spawners = workspace:FindFirstChild("MonsterSpawners")
    local stats = self:GetStats()
    local root = self:GetRoot()
    if not spawners or not stats or not root or IsEmptySet(wanted) then
        return nil
    end

    -- Let health regenerate before picking another fight
    if self:HealthFraction() < FARM_CONFIG.MobStartHealth then
        return nil
    end

    local monsterTimes = stats.MonsterTimes or {}
    local now = self:OsTime()
    local best, bestDistance = nil, nil

    for _, spawner in spawners:GetChildren() do
        local monsterType = spawner:FindFirstChild("MonsterType")
        local cooldown = spawner:FindFirstChild("Cooldown")

        if spawner:IsA("BasePart")
            and monsterType
            and cooldown
            and wanted[monsterType.Value]
            and now - (monsterTimes[spawner.Name] or 0) >= cooldown.Value
            and os.clock() >= (self.mobRetryAt[spawner.Name] or 0)
        then
            local distance = (spawner.Position - root.Position).Magnitude
            if bestDistance == nil or distance < bestDistance then
                best, bestDistance = spawner, distance
            end
        end
    end

    return best
end

function MainLogic:FindMonsterNear(position: Vector3, radius: number): Instance?
    local monsters = workspace:FindFirstChild("Monsters")
    if not monsters then
        return nil
    end

    for _, monster in monsters:GetChildren() do
        local monsterPosition = GetWorldPosition(monster)
        if monsterPosition and (monsterPosition - position).Magnitude <= radius then
            return monster
        end
    end

    return nil
end

function MainLogic:HealthFraction(): number
    local humanoid = self:GetHumanoid()
    if not humanoid or humanoid.MaxHealth <= 0 then
        return 0
    end

    return humanoid.Health / humanoid.MaxHealth
end

function MainLogic:FightAllowed(forQuest: boolean?): boolean
    local settings = self.Settings
    if forQuest then
        return settings.QuestObjectives and settings.QuestFarmMobs
    end

    return settings.AutoMobs
end

-- Bees fight on their own; the player only has to be there and stay out of reach
function MainLogic:FightSpawner(spawner: BasePart, forQuest: boolean?)
    self.mobRetryAt[spawner.Name] = os.clock() + FARM_CONFIG.MobRetryCooldown

    if not self:GoTo(spawner.Position) then
        return
    end

    local deadline = os.clock() + self.Settings.MobFightTimeout
    local spawnDeadline = os.clock() + FARM_CONFIG.MobSpawnWait
    local seenMob = false
    local sidestep = 1 -- which way to turn when terrain blocks the retreat direction

    while os.clock() < deadline and not self:ShouldStop() and self:FightAllowed(forQuest) do
        local humanoid = self:GetHumanoid()
        local root = self:GetRoot()

        -- Dead or respawning: nothing left to do here, and WalkTo would return without yielding
        if not humanoid or not root then
            return
        end

        if self:HealthFraction() < FARM_CONFIG.MobRetreatHealth then
            self.mobRetryAt[spawner.Name] = os.clock() + FARM_CONFIG.MobRetreatCooldown
            self:Notify(
                "Auto Kill Mobs",
                ("Retreated from %s at low health; skipping it for %d minutes."):format(spawner.Name, FARM_CONFIG.MobRetreatCooldown // 60)
            )
            self:TweenTo((self:GetHiveStandPosition() or root.Position) + Vector3.new(0, FARM_CONFIG.TweenHeight, 0))
            return
        end

        local monster = self:FindMonsterNear(spawner.Position, FARM_CONFIG.MobSearchRadius)
        local monsterPosition = monster and GetWorldPosition(monster)

        if monsterPosition then
            seenMob = true

            -- Kite: step directly away from the mob, but stay on the leash around the spawner
            local away = Vector3.new(root.Position.X - monsterPosition.X, 0, root.Position.Z - monsterPosition.Z)
            if away.Magnitude < 0.1 then
                away = Vector3.new(1, 0, 0)
            end

            local target = root.Position + away.Unit * FARM_CONFIG.MobKiteStep
            local fromSpawner = Vector3.new(target.X - spawner.Position.X, 0, target.Z - spawner.Position.Z)
            if fromSpawner.Magnitude > FARM_CONFIG.MobLeashRadius then
                local clamped = fromSpawner.Unit * FARM_CONFIG.MobLeashRadius
                target = Vector3.new(spawner.Position.X + clamped.X, target.Y, spawner.Position.Z + clamped.Z)
            end

            humanoid.Jump = true
            local before = root.Position
            self:WalkTo(target, 1)

            -- Pinned against terrain or the leash edge: strafe sideways instead, alternating sides
            local moved = Vector3.new(root.Position.X - before.X, 0, root.Position.Z - before.Z).Magnitude
            if moved < 1.5 then
                local side = Vector3.new(-away.Unit.Z, 0, away.Unit.X) * sidestep
                sidestep = -sidestep
                self:WalkTo(root.Position + side * FARM_CONFIG.MobKiteStep, 1)
            end
        elseif seenMob or os.clock() > spawnDeadline then
            break
        else
            task.wait(0.3)
        end

        -- Guarantees a yield every iteration whatever WalkTo did
        task.wait()
    end

    if seenMob and self.Settings.CollectTokens then
        self.sweep = { Until = os.clock() + FARM_CONFIG.TokenSweepAfterEvent, Zone = nil, Center = spawner.Position }
    end
end

------------------------------------------------------------------
-- Sprouts and puffshrooms
------------------------------------------------------------------
-- Both are matched by position only: their rarity and level data has not been mapped on
-- this build yet, so the rarity/level filters in the UI stay locked.
function MainLogic:FindEventTarget(folder: Instance?, allowed: { [string]: boolean }, priority: { [string]: boolean }?): (Instance?, string?, BasePart?)
    local root = self:GetRoot()
    if not folder or not root then
        return nil, nil, nil
    end

    local best, bestField, bestZone, bestScore = nil, nil, nil, nil

    for _, target in folder:GetChildren() do
        local position = GetWorldPosition(target)
        if position then
            local fieldName, zone = self:FindFieldAt(position)

            if fieldName and (IsEmptySet(allowed) or allowed[fieldName]) then
                local score = (position - root.Position).Magnitude
                if priority and priority[fieldName] then
                    score -= 100000
                end

                if bestScore == nil or score < bestScore then
                    best, bestField, bestZone, bestScore = target, fieldName, zone, score
                end
            end
        end
    end

    return best, bestField, bestZone
end

function MainLogic:EventStep(target: Instance, zone: BasePart?)
    local center = GetWorldPosition(target)
    local root = self:GetRoot()
    if not center or not root then
        return
    end

    if (root.Position - center).Magnitude > FARM_CONFIG.EventWanderRadius + 20 then
        self.digWhileFarming = false
        self:GoTo(center)
        return
    end

    self.digWhileFarming = true

    if self.Settings.CollectTokens and self:CollectNearestToken(zone, FARM_CONFIG.EventWanderRadius + 10) then
        return
    end

    local angle = math.random() * 2 * math.pi
    local radius = 6 + math.random() * (FARM_CONFIG.EventWanderRadius - 6)
    local point = center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)

    if zone and not self:IsInsideZone(zone, point, 0) then
        point = center
    end

    self:WalkTo(point, 3)
end

-- Returns false once the sweep no longer applies (we left the area, e.g. after a respawn)
function MainLogic:TokenSweepStep(sweep: { [string]: any }): boolean
    local root = self:GetRoot()
    if not root then
        return false
    end

    if sweep.Zone and not self:IsInsideZone(sweep.Zone, root.Position, 10) then
        return false
    end

    if sweep.Center and (root.Position - sweep.Center).Magnitude > FARM_CONFIG.MobSearchRadius then
        return false
    end

    self.digWhileFarming = true

    if not self:CollectNearestToken(sweep.Zone, FARM_CONFIG.TokenRadius) then
        task.wait(0.2)
    end

    return true
end

------------------------------------------------------------------
-- Scheduler: the only code that moves the character. Each pass works in three layers:
--   1. Conversion gate: an owed conversion runs before anything else. No queued task is
--      useful on a full bag, and farming must not resume on a half-converted one.
--   2. Task queue, FIFO: planter harvests, progression actions, planter placements, toys
--      and mobs. Producers add a task once (deduplicated by key) when it becomes due; the
--      oldest task runs next after re-checking that it still applies.
--   3. Default state, when the queue is empty: token sweeps, puffshrooms, sprouts and quest
--      objectives if enabled, otherwise idle farming of the selected field.
-- Tasks start between farming steps, so idle farming yields within one step (one walk to
-- the next waypoint). Background loops (quests, dig, webhook, status) only fire remotes
-- or read state.
------------------------------------------------------------------
local MAX_QUEUED_TASKS = 20

function MainLogic:IsFarmingEnabled(): boolean
    local settings = self.Settings
    return settings.AutoFarm or settings.FarmSprouts or settings.FarmPuffshrooms or settings.QuestObjectives
end

-- Any feature that queues tasks or farms. While one is on, idle farming is the default state.
function MainLogic:IsAutomationEnabled(): boolean
    local settings = self.Settings
    return self:IsFarmingEnabled()
        or settings.AutoProgression
        or settings.AutoPlanters
        or settings.AutoPlacePlanters
        or settings.AutoToys
        or settings.AutoMobs
        or settings.AutoQuests
end

-- Whether a conversion is owed. Once owed it stays owed until one is verified complete,
-- so a failed or interrupted conversion can't hand control back to farming.
function MainLogic:ShouldConvert(): boolean
    local settings = self.Settings

    if not settings.ConvertHoney or not self:IsAutomationEnabled() then
        self.conversionPending = false
        self.conversionRequested = false
        self.fullSince = nil
        return false
    end

    if self.conversionPending then
        return true
    end

    local pollen = self:GetPollen()

    -- Progression wants the honey for a purchase now
    if self.conversionRequested then
        if pollen > 0 then
            return true
        end
        self.conversionRequested = false
    end

    if not self:IsBackpackFull() then
        self.fullSince = nil
        return false
    end

    -- Optional grace period so bees can bring back their last pollen before we leave
    if settings.WaitBeforeConvert then
        self.fullSince = self.fullSince or os.clock()
        return os.clock() - self.fullSince >= settings.ConvertWaitTime
    end

    return true
end

function MainLogic:RunConversionJob()
    self.conversionPending = true
    self:PauseIdleFarm()

    if os.clock() < self.nextConversionAttempt then
        self:SetTask("Converting: waiting to retry")
        task.wait(FARM_CONFIG.IdleDelay)
        return
    end

    if self:ConvertHoney() then
        self.conversionPending = false
        self.conversionRequested = false
        self.fullSince = nil
        -- Honey changed, so goals may now be affordable
        self.progressAt = 0
    else
        self.nextConversionAttempt = os.clock() + FARM_CONFIG.ConvertRetryDelay
    end
end

------------------------------------------------------------------
-- Task queue
------------------------------------------------------------------
-- `run` does the work; `valid` (optional) is re-checked right before running, so a task
-- that went stale while waiting (feature turned off, planter already gone) is dropped.
-- `hooks` (optional) report the outcome to whoever asked for the task (the remote
-- dashboard): OnFinish(success, detail) after it runs, OnDrop(reason) if it never runs.
-- `run` may return (success, detail); returning nothing counts as success.
function MainLogic:EnqueueTask(
    key: string,
    name: string,
    run: () -> (boolean?, string?),
    valid: (() -> boolean)?,
    hooks: { [string]: any }?
): boolean
    if self.queuedKeys[key] or #self.taskQueue >= MAX_QUEUED_TASKS then
        return false
    end

    local entry = { Key = key, Name = name, Run = run, Valid = valid, Hooks = hooks, Added = os.clock() }
    table.insert(self.taskQueue, entry)
    self.queuedKeys[key] = entry
    self:Log("Queued: " .. name)

    return true
end

local function CallHook(entry: { [string]: any }, hookName: string, ...: any)
    local hook = entry.Hooks and entry.Hooks[hookName]
    if type(hook) == "function" then
        local ok, err = pcall(hook, ...)
        if not ok then
            warn("[Denzero] task hook failed: " .. tostring(err))
        end
    end
end

-- Drops every waiting task (the running one, if any, finishes)
function MainLogic:ClearTaskQueue(reason: string?)
    local dropped = self.taskQueue
    self.taskQueue = {}

    for _, entry in dropped do
        self.queuedKeys[entry.Key] = nil
        CallHook(entry, "OnDrop", reason or "cancelled")
    end

    if #dropped > 0 then
        self:Log(("Cleared %d queued task(s)"):format(#dropped))
    end
end

-- Asks every system whether it needs the character, adding new tasks to the back
function MainLogic:CollectTasks()
    local settings = self.Settings

    if settings.AutoPlanters then
        local threshold = settings.PlanterGrowth / 100

        for _, entry in self:GetMyPlanters() do
            local planter = entry.Planter
            if not planter.Collected and entry.Growth >= threshold and os.clock() >= (self.planterRetryAt[entry.Id] or 0) then
                local id = entry.Id
                self:EnqueueTask("planter-collect:" .. tostring(id), ("Harvest %s planter"):format(tostring(planter.Type)), function()
                    self:CollectPlanter(id, planter)
                end, function()
                    return self.Settings.AutoPlanters and planter.Active and not planter.Collected
                end)
            end
        end
    end

    if settings.AutoProgression then
        local goal = self:ProgressionNextAction()
        if goal then
            self:EnqueueTask("goal:" .. goal.Id, goal.Title, function()
                self:ExecuteGoal(goal)
            end, function()
                local current = self.currentGoal
                return self.Settings.AutoProgression
                    and self:IsGoalSelectable(goal)
                    and current ~= nil
                    and current.Id == goal.Id
            end)
        end
    end

    if settings.AutoPlacePlanters then
        local info, fieldName = self:NextPlanterPlacement()
        if info and fieldName then
            self:EnqueueTask("planter-place", ("Place %s in %s"):format(info.Name, fieldName), function()
                self:PlacePlanter(info, fieldName)
            end, function()
                return self.Settings.AutoPlacePlanters and #self:GetMyPlanters() < self:GetPlanterLimit()
            end)
        end
    end

    if settings.AutoToys and not IsEmptySet(settings.Toys) then
        local toys = workspace:FindFirstChild("Toys")
        local stats = self:GetStats()

        if toys and stats then
            for name in settings.Toys do
                local toy = toys:FindFirstChild(name)
                if toy and toy:FindFirstChild("Platform") and self:IsToyReady(toy, stats) then
                    self:EnqueueTask("toy:" .. name, "Use " .. name, function()
                        self:UseToy(toy)
                    end, function()
                        local fresh = self:GetStats()
                        return self.Settings.AutoToys and self.Settings.Toys[name] == true and fresh ~= nil and self:IsToyReady(toy, fresh)
                    end)
                end
            end
        end
    end

    if settings.AutoMobs then
        local spawner = self:NextReadySpawner()
        if spawner then
            self:EnqueueTask("mob:" .. spawner.Name, "Fight at " .. spawner.Name, function()
                self:FightSpawner(spawner)
            end, function()
                return self.Settings.AutoMobs and spawner.Parent ~= nil
            end)
        end
    end
end

function MainLogic:RunQueuedTask(): boolean
    local entry = table.remove(self.taskQueue, 1)
    if not entry then
        return false
    end

    -- The key stays reserved while the task runs, so it can't be queued twice
    if entry.Valid then
        local ok, valid = pcall(entry.Valid)
        if not ok or not valid then
            self.queuedKeys[entry.Key] = nil
            self:Log("Dropped (no longer needed): " .. entry.Name)
            CallHook(entry, "OnDrop", "no longer needed")
            return true
        end
    end

    self:PauseIdleFarm()
    self.activeTask = entry
    self:SetTask(entry.Name)

    local ok, success, detail = pcall(entry.Run)
    if not ok then
        warn(("[Denzero] task \"%s\" failed: %s"):format(entry.Name, tostring(success)))
        self:Log(("Task failed: %s"):format(entry.Name))
    end

    self.activeTask = nil
    self.queuedKeys[entry.Key] = nil

    if ok then
        CallHook(entry, "OnFinish", success ~= false, detail)
    else
        CallHook(entry, "OnFinish", false, "error: " .. tostring(success))
    end

    -- Whatever just ran may have changed honey, bees or planters
    self.progressAt = 0
    return true
end

function MainLogic:GetQueueSummary(): string?
    local active = self.activeTask
    local count = #self.taskQueue

    if not active and count == 0 then
        return nil
    end

    local parts = {}
    if active then
        table.insert(parts, "running " .. active.Name)
    end
    if count > 0 then
        table.insert(parts, ("%d waiting (next: %s)"):format(count, self.taskQueue[1].Name))
    end

    return "Queue: " .. table.concat(parts, ", ")
end

------------------------------------------------------------------
-- Default state
------------------------------------------------------------------
-- Marks idle farming as interrupted; the route and waypoint position are kept, so
-- returning resumes the sweep instead of starting over
function MainLogic:PauseIdleFarm()
    local idle = self.idleFarm
    if idle and not idle.Paused then
        idle.Paused = true
    end
end

function MainLogic:IdleFarmStep(): boolean
    local field = self:GetProgressionField()
    if not field then
        self:SetTask("Idle: pick a field in the Farming tab")
        task.wait(FARM_CONFIG.IdleDelay)
        return true
    end

    local idle = self.idleFarm
    if not idle or idle.Field ~= field then
        self.idleFarm = { Field = field, Since = os.clock() }
        self:Log("Idle farming " .. field)
    elseif idle.Paused then
        idle.Paused = false
        self:Log("Back to farming " .. field)
    end

    local goal = self.Settings.AutoProgression and self.currentGoal
    if goal and not goal.Free then
        self:SetTask(("Farming %s for %s"):format(field, goal.Title))
    else
        self:SetTask("Farming " .. field)
    end

    self:FarmStep(field)
    return true
end

-- Event and quest activities that take over from idle farming while they apply
function MainLogic:RunActivity(): boolean
    local settings = self.Settings

    -- A sprout or puffshroom we were farming is gone: start picking up what it dropped
    local current = self.currentEvent
    if current and not current.Target.Parent then
        self.currentEvent = nil

        if current.Sweep then
            self.sweep = { Until = os.clock() + FARM_CONFIG.TokenSweepAfterEvent, Zone = current.Zone }
        end
    end

    if self.sweep then
        if os.clock() < self.sweep.Until then
            self:PauseIdleFarm()
            self:SetTask("Collecting tokens")
            if self:TokenSweepStep(self.sweep) then
                return true
            end
        end

        self.sweep = nil
    end

    if settings.FarmPuffshrooms then
        local happenings = workspace:FindFirstChild("Happenings")
        local target, fieldName, zone = self:FindEventTarget(
            happenings and happenings:FindFirstChild("Puffshrooms"),
            settings.PuffshroomFields,
            settings.PuffshroomPriorityFields
        )

        if target then
            self:PauseIdleFarm()
            self.currentEvent = { Target = target, Zone = zone, Sweep = settings.CollectTokens }
            self:SetTask("Puffshroom in " .. tostring(fieldName))
            self:EventStep(target, zone)
            return true
        end
    end

    if settings.FarmSprouts then
        local target, fieldName, zone = self:FindEventTarget(workspace:FindFirstChild("Sprouts"), settings.SproutFields, nil)

        if target then
            self:PauseIdleFarm()
            self.currentEvent = { Target = target, Zone = zone, Sweep = settings.CollectSproutTokens }
            self:SetTask("Sprout in " .. tostring(fieldName))
            self:EventStep(target, zone)
            return true
        end
    end

    if settings.QuestObjectives then
        local objective = self:GetQuestObjective()
        self.questObjective = objective

        if objective then
            self:PauseIdleFarm()

            if objective.Kind == "Field" then
                self:SetTask(("Quest: %s in %s"):format(objective.Label, objective.Field))
                self:FarmStep(objective.Field)
                return true
            elseif objective.Kind == "Mob" then
                self:SetTask(("Quest: %s at %s"):format(objective.Label, objective.Spawner.Name))
                self:FightSpawner(objective.Spawner, true)
                return true
            elseif objective.Kind == "Toy" then
                self:SetTask("Quest: using " .. objective.Toy.Name)
                self:UseToy(objective.Toy)
                return true
            elseif objective.Kind == "Event" then
                self.currentEvent = { Target = objective.Target, Zone = objective.Zone, Sweep = settings.CollectTokens }
                self:SetTask(("Quest: %s in %s"):format(objective.Label, tostring(objective.Field)))
                self:EventStep(objective.Target, objective.Zone)
                return true
            end
        end
    end

    return false
end

function MainLogic:RunNextJob(): boolean
    if self:ShouldConvert() then
        self:RunConversionJob()
        return true
    end

    self:CollectTasks()

    if self:RunQueuedTask() then
        return true
    end

    if self:RunActivity() then
        return true
    end

    if self:IsAutomationEnabled() then
        return self:IdleFarmStep()
    end

    return false
end

function MainLogic:RunScheduler()
    while true do
        self.digWhileFarming = false

        if self:ShouldStop() then
            self:SetTask("Stopped")
            self:PauseIdleFarm()
            task.wait(FARM_CONFIG.SchedulerIdle)
        elseif not self:GetRoot() or not self:GetHumanoid() then
            self:SetTask("Waiting for character")
            self:PauseIdleFarm()
            task.wait(FARM_CONFIG.SchedulerIdle)
        elseif not self:RunNextJob() then
            self:SetTask("Idle")
            self.idleFarm = nil
            task.wait(FARM_CONFIG.SchedulerIdle)
        end

        -- A job can return without yielding (already at its waypoint, character just died),
        -- so every pass yields at least one frame. Without this the client can freeze.
        task.wait()
    end
end

------------------------------------------------------------------
-- Remote control: what the dashboard sees and the commands it may send. Transport,
-- authentication and retries live in Remote.luau; this side only reads state, changes
-- settings, and puts gameplay actions on the task queue.
------------------------------------------------------------------
-- Dashboard feature switches -> UI flag, so a remote change also moves the UI toggle
local REMOTE_FEATURES = {
    AutoFarm = "AutoFarmToggle",
    AutoProgression = "AutoProgressionToggle",
    AutoPlanters = "AutoCollectPlantersToggle",
    AutoPlacePlanters = "AutoPlacePlantersToggle",
    AutoToys = "AutoToysToggle",
    AutoMobs = "AutoKillMobsToggle",
    AutoQuests = "AutoQuestsToggle",
    QuestObjectives = "QuestObjectivesToggle",
    ConvertHoney = "ConvertHoneyToggle",
    CollectTokens = "CollectTokensToggle",
    FarmSprouts = "FarmSproutsToggle",
    FarmPuffshrooms = "FarmPuffshroomsToggle",
    JumpFromMobs = "JumpFromMobsToggle",
}

-- Numbers the JSON encoder can't represent (inf, nan) become nil
local function JsonNumber(value: any): number?
    if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
        return value
    end
    return nil
end

-- Every active quest with each task's progress, plus completed-quest totals, read through
-- the game's Quests module (Quests:Get, Quests.ResolveTasks, Quests:Progress and
-- Quests:CanComplete; verified live). Some task descriptions are functions that take
-- the stats table. One pass at the game's identity, no yields.
local MAX_COMPLETED_NAMES = 50

local function ReadQuestProgress(stats: { [string]: any }, taskCounts: { [string]: number }): { [string]: any }
    local RS: any = game:GetService("ReplicatedStorage")
    local requireModule: any = require
    local Quests = requireModule(RS.Quests)
    local questData = type(stats.Quests) == "table" and stats.Quests or {}

    local function Number(value: any): number?
        if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
            return value
        end
        return nil
    end

    local function Describe(taskData: { [string]: any }): string
        local description = taskData.Description
        if type(description) == "function" then
            local ok, text = pcall(description, stats)
            description = ok and text or nil
        end
        return type(description) == "string" and description or tostring(taskData.Type or "Task")
    end

    local function Definition(name: string): { [string]: any }?
        local ok, definition = pcall(function()
            return Quests:Get(name)
        end)
        return ok and type(definition) == "table" and definition or nil
    end

    local active = {}
    for _, entry in questData.Active or {} do
        local name = type(entry) == "table" and entry.Name or nil
        local definition = type(name) == "string" and Definition(name) or nil

        if definition then
            local okTasks, tasks = pcall(Quests.ResolveTasks, definition, stats)
            local okProgress, progress = pcall(function()
                return Quests:Progress(name, stats)
            end)

            local quest = {
                id = name,
                name = type(definition.DisplayName) == "string" and definition.DisplayName or name,
                npc = definition.NPC,
                repeatable = definition.Repeatable == true,
                tasks = {},
            }

            local allDone = true
            if okTasks and type(tasks) == "table" then
                for index, taskData in tasks do
                    local step = okProgress and type(progress) == "table" and progress[index] or nil
                    local fraction = type(step) == "table" and Number(step[1]) or 0
                    local complete = fraction >= 1
                    allDone = allDone and complete

                    table.insert(quest.tasks, {
                        text = Describe(taskData),
                        done = type(step) == "table" and Number(step[2]) or nil,
                        goal = type(step) == "table" and Number(step[3]) or nil,
                        fraction = math.clamp(fraction, 0, 1),
                        complete = complete,
                    })
                end
            end

            local okCan, canComplete = pcall(function()
                return Quests:CanComplete(name, stats)
            end)
            quest.complete = if okCan then canComplete == true else (allDone and #quest.tasks > 0)

            table.insert(active, quest)
        end
    end

    -- Completed quests: all their tasks count as done
    local completed = { count = 0, tasks = 0, names = {} }
    local completedList = type(questData.Completed) == "table" and questData.Completed or {}
    for _, name in completedList do
        if type(name) == "string" then
            completed.count += 1

            local count = taskCounts[name]
            if count == nil then
                count = 0
                local definition = Definition(name)
                if definition then
                    local okTasks, tasks = pcall(Quests.ResolveTasks, definition, stats)
                    count = okTasks and type(tasks) == "table" and #tasks or 0
                end
                taskCounts[name] = count
            end
            completed.tasks += count
        end
    end

    -- Most recent last in the game's list; keep the newest few for display
    for index = math.max(1, #completedList - MAX_COMPLETED_NAMES + 1), #completedList do
        local name = completedList[index]
        if type(name) == "string" then
            local definition = Definition(name)
            table.insert(completed.names, {
                id = name,
                name = definition and type(definition.DisplayName) == "string" and definition.DisplayName or name,
                npc = definition and definition.NPC or nil,
            })
        end
    end

    return { active = active, completed = completed }
end

function MainLogic:GetQuestProgress(): { [string]: any }?
    local cache = self.questProgressCache
    if cache and os.clock() - cache.At < FARM_CONFIG.QuestPlanInterval then
        return cache.Data
    end

    local stats = self:GetStats()
    if not stats then
        return cache and cache.Data or nil
    end

    self.completedTaskCounts = self.completedTaskCounts or {}
    local ok, data = self:CallAsGame(ReadQuestProgress, stats, self.completedTaskCounts)
    if not ok or type(data) ~= "table" then
        return cache and cache.Data or nil
    end

    self.questProgressCache = { At = os.clock(), Data = data }
    return data
end

function MainLogic:GetRemoteSnapshot(): { [string]: any }
    local settings = self.Settings
    local pollen, capacity = self:GetPollen()
    local summary = self:GetSessionSummary()

    local queue = {}
    for _, entry in self.taskQueue do
        table.insert(queue, { name = entry.Name, waited = math.floor(os.clock() - entry.Added) })
    end

    local conversion = {
        stage = self.conversion and self.conversion.Stage or nil,
        pending = self.conversionPending,
    }
    local last = self.lastConversion
    if last then
        conversion.last = {
            ok = last.Ok,
            gained = JsonNumber(last.Gained),
            reason = last.Reason,
            ago = math.floor(os.clock() - last.At),
        }
    end

    local goal = nil
    local current = settings.AutoProgression and self.currentGoal or nil
    local progress = self.progress
    if current then
        goal = {
            title = current.Title,
            free = current.Free,
            honey = JsonNumber(current.Honey),
            need = progress and JsonNumber(math.max((current.Honey or 0) + (settings.HoneyReserve or 0) - progress.Honey, 0)) or nil,
        }
    end

    local goals = {}
    if settings.AutoProgression then
        for _, other in self.goals or {} do
            if not current or other.Id ~= current.Id then
                local note
                if other.Blocked then
                    note = "blocked: " .. other.Blocked
                elseif (self.goalRetryAt[other.Id] or 0) > os.clock() then
                    note = "retrying later"
                elseif other.Free then
                    note = "free"
                else
                    note = FormatNumber(other.Honey) .. " honey"
                end
                table.insert(goals, { title = other.Title, note = note })
                if #goals >= 8 then
                    break
                end
            end
        end
    end

    local hive = nil
    if progress then
        local gear = {}
        for slot, item in progress.Equipped do
            gear[slot] = item.Type
        end
        hive = {
            bees = progress.BeeCount,
            unlocked = progress.UnlockedCells,
            empty = #progress.EmptyCells,
            locked = progress.LockedCells,
            red = progress.ColorCounts.Red,
            blue = progress.ColorCounts.Blue,
            colorless = progress.ColorCounts.None,
            gifted = progress.Gifted,
            averageLevel = math.floor(progress.AverageLevel * 10 + 0.5) / 10,
            color = progress.HiveColor,
            nextGate = progress.NextGate and (progress.NextGate.Text or (progress.NextGate.Bees .. " bees")) or nil,
            gear = gear,
        }
    end

    local planters = {}
    for _, entry in self:GetMyPlanters() do
        table.insert(planters, {
            type = tostring(entry.Type),
            field = entry.Field,
            growth = math.floor(entry.Growth * 1000 + 0.5) / 10,
        })
    end

    local features = {}
    for setting in REMOTE_FEATURES do
        features[setting] = settings[setting] == true
    end

    local idle = self.idleFarm
    return {
        version = 1,
        paused = self.stopRequested,
        automation = self:IsAutomationEnabled(),
        task = self.task,
        selectedField = settings.Field,
        farmingField = idle and idle.Field or nil,
        farmingActive = idle ~= nil and not idle.Paused,
        fields = self:GetAccessibleFields(),
        activeTask = self.activeTask and self.activeTask.Name or nil,
        queue = queue,
        honey = JsonNumber(self:GetHoney()),
        pollen = pollen,
        capacity = capacity,
        session = {
            gained = JsonNumber(summary.Gained),
            perHour = JsonNumber(summary.PerHour),
            minutes = math.floor(summary.Elapsed / 60),
        },
        conversion = conversion,
        goal = goal,
        goals = goals,
        hive = hive,
        planters = planters,
        planterLimit = self:GetPlanterLimit(),
        planterGrowth = settings.PlanterGrowth,
        features = features,
        log = table.clone(self.logLines),
        quests = self:GetQuestProgress(),
    }
end

-- Moves the UI element too when it exists; WindUI's Set may or may not fire the callback,
-- so the logic setter is applied afterwards either way (both are idempotent).
function MainLogic:ApplyFeature(setting: string, enabled: boolean)
    local registry = self.UiItems and self.UiItems.Registry
    local element = registry and registry[REMOTE_FEATURES[setting]]
    if element and type(element.Set) == "function" then
        pcall(element.Set, element, enabled)
    end

    if setting == "AutoProgression" then
        self:SetAutoProgression(enabled)
    elseif setting == "AutoFarm" then
        self:Farm(enabled)
    else
        self:Set(setting, enabled)
    end
end

function MainLogic:SetPausedFromRemote(paused: boolean)
    local toggle = self.UiItems and self.UiItems.StopToggle
    if toggle and type(toggle.Set) == "function" then
        pcall(toggle.Set, toggle, paused)
    end

    if paused then
        self:StopAll()
    else
        self:ResumeAll()
    end
end

-- Queues a gameplay action for the dashboard and reports its outcome
function MainLogic:QueueRemoteTask(key: string, name: string, run: () -> (boolean?, string?), report: (string, string?) -> ())
    local queued = self:EnqueueTask(key, name, run, nil, {
        OnFinish = function(success: boolean, detail: string?)
            report(success and "executed" or "failed", detail)
        end,
        OnDrop = function(reason: string)
            report("cancelled", reason)
        end,
    })

    if not queued then
        if self.queuedKeys[key] then
            report("rejected", "already queued")
        else
            report("rejected", "task queue is full")
        end
        return
    end

    report("queued", self:ShouldStop() and "automation is paused; runs on resume" or ("position " .. #self.taskQueue))
end

-- Entry point for dashboard commands. `report(status, detail)` may be called several times
-- (queued, then executed/failed/cancelled). Arguments were checked by the website and by
-- Remote.luau; they are checked again here against live game state.
function MainLogic:HandleRemoteCommand(kind: string, args: { [string]: any }, report: (string, string?) -> ())
    if kind == "start" or kind == "resume" then
        self:SetPausedFromRemote(false)
        report("executed", "running")
    elseif kind == "pause" then
        self:SetPausedFromRemote(true)
        report("executed", ("paused; %d queued task(s) kept"):format(#self.taskQueue))
    elseif kind == "stop" then
        self:ClearTaskQueue("cancelled: automation stopped from the dashboard")
        self:SetPausedFromRemote(true)
        report("executed", "stopped and queue cleared")
    elseif kind == "set_field" then
        local field = args.field
        if type(field) ~= "string" or not table.find(MainLogic.Fields, field) then
            report("rejected", "unknown field")
        elseif not self:IsFieldAccessible(field) then
            report("rejected", field .. " isn't unlocked yet")
        else
            local dropdown = self.UiItems and self.UiItems.FieldDropdown
            if dropdown and type(dropdown.Select) == "function" then
                pcall(dropdown.Select, dropdown, field)
            end
            self:SelectField(field)
            report("executed", "farming field set to " .. field)
        end
    elseif kind == "set_feature" then
        local setting, enabled = args.feature, args.enabled
        if type(setting) ~= "string" or REMOTE_FEATURES[setting] == nil or type(enabled) ~= "boolean" then
            report("rejected", "unknown feature or bad value")
        else
            self:ApplyFeature(setting, enabled)
            local applied = self.Settings[setting] == enabled
            report(applied and "executed" or "failed", ("%s %s"):format(setting, enabled and "on" or "off"))
        end
    elseif kind == "reevaluate_goals" then
        self:ReevaluateProgression()
        report("executed", self.currentGoal and ("goal: " .. self.currentGoal.Title) or "re-evaluated")
    elseif kind == "convert_now" then
        if self:GetPollen() <= 0 then
            report("rejected", "the bag is empty")
            return
        end
        self:QueueRemoteTask("remote:convert", "Remote: convert honey", function()
            local ok = self:ConvertHoney()
            local last = self.lastConversion
            if ok and last and last.Gained then
                return true, "+" .. FormatNumber(last.Gained) .. " honey"
            end
            return ok, last and last.Reason or nil
        end, report)
    elseif kind == "harvest_planters" then
        local threshold = self.Settings.PlanterGrowth / 100
        local ready = 0
        for _, entry in self:GetMyPlanters() do
            if entry.Growth >= threshold and not entry.Planter.Collected then
                ready += 1
            end
        end
        if ready == 0 then
            report("rejected", ("no planter at %d%% growth yet"):format(self.Settings.PlanterGrowth))
            return
        end
        self:QueueRemoteTask("remote:harvest", "Remote: harvest planters", function()
            local done, total = 0, 0
            for _, entry in self:GetMyPlanters() do
                if entry.Growth >= threshold and not entry.Planter.Collected then
                    total += 1
                    if self:CollectPlanter(entry.Id, entry.Planter) then
                        done += 1
                    end
                end
            end
            return total > 0 and done == total, ("harvested %d of %d"):format(done, total)
        end, report)
    elseif kind == "run_goal" then
        local goal = self:ProgressionNextAction()
        if not goal then
            local current = self.currentGoal
            report("rejected", current and ("not affordable yet: " .. current.Title) or "no reachable goal")
            return
        end
        -- Same key the progression producer uses, so it can't run twice
        self:QueueRemoteTask("goal:" .. goal.Id, goal.Title, function()
            return self:ExecuteGoal(goal), goal.Title
        end, report)
    else
        report("rejected", "unknown command")
    end
end

------------------------------------------------------------------
-- Background loops
------------------------------------------------------------------
function MainLogic:ShouldDig(): boolean
    if self:ShouldStop() then
        return false
    end

    return self.Settings.AutoDig or self.digWhileFarming
end

function MainLogic:RunDigLoop()
    while true do
        if self:ShouldDig() then
            self:FireToolCollect()
        end

        task.wait(FARM_CONFIG.DigInterval)
    end
end

function MainLogic:SetCustomWalkSpeed(state: boolean)
    local humanoid = self:GetHumanoid()

    if state then
        if humanoid and self.savedWalkSpeed == nil then
            self.savedWalkSpeed = humanoid.WalkSpeed
        end
    elseif humanoid and self.savedWalkSpeed then
        humanoid.WalkSpeed = self.savedWalkSpeed
        self.savedWalkSpeed = nil
    end

    self:Set("CustomWalkSpeed", state == true)
end

function MainLogic:SetCustomJumpPower(state: boolean)
    local humanoid = self:GetHumanoid()

    if state then
        if humanoid and self.savedJumpPower == nil then
            self.savedJumpPower = humanoid.JumpPower
        end
    elseif humanoid and self.savedJumpPower then
        humanoid.JumpPower = self.savedJumpPower
        self.savedJumpPower = nil
    end

    self:Set("CustomJumpPower", state == true)
end

function MainLogic:RunPlayerLoop()
    while true do
        local humanoid = self:GetHumanoid()

        if humanoid then
            if self.Settings.CustomWalkSpeed then
                humanoid.WalkSpeed = self.Settings.WalkSpeed
            end

            if self.Settings.CustomJumpPower then
                humanoid.UseJumpPower = true
                humanoid.JumpPower = self.Settings.JumpPower
            end
        end

        task.wait(FARM_CONFIG.PlayerApplyInterval)
    end
end

-- Keeps jumping while any mob is within MobJumpRadius (user-reported: mobs can't land hits
-- on a jumping player). Only sets Humanoid.Jump, so it never competes with the scheduler's
-- movement; skipped during tweened travel, where the tween owns the root part.
function MainLogic:RunMobJumpLoop()
    while true do
        local settings = self.Settings
        local jumped = false

        if settings.JumpFromMobs and not self:ShouldStop() and not self.activeTween then
            local humanoid = self:GetHumanoid()
            local root = self:GetRoot()

            if humanoid and root and humanoid.FloorMaterial ~= Enum.Material.Air then
                local monster = self:FindMonsterNear(root.Position, settings.MobJumpRadius)
                if monster then
                    humanoid.Jump = true
                    jumped = true

                    if not self.mobJumpActive then
                        self.mobJumpActive = true
                        self:Log(("Mob nearby (%s): jumping"):format(monster.Name))
                    end
                end
            end
        end

        if not jumped and self.mobJumpActive then
            -- Clear only once no mob is near; mid-air passes don't count
            local root = self:GetRoot()
            if not root or not self:FindMonsterNear(root.Position, settings.MobJumpRadius) then
                self.mobJumpActive = false
            end
        end

        task.wait(FARM_CONFIG.MobJumpInterval)
    end
end

function MainLogic:SetAntiAfk(state: boolean)
    self:Set("AntiAfk", state == true)

    if state and not self.afkConnection then
        self.afkConnection = LocalPlayer.Idled:Connect(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    elseif not state and self.afkConnection then
        self.afkConnection:Disconnect()
        self.afkConnection = nil
    end
end

------------------------------------------------------------------
-- Anti-lag (client-only and reversible)
------------------------------------------------------------------
function MainLogic:SetDisableRendering(state: boolean)
    self:Set("DisableRendering", state == true)
    pcall(function()
        RunService:Set3dRenderingEnabled(not state)
    end)
end

local function IsVisualEffect(instance: Instance): boolean
    return instance:IsA("ParticleEmitter")
        or instance:IsA("Trail")
        or instance:IsA("Beam")
        or instance:IsA("Smoke")
        or instance:IsA("Fire")
        or instance:IsA("Sparkles")
end

function MainLogic:SetHideParticles(state: boolean)
    self:Set("HideParticles", state == true)

    if state then
        local function Hide(instance: Instance)
            if IsVisualEffect(instance) and self.particleStates[instance] == nil then
                self.particleStates[instance] = (instance :: any).Enabled
                pcall(function()
                    (instance :: any).Enabled = false
                end)
            end
        end

        for _, descendant in workspace:GetDescendants() do
            Hide(descendant)
        end

        if not self.antiLagConnections.Particles then
            self.antiLagConnections.Particles = workspace.DescendantAdded:Connect(Hide)
        end
    else
        if self.antiLagConnections.Particles then
            self.antiLagConnections.Particles:Disconnect()
            self.antiLagConnections.Particles = nil
        end

        for instance, enabled in self.particleStates do
            if instance.Parent then
                pcall(function()
                    (instance :: any).Enabled = enabled
                end)
            end
        end

        table.clear(self.particleStates)
    end
end

-- LocalTransparencyModifier only changes what this client draws
function MainLogic:ApplyOtherPlayersVisibility(hidden: boolean)
    for _, player in Players:GetPlayers() do
        if player ~= LocalPlayer and player.Character then
            for _, descendant in player.Character:GetDescendants() do
                if descendant:IsA("BasePart") or descendant:IsA("Decal") then
                    descendant.LocalTransparencyModifier = if hidden then 1 else 0
                end
            end
        end
    end
end

function MainLogic:SetHideOtherPlayers(state: boolean)
    self:Set("HideOtherPlayers", state == true)
    self:ApplyOtherPlayersVisibility(state == true)
end

------------------------------------------------------------------
-- Auto rejoin
------------------------------------------------------------------
function MainLogic:SetAutoRejoin(state: boolean)
    self:Set("AutoRejoin", state == true)

    if state and not self.rejoinConnection then
        -- The disconnect prompt sets GuiService's error message
        self.rejoinConnection = GuiService.ErrorMessageChanged:Connect(function(message)
            if not self.Settings.AutoRejoin or message == "" then
                return
            end

            self:Log("Disconnected: " .. message)
            task.wait(FARM_CONFIG.RejoinDelay)

            if Executor.QueueOnTeleport then
                pcall(Executor.QueueOnTeleport, REJOIN_LOADER)
            end

            pcall(function()
                TeleportService:Teleport(game.PlaceId, LocalPlayer)
            end)
        end)
    elseif not state and self.rejoinConnection then
        self.rejoinConnection:Disconnect()
        self.rejoinConnection = nil
    end
end

function MainLogic:GetSessionSummary(): { [string]: any }
    local honey = self:GetHoney()
    local pollen, capacity = self:GetPollen()
    local elapsed = os.clock() - self.sessionStartClock
    local gained = (honey and self.sessionStartHoney) and (honey - self.sessionStartHoney) or nil
    local perHour = (gained and elapsed > 60) and gained / elapsed * 3600 or nil

    return {
        Task = self.task,
        Honey = honey,
        Pollen = pollen,
        Capacity = capacity,
        Gained = gained,
        PerHour = perHour,
        Elapsed = elapsed,
    }
end

function MainLogic:RunStatusLoop()
    while true do
        local paragraph = self.UiItems and self.UiItems.StatusParagraph

        if paragraph then
            local summary = self:GetSessionSummary()
            local lines = {
                "Task: " .. summary.Task,
                ("Pollen: %s / %s"):format(FormatNumber(summary.Pollen), FormatNumber(summary.Capacity)),
            }

            if summary.Honey then
                local honeyLine = "Honey: " .. FormatNumber(summary.Honey)
                if summary.Gained then
                    honeyLine ..= (" (+%s this session)"):format(FormatNumber(summary.Gained))
                end
                table.insert(lines, honeyLine)
            end

            if summary.PerHour then
                table.insert(lines, ("Rate: %s honey/hour"):format(FormatNumber(summary.PerHour)))
            end

            local last = self.lastConversion
            if self.conversion then
                table.insert(lines, "Convert: " .. tostring(self.conversion.Stage))
            elseif self.conversionPending then
                table.insert(lines, "Convert: owed, retrying")
            elseif last then
                table.insert(lines, ("Last convert: %s, %ds ago"):format(
                    last.Ok and ("+" .. FormatNumber(last.Gained or 0) .. " honey") or ("failed (" .. tostring(last.Reason) .. ")"),
                    math.floor(os.clock() - last.At)
                ))
            end

            if self.Settings.AutoProgression and self.currentGoal then
                table.insert(lines, "Goal: " .. self.currentGoal.Title)
            end

            local queue = self:GetQueueSummary()
            if queue then
                table.insert(lines, queue)
            elseif self.idleFarm and not self.idleFarm.Paused then
                table.insert(lines, ("Queue empty: idle farming %s (%dm)"):format(
                    self.idleFarm.Field,
                    math.floor((os.clock() - self.idleFarm.Since) / 60)
                ))
            end

            pcall(function()
                paragraph:SetDesc(table.concat(lines, "\n"))
            end)
        end

        local items = self.UiItems

        local activity = items and items.ActivityParagraph
        if activity then
            pcall(function()
                activity:SetDesc(#self.logLines > 0 and table.concat(self.logLines, "\n") or "Nothing yet.")
            end)
        end

        local questParagraph = items and items.QuestStatusParagraph
        if questParagraph and (self.Settings.QuestObjectives or self.Settings.AutoQuests) then
            pcall(function()
                questParagraph:SetDesc(self:GetQuestSummary())
            end)
        end

        -- Progression reads game modules, so it refreshes on its own interval even when
        -- the scheduler is busy elsewhere (e.g. a long conversion)
        if self.Settings.AutoProgression and not self:ShouldStop() and os.clock() - self.progressAt >= FARM_CONFIG.ProgressionInterval * 2 then
            self:UpdateProgress(true)
        end

        local goalParagraph = items and items.GoalParagraph
        if goalParagraph then
            pcall(function()
                goalParagraph:SetDesc(self:GetGoalSummary())
            end)
        end

        local hiveParagraph = items and items.HiveParagraph
        if hiveParagraph and self.progress then
            pcall(function()
                hiveParagraph:SetDesc(self:GetHiveSummary())
            end)
        end

        local remoteParagraph = items and items.RemoteStatusParagraph
        if remoteParagraph and self.Remote then
            pcall(function()
                remoteParagraph:SetDesc(self.Remote:GetStatusText())
            end)
        end

        local planterParagraph = items and items.PlanterStatusParagraph
        if planterParagraph and (self.Settings.AutoPlanters or self.Settings.AutoPlacePlanters) then
            pcall(function()
                planterParagraph:SetDesc(self:GetPlanterSummary())
            end)
        end

        -- Unlocked fields change as bees are added, so keep the dropdown in step
        if items and items.FieldDropdown and os.clock() >= (self.nextFieldRefresh or 0) then
            self.nextFieldRefresh = os.clock() + FARM_CONFIG.FieldListRefresh

            local fields = self:GetAccessibleFields()
            local signature = table.concat(fields, "|")
            if #fields > 0 and signature ~= self.fieldListShown then
                self.fieldListShown = signature
                pcall(function()
                    items.FieldDropdown:Refresh(fields)
                end)
            end
        end

        -- Players who spawn after the toggle need hiding too
        if self.Settings.HideOtherPlayers then
            self:ApplyOtherPlayersVisibility(true)
        end

        task.wait(FARM_CONFIG.StatusInterval)
    end
end

------------------------------------------------------------------
-- Webhook
------------------------------------------------------------------
local function IsDiscordWebhook(url: any): boolean
    return type(url) == "string" and url:match("^https://[%w%.]*discord[%w]*%.com/api/webhooks/%d+/[%w%-_]+") ~= nil
end

function MainLogic:SendWebhook(isTest: boolean?): (boolean, string)
    if not Executor.Request then
        return false, "This executor has no request function."
    end

    local url = self.Settings.WebhookUrl
    if not IsDiscordWebhook(url) then
        return false, "Not a Discord webhook URL."
    end

    local summary = self:GetSessionSummary()
    local minutes = math.floor(summary.Elapsed / 60)

    local fields = {
        { name = "Honey", value = summary.Honey and FormatNumber(summary.Honey) or "?", inline = true },
        { name = "Session", value = summary.Gained and ("+" .. FormatNumber(summary.Gained)) or "?", inline = true },
        { name = "Honey/hour", value = summary.PerHour and FormatNumber(summary.PerHour) or "-", inline = true },
        { name = "Pollen", value = ("%s / %s"):format(FormatNumber(summary.Pollen), FormatNumber(summary.Capacity)), inline = true },
        { name = "Task", value = summary.Task, inline = true },
        { name = "Runtime", value = ("%dh %02dm"):format(minutes // 60, minutes % 60), inline = true },
    }

    local body = HttpService:JSONEncode({
        embeds = {
            {
                title = isTest and "Denzero: test message" or "Denzero: status",
                color = 0xF5B800,
                fields = fields,
                timestamp = DateTime.now():ToIsoDate(),
            },
        },
    })

    local ok, response = pcall(Executor.Request, {
        Url = url,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })

    if not ok then
        return false, tostring(response)
    end

    local status = type(response) == "table" and response.StatusCode or nil
    if status == 200 or status == 204 then
        return true, "Sent."
    end

    return false, "HTTP " .. tostring(status)
end

function MainLogic:RunWebhookLoop()
    while true do
        task.wait(FARM_CONFIG.WebhookCheckInterval)

        local settings = self.Settings
        if settings.WebhookEnabled and os.clock() - self.lastWebhook >= settings.WebhookInterval * 60 then
            self.lastWebhook = os.clock()

            local ok, info = self:SendWebhook(false)
            if not ok then
                self:WarnOnce("webhook:" .. info, "Webhook", info)
            end
        end
    end
end

------------------------------------------------------------------
-- Cleanup
------------------------------------------------------------------
function MainLogic:Destroy()
    if self.Remote then
        pcall(function()
            self.Remote:Destroy()
        end)
        self.Remote = nil
    end

    self:StopAll()

    for name, thread in self.threads do
        pcall(task.cancel, thread)
        self.threads[name] = nil
    end

    if self.afkConnection then
        self.afkConnection:Disconnect()
        self.afkConnection = nil
    end

    -- Undo every client-side visual change so nothing outlives the script
    if self.Settings.DisableRendering then
        self:SetDisableRendering(false)
    end
    if self.Settings.HideParticles then
        self:SetHideParticles(false)
    end
    if self.Settings.HideOtherPlayers then
        self:SetHideOtherPlayers(false)
    end
    if self.rejoinConnection then
        self.rejoinConnection:Disconnect()
        self.rejoinConnection = nil
    end

    local humanoid = self:GetHumanoid()
    if humanoid then
        if self.savedWalkSpeed then
            humanoid.WalkSpeed = self.savedWalkSpeed
        end
        if self.savedJumpPower then
            humanoid.JumpPower = self.savedJumpPower
        end
    end

    if self.StopSignal then
        self.StopSignal:Destroy()
        self.StopSignal = nil
    end

    self.UiItems = nil
end

return MainLogic
