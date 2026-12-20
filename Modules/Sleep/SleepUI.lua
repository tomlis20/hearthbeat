-- Sleep module: badge tile and dashboard page.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local Sleep = HB:GetModule("sleep")
local sp = T.space

local function dayTitle(t)
    return (date("%A %d %B", t):gsub(" 0", " "))
end

-- Chart axis labels: "8h", "30m". Seconds do not shorten like step counts.
local function shortHours(seconds)
    seconds = seconds or 0
    if seconds >= 3600 then
        local h = seconds / 3600
        if h >= 10 then return string.format("%dh", math.floor(h + 0.5)) end
        return (string.format("%.1fh", h):gsub("%.0h", "h"))
    end
    return string.format("%dm", math.floor(seconds / 60))
end

local function clockOf(epoch)
    if not epoch or epoch <= 0 then return "-" end
    return date("%H:%M", epoch)
end

---------------------------------------------------------------------------
-- Badge tile
---------------------------------------------------------------------------
function Sleep:CreateBadgeTile(parent)
    local tile = CreateFrame("Frame", nil, parent)
    tile:SetSize(118, 30)

    tile.icon = T.Icon(tile, self.icon, 22)
    tile.icon:SetPoint("LEFT", tile, "LEFT", 0, 0)

    tile.value = T.Text(tile, T.type.badge, C.text)
    tile.value:SetPoint("TOPLEFT", tile.icon, "TOPRIGHT", sp(2), 1)

    tile.unit = T.Text(tile, T.type.caption, C.textFaint)
    tile.unit:SetPoint("BOTTOMLEFT", tile.value, "BOTTOMRIGHT", sp(1), 1)
    tile.unit:SetText("slept")

    tile.bar = W.ProgressBar(tile, self.color, 3)
    tile.bar:SetDoneColor(C.good)
    tile.bar:SetPoint("BOTTOMLEFT", tile.icon, "BOTTOMRIGHT", sp(2), 0)
    tile.bar:SetPoint("RIGHT", tile, "RIGHT", 0, 0)

    function tile:Refresh()
        local today = Sleep:GetToday()
        local goal = HB:GetGoal("sleep")
        self.value:SetText(Sleep.Describe(today.sleep))
        self.bar:SetProgress(goal > 0 and today.sleep / goal or 0)
        -- The moon lights up while you are somewhere you could sleep.
        local resting = Sleep.cache and Sleep.cache.resting
        self.icon:SetDesaturated(not resting)
        self.icon:SetAlpha(resting and 1 or 0.6)
        local needed = 22 + sp(2) + (self.value:GetStringWidth() or 0)
            + sp(1) + (self.unit:GetStringWidth() or 0)
        self:SetWidth(math.max(104, math.ceil(needed)))
        if parent.Layout then parent:Layout() end
    end

    function tile:FillTooltip(tt)
        local today = Sleep:GetToday()
        local goal = HB:GetGoal("sleep")
        local col = Sleep.color
        tt:AddLine("Sleep today", 1, 1, 1)
        tt:AddDoubleLine(Sleep.Describe(today.sleep) .. " / " .. Sleep.Describe(goal),
            string.format("%d%%", goal > 0 and math.floor(today.sleep / goal * 100) or 0),
            col[1], col[2], col[3], col[1], col[2], col[3])
        if today.naps > 0 then
            tt:AddDoubleLine("Napping", Sleep.Describe(today.naps),
                C.textDim[1], C.textDim[2], C.textDim[3], 1, 1, 1)
        end
        local c = Sleep.cache or {}
        tt:AddLine(c.resting and ("Resting at " .. tostring(c.where or "an inn"))
            or "Not resting", C.textFaint[1], C.textFaint[2], C.textFaint[3])
    end

    HB:On("SLEEP_UPDATED", function() tile:Refresh() end)
    HB:On("DAY_CHANGED", function() tile:Refresh() end)
    HB:On("GOAL_CHANGED", function() tile:Refresh() end)
    HB:On("SETTINGS_CHANGED", function() tile:Refresh() end)
    tile:Refresh()
    return tile
end

---------------------------------------------------------------------------
-- Dashboard page
---------------------------------------------------------------------------
function Sleep:CreatePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local accent = self.color
    page.range = 7

    local title = T.Text(page, T.type.heading, C.gold)
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    title:SetText("Sleep")
    local dateText = T.Text(page, T.type.small, C.textDim, "RIGHT")
    dateText:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -5)

    -- Hero card: last night. Two heights, because the card grows by one row
    -- when there is rested XP to report. Everything below anchors to its
    -- bottom edge, so resizing the card is the whole of the reflow - the
    -- stats and the chart follow it down the page on their own.
    local HERO_H, HERO_H_RESTED = 112, 148
    local hero = W.Card(page)
    hero:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -sp(3))
    hero:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    hero:SetHeight(HERO_H)

    local big = T.Text(hero, T.type.hero, C.text)
    big:SetPoint("TOPLEFT", hero, "TOPLEFT", sp(4), -sp(4))
    local bigUnit = T.Text(hero, T.type.body, C.textDim)
    bigUnit:SetPoint("BOTTOMLEFT", big, "BOTTOMRIGHT", sp(2), 4)
    bigUnit:SetText("asleep today")

    local bar = W.ProgressBar(hero, accent, 6)
    bar:SetDoneColor(C.good)
    bar:SetPoint("TOPLEFT", big, "BOTTOMLEFT", 0, -sp(3))
    bar:SetPoint("RIGHT", hero, "RIGHT", -sp(4), 0)

    local goalText = T.Text(hero, T.type.small, C.textDim)
    goalText:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -sp(2))

    local stateText = T.Text(hero, T.type.small, C.textFaint, "RIGHT")
    stateText:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -sp(2))

    -- Rested XP. It sits in the hero card rather than in the stats row
    -- because it is the readout a levelling player actually came for, and a
    -- stat block has nowhere to put the "full in 5d" projection beside it.
    -- All three pieces are hidden together when Sleep.RestedInfo() is nil.
    local restedLabel = T.Text(hero, T.type.caption, C.textDim)
    restedLabel:SetPoint("TOPLEFT", goalText, "BOTTOMLEFT", 0, -sp(3))
    restedLabel:SetText("RESTED XP")

    local restedText = T.Text(hero, T.type.small, C.text)
    restedText:SetPoint("LEFT", restedLabel, "RIGHT", sp(2), 0)

    -- Blue, not the sleep purple: the game paints rested XP blue on its own
    -- experience bar, so two stacked purple bars read as one metric twice.
    local restedBar = W.ProgressBar(hero, { 0.0, 0.39, 0.88, 1 }, 3)
    restedBar:SetDoneColor(C.good)
    restedBar:SetPoint("TOPLEFT", restedLabel, "BOTTOMLEFT", 0, -sp(2))
    restedBar:SetPoint("RIGHT", hero, "RIGHT", -sp(4), 0)

    -- Stats row
    local statsRow = CreateFrame("Frame", nil, page)
    statsRow:SetPoint("TOPLEFT", hero, "BOTTOMLEFT", 0, -sp(3))
    statsRow:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    statsRow:SetHeight(40)
    local stats = {
        W.Stat(statsRow, "Bedtime"),
        W.Stat(statsRow, "Wake-up"),
        W.Stat(statsRow, "Goal streak"),
        W.Stat(statsRow, "Nightly average"),
    }
    statsRow:SetScript("OnSizeChanged", function(self, w)
        local colW = (w or self:GetWidth() or 0) / #stats
        for i, s in ipairs(stats) do
            s:ClearAllPoints()
            s:SetPoint("TOPLEFT", self, "TOPLEFT", (i - 1) * colW + sp(1), 0)
            s:SetWidth(colW - sp(2))
        end
    end)

    -- History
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

    local chart = W.BarChart(hist, {
        color = accent,
        format = function(v) return Sleep.Describe(v) end,
        shortFormat = shortHours,
    })
    chart:SetPoint("TOPLEFT", hist, "TOPLEFT", sp(4), -sp(10))
    chart:SetPoint("BOTTOMRIGHT", hist, "BOTTOMRIGHT", -sp(4), sp(3))

    function page:Refresh()
        if not self:IsShown() then return end
        local today = Sleep:GetToday()
        local goal = HB:GetGoal("sleep")
        dateText:SetText(dayTitle(HB:DayTime(0)))

        big:SetText(Sleep.Describe(today.sleep))
        bar:SetProgress(goal > 0 and today.sleep / goal or 0)
        if goal > 0 and today.sleep >= goal then
            goalText:SetText(T.colorize("Goal reached", C.good) .. "  " .. Sleep.Describe(goal))
        else
            goalText:SetText(string.format("%d%% of your %s sleep goal",
                goal > 0 and math.floor(today.sleep / goal * 100) or 0, Sleep.Describe(goal)))
        end

        local c = Sleep.cache or {}
        if c.bed then
            stateText:SetText("In a sleeping bag")
        elseif c.resting then
            stateText:SetText("Resting at " .. tostring(c.where or "an inn"))
        else
            stateText:SetText("Not resting")
        end

        -- nil means rested XP does not apply at all (no GetXPExhaustion, or
        -- a capped character), so the row goes away entirely instead of
        -- sitting there at 0%, which would look like a sensor that broke.
        local rested = Sleep.RestedInfo()
        if rested then
            restedLabel:Show()
            restedText:Show()
            restedBar:Show()
            -- The bar runs to the cap, not to one level, so the cap is named too or
            -- "45%" sits over a bar a third full.
            local banked = string.format("%d%% of a level banked (max %d%%)",
                math.floor(rested.levels * 100 + 0.5),
                math.floor((Sleep.RESTED_CAP_LEVELS or 1.5) * 100 + 0.5))
            if rested.full then
                restedText:SetText(banked .. "  " .. T.colorize("at the cap", C.good))
            elseif rested.resting then
                restedText:SetText(banked .. "  " .. T.colorize(
                    "full in about " .. Sleep.DescribeLong(rested.secondsToFull), C.textFaint))
            else
                restedText:SetText(banked)
            end
            restedBar:SetProgress(rested.ofCap)
            hero:SetHeight(HERO_H_RESTED)
        else
            restedLabel:Hide()
            restedText:Hide()
            restedBar:Hide()
            hero:SetHeight(HERO_H)
        end

        local bedtime, wake, nights = Sleep:Rhythm(math.max(7, self.range))
        local sum = HB:Summarise("sleep", self.range, goal)
        stats[1]:Set(Sleep.FormatClock(bedtime), nights > 0 and ("avg of " .. nights) or "")
        stats[2]:Set(Sleep.FormatClock(wake))
        stats[3]:Set(sum.streak .. (sum.streak == 1 and " day" or " days"))
        stats[4]:Set(Sleep.Describe(sum.average), self.range .. "d")

        local entries = {}
        for _, e in ipairs(sum.series) do
            local day = HB:GetDay(e.key, false)
            local label
            if self.range <= 7 then
                label = e.isToday and "Today" or date("%a", e.time)
            else
                label = (date("%d", e.time):gsub("^0", ""))
            end
            -- Tooltip gets the night's actual hours, plus where it happened.
            local extra
            local log = day and day.sleepLog
            if log and #log > 0 then
                extra = {}
                for i = #log, math.max(1, #log - 3), -1 do
                    local s = log[i]
                    extra[#extra + 1] = string.format("%s - %s  %s%s",
                        clockOf(s.out), clockOf(s.back), Sleep.Describe(s.secs),
                        s.where and ("  (" .. s.where .. ")") or "")
                end
                if day.napSecs and day.napSecs > 60 then
                    extra[#extra + 1] = "napping " .. Sleep.Describe(day.napSecs)
                end
            end
            table.insert(entries, {
                value = e.value,
                label = label,
                title = dayTitle(e.time),
                highlight = e.isToday,
                extra = extra,
            })
        end
        chart:SetData(entries, goal)
        if sum.best > 0 then
            histSub:SetText(string.format("best %s  -  %d %s recorded",
                Sleep.Describe(sum.best), sum.activeDays,
                sum.activeDays == 1 and "night" or "nights"))
        else
            histSub:SetText("log out in an inn or a sleeping bag to record a night")
        end
    end

    page:SetScript("OnShow", function(self) self:Refresh() end)
    for _, evt in ipairs({ "SLEEP_UPDATED", "DAY_CHANGED", "GOAL_CHANGED", "SETTINGS_CHANGED" }) do
        HB:On(evt, function() page:Refresh() end)
    end
    return page
end
