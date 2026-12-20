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
    -- Personal bests: the only thing on this page that is not about today.
    -- Lifetime records (Core/Records.lua), one row per metric, so there is
    -- always a number in front of you that you have not beaten yet.
    --
    -- 84px, with sp(2) of air above and below instead of the stack's usual
    -- sp(3). The window's content area is only 530px at its smallest
    -- (CONTENT_MIN_H in UI/Dashboard.lua) and the 176px hero, the 116px
    -- week strip, this card and today's rows all have to fit inside it -
    -- which is also where the detail rows below lost 2px of spacing each.
    -- The rings are what this page is for, so nothing came out of those.
    ---------------------------------------------------------------------
    local bests = W.Card(page)
    bests:SetPoint("TOPLEFT", week, "BOTTOMLEFT", 0, -sp(2))
    bests:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    bests:SetHeight(84)

    local bestsTitle = T.Text(bests, T.type.title, C.goldDim)
    bestsTitle:SetPoint("TOPLEFT", bests, "TOPLEFT", sp(4), -sp(2))
    bestsTitle:SetText("Personal bests")

    -- "all time", spelled out, because the week card above already says
    -- "2 perfect days" about the last seven and two bare counts on one
    -- page reading as the same number would be worse than no count at all.
    local bestsSub = T.Text(bests, T.type.small, C.textDim, "RIGHT")
    bestsSub:SetPoint("TOPRIGHT", bests, "TOPRIGHT", -sp(4), -sp(2))

    local bestRows = {}
    for i, def in ipairs(metrics) do
        local row = CreateFrame("Frame", nil, bests)
        row:SetHeight(16)
        row:SetPoint("TOPLEFT", bests, "TOPLEFT", sp(4), -sp(2) - sp(5) - (i - 1) * 17)
        row:SetPoint("RIGHT", bests, "RIGHT", -sp(4), 0)

        row.icon = T.Icon(row, def.icon, 12)
        row.icon:SetPoint("LEFT")
        row.name = T.Text(row, T.type.small, C.textDim)
        row.name:SetPoint("LEFT", row.icon, "RIGHT", sp(2), 0)
        row.name:SetText(def.title)
        row.value = T.Text(row, T.type.small, C.text, "RIGHT")
        row.value:SetPoint("RIGHT")
        row.def = def
        bestRows[i] = row
    end

    ---------------------------------------------------------------------
    -- Today's detail, one line per metric
    ---------------------------------------------------------------------
    local detail = W.Card(page)
    detail:SetPoint("TOPLEFT", bests, "BOTTOMLEFT", 0, -sp(2))
    detail:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)

    local detailTitle = T.Text(detail, T.type.title, C.goldDim)
    detailTitle:SetPoint("TOPLEFT", detail, "TOPLEFT", sp(4), -sp(3))
    detailTitle:SetText("Today")

    local rows = {}
    for i, def in ipairs(metrics) do
        local row = CreateFrame("Frame", nil, detail)
        -- 18px rows on a 20px pitch, tightened from 20 on 22 to pay for the
        -- personal bests card above: three of these plus the card still sit
        -- inside the smallest content area the window can be dragged to.
        row:SetHeight(18)
        row:SetPoint("TOPLEFT", detail, "TOPLEFT", sp(4), -sp(3) - sp(5) - (i - 1) * 20)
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

        for _, row in ipairs(bestRows) do
            local rec = HB:Record(row.def.metric)
            if rec then
                -- The date is the half of a record that makes it a story,
                -- so it is always shown - dimmed, because the number is
                -- still the thing being read.
                local when
                if rec.key == HB:TodayKey() then
                    when = "today"
                elseif rec.time then
                    when = (date("%d %b", rec.time):gsub("^0", ""))
                else
                    when = rec.key
                end
                row.value:SetText(HB:FormatMetric(row.def, rec.value)
                    .. "  " .. T.colorize(when, C.textFaint))
            else
                row.value:SetText(T.colorize("no record yet", C.textFaint))
            end
        end
        local perfect = HB:PerfectDays()
        bestsSub:SetText(perfect > 0
            and (perfect .. (perfect == 1 and " perfect day all time" or " perfect days all time"))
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
