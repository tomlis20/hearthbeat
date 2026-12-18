-- A small mock of the WoW client API, enough to load Hearthbeat headlessly
-- and drive it. Unknown widget methods raise rather than silently passing,
-- so anything the add-on relies on has to be declared here - that is the
-- point: the mock is a record of the API surface actually used.

local M = {}

-- Widget keys the add-on read that this mock does not implement. Not a
-- failure - real widgets return nil too - but worth printing.
M.unknown = {}

local function noop() end

---------------------------------------------------------------------------
-- Textures and font strings
---------------------------------------------------------------------------
local function newRegion(kind, parent)
    local r = {
        __kind = kind, __parent = parent,
        __shown = true, __text = "", __points = {},
        __w = 0, __h = 0,
    }
    local methods = {
        SetAllPoints = noop, SetPoint = function(self) end, ClearAllPoints = noop,
        SetColorTexture = noop, SetTexCoord = noop,
        -- Real textures remember their file and report it back; Ring.lua
        -- uses that to notice missing art and fall back to flat colour.
        SetTexture = function(self, path) self.__tex = path end,
        GetTexture = function(self) return self.__tex end,
        -- Atlases: the title bar tiles one, and falls back to a flat
        -- colour if the client has not got it.
        SetAtlas = function(self, name) self.__atlas = name end,
        GetAtlas = function(self) return self.__atlas end,
        SetHorizTile = noop, SetVertTile = noop,
        SetDesaturated = noop, SetAlpha = noop, SetRotation = noop,
        SetVertexColor = noop, SetBlendMode = noop, SetDrawLayer = noop,
        SetSize = function(self, w, h) self.__w, self.__h = w or 0, h or 0 end,
        SetWidth = function(self, w) self.__w = w or 0 end,
        SetHeight = function(self, h) self.__h = h or 0 end,
        GetWidth = function(self) return self.__w end,
        GetHeight = function(self) return self.__h end,
        Show = function(self) self.__shown = true end,
        Hide = function(self) self.__shown = false end,
        SetShown = function(self, v) self.__shown = v and true or false end,
        IsShown = function(self) return self.__shown end,
        -- Font string only
        SetText = function(self, t) self.__text = (t == nil) and "" or tostring(t) end,
        GetText = function(self) return self.__text end,
        SetTextColor = noop, SetJustifyH = noop, SetJustifyV = noop,
        SetWordWrap = noop, SetFont = noop, SetFontHeight = noop,
        SetFormattedText = noop, SetNonSpaceWrap = noop, SetMaxLines = noop,
        GetFont = function() return "Fonts\\FRIZQT__.TTF", 12, "" end,
        GetStringWidth = function(self) return #(self.__text or "") * 6 end,
        GetStringHeight = function() return 12 end,
    }
    return setmetatable(r, {
        __index = function(_, key)
            local m = methods[key]
            if m then return m end
            M.unknown[kind .. ":" .. tostring(key)] = true
            return nil
        end,
    })
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
M.frames = {}

local frameMethods = {}

local function newFrame(frameType, name, parent)
    local f = {
        __type = frameType, __name = name, __parent = parent,
        __scripts = {}, __events = {}, __shown = false,
        __w = 100, __h = 100, __children = {}, __regions = {},
    }
    local mt = {
        __index = function(_, key)
            local m = frameMethods[key]
            if m then return m end
            -- Unknown keys read as nil, exactly as a real widget does, so
            -- existence checks still work. Calling one still errors, which
            -- is the same failure the real client would give.
            M.unknown[tostring(frameType) .. ":" .. tostring(key)] = true
            return nil
        end,
    }
    setmetatable(f, mt)
    table.insert(M.frames, f)
    return f
end

local function fireSize(self)
    local s = self.__scripts.OnSizeChanged
    if s then s(self, self.__w, self.__h) end
end

frameMethods = {
    -- geometry
    SetSize = function(self, w, h) self.__w, self.__h = w or 0, h or 0; fireSize(self) end,
    SetWidth = function(self, w) self.__w = w or 0; fireSize(self) end,
    SetHeight = function(self, h) self.__h = h or 0; fireSize(self) end,
    GetWidth = function(self) return self.__w end,
    GetHeight = function(self) return self.__h end,
    GetSize = function(self) return self.__w, self.__h end,
    SetPoint = noop, SetAllPoints = noop, ClearAllPoints = noop,
    GetPoint = function(self) return "CENTER", self.__parent, "CENTER", 0, 0 end,
    GetNumPoints = function() return 1 end,
    SetScale = noop, GetScale = function() return 1 end,
    GetEffectiveScale = function() return 1 end,
    SetClampedToScreen = noop, SetMovable = noop, SetResizable = noop,
    SetResizeBounds = noop, SetMinResize = noop, SetMaxResize = noop,
    SetFrameStrata = noop, SetFrameLevel = noop, SetToplevel = noop,
    StartMoving = noop, StopMovingOrSizing = noop, StartSizing = noop,
    SetUserPlaced = noop, SetDontSavePosition = noop,

    -- visibility
    Show = function(self)
        self.__shown = true
        local s = self.__scripts.OnShow
        if s then s(self) end
    end,
    Hide = function(self)
        self.__shown = false
        local s = self.__scripts.OnHide
        if s then s(self) end
    end,
    SetShown = function(self, v) if v then self:Show() else self:Hide() end end,
    IsShown = function(self) return self.__shown end,
    IsVisible = function(self) return self.__shown end,
    SetAlpha = noop, GetAlpha = function() return 1 end,

    -- input
    EnableMouse = noop, EnableMouseWheel = noop, EnableKeyboard = noop,
    RegisterForDrag = noop, RegisterForClicks = noop, SetHitRectInsets = noop,
    SetPropagateKeyboardInput = noop, SetButtonState = noop,

    -- children
    CreateTexture = function(self)
        local t = newRegion("texture", self)
        table.insert(self.__regions, t)
        return t
    end,
    CreateFontString = function(self)
        local fs = newRegion("fontstring", self)
        table.insert(self.__regions, fs)
        return fs
    end,
    CreateLine = function(self) return newRegion("line", self) end,

    -- scripts
    SetScript = function(self, which, fn) self.__scripts[which] = fn end,
    GetScript = function(self, which) return self.__scripts[which] end,
    HookScript = function(self, which, fn)
        local prev = self.__scripts[which]
        self.__scripts[which] = function(...)
            if prev then prev(...) end
            fn(...)
        end
    end,

    -- events
    RegisterEvent = function(self, event)
        if type(event) ~= "string" then error("RegisterEvent: bad event", 2) end
        if M.KNOWN_EVENTS and not M.KNOWN_EVENTS[event] then
            error("RegisterEvent: unknown event " .. event, 2)
        end
        self.__events[event] = true
    end,
    UnregisterEvent = function(self, event) self.__events[event] = nil end,
    UnregisterAllEvents = function(self) self.__events = {} end,
    RegisterAllEvents = noop,
    IsEventRegistered = function(self, e) return self.__events[e] and true or false end,

    SetID = noop, GetID = function() return 0 end,
    GetName = function(self) return self.__name end,
    GetParent = function(self) return self.__parent end,
    GetObjectType = function(self) return self.__type end,
    SetBackdrop = noop, SetBackdropColor = noop, SetBackdropBorderColor = noop,
}

-- Cooldown frames: the rings draw their filled arc as a paused swipe, so
-- the themed path is exercised instead of the sprite fallback.
frameMethods.SetCooldown = function(self, start, duration)
    self.__cdStart, self.__cdDuration = start, duration
end
frameMethods.SetCooldownDuration = noop
frameMethods.Pause = function(self) self.__cdPaused = true end
frameMethods.Resume = function(self) self.__cdPaused = false end
frameMethods.IsPaused = function(self) return self.__cdPaused == true end
frameMethods.SetSwipeTexture = function(self, path) self.__swipe = path end
frameMethods.SetSwipeColor = function(self, r, g, b, a)
    self.__swipeColor = { r, g, b, a }
end
frameMethods.SetDrawSwipe = noop
frameMethods.SetDrawEdge = noop
frameMethods.SetDrawBling = noop
frameMethods.SetHideCountdownNumbers = noop
frameMethods.SetReverse = noop

---------------------------------------------------------------------------
-- Install globals
---------------------------------------------------------------------------
function M.install(env)
    env = env or _G

    env.CreateFrame = function(frameType, name, parent)
        local f = newFrame(frameType, name, parent)
        if name then env[name] = f end
        return f
    end

    env.UIParent = newFrame("Frame", "UIParent")
    env.UIParent.__w, env.UIParent.__h = 1920, 1080
    env.UIParent.__shown = true

    env.UISpecialFrames = {}
    env.SlashCmdList = {}
    env.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"

    M.chat = {}
    env.DEFAULT_CHAT_FRAME = {
        AddMessage = function(_, msg) table.insert(M.chat, msg) end,
    }
    -- Deliberately NOT overriding the global print: the add-on routes chat
    -- through DEFAULT_CHAT_FRAME, and replacing print would swallow the
    -- test's own output.

    M.tooltipLines = {}
    env.GameTooltip = {
        SetOwner = noop, Show = noop, Hide = noop, ClearLines = noop,
        AddLine = function(_, text) table.insert(M.tooltipLines, tostring(text)) end,
        AddDoubleLine = function(_, l, r)
            table.insert(M.tooltipLines, tostring(l) .. " | " .. tostring(r))
        end,
        NumLines = function() return #M.tooltipLines end,
    }

    M.hooks = {}
    env.hooksecurefunc = function(a, b, c)
        if type(a) == "string" then
            if type(env[a]) ~= "function" then
                error("hooksecurefunc: no such global function " .. a, 2)
            end
            table.insert(M.hooks, a)
            return
        end
        if type(a) ~= "table" or type(a[b]) ~= "function" then
            error("hooksecurefunc: no such member " .. tostring(b), 2)
        end
        table.insert(M.hooks, tostring(b))
    end

    env.issecretvalue = function() return false end

    -- Player state, driveable from a test.
    M.state = {
        resting = false, speed = 0, moving = false, mounted = false,
        swimming = false, dead = false, taxi = false, vehicle = false,
        flying = false, form = 0, xpExhaustion = 0, level = 14,
        zone = "Goldshire", auras = {},
    }
    local st = M.state

    env.time = os.time
    env.date = os.date
    env.GetTime = function() return os.clock() end
    env.GetServerTime = function() return os.time() end

    env.UnitName = function() return "Bybsie" end
    env.GetRealmName = function() return "" end
    env.GetNormalizedRealmName = function() return nil end
    env.UnitClass = function() return "Paladin", "PALADIN" end
    env.UnitLevel = function() return st.level end
    env.UnitXP = function() return 1000 end
    env.UnitXPMax = function() return 5000 end
    env.GetXPExhaustion = function() return st.xpExhaustion end
    env.GetRestState = function() return 1, "Rested", 2 end
    env.IsResting = function() return st.resting end
    env.GetZoneText = function() return st.zone end
    env.GetSubZoneText = function() return st.zone end
    env.GetMinimapZoneText = function() return st.zone end

    env.GetUnitSpeed = function() return st.speed end
    env.IsPlayerMoving = function() return st.moving end
    env.UnitIsDeadOrGhost = function() return st.dead end
    env.UnitOnTaxi = function() return st.taxi end
    env.UnitInVehicle = function() return st.vehicle end
    env.IsMounted = function() return st.mounted end
    env.IsFlying = function() return st.flying end
    env.IsSwimming = function() return st.swimming end
    env.GetShapeshiftFormID = function() return st.form end

    env.SOUNDKIT = { IG_QUEST_LIST_COMPLETE = 878 }
    M.sounds = 0
    env.PlaySound = function() M.sounds = M.sounds + 1 end

    -- The nine-slice border system, so the themed path is exercised by the
    -- tests instead of always falling through to the flat fallback.
    env.NineSliceLayouts = {
        GenericMetal = { TopLeftCorner = { atlas = "UI-Frame-GenericMetal-Corner" } },
        InsetFrameTemplate = { TopLeftCorner = { atlas = "UI-Frame-InnerTopLeft" } },
    }
    env.NineSliceUtil = {
        ApplyLayout = function(container, layout)
            if type(container) ~= "table" then error("nine-slice: bad container", 2) end
            if type(layout) ~= "table" then error("nine-slice: bad layout", 2) end
            container.__nineSliced = true
            for name in pairs(layout) do
                container[name] = container:CreateTexture(nil, "BORDER")
            end
        end,
        ApplyLayoutByName = function(container, name)
            return env.NineSliceUtil.ApplyLayout(container, env.NineSliceLayouts[name])
        end,
    }

    env.Enum = {
        ItemClass = { Consumable = 0 },
        ItemConsumableSubclass = { Fooddrink = 5 },
    }

    -- A tiny item database for the food tests.
    M.items = {
        [2287]  = { name = "Haunch of Meat", sub = "Food & Drink", class = 0, subclass = 5 },
        [4540]  = { name = "Tough Hunk of Bread", sub = "Food & Drink", class = 0, subclass = 5 },
        [1179]  = { name = "Ice Cold Milk", sub = "Food & Drink", class = 0, subclass = 5 },
        [1114]  = { name = "Pumpkin Pie", sub = "Food & Drink", class = 0, subclass = 5 },
        [6948]  = { name = "Hearthstone", sub = "Junk", class = 15, subclass = 0 },
    }
    env.C_Item = {
        GetItemInfoInstant = function(item)
            local id = tonumber(item)
            if not id then
                for k, v in pairs(M.items) do
                    if v.name == item then id = k break end
                end
            end
            local it = id and M.items[id]
            if not it then return nil end
            return id, "Consumable", it.sub, "", 0, it.class, it.subclass
        end,
        GetItemInfo = function(item)
            local id = tonumber(item)
            local it = id and M.items[id]
            if not it then return nil end
            return it.name, "link", 1, 1, 1, "Consumable", it.sub, 20, "", "tex",
                   1, it.class, it.subclass, 0, 0, nil, false, "desc"
        end,
        RequestLoadItemDataByID = noop,
        UseItemByName = noop,
        GetInventoryItemID = function() return nil end,
    }
    env.C_Container = {
        UseContainerItem = noop,
        GetContainerItemID = function(_, slot) return slot end,
        GetContainerItemInfo = function(_, slot)
            local it = M.items[slot]
            if not it then return nil end
            return { itemID = slot, itemName = it.name, stackCount = 1 }
        end,
    }
    env.C_UnitAuras = {
        GetUnitAuras = function(unit) return unit == "player" and st.auras or {} end,
        GetAuraDataByIndex = function(unit, i)
            if unit ~= "player" then return nil end
            return st.auras[i]
        end,
        GetPlayerAuraBySpellID = function(id)
            for _, a in ipairs(st.auras) do
                if a.spellId == id then return a end
            end
            return nil
        end,
    }

    env.UseAction = noop
    env.UseInventoryItem = noop
    env.GetActionInfo = function() return nil end

    return env
end

---------------------------------------------------------------------------
-- Driving the add-on
---------------------------------------------------------------------------

-- Fire an event into every frame that registered for it.
function M.fire(event, ...)
    for _, f in ipairs(M.frames) do
        if f.__events[event] then
            local s = f.__scripts.OnEvent
            if s then s(f, event, ...) end
        end
    end
end

-- Advance every OnUpdate handler by `dt`, `steps` times.
function M.tick(dt, steps)
    for _ = 1, (steps or 1) do
        for _, f in ipairs(M.frames) do
            local s = f.__scripts.OnUpdate
            if s then s(f, dt) end
        end
    end
end

-- Load the add-on exactly as the .toc orders it.
function M.load(root, env)
    local toc = assert(io.open(root .. "Hearthbeat.toc"))
    local body = toc:read("*a")
    toc:close()
    local HB = {}
    local loaded = {}
    for line in body:gmatch("[^\r\n]+") do
        if line:match("%.lua%s*$") and not line:match("^%s*#") then
            local rel = line:gsub("\\", "/"):gsub("%s+$", "")
            local chunk, err = loadfile(root .. rel)
            if not chunk then error("could not load " .. rel .. ": " .. tostring(err)) end
            if env and setfenv then setfenv(chunk, env) end
            chunk("Hearthbeat", HB)
            table.insert(loaded, rel)
        end
    end
    return HB, loaded
end

return M
