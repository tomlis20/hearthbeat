-- Hearthbeat widgets: small, template-free building blocks. Built from plain
-- frames and colour textures so they behave the same on any client build.

local _, HB = ...
local T = HB.Theme
local W = {}
HB.Widgets = W

local C = T.colors

-- Rounded-feeling card surface.
-- Every panel in the app goes through here, so the inner areas all get
-- the game's sunken inset framing from one place.
function W.Card(parent)
    local f = CreateFrame("Frame", nil, parent)
    T.Inset(f)
    return f
end

-- Flat button with hover state.
function W.Button(parent, label, onClick, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 80, height or 22)
    b.bg = T.Fill(b, C.surface)
    T.Border(b, C.border)
    -- Body, not small: 11px text in a 22px button left the label looking
    -- lost in its own box. This is the whole add-on's buttons at once,
    -- which is the point - they were all the same bit too small.
    b.text = T.Text(b, T.type.body, C.text, "CENTER")
    b.text:SetPoint("CENTER")
    b.text:SetText(label)
    b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(unpack(C.surfaceHi)) end)
    b:SetScript("OnLeave", function(self) if not self.active then self.bg:SetColorTexture(unpack(C.surface)) end end)
    b:SetScript("OnClick", function(self, ...) if onClick then onClick(self, ...) end end)
    function b:SetActive(active, color)
        self.active = active
        if active then
            local a = color or C.surfaceHi
            self.bg:SetColorTexture(a[1], a[2], a[3], 0.25)
            self.text:SetTextColor(unpack(C.text))
        else
            self.bg:SetColorTexture(unpack(C.surface))
            self.text:SetTextColor(unpack(C.textDim))
        end
    end
    return b
end

-- Segmented control: options = { {value=7, label="7D"}, ... }
function W.Segmented(parent, options, onChange, accent)
    local f = CreateFrame("Frame", nil, parent)
    local buttons = {}
    local bw, bh = 38, 20
    f:SetSize(bw * #options, bh)
    for i, opt in ipairs(options) do
        local b = W.Button(f, opt.label, function()
            f:SetValue(opt.value)
            if onChange then onChange(opt.value) end
        end, bw, bh)
        b:SetPoint("LEFT", f, "LEFT", (i - 1) * bw, 0)
        b.value = opt.value
        buttons[i] = b
    end
    function f:SetValue(v)
        self.value = v
        for _, b in ipairs(buttons) do b:SetActive(b.value == v, accent) end
    end
    return f
end

-- Horizontal progress bar. bar:SetProgress(0..1+)
function W.ProgressBar(parent, color, height)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(height or 6)
    f.track = T.Fill(f, C.track, "BACKGROUND")
    f.fill = f:CreateTexture(nil, "ARTWORK")
    f.fill:SetPoint("TOPLEFT")
    f.fill:SetPoint("BOTTOMLEFT")
    f.fill:SetWidth(1)
    f.color = color
    f.progress = 0
    local function layout(self)
        local w = self:GetWidth() or 0
        local p = math.min(1, math.max(0, self.progress))
        if p <= 0 or w <= 0 then
            self.fill:Hide()
        else
            self.fill:Show()
            self.fill:SetWidth(math.max(1, w * p))
        end
        local c = (self.progress >= 1) and (self.doneColor or self.color) or self.color
        self.fill:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    end
    function f:SetProgress(p)
        self.progress = p or 0
        layout(self)
    end
    function f:SetDoneColor(c) self.doneColor = c end
    f:SetScript("OnSizeChanged", layout)
    return f
end

-- Toggle row: [x] Label
function W.Toggle(parent, label, get, set, accent)
    local f = CreateFrame("Button", nil, parent)
    f:SetHeight(22)
    local box = CreateFrame("Frame", nil, f)
    box:SetSize(14, 14)
    box:SetPoint("LEFT")
    T.Fill(box, C.track)
    T.Border(box, C.border)
    local tick = box:CreateTexture(nil, "ARTWORK")
    tick:SetPoint("TOPLEFT", 3, -3)
    tick:SetPoint("BOTTOMRIGHT", -3, 3)
    local a = accent or T.accent("steps")
    tick:SetColorTexture(a[1], a[2], a[3], 1)
    local text = T.Text(f, T.type.body, C.text)
    text:SetPoint("LEFT", box, "RIGHT", T.space(2), 0)
    text:SetText(label)
    f:SetWidth(200)
    function f:Refresh() tick:SetShown(get() and true or false) end
    f:SetScript("OnClick", function(self)
        set(not get())
        self:Refresh()
    end)
    f:Refresh()
    return f
end

-- Stepper row: Label   [-] value [+]
function W.Stepper(parent, label, get, set, opts)
    opts = opts or {}
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(24)
    f:SetWidth(opts.width or 300)
    local text = T.Text(f, T.type.body, C.text)
    text:SetPoint("LEFT")
    text:SetText(label)
    local plus = W.Button(f, "+", nil, 24, 20)
    plus:SetPoint("RIGHT")
    local value = T.Text(f, T.type.body, C.text, "CENTER")
    value:SetWidth(opts.valueWidth or 70)
    value:SetPoint("RIGHT", plus, "LEFT", -T.space(1), 0)
    local minus = W.Button(f, "-", nil, 24, 20)
    minus:SetPoint("RIGHT", value, "LEFT", -T.space(1), 0)
    local fmt = opts.format or tostring
    function f:Refresh() value:SetText(fmt(get())) end
    local function nudge(dir)
        local v = get() + dir * (opts.step or 1)
        if opts.min then v = math.max(opts.min, v) end
        if opts.max then v = math.min(opts.max, v) end
        -- avoid float drift on decimal steps
        v = math.floor(v * 100 + 0.5) / 100
        set(v)
        f:Refresh()
    end
    minus:SetScript("OnClick", function() nudge(-1) end)
    plus:SetScript("OnClick", function() nudge(1) end)
    f:Refresh()
    return f
end

-- A scrollable panel for a page whose content can grow taller than the
-- window - a settings-style list, where one more tracked metric means one
-- more row and nobody re-measures the page by hand to make room for it.
-- A dashboard page that overflowed used to just paint past the window's
-- own border into the game world behind it; this clips to the visible
-- area and lets the mouse wheel reach the rest instead.
--
-- The Blizzard scroll frame templates tie the scroll child's width to the
-- viewport's and need re-syncing by hand on every resize; a page here is
-- always a single column with no word-wrapped text (Theme.Text turns
-- wrapping off), so its content height never depends on that width in the
-- first place. Clipping plus a wheel handler does the same job without
-- that upkeep.
--
--   local outer, inner = W.ScrollPanel(parent)
--   -- build content into `inner`, anchored down from its TOPLEFT as normal
--   inner:SetContentHeight(totalHeight)  -- once, after the last row
--   return outer                         -- what Dashboard shows/hides
function W.ScrollPanel(parent)
    local outer = CreateFrame("Frame", nil, parent)
    outer:SetAllPoints(parent)
    -- Guarded like every other optional API here: without it, content
    -- taller than the window still spills past it, same as before this
    -- existed, rather than losing the page entirely.
    if outer.SetClipsChildren then pcall(outer.SetClipsChildren, outer, true) end

    local inner = CreateFrame("Frame", nil, outer)
    inner:SetPoint("TOPLEFT", outer, "TOPLEFT", 0, 0)
    inner:SetPoint("TOPRIGHT", outer, "TOPRIGHT", 0, 0)
    inner.scrollY = 0
    inner.contentHeight = 0
    -- A frame anchored only by its top corners has no height, and a
    -- clipping parent then has nothing to show: the first version of this
    -- left Settings completely blank in game. The inner frame always
    -- carries a real height - the viewport's until content declares more.
    inner:SetHeight(math.max(1, outer:GetHeight() or 1))

    local function reposition()
        inner:ClearAllPoints()
        inner:SetPoint("TOPLEFT", outer, "TOPLEFT", 0, inner.scrollY)
        inner:SetPoint("TOPRIGHT", outer, "TOPRIGHT", 0, inner.scrollY)
    end

    -- How far content is allowed to scroll: zero once it fits.
    local function overflow()
        return math.max(0, (inner.contentHeight or 0) - (outer:GetHeight() or 0))
    end

    -- The declared content height, so the wheel and a later window resize
    -- both know how much further there is to go. Re-clamps the current
    -- scroll position too, so shrinking the window never strands it past
    -- the new overflow, and growing it back snaps the content into view.
    function inner:SetContentHeight(h)
        self.contentHeight = h or 0
        -- Never shorter than the viewport, or the clip has nothing to
        -- show; taller exactly when the content really is taller.
        self:SetHeight(math.max(1, outer:GetHeight() or 1, self.contentHeight))
        self.scrollY = math.max(0, math.min(overflow(), self.scrollY))
        reposition()
    end

    outer:EnableMouseWheel(true)
    outer:SetScript("OnMouseWheel", function(_, delta)
        local max = overflow()
        if max <= 0 then return end
        -- WoW's wheel delta is +1 scrolling up, -1 scrolling down; scrollY
        -- is how far content has scrolled up past its own top, so a
        -- downward notch should increase it.
        inner.scrollY = math.max(0, math.min(max, inner.scrollY - delta * 40))
        reposition()
    end)
    outer:SetScript("OnSizeChanged", function()
        inner:SetContentHeight(inner.contentHeight)
    end)

    return outer, inner
end

-- Stat block: small caption over a value. block:Set(value, sub)
function W.Stat(parent, caption, color)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(120, 38)
    f.caption = T.Text(f, T.type.caption, C.textDim)
    f.caption:SetPoint("TOPLEFT")
    f.caption:SetText(caption:upper())
    f.value = T.Text(f, T.type.title, color or C.text)
    f.value:SetPoint("TOPLEFT", f.caption, "BOTTOMLEFT", 0, -T.space(1))
    f.sub = T.Text(f, T.type.caption, C.textFaint)
    f.sub:SetPoint("LEFT", f.value, "RIGHT", T.space(1), 0)
    function f:Set(v, sub)
        self.value:SetText(v)
        self.sub:SetText(sub or "")
    end
    return f
end
