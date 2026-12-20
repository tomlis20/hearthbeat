-- Hearthbeat records: the lifetime numbers, the ones worth chasing.
--
-- HB:Summarise already reports the best day in a window, which is what the
-- history charts draw, but a personal best is a different question - the
-- best day there has ever been - and a window cannot answer it. A 30-day
-- chart has forgotten last spring's 18,000-step walk, so a 12,000-step
-- afternoon would announce itself as a record and the one number a player
-- is meant to chase would quietly reset every month. Everything here walks
-- the whole history instead.
--
-- The "already celebrated" flag lives in the day record it was set on
-- (day.rec, mirroring day.met in Core/Goals.lua) rather than in a table of
-- records of its own, so a record and the day that holds it cannot drift
-- apart: clear the history and the flags go with it, and a reload or a
-- relog never replays this morning's fanfare.

local _, HB = ...

local DAY = 86400

---------------------------------------------------------------------------
-- Cache
--
-- HB:CheckRecords rides the same refresh tick as the goal check - four
-- times a second while you are moving - and a year of play is 365 day
-- records, so rescanning the lot once per metric per tick is work nobody
-- asked for.
--
-- What is cached is deliberately only the *finished* days. Today's number
-- is read live on top of it, so no cache can ever show a stale today while
-- the player is walking, and the only thing that retires the scan is
-- midnight. `false` means "scanned, nothing there": a metric with no
-- history at all must not be rescanned every tick just because the last
-- scan came back empty.
---------------------------------------------------------------------------
local cache = {}          -- metric -> best finished day, or false for none
local perfectDays = nil   -- days before today with every ring closed
local cacheChar = nil     -- whose records the cache describes

local function dropCache()
    cache = {}
    perfectDays = nil
end

-- One session normally sees one character, but the add-on's own tests swap
-- the character in place and a cache that outlived the swap would hand the
-- new one the old one's records.
local function syncCharacter()
    if cacheChar ~= HB.charKey then
        cacheChar = HB.charKey
        dropCache()
    end
end

-- Epoch for a day key, rebuilt the same way HB:DayKey wrote it: anchored at
-- noon, so formatting it back into a date cannot land on the day before
-- across a daylight-saving shift. nil for anything that is not a day key -
-- SavedVariables are a plain text file players do edit.
local function keyTime(key)
    local y, m, d = tostring(key):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return nil end
    return time({ year = tonumber(y), month = tonumber(m), day = tonumber(d),
                  hour = 12, min = 0, sec = 0 })
end

---------------------------------------------------------------------------
-- History
---------------------------------------------------------------------------

-- Every day this character has a record for, oldest first. "YYYY-MM-DD"
-- sorts chronologically as text, which is the whole reason the keys are
-- written zero-padded, so no date maths is needed to order them.
function HB:AllDayKeys()
    local out = {}
    if not self.char or not self.char.days then return out end
    for key in pairs(self.char.days) do
        table.insert(out, key)
    end
    table.sort(out)
    return out
end

-- Best of the finished days for a metric: everything before today, so
-- today's in-progress number has something to be compared against that is
-- not itself. nil when no earlier day holds anything - beating nothing is
-- not a record, and that distinction is what keeps day one quiet.
local function finishedBest(metric)
    syncCharacter()
    local hit = cache[metric]
    if hit ~= nil then return hit or nil end

    local todayKey = HB:TodayKey()
    local best = nil
    for _, key in ipairs(HB:AllDayKeys()) do
        if key ~= todayKey then
            local day = HB:GetDay(key, false)
            local value = (day and day[metric]) or 0
            if value > 0 and (not best or value > best.value) then
                best = { value = value, key = key, time = keyTime(key) }
            end
        end
    end
    cache[metric] = best or false
    return best
end

-- The best day ever for a metric, today included: { value, key, time }, or
-- nil if this character has never recorded any of it.
function HB:Record(metric)
    if not metric or not self.char then return nil end
    local best = finishedBest(metric)
    local day = self:GetDay(self:TodayKey(), false)
    local today = (day and day[metric]) or 0
    -- Today takes the record only by beating it outright. On a tie the day
    -- that got there first keeps it, which is also what stops the card
    -- flipping its date to "today" the moment today merely draws level.
    if today > 0 and (not best or today > best.value) then
        return { value = today, key = self:TodayKey(), time = self:DayTime(0) }
    end
    if not best then return nil end
    -- A copy: the cached record is shared by every caller, and one of them
    -- editing it would quietly rewrite everyone else's.
    return { value = best.value, key = best.key, time = best.time }
end

-- How many days ever had every ring closed. Scored against today's goals,
-- the same way the week strip scores its cells - history is a record of
-- what was done, not of what the goals were at the time.
function HB:PerfectDays()
    if not self.char then return 0 end
    syncCharacter()
    local todayKey = self:TodayKey()
    if not perfectDays then
        perfectDays = 0
        for _, key in ipairs(self:AllDayKeys()) do
            if key ~= todayKey then
                local closed, total = self:DayScore(key)
                if total > 0 and closed == total then
                    perfectDays = perfectDays + 1
                end
            end
        end
    end
    -- Today is counted live, so the last ring closing shows up straight
    -- away rather than at the next midnight.
    local closed, total = self:DayScore(todayKey)
    return perfectDays + ((total > 0 and closed == total) and 1 or 0)
end

-- The longest run of consecutive goal-meeting days there has ever been.
-- HB:GetStreak answers "how long is the run you are on", which is the
-- number the pages already show; this is the one to beat.
--
-- Not cached: it is not on the refresh tick, and its answer moves with
-- today's live value, so a cache would need dropping on every tick anyway.
function HB:BestStreak(metric, goal)
    if not goal or goal <= 0 then return 0 end
    local best, run, prev = 0, 0, nil
    for _, key in ipairs(self:AllDayKeys()) do
        local day = self:GetDay(key, false)
        local t = keyTime(key)
        if day and (day[metric] or 0) >= goal then
            -- A day only extends the run if it directly follows the last
            -- one that met the goal. Both stamps are anchored at noon, so
            -- consecutive days are 86400 apart give or take the hour a
            -- daylight-saving shift moves them; a wider gap is a gap in the
            -- history, and days missing from it never met any goal.
            if prev and t and math.abs(t - prev - DAY) <= 3600 then
                run = run + 1
            else
                run = 1
            end
            if run > best then best = run end
            prev = t
        else
            run, prev = 0, nil
        end
    end
    return best
end

---------------------------------------------------------------------------
-- Record alerts
--
-- Each metric announces a new lifetime best once per day, the first time
-- today's number passes everything before it. Once per day and not once per
-- improvement: a step record beaten at noon would otherwise re-announce
-- itself every quarter second for the rest of the afternoon.
---------------------------------------------------------------------------

-- Call after changing any metric. Fires RECORD_SET at most once per metric
-- per day.
function HB:CheckRecords()
    if not self.char then return end
    local day = self:GetDay(self:TodayKey(), true)
    if not day then return end
    day.rec = day.rec or {}

    for _, def in ipairs(self:Metrics()) do
        local metric = def.metric
        if not day.rec[metric] then
            local value = day[metric] or 0
            -- Nothing recorded yet is not a record attempt; leaving the
            -- flag down keeps the first real number of the day eligible.
            if value > 0 then
                local best = finishedBest(metric)
                if not best then
                    -- Day one. There is nothing to beat, so the flag goes
                    -- down in silence: a new character who walks ten yards
                    -- should not be congratulated on three lifetime
                    -- records before it has left the starting zone.
                    day.rec[metric] = true
                elseif value > best.value then
                    day.rec[metric] = true
                    -- Today owns this metric's record from here on, so
                    -- nothing derived from the old scan can be left to
                    -- disagree with the day that just beat it.
                    dropCache()
                    self:Fire("RECORD_SET", def, value, best.value)
                end
            end
        end
    end
end

-- Has a metric already taken its record today?
function HB:RecordSetToday(metric)
    local day = self:GetDay(self:TodayKey(), false)
    return (day and day.rec and day.rec[metric]) and true or false
end

---------------------------------------------------------------------------
-- Wiring
--
-- The same events the summary page listens to, for the same reason: they
-- are the ones that mean a metric moved. Hooked here rather than called
-- from HB:CheckGoals so the two celebrations stay independent - HB:Fire
-- swallows a failing callback one at a time, but a record check called from
-- inside the goal check would ride on whether that one got that far.
--
-- The cache has to be dropped *before* anything reacts to the day changing,
-- which is why these handlers are registered first: at midnight the day
-- that was "today", and so excluded from the scan, becomes the history to
-- beat. A record check running against the stale scan would compare today
-- against the best of everything except yesterday, and hand out a record
-- for a number yesterday already passed.
---------------------------------------------------------------------------
HB:On("DAY_CHANGED", dropCache)
-- A changed goal changes what a perfect day is worth counting as.
HB:On("GOAL_CHANGED", dropCache)

for _, evt in ipairs({ "STEPS_UPDATED", "SLEEP_UPDATED", "FOOD_UPDATED", "DAY_CHANGED" }) do
    HB:On(evt, function() HB:CheckRecords() end)
end
