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

function MainLogic.init()
    
end



function MainLogic.Dig(State: boolean)
    if State then
        if digThread then
            return
        end

        digThread = task.spawn(function()
            while true do
                task.wait(0.1)
                local Event = game:GetService("ReplicatedStorage").Events.ToolCollect
                Event:FireServer()
            end
        end)
    elseif digThread then
        task.cancel(digThread)
        digThread = nil
    end
end

function MainLogic:Destroy()
    
end

return MainLogic