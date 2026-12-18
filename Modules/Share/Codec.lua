-- Hearthbeat share codec: turning a day's rings into something that can
-- travel, and - much more carefully - turning what arrives back into a day's
-- rings.
--
-- Two formats, on purpose:
--
--   The chat line is plain prose. It is what a player without the add-on
--   reads, so it has to make sense on its own:
--
--     [Hearthbeat] today: Steps 12,431/10,000 - Sleep 7h52m/8h - Meals 3/3
--
--   It is not a hyperlink. The server strips link types it does not know from
--   outgoing chat, and a readable line is the better thing to send anyway.
--   Players who do have the add-on never see the raw line: a chat filter
--   recognises it and swaps in a clickable link (see Comms.lua).
--
--   The addon payload is compact, for the detail a chat line should not
--   carry:
--
--     1:2026-12-18:steps=12431/10000,sleep=28320/28800:r=2/3:s=4:a=5100
--
-- Both are parsed defensively. Everything here assumes the input was written
-- by someone trying to break the receiver, because it was: the sender is
-- another player's machine. Nothing in this file can error on bad input - it
-- returns nil - and nothing it returns is trusted as true. Plausible.lua
-- decides whether a well-formed claim is believable; this file only decides
-- whether it is well formed.
--
-- Pure Lua, no game API, so Tests/ runs it directly.

local _, HB = ...

local Share = HB.Share or {}
HB.Share = Share

local Codec = {}
Share.Codec = Codec

---------------------------------------------------------------------------
-- Hard limits. These are parse limits, not judgements: anything past them is
-- refused outright rather than examined. Plausible.lua holds the limits that
-- need arithmetic.
---------------------------------------------------------------------------
Codec.TAG = "[Hearthbeat]"
Codec.VERSION = 1

Codec.MAX_LINE = 255          -- SendChatMessage's own limit
Codec.MAX_PAYLOAD = 240       -- addon messages cap at 255 including the prefix
Codec.MAX_METRICS = 12        -- a claim with more is not a Hearthbeat claim
Codec.MAX_ID = 16             -- metric ids are short words
Codec.MAX_STRING = 32         -- any other string off the wire
Codec.MAX_NUMBER = 1e12       -- past this the number is noise, not a value

local SEP = " \194\183 "      -- " U+00B7 ", the separator between metrics
local DASH = " - "

---------------------------------------------------------------------------
-- Strings off the wire
---------------------------------------------------------------------------

-- Strip every UI escape sequence, then cap the length.
--
-- This is the quiet one that matters. A metric id of "|Hitem:6948|h[Hearth-
-- stone]|h" would put a working item link inside our own profile card, and
-- "|TInterface\\...:64|t" would put an arbitrary 64px texture there. Colour
-- codes would let a sender restyle our UI. None of that is hypothetical: it
-- is one gsub away if a wire string ever reaches a FontString unexamined, so
-- every string is cleaned here, at the boundary, rather than wherever it is
-- eventually drawn.
function Codec.Clean(s)
    if type(s) ~= "string" then return nil end
    -- Drop the pipe entirely. Nothing legitimate in a claim contains one,
    -- and removing the character is a stronger guarantee than trying to
    -- match every escape sequence the client understands.
    s = s:gsub("|", "")
    -- Control characters, including the newlines that would let one claim
    -- pretend to be several lines.
    s = s:gsub("%c", "")
    if #s > Codec.MAX_STRING then s = s:sub(1, Codec.MAX_STRING) end
    return s
end

-- A metric id has to look like a Lua identifier: it indexes a day record.
function Codec.CleanId(s)
    if type(s) ~= "string" then return nil end
    if #s == 0 or #s > Codec.MAX_ID then return nil end
    if not s:match("^[%a][%w_]*$") then return nil end
    return s
end

---------------------------------------------------------------------------
-- Numbers off the wire
---------------------------------------------------------------------------

-- tonumber with the teeth in. Rejects NaN, infinity, negatives, anything
-- past MAX_NUMBER, and the hex and exponent forms tonumber would otherwise
-- accept ("0x10", "1e400") - a claim only ever contains plain digits.
function Codec.Number(s)
    if type(s) == "number" then
        if s ~= s then return nil end                     -- NaN
        if s == math.huge or s == -math.huge then return nil end
        if s < 0 or s > Codec.MAX_NUMBER then return nil end
        return s
    end
    if type(s) ~= "string" then return nil end
    s = s:gsub(",", "")
    if not s:match("^%d+$") then return nil end
    if #s > 13 then return nil end                        -- cheap overflow gate
    local n = tonumber(s)
    if not n or n ~= n or n > Codec.MAX_NUMBER then return nil end
    return n
end

---------------------------------------------------------------------------
-- Values, by kind
--
-- A module says what shape its number is with `wireKind`, the same way it
-- says what its goal step is. Two kinds cover everything the app tracks:
--
--   "count"    12431      a plain tally
--   "seconds"  7h52m      a duration
--
-- Anything else is treated as a count. A new metric inherits sharing by
-- adding one field, which is the point of the module contract.
---------------------------------------------------------------------------

local function formatSeconds(v)
    v = math.floor(v + 0.5)
    local h = math.floor(v / 3600)
    local m = math.floor((v % 3600) / 60)
    if h > 0 then
        if m > 0 then return h .. "h" .. m .. "m" end
        return h .. "h"
    end
    return m .. "m"
end

local function comma(v)
    local s = tostring(math.floor(v + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return out
end

function Codec.FormatValue(kind, v)
    v = tonumber(v) or 0
    if v < 0 then v = 0 end
    if kind == "seconds" then return formatSeconds(v) end
    return comma(v)
end

-- The inverse, deriving the kind from the shape rather than being told it.
-- Returns value, kind. The caller cross-checks that kind against the module
-- it has registered, so a duration arriving where a count belongs is caught
-- rather than silently multiplied by sixty.
function Codec.ParseValue(s)
    if type(s) ~= "string" then return nil end
    if #s > 24 then return nil end
    local h, m = s:match("^(%d+)h(%d+)m$")
    if h then
        local hv, mv = Codec.Number(h), Codec.Number(m)
        if not hv or not mv or mv >= 60 then return nil end
        return hv * 3600 + mv * 60, "seconds"
    end
    h = s:match("^(%d+)h$")
    if h then
        local hv = Codec.Number(h)
        if not hv then return nil end
        return hv * 3600, "seconds"
    end
    m = s:match("^(%d+)m$")
    if m then
        local mv = Codec.Number(m)
        if not mv then return nil end
        return mv * 60, "seconds"
    end
    local n = Codec.Number(s)
    if not n then return nil end
    return n, "count"
end

---------------------------------------------------------------------------
-- The metric directory
--
-- The codec never reaches into HB for the module list, so tests can hand it
-- a directory of their own. Build one from a plain ordered list:
--
--   Codec.Directory({ { id = "steps", title = "Steps", wireKind = "count" } })
---------------------------------------------------------------------------
function Codec.Directory(list)
    local dir = { list = {}, byId = {}, byTitle = {} }
    for _, def in ipairs(list or {}) do
        local id = Codec.CleanId(def.id)
        if id then
            local entry = {
                id = id,
                title = Codec.Clean(def.title) or id,
                wireKind = (def.wireKind == "seconds") and "seconds" or "count",
            }
            table.insert(dir.list, entry)
            dir.byId[id] = entry
            -- A line is matched on the module's title, which is what a human
            -- reads. The id is accepted too, so a build that has renamed a
            -- module's title can still read a line from one that has not -
            -- ids are the stable half of the contract.
            dir.byTitle[entry.title:lower()] = entry
            if dir.byTitle[id] == nil then dir.byTitle[id] = entry end
        end
    end
    return dir
end

---------------------------------------------------------------------------
-- The chat line
---------------------------------------------------------------------------

-- claim = {
--   metrics = { { id = "steps", value = 12431, goal = 10000 }, ... },
--   rings   = { closed = 2, total = 3 },
--   streak  = 4,
-- }
--
-- Returns the line, and the number of metrics that fitted. Chat has a hard
-- 255-character limit, so a player tracking eight metrics gets the first few
-- rather than a truncated mess.
function Codec.EncodeLine(claim, dir)
    if type(claim) ~= "table" or type(dir) ~= "table" then return nil end
    local parts = {}
    local used = 0

    local head = Codec.TAG .. " today: "
    local tail = ""
    local rings = claim.rings
    if type(rings) == "table" then
        local closed, total = Codec.Number(rings.closed), Codec.Number(rings.total)
        if closed and total and total > 0 then
            tail = DASH .. string.format("%d of %d rings closed", closed, total)
        end
    end
    local streak = Codec.Number(claim.streak)
    if streak and streak > 0 then
        tail = tail .. (tail == "" and DASH or ", ")
            .. string.format("%d day streak", streak)
    end

    for _, m in ipairs(claim.metrics or {}) do
        if used >= Codec.MAX_METRICS then break end
        local entry = dir.byId[m.id or ""]
        local value, goal = Codec.Number(m.value), Codec.Number(m.goal)
        if entry and value and goal and goal > 0 then
            local chunk = string.format("%s %s/%s", entry.title,
                Codec.FormatValue(entry.wireKind, value),
                Codec.FormatValue(entry.wireKind, goal))
            local candidate = table.concat(parts, SEP)
            candidate = (#parts > 0 and (candidate .. SEP) or "") .. chunk
            if #head + #candidate + #tail <= Codec.MAX_LINE then
                table.insert(parts, chunk)
                used = used + 1
            else
                break
            end
        end
    end

    if #parts == 0 then return nil end
    return head .. table.concat(parts, SEP) .. tail, used
end

-- The inverse. Returns a claim, or nil if this was not one of our lines.
--
-- Unknown metric names are skipped rather than failing the whole parse, so a
-- player on an older build reading a newer line still gets the metrics they
-- share, instead of nothing. `day` is deliberately left nil: the line says
-- "today", and the sender's today is not necessarily the receiver's, so the
-- card labels it rather than inventing a date.
function Codec.DecodeLine(text, dir)
    if type(text) ~= "string" or type(dir) ~= "table" then return nil end
    if #text > Codec.MAX_LINE * 2 then return nil end     -- not ours, whatever it is

    local body = text:match("^%s*" .. "%[Hearthbeat%]" .. "%s*today:%s*(.+)$")
    if not body then return nil end
    body = body:gsub("|", "")

    -- Split the prose off the metric list.
    local metricPart, tailPart = body, nil
    local at = body:find(DASH, 1, true)
    if at then
        metricPart = body:sub(1, at - 1)
        tailPart = body:sub(at + #DASH)
    end

    local claim = { metrics = {} }

    local seen = {}
    local count = 0
    for chunk in (metricPart .. SEP):gmatch("(.-)" .. SEP) do
        count = count + 1
        if count > Codec.MAX_METRICS then break end
        local title, value, goal = chunk:match("^%s*(.-)%s+(%S+)/(%S+)%s*$")
        if title then
            local entry = dir.byTitle[title:lower()]
            if entry and not seen[entry.id] then
                local v, vk = Codec.ParseValue(value)
                local g, gk = Codec.ParseValue(goal)
                -- The kind has to match what this client knows the metric to
                -- be. A duration arriving where a count belongs is a broken
                -- or hostile claim, not something to coerce.
                if v and g and vk == entry.wireKind and gk == entry.wireKind and g > 0 then
                    seen[entry.id] = true
                    table.insert(claim.metrics, { id = entry.id, value = v, goal = g })
                end
            end
        end
    end

    if #claim.metrics == 0 then return nil end

    if tailPart then
        local closed, total = tailPart:match("(%d+)%s+of%s+(%d+)%s+rings")
        if closed and total then
            local c, t = Codec.Number(closed), Codec.Number(total)
            if c and t then claim.rings = { closed = c, total = t } end
        end
        local streak = tailPart:match("(%d+)%s+day%s+streak")
        if streak then claim.streak = Codec.Number(streak) end
    end

    return claim
end

---------------------------------------------------------------------------
-- The addon payload
--
--   1:2026-12-18:steps=12431/10000,sleep=28320/28800:r=2/3:s=4:a=5100
--
-- Version, day, metrics, then `k=v` extras. Unknown extras are ignored, so
-- the format can grow without a flag day. Values are raw numbers here, not
-- the prose forms - this half is never read by a human.
---------------------------------------------------------------------------

Codec.DAY_PATTERN = "^(%d%d%d%d)%-(%d%d)%-(%d%d)$"

function Codec.ValidDay(s)
    if type(s) ~= "string" or #s ~= 10 then return nil end
    local y, m, d = s:match(Codec.DAY_PATTERN)
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    if y < 2024 or y > 2100 then return nil end
    return s
end

function Codec.EncodePayload(claim, dir)
    if type(claim) ~= "table" or type(dir) ~= "table" then return nil end
    local day = Codec.ValidDay(claim.day)
    if not day then return nil end

    local metrics = {}
    for _, m in ipairs(claim.metrics or {}) do
        if #metrics >= Codec.MAX_METRICS then break end
        local entry = dir.byId[m.id or ""]
        local value, goal = Codec.Number(m.value), Codec.Number(m.goal)
        if entry and value and goal and goal > 0 then
            table.insert(metrics, string.format("%s=%d/%d", entry.id,
                math.floor(value + 0.5), math.floor(goal + 0.5)))
        end
    end
    if #metrics == 0 then return nil end

    local out = { tostring(Codec.VERSION), day, table.concat(metrics, ",") }

    local rings = claim.rings
    if type(rings) == "table" then
        local c, t = Codec.Number(rings.closed), Codec.Number(rings.total)
        if c and t then
            table.insert(out, string.format("r=%d/%d", math.floor(c), math.floor(t)))
        end
    end
    local streak = Codec.Number(claim.streak)
    if streak then table.insert(out, "s=" .. math.floor(streak)) end
    local active = Codec.Number(claim.active)
    if active then table.insert(out, "a=" .. math.floor(active)) end

    local s = table.concat(out, ":")
    -- Too long is a bug in the caller, not something to split across
    -- messages: a reassembly buffer is an unbounded-growth attack surface,
    -- and a day of rings has no business needing one. Drop the extras, then
    -- metrics, until it fits.
    while #s > Codec.MAX_PAYLOAD and #out > 3 do
        table.remove(out)
        s = table.concat(out, ":")
    end
    if #s > Codec.MAX_PAYLOAD then return nil end
    return s
end

function Codec.DecodePayload(text, dir)
    if type(text) ~= "string" or type(dir) ~= "table" then return nil end
    if #text == 0 or #text > Codec.MAX_PAYLOAD then return nil end
    if text:find("|", 1, true) or text:find("%c") then return nil end

    local fields = {}
    for field in (text .. ":"):gmatch("(.-):") do
        table.insert(fields, field)
        if #fields > 24 then return nil end
    end
    if #fields < 3 then return nil end

    if Codec.Number(fields[1]) ~= Codec.VERSION then return nil end
    local day = Codec.ValidDay(fields[2])
    if not day then return nil end

    local claim = { day = day, metrics = {} }
    local seen = {}
    local count = 0
    for record in (fields[3] .. ","):gmatch("(.-),") do
        count = count + 1
        if count > Codec.MAX_METRICS then break end
        local id, value, goal = record:match("^([%a][%w_]*)=(%d+)/(%d+)$")
        id = id and Codec.CleanId(id) or nil
        if id and dir.byId[id] and not seen[id] then
            local v, g = Codec.Number(value), Codec.Number(goal)
            if v and g and g > 0 then
                seen[id] = true
                table.insert(claim.metrics, { id = id, value = v, goal = g })
            end
        end
    end
    if #claim.metrics == 0 then return nil end

    for i = 4, #fields do
        local key, value = fields[i]:match("^(%a)=(.+)$")
        if key == "r" then
            local c, t = value:match("^(%d+)/(%d+)$")
            local cn, tn = Codec.Number(c), Codec.Number(t)
            if cn and tn then claim.rings = { closed = cn, total = tn } end
        elseif key == "s" then
            claim.streak = Codec.Number(value)
        elseif key == "a" then
            claim.active = Codec.Number(value)
        end
        -- Anything else is from a newer build. Ignore it and carry on.
    end

    return claim
end

---------------------------------------------------------------------------
-- Message framing for the addon channel. One character of kind, then the
-- body, so a receiver can route without parsing.
---------------------------------------------------------------------------
Codec.KIND = {
    REQUEST = "?",   -- ?:1:2026-12-18      "send me that day"
    REPLY   = "=",   -- =:<payload>
    HELLO   = "h",   -- h:0.3.0             "I have the add-on"
    DECLINE = "!",   -- !:off
}

function Codec.Frame(kind, body)
    if type(kind) ~= "string" or #kind ~= 1 then return nil end
    body = body or ""
    if type(body) ~= "string" then return nil end
    local s = kind .. ":" .. body
    if #s > Codec.MAX_PAYLOAD + 2 then return nil end
    return s
end

function Codec.Unframe(text)
    if type(text) ~= "string" then return nil end
    if #text < 2 or #text > Codec.MAX_PAYLOAD + 2 then return nil end
    local kind, body = text:match("^(.):(.*)$")
    if not kind then return nil end
    return kind, body
end

return Codec
