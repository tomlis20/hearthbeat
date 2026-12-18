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

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
