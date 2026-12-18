-- Hearthbeat badge: the tiny always-on-screen pill. It's a row of tiles,
-- one per module that provides CreateBadgeTile, so future metrics slot in
-- next to steps without touching this file.
--
-- Left-drag: move.  Click: open dashboard.  Right-click: settings.

local _, HB = ...
local T = HB.Theme
local C = T.colors
local sp = T.space

local PAD_X, PAD_Y = sp(2), sp(1)

local Badge = {}
HB.Badge = Badge

local function savePosition(frame)
    local point, _, relPoint, x, y = frame:GetPoint(1)
    HB.db.settings.badge.point = { point, relPoint, x, y }
end

local function restorePosition(frame)
    frame:ClearAllPoints()
    local p = HB.db.settings.badge.point
    if p then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, -sp(16))
    end
end

function Badge:Create()
    if self.frame then return self.frame end
    local f = CreateFrame("Button", "HearthbeatBadge", UIParent)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- Stone background, but a thin border rather than the window's metal
    -- frame: the nine-slice corner art has a natural size of its own and
    -- the badge is only a few dozen pixels tall, so the corners sprouted
    -- well outside it. Small frames get an edge, not panel art.
    T.Stone(f, C.bg)
    T.Border(f, C.goldDim)

    f.tiles = {}
    for _, mod in ipairs(HB.moduleList) do
        if mod.CreateBadgeTile then
            local tile = mod:CreateBadgeTile(f)
            if tile then table.insert(f.tiles, tile) end
        end
    end

    f.dividers = {}
    function f:Layout()
        local x, h = PAD_X, 0
        for i, tile in ipairs(self.tiles) do
            tile:ClearAllPoints()
            tile:SetPoint("LEFT", self, "LEFT", x, 0)
            x = x + (tile:GetWidth() or 0)
            h = math.max(h, tile:GetHeight() or 0)
            if i < #self.tiles then
                local d = self.dividers[i]
                if not d then
                    d = self:CreateTexture(nil, "BORDER")
                    d:SetColorTexture(unpack(C.border))
                    d:SetWidth(1)
                    self.dividers[i] = d
                end
                d:ClearAllPoints()
                d:SetPoint("TOP", self, "TOPLEFT", x + sp(2), -PAD_Y)
                d:SetPoint("BOTTOM", self, "BOTTOMLEFT", x + sp(2), PAD_Y)
                x = x + sp(4)
            end
        end
        self:SetSize(x + PAD_X, h + PAD_Y * 2)
    end

    f:SetScript("OnMouseDown", function(self) self.dragged = false end)
    f:SetScript("OnDragStart", function(self)
        if HB.db.settings.badge.locked then return end
        self.dragged = true
        if GameTooltip then GameTooltip:Hide() end
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        savePosition(self)
    end)
    f:SetScript("OnClick", function(self, button)
        if self.dragged then return end
        if button == "RightButton" then
            HB:OpenDashboard("settings")
        else
            HB:ToggleDashboard()
        end
    end)
    f:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        for i, tile in ipairs(self.tiles) do
            if i > 1 then GameTooltip:AddLine(" ") end
            if tile.FillTooltip then tile:FillTooltip(GameTooltip) end
        end
        GameTooltip:AddLine(" ")
        local hint = HB.db.settings.badge.locked and "Click: dashboard   Right-click: settings"
            or "Click: dashboard   Right-click: settings   Drag: move"
        GameTooltip:AddLine(hint, C.textFaint[1], C.textFaint[2], C.textFaint[3])
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    self.frame = f
    f:Layout()
    self:Apply()
    return f
end

-- Re-read settings (shown, scale, position).
function Badge:Apply()
    local f = self.frame
    if not f then return end
    local s = HB.db.settings.badge
    f:SetScale(s.scale or 1)
    restorePosition(f)
    f:SetShown(s.shown)
end

function Badge:ResetPosition()
    HB.db.settings.badge.point = nil
    self:Apply()
end

HB:On("SETTINGS_CHANGED", function() Badge:Apply() end)

HB:RegisterCommand("badge", "show or hide the on-screen badge", function()
    local s = HB.db.settings.badge
    s.shown = not s.shown
    HB:Fire("SETTINGS_CHANGED")
    HB:Print(s.shown and "badge shown." or "badge hidden. /hb badge to bring it back.")
end)

HB:RegisterCommand("lock", "lock or unlock the badge position", function()
    local s = HB.db.settings.badge
    s.locked = not s.locked
    HB:Fire("SETTINGS_CHANGED")
    HB:Print(s.locked and "badge locked." or "badge unlocked - drag to move.")
end)

HB:RegisterCommand("reset", "put the badge and window back in their default spots", function()
    Badge:ResetPosition()
    if HB.Dashboard then HB.Dashboard:ResetPosition() end
    HB:Print("positions reset.")
end)
