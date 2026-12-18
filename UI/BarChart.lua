-- Hearthbeat bar chart: reusable for any daily metric. Reflows to whatever
-- size its parent gives it, so it works in the dashboard, a bigger window,
-- or a future summary page.
--
-- chart = HB.Widgets.BarChart(parent, { color = {r,g,b}, format = fn })
-- chart:SetData(entries, goal)
--   entries = { { value = n, label = "Mon", title = "Monday 14 Dec", highlight = true }, ... }

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors

local LABEL_H = 16
local TOP_PAD = 18
local DASHES = 48

function W.BarChart(parent, opts)
    opts = opts or {}
    local f = CreateFrame("Frame", nil, parent)
    f.color = opts.color or T.accent("steps")
    f.format = opts.format or HB.FormatNumber
    -- Axis and bar labels need a compact form; seconds and step counts do
    -- not shorten the same way, so a metric can supply its own.
    f.shortFormat = opts.shortFormat or HB.FormatShort
    f.entries = {}
    f.goal = 0
    f.bars = {}

    -- Baseline and goal line
    f.baseline = f:CreateTexture(nil, "BORDER")
    f.baseline:SetColorTexture(unpack(C.border))
    f.baseline:SetHeight(1)

    f.dashes = {}
    for i = 1, DASHES do
        local d = f:CreateTexture(nil, "OVERLAY")
        d:SetColorTexture(f.color[1], f.color[2], f.color[3], 0.55)
        d:SetHeight(1)
        f.dashes[i] = d
    end
    f.goalLabel = T.Text(f, T.type.caption, f.color, "RIGHT")

    f.maxLabel = T.Text(f, T.type.caption, C.textFaint, "LEFT")
    f.maxLabel:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)

    local function getBar(i)
        local b = f.bars[i]
        if b then return b end
        b = CreateFrame("Frame", nil, f)
        b:EnableMouse(true)
        b.hover = T.Fill(b, C.surface, "BACKGROUND")
        b.hover:Hide()
        b.fill = b:CreateTexture(nil, "ARTWORK")
        b.fill:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, LABEL_H)
        b.fill:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, LABEL_H)
        b.label = T.Text(b, T.type.caption, C.textDim, "CENTER")
        b.label:SetPoint("BOTTOM", b, "BOTTOM", 0, 2)
        b.valueText = T.Text(b, T.type.caption, C.text, "CENTER")
        b.valueText:SetPoint("BOTTOM", b.fill, "TOP", 0, 3)
        b:SetScript("OnEnter", function(self)
            self.hover:Show()
            local e = self.entry
            if not e or not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(e.title or e.label or "", 1, 1, 1)
            GameTooltip:AddLine(f.format(e.value), f.color[1], f.color[2], f.color[3])
            if e.extra then
                for _, line in ipairs(e.extra) do
                    GameTooltip:AddLine(line, C.textDim[1], C.textDim[2], C.textDim[3])
                end
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.hover:Hide()
            if GameTooltip then GameTooltip:Hide() end
        end)
        f.bars[i] = b
        return b
    end

    function f:Layout()
        local w, h = self:GetWidth() or 0, self:GetHeight() or 0
        local n = #self.entries
        if w <= 0 or h <= 0 then return end
        local plotH = h - LABEL_H - TOP_PAD

        local maxV = self.goal or 0
        for _, e in ipairs(self.entries) do
            if e.value > maxV then maxV = e.value end
        end
        maxV = math.max(1, maxV * 1.08)
        self.maxLabel:SetText(self.shortFormat(maxV))

        self.baseline:ClearAllPoints()
        self.baseline:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, LABEL_H)
        self.baseline:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, LABEL_H)

        -- Bars
        local slot = (n > 0) and (w / n) or w
        local gap = math.max(2, math.min(slot * 0.32, 18))
        local labelEvery = 1
        if n > 10 then labelEvery = math.ceil(n / 7) end
        for i = 1, math.max(n, #self.bars) do
            local b = getBar(i)
            local e = self.entries[i]
            if e then
                b.entry = e
                b:ClearAllPoints()
                b:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", (i - 1) * slot + gap / 2, 0)
                b:SetSize(math.max(1, slot - gap), h)
                local barH = math.max(e.value > 0 and 2 or 0, plotH * (e.value / maxV))
                if barH > 0 then
                    b.fill:Show()
                    b.fill:SetHeight(barH)
                else
                    b.fill:Hide()
                end
                local met = self.goal > 0 and e.value >= self.goal
                local alpha = (e.highlight or met) and 1 or 0.45
                b.fill:SetColorTexture(self.color[1], self.color[2], self.color[3], alpha)
                -- Label: every day for a week, sparser for a month (always
                -- label the newest bar).
                local showLabel = ((n - i) % labelEvery == 0)
                b.label:SetText(showLabel and (e.label or "") or "")
                b.label:SetTextColor(unpack(e.highlight and C.text or C.textDim))
                -- Value above the highlighted bar only, to stay clean.
                if e.highlight and e.value > 0 and n <= 14 then
                    b.valueText:SetText(self.shortFormat(e.value))
                else
                    b.valueText:SetText("")
                end
                b:Show()
            else
                b.entry = nil
                b:Hide()
            end
        end

        -- Goal line (dashed)
        if self.goal and self.goal > 0 then
            local y = LABEL_H + plotH * (self.goal / maxV)
            local dashW = w / DASHES
            for i, d in ipairs(self.dashes) do
                d:ClearAllPoints()
                d:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", (i - 1) * dashW, y)
                d:SetWidth(math.max(1, dashW * 0.55))
                d:Show()
            end
            self.goalLabel:ClearAllPoints()
            self.goalLabel:SetPoint("BOTTOMRIGHT", self, "BOTTOMLEFT", w, y + 3)
            self.goalLabel:SetText("goal " .. self.shortFormat(self.goal))
            self.goalLabel:Show()
        else
            for _, d in ipairs(self.dashes) do d:Hide() end
            self.goalLabel:Hide()
        end
    end

    function f:SetData(entries, goal)
        self.entries = entries or {}
        self.goal = goal or 0
        self:Layout()
    end

    f:SetScript("OnSizeChanged", function(self) self:Layout() end)
    return f
end
