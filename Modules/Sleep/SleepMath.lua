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
