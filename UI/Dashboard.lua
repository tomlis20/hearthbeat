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
-- Height of the title strip across the top, as Blizzard's panels have.
local TITLE_H = 26
-- The ornamental corner piece reaches in further still than the straight
-- bevel - measured at roughly twice FRAME_INSET - so the title ribbon
-- needs extra clearance on top of it or its corners sit under the
-- flourish instead of past it, and the top gap keeps it off the bevel
-- itself rather than merely off the corner art.
local TITLE_TOP_GAP = 8
local TITLE_SIDE_GAP = FRAME_INSET + 14
local MIN_W, MIN_H = 700, 530
local DEF_W, DEF_H = 820, 580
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
    titleBar:SetPoint("TOPLEFT", f, "TOPLEFT", TITLE_SIDE_GAP, -(FRAME_INSET + TITLE_TOP_GAP))
    titleBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -TITLE_SIDE_GAP, -(FRAME_INSET + TITLE_TOP_GAP))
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
    titleText:SetPoint("CENTER", titleBar, "CENTER", 0, 0)
    titleText:SetText("Hearthbeat")
    dragArea(titleBar)
    f.titleBar = titleBar

    -- The game's own close button, so it matches every other panel.
    local close = select(2, pcall(CreateFrame, "Button", nil, f, "UIPanelCloseButton"))
    if type(close) ~= "table" then
        close = CreateFrame("Button", nil, f)
        local x = T.Text(close, T.type.title, C.textDim, "CENTER")
        x:SetPoint("CENTER")
        x:SetText("x")
        close:SetScript("OnEnter", function() x:SetTextColor(unpack(C.text)) end)
        close:SetScript("OnLeave", function() x:SetTextColor(unpack(C.textDim)) end)
    end
    close:SetSize(24, 24)
    close:SetPoint("RIGHT", titleBar, "RIGHT", -2, 0)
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
    side:SetPoint("TOPLEFT", titleBar, "BOTTOMLEFT", 0, -sp(3))
    side:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", TITLE_SIDE_GAP, FRAME_INSET)
    side:SetWidth(SIDEBAR_W)
    local sideEdge = side:CreateTexture(nil, "BORDER")
    sideEdge:SetColorTexture(unpack(C.border))
    sideEdge:SetPoint("TOPRIGHT")
    sideEdge:SetPoint("BOTTOMRIGHT")
    sideEdge:SetWidth(1)

    local charName = T.Text(side, T.type.body, C.textDim)
    charName:SetPoint("TOPLEFT", side, "TOPLEFT", sp(4), -sp(4))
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
    content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -sp(5), sp(5))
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
