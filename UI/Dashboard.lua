-- Hearthbeat dashboard: the "health app" window. A sidebar lists every
-- registered module (Steps today; Food, Sleep... later) plus Settings,
-- and each one gets its own page, built lazily the first time it opens.
-- The window is resizable and every page lays out with anchors, so the
-- content reflows instead of being pinned to fixed pixels.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local sp = T.space

local SIDEBAR_W = 150
-- The Summary page stacks a 176px hero, a 116px week strip and three 22px
-- rows plus gaps and insets - about 530px of content that cannot shrink.
-- The minimum is what still fits that; the default leaves headroom.
-- How far the content sits inside the frame. The metal border art is
-- drawn around the frame edge, so anything anchored flush to it paints
-- over the border - which is what hid the left edge entirely.
-- Measured against the client's own GenericMetal border art: the plain
-- bevel along a straight edge is already about this wide, not the 11-14px
-- first guessed, which is why content inset that tight still painted over
-- the border along its whole length rather than just at a corner.
local FRAME_INSET = 18
-- The title band belongs to the frame's top edge, not to the content
-- inside it, below the frame's border art rather than straddling it.
-- Straddling is what made it look stuck on rather than part of the
-- window: the metal border is about FRAME_INSET thick, so a band drawn
-- above that line is painted over the frame's own edge.
--
-- Height is set by the close button, not by taste. The button is the
-- game's own UIPanelCloseButton, left at its native, undeclared size
-- rather than forced to a size this code picks - an earlier attempt to
-- resize it and pin its textures to that size still drew past its own
-- box in game, so the honest fix is margin, not another number claiming
-- to be exact. CLOSE_BUTTON_H is its declared 24x24 for the layout
-- report below; the extra 24px of band on top of that is deliberately
-- generous rather than a tight fit around art this code does not draw.
local BAND_TOP = FRAME_INSET
local TITLE_SIDE_GAP = FRAME_INSET
local CLOSE_BUTTON_H = 24
local TITLE_H = CLOSE_BUTTON_H + 24
-- Air under the band before the sidebar and content start. Content then
-- begins 64px down, clear of a title bar that has room to breathe.
local TITLE_BOTTOM_GAP = 10
-- The content pane's gap from the frame on every edge it does not share
-- with the sidebar: border clearance plus a real visible gap past it,
-- same two insets stacked the same way as the sidebar-to-content gap on
-- the left. Named once and used both for the anchor and for the window
-- minimum below it, so widening this gap cannot quietly overflow the
-- window again the way the title bar once did.
local CONTENT_EDGE_GAP = FRAME_INSET + sp(5)
-- Vertical chrome: the band, where it starts, the air under it, and the
-- content pane's own bottom gap. Derived rather than written down, so a
-- change to the header or the content gap cannot silently shrink the
-- content area below what the pages need - which is how Summary came to
-- overflow the window once already.
local CHROME_V = BAND_TOP + TITLE_H + TITLE_BOTTOM_GAP + CONTENT_EDGE_GAP
-- What the tallest page actually needs: Summary stacks a 176px hero, a
-- 116px week strip and three 22px rows plus gaps and insets.
local CONTENT_MIN_H = 530
-- Where the band is and where content starts, as one published set, so
-- the "content begins below the band" invariant can be asserted instead
-- of being re-derived by hand at each anchor. Getting these two out of
-- step is exactly what printed the page heading over the window title.
HB.DashboardLayout = {
    bandTop        = BAND_TOP,
    bandHeight     = TITLE_H,
    contentTop     = BAND_TOP + TITLE_H + TITLE_BOTTOM_GAP,
    frameInset     = FRAME_INSET,
    closeH         = CLOSE_BUTTON_H,
    -- The visible gap between the sidebar and content, and content's own
    -- gap from the frame once the border art is cleared out of it -
    -- these have to be equal, or the padding reads as even on one side
    -- of the content pane and missing on the others.
    sidebarContentGap = sp(5),
    contentEdgeGap    = CONTENT_EDGE_GAP,
}
local MIN_W, MIN_H = 700, CONTENT_MIN_H + CHROME_V
local DEF_W, DEF_H = 820, MIN_H + 50
local MAX_W, MAX_H = 1200, 900

local Dashboard = {}
HB.Dashboard = Dashboard

-- Pages that aren't health modules (Settings, later About...).
Dashboard.extraPages = {}
function HB:RegisterPage(id, def)
    def.id = id
    def.order = def.order or 1000
    Dashboard.extraPages[id] = def
    table.insert(Dashboard.extraPages, def)
end

local function pageDefs()
    local list = {}
    for _, m in ipairs(HB.moduleList) do
        if m.CreatePage then table.insert(list, m) end
    end
    local extras = {}
    for _, p in ipairs(Dashboard.extraPages) do table.insert(extras, p) end
    table.sort(extras, function(a, b) return a.order < b.order end)
    return list, extras
end

local function findDef(id)
    return HB.modules[id] or Dashboard.extraPages[id]
end

local function savePosition(frame)
    local s = HB.db.settings.window
    local point, _, relPoint, x, y = frame:GetPoint(1)
    s.point = { point, relPoint, x, y }
    s.width, s.height = math.floor(frame:GetWidth()), math.floor(frame:GetHeight())
end

function Dashboard:ResetPosition()
    local s = HB.db.settings.window
    s.point, s.width, s.height = nil, DEF_W, DEF_H
    if self.frame then self:Apply() end
end

function Dashboard:Apply()
    local f, s = self.frame, HB.db.settings.window
    f:SetScale(s.scale or 1)
    f:SetSize(math.max(MIN_W, s.width or DEF_W), math.max(MIN_H, s.height or DEF_H))
    f:ClearAllPoints()
    if s.point then
        f:SetPoint(s.point[1], UIParent, s.point[2], s.point[3], s.point[4])
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, sp(10))
    end
end

local function navButton(parent, def)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(28)
    b.bg = T.Fill(b, { 0, 0, 0, 0 })
    b.marker = b:CreateTexture(nil, "ARTWORK")
    b.marker:SetPoint("TOPLEFT")
    b.marker:SetPoint("BOTTOMLEFT")
    b.marker:SetWidth(2)
    local accent = def.color or C.textDim
    b.marker:SetColorTexture(accent[1], accent[2], accent[3], 1)
    b.marker:Hide()
    b.icon = T.Icon(b, def.icon or "Interface\\Icons\\INV_Misc_QuestionMark", 16)
    b.icon:SetPoint("LEFT", b, "LEFT", sp(3), 0)
    b.text = T.Text(b, T.type.body, C.textDim)
    b.text:SetPoint("LEFT", b.icon, "RIGHT", sp(2), 0)
    b.text:SetText(def.title)
    b:SetScript("OnEnter", function(self) if not self.selected then self.bg:SetColorTexture(unpack(C.surface)) end end)
    b:SetScript("OnLeave", function(self) if not self.selected then self.bg:SetColorTexture(0, 0, 0, 0) end end)
    function b:SetSelected(sel)
        self.selected = sel
        self.marker:SetShown(sel)
        self.bg:SetColorTexture(unpack(sel and C.surfaceHi or { 0, 0, 0, 0 }))
        self.text:SetTextColor(unpack(sel and C.text or C.textDim))
    end
    return b
end

function Dashboard:Create()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "HearthbeatDashboard", UIParent)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
    end
    f:EnableMouse(true)
    f:Hide()
    -- Tiled stone and the game's own metal border, so the window reads as
    -- part of the UI rather than a plain box floating over it. Both fall
    -- back to the flat fill if the client has not got the art.
    T.Stone(f, C.bg)
    if not T.NineSlice(f, T.art.frame) then
        T.Border(f, C.border)
    end
    -- Close with Escape
    if UISpecialFrames then table.insert(UISpecialFrames, "HearthbeatDashboard") end

    -- Drag the window from the sidebar's empty space or the title bar.
    local function dragArea(frame)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", function() f:StartMoving() end)
        frame:SetScript("OnDragStop", function() f:StopMovingOrSizing(); savePosition(f) end)
    end

    -- Title bar: the strip every Blizzard panel wears, tiled from the
    -- game's own title atlas with the name centred on it in title gold.
    -- It sits clear of the top edge and both corners rather than flush
    -- against them, so it reads as resting inside the frame instead of
    -- being crammed wall-to-wall against the ornamental corner pieces.
    -- Built before the sidebar/content so they can hang off its bottom
    -- edge instead of duplicating its geometry by hand.
    local titleBar = CreateFrame("Frame", nil, f)
    titleBar:SetPoint("TOPLEFT", f, "TOPLEFT", TITLE_SIDE_GAP, -BAND_TOP)
    titleBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -TITLE_SIDE_GAP, -BAND_TOP)
    titleBar:SetHeight(TITLE_H)
    local tile = titleBar:CreateTexture(nil, "ARTWORK")
    tile:SetAllPoints(titleBar)
    if tile.SetAtlas then
        -- The leading underscore marks a horizontally tiling atlas.
        local ok = pcall(tile.SetAtlas, tile, "_UI-Frame-TitleTile", false)
        if not ok or not tile:GetAtlas() then
            tile:SetColorTexture(0, 0, 0, 0.45)
        elseif tile.SetHorizTile then
            pcall(tile.SetHorizTile, tile, true)
        end
    else
        tile:SetColorTexture(0, 0, 0, 0.45)
    end
    local titleText = T.Text(titleBar, T.type.title, C.gold, "CENTER")
    -- Nudged up a pixel: a font string centred on its own box sits
    -- visually low, because the descender space below the baseline is
    -- part of that box and the capitals are not.
    titleText:SetPoint("CENTER", titleBar, "CENTER", 0, 1)
    titleText:SetText("Hearthbeat")
    dragArea(titleBar)
    -- The whole window is a drag handle, not just the title bar: anywhere
    -- that is not a button or an input drags it. The sidebar was already
    -- draggable but is mostly covered by nav rows, and the big empty
    -- content area - the obvious place to grab - was not draggable at all.
    dragArea(f)
    f.titleBar = titleBar

    -- The game's own close button, at the band's right end. Left at its
    -- native size on purpose, not forced to CLOSE_BUTTON_H: an earlier
    -- attempt resized it and separately pinned its textures to that size,
    -- and the art still drew past its own box in game regardless. Rather
    -- than fight that again, the band is simply given enough clearance
    -- around the button's own declared 24x24 for whatever the art
    -- actually draws at - the same generous margin that already measured
    -- correctly for the custom button this replaces.
    local close = select(2, pcall(CreateFrame, "Button", nil, f, "UIPanelCloseButton"))
    if type(close) ~= "table" then
        -- No such template on this client: the plain button this
        -- replaced, kept only as a fallback so there is still a way to
        -- close the window.
        close = CreateFrame("Button", nil, f)
        close:SetSize(CLOSE_BUTTON_H, CLOSE_BUTTON_H)
        local closeBg = T.Fill(close, { 0.45, 0.07, 0.07, 1 })
        local closeX = T.Text(close, T.type.body, C.gold, "CENTER")
        closeX:SetPoint("CENTER")
        closeX:SetText("X")
        close:SetScript("OnEnter", function() closeBg:SetColorTexture(0.62, 0.10, 0.10, 1) end)
        close:SetScript("OnLeave", function() closeBg:SetColorTexture(0.45, 0.07, 0.07, 1) end)
    end
    -- Nudged up: the button's frame is centred on the band already, but
    -- its own art sits low within that frame.
    close:SetPoint("RIGHT", titleBar, "RIGHT", -6, 3)
    close:SetScript("OnClick", function() f:Hide() end)

    -- Sidebar. No solid panel of its own any more - that was a second
    -- rectangle with a harder edge than the window's own stone background,
    -- inset less than the border art needs, so it always risked sitting on
    -- top of the frame somewhere (the ornamental corner first, the
    -- straight edge if that inset ever tightened). The shared stone wash
    -- already covers this area; a divider line reads as a sidebar without
    -- ever being able to overlap the border again.
    local side = CreateFrame("Frame", nil, f)
    -- Both corners share the title bar's left inset so the sidebar's left
    -- edge is a single straight line, not two different x offsets fighting
    -- over where the frame's own SetWidth leaves it.
    -- Both corners inset by FRAME_INSET, so the sidebar's left edge is one
    -- straight line clear of the border art. It cannot hang off the title
    -- band's corner any more: the band now sits in the frame's top edge
    -- and is deliberately inset far less than content may be.
    side:SetPoint("TOPLEFT", f, "TOPLEFT", FRAME_INSET,
                  -(BAND_TOP + TITLE_H + TITLE_BOTTOM_GAP))
    side:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", FRAME_INSET, FRAME_INSET)
    side:SetWidth(SIDEBAR_W)
    local sideEdge = side:CreateTexture(nil, "BORDER")
    sideEdge:SetColorTexture(unpack(C.border))
    sideEdge:SetPoint("TOPRIGHT")
    sideEdge:SetPoint("BOTTOMRIGHT")
    sideEdge:SetWidth(1)

    local charName = T.Text(side, T.type.body, C.textDim)
    -- sp(3) matches navButton's icon inset, so the name and the icons
    -- below it share one left edge.
    charName:SetPoint("TOPLEFT", side, "TOPLEFT", sp(3), -sp(3))
    f.charName = charName
    dragArea(side)

    -- Resize grip
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
    for i = 1, 3 do
        local d = grip:CreateTexture(nil, "OVERLAY")
        d:SetColorTexture(1, 1, 1, 0.25)
        d:SetSize(2, 2)
        d:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -(i - 1) * 4, 0)
        local d2 = grip:CreateTexture(nil, "OVERLAY")
        d2:SetColorTexture(1, 1, 1, 0.25)
        d2:SetSize(2, 2)
        d2:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", 0, (i - 1) * 4)
    end
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); savePosition(f) end)

    -- Content area
    local content = CreateFrame("Frame", nil, f)
    content:SetPoint("TOPLEFT", side, "TOPRIGHT", sp(5), 0)
    content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -CONTENT_EDGE_GAP, CONTENT_EDGE_GAP)
    f.content = content

    -- Navigation
    f.nav, f.pages = {}, {}
    local mods, extras = pageDefs()
    local y = -sp(9)
    for _, def in ipairs(mods) do
        local b = navButton(side, def)
        b:SetPoint("TOPLEFT", side, "TOPLEFT", 0, y)
        b:SetPoint("RIGHT", side, "RIGHT", -1, 0)
        b:SetScript("OnClick", function() Dashboard:Show(def.id) end)
        f.nav[def.id] = b
        y = y - 30
    end
    local by = sp(3)
    for i = #extras, 1, -1 do
        local def = extras[i]
        local b = navButton(side, def)
        b:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 0, by)
        b:SetPoint("RIGHT", side, "RIGHT", -1, 0)
        b:SetScript("OnClick", function() Dashboard:Show(def.id) end)
        f.nav[def.id] = b
        by = by + 30
    end

    f:SetScript("OnShow", function(self)
        self.charName:SetText(HB:CharLabel())
    end)

    self.frame = f
    self:Apply()
    return f
end

function Dashboard:Show(id)
    local f = self:Create()
    id = id or HB.db.settings.window.page or "steps"
    local def = findDef(id) or HB.moduleList[1]
    if not def then return end
    if not f.pages[def.id] then
        local page = def:CreatePage(f.content)
        page:Hide()
        f.pages[def.id] = page
    end
    for pid, page in pairs(f.pages) do
        if pid ~= def.id then page:Hide() end
    end
    for nid, b in pairs(f.nav) do b:SetSelected(nid == def.id) end
    HB.db.settings.window.page = def.id
    f:Show()
    f.pages[def.id]:Show()
end

function HB:OpenDashboard(id)
    Dashboard:Show(id)
end

function HB:ToggleDashboard()
    if not HB.db then return end
    local f = Dashboard.frame
    if f and f:IsShown() then
        f:Hide()
    else
        Dashboard:Show()
    end
end

HB:On("SETTINGS_CHANGED", function()
    if Dashboard.frame then
        local f = Dashboard.frame
        f:SetScale(HB.db.settings.window.scale or 1)
    end
end)
