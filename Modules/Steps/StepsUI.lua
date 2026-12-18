-- Steps module: badge tile and dashboard page.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local Steps = HB:GetModule("steps")
local sp = T.space

local function dayTitle(t)
    -- "Friday 18 December"
    return (date("%A %d %B", t):gsub(" 0", " "))
end

---------------------------------------------------------------------------
-- Badge tile
---------------------------------------------------------------------------
function Steps:CreateBadgeTile(parent)
    local tile = CreateFrame("Frame", nil, parent)
    tile:SetSize(124, 30)

    tile.icon = T.Icon(tile, self.icon, 22)
    tile.icon:SetPoint("LEFT", tile, "LEFT", 0, 0)

    tile.value = T.Text(tile, T.type.badge, C.text)
    tile.value:SetPoint("TOPLEFT", tile.icon, "TOPRIGHT", sp(2), 1)

    tile.unit = T.Text(tile, T.type.caption, C.textFaint)
    tile.unit:SetPoint("BOTTOMLEFT", tile.value, "BOTTOMRIGHT", sp(1), 1)
    tile.unit:SetText("steps")

    tile.bar = W.ProgressBar(tile, self.color, 3)
    tile.bar:SetDoneColor(C.good)
    tile.bar:SetPoint("BOTTOMLEFT", tile.icon, "BOTTOMRIGHT", sp(2), 0)
    tile.bar:SetPoint("RIGHT", tile, "RIGHT", 0, 0)

    function tile:Refresh()
        local today = Steps:GetToday()
        local goal = HB:GetGoal("steps")
        self.value:SetText(HB.FormatNumber(today.steps))
        self.bar:SetProgress(goal > 0 and today.steps / goal or 0)
        local counting = (Steps.state == nil or Steps.state == "foot")
        self.icon:SetDesaturated(not counting)
        self.icon:SetAlpha(counting and 1 or 0.6)
        -- grow to fit big numbers so nothing clips
        local needed = 22 + sp(2) + (self.value:GetStringWidth() or 0) + sp(1) + (self.unit:GetStringWidth() or 0)
        self:SetWidth(math.max(110, math.ceil(needed)))
        if parent.Layout then parent:Layout() end
    end

    function tile:FillTooltip(tt)
        local today = Steps:GetToday()
        local goal = HB:GetGoal("steps")
        local col = Steps.color
        tt:AddLine("Steps today", 1, 1, 1)
        tt:AddDoubleLine(HB.FormatNumber(today.steps) .. " / " .. HB.FormatNumber(goal),
            string.format("%d%%", goal > 0 and math.floor(today.steps / goal * 100) or 0),
            col[1], col[2], col[3], col[1], col[2], col[3])
        tt:AddDoubleLine("Distance", HB:FormatDistance(today.dist), C.textDim[1], C.textDim[2], C.textDim[3], 1, 1, 1)
        tt:AddDoubleLine("On foot", HB.FormatDuration(today.active), C.textDim[1], C.textDim[2], C.textDim[3], 1, 1, 1)
        local stateText = Steps.STATE_TEXT[Steps.state or "foot"] or ""
        tt:AddLine(stateText, C.textFaint[1], C.textFaint[2], C.textFaint[3])
    end

    HB:On("STEPS_UPDATED", function() tile:Refresh() end)
    HB:On("STEPS_STATE", function() tile:Refresh() end)
    HB:On("DAY_CHANGED", function() tile:Refresh() end)
    HB:On("GOAL_CHANGED", function() tile:Refresh() end)
    HB:On("SETTINGS_CHANGED", function() tile:Refresh() end)
    tile:Refresh()
    return tile
end

---------------------------------------------------------------------------
-- Dashboard page
---------------------------------------------------------------------------
function Steps:CreatePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local accent = self.color
    page.range = 7

    -- Header
    local title = T.Text(page, T.type.heading, C.gold)
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    title:SetText("Steps")
    local dateText = T.Text(page, T.type.small, C.textDim, "RIGHT")
    dateText:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -5)

    -- Hero card: today
    local hero = W.Card(page)
    hero:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -sp(3))
    hero:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    hero:SetHeight(112)

    local big = T.Text(hero, T.type.hero, C.text)
    big:SetPoint("TOPLEFT", hero, "TOPLEFT", sp(4), -sp(4))
    local bigUnit = T.Text(hero, T.type.body, C.textDim)
    bigUnit:SetPoint("BOTTOMLEFT", big, "BOTTOMRIGHT", sp(2), 4)
    bigUnit:SetText("steps today")

    local bar = W.ProgressBar(hero, accent, 6)
    bar:SetDoneColor(C.good)
    bar:SetPoint("TOPLEFT", big, "BOTTOMLEFT", 0, -sp(3))
    bar:SetPoint("RIGHT", hero, "RIGHT", -sp(4), 0)

    local goalText = T.Text(hero, T.type.small, C.textDim)
    goalText:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -sp(2))

    local stateText = T.Text(hero, T.type.small, C.textFaint, "RIGHT")
    stateText:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -sp(2))

    -- Stats row under the hero card
    local statsRow = CreateFrame("Frame", nil, page)
    statsRow:SetPoint("TOPLEFT", hero, "BOTTOMLEFT", 0, -sp(3))
    statsRow:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    statsRow:SetHeight(40)
    local stats = {
        W.Stat(statsRow, "Distance"),
        W.Stat(statsRow, "On foot"),
        W.Stat(statsRow, "Goal streak"),
        W.Stat(statsRow, "Daily average"),
    }
    statsRow:SetScript("OnSizeChanged", function(self, w)
        local colW = (w or self:GetWidth() or 0) / #stats
        for i, s in ipairs(stats) do
            s:ClearAllPoints()
            s:SetPoint("TOPLEFT", self, "TOPLEFT", (i - 1) * colW + sp(1), 0)
            s:SetWidth(colW - sp(2))
        end
    end)

    -- History card
    local hist = W.Card(page)
    hist:SetPoint("TOPLEFT", statsRow, "BOTTOMLEFT", 0, -sp(2))
    hist:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)

    local histTitle = T.Text(hist, T.type.title, C.goldDim)
    histTitle:SetPoint("TOPLEFT", hist, "TOPLEFT", sp(4), -sp(3))
    histTitle:SetText("History")

    local histSub = T.Text(hist, T.type.small, C.textDim)
    histSub:SetPoint("LEFT", histTitle, "RIGHT", sp(2), 0)

    local seg = W.Segmented(hist, {
        { value = 7, label = "7D" },
        { value = 30, label = "30D" },
        { value = 90, label = "90D" },
    }, function(v)
        page.range = v
        page:Refresh()
    end, accent)
    seg:SetPoint("TOPRIGHT", hist, "TOPRIGHT", -sp(3), -sp(2))
    seg:SetValue(page.range)

    local chart = W.BarChart(hist, { color = accent })
    chart:SetPoint("TOPLEFT", hist, "TOPLEFT", sp(4), -sp(10))
    chart:SetPoint("BOTTOMRIGHT", hist, "BOTTOMRIGHT", -sp(4), sp(3))

    function page:Refresh()
        if not self:IsShown() then return end
        local today = Steps:GetToday()
        local goal = HB:GetGoal("steps")
        dateText:SetText(dayTitle(HB:DayTime(0)))

        big:SetText(HB.FormatNumber(today.steps))
        bar:SetProgress(goal > 0 and today.steps / goal or 0)
        if goal > 0 and today.steps >= goal then
            goalText:SetText(T.colorize("Goal reached", C.good) .. "  " .. HB.FormatNumber(goal) .. " steps")
        else
            goalText:SetText(string.format("%d%% of %s step goal",
                goal > 0 and math.floor(today.steps / goal * 100) or 0, HB.FormatNumber(goal)))
        end
        stateText:SetText(Steps.STATE_TEXT[Steps.state or "foot"] or "")

        local sum = HB:Summarise("steps", self.range, goal)
        stats[1]:Set(HB:FormatDistance(today.dist))
        stats[2]:Set(HB.FormatDuration(today.active))
        stats[3]:Set(sum.streak .. (sum.streak == 1 and " day" or " days"))
        stats[4]:Set(HB.FormatNumber(sum.average), self.range .. "d")

        local entries = {}
        for _, e in ipairs(sum.series) do
            local day = HB:GetDay(e.key, false)
            local label
            if self.range <= 7 then
                label = e.isToday and "Today" or date("%a", e.time)
            else
                label = (date("%d", e.time):gsub("^0", ""))
            end
            table.insert(entries, {
                value = math.floor(e.value),
                label = label,
                title = dayTitle(e.time),
                highlight = e.isToday,
                extra = day and {
                    HB:FormatDistance(day.dist or 0) .. "  -  " .. HB.FormatDuration(day.active or 0) .. " on foot",
                } or nil,
            })
        end
        chart:SetData(entries, goal)
        if sum.best > 0 then
            histSub:SetText(string.format("best %s  -  total %s",
                HB.FormatNumber(sum.best), HB.FormatNumber(sum.total)))
        else
            histSub:SetText("")
        end
    end

    page:SetScript("OnShow", function(self) self:Refresh() end)
    HB:On("STEPS_UPDATED", function() page:Refresh() end)
    HB:On("STEPS_STATE", function() page:Refresh() end)
    HB:On("DAY_CHANGED", function() page:Refresh() end)
    HB:On("GOAL_CHANGED", function() page:Refresh() end)
    HB:On("SETTINGS_CHANGED", function() page:Refresh() end)
    return page
end
