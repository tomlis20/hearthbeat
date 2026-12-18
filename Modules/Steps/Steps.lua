-- Steps module: the sensor. Watches how fast the character moves on foot
-- and turns distance into steps, like a phone's pedometer.
--
-- Counts: walking, running, backpedalling, cat/bear form.
-- Ignores: mounts, flying, flight paths, vehicles, travel-type forms
--          (travel form, ghost wolf, aquatic, flight form), swimming,
--          being dead or a ghost.

local _, HB = ...
local T = HB.Theme

local Steps = HB:RegisterModule("steps", {
    title = "Steps",
    icon = "Interface\\Icons\\Ability_Rogue_Sprint",
    order = 10,
    -- Metric contract (see Core/Goals.lua): gives Steps a ring on the
    -- summary page, a goal alert and a settings stepper for free.
    metric = "steps",
    unit = "steps",
    goalTitle = "Step goal reached",
    defaultGoal = 10000,
    goalStep = 500, goalMin = 500, goalMax = 100000,
    Format = function(v) return HB.FormatNumber(v) end,
})
Steps.color = T.accent("steps")

---------------------------------------------------------------------------
-- Tuning
---------------------------------------------------------------------------
-- WoW base speeds (yards/second): walk 2.5, backpedal 4.5, run 7.
-- Strides are picked so cadence feels human: about 2 steps/s walking and
-- 3 steps/s running. An hour of running is roughly 10,500 steps.
Steps.WALK_STRIDE = 1.25     -- yards per step at walking pace
Steps.RUN_STRIDE = 2.4       -- yards per step at running pace
Steps.WALK_MAX_SPEED = 4.6   -- at or below this we call it walking
Steps.MAX_FOOT_SPEED = 15    -- above this it's a charge/knockback, not legs
Steps.FALLBACK_SPEED = 7     -- used if the client hides speed (e.g. combat)
Steps.SAMPLE_INTERVAL = 0.1  -- seconds between samples
Steps.MAX_SAMPLE_DT = 0.5    -- cap after hitches/loading screens

-- Shapeshift forms that work like a mount (retail form IDs).
Steps.MOUNT_LIKE_FORMS = {
    [3] = true,   -- travel form
    [4] = true,   -- aquatic form
    [16] = true,  -- ghost wolf
    [27] = true,  -- swift flight form
    [29] = true,  -- flight form
}

---------------------------------------------------------------------------
-- Pure maths (tested outside the game)
---------------------------------------------------------------------------
function Steps.StrideFor(speed)
    if speed <= Steps.WALK_MAX_SPEED then return Steps.WALK_STRIDE end
    return Steps.RUN_STRIDE
end

function Steps.StepsFor(speed, dt)
    if not speed or speed <= 0 or speed > Steps.MAX_FOOT_SPEED then return 0 end
    return (speed * dt) / Steps.StrideFor(speed)
end

---------------------------------------------------------------------------
-- Movement state
---------------------------------------------------------------------------
local S = HB.SafeCall

-- Returns one of: "foot", "mounted", "flying", "taxi", "vehicle",
-- "form", "swimming", "dead".
function Steps:GetState()
    if S(UnitIsDeadOrGhost, "player") then return "dead" end
    if S(UnitOnTaxi, "player") then return "taxi" end
    if S(UnitInVehicle, "player") then return "vehicle" end
    if S(IsMounted) then return "mounted" end
    if S(IsFlying) then return "flying" end
    local form = S(GetShapeshiftFormID)
    if form and Steps.MOUNT_LIKE_FORMS[form] then return "form" end
    if S(IsSwimming) then return "swimming" end
    return "foot"
end

Steps.STATE_TEXT = {
    foot = "Counting",
    mounted = "Paused: mounted",
    flying = "Paused: flying",
    taxi = "Paused: flight path",
    vehicle = "Paused: vehicle",
    form = "Paused: travel form",
    swimming = "Paused: swimming",
    dead = "Paused: dead",
}

-- Current speed in yards/second. If the client hides the number (secret
-- value), fall back to "are we moving?" times the last known foot speed.
function Steps:GetSpeed(state)
    local ok, speed = pcall(GetUnitSpeed, "player")
    if not ok then return 0 end
    if HB.IsSecret(speed) or type(speed) ~= "number" then
        if S(IsPlayerMoving) then
            return self.lastFootSpeed or Steps.FALLBACK_SPEED
        end
        return 0
    end
    if state == "foot" and speed > 0 and speed <= Steps.MAX_FOOT_SPEED then
        self.lastFootSpeed = speed
    end
    return speed
end

---------------------------------------------------------------------------
-- Sampling
---------------------------------------------------------------------------
function Steps:Sample(dt)
    local key = HB:TodayKey()
    if key ~= self.todayKey then
        local old = self.todayKey
        self.todayKey = key
        if old then HB:Fire("DAY_CHANGED", key, old) end
    end
    local day = HB:GetDay(key, true)

    local state = self:GetState()
    local speed = self:GetSpeed(state)
    if state ~= self.state then
        self.state = state
        HB:Fire("STEPS_STATE", state)
    end

    if state == "foot" then
        local n = Steps.StepsFor(speed, dt)
        if n > 0 then
            day.steps = (day.steps or 0) + n
            day.dist = (day.dist or 0) + speed * dt
            day.active = (day.active or 0) + dt
            self.dirty = true
        end
    elseif state == "swimming" and speed > 0 and speed <= Steps.MAX_FOOT_SPEED then
        -- Not steps, but kept for a future "swim" metric.
        day.swim = (day.swim or 0) + speed * dt
    end
end

function Steps:GetToday()
    local day = HB:GetDay(HB:TodayKey(), false) or {}
    return {
        steps = math.floor(day.steps or 0),
        dist = day.dist or 0,
        active = day.active or 0,
        swim = day.swim or 0,
    }
end

function Steps:OnEnable()
    self.todayKey = HB:TodayKey()
    local acc, notifyAcc = 0, 0
    local frame = CreateFrame("Frame")
    frame:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        notifyAcc = notifyAcc + elapsed
        if acc >= Steps.SAMPLE_INTERVAL then
            local dt = math.min(acc, Steps.MAX_SAMPLE_DT)
            acc = 0
            Steps:Sample(dt)
        end
        -- UI refresh four times a second at most, only when something changed.
        if notifyAcc >= 0.25 then
            notifyAcc = 0
            if Steps.dirty then
                Steps.dirty = false
                -- Goal check rides the refresh tick, not the 10Hz sampler.
                HB:CheckGoals()
                HB:Fire("STEPS_UPDATED")
            end
        end
    end)
    self.frame = frame
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
HB:RegisterCommand("goal", "set your daily step goal, e.g. /hb goal 8000", function(arg)
    local n = tonumber(arg)
    if not n or n < 100 then
        HB:Print("daily goal is " .. HB.FormatNumber(HB:GetGoal("steps")) .. " steps. Use /hb goal 8000 to change it.")
        return
    end
    HB:SetGoal("steps", math.floor(n))
    HB:Print("daily goal set to " .. HB.FormatNumber(n) .. " steps.")
end)

HB:RegisterCommand("today", "print today's steps in chat", function()
    local t = Steps:GetToday()
    HB:Print(string.format("%s steps, %s, %s on foot.",
        HB.FormatNumber(t.steps), HB:FormatDistance(t.dist), HB.FormatDuration(t.active)))
end)
