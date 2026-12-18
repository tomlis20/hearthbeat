-- Hearthbeat goals: one place that knows what every metric is worth today.
--
-- A module becomes a tracked metric by declaring these in its definition:
--
--   metric     = "steps"            -- field it writes into the day record
--   unit       = "steps"            -- short word for the UI
--   Format     = function(v) end    -- value -> display string
--   goalStep / goalMin / goalMax    -- for the settings stepper
--
-- Everything else - progress, streaks, rings, goal alerts, the summary
-- page - is derived from that, so a new module needs no extra wiring.

local _, HB = ...

---------------------------------------------------------------------------
-- The metric list
---------------------------------------------------------------------------

-- Every registered module that tracks a daily number, in sidebar order.
function HB:Metrics()
    local out = {}
    for _, def in ipairs(self.moduleList) do
        if def.metric then table.insert(out, def) end
    end
    return out
end

-- Give a new character (or a new module) its starting goals. Called once
-- the character is known and before any module enables.
function HB:ApplyGoalDefaults()
    if not self.char then return end
    self.char.goals = self.char.goals or {}
    for _, def in ipairs(self:Metrics()) do
        if self.char.goals[def.metric] == nil and def.defaultGoal then
            self.char.goals[def.metric] = def.defaultGoal
        end
    end
end

function HB:FormatMetric(def, value)
    if def and def.Format then
        local ok, s = pcall(def.Format, value or 0)
        if ok and s then return s end
    end
    return HB.FormatNumber(value or 0)
end

-- Today's value, goal and fraction of goal for a metric module.
function HB:Progress(def)
    local day = self:GetDay(self:TodayKey(), false)
    local value = (day and day[def.metric]) or 0
    local goal = self:GetGoal(def.metric)
    local fraction = (goal > 0) and (value / goal) or 0
    return value, goal, fraction
end

---------------------------------------------------------------------------
-- Goal alerts
--
-- Each metric congratulates you once per day, the first time it crosses its
-- goal. The flag lives in the day record, so a reload or a relog does not
-- replay yesterday's fanfare. Closing every ring earns one extra line.
---------------------------------------------------------------------------

local function alertsOn()
    local s = HB.db and HB.db.settings
    return not s or s.alerts ~= false
end

local function playChime()
    if not alertsOn() then return end
    -- Sound kits differ between builds, so never let a missing one error.
    if type(SOUNDKIT) == "table" and SOUNDKIT.IG_QUEST_LIST_COMPLETE then
        pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE)
    end
end

-- Call after changing any metric. Fires GOAL_MET / ALL_GOALS_MET at most
-- once each per day.
function HB:CheckGoals()
    if not self.char then return end
    local day = self:GetDay(self:TodayKey(), true)
    if not day then return end
    day.met = day.met or {}

    local metrics = self:Metrics()
    if #metrics == 0 then return end

    local allMet = true
    for _, def in ipairs(metrics) do
        local value, goal, fraction = self:Progress(def)
        local met = goal > 0 and value >= goal
        if met and not day.met[def.metric] then
            day.met[def.metric] = true
            playChime()
            self:Fire("GOAL_MET", def, value, goal)
        end
        if not met then allMet = false end
        -- (fraction unused here, but kept so the contract is obvious)
        local _ = fraction
    end

    if allMet and not day.met.all then
        day.met.all = true
        self:Fire("ALL_GOALS_MET", #metrics)
    end
end

-- Has a metric already hit its goal today?
function HB:GoalMetToday(metric)
    local day = self:GetDay(self:TodayKey(), false)
    return (day and day.met and day.met[metric]) and true or false
end

---------------------------------------------------------------------------
-- A day's overall score: how many rings are closed, and how full they are.
---------------------------------------------------------------------------
function HB:DayScore(key)
    local day = self:GetDay(key or self:TodayKey(), false)
    local metrics = self:Metrics()
    local closed, sum = 0, 0
    for _, def in ipairs(metrics) do
        local value = (day and day[def.metric]) or 0
        local goal = self:GetGoal(def.metric)
        local f = (goal > 0) and math.min(1, value / goal) or 0
        sum = sum + f
        if f >= 1 then closed = closed + 1 end
    end
    return closed, #metrics, (#metrics > 0) and (sum / #metrics) or 0
end
