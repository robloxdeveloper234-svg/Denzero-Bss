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
}

local digThread: thread? = nil

local StopSignal = Signal.new()
local stopRequested = false

function MainLogic.ShouldStop(): boolean
    return stopRequested
end

function MainLogic.StopAll()
    if stopRequested then
        return
    end

    stopRequested = true
    StopSignal:Fire()
end

function MainLogic.init()

end

function MainLogic.Dig(State: boolean)
    if State then
        if stopRequested or digThread then
            return
        end

        digThread = task.spawn(function()
            while not MainLogic.ShouldStop() do
                task.wait(0.1)
                if MainLogic.ShouldStop() then
                    break
                end

                local Event = game:GetService("ReplicatedStorage").Events.ToolCollect
                Event:FireServer()
            end

            digThread = nil
        end)
    elseif digThread then
        task.cancel(digThread)
        digThread = nil
    end
end

function MainLogic:Destroy()
    MainLogic.StopAll()
    StopSignal = nil
end

return MainLogic