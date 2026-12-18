-- Hearthbeat ring: a circular progress ring, the way a phone health app
-- shows a closed goal.
--
-- The track is one anti-aliased donut texture. The filled arc is a run of
-- soft round dots laid along the circle - round, so each one can sit at any
-- angle without the stair-stepping that square, hard-edged segments gave
-- (the first version drew axis-aligned colour squares and scalloped both
-- edges of the band). Round dots also give the arc proper rounded caps.
--
-- Both textures ship with the add-on and are tinted at runtime, so one
-- pair of files serves every colour and size.
--
--   ring = HB.Widgets.Ring(parent, { color = {r,g,b}, size = 96, thickness = 10 })
--   ring:SetProgress(0.75)
--   ring:SetCenter("7,540", "steps")      -- big value, small caption
--   ring:SetIcon("Interface\\Icons\\...")  -- instead of a value

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors

local sin, cos, pi = math.sin, math.cos, math.pi
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local ART = "Interface\\AddOns\\Hearthbeat\\Textures\\"
local RING_TEX, DOT_TEX = ART .. "ring", ART .. "dot"

-- The ring art is a band between these radii, as a fraction of the image.
-- The frame has to be scaled so the band lands on the intended thickness.
local ART_INNER, ART_OUTER = 0.76, 0.98

-- Dots overlap heavily so the arc reads as one continuous band rather than
-- a string of beads. Soft edges mean more segments always look better, so
-- this is capped for cost, not for looks.
local function segmentCount(radius, thickness)
    local circumference = 2 * pi * radius
    return max(48, min(180, ceil(circumference / max(1.5, thickness * 0.3))))
end

-- If the art is missing the texture silently draws nothing, so fall back to
-- a plain colour block rather than showing an empty ring.
local function tex(parent, layer, path)
    local t = parent:CreateTexture(nil, layer)
    t:SetTexture(path)
    if t.GetTexture and not t:GetTexture() then
        t.__noArt = true
    end
    return t
end

local function tint(t, c, a)
    if t.__noArt then
        t:SetColorTexture(c[1], c[2], c[3], a)
    else
        t:SetVertexColor(c[1], c[2], c[3], a)
    end
end

function W.Ring(parent, opts)
    opts = opts or {}
    local f = CreateFrame("Frame", nil, parent)

    local size = opts.size or 96
    local thickness = opts.thickness or max(6, floor(size * 0.11))
    f:SetSize(size, size)

    f.color = opts.color or T.accent("steps")
    f.doneColor = opts.doneColor or C.good
    f.progress = 0

    -- Everything geometric derives from one number: the size the donut art
    -- is drawn at. The art's band sits between ART_INNER and ART_OUTER of
    -- its half-width, so deriving from the same number keeps the track and
    -- the fill exactly concentric and equally thick.
    local bandFrac = ART_OUTER - ART_INNER
    local artSize  = thickness / (bandFrac / 2)       -- so band == thickness

    -- The track: the donut drawn once, flat.
    local track = tex(f, "BACKGROUND", RING_TEX)
    if track.__noArt then
        track:Hide()
    else
        track:SetSize(artSize, artSize)
        track:SetPoint("CENTER")
        tint(track, C.ringTrack, C.ringTrack[4])
    end

    -- The filled arc is a Cooldown swipe rather than a run of sprites.
    -- Laying ~80 soft dots around the circle composites their anti-aliased
    -- edges into each other, and the compounded alpha ripples visibly
    -- along both edges of the band. A swipe is a single hardware-drawn
    -- shape: nothing overlaps, so nothing ripples. Feeding it the donut as
    -- its swipe texture means the swept shape is a ring, not a pie.
    local arc
    if not track.__noArt then
        local ok, frame = pcall(CreateFrame, "Cooldown", nil, f)
        if ok and frame and frame.SetSwipeTexture then
            arc = frame
            arc:SetSize(artSize, artSize)
            arc:SetPoint("CENTER")
            local function try(method, ...)
                if arc[method] then pcall(arc[method], arc, ...) end
            end
            try("SetSwipeTexture", RING_TEX)
            try("SetDrawSwipe", true)
            try("SetDrawEdge", false)
            try("SetDrawBling", false)
            try("SetHideCountdownNumbers", true)
            -- Reverse makes the swept area grow with elapsed time, which is
            -- a progress ring; the default empties instead.
            try("SetReverse", true)
        end
    end
    f.arc = arc

    -- Without the swipe (or the art) fall back to sprites around the
    -- circle: ragged next to a swipe, but far better than no ring at all.
    local radius = ((ART_OUTER + ART_INNER) / 2) * artSize / 2
    f.segments = {}
    if not arc then
        local n = segmentCount(radius, thickness)
        for i = 1, n do
            local phi = (i - 1) * (2 * pi / n)
            local t = tex(f, "ARTWORK", DOT_TEX)
            t:SetSize(thickness, thickness)
            t:SetPoint("CENTER", f, "CENTER", radius * sin(phi), radius * cos(phi))
            f.segments[i] = t
        end
    end

    -- Centre label: a big value with a small caption under it.
    f.value = T.Text(f, opts.valueSize or T.type.title, C.text, "CENTER")
    f.value:SetPoint("CENTER", f, "CENTER", 0, opts.caption == false and 0 or 5)
    f.caption = T.Text(f, T.type.caption, C.textFaint, "CENTER")
    f.caption:SetPoint("TOP", f.value, "BOTTOM", 0, -2)

    f.icon = T.Icon(f, opts.icon or "", max(14, floor(size * 0.2)))
    f.icon:SetPoint("CENTER")
    f.icon:Hide()

    -- A long window keeps the frozen fraction precise; the swipe is paused
    -- immediately so it shows a fixed amount rather than counting down.
    local SPAN = 10000

    local function paint(self)
        local p = max(0, self.progress or 0)
        local done = p >= 1
        local c = done and self.doneColor or self.color

        if self.arc then
            if p <= 0 then
                self.arc:Hide()
            else
                self.arc:Show()
                -- At exactly 1 the cooldown has finished and draws nothing,
                -- so a full ring is held just short of the end.
                local shown = done and 0.9999 or p
                local now = (GetTime and GetTime()) or 0
                pcall(self.arc.SetCooldown, self.arc, now - shown * SPAN, SPAN)
                if self.arc.Pause then pcall(self.arc.Pause, self.arc) end
                if self.arc.SetSwipeColor then
                    pcall(self.arc.SetSwipeColor, self.arc, c[1], c[2], c[3], 1)
                end
            end
            return
        end

        local n = #self.segments
        local filled = done and n or floor(p * n + 0.0001)
        for i = 1, n do
            local t = self.segments[i]
            if i <= filled then
                tint(t, c, 1)
                t:Show()
            else
                t:Hide()
            end
        end
    end

    function f:SetProgress(p)
        self.progress = p or 0
        paint(self)
    end

    function f:SetColor(c)
        self.color = c or self.color
        paint(self)
    end

    function f:SetCenter(value, caption)
        self.icon:Hide()
        self.value:SetText(value or "")
        self.value:Show()
        self.caption:SetText(caption or "")
    end

    function f:SetIcon(path)
        self.value:SetText("")
        self.caption:SetText("")
        self.icon:SetTexture(path)
        self.icon:Show()
    end

    -- Tooltip support, so a ring explains itself on hover.
    function f:SetTooltip(fill)
        self:EnableMouse(true)
        self:SetScript("OnEnter", function(self2)
            if not GameTooltip or not fill then return end
            GameTooltip:SetOwner(self2, "ANCHOR_RIGHT")
            fill(GameTooltip)
            GameTooltip:Show()
        end)
        self:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    end

    paint(f)
    return f
end
