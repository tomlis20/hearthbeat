-- Tests for the sleep maths. Pure Lua, no game needed:
--   lua5.1 Tests/sleep_math.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"

local HB = {}
local chunk = assert(loadfile(root .. "Modules/Sleep/SleepMath.lua"))
chunk("Hearthbeat", HB)
local Sleep = HB.Sleep

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-30s got %-10s want %s", name, tostring(got), tostring(want)))
    end
end

local HOUR = 3600
local base = 1000000

print("== what counts as sleep ==")
local function verdict(hours, resting)
    local _, v = Sleep.Measure(base, base + hours * HOUR, resting)
    return v
end
is("8h resting",        verdict(8, true), "slept")
is("6h resting",        verdict(6, true), "slept")
is("8h not resting",    verdict(8, false), "awake")
is("2 min resting",     select(2, Sleep.Measure(base, base + 120, true)), "blink")
is("exactly 10 min",    select(2, Sleep.Measure(base, base + 600, true)), "slept")
is("9 min 59s",         select(2, Sleep.Measure(base, base + 599, true)), "blink")
is("16h exactly",       select(2, Sleep.Measure(base, base + 16 * HOUR, true)), "slept")
is("16h and a second",  select(2, Sleep.Measure(base, base + 16 * HOUR + 1, true)), "away")
is("three days",        verdict(72, true), "away")

print("== bad input ==")
is("nil times",         select(2, Sleep.Measure(nil, nil, true)), "invalid")
is("login before out",  select(2, Sleep.Measure(base, base - 50, true)), "invalid")
is("zero out",          select(2, Sleep.Measure(0, base, true)), "invalid")
is("string",            select(2, Sleep.Measure("x", base, true)), "invalid")
is("invalid is 0s",     (Sleep.Measure(nil, nil, true)), 0)

print("== duration is reported even when not counted ==")
local secs = Sleep.Measure(base, base + 8 * HOUR, false)
is("awake keeps length", secs, 8 * HOUR)

print("== formatting ==")
is("7h48m", Sleep.Describe(7 * HOUR + 48 * 60), "7h 48m")
is("8h00m", Sleep.Describe(8 * HOUR), "8h 00m")
is("45m",   Sleep.Describe(45 * 60), "45m")
is("0m",    Sleep.Describe(0), "0m")
is("nil",   Sleep.Describe(nil), "0m")

print("== quality against goal ==")
is("half a night", Sleep.Quality(4 * HOUR, 8 * HOUR), 0.5)
is("full night",   Sleep.Quality(8 * HOUR, 8 * HOUR), 1)
is("oversleep caps", Sleep.Quality(12 * HOUR, 8 * HOUR), 1)
is("no goal",      Sleep.Quality(8 * HOUR, 0), 0)

print("== which day a night belongs to ==")
-- Woke at 07:20 today, so it is today's sleep even though it started
-- yesterday evening.
local keyed = Sleep.AttributeTo(base + 8 * HOUR, function(t)
    return t == base + 8 * HOUR and "2026-12-18" or "wrong"
end)
is("filed under wake day", keyed, "2026-12-18")

print("== average clock wraps around midnight ==")
-- 23:50 and 00:10 should average to 00:00, not 12:00.
local sessions = {
    { out = 1, ["in"] = 2 },
    { out = 3, ["in"] = 4 },
}
local mins = { [1] = 23 * 60 + 50, [3] = 10 }
local avg = Sleep.AverageClock(sessions, "out", function(t) return mins[t] end)
is("midnight average", avg, 0)

local mins2 = { [1] = 22 * 60, [3] = 23 * 60 }
local avg2 = Sleep.AverageClock(sessions, "out", function(t) return mins2[t] end)
is("22:00 and 23:00", Sleep.FormatClock(avg2), "22:30")

is("no sessions", Sleep.AverageClock({}, "out", function() return 0 end), nil)
is("format nil", Sleep.FormatClock(nil), "-")
is("format 7:05", Sleep.FormatClock(7 * 60 + 5), "07:05")

print("== long spans read in days ==")
is("ten days",      Sleep.DescribeLong(10 * 24 * HOUR), "10d")
is("five and a bit", Sleep.DescribeLong(5 * 24 * HOUR + 6 * HOUR), "5d 6h")
is("just under a day", Sleep.DescribeLong(23 * HOUR + 59 * 60), "23h 59m")
is("short span",    Sleep.DescribeLong(45 * 60), "45m")
is("nil span",      Sleep.DescribeLong(nil), "0m")

print("== rested xp projection ==")
-- A level worth 5000 XP, so the 1.5-level cap is 7500 and a full bank takes
-- 1.5 / 0.05 * 8h = 240 hours of resting.
local LEVEL = 5000
local FULL_FROM_EMPTY = 240 * HOUR

local empty = Sleep.RestedProjection(0, LEVEL)
is("empty: nothing banked", empty.levels, 0)
is("empty: nothing of cap", empty.ofCap, 0)
is("empty: whole cap left", empty.remaining, 7500)
is("empty: not full",       empty.full, false)
is("empty: ten days to go", empty.secondsToFull, FULL_FROM_EMPTY)

-- 3750 XP is three quarters of a level, which is half of the cap.
local part = Sleep.RestedProjection(3750, LEVEL)
is("part: three quarters",  part.levels, 0.75)
is("part: half the cap",    part.ofCap, 0.5)
is("part: xp still to bank", part.remaining, 3750)
is("part: not full",        part.full, false)
is("part: half the wait",   part.secondsToFull, FULL_FROM_EMPTY / 2)

local full = Sleep.RestedProjection(7500, LEVEL)
is("full: one and a half",  full.levels, 1.5)
is("full: all of the cap",  full.ofCap, 1)
is("full: nothing left",    full.remaining, 0)
is("full: is full",         full.full, true)
is("full: no wait",         full.secondsToFull, 0)

-- A client reporting more than the cap would otherwise draw a bar past the
-- end of its own track, so the bank is clamped rather than trusted.
local over = Sleep.RestedProjection(9000, LEVEL)
is("over cap: clamped",     over.xp, 7500)
is("over cap: bar at 1",    over.ofCap, 1)
is("over cap: is full",     over.full, true)

print("== no level's worth of xp means unknown, not zero ==")
-- A character at the level cap reports UnitXPMax 0. Every field of the
-- projection is a ratio against that, so there is nothing honest to return
-- and nothing safe to divide by.
is("zero xp max",   Sleep.RestedProjection(1200, 0), nil)
is("nil xp max",    Sleep.RestedProjection(1200, nil), nil)
is("negative xp max", Sleep.RestedProjection(1200, -5000), nil)
is("zero both",     Sleep.RestedProjection(0, 0), nil)

print("== odd inputs do not poison the projection ==")
is("nil rested is empty",   Sleep.RestedProjection(nil, LEVEL).levels, 0)
is("negative rested is empty", Sleep.RestedProjection(-100, LEVEL).levels, 0)
is("string rested is empty", Sleep.RestedProjection("lots", LEVEL).levels, 0)
-- A caller handing over a nonsense rate gets the documented one back, so a
-- bad argument cannot turn the projection into a division by zero.
is("zero rate falls back", Sleep.RestedProjection(0, LEVEL, 0).secondsToFull, FULL_FROM_EMPTY)
-- Doubling the rate halves the wait, which is the only thing the rate does.
is("double rate, half wait",
    Sleep.RestedProjection(0, LEVEL, Sleep.RESTED_LEVELS_PER_SECOND * 2).secondsToFull,
    FULL_FROM_EMPTY / 2)

print("== the unverified constants are where the comment says they are ==")
is("5% of a level", Sleep.RESTED_RATE_LEVELS, 0.05)
is("per 8 hours",   Sleep.RESTED_RATE_SECONDS, 8 * HOUR)
is("caps at 1.5",   Sleep.RESTED_CAP_LEVELS, 1.5)

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
