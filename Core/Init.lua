-- Hearthbeat boot sequence. Loaded last.

local ADDON, HB = ...

HB:RegisterEvent("ADDON_LOADED", function(_, name)
    if name ~= ADDON then return end
    HB:InitDB()
end)

HB:RegisterEvent("PLAYER_LOGIN", function()
    if not HB.db then HB:InitDB() end
    HB:InitCharacter()
    HB:ApplyGoalDefaults()
    for _, mod in ipairs(HB.moduleList) do
        if mod.OnEnable then
            local ok, err = pcall(mod.OnEnable, mod)
            if not ok then HB:Print("module " .. mod.id .. " failed: " .. tostring(err)) end
        end
    end
    HB.Badge:Create()
    HB:Fire("READY")
end)
