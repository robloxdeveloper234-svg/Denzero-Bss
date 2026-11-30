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

local MainLogic = {
    Fields = {
        "Dandelion Field",
        "Mushroom Field",
        "Sunflower Field",
        "Clover Field",
        "Blueflower Field",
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
        -- ["Blueflower Field"] = Vector3.new(?, ?, ?), -- TODO: add position
    },
}

function MainLogic.new()
    local self = setmetatable({}, { __index = MainLogic })

    self.StopSignal = Signal.new()
    self.stopRequested = false
    self.digThread = nil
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

function MainLogic:Destroy()
    self:StopAll()

    if self.digThread then
        pcall(task.cancel, self.digThread)
        self.digThread = nil
    end

    if self.StopSignal then
        self.StopSignal:Destroy()
        self.StopSignal = nil
    end

    self.UiItems = nil
end

return MainLogic