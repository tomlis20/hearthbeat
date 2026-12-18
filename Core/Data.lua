-- Hearthbeat data: SavedVariables, characters, days.
--
-- HearthbeatDB = {
--   schema = 1,
--   settings = { badge = {...}, window = {...}, units = "metric" },
--   characters = {
--     [charKey] = {
--       name, realm, class,
--       goals = { steps = 10000 },
--       days = { ["2026-12-18"] = {
--         steps = 0, dist = 0, active = 0, swim = 0,   -- Steps
--         sleep = 0, napSecs = 0, sleepLog = {},       -- Sleep
--         meals = 0, foodLog = {},                     -- Food
--         met = { steps = true },                      -- goals already cheered
--       } },
--     },
--   },
-- }
--
-- Every metric lives in the day record, so a future module (water, food,
-- sleep...) just adds its own fields to the same day.

local _, HB = ...

local SCHEMA = 1

local DEFAULT_SETTINGS = {
    units = "metric",          -- "metric" (km) or "imperial" (mi)
    debug = false,
    alerts = true,             -- celebrate when a daily goal is reached
    badge = { shown = true, locked = false, scale = 1, point = nil },
    window = { scale = 1, width = 820, height = 580, point = nil, page = "summary" },
}

local DEFAULT_GOALS = { steps = 10000 }

local function applyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            if type(v) == "table" then
                target[k] = {}
                applyDefaults(target[k], v)
            else
                target[k] = v
            end
        elseif type(v) == "table" and type(target[k]) == "table" then
            applyDefaults(target[k], v)
        end
    end
end

---------------------------------------------------------------------------
-- Dates. Days roll over at local midnight, like a phone health app.
---------------------------------------------------------------------------

-- Key for a day `offset` days from today (0 = today, 1 = yesterday).
-- Anchored at noon so daylight-saving shifts never skip or repeat a day.
function HB:DayKey(offset)
    local t = date("*t")
    t.hour, t.min, t.sec = 12, 0, 0
    local noon = time(t)
    return date("%Y-%m-%d", noon - (offset or 0) * 86400)
end

function HB:TodayKey()
    return self:DayKey(0)
end

function HB:DayTime(offset)
    local t = date("*t")
    t.hour, t.min, t.sec = 12, 0, 0
    return time(t) - (offset or 0) * 86400
end

---------------------------------------------------------------------------
-- Database
---------------------------------------------------------------------------

local function characterKey()
    local name = HB.SafeCall(UnitName, "player") or "Unknown"
    local realm = HB.SafeCall(GetNormalizedRealmName) or HB.SafeCall(GetRealmName) or "Realm"
    return name .. "-" .. realm, name, realm
end

function HB:InitDB()
    HearthbeatDB = HearthbeatDB or {}
    local db = HearthbeatDB
    db.schema = db.schema or SCHEMA
    db.settings = db.settings or {}
    applyDefaults(db.settings, DEFAULT_SETTINGS)
    db.characters = db.characters or {}
    self.db = db
end

-- Called at PLAYER_LOGIN, once the character's name is known.
function HB:InitCharacter()
    local key, name, realm = characterKey()
    local c = self.db.characters[key]
    if not c then
        c = {}
        self.db.characters[key] = c
    end
    c.name, c.realm = name, realm
    local _, class = HB.SafeCall(UnitClass, "player")
    c.class = class or c.class
    c.goals = c.goals or {}
    applyDefaults(c.goals, DEFAULT_GOALS)
    c.days = c.days or {}
    self.charKey = key
    self.char = c
end

-- Day record for a key, created on demand when `create` is true.
-- Forever reports an empty realm name, so the stored key is "Name-" and a
-- naive label reads "Name - ". Show just the name unless a realm exists.
-- The key itself is left alone so existing history keeps matching.
function HB:CharLabel()
    local c = self.char
    if not c then return "" end
    if c.realm and c.realm ~= "" then
        return c.name .. " - " .. c.realm
    end
    return c.name or ""
end

function HB:GetDay(key, create)
    if not self.char then return nil end
    local d = self.char.days[key]
    if not d and create then
        d = {}
        self.char.days[key] = d
    end
    return d
end

function HB:GetToday()
    return self:GetDay(self:TodayKey(), true)
end

function HB:GetGoal(metric)
    return self.char and self.char.goals[metric] or DEFAULT_GOALS[metric] or 0
end

function HB:SetGoal(metric, value)
    if not self.char then return end
    self.char.goals[metric] = value
    self:Fire("GOAL_CHANGED", metric, value)
end

---------------------------------------------------------------------------
-- History helpers shared by every metric
---------------------------------------------------------------------------

-- Oldest first. Each entry: { key, time, value, isToday }
function HB:GetSeries(metric, numDays)
    local out = {}
    for offset = numDays - 1, 0, -1 do
        local key = self:DayKey(offset)
        local day = self:GetDay(key, false)
        table.insert(out, {
            key = key,
            time = self:DayTime(offset),
            value = day and day[metric] or 0,
            isToday = offset == 0,
        })
    end
    return out
end

-- Summary over a series: average (of days up to and including today that
-- have any data, or all days), best, total, and current goal streak.
function HB:Summarise(metric, numDays, goal)
    local series = self:GetSeries(metric, numDays)
    local total, best, bestKey, counted = 0, 0, nil, 0
    for _, e in ipairs(series) do
        total = total + e.value
        if e.value > best then best, bestKey = e.value, e.key end
        if e.value > 0 then counted = counted + 1 end
    end
    local streak = self:GetStreak(metric, goal)
    return {
        series = series,
        total = total,
        average = counted > 0 and (total / counted) or 0,
        best = best,
        bestKey = bestKey,
        activeDays = counted,
        streak = streak,
    }
end

-- Consecutive days meeting the goal, counting back from yesterday, plus
-- today once today's goal is met (so an unfinished today never breaks it).
function HB:GetStreak(metric, goal)
    if not goal or goal <= 0 then return 0 end
    local streak = 0
    for offset = 1, 3650 do
        local day = self:GetDay(self:DayKey(offset), false)
        if day and (day[metric] or 0) >= goal then
            streak = streak + 1
        else
            break
        end
    end
    local today = self:GetDay(self:TodayKey(), false)
    if today and (today[metric] or 0) >= goal then streak = streak + 1 end
    return streak
end

---------------------------------------------------------------------------
-- Units
---------------------------------------------------------------------------
local YARD_TO_M = 0.9144

function HB:FormatDistance(yards)
    local metres = (yards or 0) * YARD_TO_M
    if self.db and self.db.settings.units == "imperial" then
        return string.format("%.2f mi", metres / 1609.344)
    end
    if metres < 1000 then
        return string.format("%d m", math.floor(metres + 0.5))
    end
    return string.format("%.2f km", metres / 1000)
end
