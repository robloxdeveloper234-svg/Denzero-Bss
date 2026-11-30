local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Minimal signal so there's no external dependency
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

-- Tuning for the auto farm. Bump StepDelay up if the server starts rubber-banding you.
local FARM_CONFIG = {
    HopHeight = 3.5, -- studs above the field surface to hover at
    RoamStep = 8, -- spacing between sweep waypoints
    EdgePadding = 4, -- keep this far inside the field border
    StepDelay = 0.12, -- seconds between waypoints
    IdleDelay = 1, -- seconds to wait when the farm cannot run yet
    FallbackFieldSize = 60, -- assumed field size when only FieldPositions is known
    FullThreshold = 0.99, -- fraction of capacity that counts as full
    HiveOffset = Vector3.new(0, 4, 0),
    HiveSettleDelay = 0.35,
    HiveCommandRemote = "PlayerHiveCommand",
    ConvertTimeout = 45, -- give up on a conversion after this long
    ConvertPollDelay = 0.25,
    ConvertedPollen = 0, -- pollen at or below this means the conversion finished
}

local function GetEvent(name: string): RemoteEvent?
    local events = ReplicatedStorage:FindFirstChild("Events")
    if not events then
        return nil
    end

    local event = events:FindFirstChild(name)
    if event and event:IsA("RemoteEvent") then
        return event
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

local MainLogic = {
    Fields = {
        "Dandelion Field",
        "Mushroom Field",
        "Sunflower Field",
        "Clover Field",
        "Blue Flower Field",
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

    Quests = {
        "Black Bear",
        "Brown Bear",
        "Polar Bear",
        "Mother Bear",
        "Science Bear",
        "Spirit Bear",
        "Riley Bee",
        "Bucko Bee",
    },

    Planters = {
        "Plastic Planter",
        "Candy Planter",
        "Red Clay Planter",
        "Blue Clay Planter",
    },

    -- Keys now match the names in Fields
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
    self.digThread = nil
    self.farmThread = nil
    self.selectedField = nil
    self.farmField = nil
    self.farmWaypoints = nil
    self.farmWaypointIndex = 1
    self.UiItems = nil

    return self
end

function MainLogic:Init(UiItems)
    self.UiItems = UiItems
end

function MainLogic:ShouldStop(): boolean
    return self.stopRequested == true
end

function MainLogic:StopAll()
    if self.stopRequested then
        return
    end

    self.stopRequested = true
    self.StopSignal:Fire()
end

function MainLogic:ResumeAll()
    self.stopRequested = false
end

function MainLogic:Dig(state: boolean)
    if state then
        -- Allow restarting if the old thread crashed
        if self.digThread and coroutine.status(self.digThread) ~= "dead" then
            return
        end

        self.digThread = task.spawn(function()
            local event = ReplicatedStorage:WaitForChild("Events"):WaitForChild("ToolCollect")

            while true do
                if self:ShouldStop() then
                    task.wait(0.1)
                else
                    event:FireServer()
                    task.wait(0.1)
                end
            end
        end)
    elseif self.digThread then
        pcall(task.cancel, self.digThread)
        self.digThread = nil
    end
end

function MainLogic:GetHive()
    local honeycombs = workspace:FindFirstChild("Honeycombs")
    if not honeycombs then
        return nil
    end

    local localPlayer = Players.LocalPlayer

    for _, hive in honeycombs:GetChildren() do
        local owner = hive:FindFirstChild("Owner")
        if owner and owner.Value == localPlayer then
            return hive
        end
    end

    return nil
end

------------------------------------------------------------------
-- Auto Farm helpers
------------------------------------------------------------------

function MainLogic:GetCharacter()
    local localPlayer = Players.LocalPlayer
    local character = localPlayer and localPlayer.Character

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

function MainLogic:Teleport(position: Vector3): boolean
    local root = self:GetRoot()
    if not root then
        return false
    end

    local ok = pcall(function()
        root.CFrame = CFrame.new(position)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)

    return ok
end

-- Pollen / Capacity live under the local player CoreStats folder
function MainLogic:GetPollen(): (number, number)
    local localPlayer = Players.LocalPlayer
    local coreStats = localPlayer and localPlayer:FindFirstChild("CoreStats")

    if not coreStats then
        return 0, 0
    end

    local pollen = coreStats:FindFirstChild("Pollen")
    local capacity = coreStats:FindFirstChild("Capacity")

    return (pollen and pollen.Value) or 0, (capacity and capacity.Value) or 0
end

function MainLogic:IsBackpackFull(): boolean
    local pollen, capacity = self:GetPollen()

    if capacity <= 0 then
        return false
    end

    return pollen >= capacity * FARM_CONFIG.FullThreshold
end

function MainLogic:IsDigging(): boolean
    return self.digThread ~= nil and coroutine.status(self.digThread) ~= "dead"
end

function MainLogic:FireToolCollect(): boolean
    local remote = GetEvent("ToolCollect")
    if not remote then
        return false
    end

    return pcall(function()
        remote:FireServer()
    end)
end

-- Field parts carry their real position AND size, so prefer them over FieldPositions
function MainLogic:GetFieldPart(fieldName: string): BasePart?
    local zones = workspace:FindFirstChild("FlowerZones")
    if not zones then
        return nil
    end

    local exact = zones:FindFirstChild(fieldName)
    if exact and exact:IsA("BasePart") then
        return exact
    end

    -- Zone names do not always match the dropdown spelling, so compare with
    -- case and spaces ignored ("Blueflower Field" vs the real "Blue Flower Field")
    local function Normalize(text: string): string
        return (text:lower():gsub("%s+", ""))
    end

    local needle = Normalize(fieldName)

    for _, zone in zones:GetChildren() do
        if zone:IsA("BasePart") and Normalize(zone.Name) == needle then
            return zone
        end
    end

    -- Last resort: match on the name without its "Field" suffix
    local shortNeedle = Normalize((fieldName:gsub("%s*Field$", "")))

    if shortNeedle ~= "" then
        for _, zone in zones:GetChildren() do
            if zone:IsA("BasePart") and Normalize(zone.Name):find(shortNeedle, 1, true) then
                return zone
            end
        end
    end

    return nil
end

-- Snake sweep across the field so the whole area gets covered
function MainLogic:BuildFieldWaypoints(fieldName: string): { Vector3 }?
    local center, sizeX, sizeZ, surfaceY

    local part = self:GetFieldPart(fieldName)

    local known = MainLogic.FieldPositions[fieldName]

    if part then
        center = part.Position
        sizeX = part.Size.X
        sizeZ = part.Size.Z
        -- A hand-checked height beats the zone volume, which can sit well above the ground
        surfaceY = known and known.Y or (part.Position.Y - (part.Size.Y / 2))
    else
        if not known then
            return nil
        end

        center = known
        sizeX = FARM_CONFIG.FallbackFieldSize
        sizeZ = FARM_CONFIG.FallbackFieldSize
        surfaceY = known.Y
    end

    local y = surfaceY + FARM_CONFIG.HopHeight
    local spanX = math.max((sizeX / 2) - FARM_CONFIG.EdgePadding, 1) * 2
    local spanZ = math.max((sizeZ / 2) - FARM_CONFIG.EdgePadding, 1) * 2

    local columns = math.max(1, math.ceil(spanX / FARM_CONFIG.RoamStep))
    local rows = math.max(1, math.ceil(spanZ / FARM_CONFIG.RoamStep))

    local waypoints = {}

    for column = 0, columns do
        local x = -(spanX / 2) + (column * spanX / columns)

        for row = 0, rows do
            local travelled = row * spanZ / rows

            -- Reverse every other column so the path never jumps across the field
            local z = if column % 2 == 0 then -(spanZ / 2) + travelled else (spanZ / 2) - travelled

            table.insert(waypoints, Vector3.new(center.X + x, y, center.Z + z))
        end
    end

    return waypoints
end

function MainLogic:SelectField(selected: any)
    local fieldName = selected

    -- A multi-select dropdown hands back a table
    if type(fieldName) == "table" then
        fieldName = fieldName[1]
    end

    if type(fieldName) ~= "string" or fieldName == "" then
        self.selectedField = nil
        self.farmWaypoints = nil
        self.farmField = nil
        self.farmWaypointIndex = 1
        return
    end

    self.selectedField = fieldName

    -- Dropped so the farm loop rebuilds the route for the new field
    self.farmWaypoints = nil
    self.farmField = nil
    self.farmWaypointIndex = 1
end

function MainLogic:ConvertHoney(): boolean
    local hive = self:GetHive()
    if not hive then
        warn("[Denzero] AutoFarm: no hive found, claim one first")
        return false
    end

    local hivePosition = GetWorldPosition(hive)
    if not hivePosition then
        warn("[Denzero] AutoFarm: could not resolve the hive position")
        return false
    end

    local standAt = hivePosition + FARM_CONFIG.HiveOffset

    self:Teleport(standAt)
    task.wait(FARM_CONFIG.HiveSettleDelay)

    local command = GetEvent(FARM_CONFIG.HiveCommandRemote)
    if not command then
        warn(("[Denzero] AutoFarm: %s remote missing, cannot convert"):format(FARM_CONFIG.HiveCommandRemote))
        return false
    end

    pcall(function()
        command:FireServer("ToggleHoneyMaking")
    end)

    local deadline = os.clock() + FARM_CONFIG.ConvertTimeout

    while os.clock() < deadline do
        if self:ShouldStop() then
            return false
        end

        local pollen = self:GetPollen()
        if pollen <= FARM_CONFIG.ConvertedPollen then
            return true
        end

        -- Walking off the hive cancels the conversion, so hold position
        self:Teleport(standAt)
        task.wait(FARM_CONFIG.ConvertPollDelay)
    end

    warn("[Denzero] AutoFarm: honey conversion timed out")
    return false
end

function MainLogic:Farm(state: boolean)
    if state then
        -- Allow restarting if the old thread crashed
        if self.farmThread and coroutine.status(self.farmThread) ~= "dead" then
            return
        end

        self.farmThread = task.spawn(function()
            while true do
                if self:ShouldStop() then
                    task.wait(0.1)
                    continue
                end

                local fieldName = self.selectedField
                if not fieldName then
                    warn("[Denzero] AutoFarm: pick a field first")
                    task.wait(FARM_CONFIG.IdleDelay)
                    continue
                end

                -- Respawning or dead: wait it out instead of warning every frame
                if not self:GetRoot() then
                    task.wait(FARM_CONFIG.IdleDelay)
                    continue
                end

                if self:IsBackpackFull() then
                    -- Back off on failure (no hive, missing remote) instead of spinning
                    if not self:ConvertHoney() then
                        task.wait(FARM_CONFIG.IdleDelay)
                    end

                    continue
                end

                if self.farmWaypoints == nil or self.farmField ~= fieldName then
                    local built = self:BuildFieldWaypoints(fieldName)

                    if not built or #built == 0 then
                        warn(("[Denzero] AutoFarm: no position known for %s"):format(fieldName))
                        task.wait(FARM_CONFIG.IdleDelay)
                        continue
                    end

                    self.farmWaypoints = built
                    self.farmField = fieldName
                    self.farmWaypointIndex = 1
                end

                local waypoints = self.farmWaypoints
                local index = self.farmWaypointIndex or 1

                if index > #waypoints then
                    index = 1
                end

                self:Teleport(waypoints[index])
                self.farmWaypointIndex = index + 1

                -- AutoDig already spams ToolCollect, so do not double up on it
                if not self:IsDigging() then
                    self:FireToolCollect()
                end

                task.wait(FARM_CONFIG.StepDelay)
            end
        end)
    elseif self.farmThread then
        pcall(task.cancel, self.farmThread)
        self.farmThread = nil
    end
end

function MainLogic:Destroy()
    self:StopAll()

    if self.digThread then
        pcall(task.cancel, self.digThread)
        self.digThread = nil
    end

    if self.farmThread then
        pcall(task.cancel, self.farmThread)
        self.farmThread = nil
    end

    if self.StopSignal then
        self.StopSignal:Destroy()
        self.StopSignal = nil
    end

    self.UiItems = nil
end

return MainLogic