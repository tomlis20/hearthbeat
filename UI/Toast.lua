-- Hearthbeat toast: the little "goal reached" card, like a phone health app
-- congratulating you. Fades in, holds, fades out, and queues if two goals
-- land at once. Hand-rolled fading so it needs no Blizzard fade helpers.

local _, HB = ...
local T = HB.Theme
local C = T.colors
local sp = T.space

local FADE_IN, HOLD, FADE_OUT = 0.25, 3.4, 0.6

local Toast = {}
HB.Toast = Toast

local queue = {}

local function build()
    if Toast.frame then return Toast.frame end
    local f = CreateFrame("Frame", "HearthbeatToast", UIParent)
    f:SetSize(240, 52)
    f:SetFrameStrata("DIALOG")
    f:SetPoint("TOP", UIParent, "TOP", 0, -sp(30))
    f:SetAlpha(0)
    f:Hide()
    T.Fill(f, C.bg)
    T.Border(f, C.border)

    -- Accent stripe down the left edge, recoloured per metric.
    f.stripe = f:CreateTexture(nil, "ARTWORK")
    f.stripe:SetPoint("TOPLEFT")
    f.stripe:SetPoint("BOTTOMLEFT")
    f.stripe:SetWidth(3)

    f.icon = T.Icon(f, "Interface\\Icons\\INV_Misc_QuestionMark", 26)
    f.icon:SetPoint("LEFT", f, "LEFT", sp(3), 0)

    f.title = T.Text(f, T.type.body, C.text)
    f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", sp(3), -1)

    f.sub = T.Text(f, T.type.small, C.textDim)
    f.sub:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMRIGHT", sp(3), 1)

    Toast.frame = f
    return f
end

local function fit(f)
    local w = sp(3) + 26 + sp(3)
        + math.max(f.title:GetStringWidth() or 0, f.sub:GetStringWidth() or 0)
        + sp(4)
    f:SetWidth(math.max(200, math.ceil(w)))
end

local function present(item)
    local f = build()
    local accent = item.color or T.accent("steps")
    f.stripe:SetColorTexture(accent[1], accent[2], accent[3], 1)
    f.icon:SetTexture(item.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    f.title:SetText(item.title or "")
    f.title:SetTextColor(unpack(accent))
    f.sub:SetText(item.sub or "")
    fit(f)

    f.elapsed = 0
    f.phase = "in"
    f:SetAlpha(0)
    f:Show()
    f:SetScript("OnUpdate", function(self, dt)
        self.elapsed = self.elapsed + dt
        if self.phase == "in" then
            local p = math.min(1, self.elapsed / FADE_IN)
            self:SetAlpha(p)
            if p >= 1 then self.phase, self.elapsed = "hold", 0 end
        elseif self.phase == "hold" then
            if self.elapsed >= HOLD then self.phase, self.elapsed = "out", 0 end
        else
            local p = math.min(1, self.elapsed / FADE_OUT)
            self:SetAlpha(1 - p)
            if p >= 1 then
                self:SetScript("OnUpdate", nil)
                self:Hide()
                Toast.showing = false
                Toast:Pump()
            end
        end
    end)
    Toast.showing = true
end

function Toast:Pump()
    if self.showing then return end
    local item = table.remove(queue, 1)
    if item then present(item) end
end

function Toast:Show(item)
    local s = HB.db and HB.db.settings
    if s and s.alerts == false then return end
    table.insert(queue, item)
    self:Pump()
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------

HB:On("GOAL_MET", function(def, value, goal)
    Toast:Show({
        title = (def.goalTitle or (def.title .. " goal reached")),
        sub = HB:FormatMetric(def, value) .. " of " .. HB:FormatMetric(def, goal),
        icon = def.icon,
        color = def.color,
    })
    HB:Print(T.colorize(def.goalTitle or (def.title .. " goal reached"), def.color or C.text)
        .. " - " .. HB:FormatMetric(def, value))
end)

-- A lifetime best (Core/Records.lua). The beaten number is named rather
-- than left implied: "new steps record" on its own is a fact, "and the old
-- one was 14,200" is the bit worth coming back for.
HB:On("RECORD_SET", function(def, value, previous)
    local title = def.recordTitle or ("New " .. def.title:lower() .. " record")
    Toast:Show({
        title = title,
        sub = HB:FormatMetric(def, value) .. " - beats " .. HB:FormatMetric(def, previous),
        icon = def.icon,
        color = def.color,
    })
    HB:Print(T.colorize(title, def.color or C.text)
        .. " - " .. HB:FormatMetric(def, value)
        .. ", beating " .. HB:FormatMetric(def, previous))
end)

HB:On("ALL_GOALS_MET", function(count)
    Toast:Show({
        title = "Every ring closed",
        sub = count .. " goals met today. Well played.",
        icon = "Interface\\Icons\\Spell_Holy_HolyGuidance",
        color = C.good,
    })
end)
