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

    FieldPositions = {
        Dandelion = Vector3.new(-32, 4, 222),
        Mushroom = Vector3.new(-90, 4, 113),
        Sunflower = Vector3.new(-212, 4, 182),
        Clover = Vector3.new(153, 34, 198),
    },
}


function MainLogic:ShouldStop(): boolean
    return self.stopRequested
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

function MainLogic.init(UiItems)
    local self = setmetatable({}, { __index = MainLogic })

    self.StopSignal = Signal.new()
    self.stopRequested = false
    self.digThread = nil
    self.UiItems = UiItems

    return self
end

function MainLogic:Dig(State: boolean)
    if State then
        if self.digThread then
            return
        end

        self.digThread = task.spawn(function()
            while true do
                while MainLogic:ShouldStop() do
                    task.wait(0.1)
                end

                task.wait(0.1)
                if not MainLogic:ShouldStop() then
                    local Event = game:GetService("ReplicatedStorage").Events.ToolCollect
                    Event:FireServer()
                end
            end
        end)
    elseif self.digThread then
        task.cancel(self.digThread)
        self.digThread = nil
    end
end

function MainLogic:GetHive()
    for _, v in workspace.Honeycombs:GetChildren() do
        if v.Owner.Value == game:GetService("Players").LocalPlayer then
            return v
        end
    end
end

function MainLogic:Destroy()
    MainLogic:StopAll()
    if self.digThread then
        task.cancel(self.digThread)
        self.digThread = nil
    end
end

return MainLogic