-- Hearthbeat sharing: linking your rings in chat, the way you link a
-- profession.
--
-- The honest framing is the feature, not a disclaimer bolted onto it. This
-- add-on runs on the player's own machine, so a shared profile is a *claim*
-- and the UI says so everywhere it appears. What is worth building on top of
-- that is the thing Apple Watch actually gets right: a friend closing their
-- rings is encouraging whether or not it is audited.
--
-- Registered as a module with no `metric` of its own - like Summary, it
-- consumes HB:Metrics() rather than adding to it, so a metric added later is
-- shareable and comparable with no change here.

local _, HB = ...
local T = HB.Theme

local Share = HB.Share or {}
HB.Share = Share

local Codec = Share.Codec
local Plausible = Share.Plausible
local Comms = Share.Comms

local def = HB:RegisterModule("share", {
    title = "Friends",
    icon = "Interface\\Icons\\INV_Misc_GroupLooking",
    order = 50,
})
def.color = { 0.45, 0.78, 0.92, 1 }
Share.def = def

---------------------------------------------------------------------------
-- Settings
--
-- Kept under the add-on's own settings table and defaulted lazily, so this
-- module needs no change to Core/Data.lua.
---------------------------------------------------------------------------
function Share:Settings()
    local s = HB.db and HB.db.settings
    if not s then return { enabled = true } end
    s.share = s.share or {}
    if s.share.enabled == nil then s.share.enabled = true end
    return s.share
end

function Share.IsSharingEnabled()
    return Share:Settings().enabled ~= false
end

---------------------------------------------------------------------------
-- The metric directory
--
-- Built from the live module list, so sharing follows the metric contract.
-- The one extra field sharing needs is the shape of the number on the wire:
-- a module may declare `wireKind = "seconds"`, and the durations this
-- add-on already tracks are named here until they do.
---------------------------------------------------------------------------
Share.WIRE_KIND = { sleep = "seconds" }

function Share.WireKindFor(m)
    if m.wireKind == "seconds" or m.wireKind == "count" then return m.wireKind end
    return Share.WIRE_KIND[m.metric] or "count"
end

-- Rebuilt on demand rather than cached: a module can be registered at any
-- point during load, and this is only called on a share or an inbound line.
function Share.BuildDirectory()
    if not Codec then return nil end
    local list = {}
    for _, m in ipairs(HB:Metrics()) do
        table.insert(list, {
            id = m.metric,
            title = m.title or m.metric,
            wireKind = Share.WireKindFor(m),
        })
    end
    if #list == 0 then return nil end
    return Codec.Directory(list)
end

---------------------------------------------------------------------------
-- Our own claim
---------------------------------------------------------------------------

-- Consecutive days with every ring closed, counting back from yesterday,
-- plus today once today is complete - the same rule HB:GetStreak uses for a
-- single metric, applied to the whole day.
function Share:PerfectStreak()
    local streak = 0
    for offset = 1, 365 do
        local closed, total = HB:DayScore(HB:DayKey(offset))
        if total > 0 and closed == total then
            streak = streak + 1
        else
            break
        end
    end
    local closed, total = HB:DayScore(HB:TodayKey())
    if total > 0 and closed == total then streak = streak + 1 end
    return streak
end

function Share:MyClaim(dayKey)
    dayKey = dayKey or HB:TodayKey()
    local day = HB:GetDay(dayKey, false)
    local metrics = {}
    for _, m in ipairs(HB:Metrics()) do
        local goal = HB:GetGoal(m.metric)
        local value = (day and day[m.metric]) or 0
        if type(goal) == "number" and goal > 0 and type(value) == "number" then
            table.insert(metrics, {
                id = m.metric,
                value = math.max(0, math.floor(value)),
                goal = math.floor(goal),
            })
        end
    end
    if #metrics == 0 then return nil end

    local closed, total = HB:DayScore(dayKey)
    local claim = {
        day = dayKey,
        metrics = metrics,
        rings = { closed = closed, total = total },
        streak = self:PerfectStreak(),
    }
    -- Time on foot travels with the claim because it is what makes the step
    -- count checkable at the other end. Sending it is the point: it lets a
    -- receiver prove our own number is possible.
    local active = day and day.active
    if type(active) == "number" and active >= 0 then
        claim.active = math.floor(active)
    end
    return claim
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

Share.CHAT_TYPES = {
    guild = "GUILD", party = "PARTY", raid = "RAID",
    say = "SAY", yell = "YELL", officer = "OFFICER",
    instance = "INSTANCE_CHAT",
}

-- Share today's rings as a readable chat line.
--
-- SAY and YELL are hardware-event protected in the open world on this
-- client, so this only ever runs from a slash command (Enter counts) or a
-- button click (so does a click). It is never called from an event handler.
function Share:ShareTo(where, target)
    if not Share.IsSharingEnabled() then
        HB:Print("sharing is turned off. Turn it on in settings, or /hb share on.")
        return false
    end
    local chatType = Share.CHAT_TYPES[(where or ""):lower()]
    if not chatType and target then chatType = "WHISPER" end
    if not chatType then
        HB:Print("share where? /hb share guild | party | raid | say | <name>")
        return false
    end

    local dir = Share.BuildDirectory()
    local claim = self:MyClaim()
    if not dir or not claim then
        HB:Print("nothing to share yet.")
        return false
    end

    local line = Codec.EncodeLine(claim, dir)
    if not line then
        HB:Print("nothing to share yet.")
        return false
    end

    if Comms:SendLine(line, chatType, target) then
        if target then Comms:RememberShare(target) end
        return true
    end
    HB:Print("could not send that - this client may not allow it here.")
    return false
end

-- Ask the guild and group who else has the add-on, and for their rings.
-- One broadcast rather than a hello-then-request round trip.
Share.REFRESH_COOLDOWN = 30
Share.lastRefresh = 0

function Share:Refresh(force)
    local at = HB.SafeCall(GetTime) or 0
    if not force and at - self.lastRefresh < Share.REFRESH_COOLDOWN then
        return false, math.ceil(Share.REFRESH_COOLDOWN - (at - self.lastRefresh))
    end
    self.lastRefresh = at

    local body = tostring(Codec.VERSION) .. ":" .. HB:TodayKey()
    local sent = 0
    if HB.SafeCall(IsInGuild) then
        if Comms:Enqueue(Codec.KIND.REQUEST, body, "GUILD") then sent = sent + 1 end
    end
    if HB.SafeCall(IsInRaid) then
        if Comms:Enqueue(Codec.KIND.REQUEST, body, "RAID") then sent = sent + 1 end
    elseif HB.SafeCall(IsInGroup) then
        if Comms:Enqueue(Codec.KIND.REQUEST, body, "PARTY") then sent = sent + 1 end
    end
    HB:Fire("SHARE_REFRESH", sent)
    return true, sent
end

---------------------------------------------------------------------------
-- Peers
--
-- In memory only. Nothing that arrived over the wire is ever written to
-- SavedVariables, which is the strongest answer available to "a hostile
-- payload must not grow the save file": it cannot, because nothing is saved.
-- The cost is that an offline friend's last rings are forgotten between
-- sessions, which is a fair trade.
---------------------------------------------------------------------------
Share.peers = {}
Share.peerCount = 0
Share.MAX_PEERS = 60

function Share:Remember(sender, claim, verdict, source)
    local name = Comms.NormaliseName(sender)
    if not name then return nil end
    -- Never file ourselves as a peer. The Friends page already draws our own
    -- row from local data and marks it "(you)", so a second row is the same
    -- character twice - which is the bug reported from a live client, where
    -- "Bybsie (you)" and "Bybsie Kox" sat next to each other at 0/3.
    --
    -- IsProbablySelf, not IsMe: this decides whether to draw a row, and on a
    -- client that will not tell us our own suffix the conservative answer is
    -- the right one here. Nothing is dropped or ignored by saying yes - only
    -- a row is not drawn.
    if Comms:IsProbablySelf(sender) then return nil end

    local existing = self.peers[name]
    if not existing then
        if self.peerCount >= Share.MAX_PEERS then
            -- Full. Drop the oldest rather than refusing new ones, so the
            -- list keeps up with who is actually around.
            local oldestName, oldestAt = nil, nil
            for k, v in pairs(self.peers) do
                if not oldestAt or (v.at or 0) < oldestAt then
                    oldestName, oldestAt = k, v.at or 0
                end
            end
            if oldestName then
                self.peers[oldestName] = nil
                self.peerCount = self.peerCount - 1
            end
        end
        self.peerCount = self.peerCount + 1
    end

    local entry = existing or {}
    -- The display name comes from the chat envelope, cleaned. There is no
    -- name field on the wire, so there is nothing here to spoof.
    entry.name = Codec.Clean(tostring(sender)) or name
    entry.key = name
    entry.claim = claim or entry.claim
    entry.verdict = verdict or entry.verdict
    entry.source = source or entry.source
    entry.at = HB.SafeCall(GetTime) or 0
    self.peers[name] = entry
    HB:Fire("SHARE_PEER", entry)
    return entry
end

-- Peers with rings to show, best day first. `you` is folded in by the UI.
function Share:PeerList()
    local out = {}
    for _, entry in pairs(self.peers) do
        if entry.claim then table.insert(out, entry) end
    end
    table.sort(out, function(a, b)
        local ar = a.claim.rings or {}
        local br = b.claim.rings or {}
        local ac, bc = ar.closed or 0, br.closed or 0
        if ac ~= bc then return ac > bc end
        return (a.name or "") < (b.name or "")
    end)
    return out
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local function handleRequest(sender, body)
    local allowed, why = Comms:MayAnswer(sender)
    if not allowed then
        HB:Debug("share: not answering " .. tostring(sender) .. " (" .. tostring(why) .. ")")
        -- A stranger gets nothing at all, not even a decline: a reply is
        -- exactly the reflection this is meant to avoid. Only someone whose
        -- request we would otherwise have honoured is told it is switched off.
        if why == "off" then
            Comms:Enqueue(Codec.KIND.DECLINE, "off", "WHISPER", sender)
        end
        return
    end

    -- A request names a day, but only today is ever answered. Letting
    -- someone pull an arbitrary date out of another player's history is a
    -- privacy question nobody asked for.
    local version = body and body:match("^(%d+):")
    if tonumber(version) ~= Codec.VERSION then return end

    local dir = Share.BuildDirectory()
    local claim = Share:MyClaim()
    if not dir or not claim then return end
    local payload = Codec.EncodePayload(claim, dir)
    if not payload then return end
    Comms:Enqueue(Codec.KIND.REPLY, payload, "WHISPER", sender)
end

local function handleReply(sender, body)
    local dir = Share.BuildDirectory()
    if not dir then return end
    local claim = Codec.DecodePayload(body, dir)
    if not claim then
        HB:Debug("share: unreadable profile from " .. tostring(sender))
        return
    end
    local verdict = Plausible.Check(claim, dir)
    if verdict.verdict == "malformed" then return end
    Share:Remember(sender, claim, verdict, "addon")
end

local function handleHello(sender, body)
    local version = body and Codec.Clean(body) or nil
    local entry = Share:Remember(sender, nil, nil, "hello")
    if entry then entry.version = version end
end

local function handleDecline(sender)
    HB:Debug("share: " .. tostring(sender) .. " is not sharing")
end

---------------------------------------------------------------------------
-- The card
---------------------------------------------------------------------------

-- Filled in by ShareUI.lua. Declared here so Comms can call it even if the
-- UI file failed to load.
function Share:ShowCard(entry)
    if Share.UI and Share.UI.ShowCard then
        Share.UI:ShowCard(entry)
    end
end

function Share.LinkLabel(claim, verdict)
    local rings = claim and claim.rings
    local text = "Hearthbeat profile"
    if rings and rings.total and rings.total > 0 then
        text = string.format("Hearthbeat: %d of %d rings", rings.closed or 0, rings.total)
    end
    if verdict and verdict.verdict ~= "ok" then text = text .. " (?)" end
    return text
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
HB:RegisterCommand("share", "share today's rings: /hb share guild | party | <name>", function(arg)
    arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local word = arg:match("^(%S+)") or ""
    local lower = word:lower()

    if lower == "on" or lower == "off" then
        Share:Settings().enabled = (lower == "on")
        HB:Print("sharing is " .. lower .. ".")
        HB:Fire("SETTINGS_CHANGED")
        return
    end
    if arg == "" then
        local dir = Share.BuildDirectory()
        local claim = Share:MyClaim()
        local line = dir and claim and Codec.EncodeLine(claim, dir)
        if line then
            HB:Print("this is what you would send:")
            HB:Print(line)
        end
        HB:Print("where to? /hb share guild | party | raid | say | <name>")
        return
    end
    if Share.CHAT_TYPES[lower] then
        Share:ShareTo(lower)
    else
        -- Anything else is taken as a character name to whisper.
        Share:ShareTo("whisper", word)
    end
end)

HB:RegisterCommand("friends", "compare rings with your guild and group", function()
    HB:OpenDashboard("share")
    local ok, wait = Share:Refresh()
    if not ok then HB:Print("just asked - try again in " .. tostring(wait) .. "s.") end
end)

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
function def:OnEnable()
    if not Comms or not Codec or not Plausible then
        HB:Debug("share: transport or codec missing; sharing is off")
        return
    end
    Comms:SetHandler(Codec.KIND.REQUEST, handleRequest)
    Comms:SetHandler(Codec.KIND.REPLY, handleReply)
    Comms:SetHandler(Codec.KIND.HELLO, handleHello)
    Comms:SetHandler(Codec.KIND.DECLINE, handleDecline)
    Comms:Init()
end

return Share
