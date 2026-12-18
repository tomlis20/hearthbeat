-- Hearthbeat summary: the front page of the health app.
--
-- One ring per tracked metric, the way a watch shows your day at a glance,
-- then today's detail and a week of closed rings underneath.
--
-- Registered as a module with no `metric` of its own, purely so it sits at
-- the top of the sidebar. It reads HB:Metrics(), so any module added later
-- appears here with no change to this file.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local sp = T.space

local Summary = HB:RegisterModule("summary", {
    title = "Summary",
    icon = "Interface\\Icons\\Spell_Holy_HolyGuidance",
    order = 0,
})
Summary.color = { 0.85, 0.87, 0.92, 1 }

local function dayTitle(t)
    return (date("%A %d %B", t):gsub(" 0", " "))
end

---------------------------------------------------------------------------
-- Dashboard page
---------------------------------------------------------------------------
function Summary:CreatePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)

    local metrics = HB:Metrics()

    local title = T.Text(page, T.type.heading, C.gold)
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    title:SetText("Summary")

    local dateText = T.Text(page, T.type.small, C.textDim, "RIGHT")
    dateText:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -5)

    ---------------------------------------------------------------------
    -- Rings
    ---------------------------------------------------------------------
    local hero = W.Card(page)
    hero:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -sp(3))
    hero:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    hero:SetHeight(176)

    local columns = {}
    for _, def in ipairs(metrics) do
        local col = CreateFrame("Frame", nil, hero)
        col.def = def

        col.ring = W.Ring(col, {
            color = def.color or T.accent(def.metric),
            size = 96,
            thickness = 11,
            valueSize = T.type.title,
        })
        col.ring:SetPoint("TOP", col, "TOP", 0, 0)

        col.name = T.Text(col, T.type.body, C.text, "CENTER")
        col.name:SetPoint("TOP", col.ring, "BOTTOM", 0, -sp(2))
        col.name:SetText(def.title)

        col.detail = T.Text(col, T.type.caption, C.textDim, "CENTER")
        col.detail:SetPoint("TOP", col.name, "BOTTOM", 0, -sp(1))

        col.ring:SetTooltip(function(tt)
            local value, goal = HB:Progress(def)
            local accent = def.color or T.accent(def.metric)
            tt:AddLine(def.title, 1, 1, 1)
            tt:AddDoubleLine(HB:FormatMetric(def, value), "of " .. HB:FormatMetric(def, goal),
                accent[1], accent[2], accent[3], C.textDim[1], C.textDim[2], C.textDim[3])
            local streak = HB:GetStreak(def.metric, goal)
            if streak > 0 then
                tt:AddLine(streak .. (streak == 1 and " day streak" or " day streak"),
                    C.good[1], C.good[2], C.good[3])
            end
        end)

        table.insert(columns, col)
    end

    -- Centre the ring columns however wide the window gets.
    local function layoutColumns(self)
        local w = self:GetWidth() or 0
        local n = #columns
        if n == 0 or w <= 0 then return end
        local colW = math.min(170, (w - sp(6)) / n)
        local total = colW * n
        local startX = (w - total) / 2
        for i, col in ipairs(columns) do
            col:ClearAllPoints()
            col:SetPoint("TOPLEFT", self, "TOPLEFT", startX + (i - 1) * colW, -sp(4))
            col:SetSize(colW, 150)
        end
    end
    hero:SetScript("OnSizeChanged", layoutColumns)

    local empty
    if #metrics == 0 then
        empty = T.Text(hero, T.type.body, C.textDim, "CENTER")
        empty:SetPoint("CENTER")
        empty:SetText("No metrics are being tracked yet.")
    end

    ---------------------------------------------------------------------
    -- This week: one small ring per day, filled by how much of the day's
    -- goals you met. A fully closed day goes green.
    ---------------------------------------------------------------------
    local week = W.Card(page)
    week:SetPoint("TOPLEFT", hero, "BOTTOMLEFT", 0, -sp(3))
    week:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    week:SetHeight(116)

    local weekTitle = T.Text(week, T.type.title, C.goldDim)
    weekTitle:SetPoint("TOPLEFT", week, "TOPLEFT", sp(4), -sp(3))
    weekTitle:SetText("Last 7 days")

    local weekSub = T.Text(week, T.type.small, C.textDim, "RIGHT")
    weekSub:SetPoint("TOPRIGHT", week, "TOPRIGHT", -sp(4), -sp(3))

    local dayCells = {}
    for i = 1, 7 do
        local cell = CreateFrame("Frame", nil, week)
        cell:SetSize(44, 62)
        cell.ring = W.Ring(cell, {
            color = { 0.55, 0.60, 0.70, 1 },
            size = 36,
            thickness = 5,
            caption = false,
            valueSize = T.type.caption,
        })
        cell.ring:SetPoint("TOP", cell, "TOP", 0, 0)
        cell.label = T.Text(cell, T.type.caption, C.textDim, "CENTER")
        cell.label:SetPoint("TOP", cell.ring, "BOTTOM", 0, -sp(1))
        dayCells[i] = cell
    end

    week:SetScript("OnSizeChanged", function(self)
        local w = self:GetWidth() or 0
        if w <= 0 then return end
        local usable = w - sp(8)
        local cellW = usable / 7
        for i, cell in ipairs(dayCells) do
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", self, "TOPLEFT", sp(4) + (i - 1) * cellW + (cellW - 44) / 2, -sp(10))
        end
    end)

    ---------------------------------------------------------------------
    -- Today's detail, one line per metric
    ---------------------------------------------------------------------
    local detail = W.Card(page)
    detail:SetPoint("TOPLEFT", week, "BOTTOMLEFT", 0, -sp(3))
    detail:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)

    local detailTitle = T.Text(detail, T.type.title, C.goldDim)
    detailTitle:SetPoint("TOPLEFT", detail, "TOPLEFT", sp(4), -sp(3))
    detailTitle:SetText("Today")

    local rows = {}
    for i, def in ipairs(metrics) do
        local row = CreateFrame("Frame", nil, detail)
        row:SetHeight(20)
        row:SetPoint("TOPLEFT", detail, "TOPLEFT", sp(4), -sp(3) - sp(6) - (i - 1) * 22)
        row:SetPoint("RIGHT", detail, "RIGHT", -sp(4), 0)

        row.icon = T.Icon(row, def.icon, 14)
        row.icon:SetPoint("LEFT")
        row.name = T.Text(row, T.type.body, C.textDim)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", sp(2), 0)
        row.name:SetText(def.title)
        row.value = T.Text(row, T.type.body, C.text, "RIGHT")
        row.value:SetPoint("RIGHT")
        row.def = def
        rows[i] = row
    end

    ---------------------------------------------------------------------
    function page:Refresh()
        if not self:IsShown() then return end
        dateText:SetText(dayTitle(HB:DayTime(0)))

        for _, col in ipairs(columns) do
            local value, goal, fraction = HB:Progress(col.def)
            col.ring:SetProgress(fraction)
            col.ring:SetCenter(string.format("%d%%", math.floor(fraction * 100 + 0.0001)), nil)
            col.detail:SetText(HB:FormatMetric(col.def, value) .. " / " .. HB:FormatMetric(col.def, goal))
        end

        local closedDays = 0
        for i = 1, 7 do
            local offset = 7 - i
            local key = HB:DayKey(offset)
            local closed, total, fill = HB:DayScore(key)
            local cell = dayCells[i]
            cell.ring:SetColor((total > 0 and closed == total) and C.good or { 0.55, 0.60, 0.70, 1 })
            cell.ring:SetProgress(fill)
            cell.ring:SetCenter(total > 0 and (closed .. "/" .. total) or "", nil)
            cell.label:SetText(offset == 0 and "Today" or date("%a", HB:DayTime(offset)))
            cell.label:SetTextColor(unpack(offset == 0 and C.text or C.textDim))
            if total > 0 and closed == total then closedDays = closedDays + 1 end
        end
        weekSub:SetText(closedDays > 0
            and (closedDays .. (closedDays == 1 and " perfect day" or " perfect days"))
            or "")

        for _, row in ipairs(rows) do
            local value, goal = HB:Progress(row.def)
            local met = goal > 0 and value >= goal
            row.value:SetText(HB:FormatMetric(row.def, value)
                .. (met and ("  " .. T.colorize("goal", C.good)) or ""))
        end

        if empty then empty:SetShown(#HB:Metrics() == 0) end
        layoutColumns(hero)
    end

    page:SetScript("OnShow", function(self) self:Refresh() end)
    for _, evt in ipairs({ "STEPS_UPDATED", "SLEEP_UPDATED", "FOOD_UPDATED",
                           "DAY_CHANGED", "GOAL_CHANGED", "GOAL_MET", "SETTINGS_CHANGED" }) do
        HB:On(evt, function() page:Refresh() end)
    end
    return page
end
