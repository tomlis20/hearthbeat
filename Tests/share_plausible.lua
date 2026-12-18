-- Tests for the plausibility envelope: which claims are possible, which are
-- merely improbable, and which could not have come from the game at all.
--
-- The thing these tests are careful about is the boundary between "flag it"
-- and "reject it". A claim that is possible must come back "ok" even when it
-- is impressive, because calling an honest player a liar is the worse
-- failure.
--
--   lua5.1 Tests/share_plausible.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"

local HB = {}
for _, f in ipairs({ "Modules/Share/Codec.lua", "Modules/Share/Plausible.lua" }) do
    local chunk = assert(loadfile(root .. f))
    chunk("Hearthbeat", HB)
end
local Codec = HB.Share.Codec
local P = HB.Share.Plausible

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-44s got %-14s want %s",
            name, tostring(got), tostring(want)))
    end
end
local function ok(name, cond, detail)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-44s %s", name, tostring(detail or "")))
    end
end

local dir = Codec.Directory({
    { id = "steps", title = "Steps", wireKind = "count",   goalMin = 500,  goalMax = 100000 },
    { id = "sleep", title = "Sleep", wireKind = "seconds", goalMin = 3600, goalMax = 57600 },
    { id = "meals", title = "Meals", wireKind = "count",   goalMin = 1,    goalMax = 20 },
})

-- A fixed "now" so none of this depends on the day the tests are run.
local NOW = os.time({ year = 2026, month = 12, day = 18, hour = 12, min = 0, sec = 0 })
local TODAY = os.date("%Y-%m-%d", NOW)

-- `active` is deliberately absent from the base claim. It is optional on the
-- wire, and leaving it out of the default stops a test that means "no time
-- on foot was reported" from quietly inheriting one - `pairs` skips nil, so
-- an override of `active = nil` would not clear it.
local function claim(over)
    local c = {
        day = TODAY,
        metrics = {
            { id = "steps", value = 12431, goal = 10000 },
            { id = "sleep", value = 28320, goal = 28800 },
            { id = "meals", value = 3,     goal = 3 },
        },
        rings = { closed = 2, total = 3 },
        streak = 4,
    }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end

local function check(c) return P.Check(c, dir, NOW) end

local function verdict(c) return check(c).verdict end

local function hasCode(c, code)
    for _, r in ipairs(check(c).reasons) do
        if r.code == code then return true end
    end
    return false
end

---------------------------------------------------------------------------
print("== an ordinary day is fine ==")
is("verdict", verdict(claim()), "ok")
is("no reasons", #check(claim()).reasons, 0)
-- The same day with the time on foot that produced it: 12,431 steps needs
-- about 17 minutes of running, so 85 minutes is comfortably consistent.
is("with time on foot too", verdict(claim({ active = 5100 })), "ok")
is("still no reasons", #check(claim({ active = 5100 })).reasons, 0)

print("== an impressive but possible day is still fine ==")
-- Four hours of solid running: a lot, and entirely legitimate.
is("40k steps on 4h active", verdict(claim({
    metrics = { { id = "steps", value = 42000, goal = 10000 } },
    active = 4 * 3600,
})), "ok")
is("a perfect week streak", verdict(claim({ streak = 7 })), "ok")
is("nine hours of sleep", verdict(claim({
    metrics = { { id = "sleep", value = 9 * 3600, goal = 28800 } },
    active = 3600,
})), "ok")

print("== high, but not impossible ==")
is("300k steps", verdict(claim({
    metrics = { { id = "steps", value = 300000, goal = 10000 } },
    
})), "high")
is("and it says why", hasCode(claim({
    metrics = { { id = "steps", value = 300000, goal = 10000 } },
}), "over_high"), true)
is("20 hours asleep", verdict(claim({
    metrics = { { id = "sleep", value = 20 * 3600, goal = 28800 } },
    
})), "high")
is("150 meals", verdict(claim({
    metrics = { { id = "meals", value = 150, goal = 3 } },
})), "high")

print("== more than the game allows ==")
is("two million steps", verdict(claim({
    metrics = { { id = "steps", value = 2000000, goal = 10000 } },
})), "impossible")
is("over_max reported", hasCode(claim({
    metrics = { { id = "steps", value = 2000000, goal = 10000 } },
}), "over_max"), true)
is("25 hours asleep", verdict(claim({
    metrics = { { id = "sleep", value = 25 * 3600, goal = 28800 } },
})), "impossible")
is("ten thousand meals", verdict(claim({
    metrics = { { id = "meals", value = 10000, goal = 3 } },
})), "impossible")

print("== steps against the time they would take ==")
-- The strongest check: both numbers are in the same claim, so this is
-- arithmetic rather than opinion.
is("50k steps on 10 minutes", verdict(claim({
    metrics = { { id = "steps", value = 50000, goal = 10000 } },
    active = 600,
})), "impossible")
is("the reason is named", hasCode(claim({
    metrics = { { id = "steps", value = 50000, goal = 10000 } }, active = 600,
}), "steps_exceed_time"), true)
-- Exactly at the ceiling: 12 steps a second is the most the sensor can log.
is("exactly at the ceiling", verdict(claim({
    metrics = { { id = "steps", value = 600 * 12, goal = 10000 } },
    active = 600,
    streak = 0,
})), "ok")
is("one step over", verdict(claim({
    metrics = { { id = "steps", value = 600 * 12 + 2, goal = 10000 } },
    active = 600,
})), "impossible")
is("more time on foot than a day", verdict(claim({
    metrics = { { id = "steps", value = 100, goal = 10000 } },
    active = 90000,
})), "impossible")

print("== a day cannot be filled twice ==")
is("20h asleep and 8h walking", verdict(claim({
    metrics = {
        { id = "sleep", value = 20 * 3600, goal = 28800 },
        { id = "steps", value = 1000, goal = 10000 },
    },
    active = 8 * 3600,
})), "impossible")
is("the reason is named", hasCode(claim({
    metrics = {
        { id = "sleep", value = 20 * 3600, goal = 28800 },
        { id = "steps", value = 1000, goal = 10000 },
    },
    active = 8 * 3600,
}), "day_overfull"), true)
is("16h asleep and 4h walking is fine", verdict(claim({
    metrics = {
        { id = "sleep", value = 15 * 3600, goal = 28800 },
        { id = "steps", value = 1000, goal = 10000 },
    },
    active = 4 * 3600,
    streak = 1,
})), "ok")

print("== rings ==")
is("more closed than exist", verdict(claim({ rings = { closed = 5, total = 3 } })), "impossible")
is("all closed is fine",     verdict(claim({ rings = { closed = 3, total = 3 } })), "ok")
is("none closed is fine",    verdict(claim({ rings = { closed = 0, total = 3 } })), "ok")
is("more rings than exist",  verdict(claim({ rings = { closed = 1, total = 99 } })), "malformed")
is("unreadable rings",       verdict(claim({ rings = { closed = "x", total = 3 } })), "malformed")

print("== streaks cannot predate the add-on ==")
is("a 500 day streak", verdict(claim({ streak = 500 })), "impossible")
is("the reason is named", hasCode(claim({ streak = 500 }), "streak_before_epoch"), true)
is("an absurd streak", verdict(claim({ streak = 99999 })), "impossible")
is("a negative streak", verdict(claim({ streak = -1 })), "impossible")

print("== dates ==")
is("yesterday is fine", verdict(claim({ day = os.date("%Y-%m-%d", NOW - 86400) })), "ok")
is("tomorrow is tolerated", verdict(claim({ day = os.date("%Y-%m-%d", NOW + 86400) })), "ok")
is("next week is not", verdict(claim({ day = os.date("%Y-%m-%d", NOW + 7 * 86400) })), "impossible")
is("future is named", hasCode(claim({ day = os.date("%Y-%m-%d", NOW + 7 * 86400) }), "future_day"), true)
is("before the add-on existed", verdict(claim({ day = "2026-11-01", streak = 1 })), "impossible")
is("epoch named", hasCode(claim({ day = "2026-11-01", streak = 1 }), "before_epoch"), true)
is("no day at all is fine", verdict(claim({ day = nil })), "ok")

print("== an unusual goal is not a plausibility problem ==")
-- Deliberate: the envelope judges whether a day was physically possible, not
-- whether someone configured their goals the way we would. An easy goal is a
-- choice about your own day, and flagging it would call a gentle player a
-- liar. Two builds with different goalMin/goalMax would also disagree about
-- a goal both of them set themselves.
is("a 1 step goal is their business", verdict(claim({
    metrics = { { id = "steps", value = 100, goal = 1 } }, streak = 0,
})), "ok")
is("a 500,000 step goal likewise", verdict(claim({
    metrics = { { id = "steps", value = 100, goal = 500000 } }, streak = 0,
})), "ok")
is("a metric we do not know is not judged on its goal", verdict({
    day = TODAY, metrics = { { id = "mana", value = 10, goal = 7 } },
}), "ok")
-- What is still refused is a goal that cannot be a goal at all.
is("a goal of zero", verdict({
    day = TODAY, metrics = { { id = "steps", value = 100, goal = 0 } },
}), "malformed")

print("== malformed, which is dropped rather than shown ==")
is("not a table",      verdict("nonsense"), "malformed")
is("nil",              verdict(nil), "malformed")
is("no metrics table", verdict({ day = TODAY }), "malformed")
is("empty metrics",    verdict({ day = TODAY, metrics = {} }), "malformed")
is("too many metrics", verdict({ day = TODAY, metrics = (function()
    local t = {}
    for i = 1, 20 do table.insert(t, { id = "m" .. i, value = 1, goal = 2 }) end
    return t
end)() }), "malformed")
is("the same metric twice", verdict({ day = TODAY, metrics = {
    { id = "steps", value = 1, goal = 2 },
    { id = "steps", value = 9, goal = 2 },
} }), "malformed")
is("a goal of zero", verdict({ day = TODAY, metrics = {
    { id = "steps", value = 1, goal = 0 },
} }), "malformed")
is("a negative value", verdict({ day = TODAY, metrics = {
    { id = "steps", value = -5, goal = 10 },
} }), "malformed")
is("a value that is not a number", verdict({ day = TODAY, metrics = {
    { id = "steps", value = {}, goal = 10 },
} }), "malformed")
is("an id that is not a string", verdict({ day = TODAY, metrics = {
    { id = 42, value = 1, goal = 10 },
} }), "malformed")

print("== the worst problem wins ==")
-- One "high" and one "impossible" in the same claim reports impossible.
local mixed = claim({
    metrics = {
        { id = "steps", value = 300000, goal = 10000 },     -- high
        { id = "sleep", value = 25 * 3600, goal = 28800 },  -- impossible
    },
    
})
is("verdict", verdict(mixed), "impossible")
ok("both reasons kept", #check(mixed).reasons >= 2, #check(mixed).reasons)

print("== reasons are capped so a hostile claim cannot flood the UI ==")
local floodDefs, floodMetrics = {}, {}
for i = 1, 12 do
    local id = "m" .. string.char(96 + i)
    table.insert(floodDefs, { id = id, title = "M" .. i, wireKind = "count",
        goalMin = 10, goalMax = 20 })
    table.insert(floodMetrics, { id = id, value = 5e8, goal = 1 })
end
local floodResult = P.Check({ day = TODAY, metrics = floodMetrics },
    Codec.Directory(floodDefs), NOW)
ok("reasons capped", #floodResult.reasons <= 12, #floodResult.reasons)

print("== every reason can be shown to a player ==")
local shown = check(claim({
    metrics = { { id = "steps", value = 50000, goal = 10000 } }, active = 600,
}))
for _, r in ipairs(shown.reasons) do
    ok("reason has text", type(r.text) == "string" and #r.text > 0, r.code)
    ok("text is clean", not r.text:find("|", 1, true), r.text)
end
ok("labels exist", P.LABEL.high and P.LABEL.impossible, "labels")
ok("disclaimer exists", type(P.DISCLAIMER) == "string" and #P.DISCLAIMER > 40)

print("== Check never throws, whatever it is handed ==")
local nasty = {
    nil, true, 0, "", {}, { metrics = 1 }, { metrics = { 1, 2, 3 } },
    { metrics = { { } } }, { day = {}, metrics = { { id = "steps", value = 1, goal = 1 } } },
    { day = "2026-12-18", metrics = { { id = "steps", value = 0 / 0, goal = 1 } } },
    { day = "2026-12-18", metrics = { { id = "steps", value = math.huge, goal = 1 } } },
    { day = "x", metrics = { { id = "steps", value = 1, goal = 1 } }, streak = {} },
    { day = TODAY, metrics = { { id = "steps", value = 1, goal = 1 } }, rings = 5 },
    { day = TODAY, metrics = { { id = "steps", value = 1, goal = 1 } }, active = "lots" },
}
for i = 1, 14 do
    local good, err = pcall(P.Check, nasty[i], dir, NOW)
    ok("survives input " .. i, good, err)
    if good then
        local r = select(2, pcall(P.Check, nasty[i], dir, NOW))
        ok("returns a verdict " .. i, type(r) == "table" and type(r.verdict) == "string",
            tostring(r and r.verdict))
    end
end

print("== and never throws with no directory ==")
local good, err = pcall(P.Check, claim(), nil, NOW)
ok("no directory", good, err)
good, err = pcall(P.Check, claim(), dir, nil)
ok("no clock", good, err)

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
