-- Sleep module: the sensor.
--
-- Two kinds of sleep get counted, and both land in the same daily number:
--
--   1. Offline sleep. On the way out we note the time and whether the
--      character was somewhere restful - an inn, a city, a sleeping bag. On
--      the way back in we measure the gap. This is the main one, and it is
--      why the add-on cares about logging out in a bedroll at all.
--
--   2. Naps. While you are lying in a sleeping bag in game, seconds tick up
--      too, so a bedroll break counts even without logging out.
--
-- The game fires no "you went to bed" event, so the logout note is the trick
-- that makes this work: SavedVariables are flushed just after PLAYER_LOGOUT,
-- which is where Blizzard's own code saves window positions, so the last
-- thing we write survives into the next session.
--
-- Two deliberate choices, both forced by what the client guarantees:
--
--   * Nothing is *queried* at logout. Whether we are resting, and what we
--     are standing in, is cached as it changes; the logout handler only
--     writes numbers it already has. The world is partly torn down by then
--     (PLAYER_LEAVING_WORLD has already fired) and no Blizzard code queries
--     units that late, so querying there would be a guess.
--
--   * Durations come from the server clock where possible, day buckets from
--     the local one. Server time is synchronised, so it cannot be bent by
--     the machine's clock drifting overnight; local time is what decides
--     which calendar day you woke up on.

local _, HB = ...
local T = HB.Theme
local S = HB.SafeCall

-- SleepMath.lua already filled HB.Sleep with the pure maths; the module
-- definition is that same table, so the sensor and the maths stay together.
local Sleep = HB.Sleep or {}
HB.Sleep = Sleep

Sleep.title = "Sleep"
Sleep.icon = "Interface\\Icons\\Spell_Nature_Sleep"
Sleep.order = 20
Sleep.metric = "sleep"
Sleep.unit = "asleep"
Sleep.goalTitle = "Sleep goal reached"
Sleep.defaultGoal = 8 * 3600
Sleep.goalStep, Sleep.goalMin, Sleep.goalMax = 1800, 3600, 16 * 3600
Sleep.Format = function(v) return Sleep.Describe(v) end
Sleep.color = T.accent("sleep")

HB:RegisterModule("sleep", Sleep)

Sleep.MAX_LOG = 12               -- nights kept per day record
Sleep.NAP_INTERVAL = 1           -- seconds between nap checks
Sleep.NOTE_INTERVAL = 60         -- how often the logout note is refreshed

---------------------------------------------------------------------------
-- Clocks
---------------------------------------------------------------------------

-- Local epoch (for "which day is it") and server epoch (for "how long"),
-- the latter nil if this client has no GetServerTime.
local function stamps()
    local localT = S(time) or 0
    local srv = S(GetServerTime)
    if type(srv) ~= "number" or srv <= 0 then srv = nil end
    return localT, srv
end

---------------------------------------------------------------------------
-- Auras
--
-- Only C_UnitAuras exists on this client - the UnitBuff/UnitAura shims are
-- gated out of Blizzard_Deprecated for this game type - but the old path is
-- kept as a cheap guard in case a future build restores them.
--
-- Aura getters can hand back secret values in combat and raise on a bad
-- read, so every call goes through SafeCall, which pcalls and drops secrets.
---------------------------------------------------------------------------
function Sleep.PlayerAuras()
    local out = {}
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for i = 1, 40 do
            local d = S(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if type(d) ~= "table" or HB.IsSecret(d.name) or not d.name then break end
            out[#out + 1] = {
                name = d.name,
                spellId = d.spellId,
                icon = d.icon,
                -- The sleeping bag stacks +1% XP a minute, so the stack
                -- count doubles as "how long you have been lying down".
                applications = (type(d.applications) == "number") and d.applications or nil,
            }
        end
    elseif UnitBuff then
        for i = 1, 40 do
            local name, icon, count, _, _, _, _, _, _, spellId = S(UnitBuff, "player", i)
            if not name then break end
            out[#out + 1] = { name = name, spellId = spellId, icon = icon, applications = count }
        end
    end
    return out
end

-- Forever's Cozy Sleeping Bag (item 211527) reportedly applies "Well-Rested",
-- spell 429959. That id comes from one fan guide, so it is a hint and not a
-- dependency: IsResting() already covers the bag, because lying in one makes
-- you rested. The aura is used only to tell a bedroll from an inn, and
-- `/hb auras` prints what you really have so the id can be corrected.
--
-- The word list used to be far broader - "well rested", "sleep", "nap",
-- "camp", "slumber" - and that is exactly the bug a player found in game:
-- simply standing at an innkeeper (the ordinary city/inn rested buff,
-- whatever this client happens to name it) or sitting at a campfire (any
-- unrelated buff whose name contains "camp") was being read as lying in a
-- bedroll, because those are substring matches against every buff the
-- player has, not just the sleeping bag's own one. Every word here now
-- names the bedroll item or its aura specifically, not a feeling the
-- aura's name might share with something else entirely.
Sleep.BED_SPELL_IDS = { 429959 }
Sleep.BED_WORDS = { "sleeping bag", "bedroll" }

function Sleep.IsBedAura(aura)
    if not aura then return false end
    if aura.spellId then
        local extra = HB.db and HB.db.settings and HB.db.settings.sleep
        for _, list in ipairs({ Sleep.BED_SPELL_IDS, extra and extra.bedSpellIds }) do
            for _, id in ipairs(list) do
                if id == aura.spellId then return true end
            end
        end
    end
    local n = tostring(aura.name or ""):lower()
    if n == "" then return false end
    for _, word in ipairs(Sleep.BED_WORDS) do
        if n:find(word, 1, true) then return true end
    end
    return false
end

-- Is the character in a bedroll right now? Returns true plus the aura name.
function Sleep.InBed()
    for _, aura in ipairs(Sleep.PlayerAuras()) do
        if Sleep.IsBedAura(aura) then return true, aura.name, aura.applications end
    end
    return false, nil, nil
end

---------------------------------------------------------------------------
-- Cached state
--
-- Everything the logout note needs is kept current here, so the note itself
-- is a pure write.
---------------------------------------------------------------------------
Sleep.cache = { resting = false, where = nil, bed = false }

function Sleep:RefreshState()
    local inBed, bedName = Sleep.InBed()
    local resting = S(IsResting) and true or false
    local where
    if inBed then
        where = bedName or "a sleeping bag"
    elseif resting then
        where = S(GetMinimapZoneText) or S(GetSubZoneText) or S(GetZoneText) or "an inn"
    end
    local changed = (self.cache.resting ~= (resting or inBed)) or (self.cache.bed ~= inBed)
    self.cache.resting = (resting or inBed) and true or false
    self.cache.bed = inBed and true or false
    self.cache.where = where
    if changed then HB:Fire("SLEEP_UPDATED") end
    return self.cache
end

-- Rested XP, which doubles as a rough sleep score. GetXPExhaustion is
-- nilable, so nil means "no rested bonus", not an error.
local function restedSnapshot()
    local x = S(GetXPExhaustion)
    return {
        xp = (type(x) == "number") and x or 0,
        xpMax = S(UnitXPMax, "player") or 0,
        level = S(UnitLevel, "player") or 0,
    }
end

-- Forever caps at 60. UnitXPMax dropping to 0 is the real signal that XP has
-- stopped mattering and it is the one we trust; the cap below is only a
-- second opinion, for a build where UnitXPMax keeps reporting a level's worth
-- of XP after the cap and would otherwise leave a rested bar on screen that
-- can never move. GetMaxPlayerLevel is nilable on this client, hence both.
Sleep.LEVEL_CAP = 60

local function atLevelCap(level)
    if type(level) ~= "number" or level <= 0 then return false end
    local cap = S(GetMaxPlayerLevel)
    if type(cap) ~= "number" or cap <= 0 then cap = Sleep.LEVEL_CAP end
    return level >= cap
end

-- The rested bank right now, or nil when rested XP does not apply to this
-- character. The nil is the whole job of this function: GetXPExhaustion is
-- nilable on this client, and a capped character has no rested XP to spend,
-- and in both cases the right thing to put on screen is nothing at all - not
-- a widget full of zeroes, which reads as a broken sensor rather than as an
-- inapplicable one.
--
-- Resting state comes from Sleep.cache rather than a fresh IsResting, for the
-- same reason the logout note does: the cache is kept current by the events
-- Blizzard's own rested watcher listens to, so asking again buys nothing and
-- would query units from wherever this happens to be called.
function Sleep.RestedInfo()
    -- restedSnapshot() cannot tell "no rested bonus" from "no such API" -
    -- both arrive as nil and it folds them into 0 - so the API itself has to
    -- be checked here, before the number it returns means anything.
    if type(GetXPExhaustion) ~= "function" then return nil end
    local r = restedSnapshot()
    if atLevelCap(r.level) then return nil end
    local info = Sleep.RestedProjection(r.xp, r.xpMax)
    if not info then return nil end
    info.resting = Sleep.cache.resting and true or false
    info.bed = Sleep.cache.bed and true or false
    return info
end

---------------------------------------------------------------------------
-- The logout note: writes cached values only, never a fresh query.
---------------------------------------------------------------------------
function Sleep:MarkLogout()
    if not HB.char then return end
    local localT, srv = stamps()
    local c = self.cache
    local r = self.restedAtNote or restedSnapshot()
    HB.char.pendingSleep = {
        out = localT,
        outSrv = srv,
        resting = c.resting and true or false,
        bed = c.bed and true or false,
        where = c.where,
        xp = r.xp, xpMax = r.xpMax, level = r.level,
    }
end

---------------------------------------------------------------------------
-- Waking up
---------------------------------------------------------------------------
function Sleep:ResolveLogin()
    if not HB.char then return end
    local pending = HB.char.pendingSleep
    HB.char.pendingSleep = nil
    if not pending or type(pending.out) ~= "number" or pending.out <= 0 then return end

    local localT, srv = stamps()

    -- Prefer the server clock for the span; fall back to local time.
    local seconds
    if srv and type(pending.outSrv) == "number" and pending.outSrv > 0 then
        seconds = srv - pending.outSrv
    else
        seconds = localT - pending.out
    end

    local counted, verdict = Sleep.Judge(seconds, pending.resting)
    self.lastVerdict = verdict
    self.lastSpan = seconds
    HB:Debug(string.format("woke after %s (%s)", Sleep.Describe(seconds), verdict))
    if verdict ~= "slept" then return end

    -- Filed under the day you woke up, local time, the way a phone health
    -- app files last night's sleep under this morning.
    local key = date("%Y-%m-%d", localT)
    local day = HB:GetDay(key, true)
    if not day then return end

    local after = restedSnapshot()
    local rested = 0
    -- A level-up changes what an XP number means, so only diff within a level.
    if after.level == pending.level then
        rested = math.max(0, (after.xp or 0) - (pending.xp or 0))
    end

    day.sleep = (day.sleep or 0) + counted
    day.sleepLog = day.sleepLog or {}
    table.insert(day.sleepLog, {
        out = pending.out,
        back = localT,
        secs = math.floor(counted),
        where = pending.where,
        bed = pending.bed or nil,
        rested = rested > 0 and math.floor(rested) or nil,
    })
    while #day.sleepLog > Sleep.MAX_LOG do table.remove(day.sleepLog, 1) end

    self.lastNight = counted
    HB:CheckGoals()
    HB:Fire("SLEEP_UPDATED")
end

---------------------------------------------------------------------------
-- Naps: time spent lying in a bedroll while actually playing
---------------------------------------------------------------------------
function Sleep:TickNap(dt)
    local inBed = self.cache.bed
    if inBed ~= self.napping then
        self.napping = inBed
        HB:Fire("SLEEP_UPDATED")
    end
    if not inBed then return end
    local day = HB:GetDay(HB:TodayKey(), true)
    if not day then return end
    day.sleep = (day.sleep or 0) + dt
    day.napSecs = (day.napSecs or 0) + dt
    self.napAccum = (self.napAccum or 0) + dt
    if self.napAccum >= 30 then
        self.napAccum = 0
        HB:CheckGoals()
        HB:Fire("SLEEP_UPDATED")
    end
end

---------------------------------------------------------------------------
-- Today
---------------------------------------------------------------------------
function Sleep:GetToday()
    local day = HB:GetDay(HB:TodayKey(), false) or {}
    return {
        sleep = day.sleep or 0,
        naps = day.napSecs or 0,
        log = day.sleepLog or {},
    }
end

-- Bedtime and wake time averaged over the last `days` days.
function Sleep:Rhythm(days)
    local sessions = {}
    for offset = 0, (days or 7) - 1 do
        local day = HB:GetDay(HB:DayKey(offset), false)
        for _, s in ipairs(day and day.sleepLog or {}) do
            sessions[#sessions + 1] = { out = s.out, ["in"] = s.back }
        end
    end
    local function minutesOf(t)
        local d = date("*t", t)
        return d.hour * 60 + d.min
    end
    return Sleep.AverageClock(sessions, "out", minutesOf),
           Sleep.AverageClock(sessions, "in", minutesOf),
           #sessions
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
function Sleep:OnEnable()
    HB.db.settings.sleep = HB.db.settings.sleep or {}

    Sleep:RefreshState()
    Sleep.restedAtNote = restedSnapshot()
    Sleep:ResolveLogin()

    -- Blizzard's own rested-XP watcher listens to exactly these.
    for _, evt in ipairs({ "PLAYER_UPDATE_RESTING", "PLAYER_ENTERING_WORLD",
                           "UNIT_AURA", "UPDATE_EXHAUSTION", "PLAYER_XP_UPDATE" }) do
        HB:RegisterEvent(evt, function(_, unit)
            if evt == "UNIT_AURA" and unit and unit ~= "player" then return end
            Sleep:RefreshState()
            Sleep.restedAtNote = restedSnapshot()
        end)
    end

    -- The last write the game allows. PLAYER_LEAVING_WORLD also fires on
    -- every zone change, which is harmless: it just refreshes the note.
    HB:RegisterEvent("PLAYER_LOGOUT", function() Sleep:MarkLogout() end)
    HB:RegisterEvent("PLAYER_LEAVING_WORLD", function() Sleep:MarkLogout() end)

    -- Keep the note fresh while playing, so a crash leaves something
    -- sensible behind rather than nothing at all.
    local napAcc, noteAcc = 0, 0
    local frame = CreateFrame("Frame")
    frame:SetScript("OnUpdate", function(_, elapsed)
        napAcc = napAcc + elapsed
        noteAcc = noteAcc + elapsed
        if napAcc >= Sleep.NAP_INTERVAL then
            local dt = math.min(napAcc, 5)
            napAcc = 0
            Sleep:TickNap(dt)
        end
        if noteAcc >= Sleep.NOTE_INTERVAL then
            noteAcc = 0
            Sleep:RefreshState()
            Sleep.restedAtNote = restedSnapshot()
            Sleep:MarkLogout()
        end
    end)
    Sleep.frame = frame
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
HB:RegisterCommand("sleep", "print today's sleep and whether you are resting", function()
    local t = Sleep:GetToday()
    HB:Print(string.format("%s asleep today, goal %s.",
        Sleep.Describe(t.sleep), Sleep.Describe(HB:GetGoal("sleep"))))
    if t.naps > 0 then
        HB:Print("  of which " .. Sleep.Describe(t.naps) .. " napping in a bedroll.")
    end
    local c = Sleep:RefreshState()
    if c.resting then
        HB:Print("Resting now at " .. tostring(c.where or "an inn")
            .. " - log out here and it counts as sleep.")
    else
        HB:Print("Not resting. Log out in an inn, a city or a sleeping bag for sleep to count.")
    end
    -- Silent at the level cap and on a client with no GetXPExhaustion, which
    -- is why this reads a nil rather than a zero.
    local rested = Sleep.RestedInfo()
    if rested then
        HB:Print(string.format("Rested XP: %d%% of a level banked, %d%% of the %.1f-level cap.",
            math.floor(rested.levels * 100 + 0.5),
            math.floor(rested.ofCap * 100 + 0.5),
            Sleep.RESTED_CAP_LEVELS))
        if rested.full then
            HB:Print("  That is the cap - resting longer banks nothing more.")
        elseif rested.resting then
            HB:Print("  About " .. Sleep.DescribeLong(rested.secondsToFull)
                .. " of resting left to fill it, if the Classic accrual rate holds here.")
        end
    end
    if Sleep.lastVerdict and Sleep.lastVerdict ~= "slept" then
        local why = {
            awake = "you were not somewhere restful when you logged out",
            blink = "you were only gone a few minutes",
            away = "you were gone longer than a night",
            invalid = "the timestamps did not make sense",
        }
        HB:Print("Last session was not counted: " .. (why[Sleep.lastVerdict] or Sleep.lastVerdict) .. ".")
    end
end)

HB:RegisterCommand("auras", "list your current buffs with spell ids (for bedroll detection)", function()
    local auras = Sleep.PlayerAuras()
    if #auras == 0 then
        HB:Print("no buffs found (or this client is hiding them right now).")
        return
    end
    HB:Print("current buffs:")
    for _, a in ipairs(auras) do
        HB:Print(string.format("  %s  (spellId %s%s)%s",
            tostring(a.name), tostring(a.spellId),
            a.applications and (", x" .. a.applications) or "",
            Sleep.IsBedAura(a) and "  |cff8c80ff<- counted as a bed|r" or ""))
    end
    HB:Print("If your sleeping bag is listed but not marked, run: /hb bedspell <id>")
end)

HB:RegisterCommand("bedspell", "mark a spell id as a bed, e.g. /hb bedspell 429959", function(arg)
    local id = tonumber(arg)
    local s = HB.db.settings.sleep
    s.bedSpellIds = s.bedSpellIds or {}
    if not id then
        HB:Print("built-in bed spell ids: " .. table.concat(Sleep.BED_SPELL_IDS, ", "))
        HB:Print(#s.bedSpellIds > 0
            and ("yours: " .. table.concat(s.bedSpellIds, ", "))
            or "you have added none. Use /hb auras while lying in your sleeping bag.")
        return
    end
    for i, existing in ipairs(s.bedSpellIds) do
        if existing == id then
            table.remove(s.bedSpellIds, i)
            HB:Print("spell " .. id .. " is no longer treated as a bed.")
            return
        end
    end
    table.insert(s.bedSpellIds, id)
    HB:Print("spell " .. id .. " now counts as a bed.")
end)
