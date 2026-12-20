-- Hearthbeat sleep maths: deciding what counts as a night's sleep, and
-- which day it belongs to. Pure Lua, no game API, so Tests/ can run it.
--
-- The rule, in plain words: you were asleep if you logged out somewhere
-- restful (an inn, a city, a bedroll) and came back later. A few seconds is
-- a reload, not a nap; three days is a holiday, not a lie-in.

local _, HB = ...

local Sleep = HB.Sleep or {}
HB.Sleep = Sleep

Sleep.MIN_SECONDS = 10 * 60          -- under 10 minutes is a relog
Sleep.MAX_SECONDS = 16 * 3600        -- over 16 hours you were away, not asleep
Sleep.LONG_LIE_IN = 12 * 3600        -- flagged in the UI as unusually long

-- Verdicts, so the UI can explain itself rather than silently dropping data.
-- "slept"      counted
-- "awake"      logged out somewhere with no bed
-- "blink"      too short to be sleep
-- "away"       longer than a plausible night
-- "invalid"    missing or nonsensical timestamps
-- Judge a span that has already been measured. Kept separate from Measure
-- because the real sensor times the night on the server clock and only needs
-- the verdict, not another subtraction.
function Sleep.Judge(seconds, resting)
    if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 then
        return 0, "invalid"
    end
    if not resting then return seconds, "awake" end
    if seconds < Sleep.MIN_SECONDS then return seconds, "blink" end
    if seconds > Sleep.MAX_SECONDS then return seconds, "away" end
    return seconds, "slept"
end

function Sleep.Measure(outTime, inTime, resting)
    if type(outTime) ~= "number" or type(inTime) ~= "number"
        or outTime <= 0 or inTime <= 0 or inTime < outTime then
        return 0, "invalid"
    end
    return Sleep.Judge(inTime - outTime, resting)
end

-- Which day a night belongs to. A phone health app files last night's sleep
-- under the morning you woke up, so 23:40 -> 07:20 is all "today".
-- dayKeyOf(epoch) must return the day key for a timestamp.
function Sleep.AttributeTo(inTime, dayKeyOf)
    return dayKeyOf(inTime)
end

-- Human summary of a night, for tooltips: "7h 48m".
function Sleep.Describe(seconds)
    seconds = math.floor(seconds or 0)
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    if h > 0 then return string.format("%dh %02dm", h, m) end
    return string.format("%dm", m)
end

-- Describe() is right for a night, but the rested bank fills over days and
-- "864h 00m" is not an answer anyone can read off a screen, so anything of a
-- day or more is reported in days and hours instead.
function Sleep.DescribeLong(seconds)
    seconds = math.floor(seconds or 0)
    if seconds >= 86400 then
        local d = math.floor(seconds / 86400)
        local h = math.floor((seconds % 86400) / 3600)
        if h > 0 then return string.format("%dd %dh", d, h) end
        return string.format("%dd", d)
    end
    return Sleep.Describe(seconds)
end

-- A night's "quality", 0..1, judged only against the goal. Deliberately not
-- a deep-sleep model: the game cannot know, and pretending would be fiction.
function Sleep.Quality(seconds, goalSeconds)
    if not goalSeconds or goalSeconds <= 0 then return 0 end
    return math.min(1, (seconds or 0) / goalSeconds)
end

-- Average bedtime / wake time across sessions, as minutes past midnight.
-- Times near midnight are averaged on a circle, so 23:50 and 00:10 average
-- to midnight rather than to midday.
-- sessions: { { out = epoch, ["in"] = epoch }, ... }
-- minutesOf(epoch) must return minutes past local midnight.
function Sleep.AverageClock(sessions, field, minutesOf)
    local n = 0
    local sumSin, sumCos = 0, 0
    for _, s in ipairs(sessions or {}) do
        local t = s[field]
        if type(t) == "number" and t > 0 then
            local angle = (minutesOf(t) / 1440) * 2 * math.pi
            sumSin = sumSin + math.sin(angle)
            sumCos = sumCos + math.cos(angle)
            n = n + 1
        end
    end
    if n == 0 then return nil end
    if math.abs(sumSin) < 1e-9 and math.abs(sumCos) < 1e-9 then return nil end
    local mean = math.atan2(sumSin / n, sumCos / n)
    if mean < 0 then mean = mean + 2 * math.pi end
    return math.floor((mean / (2 * math.pi)) * 1440 + 0.5) % 1440
end

function Sleep.FormatClock(minutes)
    if not minutes then return "-" end
    return string.format("%02d:%02d", math.floor(minutes / 60) % 24, minutes % 60)
end

---------------------------------------------------------------------------
-- Rested XP
--
-- Sleeping in an inn is how a levelling character banks rested XP, and the
-- sensor already knows when and where you slept, so projecting that bank
-- forward is the one thing this module can tell a player that stays useful
-- after the joke wears off.
--
-- Both numbers below are Classic-era values and are UNVERIFIED on Forever.
-- They are what vanilla did, taken from how the game behaved rather than
-- from this client's own code or any Forever documentation, so they are a
-- hint in the same sense as Sleep.BED_SPELL_IDS over in Sleep.lua: nothing
-- recorded depends on them. Get them wrong and a projected "full in 5d" is
-- wrong; the sleep log, the rings and the rested figure actually read from
-- GetXPExhaustion are all unaffected. They are deliberately the only place
-- the rate lives, so a player who times the real rate in game can correct
-- it in one edit and every readout follows.
Sleep.RESTED_RATE_LEVELS  = 0.05          -- a level's XP banked per...
Sleep.RESTED_RATE_SECONDS = 8 * 3600      -- ...this long resting: 5% per 8h
Sleep.RESTED_CAP_LEVELS   = 1.5           -- the bank stops at 1.5 levels
Sleep.RESTED_LEVELS_PER_SECOND = Sleep.RESTED_RATE_LEVELS / Sleep.RESTED_RATE_SECONDS

-- Project the rested bank forward.
--
--   restedXP         rested XP banked now (GetXPExhaustion)
--   xpMax            XP needed to finish this level (UnitXPMax)
--   levelsPerSecond  accrual rate, defaulting to the constant above
--
-- Returns nil when xpMax is missing or zero, and that nil is the point
-- rather than an oversight: every field here is a ratio against a level's
-- worth of XP, so without a level's worth of XP the honest answer is
-- "unknown", not a row of zeroes. A character at the level cap reports
-- xpMax 0, which is how the UI knows to draw nothing at all instead of an
-- empty rested widget that reads as a bug.
function Sleep.RestedProjection(restedXP, xpMax, levelsPerSecond)
    if type(xpMax) ~= "number" or xpMax ~= xpMax or xpMax <= 0 then return nil end
    if type(restedXP) ~= "number" or restedXP ~= restedXP or restedXP < 0 then
        restedXP = 0
    end
    if type(levelsPerSecond) ~= "number" or levelsPerSecond ~= levelsPerSecond
        or levelsPerSecond <= 0 then
        levelsPerSecond = Sleep.RESTED_LEVELS_PER_SECOND
    end

    -- The client should never report more than the cap, but a bad read that
    -- did would otherwise draw a bar past the end of its own track.
    local capXP = xpMax * Sleep.RESTED_CAP_LEVELS
    local banked = math.min(restedXP, capXP)
    local levels = banked / xpMax
    local remainingLevels = math.max(0, Sleep.RESTED_CAP_LEVELS - levels)

    return {
        xp = banked,
        capXP = capXP,
        levels = levels,                              -- fraction of a level
        ofCap = levels / Sleep.RESTED_CAP_LEVELS,     -- 0..1 against the cap
        remaining = capXP - banked,
        full = remainingLevels <= 0,
        -- Rounded rather than floored. The rate is a fraction of a fraction,
        -- so the division lands a hair under a whole number as often as over
        -- it, and flooring turns an exact ten days into "9d 23h".
        secondsToFull = math.floor(remainingLevels / levelsPerSecond + 0.5),
    }
end
