-- Hearthbeat theme: one place for colours, type scale and spacing, so every
-- screen (and every future module) looks like part of the same app.

local _, HB = ...

local Theme = {}
HB.Theme = Theme

-- Base unit for spacing. Layouts use multiples of this, never magic numbers,
-- so the whole UI can be tightened or loosened from here.
Theme.unit = 4
function Theme.space(n) return Theme.unit * n end

-- The client's own art, so the add-on sits in the game rather than on top
-- of it. Every one of these is used by Blizzard's own frames on this
-- client; the nine-slice kits come from NineSliceLayouts.
Theme.art = {
    marble  = "Interface\\FrameGeneral\\UI-Background-Marble",
    rock    = "Interface\\FrameGeneral\\UI-Background-Rock",
    dialog  = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    -- Nine-slice kits. GenericMetal is the symmetric metal frame Camelot
    -- ships its own corner art for; InsetFrameTemplate is the sunken inner
    -- panel the game uses for content areas.
    frame   = "GenericMetal",
    inset   = "InsetFrameTemplate",
}

Theme.colors = {
    -- The stone texture carries the colour now, so these darken and tint
    -- it rather than standing in for it.
    bg          = { 0.09, 0.075, 0.055, 0.82 },
    sidebar     = { 0.05, 0.042, 0.032, 0.86 },
    surface     = { 0, 0, 0, 0.30 },
    surfaceHi   = { 1, 0.92, 0.75, 0.07 },
    border      = { 0, 0, 0, 0.45 },
    track       = { 0, 0, 0, 0.45 },
    -- The ring's unfilled groove. Black vanished against the panel and
    -- white at the same alpha shouted; this is the readable middle.
    ringTrack   = { 1, 1, 1, 0.20 },
    text        = { 0.96, 0.94, 0.89, 1 },
    textDim     = { 0.72, 0.68, 0.60, 1 },
    textFaint   = { 0.50, 0.46, 0.40, 1 },
    good        = { 0.35, 0.85, 0.45, 1 },
    -- The game's own title gold, so headings read as WoW headings.
    gold        = { 1.00, 0.82, 0.00, 1 },
    goldDim     = { 0.76, 0.62, 0.26, 1 },
}

-- Each metric owns an accent, like a phone health app. New modules pick
-- the next free one.
Theme.accents = {
    steps = { 1.00, 0.42, 0.24, 1 },   -- warm orange
    -- Amber, not green: `good` below is the "goal reached" colour, so a
    -- green accent would make a closed ring indistinguishable from an open
    -- one. Every accent has to stay legible against it.
    food  = { 0.96, 0.74, 0.26, 1 },   -- amber
    sleep = { 0.55, 0.50, 1.00, 1 },   -- indigo
    water = { 0.30, 0.70, 1.00, 1 },   -- reserved: hydration
    heart = { 1.00, 0.30, 0.40, 1 },   -- reserved: heart / combat
}

-- Type scale (font heights in px at scale 1).
Theme.type = {
    caption = 10,
    small   = 11,
    body    = 12,
    title   = 14,
    heading = 18,
    hero    = 36,
    badge   = 15,
}

function Theme.accent(id)
    return Theme.accents[id] or Theme.accents.steps
end

function Theme.hex(c)
    return string.format("ff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
end

function Theme.colorize(text, c)
    return "|c" .. Theme.hex(c) .. text .. "|r"
end

---------------------------------------------------------------------------
-- Primitives
---------------------------------------------------------------------------

function Theme.Fill(frame, color, layer, sublevel)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel or 0)
    t:SetAllPoints(frame)
    t:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    return t
end

-- 1px border drawn with four textures (no backdrop template needed).
function Theme.Border(frame, color)
    color = color or Theme.colors.border
    local edges = {}
    local function edge(p1, p2, horizontal)
        local t = frame:CreateTexture(nil, "BORDER")
        t:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
        t:SetPoint(p1)
        t:SetPoint(p2)
        if horizontal then t:SetHeight(1) else t:SetWidth(1) end
        table.insert(edges, t)
    end
    edge("TOPLEFT", "TOPRIGHT", true)
    edge("BOTTOMLEFT", "BOTTOMRIGHT", true)
    edge("TOPLEFT", "BOTTOMLEFT", false)
    edge("TOPRIGHT", "BOTTOMRIGHT", false)
    return edges
end

-- Font string using the client's own font family (keeps non-Latin glyphs
-- working) with our size and colour.
function Theme.Text(parent, size, color, justify, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY", "GameFontHighlight")
    Theme.SetSize(fs, size or Theme.type.body)
    color = color or Theme.colors.text
    fs:SetTextColor(color[1], color[2], color[3], color[4] or 1)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

function Theme.SetSize(fs, size)
    if fs.SetFontHeight then
        fs:SetFontHeight(size)
    else
        local font, _, flags = fs:GetFont()
        fs:SetFont(font or STANDARD_TEXT_FONT, size, flags)
    end
end

function Theme.Icon(parent, path, size)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetTexture(path)
    t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    t:SetSize(size, size)
    return t
end

---------------------------------------------------------------------------
-- Native framing
--
-- The client builds its panels from nine-slice border kits and tiled stone
-- backgrounds. Addons can use the same ones: NineSliceUtil and
-- NineSliceLayouts are globals, and ApplyLayout builds the border pieces
-- on any plain frame. Every call is guarded, so a client without the kit
-- falls back to the flat look rather than losing its border entirely.
---------------------------------------------------------------------------

-- Apply one of the game's border kits. Returns false if unavailable.
function Theme.NineSlice(frame, layoutName)
    if type(NineSliceUtil) ~= "table" or type(NineSliceUtil.ApplyLayout) ~= "function" then
        return false
    end
    if type(NineSliceLayouts) ~= "table" then return false end
    local layout = NineSliceLayouts[layoutName]
    if not layout then return false end
    local ok = pcall(NineSliceUtil.ApplyLayout, frame, layout)
    return ok and true or false
end

-- A tiled stone background, darkened so text stays readable on it.
function Theme.Stone(frame, tint, path)
    local t = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    -- The wrap arguments are what make it tile rather than stretch.
    local ok = pcall(t.SetTexture, t, path or Theme.art.marble, "REPEAT", "REPEAT")
    if not ok then t:SetTexture(path or Theme.art.marble) end
    if t.SetHorizTile then pcall(t.SetHorizTile, t, true) end
    if t.SetVertTile then pcall(t.SetVertTile, t, true) end
    t:SetAllPoints(frame)

    -- Darkening wash on top: the raw stone is far too light for a UI that
    -- is mostly numbers.
    local wash = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    wash:SetAllPoints(frame)
    local c = tint or Theme.colors.bg
    wash:SetColorTexture(c[1], c[2], c[3], c[4] or 0.8)
    return t, wash
end

-- A sunken content panel, the way the game frames its inner areas.
function Theme.Inset(frame)
    if Theme.NineSlice(frame, Theme.art.inset) then
        Theme.Fill(frame, Theme.colors.surface)
        return true
    end
    Theme.Fill(frame, Theme.colors.surface)
    Theme.Border(frame, Theme.colors.border)
    return false
end
