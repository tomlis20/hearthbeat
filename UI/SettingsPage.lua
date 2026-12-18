-- Hearthbeat settings page (lives in the dashboard sidebar).
--
-- The goal controls are generated from HB:Metrics(), so a new module brings
-- its own goal stepper here without this file changing. Everything below the
-- goals is app-wide chrome.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local sp = T.space

local function section(parent, anchor, text, gap)
    local h = T.Text(parent, T.type.caption, C.textDim)
    if anchor then
        h:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -(gap or sp(6)))
    else
        h:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -sp(10))
    end
    h:SetText(text:upper())
    return h
end

local function changed() HB:Fire("SETTINGS_CHANGED") end

HB:RegisterPage("settings", {
    title = "Settings",
    icon = "Interface\\Icons\\INV_Misc_Gear_01",
    order = 1000,
    CreatePage = function(_, parent)
        -- A goal row per tracked metric means this list only grows as
        -- modules are added, so it lives in a scroll panel rather than a
        -- plain fixed frame - see W.ScrollPanel in UI/Widgets.lua for why
        -- that is a clip-and-wheel panel rather than the Blizzard
        -- scrollbar widget.
        local outer, page = W.ScrollPanel(parent)
        local s = HB.db.settings
        local refreshers = {}

        local title = T.Text(page, T.type.heading, C.gold)
        title:SetPoint("TOPLEFT")
        title:SetText("Settings")

        ---------------------------------------------------------------
        -- Daily goals, one per tracked metric
        ---------------------------------------------------------------
        local h1 = section(page, nil, "Daily goals")
        local anchor = h1
        local gap = sp(2)
        for _, def in ipairs(HB:Metrics()) do
            local metric = def.metric
            local stepper = W.Stepper(page, def.title,
                function() return HB:GetGoal(metric) end,
                function(v) HB:SetGoal(metric, v) end,
                {
                    step = def.goalStep or 1,
                    min = def.goalMin or 1,
                    max = def.goalMax or 1000000,
                    format = function(v) return HB:FormatMetric(def, v) end,
                    valueWidth = 84,
                })
            stepper:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -gap)
            anchor, gap = stepper, sp(1)
            table.insert(refreshers, stepper)
        end

        ---------------------------------------------------------------
        -- Units
        ---------------------------------------------------------------
        local h2 = section(page, anchor, "Units")
        local unitsLabel = T.Text(page, T.type.body, C.text)
        unitsLabel:SetPoint("TOPLEFT", h2, "BOTTOMLEFT", 0, -sp(3))
        unitsLabel:SetText("Distance")
        local units = W.Segmented(page, {
            { value = "metric", label = "km" },
            { value = "imperial", label = "mi" },
        }, function(v) s.units = v; changed() end, T.accent("steps"))
        units:SetPoint("LEFT", unitsLabel, "LEFT", 160, 0)
        units:SetPoint("TOP", unitsLabel, "TOP", 0, 3)
        units:SetValue(s.units)
        table.insert(refreshers, { Refresh = function() units:SetValue(s.units) end })

        ---------------------------------------------------------------
        -- Alerts
        ---------------------------------------------------------------
        local h3 = section(page, unitsLabel, "Alerts")
        local alerts = W.Toggle(page, "Celebrate when a goal is reached",
            function() return s.alerts ~= false end,
            function(v) s.alerts = v; changed() end)
        alerts:SetWidth(260)
        alerts:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, -sp(2))
        table.insert(refreshers, alerts)

        ---------------------------------------------------------------
        -- Badge
        ---------------------------------------------------------------
        local h4 = section(page, alerts, "On-screen badge")
        local shown = W.Toggle(page, "Show badge",
            function() return s.badge.shown end,
            function(v) s.badge.shown = v; changed() end)
        shown:SetPoint("TOPLEFT", h4, "BOTTOMLEFT", 0, -sp(2))
        local locked = W.Toggle(page, "Lock position",
            function() return s.badge.locked end,
            function(v) s.badge.locked = v; changed() end)
        locked:SetPoint("TOPLEFT", shown, "BOTTOMLEFT", 0, -sp(1))
        local bscale = W.Stepper(page, "Badge size",
            function() return s.badge.scale end,
            function(v) s.badge.scale = v; changed() end,
            { step = 0.1, min = 0.6, max = 2.5,
              format = function(v) return math.floor(v * 100 + 0.5) .. "%" end })
        bscale:SetPoint("TOPLEFT", locked, "BOTTOMLEFT", 0, -sp(2))
        table.insert(refreshers, shown)
        table.insert(refreshers, locked)
        table.insert(refreshers, bscale)

        ---------------------------------------------------------------
        -- Window
        ---------------------------------------------------------------
        local h5 = section(page, bscale, "Dashboard")
        local wscale = W.Stepper(page, "Window size",
            function() return s.window.scale end,
            function(v) s.window.scale = v; changed() end,
            { step = 0.1, min = 0.6, max = 2.0,
              format = function(v) return math.floor(v * 100 + 0.5) .. "%" end })
        wscale:SetPoint("TOPLEFT", h5, "BOTTOMLEFT", 0, -sp(2))
        table.insert(refreshers, wscale)

        local reset = W.Button(page, "Reset positions", function()
            if HB.Badge then HB.Badge:ResetPosition() end
            if HB.Dashboard then HB.Dashboard:ResetPosition() end
        end, 120, 22)
        reset:SetPoint("TOPLEFT", wscale, "BOTTOMLEFT", 0, -sp(4))

        -- Flows after Reset like everything else above it, rather than
        -- being pinned to the page's own bottom edge: that pin is what
        -- made it sit on top of Window size once the list overflowed,
        -- instead of moving out of the way with the rest of the content.
        local footer = T.Text(page, T.type.caption, C.textFaint)
        footer:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 0, -sp(6))
        footer:SetText("Hearthbeat " .. HB.version .. "  -  /hb for commands")

        -- The real pixel distance from the top of the list to the bottom
        -- of its last row, so the scroll panel knows how far there is to
        -- go. Guarded: GetTop/GetBottom are not something a test mock
        -- can give a true answer without actually laying frames out, so
        -- this is skipped there and the panel simply reports no overflow,
        -- same as a page short enough to need none.
        local function resync()
            if page.GetTop and footer.GetBottom then
                local top, bottom = page:GetTop(), footer:GetBottom()
                if top and bottom then
                    page:SetContentHeight(top - bottom + sp(8))
                end
            end
        end
        resync()

        outer:SetScript("OnShow", function()
            resync()
            for _, r in ipairs(refreshers) do
                if r.Refresh then r:Refresh() end
            end
        end)
        return outer
    end,
})
