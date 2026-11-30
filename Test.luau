local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

local Window = WindUI:CreateWindow({
    Title = "Denzero",
    Author = "By Anonymous Dev",
    ToggleKey = Enum.KeyCode.RightControl,
-- KeySystem = {
--     Title = "Access Required",
--    Note = "Get your key at discord.gg/example",
--      
--    KeyValidator = function(key) -- your key validation logic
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

local HomeTab = Window:Tab({
    Title = "Home",
    Desc = "Main tab of the script",
    Icon = "lucide:house",
    ShowTabTitle = true,
})

local Section = HomeTab:Section({
    Title = "General Settings"
})
 
Section:Button({ Title = "Button in Section" })
Section:Toggle({ Title = "Toggle in Section" })