-- The share feature against a mock client, end to end: boot the whole
-- add-on, share a line, receive a line, answer a request, and have a hostile
-- stranger throw rubbish at it.
--
-- Two clients cannot be run in one Lua state, so the far end is simulated
-- the only way that is actually faithful: by feeding this client exactly the
-- bytes a second client would have sent, produced by the same codec. That
-- covers the protocol. What it cannot cover is whether the client really
-- delivers them - see the in-game checklist in the README.
--
-- This file installs its own chat, addon-message and roster mocks on top of
-- Tests/mock_wow.lua rather than extending it, so it does not collide with
-- whatever else is being changed in the mock.
--
--   lua5.1 Tests/share_integration.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"
package.path = root .. "Tests/?.lua;" .. package.path

io.stdout:setvbuf("no")

local mock = require("mock_wow")
mock.install(_G)

-- The mock's GetTime is os.clock(), which is CPU time and barely moves while
-- a test drives OnUpdate by hand. The send queue paces itself off GetTime,
-- so without a clock that actually advances the queue would stall after one
-- message and the throttling tests would pass for the wrong reason. Model
-- wall time instead, and advance it with every tick.
local clock = 10000
_G.GetTime = function() return clock end

local function tick(dt, steps)
    for _ = 1, (steps or 1) do
        clock = clock + dt
        mock.tick(dt, 1)
    end
end

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-42s got %-18s want %s",
            name, tostring(got), tostring(want)))
    end
end
local function ok(name, cond, detail)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-42s %s", name, tostring(detail or "")))
    end
end
local function try(name, fn)
    local good, err = pcall(fn)
    if good then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-42s %s", name, tostring(err)))
    end
end

---------------------------------------------------------------------------
-- Chat, addon messages and rosters
---------------------------------------------------------------------------
local chat = {}        -- what we sent to chat
local addonSent = {}   -- what we sent over the addon channel
local filters = {}     -- installed chat message filters
local linkHandlers = {}-- EventRegistry "SetItemRef" listeners

-- The global SendChatMessage is a deprecation shim on this client and the
-- shims are off, so the real function is C_ChatInfo.SendChatMessage. It is
-- deliberately NOT defined as a global here: if the add-on reached for the
-- global it would get nil, and the test would catch that rather than passing
-- against a mock that is more forgiving than the client.
local registeredPrefixes = {}
local addonChannelRestricted = false
local nextSendResult = 0

_G.C_ChatInfo = {
    SendChatMessage = function(text, chatType, _, target)
        table.insert(chat, { text = text, chatType = chatType, target = target })
        -- Returns nothing at all on this client.
    end,
    RegisterAddonMessagePrefix = function(prefix)
        registeredPrefixes[prefix] = true
        return 0                      -- RegisterAddonMessagePrefixResult.Success
    end,
    IsAddonMessagePrefixRegistered = function(prefix)
        return registeredPrefixes[prefix] and true or false
    end,
    AreOutgoingAddonChatMessagesRestricted = function()
        return addonChannelRestricted
    end,
    SendAddonMessage = function(prefix, text, chatType, target)
        table.insert(addonSent, {
            prefix = prefix, text = text, chatType = chatType, target = target,
        })
        return nextSendResult         -- Enum.SendAddonMessageResult
    end,
}

_G.ChatFrameUtil = {
    AddMessageEventFilter = function(event, fn)
        filters[event] = filters[event] or {}
        table.insert(filters[event], fn)
        return true
    end,
}

-- The `addon` link type's handler fans out through EventRegistry.
_G.EventRegistry = {
    RegisterCallback = function(_, event, fn)
        if event == "SetItemRef" then table.insert(linkHandlers, fn) end
        return true
    end,
}
_G.SetItemRef = function() end

-- Rosters. Driveable from the test.
--
-- GetGuildRosterInfo does not exist on this client, so the guild roster is
-- mocked the way the client actually exposes it: C_Club.GetGuildClubId, then
-- GetClubMembers, then GetMemberInfo.
local roster = { guild = {}, party = {}, friends = {} }
_G.IsInGuild = function() return #roster.guild > 0 end
_G.IsInGroup = function() return #roster.party > 0 end
_G.IsInRaid = function() return false end
_G.C_Club = {
    GetGuildClubId = function() return #roster.guild > 0 and "guild-club" or nil end,
    GetClubMembers = function(clubId)
        if clubId ~= "guild-club" then return nil end
        local ids = {}
        for i = 1, #roster.guild do ids[i] = i end
        return ids
    end,
    GetMemberInfo = function(clubId, memberId)
        if clubId ~= "guild-club" then return nil end
        local n = roster.guild[memberId]
        return n and { name = n } or nil
    end,
}
_G.C_FriendList = {
    IsLegacyFriendSystemEnabled = function() return true end,
    GetNumFriends = function() return #roster.friends end,
    GetFriendInfoByIndex = function(i)
        local n = roster.friends[i]
        return n and { name = n } or nil
    end,
}

-- party1..4 resolve through UnitName, which mock_wow defines as the player.
local baseUnitName = _G.UnitName
_G.UnitName = function(unit)
    if type(unit) == "string" then
        local idx = unit:match("^party(%d)$")
        if idx then return roster.party[tonumber(idx)] end
        if unit:match("^raid%d+$") then return nil end
    end
    return baseUnitName(unit)
end

-- Deliver a chat message through the installed filters, the way the client
-- does, and return what would have been displayed.
local function deliverChat(event, message, sender)
    local args = { message, sender }
    for _, fn in ipairs(filters[event] or {}) do
        local suppress, newMessage, newSender = fn(nil, event, args[1], args[2])
        if suppress == true then return nil end
        if newMessage then args[1] = newMessage end
        if newSender then args[2] = newSender end
    end
    return args[1], args[2]
end

local function clickLink(link)
    -- EventRegistry callbacks receive (owner, link, text, button, frame).
    for _, fn in ipairs(linkHandlers) do fn(nil, link, link, "LeftButton") end
end

---------------------------------------------------------------------------
print("== load and boot ==")
local HB, files = mock.load(root)
ok("share files loaded", #files >= 26, #files .. " files")
try("ADDON_LOADED", function() mock.fire("ADDON_LOADED", "Hearthbeat") end)
try("PLAYER_LOGIN", function() mock.fire("PLAYER_LOGIN") end)

local Share = HB.Share
ok("share namespace", Share ~= nil)
local Codec, Plausible, Comms = Share.Codec, Share.Plausible, Share.Comms
ok("codec", Codec ~= nil)
ok("plausible", Plausible ~= nil)
ok("comms", Comms ~= nil)
is("module registered", HB:GetModule("share") ~= nil, true)
is("share is not a metric", HB:GetModule("share").metric, nil)
is("still three metrics", #HB:Metrics(), 3)

print("== it wired itself to the client ==")
is("prefix registered", registeredPrefixes[Comms.PREFIX], true)
ok("chat filters installed", filters["CHAT_MSG_GUILD"] ~= nil)
ok("filter on whispers too", filters["CHAT_MSG_WHISPER"] ~= nil)
ok("link handler registered", #linkHandlers > 0, #linkHandlers)
ok("addon channel checked open", Comms.addonChannelOpen == true)

print("== the directory follows the metric contract ==")
local dir = Share.BuildDirectory()
ok("built", dir ~= nil)
is("three entries", dir and #dir.list, 3)
is("sleep is a duration", dir and dir.byId.sleep.wireKind, "seconds")
is("steps is a count", dir and dir.byId.steps.wireKind, "count")
is("matched by title", dir and dir.byTitle["steps"] ~= nil, true)
is("food matched by its id too", dir and dir.byTitle["meals"] ~= nil, true)

print("== give the character a day worth sharing ==")
mock.state.speed = 7
tick(0.1, 200)
mock.state.speed = 0
HB:SetGoal("steps", 10)
HB:CheckGoals()
local claim = Share:MyClaim()
ok("claim built", claim ~= nil)
is("claim day is today", claim and claim.day, HB:TodayKey())
is("claim has every metric", claim and #claim.metrics, 3)
ok("claim carries time on foot", claim and claim.active and claim.active > 0, claim and claim.active)

print("== our own claim passes our own envelope ==")
-- This one matters: if the add-on's own honest output were flagged, the
-- envelope would be wrong, not the player.
local selfCheck = Plausible.Check(claim, dir)
is("verdict on our own day", selfCheck.verdict, "ok")
if selfCheck.verdict ~= "ok" then
    for _, r in ipairs(selfCheck.reasons) do print("      reason: " .. r.text) end
end
-- The goal above was set to 10 steps, far below the settings stepper's own
-- minimum. That must NOT be flagged: an easy goal is a choice about your own
-- day, not a forged measurement, and the card shows the goal anyway.
is("an easy goal is nobody's business", selfCheck.verdict, "ok")

print("== sharing to guild ==")
roster.guild = { "Bybsie", "Byblock" }
try("share", function() Share:ShareTo("guild") end)
is("one chat line sent", #chat, 1)
is("to guild", chat[1] and chat[1].chatType, "GUILD")
ok("line is tagged", chat[1] and chat[1].text:find(Codec.TAG, 1, true) ~= nil, chat[1] and chat[1].text)
ok("line fits chat", chat[1] and #chat[1].text <= 255, chat[1] and #chat[1].text)
ok("line carries no escapes", chat[1] and not chat[1].text:find("|", 1, true), chat[1] and chat[1].text)
print("      " .. tostring(chat[1] and chat[1].text))

print("== a player without the add-on reads plain text ==")
-- Nothing in the line is a hyperlink, so an un-modded client shows exactly
-- what was sent. That is the whole promotion angle.
ok("no link markup", chat[1] and not chat[1].text:find("|H", 1, true))
ok("mentions the add-on", chat[1] and chat[1].text:find("Hearthbeat", 1, true) ~= nil)

print("== a player with the add-on gets a link ==")
local shown = deliverChat("CHAT_MSG_GUILD", chat[1].text, "Byblock")
ok("message was rewritten", shown ~= chat[1].text, shown)
ok("it is a link", shown and shown:find("|Haddon:hearthbeat:", 1, true) ~= nil, shown)
ok("link carries only a number",
    shown and shown:match("|Haddon:hearthbeat:(%d+)|h") ~= nil, shown)
print("      " .. tostring(shown))

print("== clicking it opens a card ==")
local token = shown:match("|Haddon:hearthbeat:(%d+)|h")
try("click", function() clickLink("addon:hearthbeat:" .. token) end)
local card = Share.UI and Share.UI.card
ok("card exists", card ~= nil)
ok("card is shown", card and card:IsShown())
is("card names the sender from the envelope", card and card.who:GetText(), "Byblock")
ok("card says it is reported", card and card.reported:GetText():lower():find("reported") ~= nil,
    card and card.reported:GetText())
ok("card carries the disclaimer",
    card and card.footer:GetText():find("own machine", 1, true) ~= nil,
    card and card.footer:GetText())

print("== and asks the sender for the detail ==")
local req = nil
for _, m in ipairs(addonSent) do
    if m.text:sub(1, 2) == "?:" then req = m end
end
-- The queue drains on a timer, so let it tick.
tick(0.3, 4)
for _, m in ipairs(addonSent) do
    if m.text:sub(1, 2) == "?:" then req = m end
end
ok("a request went out", req ~= nil, #addonSent .. " addon messages")
is("by whisper", req and req.chatType, "WHISPER")
is("to the sender", req and req.target, "Byblock")

print("== a chat line that is not ours is left alone ==")
for _, text in ipairs({
    "hello guild",
    "I use Hearthbeat and it is good",
    "[Hearthbeat] today: nonsense",
    "[Hearthbeat]",
    "",
}) do
    local out = deliverChat("CHAT_MSG_GUILD", text, "Byblock")
    is("untouched: " .. (text == "" and "(empty)" or text:sub(1, 28)), out, text)
end

print("== answering a request from a guildmate ==")
local before = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Byblock")
tick(0.3, 6)
local reply = nil
for i = before + 1, #addonSent do
    if addonSent[i].text:sub(1, 2) == "=:" then reply = addonSent[i] end
end
ok("replied", reply ~= nil, "nothing sent")
is("by whisper", reply and reply.chatType, "WHISPER")
is("to the asker", reply and reply.target, "Byblock")
ok("payload fits one message", reply and #reply.text <= 255, reply and #reply.text)
-- And the reply is a payload the other end can actually read.
local kind, body = Codec.Unframe(reply and reply.text or "")
is("framed as a reply", kind, "=")
local roundTrip = body and Codec.DecodePayload(body, dir) or nil
ok("payload decodes", roundTrip ~= nil)
is("same day", roundTrip and roundTrip.day, HB:TodayKey())
is("same metrics", roundTrip and #roundTrip.metrics, 3)

print("== a stranger gets nothing, not even a refusal ==")
roster.guild, roster.party, roster.friends = {}, {}, {}
Comms.sharedWith = {}
local quiet = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Ganker")
tick(0.3, 6)
is("silence", #addonSent, quiet)
is("not remembered as a peer", Share.peers["ganker"], nil)

print("== but someone we shared with may ask ==")
chat = {}
try("whisper a share", function() Share:ShareTo("whisper", "Pal") end)
is("whispered", chat[1] and chat[1].chatType, "WHISPER")
local afterShare = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Pal")
tick(0.3, 6)
ok("answered", #addonSent > afterShare, "no reply")

print("== and a friend, and a party member ==")
for label, setup in pairs({
    friend = function() roster.friends = { "Mate" } end,
    party  = function() roster.party = { "Mate" } end,
}) do
    roster.guild, roster.party, roster.friends = {}, {}, {}
    Comms.sharedWith = {}
    Comms.inbound = {}
    setup()
    local n = #addonSent
    Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Mate")
    tick(0.3, 6)
    ok("answered a " .. label, #addonSent > n, "no reply")
end

print("== receiving a profile ==")
roster.guild = { "Bybsie", "Byblock" }
local theirClaim = {
    day = HB:TodayKey(),
    metrics = {
        { id = "steps", value = 9000, goal = 10000 },
        { id = "sleep", value = 7 * 3600, goal = 8 * 3600 },
        { id = "meals", value = 3, goal = 3 },
    },
    rings = { closed = 1, total = 3 },
    streak = 2,
    active = 2000,
}
local theirPayload = Codec.EncodePayload(theirClaim, dir)
ok("far end could encode it", theirPayload ~= nil)
Comms:OnAddonMessage(Comms.PREFIX, "=:" .. theirPayload, "WHISPER", "Byblock")
local peer = Share.peers["byblock"]
ok("peer remembered", peer ~= nil)
is("their steps", peer and peer.claim and peer.claim.metrics[1].value, 9000)
is("judged ok", peer and peer.verdict and peer.verdict.verdict, "ok")
is("name from the envelope", peer and peer.name, "Byblock")

print("== an impossible profile is kept and marked, not dropped ==")
local liar = {
    day = HB:TodayKey(),
    metrics = { { id = "steps", value = 900000, goal = 10000 } },
    rings = { closed = 3, total = 3 },
    streak = 1,
    active = 600,
}
Comms:OnAddonMessage(Comms.PREFIX, "=:" .. Codec.EncodePayload(liar, dir), "WHISPER", "Cheater")
local cheat = Share.peers["cheater"]
ok("still listed", cheat ~= nil)
is("marked impossible", cheat and cheat.verdict and cheat.verdict.verdict, "impossible")
ok("with a readable reason", cheat and #cheat.verdict.reasons > 0)
ok("the reason mentions the problem",
    cheat and cheat.verdict.reasons[1] and #cheat.verdict.reasons[1].text > 10,
    cheat and cheat.verdict.reasons[1] and cheat.verdict.reasons[1].text)

print("== the comparison page ==")
try("open", function() HB:OpenDashboard("share") end)
local page = HB.Dashboard.frame.pages["share"]
ok("page built", page ~= nil)
try("refresh", function() page:Refresh() end)
try("refresh again", function() page:Refresh() end)
try("narrow window", function()
    HB.Dashboard.frame:SetSize(700, 530)
    page:Refresh()
end)
try("wide window", function()
    HB.Dashboard.frame:SetSize(1200, 900)
    page:Refresh()
end)

print("== Refresh says what it did (reported as a dead button) ==")
-- Reported from a live client: "the refresh button doesn't work there".
-- It was working - it just had nothing to say. Refresh returns (true, 0)
-- when there is nobody to ask or the addon channel is shut, and the button
-- printed nothing in either case, so pressing it did nothing observable.
-- The count is what the button branches on, so that is what is pinned here.
roster.guild, roster.party = {}, {}
Comms.queue, Comms.queueHead = {}, 1
Comms.lockedOut, Comms.addonChannelOpen = false, true

Share.lastRefresh = 0
local didRefresh, sent = Share:Refresh()
is("solo: it still succeeds", didRefresh, true)
is("but asks nobody", sent, 0)

-- In a guild there is somebody to ask.
roster.guild = { "Bybsie", "Byblock" }
Share.lastRefresh = 0
local didGuild, sent2 = Share:Refresh()
is("in a guild: asks someone", didGuild, true)
ok("at least one channel", sent2 >= 1, sent2)

-- A shut channel is the other way to ask nobody, and the button tells the
-- player that rather than looking broken.
Comms.addonChannelOpen, Comms.lockedOut = false, true
Share.lastRefresh = 0
local didShut, sent3 = Share:Refresh()
is("shut channel: still succeeds", didShut, true)
is("and asks nobody", sent3, 0)
Comms.addonChannelOpen, Comms.lockedOut = true, false

-- The cooldown is the one case that is a refusal, and it reports seconds.
Share.lastRefresh = 0
Share:Refresh()
local didSecond, wait = Share:Refresh()
is("second press is refused", didSecond, false)
ok("and says how long", type(wait) == "number" and wait > 0, wait)
roster.guild = {}

print("== peers are sorted and bounded ==")
local list = Share:PeerList()
ok("both listed", #list >= 2, #list)
ok("best day first", (list[1].claim.rings.closed or 0) >= (list[2].claim.rings.closed or 0))
for i = 1, 120 do
    Share:Remember("Filler" .. i, theirClaim, { verdict = "ok", reasons = {} }, "addon")
end
ok("peer table capped", Share.peerCount <= Share.MAX_PEERS, Share.peerCount)
try("page survives a full table", function() page:Refresh() end)

print("== nothing from the wire reached the save file ==")
-- The strongest version of "do not let a hostile payload grow the save
-- file": nothing received is persisted at all.
local function deepFind(t, needle, depth)
    if depth > 6 or type(t) ~= "table" then return false end
    for k, v in pairs(t) do
        if type(k) == "string" and k:lower():find(needle, 1, true) then return true end
        if type(v) == "string" and v:lower():find(needle, 1, true) then return true end
        if type(v) == "table" and deepFind(v, needle, depth + 1) then return true end
    end
    return false
end
is("no peer names saved", deepFind(_G.HearthbeatDB, "byblock", 0), false)
is("no cheater saved", deepFind(_G.HearthbeatDB, "cheater", 0), false)
is("no filler saved", deepFind(_G.HearthbeatDB, "filler", 0), false)
ok("settings do hold the switch", HB.db.settings.share ~= nil)

print("== throttling: a token bucket, burst 10 then 1/second ==")
-- The same shape the client's own message queue uses, so Hearthbeat spends
-- from the shared budget at a rate the client considers sustainable.
Comms.queue, Comms.queueHead, Comms.dropped = {}, 1, 0
for i = 1, 100 do
    Comms:Enqueue(Codec.KIND.HELLO, "0.4.0", "GUILD")
end
ok("queue bounded", Comms:QueueLength() <= Comms.MAX_QUEUE, Comms:QueueLength())
ok("overflow dropped, not grown", Comms.dropped > 0, Comms.dropped)

Comms.tokens, Comms.lastRefill = Comms.MAX_TOKENS, nil
local sentBefore = #addonSent
local burst = 0
for _ = 1, 20 do
    if Comms:Drain(2000) then burst = burst + 1 end
end
is("the burst is the bucket", burst, Comms.MAX_TOKENS)
is("then it stops", Comms:Drain(2000), false)
is("half a second buys nothing", Comms:Drain(2000.5), false)
is("a second buys one", Comms:Drain(2001), true)
is("and only one", Comms:Drain(2001), false)
is("sent exactly what we counted", #addonSent - sentBefore, Comms.MAX_TOKENS + 1)
-- A long wait refills to the cap and no further.
Comms:Drain(999999)
ok("refill is capped", Comms.tokens <= Comms.MAX_TOKENS, Comms.tokens)

print("== a lockdown result shuts the channel rather than retrying ==")
nextSendResult = 11                  -- SendAddonMessageResult.AddOnMessageLockdown
Comms.queue, Comms.queueHead = {}, 1
Comms.tokens, Comms.lastRefill = Comms.MAX_TOKENS, nil
Comms.lockedOut, Comms.addonChannelOpen = false, true
Comms:Enqueue(Codec.KIND.HELLO, "0.4.0", "GUILD")
Comms:Drain(3000)
is("locked out", Comms.lockedOut, true)
is("channel marked closed", Comms.addonChannelOpen, false)
is("queue emptied", Comms:QueueLength(), 0)
is("and refuses new work", Comms:Enqueue(Codec.KIND.HELLO, "x", "GUILD"), false)
nextSendResult = 0
Comms.lockedOut, Comms.addonChannelOpen = false, true

print("== inbound rate limiting ==")
Comms.inbound, Comms.inboundCount = {}, 0
local allowed = 0
for i = 1, 40 do
    if Comms:AllowInbound("Flooder", 500) then allowed = allowed + 1 end
end
is("capped per window", allowed, Comms.INBOUND_MAX)
ok("and recovers later", Comms:AllowInbound("Flooder", 500 + Comms.INBOUND_WINDOW + 1))
Comms.inbound, Comms.inboundCount = {}, 0
for i = 1, 500 do Comms:AllowInbound("Who" .. i, 600) end
ok("tracking table bounded", Comms.inboundCount <= Comms.MAX_TRACKED_SENDERS, Comms.inboundCount)

print("== hostile traffic never breaks the receiver ==")
local nasty = {
    "", "?", "=", "=:", "?:", ":", "::", "x", "=:1", "=:1:", "=:garbage",
    "=:1:2026-12-18:steps=1/2", "=:" .. string.rep("9", 400),
    "?:" .. string.rep("1", 400), "=:1:2026-12-18:|Hitem:6948|h=1/2",
    "=:1:2026-12-18:steps=1/2\n=:1:2026-12-18:steps=9/2",
    "h:" .. string.rep("x", 300), "!:off", "!:" .. string.rep("|", 50),
    "=:1:9999-99-99:steps=1/2", "=:1:2026-12-18:__index=1/2",
    string.rep(":", 300), "\0\0\0", "=:1:2026-12-18:steps=99999999999999/1",
}
for i, text in ipairs(nasty) do
    try("survives payload " .. i, function()
        Comms:OnAddonMessage(Comms.PREFIX, text, "WHISPER", "Attacker" .. i)
    end)
end
try("survives a nil payload", function()
    Comms:OnAddonMessage(Comms.PREFIX, nil, "WHISPER", "Attacker")
end)
try("survives a table payload", function()
    Comms:OnAddonMessage(Comms.PREFIX, {}, "WHISPER", "Attacker")
end)
try("survives a nil sender", function()
    Comms:OnAddonMessage(Comms.PREFIX, "h:1", "WHISPER", nil)
end)
try("ignores another addon's prefix", function()
    Comms:OnAddonMessage("OTHERADDON", "=:1:2026-12-18:steps=1/2", "WHISPER", "Byblock")
end)
is("other prefixes not remembered", Share.peers["someoneelse"], nil)

print("== hostile chat lines never break the filter ==")
for i, text in ipairs({
    "[Hearthbeat] today: |Hitem:6948|h[Hearthstone]|h 1/2",
    "[Hearthbeat] today: Steps 1/2 |cffff0000",
    "[Hearthbeat] today: " .. string.rep("Steps 1/2 \194\183 ", 60),
    "[Hearthbeat] today: Steps " .. string.rep("9", 300) .. "/1",
    "[Hearthbeat] today: Steps 1/2\n[Hearthbeat] today: Steps 9/2",
    string.rep("[Hearthbeat] today: ", 40),
}) do
    try("filter survives line " .. i, function()
        local out = deliverChat("CHAT_MSG_GUILD", text, "Attacker")
        -- A message we left alone may legitimately contain the sender's own
        -- links - that is their chat line, not ours. What matters is that
        -- anything we *rewrote* contains only a link we built ourselves.
        if type(out) == "string" and out ~= text then
            for link in out:gmatch("|H(%a+):") do
                if link ~= "addon" then
                    error("we injected a foreign link type: " .. link)
                end
            end
            if out:find("|T", 1, true) then error("we injected a texture") end
        end
    end)
end

print("== clicking a link that is not in the stash ==")
try("unknown token", function() clickLink("addon:hearthbeat:999999") end)
try("silly token", function() clickLink("addon:hearthbeat:abc") end)
try("no token", function() clickLink("addon:hearthbeat:") end)
try("another addon's addon-link", function() clickLink("addon:someoneelse:1") end)
try("another addon's link", function() clickLink("someother:1") end)
try("an item link", function() clickLink("item:6948") end)
try("a nil link", function() clickLink(nil) end)

print("== the stash cannot grow ==")
local tokens = {}
for i = 1, 300 do
    tokens[i] = Comms:Stash("Spammer" .. i, theirClaim, { verdict = "ok", reasons = {} }, "line")
end
local held = 0
for _ in pairs(Comms.stash) do held = held + 1 end
ok("stash bounded", held <= Comms.MAX_STASH, held)

print("== commands ==")
for _, c in ipairs({
    "share", "share guild", "share party", "share raid", "share say",
    "share Bybsie", "share off", "share on", "share nonsense name",
    "friends", "friends again",
}) do
    try("/hb " .. c, function() _G.SlashCmdList.HEARTHBEAT(c) end)
end
is("switch back on", Share.IsSharingEnabled(), true)

print("== sharing can be turned off ==")
Share:Settings().enabled = false
chat = {}
is("refuses to send", Share:ShareTo("guild"), false)
is("nothing sent", #chat, 0)
-- And a request from a guildmate is declined rather than answered.
-- The throttling test above deliberately overfilled the queue, and it drains
-- one message per tick in order, so clear it first or the decline sits
-- behind thirty leftover hellos.
Comms.queue, Comms.queueHead, Comms.lastSend = {}, 1, nil
roster.guild = { "Bybsie", "Byblock" }
Comms.inbound = {}
local offBefore = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Byblock")
tick(0.3, 6)
local declined = false
for i = offBefore + 1, #addonSent do
    if addonSent[i].text:sub(1, 2) == "!:" then declined = true end
    ok("no profile leaked while off", addonSent[i].text:sub(1, 2) ~= "=:", addonSent[i].text)
end
ok("declined politely", declined, "no decline sent")
Share:Settings().enabled = true

print("== the other pages still work ==")
for _, id in ipairs({ "summary", "steps", "sleep", "food", "share", "settings" }) do
    try("page " .. id, function()
        HB:OpenDashboard(id)
        local p = HB.Dashboard.frame.pages[id]
        if not p then error("page not created") end
        if p.Refresh then p:Refresh() end
    end)
end

print("== your own echo is not a peer (in-game repro, 18 Dec) ==")
-- Reported from a live client: the Friends page showed "Bybsie (you)" and
-- "Bybsie Kox" as two rows, both the same character at 0/3.
--
-- UnitName("player") gives the bare name, the wire gives "Bybsie-Kox", and
-- on Forever every realm getter returns empty - so the two could not be
-- matched up, and since addon messages to GUILD and PARTY echo back to the
-- sender, the client answered its own broadcast and filed the answer as a
-- stranger.
Share.peers, Share.peerCount = {}, 0
Comms.inbound, Comms.inboundCount = {}, 0
Comms.recentSends = {}
Comms.selfKeys, Comms.selfBare = nil, nil
roster.guild = { "Bybsie", "Byblock" }

-- Exact matching is all the message paths ever use, so a namesake is never
-- silenced...
is("bare name is exactly me", Comms:IsMe("Bybsie"), true)
is("suffixed name cannot be proven to be me", Comms:IsMe("Bybsie-Kox"), false)
is("a namesake is certainly not me", Comms:IsMe("Bybsie-Ashvale"), false)
is("nor is someone else", Comms:IsMe("Byblock-Kox"), false)

-- ...while the row-drawing check is conservative, because with no realm of
-- our own there is nothing to tell the two apart.
is("suffixed name is probably me", Comms:IsProbablySelf("Bybsie-Kox"), true)
is("someone else still is not", Comms:IsProbablySelf("Byblock-Kox"), false)

-- The reported symptom: no second row for ourselves.
local selfPayload = Codec.EncodePayload(Share:MyClaim(), dir)
Comms:OnAddonMessage(Comms.PREFIX, "=:" .. selfPayload, "GUILD", "Bybsie-Kox")
is("no self row from an echoed reply", Share.peers["bybsie-kox"], nil)
is("no peers at all", Share.peerCount, 0)
Share:Remember("Bybsie-Kox", theirClaim, { verdict = "ok", reasons = {} }, "addon")
is("Remember refuses it outright", Share.peerCount, 0)

-- And clicking your own echoed chat line does not whisper yourself.
is("no self request", Comms:RequestProfile("Bybsie-Kox", HB:TodayKey()), false)

print("== but a namesake is still heard, just not listed ==")
-- The cost of the conservative rule, stated as a test so it is a decision
-- rather than a surprise: a guildmate sharing our first name is answered
-- normally - nothing is silenced - they simply do not get a row.
Comms.inbound, Comms.inboundCount = {}, 0
roster.guild = { "Bybsie", "Byblock", "Bybsie-Ashvale" }
local heard = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Bybsie-Ashvale")
tick(0.3, 6)
ok("a namesake's request is answered", #addonSent > heard, "silenced, which is wrong")
is("MayAnswer does not call them self", select(2, Comms:MayAnswer("Bybsie-Ashvale")), "guild")

print("== where the realm getters work, matching is exact ==")
-- Other clients and flavours do report a realm, and then there is no
-- compromise to make: the namesake gets their row.
local savedRealm = _G.GetNormalizedRealmName
_G.GetNormalizedRealmName = function() return "Kox" end
Comms.selfKeys, Comms.selfBare = nil, nil
is("built from the getter", Comms:IsMe("Bybsie-Kox"), true)
is("and the namesake is not us", Comms:IsProbablySelf("Bybsie-Ashvale"), false)
Share.peers, Share.peerCount = {}, 0
Share:Remember("Bybsie-Ashvale", theirClaim, { verdict = "ok", reasons = {} }, "addon")
is("so they do get a row", Share.peerCount, 1)
_G.GetNormalizedRealmName = savedRealm
Comms.selfKeys, Comms.selfBare = nil, nil

print("== two friends refreshing at once still reach each other ==")
-- The regression that nearly shipped. A request is generic - just
-- "?:1:<day>" - so when both friends press Refresh within a few seconds each
-- one's request is byte-identical to what the other just sent. An echo guard
-- that matched on content alone discarded the peer's request as its own
-- echo, and comparison broke exactly when two people tried to compare.
-- Generic frames are therefore never recorded as echoes.
Share.peers, Share.peerCount = {}, 0
Comms.recentSends = {}
Comms.inbound, Comms.inboundCount = {}, 0
Comms.queue, Comms.queueHead = {}, 1
Comms.tokens, Comms.lastRefill = Comms.MAX_TOKENS, nil

Share.lastRefresh = 0
Share:Refresh(true)
tick(0.3, 6)
local answered = #addonSent
Comms:OnAddonMessage(Comms.PREFIX, "?:1:" .. HB:TodayKey(), "WHISPER", "Byblock")
tick(0.3, 6)
ok("their request was answered", #addonSent > answered, "dropped as our own echo")

print("== our own reply echo is still dropped ==")
-- A reply carries our own numbers, so its echo really is unmistakably ours,
-- and dropping it costs nothing even if someone replays it at us.
Comms.recentSends = {}
Share.peers, Share.peerCount = {}, 0
local ownReply = Codec.Frame(Codec.KIND.REPLY, selfPayload)
Comms:NoteSend(ownReply)
is("recognised", Comms:IsOwnEcho(ownReply), true)
Comms:OnAddonMessage(Comms.PREFIX, ownReply, "GUILD", "Someone-Else")
is("and made no row", Share.peerCount, 0)
-- A chat line is public and copyable, so it is never recorded as an echo.
chat = {}
Share:ShareTo("guild")
is("chat lines are not echo-tracked", Comms:IsOwnEcho(chat[1].text), false)
Comms.recentSends = {}
roster.guild = {}

print("== if the realm forbids addon messages, the chat line still works ==")
-- This is the one thing the client source could not settle: outgoing addon
-- messages are controlled realm by realm. If they are off, the comparison
-- view is dead but the readable line - the half that reaches players without
-- the add-on at all - must carry on working.
addonChannelRestricted = true
Comms.started = false
Comms.lockedOut = false
is("channel reads as closed", Comms:CheckChannel(), false)
is("no profile requests are queued", Comms:RequestProfile("Byblock", HB:TodayKey()), false)
chat = {}
local quietAddon = #addonSent
is("but sharing still sends", Share:ShareTo("guild"), true)
is("as a plain chat line", #chat, 1)
ok("tagged as ours", chat[1] and chat[1].text:find(Codec.TAG, 1, true) ~= nil)
is("and nothing went over the addon channel", #addonSent, quietAddon)
-- And a line received from someone else still becomes a clickable card,
-- because that path never needed the addon channel either.
local stillWorks = deliverChat("CHAT_MSG_GUILD", chat[1].text, "Byblock")
ok("still decorated", stillWorks ~= chat[1].text, stillWorks)
addonChannelRestricted = false
Comms:CheckChannel()
is("channel reopens", Comms.addonChannelOpen, true)

print("== a name's second part is a surname here, not a realm ==")
-- Camelot builds display names with a surname separator where retail uses a
-- realm separator, so splitting on the dash would file two different
-- characters as one player. This is the regression test for that.
local n1 = Comms.NormaliseName("Bybsie-Thornwood")
local n2 = Comms.NormaliseName("Bybsie-Ashvale")
local n3 = Comms.NormaliseName("Bybsie")
ok("surnames are kept", n1 == "bybsie-thornwood", n1)
ok("two surnames are two people", n1 ~= n2, n1 .. " vs " .. n2)
ok("and neither is the bare name", n1 ~= n3 and n2 ~= n3, n3)
is("case folded", Comms.NormaliseName("BYBSIE"), "bybsie")
is("pipes stripped", Comms.NormaliseName("Byb|cffsie"), "bybcffsie")
is("empty refused", Comms.NormaliseName(""), nil)
is("overlong refused", Comms.NormaliseName(string.rep("a", 60)), nil)
is("non-string refused", Comms.NormaliseName(42), nil)
-- And two characters sharing a first name stay two rows in the comparison
-- view. Deliberately not *our* first name: see the self-duplicate block
-- above, where anyone sharing our own first name is folded into our "(you)"
-- row because this client gives us no suffix to tell them apart by.
Share.peers, Share.peerCount = {}, 0
Share:Remember("Kaelen-Thornwood", theirClaim, { verdict = "ok", reasons = {} }, "addon")
Share:Remember("Kaelen-Ashvale", theirClaim, { verdict = "ok", reasons = {} }, "addon")
is("both remembered", Share.peerCount, 2)
is("and they are separate rows",
    Share.peers["kaelen-thornwood"] ~= nil and Share.peers["kaelen-ashvale"] ~= nil, true)

print("== nothing leaked into _G ==")
local allowed2 = {
    Hearthbeat = true, HearthbeatDB = true, HearthbeatBadge = true,
    HearthbeatDashboard = true, HearthbeatToast = true,
    HearthbeatProfileCard = true,
    SLASH_HEARTHBEAT1 = true, SLASH_HEARTHBEAT2 = true,
    Hearthbeat_OnCompartmentClick = true,
}
local leaked = {}
for _, key in ipairs({ "Share", "Codec", "Plausible", "Comms", "UI", "HB", "T", "W", "C" }) do
    if _G[key] ~= nil and not allowed2[key] then table.insert(leaked, key) end
end
is("no stray globals", table.concat(leaked, ","), "")

print()
print(string.format("%d passed, %d failed", pass, fail))
if fail > 0 then
    print()
    print("last chat lines:")
    for i = math.max(1, #mock.chat - 10), #mock.chat do
        print("  " .. tostring(mock.chat[i]))
    end
end
os.exit(fail == 0 and 0 or 1)
