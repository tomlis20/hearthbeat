-- Hearthbeat core: namespace, events, callbacks, module registry.
-- Everything else hangs off this. New health metrics (food, sleep, ...)
-- are modules registered through HB:RegisterModule and get a dashboard
-- page and a badge tile for free.

local ADDON, HB = ...
_G.Hearthbeat = HB

HB.name = ADDON
HB.version = "1.0.0"

---------------------------------------------------------------------------
-- Game events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local eventHandlers = {}

-- Registering an event this client build does not have would throw, so a
-- failed registration is reported and skipped rather than breaking load.
function HB:RegisterEvent(event, fn)
    if not eventHandlers[event] then
        local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
        if not ok then
            self:Debug("no such event on this client: " .. tostring(event))
            return false
        end
        eventHandlers[event] = {}
    end
    table.insert(eventHandlers[event], fn)
    return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = eventHandlers[event]
    if not list then return end
    for i = 1, #list do
        list[i](event, ...)
    end
end)

---------------------------------------------------------------------------
-- Internal callbacks (pub/sub between modules and UI)
---------------------------------------------------------------------------
local callbacks = {}

function HB:On(name, fn)
    callbacks[name] = callbacks[name] or {}
    table.insert(callbacks[name], fn)
end

function HB:Fire(name, ...)
    local list = callbacks[name]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], ...)
        if not ok then HB:Debug("callback " .. name .. ": " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- Modules
-- def = {
--   title = "Steps", icon = "Interface\\Icons\\...", order = 10,
--   color = {r, g, b},
--   OnEnable = function(self) end,                 -- after data is ready
--   CreatePage = function(self, parent) end,       -- dashboard page (frame)
--   CreateBadgeTile = function(self, parent) end,  -- small on-screen tile
-- }
---------------------------------------------------------------------------
HB.modules = {}
HB.moduleList = {}

function HB:RegisterModule(id, def)
    def.id = id
    def.order = def.order or 100
    self.modules[id] = def
    table.insert(self.moduleList, def)
    table.sort(self.moduleList, function(a, b) return a.order < b.order end)
    return def
end

function HB:GetModule(id)
    return self.modules[id]
end

---------------------------------------------------------------------------
-- Slash commands (modules can add their own sub-commands)
---------------------------------------------------------------------------
HB.commands = {}

function HB:RegisterCommand(name, help, fn)
    self.commands[name] = { help = help, fn = fn }
end

function HB:Print(msg)
    local prefix = "|cffff6b3dHearthbeat|r: "
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(prefix .. tostring(msg))
    else
        print(prefix .. tostring(msg))
    end
end

function HB:Debug(msg)
    if self.db and self.db.settings and self.db.settings.debug then
        self:Print("|cff888888" .. tostring(msg) .. "|r")
    end
end

SLASH_HEARTHBEAT1 = "/hb"
SLASH_HEARTHBEAT2 = "/hearthbeat"
SlashCmdList.HEARTHBEAT = function(input)
    input = (input or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, rest = input:match("^(%S*)%s*(.-)$")
    cmd = (cmd or ""):lower()
    if cmd == "" then
        HB:ToggleDashboard()
        return
    end
    local entry = HB.commands[cmd]
    if entry then
        entry.fn(rest)
        return
    end
    HB:Print("commands:")
    HB:Print("  /hb - open or close the dashboard")
    local names = {}
    for name in pairs(HB.commands) do table.insert(names, name) end
    table.sort(names)
    for _, name in ipairs(names) do
        HB:Print("  /hb " .. name .. " - " .. HB.commands[name].help)
    end
end

function Hearthbeat_OnCompartmentClick()
    HB:ToggleDashboard()
end

-- Filled in by UI/Dashboard.lua
function HB:ToggleDashboard() end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

-- Secret values (Forever's modern engine can hide some numbers in combat).
function HB.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) and true or false
end

-- Call a game API defensively: missing function or secret result -> nil.
--
-- Every return value is passed through, not just the first few. This used
-- to stop at four, which silently truncated the long signatures this
-- client uses - GetItemInfoInstant returns seven, so classID and
-- subClassID always arrived nil and every item-class check quietly failed.
-- Forwarding through a helper keeps embedded nils intact, which a table
-- would drop.
local function passThrough(ok, ...)
    if not ok then return nil end
    if HB.IsSecret((...)) then return nil end
    return ...
end

function HB.SafeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    return passThrough(pcall(fn, ...))
end

function HB.FormatNumber(n)
    n = math.floor((n or 0) + 0.5)
    local s = tostring(n)
    local neg = s:sub(1, 1) == "-"
    if neg then s = s:sub(2) end
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    out = out:gsub("^,", "")
    return (neg and "-" or "") .. out
end

function HB.FormatShort(n)
    n = n or 0
    if n >= 1000000 then return string.format("%.1fm", n / 1000000) end
    if n >= 10000 then return (string.format("%.1fk", n / 1000):gsub("%.0k", "k")) end
    return HB.FormatNumber(n)
end

function HB.FormatDuration(seconds)
    seconds = math.floor(seconds or 0)
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    if h > 0 then return string.format("%dh %02dm", h, m) end
    return string.format("%dm", m)
end
