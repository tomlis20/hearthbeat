-- Food module: badge tile and dashboard page.
--
-- The page answers the three questions a diet view should: what did you eat,
-- how often, and was any of it varied. No calories, no good-or-bad scoring -
-- the game has no opinion on whether pie is worse than fish, and neither
-- does this.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local Food = HB:GetModule("food")
local sp = T.space

local function dayTitle(t)
    return (date("%A %d %B", t):gsub(" 0", " "))
end

---------------------------------------------------------------------------
-- Stacked share bar: the "diet" at a glance
---------------------------------------------------------------------------
local function DietBar(parent, height)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(height or 14)
    T.Fill(f, C.track, "BACKGROUND")
    f.rows = {}

    function f:SetBreakdown(rows, total)
        for _, seg in ipairs(self.rows) do seg:Hide() end
        if total <= 0 then return end
        local w = self:GetWidth() or 0
        if w <= 0 then return end
        local x = 0
        for i, row in ipairs(rows) do
            local seg = self.rows[i]
            if not seg then
                seg = self:CreateTexture(nil, "ARTWORK")
                self.rows[i] = seg
            end
            local segW = (i == #rows) and (w - x) or (w * row.share)
            seg:ClearAllPoints()
            seg:SetPoint("TOPLEFT", self, "TOPLEFT", x, 0)
            seg:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", x, 0)
            seg:SetWidth(math.max(1, segW))
            seg:SetColorTexture(row.color[1], row.color[2], row.color[3], 1)
            seg:Show()
            x = x + segW
        end
    end

    return f
end

---------------------------------------------------------------------------
-- Badge tile
---------------------------------------------------------------------------
function Food:CreateBadgeTile(parent)
    local tile = CreateFrame("Frame", nil, parent)
    tile:SetSize(100, 30)

    tile.icon = T.Icon(tile, self.icon, 22)
    tile.icon:SetPoint("LEFT", tile, "LEFT", 0, 0)

    tile.value = T.Text(tile, T.type.badge, C.text)
    tile.value:SetPoint("TOPLEFT", tile.icon, "TOPRIGHT", sp(2), 1)

    tile.unit = T.Text(tile, T.type.caption, C.textFaint)
    tile.unit:SetPoint("BOTTOMLEFT", tile.value, "BOTTOMRIGHT", sp(1), 1)
    tile.unit:SetText("meals")

    tile.bar = W.ProgressBar(tile, self.color, 3)
    tile.bar:SetDoneColor(C.good)
    tile.bar:SetPoint("BOTTOMLEFT", tile.icon, "BOTTOMRIGHT", sp(2), 0)
    tile.bar:SetPoint("RIGHT", tile, "RIGHT", 0, 0)

    function tile:Refresh()
        local today = Food:GetToday()
        local goal = HB:GetGoal("meals")
        self.value:SetText(HB.FormatNumber(today.meals))
        self.unit:SetText(today.meals == 1 and "meal" or "meals")
        self.bar:SetProgress(goal > 0 and today.meals / goal or 0)
        local eating = Food.eating
        self.icon:SetDesaturated(not eating)
        self.icon:SetAlpha(eating and 1 or 0.75)
        local needed = 22 + sp(2) + (self.value:GetStringWidth() or 0)
            + sp(1) + (self.unit:GetStringWidth() or 0)
        self:SetWidth(math.max(86, math.ceil(needed)))
        if parent.Layout then parent:Layout() end
    end

    function tile:FillTooltip(tt)
        local today = Food:GetToday()
        local goal = HB:GetGoal("meals")
        local col = Food.color
        tt:AddLine("Eaten today", 1, 1, 1)
        tt:AddDoubleLine(HB.FormatNumber(today.meals) .. " / " .. HB.FormatNumber(goal),
            string.format("%d%%", goal > 0 and math.floor(today.meals / goal * 100) or 0),
            col[1], col[2], col[3], col[1], col[2], col[3])
        if today.drinks > 0 then
            tt:AddDoubleLine("Drinks", HB.FormatNumber(today.drinks),
                C.textDim[1], C.textDim[2], C.textDim[3], 1, 1, 1)
        end
        local rows, total = Food:Breakdown(HB:TodayKey())
        if total > 0 then
            tt:AddLine(" ")
            for i, row in ipairs(rows) do
                if i > 4 then break end
                tt:AddDoubleLine(row.label, row.count,
                    row.color[1], row.color[2], row.color[3], 1, 1, 1)
            end
        end
        if Food.eating and Food.eatingWhat then
            tt:AddLine(" ")
            tt:AddLine("Eating " .. Food.eatingWhat, C.good[1], C.good[2], C.good[3])
        end
    end

    HB:On("FOOD_UPDATED", function() tile:Refresh() end)
    HB:On("DAY_CHANGED", function() tile:Refresh() end)
    HB:On("GOAL_CHANGED", function() tile:Refresh() end)
    HB:On("SETTINGS_CHANGED", function() tile:Refresh() end)
    tile:Refresh()
    return tile
end

---------------------------------------------------------------------------
-- Dashboard page
---------------------------------------------------------------------------
function Food:CreatePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    local accent = self.color
    page.range = 7

    local title = T.Text(page, T.type.heading, C.gold)
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    title:SetText("Food")
    local dateText = T.Text(page, T.type.small, C.textDim, "RIGHT")
    dateText:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, -5)

    -- Hero: today's meals
    local hero = W.Card(page)
    hero:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -sp(3))
    hero:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    hero:SetHeight(112)

    local big = T.Text(hero, T.type.hero, C.text)
    big:SetPoint("TOPLEFT", hero, "TOPLEFT", sp(4), -sp(4))
    local bigUnit = T.Text(hero, T.type.body, C.textDim)
    bigUnit:SetPoint("BOTTOMLEFT", big, "BOTTOMRIGHT", sp(2), 4)
    bigUnit:SetText("eaten today")

    local bar = W.ProgressBar(hero, accent, 6)
    bar:SetDoneColor(C.good)
    bar:SetPoint("TOPLEFT", big, "BOTTOMLEFT", 0, -sp(3))
    bar:SetPoint("RIGHT", hero, "RIGHT", -sp(4), 0)

    local goalText = T.Text(hero, T.type.small, C.textDim)
    goalText:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -sp(2))

    local stateText = T.Text(hero, T.type.small, C.textFaint, "RIGHT")
    stateText:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -sp(2))

    -- Stats
    local statsRow = CreateFrame("Frame", nil, page)
    statsRow:SetPoint("TOPLEFT", hero, "BOTTOMLEFT", 0, -sp(3))
    statsRow:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    statsRow:SetHeight(40)
    local stats = {
        W.Stat(statsRow, "Drinks"),
        W.Stat(statsRow, "Time eating"),
        W.Stat(statsRow, "Variety"),
        W.Stat(statsRow, "Favourite"),
    }
    statsRow:SetScript("OnSizeChanged", function(self, w)
        local colW = (w or self:GetWidth() or 0) / #stats
        for i, st in ipairs(stats) do
            st:ClearAllPoints()
            st:SetPoint("TOPLEFT", self, "TOPLEFT", (i - 1) * colW + sp(1), 0)
            st:SetWidth(colW - sp(2))
        end
    end)

    -- Diet breakdown
    local diet = W.Card(page)
    diet:SetPoint("TOPLEFT", statsRow, "BOTTOMLEFT", 0, -sp(2))
    diet:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    diet:SetHeight(104)

    local dietTitle = T.Text(diet, T.type.title, C.goldDim)
    dietTitle:SetPoint("TOPLEFT", diet, "TOPLEFT", sp(4), -sp(3))
    dietTitle:SetText("Diet")

    local dietSub = T.Text(diet, T.type.small, C.textDim, "RIGHT")
    dietSub:SetPoint("TOPRIGHT", diet, "TOPRIGHT", -sp(4), -sp(3))

    local dietBar = DietBar(diet, 14)
    dietBar:SetPoint("TOPLEFT", dietTitle, "BOTTOMLEFT", 0, -sp(3))
    dietBar:SetPoint("RIGHT", diet, "RIGHT", -sp(4), 0)

    -- Legend: up to six groups, two rows of three
    local legend = {}
    for i = 1, 6 do
        local item = CreateFrame("Frame", nil, diet)
        item:SetSize(100, 14)
        item.swatch = item:CreateTexture(nil, "ARTWORK")
        item.swatch:SetSize(8, 8)
        item.swatch:SetPoint("LEFT")
        item.text = T.Text(item, T.type.caption, C.textDim)
        item.text:SetPoint("LEFT", item.swatch, "RIGHT", sp(1), 0)
        item:Hide()
        legend[i] = item
    end
    diet:SetScript("OnSizeChanged", function(self)
        local w = (self:GetWidth() or 0) - sp(8)
        if w <= 0 then return end
        local colW = w / 3
        for i, item in ipairs(legend) do
            local rowIdx = math.floor((i - 1) / 3)
            local colIdx = (i - 1) % 3
            item:ClearAllPoints()
            item:SetPoint("TOPLEFT", dietBar, "BOTTOMLEFT", colIdx * colW, -sp(2) - rowIdx * 16)
            item:SetWidth(colW - sp(1))
        end
    end)

    -- History
    local hist = W.Card(page)
    hist:SetPoint("TOPLEFT", diet, "BOTTOMLEFT", 0, -sp(2))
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
        local today = Food:GetToday()
        local goal = HB:GetGoal("meals")
        dateText:SetText(dayTitle(HB:DayTime(0)))

        big:SetText(HB.FormatNumber(today.meals))
        bigUnit:SetText(today.meals == 1 and "eaten today" or "eaten today")
        bar:SetProgress(goal > 0 and today.meals / goal or 0)
        if goal > 0 and today.meals >= goal then
            goalText:SetText(T.colorize("Goal reached", C.good) .. "  "
                .. HB.FormatNumber(goal) .. " meals")
        else
            goalText:SetText(string.format("%d%% of a %s meal goal",
                goal > 0 and math.floor(today.meals / goal * 100) or 0, HB.FormatNumber(goal)))
        end
        stateText:SetText(Food.eating and ("Eating " .. tostring(Food.eatingWhat or "")) or "")

        local rows, total = Food:Breakdown(HB:TodayKey())
        stats[1]:Set(HB.FormatNumber(today.drinks))
        stats[2]:Set(HB.FormatDuration(today.eatSecs or 0))
        stats[3]:Set(#rows .. " of " .. #HB.Food.GROUPS, "groups")
        local fav = today.favourite
        if fav and #fav > 16 then fav = fav:sub(1, 15) .. "..." end
        stats[4]:Set(fav or "-")

        dietBar:SetBreakdown(rows, total)
        dietSub:SetText(total > 0 and (HB.FormatNumber(total) .. " items") or "nothing yet today")
        for i, item in ipairs(legend) do
            local row = rows[i]
            if row then
                item.swatch:SetColorTexture(row.color[1], row.color[2], row.color[3], 1)
                item.text:SetText(string.format("%s  %d%%", row.label,
                    math.floor(row.share * 100 + 0.5)))
                item:Show()
            else
                item:Hide()
            end
        end

        local sum = HB:Summarise("meals", self.range, goal)
        local entries = {}
        for _, e in ipairs(sum.series) do
            local label
            if self.range <= 7 then
                label = e.isToday and "Today" or date("%a", e.time)
            else
                label = (date("%d", e.time):gsub("^0", ""))
            end
            local dayRows, dayTotal = Food:Breakdown(e.key)
            local extra
            if dayTotal > 0 then
                extra = {}
                for i, row in ipairs(dayRows) do
                    if i > 4 then break end
                    extra[#extra + 1] = row.label .. "  " .. row.count
                end
            end
            table.insert(entries, {
                value = math.floor(e.value),
                label = label,
                title = dayTitle(e.time),
                highlight = e.isToday,
                extra = extra,
            })
        end
        chart:SetData(entries, goal)
        if sum.best > 0 then
            histSub:SetText(string.format("best %s  -  %s in total",
                HB.FormatNumber(sum.best), HB.FormatNumber(sum.total)))
        else
            histSub:SetText("eat something to start the log")
        end
    end

    page:SetScript("OnShow", function(self) self:Refresh() end)
    for _, evt in ipairs({ "FOOD_UPDATED", "DAY_CHANGED", "GOAL_CHANGED", "SETTINGS_CHANGED" }) do
        HB:On(evt, function() page:Refresh() end)
    end
    return page
end
