-- Hearthbeat share UI: the profile card a link opens, and the Friends page
-- that compares rings with your guild and group.
--
-- The wording in here is part of the design, not decoration. Everything on
-- screen that came from another player is labelled as reported, never as
-- measured, because that is the truth: this add-on runs on each player's own
-- machine. A claim outside what the game allows is marked rather than hidden,
-- and the marker says which check it failed.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local sp = T.space

local Share = HB.Share
local Codec = Share.Codec
local Plausible = Share.Plausible

local UI = {}
Share.UI = UI

local def = Share.def

---------------------------------------------------------------------------
-- Shared bits
---------------------------------------------------------------------------

local VERDICT_COLOUR = {
    ok = nil,
    high = { 0.96, 0.74, 0.26, 1 },
    impossible = { 0.90, 0.32, 0.30, 1 },
}

-- A small dot that appears only when a claim is outside the envelope, with
-- the failed checks in its tooltip.
local function verdictMark(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(12, 12)
    f:EnableMouse(true)
    local dot = f:CreateTexture(nil, "OVERLAY")
    dot:SetAllPoints(f)
    f:Hide()

    f:SetScript("OnEnter", function(self)
        if not self.verdict or not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        local label = Plausible.LABEL[self.verdict.verdict]
        if label then GameTooltip:AddLine(label, 1, 0.82, 0) end
        for _, r in ipairs(self.verdict.reasons or {}) do
            GameTooltip:AddLine(tostring(r.text), 0.9, 0.9, 0.9)
        end
        GameTooltip:AddLine(Plausible.DISCLAIMER, 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    function f:SetVerdict(v)
        self.verdict = v
        local colour = v and VERDICT_COLOUR[v.verdict] or nil
        if colour then
            dot:SetColorTexture(colour[1], colour[2], colour[3], 1)
            self:Show()
        else
            self:Hide()
        end
    end
    return f
end

-- Value for a metric out of a claim, or nil.
local function claimValue(claim, metric)
    for _, m in ipairs(claim and claim.metrics or {}) do
        if m.id == metric then return m.value, m.goal end
    end
    return nil
end

local function fraction(value, goal)
    if not value or not goal or goal <= 0 then return 0 end
    return value / goal
end

-- How the sender's own module would have written the number, using our
-- formatter rather than any string of theirs.
local function formatFor(metric, value)
    local mod = HB.modules and HB.modules[metric]
    if mod then return HB:FormatMetric(mod, value) end
    for _, m in ipairs(HB:Metrics()) do
        if m.metric == metric then return HB:FormatMetric(m, value) end
    end
    return HB.FormatNumber(value or 0)
end

---------------------------------------------------------------------------
-- The profile card
---------------------------------------------------------------------------
function UI:CreateCard()
    if self.card then return self.card end

    local f = CreateFrame("Frame", "HearthbeatProfileCard", UIParent)
    f:SetSize(330, 250)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, sp(20))
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    f:Hide()
    if T.Stone then T.Stone(f) end
    if T.NineSlice then T.NineSlice(f, T.art and T.art.frame) end
    T.Border(f, C.border)
    if UISpecialFrames then table.insert(UISpecialFrames, "HearthbeatProfileCard") end

    local close = CreateFrame("Button", nil, f)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -sp(2), -sp(2))
    local x = T.Text(close, T.type.title, C.textDim, "CENTER")
    x:SetPoint("CENTER")
    x:SetText("x")
    close:SetScript("OnEnter", function() x:SetTextColor(unpack(C.text)) end)
    close:SetScript("OnLeave", function() x:SetTextColor(unpack(C.textDim)) end)
    close:SetScript("OnClick", function() f:Hide() end)

    f.who = T.Text(f, T.type.heading, C.gold or C.text)
    f.who:SetPoint("TOPLEFT", f, "TOPLEFT", sp(4), -sp(4))

    f.mark = verdictMark(f)
    f.mark:SetPoint("LEFT", f.who, "RIGHT", sp(2), 0)

    -- The line that has to be here. A shared profile is a claim.
    f.reported = T.Text(f, T.type.caption, C.textDim)
    f.reported:SetPoint("TOPLEFT", f.who, "BOTTOMLEFT", 0, -sp(1))
    f.reported:SetWidth(290)
    f.reported:SetWordWrap(true)
    f.reported:SetText("Reported by this player, not measured by you.")

    -- Rings, one per metric this client tracks.
    f.columns = {}
    local strip = CreateFrame("Frame", nil, f)
    strip:SetPoint("TOPLEFT", f.reported, "BOTTOMLEFT", 0, -sp(3))
    strip:SetPoint("RIGHT", f, "RIGHT", -sp(4), 0)
    strip:SetHeight(120)
    f.strip = strip

    f.footer = T.Text(f, T.type.caption, C.textFaint)
    f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", sp(4), sp(3))
    f.footer:SetWidth(290)
    f.footer:SetWordWrap(true)

    f.status = T.Text(f, T.type.small, C.textDim)
    f.status:SetPoint("BOTTOMLEFT", f.footer, "TOPLEFT", 0, sp(2))

    self.card = f
    return f
end

-- Build (or rebuild) one ring column per tracked metric.
local function layoutCardColumns(card)
    local metrics = HB:Metrics()
    for i, m in ipairs(metrics) do
        local col = card.columns[i]
        if not col then
            col = CreateFrame("Frame", nil, card.strip)
            col.ring = W.Ring(col, {
                color = m.color or T.accent(m.metric),
                size = 68, thickness = 9, caption = false,
                valueSize = T.type.body,
            })
            col.ring:SetPoint("TOP", col, "TOP", 0, 0)
            col.name = T.Text(col, T.type.caption, C.textDim, "CENTER")
            col.name:SetPoint("TOP", col.ring, "BOTTOM", 0, -sp(1))
            col.value = T.Text(col, T.type.small, C.text, "CENTER")
            col.value:SetPoint("TOP", col.name, "BOTTOM", 0, -sp(1))
            card.columns[i] = col
        end
        col.def = m
        col:Show()
    end
    for i = #metrics + 1, #card.columns do card.columns[i]:Hide() end

    local n = #metrics
    local w = card.strip:GetWidth() or 0
    if n == 0 or w <= 0 then return end
    local colW = math.min(104, w / n)
    local startX = (w - colW * n) / 2
    for i = 1, n do
        local col = card.columns[i]
        col:ClearAllPoints()
        col:SetPoint("TOPLEFT", card.strip, "TOPLEFT", startX + (i - 1) * colW, 0)
        col:SetSize(colW, 112)
    end
end

function UI:ShowCard(entry)
    if type(entry) ~= "table" then return end
    local card = self:CreateCard()
    card.entry = entry
    self:RefreshCard()
    card:Show()

    -- Ask the sender for the fuller version. The card already shows what the
    -- chat line carried, so an answer that never comes costs nothing.
    if entry.source == "line" and not entry.requested then
        entry.requested = true
        Share.Comms:RequestProfile(entry.sender, HB:TodayKey())
    end
end

function UI:RefreshCard()
    local card = self.card
    if not card or not card.entry then return end
    local entry = card.entry
    local claim = entry.claim or {}

    card.who:SetText(entry.name or entry.sender or "?")
    card.mark:SetVerdict(entry.verdict)
    layoutCardColumns(card)

    for _, col in ipairs(card.columns) do
        if col:IsShown() and col.def then
            local value, goal = claimValue(claim, col.def.metric)
            local f = fraction(value, goal)
            col.ring:SetProgress(f)
            col.ring:SetCenter(value and string.format("%d%%", math.floor(f * 100 + 0.0001)) or "-", nil)
            col.name:SetText(col.def.title or col.def.metric)
            if value then
                col.value:SetText(formatFor(col.def.metric, value))
            else
                col.value:SetText("not shared")
            end
        end
    end

    local bits = {}
    local rings = claim.rings
    if rings and (rings.total or 0) > 0 then
        table.insert(bits, string.format("%d of %d rings closed", rings.closed or 0, rings.total))
    end
    if (claim.streak or 0) > 0 then
        table.insert(bits, string.format("%d day streak", claim.streak))
    end
    if entry.source == "line" and not entry.gotDetail then
        table.insert(bits, "summary only")
    end
    card.status:SetText(table.concat(bits, "  -  "))

    local label = entry.verdict and Plausible.LABEL[entry.verdict.verdict]
    if label then
        local colour = VERDICT_COLOUR[entry.verdict.verdict] or C.textFaint
        card.footer:SetTextColor(unpack(colour))
        card.footer:SetText(label .. ". " .. Plausible.DISCLAIMER)
    else
        card.footer:SetTextColor(unpack(C.textFaint))
        card.footer:SetText(Plausible.DISCLAIMER)
    end
end

---------------------------------------------------------------------------
-- The Friends page
---------------------------------------------------------------------------
local ROW_H = 30

local function buildRow(parent)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H)
    row:EnableMouse(true)

    row.name = T.Text(row, T.type.body, C.text)
    row.name:SetPoint("LEFT", row, "LEFT", sp(1), 0)
    row.name:SetWidth(120)

    row.mark = verdictMark(row)
    row.mark:SetPoint("LEFT", row.name, "RIGHT", 0, 0)

    row.bars = {}
    row.detail = T.Text(row, T.type.caption, C.textDim, "RIGHT")
    row.detail:SetPoint("RIGHT", row, "RIGHT", -sp(1), 0)
    row.detail:SetWidth(96)
    return row
end

-- One slim bar per metric, so a row reads like a row of rings without the
-- cost of drawing twelve of them.
local function layoutRowBars(row, metrics)
    for i, m in ipairs(metrics) do
        local bar = row.bars[i]
        if not bar then
            bar = W.ProgressBar(row, m.color or T.accent(m.metric), 8)
            bar:SetDoneColor(C.good)
            row.bars[i] = bar
        end
        bar.def = m
        bar:Show()
    end
    for i = #metrics + 1, #row.bars do row.bars[i]:Hide() end

    local left, right = 128, 104
    local w = (row:GetWidth() or 0) - left - right
    local n = #metrics
    if n == 0 or w <= 20 then return end
    local each = (w - sp(2) * (n - 1)) / n
    for i = 1, n do
        local bar = row.bars[i]
        bar:ClearAllPoints()
        bar:SetPoint("LEFT", row, "LEFT", left + (i - 1) * (each + sp(2)), 0)
        bar:SetWidth(math.max(10, each))
    end
end

function def:CreatePage(parent)
    local page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)

    local title = T.Text(page, T.type.heading, C.gold or C.text)
    title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    title:SetText("Friends")

    -- Refresh asks other people's clients for their rings. It is a different
    -- kind of action from the two Share buttons - those put *our* numbers
    -- out, this pulls *theirs* in - so it sits apart from them rather than
    -- reading as a third item in one undifferentiated row.
    local refresh = W.Button(page, "Refresh", function()
        local ok, info = Share:Refresh()
        if not ok then
            HB:Print("just asked - try again in " .. tostring(info) .. "s.")
        elseif info == 0 then
            -- Nothing could be asked. Saying so matters more than it looks:
            -- a button that silently does nothing reads as a broken button,
            -- which is exactly how this was reported from a live client.
            if not Share.Comms.addonChannelOpen then
                HB:Print("this realm does not allow add-on messages, so rings "
                    .. "cannot be collected. Sharing to chat still works.")
            else
                HB:Print("nobody to ask - join a guild or a group first.")
            end
        else
            HB:Print("asked your guild and group - replies appear as they arrive.")
        end
    end, 74, 22)
    refresh:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, 0)

    -- Sharing happens from a button, which is a hardware event, so SAY works
    -- here as well as GUILD and PARTY.
    --
    -- The two of these are one group, tight together and set well clear of
    -- Refresh, and both read as a whole action: "Share to party" on its own
    -- was just a stray preposition.
    local shareGuild = W.Button(page, "Share to guild", function()
        Share:ShareTo("guild")
    end, 104, 22)
    shareGuild:SetPoint("RIGHT", refresh, "LEFT", -sp(6), 0)

    local shareParty = W.Button(page, "Share to party", function()
        Share:ShareTo("party")
    end, 104, 22)
    shareParty:SetPoint("RIGHT", shareGuild, "LEFT", -sp(1), 0)

    ---------------------------------------------------------------------
    -- The honest framing, stated once at the top where it belongs.
    ---------------------------------------------------------------------
    local note = W.Card(page)
    note:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -sp(3))
    note:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    note:SetHeight(50)

    local noteText = T.Text(note, T.type.small, C.textDim)
    noteText:SetPoint("TOPLEFT", note, "TOPLEFT", sp(3), -sp(3))
    noteText:SetPoint("RIGHT", note, "RIGHT", -sp(3), 0)
    noteText:SetWordWrap(true)
    noteText:SetJustifyV("TOP")
    noteText:SetText("What your guild and group have shared. Hearthbeat runs on each "
        .. "player's own machine, so these are claims, like a linked profession - "
        .. "take them in the spirit they were sent.")

    ---------------------------------------------------------------------
    -- Rows
    ---------------------------------------------------------------------
    local list = W.Card(page)
    list:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -sp(3))
    list:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)

    local header = T.Text(list, T.type.title, C.text)
    header:SetPoint("TOPLEFT", list, "TOPLEFT", sp(4), -sp(3))
    header:SetText("Today")

    local count = T.Text(list, T.type.small, C.textFaint, "RIGHT")
    count:SetPoint("TOPRIGHT", list, "TOPRIGHT", -sp(4), -sp(3))

    local empty = T.Text(list, T.type.body, C.textDim, "CENTER")
    empty:SetPoint("CENTER", list, "CENTER", 0, 0)
    empty:SetWidth(340)
    empty:SetWordWrap(true)
    empty:SetText("Nobody has shared yet.\n\nPress Refresh to ask your guild and group, "
        .. "or share your own rings so they can compare back.")

    local rows = {}
    local MAX_ROWS = 12

    function page:Refresh()
        if not self:IsShown() then return end
        local metrics = HB:Metrics()
        local peers = Share:PeerList()

        -- Your own row first, and it is the only one measured rather than
        -- reported, so it is labelled.
        local entries = {}
        local mine = Share:MyClaim()
        if mine then
            table.insert(entries, {
                name = HB:CharLabel(),
                claim = mine,
                you = true,
            })
        end
        for _, p in ipairs(peers) do table.insert(entries, p) end

        local shown = math.min(#entries, MAX_ROWS)
        empty:SetShown(#peers == 0)

        for i = 1, shown do
            local row = rows[i]
            if not row then
                row = buildRow(list)
                rows[i] = row
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", list, "TOPLEFT", sp(4), -sp(3) - sp(6) - (i - 1) * ROW_H)
            row:SetPoint("RIGHT", list, "RIGHT", -sp(4), 0)
            row:Show()

            local e = entries[i]
            local claim = e.claim or {}
            row.name:SetText(e.you and (e.name .. "  (you)") or (e.name or "?"))
            row.name:SetTextColor(unpack(e.you and (C.gold or C.text) or C.text))
            row.mark:SetVerdict(e.you and nil or e.verdict)

            layoutRowBars(row, metrics)
            for _, bar in ipairs(row.bars) do
                if bar:IsShown() and bar.def then
                    local value, goal = claimValue(claim, bar.def.metric)
                    bar:SetProgress(fraction(value, goal))
                end
            end

            local rings = claim.rings
            local bits = {}
            if rings and (rings.total or 0) > 0 then
                table.insert(bits, string.format("%d/%d", rings.closed or 0, rings.total))
            end
            if (claim.streak or 0) > 0 then
                table.insert(bits, claim.streak .. "d")
            end
            row.detail:SetText(table.concat(bits, "  "))
        end
        for i = shown + 1, #rows do rows[i]:Hide() end

        if #peers > 0 then
            count:SetText(#peers == 1 and "1 shared" or (#peers .. " shared"))
        else
            count:SetText("")
        end
        if #entries > MAX_ROWS then
            count:SetText(count:GetText() .. "  (showing " .. MAX_ROWS .. ")")
        end
    end

    page:SetScript("OnShow", function(self) self:Refresh() end)
    for _, evt in ipairs({ "SHARE_PEER", "SHARE_REFRESH", "STEPS_UPDATED",
                           "SLEEP_UPDATED", "FOOD_UPDATED", "DAY_CHANGED",
                           "GOAL_CHANGED", "GOAL_MET", "SETTINGS_CHANGED" }) do
        HB:On(evt, function() page:Refresh() end)
    end
    return page
end

---------------------------------------------------------------------------
-- Keep an open card in step with a reply that arrives after it opened.
---------------------------------------------------------------------------
HB:On("SHARE_PEER", function(entry)
    local card = UI.card
    if not card or not card:IsShown() or not card.entry then return end
    if entry and entry.key and card.entry.key == entry.key then
        card.entry = entry
        entry.gotDetail = true
        UI:RefreshCard()
    elseif entry and card.entry.sender
        and Share.Comms.NormaliseName(card.entry.sender) == entry.key then
        -- The card was opened from a chat line (no peer key yet) and the
        -- fuller profile has just arrived from the same player.
        entry.gotDetail = true
        card.entry = entry
        UI:RefreshCard()
    end
end)

return UI
