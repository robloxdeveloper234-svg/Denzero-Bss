local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local VirtualUser = game:GetService("VirtualUser")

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
end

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
        PlayerActives = "PlayerActivesCommand", -- PlayerActives.ClientRegisterUse: ({ Name = activeName })
        RetrievePlayerStats = "RetrievePlayerStats", -- RemoteFunction, returns the server's copy of the stats
    },

    HoneyArgument = "ToggleHoneyMaking",

    -- The game's LocalScripts run at identity 2. Game modules that require() other modules
    -- refuse when called from the executor's identity, so those calls are made at this one.
    GameIdentity = 2,

    -- UNKNOWN on this build: no client code contains the sprinkler's active name, and the
    -- account used for verification owns no sprinkler. Capture it with a remote spy on
    -- PlayerActivesCommand while placing a sprinkler by hand, then set it here.
    SprinklerActiveName = nil,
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
    ConvertStallTimeout = 15, -- give up when pollen stops dropping for this long
    ConvertPollDelay = 0.5,
    ConvertServerCheckInterval = 2, -- the client animates CoreStats.Pollen, so a 0 is confirmed with the server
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
        CustomWalkSpeed = false,
        WalkSpeed = 30,
        CustomJumpPower = false,
        JumpPower = 50,
        TweenSpeed = 50,
        AntiAfk = false,
        WebhookEnabled = false,
        WebhookUrl = "",
        WebhookInterval = 10,
    }
end

-- Settings that may legitimately be nil ("unset") and so never appear in DefaultSettings
local NULLABLE_SETTINGS = {
    Field = true,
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
    self.warnedOnce = {}

    self.savedWalkSpeed = nil
    self.savedJumpPower = nil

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

function MainLogic:SetTask(text: string)
    self.task = text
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

-- Snake sweep across the field so the whole area gets covered
function MainLogic:BuildFieldWaypoints(fieldName: string): { Vector3 }?
    local zone = self:GetFieldPart(fieldName)
    if not zone then
        return nil
    end

    local surfaceY = GetTopSurface(zone).Y
    local spanX = math.max(zone.Size.X / 2 - FARM_CONFIG.EdgePadding, 1) * 2
    local spanZ = math.max(zone.Size.Z / 2 - FARM_CONFIG.EdgePadding, 1) * 2

    local columns = math.max(1, math.ceil(spanX / FARM_CONFIG.RoamStep))
    local rows = math.max(1, math.ceil(spanZ / FARM_CONFIG.RoamStep))

    local waypoints = {}

    for column = 0, columns do
        local x = -(spanX / 2) + (column * spanX / columns)

        for row = 0, rows do
            local travelled = row * spanZ / rows

            -- Reverse every other column so the path never jumps across the field
            local z = if column % 2 == 0 then -(spanZ / 2) + travelled else (spanZ / 2) - travelled

            local world = zone.CFrame:PointToWorldSpace(Vector3.new(x, 0, z))
            table.insert(waypoints, Vector3.new(world.X, surfaceY, world.Z))
        end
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

    if self.Settings.CollectTokens and self:CollectNearestToken(zone, FARM_CONFIG.TokenRadius) then
        return
    end

    if self.farmWaypoints == nil or self.farmField ~= fieldName then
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
        self.farmWaypointIndex = nearest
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

function MainLogic:ConvertHoney(): boolean
    local standAt = self:GetHiveStandPosition()
    if not standAt then
        self:WarnOnce("nohive", "Convert", "No hive found. Claim a hive first.")
        return false
    end

    if not self:TweenTo(standAt) then
        return false
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    local remote = GetEvent(GAME.Remotes.HiveCommand)
    if not remote then
        self:WarnOnce("nohivecommand", "Convert", GAME.Remotes.HiveCommand .. " remote is missing.")
        return false
    end

    local lastPollen = self:GetPollen()
    if lastPollen <= 0 then
        return true
    end

    pcall(function()
        remote:FireServer(GAME.HoneyArgument)
    end)

    local lastProgress = os.clock()
    local retried = false
    local nextServerCheck = 0

    while true do
        if self:ShouldStop() or not self:GetHumanoid() then
            return false
        end

        task.wait(FARM_CONFIG.ConvertPollDelay)

        local pollen = self:GetPollen()

        -- The game animates CoreStats.Pollen down while converting, so a 0 there can be
        -- cosmetic. Only the server's copy decides that the backpack is really empty.
        if pollen <= 0 then
            if os.clock() < nextServerCheck then
                continue
            end

            nextServerCheck = os.clock() + FARM_CONFIG.ConvertServerCheckInterval

            local server = self:GetServerStats()
            local serverPollen = server and tonumber(server.Pollen)
            if serverPollen == nil or serverPollen <= 0 then
                return true
            end

            pollen = serverPollen
        end

        if pollen < lastPollen then
            lastPollen = pollen
            lastProgress = os.clock()
        elseif os.clock() - lastProgress > FARM_CONFIG.ConvertStallTimeout then
            -- ToggleHoneyMaking is a toggle: retry once in case the first press didn't start it
            if retried then
                self:Notify("Convert", "Honey conversion stalled.")
                return false
            end

            retried = true
            lastProgress = os.clock()
            pcall(function()
                remote:FireServer(GAME.HoneyArgument)
            end)
        end

        -- Leaving the pad stops conversion, so hold position
        local root = self:GetRoot()
        if root and (root.Position - standAt).Magnitude > 8 then
            self:TweenTo(standAt)
        end
    end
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
-- Planters
------------------------------------------------------------------
-- LocalPlanters keeps every loaded planter in a table that PromptCollect closes over
function MainLogic:GetPlanterTable(): { [any]: any }?
    if not Executor.GetUpvalues then
        return nil
    end

    if not self.localPlanters then
        self.localPlanters = SafeRequire(ReplicatedStorage:FindFirstChild("LocalPlanters"))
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

function MainLogic:NextReadyPlanter(): (any, { [string]: any }?)
    local planters = self:GetPlanterTable()
    if not planters then
        return nil, nil
    end

    local threshold = self.Settings.PlanterGrowth / 100

    for id, planter in planters do
        if type(planter) == "table"
            and planter.IsMine == true
            and planter.Active
            and not planter.Collected
            and type(planter.GrowthPercent) == "number"
            and planter.GrowthPercent >= threshold
            and typeof(planter.Pos) == "Vector3"
            and os.clock() >= (self.planterRetryAt[id] or 0)
        then
            return id, planter
        end
    end

    return nil, nil
end

function MainLogic:CollectPlanter(id: any, planter: { [string]: any })
    self.planterRetryAt[id] = os.clock() + FARM_CONFIG.PlanterRetryCooldown

    local remote = GetEvent(GAME.Remotes.PlanterCollect)
    if not remote then
        return
    end

    if not self:GoTo(planter.Pos) then
        return
    end

    task.wait(FARM_CONFIG.ActivateSettleDelay)

    pcall(function()
        remote:FireServer(id)
    end)

    -- Same bookkeeping LocalPlanters.PromptCollect does before firing
    planter.Collected = true

    if self.Settings.CollectTokens then
        local deadline = os.clock() + 4
        repeat
            local picked = self:CollectNearestToken(nil, 25)
            task.wait()
        until not picked or os.clock() >= deadline
    end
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

function MainLogic:NextReadySpawner(): BasePart?
    local spawners = workspace:FindFirstChild("MonsterSpawners")
    local stats = self:GetStats()
    local root = self:GetRoot()
    if not spawners or not stats or not root or IsEmptySet(self.Settings.Mobs) then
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
            and self.Settings.Mobs[monsterType.Value]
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

-- Bees fight on their own; the player only has to be there and stay out of reach
function MainLogic:FightSpawner(spawner: BasePart)
    self.mobRetryAt[spawner.Name] = os.clock() + FARM_CONFIG.MobRetryCooldown

    if not self:GoTo(spawner.Position) then
        return
    end

    local deadline = os.clock() + self.Settings.MobFightTimeout
    local spawnDeadline = os.clock() + FARM_CONFIG.MobSpawnWait
    local seenMob = false
    local sidestep = 1 -- which way to turn when terrain blocks the retreat direction

    while os.clock() < deadline and not self:ShouldStop() and self.Settings.AutoMobs do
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
-- Scheduler: one job drives the character at a time
------------------------------------------------------------------
function MainLogic:IsFarmingEnabled(): boolean
    local settings = self.Settings
    return settings.AutoFarm or settings.FarmSprouts or settings.FarmPuffshrooms
end

function MainLogic:RunNextJob(): boolean
    local settings = self.Settings

    if self:IsFarmingEnabled() and self:IsBackpackFull() then
        self:SetTask("Converting honey")
        if not self:ConvertHoney() then
            task.wait(FARM_CONFIG.IdleDelay)
        end
        return true
    end

    if settings.AutoToys then
        local toy = self:NextReadyToy()
        if toy then
            self:SetTask("Using " .. toy.Name)
            self:UseToy(toy)
            return true
        end
    end

    if settings.AutoPlanters then
        local id, planter = self:NextReadyPlanter()
        if id ~= nil and planter then
            self:SetTask(("Collecting %s planter"):format(tostring(planter.Type)))
            self:CollectPlanter(id, planter)
            return true
        end
    end

    if settings.AutoMobs then
        local spawner = self:NextReadySpawner()
        if spawner then
            self:SetTask("Fighting at " .. spawner.Name)
            self:FightSpawner(spawner)
            return true
        end
    end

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
            self.currentEvent = { Target = target, Zone = zone, Sweep = settings.CollectTokens }
            self:SetTask("Puffshroom in " .. tostring(fieldName))
            self:EventStep(target, zone)
            return true
        end
    end

    if settings.FarmSprouts then
        local target, fieldName, zone = self:FindEventTarget(workspace:FindFirstChild("Sprouts"), settings.SproutFields, nil)

        if target then
            self.currentEvent = { Target = target, Zone = zone, Sweep = settings.CollectSproutTokens }
            self:SetTask("Sprout in " .. tostring(fieldName))
            self:EventStep(target, zone)
            return true
        end
    end

    if settings.AutoFarm then
        if not settings.Field then
            self:SetTask("AutoFarm: pick a field")
            task.wait(FARM_CONFIG.IdleDelay)
            return true
        end

        self:SetTask("Farming " .. settings.Field)
        self:FarmStep(settings.Field)
        return true
    end

    return false
end

function MainLogic:RunScheduler()
    while true do
        self.digWhileFarming = false

        if self:ShouldStop() then
            self:SetTask("Stopped")
            task.wait(FARM_CONFIG.SchedulerIdle)
        elseif not self:GetRoot() or not self:GetHumanoid() then
            self:SetTask("Waiting for character")
            task.wait(FARM_CONFIG.SchedulerIdle)
        elseif not self:RunNextJob() then
            self:SetTask("Idle")
            task.wait(FARM_CONFIG.SchedulerIdle)
        end

        -- A job can return without yielding (already at its waypoint, character just died),
        -- so every pass yields at least one frame. Without this the client can freeze.
        task.wait()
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

            pcall(function()
                paragraph:SetDesc(table.concat(lines, "\n"))
            end)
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
    self:StopAll()

    for name, thread in self.threads do
        pcall(task.cancel, thread)
        self.threads[name] = nil
    end

    if self.afkConnection then
        self.afkConnection:Disconnect()
        self.afkConnection = nil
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
