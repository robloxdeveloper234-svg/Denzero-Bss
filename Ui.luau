print("[Denzero UI] Module started")

local Ui = {Functions = {}}
print("[Denzero UI] Ui table created")

local env = getgenv()
print("[Denzero UI] getgenv retrieved")

print("[Denzero UI] Loading MainLogic...")
local MainLogic = loadstring(game:HttpGet("https://raw.githubusercontent.com/robloxdeveloper234-svg/Denzero-Bss/refs/heads/main/MainLogic.luau"))()
print("[Denzero UI] MainLogic loaded:", MainLogic)

print("[Denzero UI] Loading WindUI...")
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
print("[Denzero UI] WindUI loaded:", WindUI)

function Ui.Functions.CreateWindow()
    print("[Denzero UI] CreateWindow called")

    print("[Denzero UI] Calling WindUI:CreateWindow...")
    local Window = WindUI:CreateWindow({
        Title = "Denzero",
        Author = "By Anonymous Dev",
    -- KeySystem = {
    --     Title = "Access Required",
    --     Note = "Get your key at discord.gg/example",
    --     KeyValidator = function(key)
    --         local validKeys = {"key1", "key2", "key3"}
    --         return table.find(validKeys, key) ~= nil
    --     end,
    --     SaveKey = true,
    --     Thumbnail = {
    --         Image = "rbxassetid://1234567890",
    --         Title = "Premium Member",
    --     }
    -- }
    })

    print("[Denzero UI] WindUI:CreateWindow returned:", Window)

    print("[Denzero UI] Saving Window reference...")
    env.__Denzero.UI.Window = Window
    print("[Denzero UI] Window reference saved")

    print("[Denzero UI] Creating Home tab...")
    local HomeTab = Window:Tab({
        Title = "Home",
        Desc = "Main tab of the script",
        Icon = "Lucide:house",
    })
    print("[Denzero UI] Home tab created:", HomeTab)

    print("[Denzero UI] Creating Stop Everything toggle...")
    HomeTab:Toggle({
        Title = "Stop Everything",
        Callback = function(state)
            print("[Denzero UI] Stop Everything toggle callback fired")
            print("[Denzero UI] Toggle state:", state)

            --MainLogic.Toggle(State)
        end
    })
    print("[Denzero UI] Stop Everything toggle created")

    print("[Denzero UI] CreateWindow finished")
end

function Ui.Functions.Notify(Table: {})
    print("[Denzero UI] Notify called")
    print("[Denzero UI] Notification table:", Table)

    print("[Denzero UI] Calling WindUI:Notify...")
    WindUI:Notify(Table)
    print("[Denzero UI] WindUI:Notify completed")
end

print("[Denzero UI] Returning Ui module")
return Ui