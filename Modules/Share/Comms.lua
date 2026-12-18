-- Hearthbeat share transport: getting a claim from one client to another
-- without trusting it, spamming the server, or letting a stranger make this
-- client do work.
--
-- Three jobs:
--
--   1. The chat line. Sent as plain text, so a player without the add-on
--      reads something sensible. Received through a chat message filter,
--      which recognises our own line and swaps in a clickable link.
--   2. The addon channel, for the detail a chat line should not carry.
--      Outbound goes through a token bucket; inbound is rate limited per
--      sender.
--   3. Deciding who is allowed to ask us anything at all.
--
-- Every call into the client is feature-detected and guarded, the way
-- HB:RegisterEvent already is: this add-on is released publicly and a
-- missing API should cost the share feature, not the whole add-on. The API
-- choices below were checked against this client's own source (wow-ui-source
-- branch `forever`, build 1.60.1) rather than assumed from retail habit, and
-- the ones that differ are commented where they bite.

local _, HB = ...

local Share = HB.Share or {}
HB.Share = Share

local Codec = Share.Codec

local Comms = {}
Share.Comms = Comms

---------------------------------------------------------------------------
-- Tuning
---------------------------------------------------------------------------
Comms.PREFIX = "HBEAT"

-- A token bucket, with the same numbers the client's own message queue uses
-- (Blizzard_CooldownBroadcaster/MessageQueue.lua: MAX_TOKENS 10, REFILL_RATE
-- 1). So: a burst of ten, then one message a second sustained. Worth copying
-- rather than guessing - an earlier draft of this allowed four a second,
-- which is four times the rate the client's own code treats as sustainable,
-- and every other add-on is spending from the same budget.
Comms.MAX_TOKENS = 10
Comms.REFILL_RATE = 1
Comms.TICK = 0.1               -- how often the queue is looked at
Comms.MAX_PER_TICK = 4         -- never spend the whole burst in one frame
Comms.MAX_QUEUE = 32

-- Inbound limits. A sender who exceeds these is ignored until the window
-- rolls: the cost of a flood should fall on them, not on us.
Comms.INBOUND_WINDOW = 10      -- seconds
Comms.INBOUND_MAX = 8          -- messages per sender per window
Comms.MAX_TRACKED_SENDERS = 64

-- Someone we shared with may ask us for the detail for this long afterwards,
-- even if they are not a friend or guildmate.
Comms.SHARE_GRACE = 600

-- How many received claims are kept for the link stash. Bounded, in memory,
-- never saved.
Comms.MAX_STASH = 50

---------------------------------------------------------------------------
-- Guarded client calls
---------------------------------------------------------------------------
local S = HB.SafeCall

local function now()
    local t = S(GetTime)
    if type(t) == "number" then return t end
    local t2 = S(time)
    return type(t2) == "number" and t2 or 0
end

-- A character's name, cleaned and lower-cased, used as the identity key.
--
-- Deliberately NOT split on the dash. On retail a name arrives as
-- "Name-Realm" and the realm half is noise, but this client is Camelot,
-- where the second component is a **surname**: NameUtil.lua builds display
-- names with CHARACTERNAME_SURNAME_SEPARATOR where Mainline uses
-- CHARACTERNAME_REALMNAME_SEPARATOR. Stripping at the dash here would file
-- "Bybsie Thornwood" and "Bybsie Ashvale" as the same player. Keeping the
-- whole string is also the safer direction to be wrong in: at worst one
-- player shows up twice, rather than two players being merged into one.
function Comms.NormaliseName(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("|", ""):gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #name == 0 or #name > 48 then return nil end
    return name:lower()
end

function Comms:MyName()
    return Comms.NormaliseName(S(UnitName, "player") or "")
end

-- Every spelling of our own character, as a set.
--
-- This exists because of a live bug: the Friends page showed "Bybsie (you)"
-- and "Bybsie Kox" as two rows, both the same character. UnitName("player")
-- returns the bare name, but chat and addon events hand back the name with a
-- suffix, so comparing one against the other missed every time - and because
-- addon messages to GUILD and PARTY are echoed to the sender, the client was
-- answering its own broadcast and filing the answer as a stranger.
--
-- The fix widens what counts as "me" instead of stripping the suffix off
-- everyone. Stripping would have been shorter and wrong: two characters here
-- really can share a first name, so treating any "Bybsie-*" as self would
-- silently drop a namesake guildmate's profile and we would never know.
--
-- Which suffix the client actually uses could not be settled from its source
-- (and the realm reads as empty through some getters but arrives as "Kox" on
-- the wire), so every form the client offers is included rather than guessed
-- between.
function Comms:SelfKeys()
    local bare = self:MyName()
    if not bare then return {} end
    -- Rebuild if the character changed; cheap, and avoids a stale cache
    -- surviving into a session it does not describe.
    if self.selfKeys and self.selfBare == bare then return self.selfKeys end

    local keys = { [bare] = true }
    local function add(suffix)
        if type(suffix) ~= "string" then return end
        suffix = suffix:gsub("%s+", "")
        if suffix == "" then return end
        local key = Comms.NormaliseName(bare .. "-" .. suffix)
        if key then keys[key] = true end
    end

    add(S(GetNormalizedRealmName))
    add(S(GetRealmName))
    -- UnitFullName returns name, realm - the realm half is what we want, and
    -- it is empty rather than nil for the player's own realm on some builds.
    local _, realm = S(UnitFullName, "player")
    add(realm)

    self.selfKeys, self.selfBare = keys, bare
    return keys
end

-- Is this name us? Exact match against every form the client gave us above.
-- Used for message handling - answering, dropping echoes - where being wrong
-- means silencing a real player, so it is never approximate.
function Comms:IsMe(name)
    local key = Comms.NormaliseName(name)
    if not key then return false end
    return self:SelfKeys()[key] == true
end

-- "Is this us, as far as we can tell?" - the conservative form, used only
-- where the answer decides whether to *draw a row*, never whether to process
-- a message.
--
-- On Forever the realm reads as empty through every getter, so SelfKeys
-- holds nothing but the bare name while the wire says "Bybsie-Kox". There is
-- then no way to tell our own suffixed name from a namesake's, and something
-- has to give. This gives up the rarer thing: if we have no suffix of our
-- own to compare, anyone sharing our first name is treated as us for display
-- purposes and simply does not appear on the Friends page. Their messages
-- are still received and still answered - nothing is silenced - and a client
-- that does report a realm gets exact matching instead and no such
-- compromise.
--
-- The alternative was to learn our own full name by recognising the echo of
-- something we sent. That was written, and then deleted: a chat line is
-- public, so anyone could paste ours back and have our client file *them* as
-- us, which is a far worse failure than a missing row - it would make an
-- attacker invisible rather than merely a namesake.
function Comms:IsProbablySelf(name)
    if self:IsMe(name) then return true end

    local key = Comms.NormaliseName(name)
    local bare = self:MyName()
    if not key or not bare then return false end

    -- Only when we have nothing but the bare name to go on.
    local known = 0
    for _ in pairs(self:SelfKeys()) do known = known + 1 end
    if known > 1 then return false end

    local first = key:match("^([^-]+)")
    return first == bare
end

---------------------------------------------------------------------------
-- Is the addon channel even open?
--
-- The client exposes AreOutgoingAddonChatMessagesRestricted, documented as
-- realm-by-realm, and SendAddonMessageResult has an AddOnMessageLockdown
-- value. Whether ordinary addon comms are enabled on this realm cannot be
-- settled from the source, so it is checked at runtime and the feature
-- degrades to "the chat line still works" rather than failing silently.
---------------------------------------------------------------------------
Comms.addonChannelOpen = true
Comms.lockedOut = false

function Comms:CheckChannel()
    local api = rawget(_G, "C_ChatInfo")
    if type(api) ~= "table" then
        self.addonChannelOpen = false
        return false
    end
    if type(api.AreOutgoingAddonChatMessagesRestricted) == "function" then
        local restricted = S(api.AreOutgoingAddonChatMessagesRestricted)
        if restricted == true then
            self.addonChannelOpen = false
            HB:Debug("share: this realm does not allow outgoing addon messages")
            return false
        end
    end
    self.addonChannelOpen = type(api.SendAddonMessage) == "function"
    return self.addonChannelOpen
end

---------------------------------------------------------------------------
-- Outbound queue
--
-- Kept as a plain list with a head index rather than table.remove(1), so a
-- long queue does not turn into quadratic work.
---------------------------------------------------------------------------
Comms.queue = {}
Comms.queueHead = 1
Comms.tokens = Comms.MAX_TOKENS
Comms.lastRefill = nil
Comms.dropped = 0

function Comms:QueueLength()
    return #self.queue - self.queueHead + 1
end

function Comms:Enqueue(kind, body, chatType, target)
    local framed = Codec.Frame(kind, body)
    if not framed then
        HB:Debug("share: refusing to send a malformed frame")
        return false
    end
    if type(chatType) ~= "string" then return false end
    if self.lockedOut then return false end

    if self:QueueLength() >= Comms.MAX_QUEUE then
        -- Drop the oldest rather than growing without bound. A queue this
        -- long means something is wrong, and the newest request is the one
        -- the player is actually waiting on.
        self.queue[self.queueHead] = nil
        self.queueHead = self.queueHead + 1
        self.dropped = self.dropped + 1
    end

    table.insert(self.queue, { text = framed, chatType = chatType, target = target })
    return true
end

function Comms:Refill(at)
    if not self.lastRefill then
        self.lastRefill = at
        return
    end
    local elapsed = at - self.lastRefill
    if elapsed > 0 then
        self.tokens = math.min(Comms.MAX_TOKENS, self.tokens + elapsed * Comms.REFILL_RATE)
        self.lastRefill = at
    end
end

-- Send at most one message, if a token is free. Returns true if one went
-- out. `at` is injectable for tests.
function Comms:Drain(at)
    at = at or now()
    self:Refill(at)
    if self:QueueLength() <= 0 then return false end
    if self.tokens < 1 then return false end

    local item = self.queue[self.queueHead]
    self.queue[self.queueHead] = nil
    self.queueHead = self.queueHead + 1
    if self.queueHead > #self.queue then
        self.queue, self.queueHead = {}, 1
    end
    if not item then return false end

    self.tokens = self.tokens - 1
    -- Only a reply carries our own day's numbers, so only a reply's echo is
    -- unmistakably ours. Requests and hellos are generic; see NoteSend.
    if item.text:sub(1, 1) == Codec.KIND.REPLY then
        self:NoteSend(item.text, at)
    end
    self:RawSend(item.text, item.chatType, item.target)
    return true
end

---------------------------------------------------------------------------
-- The echo guard
--
-- Addon messages sent to GUILD, PARTY and RAID come back to the sender. The
-- name checks above should catch that, but which form of our name arrives is
-- the one thing about this protocol that could not be established from the
-- client's source, and it has already surprised us once. So this is a second
-- guard that does not depend on spelling at all: the exact bytes we just put
-- on the wire, coming straight back, are our own echo whoever they claim to
-- be from.
--
-- Bounded to a handful of recent sends, so it cannot grow and cannot
-- mistake a genuinely identical message sent minutes later for an echo.
---------------------------------------------------------------------------
Comms.recentSends = {}
Comms.ECHO_WINDOW = 10         -- seconds
Comms.MAX_RECENT_SENDS = 16

-- Only **distinctive** messages are recorded: ones carrying our own day's
-- numbers, which nobody else could plausibly have sent byte for byte. That
-- restriction is not fussiness, it is a bug this caught in testing.
--
-- Recording generic frames too looked harmless and was not: a request is
-- just "?:1:2026-12-18", so when two friends both press Refresh within a few
-- seconds, each one's request matches the bytes the other just sent and both
-- clients discard the other's request as their own echo. Comparison then
-- fails precisely when two people try to compare. Generic frames are left to
-- the name checks, which is what they are for.
function Comms:NoteSend(text, at)
    if type(text) ~= "string" then return end
    at = at or now()
    if #self.recentSends >= Comms.MAX_RECENT_SENDS then
        table.remove(self.recentSends, 1)
    end
    table.insert(self.recentSends, { text = text, at = at })
end

function Comms:IsOwnEcho(text, at)
    if type(text) ~= "string" then return false end
    at = at or now()
    for i = #self.recentSends, 1, -1 do
        local rec = self.recentSends[i]
        if at - rec.at > Comms.ECHO_WINDOW then
            -- Anything before this one is older still.
            for j = i, 1, -1 do table.remove(self.recentSends, j) end
            return false
        end
        if rec.text == text then return true end
    end
    return false
end

-- Result values worth acting on, from Enum.SendAddonMessageResult.
local SEND_RESULT = {
    [0] = "Success", [1] = "InvalidPrefix", [2] = "InvalidMessage",
    [3] = "AddonMessageThrottle", [4] = "InvalidChatType", [5] = "NotInGroup",
    [6] = "TargetRequired", [7] = "InvalidChannel", [8] = "ChannelThrottle",
    [9] = "GeneralError", [10] = "NotInGuild", [11] = "AddOnMessageLockdown",
    [12] = "TargetOffline",
}

-- The one place that actually talks to the client.
function Comms:RawSend(text, chatType, target)
    local api = rawget(_G, "C_ChatInfo")
    if type(api) ~= "table" or type(api.SendAddonMessage) ~= "function" then
        HB:Debug("share: C_ChatInfo.SendAddonMessage is missing")
        return false
    end
    local ok, result = pcall(api.SendAddonMessage, Comms.PREFIX, text, chatType, target)
    if not ok then
        HB:Debug("share: send failed: " .. tostring(result))
        return false
    end

    -- This client returns a SendAddonMessageResult enum (non-nilable).
    if type(result) == "number" and result ~= 0 then
        local name = SEND_RESULT[result] or tostring(result)
        HB:Debug("share: send returned " .. name)
        if result == 11 then
            -- AddOnMessageLockdown: the channel is shut. Stop queueing
            -- rather than burning tokens on messages that cannot leave.
            self.lockedOut = true
            self.addonChannelOpen = false
            self.queue, self.queueHead = {}, 1
            HB:Debug("share: addon messages are locked down; comparison is off")
        elseif result == 3 or result == 8 then
            -- Throttled: give the bucket back a token's worth of patience.
            self.tokens = 0
        end
        return false
    end
    return true
end

---------------------------------------------------------------------------
-- Inbound rate limiting
---------------------------------------------------------------------------
Comms.inbound = {}
Comms.inboundCount = 0

function Comms:AllowInbound(sender, at)
    sender = Comms.NormaliseName(sender)
    if not sender then return false end
    at = at or now()

    local rec = self.inbound[sender]
    if not rec then
        -- Don't let the tracking table itself become the leak. Past the cap,
        -- drop the whole thing and start again: the limiter is a speed bump,
        -- and forgetting everyone occasionally is cheaper than a table that
        -- grows for as long as the player stays logged in.
        if self.inboundCount >= Comms.MAX_TRACKED_SENDERS then
            self.inbound, self.inboundCount = {}, 0
        end
        rec = { start = at, count = 0 }
        self.inbound[sender] = rec
        self.inboundCount = self.inboundCount + 1
    end

    if at - rec.start > Comms.INBOUND_WINDOW then
        rec.start, rec.count = at, 0
    end
    rec.count = rec.count + 1
    if rec.count > Comms.INBOUND_MAX then
        return false
    end
    return true
end

---------------------------------------------------------------------------
-- Who may ask us for a profile
--
-- This is a privacy rule first: your rings go to people you actually play
-- with, not to anyone who can whisper your character. It also stops the
-- add-on being used as a reflector, since a stranger's request is dropped
-- before it costs a reply.
--
-- Every lookup here can legitimately answer "I don't know" - guild and
-- friend data go secret inside dungeons and raids on this client
-- (SecretInChatMessagingLockdown), and a secret value reads as nil through
-- HB.SafeCall. Not knowing means not answering, which is the safe direction.
---------------------------------------------------------------------------
Comms.sharedWith = {}

function Comms:RememberShare(target, at)
    local name = Comms.NormaliseName(target)
    if not name then return end
    -- Bounded: this is keyed by whoever the player chose to share with, but
    -- a scripted /hb share loop should still not grow it forever.
    local count = 0
    for _ in pairs(self.sharedWith) do count = count + 1 end
    if count > 64 then self.sharedWith = {} end
    self.sharedWith[name] = at or now()
end

-- The guild roster.
--
-- GetGuildRosterInfo does not exist on this client - it is absent from the
-- documentation, from the deprecation shims and from every call site. The
-- live path is the Communities one: C_Club.GetGuildClubId, then
-- GetClubMembers, then GetMemberInfo.
local function inGuild(name)
    if not S(IsInGuild) then return false end

    local club = rawget(_G, "C_Club")
    if type(club) ~= "table" then return false end
    local clubId = S(club.GetGuildClubId)
    if not clubId then return false end

    local members = S(club.GetClubMembers, clubId)
    if type(members) ~= "table" then return false end
    for i = 1, math.min(#members, 1000) do
        local info = S(club.GetMemberInfo, clubId, members[i])
        if type(info) == "table" and Comms.NormaliseName(info.name) == name then
            return true
        end
    end
    return false
end

local function inGroup(name)
    local function scan(prefix, count)
        for i = 1, count do
            local who = S(UnitName, prefix .. i)
            if Comms.NormaliseName(who) == name then return true end
        end
        return false
    end
    if S(IsInRaid) then return scan("raid", 40) end
    if S(IsInGroup) then return scan("party", 4) end
    return false
end

-- Friends. The C_FriendList gates fail by returning nothing rather than
-- erroring, so no pcall is needed beyond HB.SafeCall; this client's own
-- Camelot code checks IsLegacyFriendSystemEnabled first, so this does too.
local function isFriend(name)
    local api = rawget(_G, "C_FriendList")
    if type(api) ~= "table" then return false end
    if type(api.IsLegacyFriendSystemEnabled) == "function"
        and S(api.IsLegacyFriendSystemEnabled) == false then
        return false
    end
    local total = S(api.GetNumFriends)
    if type(total) ~= "number" then return false end
    for i = 1, math.min(total, 200) do
        local info = S(api.GetFriendInfoByIndex, i)
        if type(info) == "table" and Comms.NormaliseName(info.name) == name then
            return true
        end
    end
    return false
end

-- Returns true, or false and a short reason.
function Comms:MayAnswer(sender, at)
    local name = Comms.NormaliseName(sender)
    if not name then return false, "unreadable" end
    if self:IsMe(sender) then return false, "self" end

    -- The off switch is honoured on the sending side, where it is the only
    -- place it can actually mean anything.
    if Share.IsSharingEnabled and not Share.IsSharingEnabled() then
        return false, "off"
    end

    local when = self.sharedWith[name]
    if when and (at or now()) - when <= Comms.SHARE_GRACE then
        return true, "shared"
    end
    if inGroup(name) then return true, "group" end
    if inGuild(name) then return true, "guild" end
    if isFriend(name) then return true, "friend" end
    return false, "stranger"
end

---------------------------------------------------------------------------
-- The link stash
--
-- A received claim is held here and the chat link carries only an integer
-- token. Nothing from the wire ever goes into the link text itself, so a
-- hostile claim cannot smuggle anything into a hyperlink we build. The stash
-- is a fixed-size ring: in memory, never saved, and it cannot grow.
---------------------------------------------------------------------------
Comms.stash = {}
Comms.stashNext = 1

function Comms:Stash(sender, claim, verdict, source)
    local token = self.stashNext
    self.stashNext = self.stashNext + 1
    if self.stashNext > Comms.MAX_STASH then self.stashNext = 1 end
    self.stash[token] = {
        -- The name comes from the chat envelope, not the payload: there is
        -- no name field on the wire precisely so there is nothing to spoof.
        sender = Codec.Clean(sender) or "?",
        claim = claim,
        verdict = verdict,
        source = source,
        at = now(),
    }
    return token
end

function Comms:Fetch(token)
    token = tonumber(token)
    if not token then return nil end
    return self.stash[token]
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

-- The readable chat line. Not an addon message: this is ordinary chat, so a
-- player without Hearthbeat sees the numbers rather than nothing.
--
-- The global SendChatMessage is a deprecation shim on this client and the
-- shims are off, so C_ChatInfo.SendChatMessage is the real function. It
-- returns nothing at all, unlike SendAddonMessage, so there is no result to
-- check - only whether the call itself threw.
function Comms:SendLine(text, chatType, target)
    if type(text) ~= "string" or #text == 0 then return false end
    if #text > Codec.MAX_LINE then return false end

    local api = rawget(_G, "C_ChatInfo")
    local fn = (type(api) == "table") and api.SendChatMessage or nil
    if type(fn) ~= "function" then
        -- Older or non-Forever clients still have the global.
        fn = rawget(_G, "SendChatMessage")
    end
    if type(fn) ~= "function" then
        HB:Debug("share: no way to send a chat message on this client")
        return false
    end

    if target then self:RememberShare(target) end
    local ok, err = pcall(fn, text, chatType, nil, target)
    if not ok then
        HB:Debug("share: chat send failed: " .. tostring(err))
        return false
    end
    return true
end

function Comms:RequestProfile(sender, day)
    local name = Comms.NormaliseName(sender)
    if not name then return false end
    -- Clicking the decorated echo of your own chat line must not whisper
    -- yourself: the filter decorates our own guild and whisper echoes too,
    -- which is wanted (you can click your own link to see the card) but has
    -- to stop short of a round trip to ourselves.
    if self:IsProbablySelf(sender) then return false end
    if not self.addonChannelOpen then return false end
    local body = tostring(Codec.VERSION) .. ":" .. (day or "")
    return self:Enqueue(Codec.KIND.REQUEST, body, "WHISPER", sender)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

-- Handlers are registered by Share.lua, so this file stays about transport.
Comms.handlers = {}

function Comms:SetHandler(kind, fn)
    self.handlers[kind] = fn
end

-- CHAT_MSG_ADDON. Everything here is attacker-controlled except `sender`.
function Comms:OnAddonMessage(prefix, text, channel, sender)
    if prefix ~= Comms.PREFIX then return end
    if type(text) ~= "string" then return end
    -- Our own echo, by name or by content. Checked before the rate limiter,
    -- so our own broadcasts do not spend our neighbours' allowance.
    if self:IsMe(sender) then return end
    if self:IsOwnEcho(text) then
        HB:Debug("share: ignored our own echo")
        return
    end
    if not self:AllowInbound(sender) then
        HB:Debug("share: rate limited " .. tostring(sender))
        return
    end

    local kind, body = Codec.Unframe(text)
    if not kind then return end
    local handler = self.handlers[kind]
    if not handler then return end
    -- A handler must never be able to break the event dispatch, however bad
    -- the payload is.
    local ok, err = pcall(handler, sender, body, channel)
    if not ok then HB:Debug("share: handler " .. kind .. ": " .. tostring(err)) end
end

---------------------------------------------------------------------------
-- The chat filter: our own line becomes a link
--
-- The link type is `addon`, not a private one. That is a deliberate choice:
-- `addon` is pre-registered by the client (LinkTypes.AddOn) and therefore
-- guaranteed to be accepted by the renderer, whereas whether an invented
-- prefix renders at all is decided C-side and cannot be established from the
-- Lua source. Its handler fans out through EventRegistry, so several
-- add-ons can use it at once - we simply check for our own name after it.
---------------------------------------------------------------------------
Comms.LINK_TYPE = "addon"
Comms.LINK_TAG = "hearthbeat"

Comms.FILTER_EVENTS = {
    "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER",
    "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM",
    "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_CHANNEL",
}

-- Build the replacement text for one of our lines. Returns nil to leave the
-- message alone.
function Comms:Decorate(message, sender)
    if type(message) ~= "string" then return nil end
    -- Cheap reject first: this runs on every chat message the player sees.
    if not message:find(Codec.TAG, 1, true) then return nil end

    local dir = Share.BuildDirectory and Share.BuildDirectory() or nil
    if not dir then return nil end

    local claim = Codec.DecodeLine(message, dir)
    if not claim then return nil end

    local verdict = Share.Plausible.Check(claim, dir)
    if verdict.verdict == "malformed" then return nil end

    local token = self:Stash(sender, claim, verdict, "line")

    -- The visible text is built from our own formatting of numbers we
    -- parsed, never from the sender's string, so there is nothing of theirs
    -- inside the link.
    local label = Share.LinkLabel and Share.LinkLabel(claim, verdict) or "Hearthbeat profile"
    local colour = (verdict.verdict == "ok") and "ff6b3d" or "ffb347"
    return string.format("|cff%s|H%s:%s:%d|h[%s]|h|r",
        colour, Comms.LINK_TYPE, Comms.LINK_TAG, token, label)
end

function Comms:InstallChatFilter()
    local util = rawget(_G, "ChatFrameUtil")
    local add = (type(util) == "table") and util.AddMessageEventFilter or nil
    if type(add) ~= "function" then
        -- The pre-12.x global is a deprecation shim and the shims are off on
        -- this client, so if ChatFrameUtil is missing there is nothing to
        -- fall back to. The plain line still arrives; it just is not
        -- clickable, which is a degraded feature rather than a broken one.
        HB:Debug("share: no chat message filter API; lines stay plain text")
        return false
    end

    -- Contract (ChatFrameFilters.lua): the first return says whether to
    -- discard the message; from the second onwards the values replace the
    -- event's arguments, and a nil or false second return means "skip this
    -- filter and carry on". So returning a bare false leaves the message
    -- untouched, and `false, newText, ...` rewrites it.
    local function filter(_, event, message, sender, ...)
        local ok, replacement = pcall(function()
            return Comms:Decorate(message, sender)
        end)
        if ok and replacement then
            return false, replacement, sender, ...
        end
        return false
    end

    local installed = 0
    for _, event in ipairs(Comms.FILTER_EVENTS) do
        if pcall(add, event, filter) then installed = installed + 1 end
    end
    HB:Debug("share: chat filter on " .. installed .. " events")
    return installed > 0
end

---------------------------------------------------------------------------
-- The link click
---------------------------------------------------------------------------

function Comms:HandleLink(link)
    if type(link) ~= "string" then return false end
    local token = link:match("^" .. Comms.LINK_TYPE .. ":" .. Comms.LINK_TAG .. ":(%d+)")
    if not token then return false end
    local entry = Comms:Fetch(token)
    if not entry then return true end
    if Share.ShowCard then
        local good, err = pcall(Share.ShowCard, Share, entry)
        if not good then HB:Debug("share: card: " .. tostring(err)) end
    end
    return true
end

function Comms:InstallLinkHandler()
    -- The `addon` link type's own handler triggers this EventRegistry event,
    -- so this is the first-party route and several add-ons can listen at
    -- once. It also runs instead of the default tooltip path rather than
    -- after it, which a hooksecurefunc post-hook cannot do: an unhandled
    -- link shows an empty ItemRefTooltip, and a post-hook runs too late to
    -- stop it.
    local registry = rawget(_G, "EventRegistry")
    if type(registry) == "table" and type(registry.RegisterCallback) == "function" then
        local ok = pcall(registry.RegisterCallback, registry, "SetItemRef",
            function(_, link) Comms:HandleLink(link) end, Comms)
        if ok then
            HB:Debug("share: link handler on EventRegistry")
            return true
        end
    end

    -- Fallback for a client without EventRegistry. The link text is the
    -- same either way, so only the dispatch differs.
    local hook = rawget(_G, "hooksecurefunc")
    if type(hook) == "function" and type(rawget(_G, "SetItemRef")) == "function" then
        local ok = pcall(hook, "SetItemRef", function(link) Comms:HandleLink(link) end)
        if ok then
            HB:Debug("share: link handler on SetItemRef")
            return true
        end
    end

    HB:Debug("share: no way to handle a link click")
    return false
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
Comms.started = false

function Comms:Init()
    -- Registering twice would double every handler, and the client's own
    -- link registration refuses duplicates outright.
    if self.started then return end
    self.started = true

    local api = rawget(_G, "C_ChatInfo")
    if type(api) == "table" and type(api.RegisterAddonMessagePrefix) == "function" then
        -- Returns a RegisterAddonMessagePrefixResult enum on this client,
        -- not a boolean, so a non-zero result is a refusal.
        local ok, result = pcall(api.RegisterAddonMessagePrefix, Comms.PREFIX)
        if not ok then
            HB:Debug("share: prefix registration failed: " .. tostring(result))
        elseif type(result) == "number" and result ~= 0 then
            HB:Debug("share: prefix refused, result " .. tostring(result))
        end
    else
        HB:Debug("share: C_ChatInfo.RegisterAddonMessagePrefix is missing")
    end

    self:CheckChannel()

    HB:RegisterEvent("CHAT_MSG_ADDON", function(_, prefix, text, channel, sender)
        Comms:OnAddonMessage(prefix, text, channel, sender)
    end)

    self:InstallChatFilter()
    self:InstallLinkHandler()

    -- Drain the queue on a timer rather than on send, so a burst spreads out
    -- instead of being dropped.
    local frame = CreateFrame("Frame")
    local acc = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        if acc < Comms.TICK then return end
        acc = 0
        for _ = 1, Comms.MAX_PER_TICK do
            if not Comms:Drain() then break end
        end
    end)
    self.frame = frame
end

return Comms
