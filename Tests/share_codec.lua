-- Tests for the share codec: what a profile looks like on the wire, and what
-- happens when what arrives was not written by a friendly client.
-- Pure Lua, no game needed:
--   lua5.1 Tests/share_codec.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"

local HB = {}
local chunk = assert(loadfile(root .. "Modules/Share/Codec.lua"))
chunk("Hearthbeat", HB)
local Codec = HB.Share.Codec

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-40s got %-22s want %s",
            name, tostring(got), tostring(want)))
    end
end
local function ok(name, cond, detail)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-40s %s", name, tostring(detail or "")))
    end
end

local SEP = " \194\183 "   -- " U+00B7 "

local dir = Codec.Directory({
    { id = "steps", title = "Steps", wireKind = "count",   goalMin = 500, goalMax = 100000 },
    { id = "sleep", title = "Sleep", wireKind = "seconds", goalMin = 3600, goalMax = 57600 },
    { id = "meals", title = "Meals", wireKind = "count",   goalMin = 1, goalMax = 20 },
})

local function claim()
    return {
        day = "2026-12-18",
        metrics = {
            { id = "steps", value = 12431, goal = 10000 },
            { id = "sleep", value = 28320, goal = 28800 },
            { id = "meals", value = 3,     goal = 3 },
        },
        rings = { closed = 2, total = 3 },
        streak = 4,
        active = 5100,
    }
end

---------------------------------------------------------------------------
print("== cleaning strings off the wire ==")
is("pipe removed",        Codec.Clean("a|cffff0000b"), "acffff0000b")
is("hyperlink defanged",  Codec.Clean("|Hitem:6948|h[x]|h"), "Hitem:6948h[x]h")
is("texture defanged",    Codec.Clean("|TInterface\\x:64|t"), "TInterface\\x:64t")
is("newline removed",     Codec.Clean("a\nb"), "ab")
is("tab removed",         Codec.Clean("a\tb"), "ab")
is("length capped",       #Codec.Clean(string.rep("x", 200)), Codec.MAX_STRING)
is("non-string",          Codec.Clean(42), nil)

print("== metric ids ==")
is("plain id",      Codec.CleanId("steps"), "steps")
is("underscore",    Codec.CleanId("hr_avg"), "hr_avg")
is("leading digit", Codec.CleanId("1steps"), nil)
is("dot",           Codec.CleanId("a.b"), nil)
is("empty",         Codec.CleanId(""), nil)
is("too long",      Codec.CleanId(string.rep("a", 17)), nil)
is("metatable key", Codec.CleanId("__index"), nil)

print("== numbers ==")
is("plain",        Codec.Number("1234"), 1234)
is("with commas",  Codec.Number("12,431"), 12431)
is("zero",         Codec.Number("0"), 0)
is("negative",     Codec.Number("-5"), nil)
is("hex",          Codec.Number("0x10"), nil)
is("exponent",     Codec.Number("1e400"), nil)
is("decimal",      Codec.Number("1.5"), nil)
is("huge digits",  Codec.Number(string.rep("9", 20)), nil)
is("nan",          Codec.Number(0 / 0), nil)
is("inf",          Codec.Number(math.huge), nil)
is("neg inf",      Codec.Number(-math.huge), nil)
is("empty",        Codec.Number(""), nil)
is("spaces",       Codec.Number(" 1 "), nil)
is("table",        Codec.Number({}), nil)

print("== values round trip ==")
is("count format",     Codec.FormatValue("count", 12431), "12,431")
is("seconds h and m",  Codec.FormatValue("seconds", 28320), "7h52m")
is("seconds whole h",  Codec.FormatValue("seconds", 28800), "8h")
is("seconds under h",  Codec.FormatValue("seconds", 2700), "45m")
is("seconds zero",     Codec.FormatValue("seconds", 0), "0m")
is("parse count",      (Codec.ParseValue("12,431")), 12431)
is("parse h and m",    (Codec.ParseValue("7h52m")), 28320)
is("parse whole h",    (Codec.ParseValue("8h")), 28800)
is("parse minutes",    (Codec.ParseValue("45m")), 2700)
is("kind of a count",  select(2, Codec.ParseValue("12431")), "count")
is("kind of duration", select(2, Codec.ParseValue("8h")), "seconds")
is("60 minutes bad",   Codec.ParseValue("1h60m"), nil)
is("garbage",          Codec.ParseValue("8x"), nil)
is("overlong",         Codec.ParseValue(string.rep("9", 40)), nil)

print("== the chat line reads like English ==")
local line = Codec.EncodeLine(claim(), dir)
is("exact line", line,
    "[Hearthbeat] today: Steps 12,431/10,000" .. SEP ..
    "Sleep 7h52m/8h" .. SEP .. "Meals 3/3 - 2 of 3 rings closed, 4 day streak")
ok("fits in a chat message", #line <= Codec.MAX_LINE, #line)

print("== and parses back ==")
local back = Codec.DecodeLine(line, dir)
ok("decoded", back ~= nil)
is("three metrics", back and #back.metrics, 3)
is("steps value", back and back.metrics[1].value, 12431)
is("steps goal",  back and back.metrics[1].goal, 10000)
is("sleep value", back and back.metrics[2].value, 28320)
is("sleep goal",  back and back.metrics[2].goal, 28800)
is("meals value", back and back.metrics[3].value, 3)
is("rings closed", back and back.rings and back.rings.closed, 2)
is("rings total",  back and back.rings and back.rings.total, 3)
is("streak", back and back.streak, 4)
is("no day is invented", back and back.day, nil)

print("== lines that are not ours ==")
is("plain chat",     Codec.DecodeLine("hello guild", dir), nil)
is("empty",          Codec.DecodeLine("", dir), nil)
is("tag only",       Codec.DecodeLine("[Hearthbeat]", dir), nil)
is("tag mid-sentence",
    Codec.DecodeLine("I use [Hearthbeat] today: Steps 1/2", dir), nil)
is("no metrics parse", Codec.DecodeLine("[Hearthbeat] today: nonsense", dir), nil)
is("nil",            Codec.DecodeLine(nil, dir), nil)
is("number",         Codec.DecodeLine(12345, dir), nil)
is("enormous",       Codec.DecodeLine(string.rep("x", 10000), dir), nil)

print("== a line from a newer build degrades instead of breaking ==")
local newer = "[Hearthbeat] today: Steps 500/10,000" .. SEP ..
              "Mana 90/100" .. SEP .. "Meals 1/3 - 0 of 4 rings closed"
local partial = Codec.DecodeLine(newer, dir)
ok("still decoded", partial ~= nil)
is("unknown metric skipped", partial and #partial.metrics, 2)
is("known one kept", partial and partial.metrics[1].id, "steps")
is("and the other", partial and partial.metrics[2].id, "meals")

print("== a duration where a count belongs is refused ==")
local wrongKind = Codec.DecodeLine(
    "[Hearthbeat] today: Steps 7h52m/8h" .. SEP .. "Meals 3/3", dir)
ok("decoded the rest", wrongKind ~= nil)
is("only the sound one", wrongKind and #wrongKind.metrics, 1)
is("and it is meals", wrongKind and wrongKind.metrics[1].id, "meals")

print("== the same metric twice is taken once ==")
local dupe = Codec.DecodeLine(
    "[Hearthbeat] today: Steps 1/2" .. SEP .. "Steps 999/2", dir)
is("one steps", dupe and #dupe.metrics, 1)
is("the first one", dupe and dupe.metrics[1].value, 1)

print("== a long metric list is cut, not mangled ==")
local manyDefs, manyClaim = {}, { metrics = {}, rings = { closed = 0, total = 20 } }
for i = 1, 20 do
    local id = "metric" .. string.char(96 + i)
    table.insert(manyDefs, { id = id, title = "Metric" .. string.char(96 + i), wireKind = "count" })
    table.insert(manyClaim.metrics, { id = id, value = 123456, goal = 999999 })
end
local manyDir = Codec.Directory(manyDefs)
local longLine, used = Codec.EncodeLine(manyClaim, manyDir)
ok("still a legal chat message", #longLine <= Codec.MAX_LINE, #longLine)
ok("some metrics dropped", used < 20, used)
ok("what is left parses", Codec.DecodeLine(longLine, manyDir) ~= nil)

print("== the addon payload ==")
local payload = Codec.EncodePayload(claim(), dir)
is("exact payload", payload,
    "1:2026-12-18:steps=12431/10000,sleep=28320/28800,meals=3/3:r=2/3:s=4:a=5100")
ok("fits one message", #payload <= Codec.MAX_PAYLOAD, #payload)

local p = Codec.DecodePayload(payload, dir)
ok("decoded", p ~= nil)
is("day", p and p.day, "2026-12-18")
is("metrics", p and #p.metrics, 3)
is("steps", p and p.metrics[1].value, 12431)
is("rings", p and p.rings and p.rings.closed, 2)
is("streak", p and p.streak, 4)
is("active", p and p.active, 5100)

print("== payloads that are not ours ==")
is("empty",         Codec.DecodePayload("", dir), nil)
is("wrong version", Codec.DecodePayload("9:2026-12-18:steps=1/2", dir), nil)
is("no version",    Codec.DecodePayload("2026-12-18:steps=1/2", dir), nil)
is("bad day",       Codec.DecodePayload("1:2026-13-45:steps=1/2", dir), nil)
is("short day",     Codec.DecodePayload("1:26-12-18:steps=1/2", dir), nil)
is("ancient day",   Codec.DecodePayload("1:1999-12-18:steps=1/2", dir), nil)
is("far future",    Codec.DecodePayload("1:2999-12-18:steps=1/2", dir), nil)
is("no metrics",    Codec.DecodePayload("1:2026-12-18:", dir), nil)
is("unknown only",  Codec.DecodePayload("1:2026-12-18:mana=1/2", dir), nil)
is("pipe present",  Codec.DecodePayload("1:2026-12-18:steps=1/2:x=|cff00ff00", dir), nil)
is("newline",       Codec.DecodePayload("1:2026-12-18:steps=1/2\n", dir), nil)
is("too long",      Codec.DecodePayload("1:2026-12-18:steps=1/2" .. string.rep("x", 300), dir), nil)
is("zero goal",     Codec.DecodePayload("1:2026-12-18:steps=1/0", dir), nil)
is("nil",           Codec.DecodePayload(nil, dir), nil)
is("table",         Codec.DecodePayload({}, dir), nil)

print("== a payload field from a newer build is ignored, not fatal ==")
local future = Codec.DecodePayload("1:2026-12-18:steps=1/2:r=0/3:z=whatever:q=99", dir)
ok("decoded anyway", future ~= nil)
is("known field kept", future and future.rings and future.rings.total, 3)

print("== too many fields is refused rather than walked ==")
is("field flood", Codec.DecodePayload("1:2026-12-18:steps=1/2" .. string.rep(":a=1", 40), dir), nil)

print("== too many metric records is capped ==")
local flood = {}
for i = 1, 40 do table.insert(flood, "steps=1/2") end
local floodP = Codec.DecodePayload("1:2026-12-18:" .. table.concat(flood, ","), dir)
ok("capped or refused", floodP == nil or #floodP.metrics <= Codec.MAX_METRICS,
    floodP and #floodP.metrics)

print("== framing ==")
is("frame", Codec.Frame("?", "1:2026-12-18"), "?:1:2026-12-18")
local kind, body = Codec.Unframe("=:1:2026-12-18:steps=1/2")
is("kind", kind, "=")
is("body", body, "1:2026-12-18:steps=1/2")
is("unframe empty", Codec.Unframe(""), nil)
is("unframe short", Codec.Unframe("?"), nil)
is("unframe nil",   Codec.Unframe(nil), nil)
local hk, hb = Codec.Unframe("h:")
is("empty body kind", hk, "h")
is("empty body", hb, "")

print("== encode refuses a claim it cannot stand behind ==")
is("no metrics",   Codec.EncodeLine({ metrics = {} }, dir), nil)
is("nil claim",    Codec.EncodeLine(nil, dir), nil)
is("nil dir",      Codec.EncodeLine(claim(), nil), nil)
is("payload needs a day", Codec.EncodePayload({ metrics = claim().metrics }, dir), nil)
is("unknown metric only",
    Codec.EncodeLine({ metrics = { { id = "mana", value = 1, goal = 2 } } }, dir), nil)
is("zero goal dropped",
    Codec.EncodeLine({ metrics = { { id = "steps", value = 1, goal = 0 } } }, dir), nil)

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
