-- Hearthbeat plausibility envelope: deciding whether a claim is possible.
--
-- Not whether it is true. It cannot be. Hearthbeat runs on the player's own
-- machine, so every number it reports can be edited by the player, and no
-- amount of signing fixes that - the client that would sign is the client
-- that lies. What this file does is cheaper and honest: it works out whether
-- a claim is arithmetically possible given a day only has 24 hours and a
-- character only moves so fast, and marks the ones that are not.
--
-- So the verdicts are about possibility, never honesty:
--
--   "ok"           inside what a day of play allows
--   "high"         possible, but implausible for one day
--   "impossible"   more than the game permits at all
--   "malformed"    not a well-formed claim; the caller drops it
--
-- Someone claiming 9,800 steps when they walked 4,200 passes every check
-- here, and that is the design working as intended. This is for friends and
-- guildmates who want to play honestly, the way a linked profession is.
--
-- Pure Lua, no game API, so Tests/ runs it directly.

local _, HB = ...

local Share = HB.Share or {}
HB.Share = Share

local Plausible = {}
Share.Plausible = Plausible

---------------------------------------------------------------------------
-- Where the numbers come from
--
-- These mirror the sensors' own tuning (Modules/Steps/Steps.lua,
-- Modules/Sleep/SleepMath.lua) rather than importing them, so this file
-- stays loadable on its own. They are ceilings, not targets: if a sensor's
-- tuning changes, these only need revisiting if the *maximum* moves.
---------------------------------------------------------------------------

-- Steps: the fastest a character moves on foot is MAX_FOOT_SPEED (15 yd/s,
-- which is already generous - 7 yd/s is a normal run) and the shortest
-- stride is WALK_STRIDE (1.25 yd). 15 / 1.25 = 12 steps a second is the most
-- the sensor can physically log.
Plausible.STEPS_PER_SECOND = 12

local DAY = 86400

Plausible.BOUNDS = {
    -- max:  above this the game cannot have produced it
    -- high: above this it is possible but wants flagging
    steps = {
        max  = DAY * Plausible.STEPS_PER_SECOND,   -- 1,036,800
        high = 252000,                             -- a full day of running
    },
    sleep = {
        max  = DAY,                                -- a day holds no more
        high = 16 * 3600,                          -- the sensor's own session cap
    },
    meals = {
        -- The eating aura runs about ten seconds, so this is the hard bound.
        max  = DAY / 10,                           -- 8,640
        high = 100,
    },
}

-- A metric this client does not have bounds for still gets a sane ceiling.
Plausible.DEFAULT_BOUND = { max = 1e9, high = 1e6 }

-- Hearthbeat did not exist before this, so no streak can reach past it.
Plausible.EPOCH = "2026-12-01"
Plausible.MAX_STREAK = 3650
Plausible.MAX_RINGS = 12

---------------------------------------------------------------------------
-- Time helpers that work both in the game and in a bare Lua test run.
---------------------------------------------------------------------------
local function clockNow(now)
    if type(now) == "number" then return now end
    local f = rawget(_G, "time") or (os and os.time)
    local ok, v = pcall(function() return f and f() or 0 end)
    return (ok and type(v) == "number") and v or 0
end

local function dateFn()
    return rawget(_G, "date") or (os and os.date)
end

local function timeFn()
    return rawget(_G, "time") or (os and os.time)
end

-- "YYYY-MM-DD" -> seconds at noon that day, or nil. Noon so a daylight
-- saving shift can never move it onto the day either side.
local function dayToTime(day)
    local y, m, d = tostring(day or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then return nil end
    local f = timeFn()
    if not f then return nil end
    local ok, t = pcall(f, {
        year = tonumber(y), month = tonumber(m), day = tonumber(d),
        hour = 12, min = 0, sec = 0,
    })
    if not ok or type(t) ~= "number" then return nil end
    return t
end

-- The day key `offset` seconds from `now`, or nil if the client has no
-- date(). Returning nil has to be safe: every caller treats "I cannot work
-- out what day it is" as "do not flag", because a missing clock is our
-- problem, not the sender's.
local function dayKeyAt(now, offset)
    local d = dateFn()
    if not d then return nil end
    local ok, s = pcall(d, "%Y-%m-%d", clockNow(now) + (offset or 0))
    if not ok or type(s) ~= "string" then return nil end
    if not s:match("^%d%d%d%d%-%d%d%-%d%d$") then return nil end
    return s
end

---------------------------------------------------------------------------
-- The check
---------------------------------------------------------------------------

local RANK = { ok = 0, high = 1, impossible = 2, malformed = 3 }

local function worse(a, b)
    return (RANK[b] or 0) > (RANK[a] or 0) and b or a
end

-- Plausible.Check(claim, dir, now) -> result
--
-- result = {
--   verdict = "ok" | "high" | "impossible" | "malformed",
--   reasons = { { metric = "steps", code = "...", text = "..." }, ... },
-- }
--
-- `claim` is whatever Codec.Decode* returned, so it is already structurally
-- sane; this adds the arithmetic. `now` is injectable so tests are not at the
-- mercy of the clock.
--
-- `dir` is a Codec.Directory. Nothing in here reads it at present - it held
-- the per-module goal bounds until that check was removed as wrong (see
-- below) - but it stays in the signature because per-metric ceilings belong
-- with the module that declares the metric, and that is where they will come
-- from when BOUNDS stops being enough.
function Plausible.Check(claim, dir, now)
    local reasons = {}
    local verdict = "ok"

    local function flag(level, metric, code, text)
        verdict = worse(verdict, level)
        if #reasons < 12 then
            table.insert(reasons, { metric = metric, code = code, text = text })
        end
    end

    if type(claim) ~= "table" or type(claim.metrics) ~= "table" or #claim.metrics == 0 then
        return { verdict = "malformed", reasons = {
            { code = "no_metrics", text = "Nothing in this claim could be read." },
        } }
    end
    if #claim.metrics > Plausible.MAX_RINGS then
        return { verdict = "malformed", reasons = {
            { code = "too_many_metrics", text = "More metrics than Hearthbeat tracks." },
        } }
    end

    -----------------------------------------------------------------------
    -- The day it claims to be about
    -----------------------------------------------------------------------
    -- The codec only ever hands us a string here, but Check is a public
    -- entry point and the whole point of this file is that it is handed
    -- hostile input. A day that is not a string is not compared, it is
    -- rejected: `claim.day > tomorrow` against a table throws.
    local day = nil
    if claim.day ~= nil then
        if type(claim.day) ~= "string" then
            flag("malformed", nil, "bad_day", "Unreadable date.")
        else
            day = claim.day
        end
    end

    if day then
        -- ISO dates sort correctly as strings, so this needs no arithmetic.
        -- A day of slack, because the sender's local day legitimately runs
        -- ahead of the receiver's across a timezone.
        local tomorrow = dayKeyAt(now, DAY)
        if tomorrow and day > tomorrow then
            flag("impossible", nil, "future_day", "Dated in the future.")
        end
        if day < Plausible.EPOCH then
            flag("impossible", nil, "before_epoch",
                "Dated before Hearthbeat existed.")
        end
    end

    -----------------------------------------------------------------------
    -- Each metric against its own ceiling
    -----------------------------------------------------------------------
    local byId = {}
    for _, m in ipairs(claim.metrics) do
        -- A metric entry that is not a table cannot even be indexed, let
        -- alone checked.
        local id = (type(m) == "table") and m.id or nil
        if type(id) ~= "string" then
            flag("malformed", nil, "bad_metric", "A metric that could not be read.")
        elseif byId[id] then
            flag("malformed", id, "duplicate_metric", "The same metric twice.")
        else
            byId[id] = m
            local value, goal = tonumber(m.value), tonumber(m.goal)
            if not value or not goal or value < 0 or goal <= 0 then
                flag("malformed", id, "bad_numbers", "Unreadable numbers.")
            else
                local b = Plausible.BOUNDS[id] or Plausible.DEFAULT_BOUND
                if value > b.max then
                    flag("impossible", id, "over_max",
                        "More " .. id .. " than a day allows.")
                elseif value > b.high then
                    flag("high", id, "over_high",
                        "Unusually high " .. id .. " for one day.")
                end

                -- Deliberately NOT checked: whether the goal sits inside the
                -- settings stepper's own range.
                --
                -- It was, and it was wrong twice over. Setting an easy goal
                -- is not a forged measurement, it is a choice about your own
                -- day, and flagging it calls an honest player a liar for
                -- playing gently - exactly the failure this envelope is
                -- supposed to avoid. It also fired across versions, because
                -- two builds with different goalMin/goalMax disagree about a
                -- goal both of them set themselves.
                --
                -- The card shows value *and* goal, so a viewer can see a
                -- 10-step goal for what it is. Showing the number beats
                -- grading it.
            end
        end
    end

    -----------------------------------------------------------------------
    -- Cross-checks: the ones a forger has to work to satisfy
    -----------------------------------------------------------------------

    -- Steps against the time spent moving. This is the strongest check
    -- available, because both numbers come from the same claim: 50,000 steps
    -- on ten minutes of movement is not a judgement call, it is arithmetic.
    local active = tonumber(claim.active)
    local steps = byId.steps and tonumber(byId.steps.value)
    if active and steps then
        if active > DAY then
            flag("impossible", nil, "active_over_day",
                "More time on foot than a day holds.")
        end
        local ceiling = active * Plausible.STEPS_PER_SECOND
        if steps > ceiling + 1 then
            flag("impossible", "steps", "steps_exceed_time",
                string.format("%s steps needs more than %s on foot.",
                    tostring(math.floor(steps)), Plausible.Duration(active)))
        end
    end

    -- Sleep and time on foot cannot both fill the same day.
    local sleep = byId.sleep and tonumber(byId.sleep.value)
    if sleep and active then
        if sleep + active > DAY + 60 then
            flag("impossible", nil, "day_overfull",
                "Sleep and time on foot add up to more than a day.")
        end
    end

    -----------------------------------------------------------------------
    -- Rings and streak
    -----------------------------------------------------------------------
    local rings = claim.rings
    if type(rings) == "table" then
        local closed, total = tonumber(rings.closed), tonumber(rings.total)
        if not closed or not total or closed < 0 or total < 0 then
            flag("malformed", nil, "bad_rings", "Unreadable ring count.")
        else
            if total > Plausible.MAX_RINGS then
                flag("malformed", nil, "too_many_rings", "More rings than Hearthbeat has.")
            end
            if closed > total then
                flag("impossible", nil, "rings_over_total",
                    "More rings closed than exist.")
            end
        end
    end

    local streak = tonumber(claim.streak)
    if streak then
        if streak < 0 or streak > Plausible.MAX_STREAK then
            flag("impossible", nil, "streak_absurd", "An impossible streak.")
        else
            local epoch = dayToTime(Plausible.EPOCH)
            local at = dayToTime(day) or clockNow(now)
            if epoch and at and at >= epoch then
                local maxStreak = math.floor((at - epoch) / DAY) + 1
                if streak > maxStreak then
                    flag("impossible", nil, "streak_before_epoch",
                        string.format("A %d day streak, but Hearthbeat is %d days old.",
                            streak, maxStreak))
                end
            end
        end
    end

    return { verdict = verdict, reasons = reasons }
end

---------------------------------------------------------------------------
-- Wording, kept here so the UI and the chat output say the same thing.
---------------------------------------------------------------------------
Plausible.LABEL = {
    ok = nil,
    high = "Unusually high for one day",
    impossible = "More than the game allows in a day",
    malformed = "Could not be read",
}

-- The one sentence that has to appear wherever a claim is shown.
Plausible.DISCLAIMER =
    "Self-reported. Hearthbeat runs on each player's own machine, so these are their numbers as their client reports them."

function Plausible.Duration(seconds)
    seconds = math.floor(tonumber(seconds) or 0)
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    if h > 0 then return string.format("%dh %02dm", h, m) end
    return string.format("%dm", m)
end

return Plausible
