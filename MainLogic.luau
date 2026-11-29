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

function MainLogic.init()
    -- Initialize any necessary logic or variables here
end

function MainLogic.Dig(State: boolean)
    local thread = nil

    if State then
        thread = task.spawn(function()
            while task.wait(0.1) do
                local Event = cloneref(game:GetService("ReplicatedStorage")).Events.ToolCollect
                Event:FireServer()
            end
        end)
    else
        if thread then
            task.cancel(thread)
        end
    end
end

function MainLogic:Destroy()
    -- Clean up any resources or connections here
end

return MainLogic