-- Hostile input tests.
--
-- Everything that arrives over chat or an addon message was written by
-- another player's machine, which means it was written by an attacker
-- whenever the attacker felt like it. The whole of the share path therefore
-- has one absolute rule: **it may refuse, but it may never throw, and it may
-- never pass a hostile string through to the UI.**
--
-- So this file is less about correct answers than about the absence of
-- explosions. It throws malformed, oversized, injected and randomly fuzzed
-- payloads at the decoders and checks three invariants every time:
--
--   1. The call returns. No error, no matter what.
--   2. What comes back is either nil or structurally sound - a bounded
--      number of known metrics with finite, non-negative numbers.
--   3. No string that survives contains a UI escape sequence, so nothing
--      from the wire can draw a hyperlink, a texture or a colour in our own
--      profile card.
--
--   lua5.1 Tests/share_hostile.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"

local HB = {}
for _, f in ipairs({ "Modules/Share/Codec.lua", "Modules/Share/Plausible.lua" }) do
    local chunk = assert(loadfile(root .. f))
    chunk("Hearthbeat", HB)
end
local Codec = HB.Share.Codec
local P = HB.Share.Plausible

local pass, fail = 0, 0
local function ok(name, cond, detail)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-40s %s", name, tostring(detail or "")))
    end
end
local function is(name, got, want)
    ok(name, got == want, string.format("got %s want %s", tostring(got), tostring(want)))
end

local dir = Codec.Directory({
    { id = "steps", title = "Steps", wireKind = "count",   goalMin = 500,  goalMax = 100000 },
    { id = "sleep", title = "Sleep", wireKind = "seconds", goalMin = 3600, goalMax = 57600 },
    { id = "meals", title = "Meals", wireKind = "count",   goalMin = 1,    goalMax = 20 },
})

---------------------------------------------------------------------------
-- The invariants every surviving claim must satisfy
---------------------------------------------------------------------------
local function dirty(s)
    if type(s) ~= "string" then return false end
    return s:find("|", 1, true) ~= nil or s:find("%c") ~= nil
end

-- Returns true if sound, else a description of what was wrong.
local function sound(claim)
    if claim == nil then return true end
    if type(claim) ~= "table" then return "not a table" end
    if type(claim.metrics) ~= "table" then return "metrics not a table" end
    if #claim.metrics == 0 then return "no metrics but not nil" end
    if #claim.metrics > Codec.MAX_METRICS then return "too many metrics" end
    local seen = {}
    for _, m in ipairs(claim.metrics) do
        if type(m) ~= "table" then return "metric not a table" end
        if type(m.id) ~= "string" then return "id not a string" end
        if dirty(m.id) then return "id carries an escape: " .. m.id end
        if not dir.byId[m.id] then return "unknown metric survived: " .. m.id end
        if seen[m.id] then return "duplicate metric: " .. m.id end
        seen[m.id] = true
        for _, k in ipairs({ "value", "goal" }) do
            local v = m[k]
            if type(v) ~= "number" then return k .. " not a number" end
            if v ~= v then return k .. " is NaN" end
            if v == math.huge or v == -math.huge then return k .. " is infinite" end
            if v < 0 then return k .. " is negative" end
            if v > Codec.MAX_NUMBER then return k .. " over the cap" end
        end
        if m.goal <= 0 then return "goal is not positive" end
    end
    if claim.day ~= nil then
        if type(claim.day) ~= "string" then return "day not a string" end
        if not Codec.ValidDay(claim.day) then return "day not valid: " .. claim.day end
    end
    for _, k in ipairs({ "streak", "active" }) do
        local v = claim[k]
        if v ~= nil then
            if type(v) ~= "number" then return k .. " not a number" end
            if v ~= v or v < 0 or v > Codec.MAX_NUMBER then return k .. " out of range" end
        end
    end
    if claim.rings ~= nil then
        if type(claim.rings) ~= "table" then return "rings not a table" end
        for _, k in ipairs({ "closed", "total" }) do
            local v = claim.rings[k]
            if type(v) ~= "number" or v ~= v or v < 0 then return "rings." .. k .. " bad" end
        end
    end
    return true
end

-- Decode, check the invariants, and make sure Plausible can judge whatever
-- came back without throwing either.
local function hammer(label, fn, input)
    local good, result = pcall(fn, input, dir)
    if not good then
        fail = fail + 1
        print(string.format("  FAIL  %-40s THREW on %q: %s",
            label, tostring(input):sub(1, 60), tostring(result)))
        return
    end
    local verdictOk = sound(result)
    if verdictOk ~= true then
        fail = fail + 1
        print(string.format("  FAIL  %-40s %s on %q",
            label, tostring(verdictOk), tostring(input):sub(1, 60)))
        return
    end
    if result ~= nil then
        local judged, check = pcall(P.Check, result, dir)
        if not judged then
            fail = fail + 1
            print(string.format("  FAIL  %-40s Check threw on %q: %s",
                label, tostring(input):sub(1, 60), tostring(check)))
            return
        end
        if type(check) ~= "table" or type(check.verdict) ~= "string" then
            fail = fail + 1
            print(string.format("  FAIL  %-40s no verdict on %q", label,
                tostring(input):sub(1, 60)))
            return
        end
    end
    pass = pass + 1
end

---------------------------------------------------------------------------
print("== injected escape sequences never survive ==")
-- Each of these tries to smuggle something drawable into the card.
local injections = {
    "[Hearthbeat] today: |Hitem:6948|h[Hearthstone]|h 1/2",
    "[Hearthbeat] today: Steps 1/2 \194\183 |Hspell:133|h[Fireball]|h 1/2",
    "[Hearthbeat] today: |cffff0000Steps|r 1/2",
    "[Hearthbeat] today: Steps 1/2|Hplayer:Gnome|h[Gnome]|h",
    "[Hearthbeat] today: |TInterface\\Icons\\x:64:64|t 1/2",
    "[Hearthbeat] today: Steps 1/2 - 1 of 2 rings closed|cff00ff00",
    "[Hearthbeat] today: |Kq1|k 1/2",
    "[Hearthbeat] today: Steps 1/2\n[Hearthbeat] today: Steps 9/2",
}
for i, s in ipairs(injections) do
    hammer("line injection " .. i, Codec.DecodeLine, s)
end
-- And explicitly: a link smuggled into a title must not come back as a
-- recognised metric, because the title has to match our own directory.
is("no link metric", Codec.DecodeLine(injections[1], dir), nil)

local payloadInjections = {
    "1:2026-12-18:steps=1/2:x=|Hitem:6948|h",
    "1:2026-12-18:|cffff0000steps|r=1/2",
    "1:2026-12-18:steps=1/2\n",
    "1:2026-12-18:steps=1/2\r\n=:1:2026-12-18:steps=9/2",
    "1:2026-12-18:steps=1/2:s=|TInterface:1|t",
}
for i, s in ipairs(payloadInjections) do
    hammer("payload injection " .. i, Codec.DecodePayload, s)
end
for i, s in ipairs(payloadInjections) do
    is("payload injection " .. i .. " refused", Codec.DecodePayload(s, dir), nil)
end

print("== oversized input is refused, not processed ==")
for _, n in ipairs({ 256, 1000, 10000, 100000 }) do
    hammer("huge line " .. n, Codec.DecodeLine, "[Hearthbeat] today: " .. string.rep("A", n))
    hammer("huge payload " .. n, Codec.DecodePayload, "1:2026-12-18:" .. string.rep("A", n))
end
is("huge payload refused", Codec.DecodePayload("1:2026-12-18:steps=1/2" .. string.rep("x", 500), dir), nil)

print("== numbers that are not numbers ==")
local badNumbers = {
    "0x7fffffff", "1e309", "-1", "1.7976931348623157e308", "inf", "nan",
    "99999999999999999999999999", "0/0", "1/0", " 1", "1 ", "+1", "1,", ",1",
}
for _, n in ipairs(badNumbers) do
    hammer("payload number " .. n, Codec.DecodePayload, "1:2026-12-18:steps=" .. n .. "/10")
    hammer("line number " .. n, Codec.DecodeLine, "[Hearthbeat] today: Steps " .. n .. "/10")
end

print("== structural abuse ==")
local structural = {
    "", ":", "::::", "1", "1:", "1:2026-12-18", "1:2026-12-18:",
    "1:2026-12-18:=", "1:2026-12-18:=/", "1:2026-12-18:steps=", "1:2026-12-18:steps=/",
    "1:2026-12-18:steps=1/", "1:2026-12-18:steps=/2", "1:2026-12-18:/",
    "1:2026-12-18:steps=1/2:", "1:2026-12-18:steps=1/2::::",
    "1:2026-12-18:,,,,,,", "1:2026-12-18:steps=1/2,,,,,",
    "1:2026-12-18:__index=1/2", "1:2026-12-18:__proto__=1/2",
    "1:2026-12-18:_G=1/2", "1:2026-12-18:metatable=1/2",
    string.rep(":", 200), string.rep("1:", 100), string.rep("a=1:", 60),
    "1:2026-02-30:steps=1/2", "1:0000-00-00:steps=1/2", "1:2026-12-18 :steps=1/2",
}
for i, s in ipairs(structural) do
    hammer("structural " .. i, Codec.DecodePayload, s)
    hammer("unframe " .. i, function(x) return nil, Codec.Unframe(x) end, s)
end
is("no metatable keys", Codec.DecodePayload("1:2026-12-18:__index=1/2", dir), nil)

print("== the separator itself is abused ==")
local SEP = " \194\183 "
local sepAbuse = {
    "[Hearthbeat] today: " .. string.rep(SEP, 100),
    "[Hearthbeat] today: Steps 1/2" .. string.rep(SEP, 50) .. "Meals 1/2",
    "[Hearthbeat] today: " .. string.rep("Steps 1/2" .. SEP, 50),
    "[Hearthbeat] today: Steps 1/2 - " .. string.rep("9", 200) .. " of 3 rings closed",
    "[Hearthbeat] today: Steps 1/2 -  - - - 1 of 2 rings closed",
    "[Hearthbeat] today:  - Steps 1/2",
    "[Hearthbeat]  today:  Steps  1/2 ",
}
for i, s in ipairs(sepAbuse) do
    hammer("separator abuse " .. i, Codec.DecodeLine, s)
end

print("== fuzzing ==")
-- Deterministic, so a failure can be reproduced.
math.randomseed(20261218)
local alphabet = {
    "a", "z", "0", "9", ":", "/", "=", ",", "-", " ", "|", "\n", "\t", "\194\183",
    "Steps", "Sleep", "Meals", "steps", "1:", "2026-12-18", "today:", "[Hearthbeat]",
    "r=", "s=", "a=", "h", "?", "!", "\0", "%", ".", "*", "+", "(", ")", "[", "]",
    "999999999999999999", "0x", "e", "nan", "inf",
}
local function fuzz(maxParts)
    local parts = {}
    for _ = 1, math.random(1, maxParts) do
        table.insert(parts, alphabet[math.random(#alphabet)])
    end
    return table.concat(parts)
end

local ITERATIONS = 4000
local started = os.clock()
local survived, decoded = 0, 0
for i = 1, ITERATIONS do
    local s = fuzz(24)
    local good, resultLine = pcall(Codec.DecodeLine, s, dir)
    local good2, resultPayload = pcall(Codec.DecodePayload, s, dir)
    if not good or not good2 then
        fail = fail + 1
        print(string.format("  FAIL  fuzz threw on %q: %s", s, tostring(resultLine or resultPayload)))
        break
    end
    for _, r in ipairs({ resultLine, resultPayload }) do
        local verdict = sound(r)
        if verdict ~= true then
            fail = fail + 1
            print(string.format("  FAIL  fuzz unsound (%s) on %q", tostring(verdict), s))
            break
        end
        if r ~= nil then
            decoded = decoded + 1
            local judged, check = pcall(P.Check, r, dir)
            if not judged or type(check) ~= "table" then
                fail = fail + 1
                print(string.format("  FAIL  fuzz Check threw on %q: %s", s, tostring(check)))
                break
            end
        end
    end
    survived = survived + 1
end
local elapsed = os.clock() - started
ok("every fuzz case survived", survived == ITERATIONS, survived .. "/" .. ITERATIONS)
-- Not a benchmark, a guard: a pattern that backtracks badly on hostile input
-- would show up here as seconds rather than milliseconds, and this runs on
-- every chat line the player receives.
ok("decoding stays cheap", elapsed < 5, string.format("%.2fs for %d cases", elapsed, ITERATIONS))
print(string.format("  (%d of %d fuzz cases decoded to something)", decoded, ITERATIONS * 2))

print("== targeted fuzzing of well-formed-ish payloads ==")
-- Random values in the right shape: much more likely to get past the parser,
-- so this is where unsound output would surface. The blind fuzzer above
-- almost never produces something decodable, which makes it a test of the
-- reject path only; this one has to actually get through, and the count
-- below is asserted so the test cannot quietly become vacuous.
local shapedDecoded = 0

-- A mutation fuzzer: build a payload that would decode, then corrupt exactly
-- one field. That keeps most cases getting through the parser (so the
-- success path is genuinely exercised) while probing each field's validation
-- in turn. A purely random generator almost never produces a decodable
-- payload, which is why the blind pass above reports zero.
local GOOD = {
    day    = "2026-12-18",
    id     = "steps",
    value  = "12431",
    goal   = "10000",
    rings  = "2/3",
    streak = "4",
    active = "5100",
}
local CORRUPT = {
    day    = { "1990-01-01", "3000-01-01", "2026-13-01", "2026-12-40", "26-12-18",
               "2026-12-18 ", "", "0000-00-00", "2026-02-30" },
    id     = { "mana", "__index", "1bad", "", "ste ps", "STEPS", "s|teps",
               string.rep("s", 20), "steps2" },
    value  = { "-1", "0x10", "1e9", "", "1.5", string.rep("9", 20), "nan", " 1", "1 " },
    goal   = { "0", "-1", "", "0x10", string.rep("9", 20), "1e9" },
    rings  = { "9/3", "1/99", "x/3", "1/x", "", "1/0", "-1/3" },
    streak = { "-1", "99999", "x", "", "0x10", string.rep("9", 20) },
    active = { "-1", "999999", "x", "", "0x10", string.rep("9", 20) },
}
local FIELDS = { "day", "id", "value", "goal", "rings", "streak", "active" }

for _ = 1, 3000 do
    local f = {}
    for k, v in pairs(GOOD) do f[k] = v end
    -- Corrupt one field most of the time; leave it entirely clean sometimes.
    if math.random(10) > 2 then
        local field = FIELDS[math.random(#FIELDS)]
        local options = CORRUPT[field]
        f[field] = options[math.random(#options)]
    end
    local s2 = string.format("1:%s:%s=%s/%s:r=%s:s=%s:a=%s",
        f.day, f.id, f.value, f.goal, f.rings, f.streak, f.active)

    local good, r = pcall(Codec.DecodePayload, s2, dir)
    if not good then
        fail = fail + 1
        print(string.format("  FAIL  shaped fuzz threw on %q: %s", s2, tostring(r)))
        break
    end
    local verdict = sound(r)
    if verdict ~= true then
        fail = fail + 1
        print(string.format("  FAIL  shaped fuzz unsound (%s) on %q", tostring(verdict), s2))
        break
    end
    if r ~= nil then
        shapedDecoded = shapedDecoded + 1
        local judged, check = pcall(P.Check, r, dir)
        if not judged or type(check) ~= "table" or type(check.verdict) ~= "string" then
            fail = fail + 1
            print(string.format("  FAIL  shaped fuzz Check threw on %q", s2))
            break
        end
    end
end
ok("shaped fuzzing reached the success path", shapedDecoded > 500, shapedDecoded)
print(string.format("  (%d of 3000 shaped cases decoded)", shapedDecoded))

print("== a hostile claim cannot grow without bound ==")
-- Whatever arrives, what a receiver ends up holding is a fixed-size record.
local big = "1:2026-12-18:" .. string.rep("steps=1/2,", 20) .. "sleep=1/2"
local r = Codec.DecodePayload(big, dir)
ok("bounded metrics", r == nil or #r.metrics <= Codec.MAX_METRICS, r and #r.metrics)
local total = 0
if r then
    for _, m in ipairs(r.metrics) do total = total + #m.id end
end
ok("bounded id bytes", total <= Codec.MAX_METRICS * Codec.MAX_ID, total)

print("== Clean is total ==")
for i = 1, 500 do
    local s = fuzz(8)
    local good, out = pcall(Codec.Clean, s)
    if not good then
        fail = fail + 1
        print("  FAIL  Clean threw on " .. string.format("%q", s))
        break
    end
    if out ~= nil and dirty(out) then
        fail = fail + 1
        print(string.format("  FAIL  Clean left an escape in %q -> %q", s, out))
        break
    end
    if out ~= nil and #out > Codec.MAX_STRING then
        fail = fail + 1
        print("  FAIL  Clean returned an overlong string")
        break
    end
end
ok("Clean survived fuzzing", true)

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
