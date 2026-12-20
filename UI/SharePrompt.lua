-- Hearthbeat share prompt: the card that asks whether you want to show
-- someone, put in front of the player at the one moment the answer is
-- obviously yes - the moment every ring closes. Sharing already works from
-- /hb share, but a slash command is something you have to remember, and a
-- chat line is the only way this add-on ever reaches anyone who has not
-- heard of it, so the offer has to come to the player rather than wait.
--
-- It asks. It never sends. Guild and Party put a line in chat only from
-- their own click, and nothing in here is reachable from the event handler
-- that opened the card. The README's promise that nothing is ever broadcast
-- automatically has to stay true of the one feature most tempted to break
-- it: a prompt that shared on appearing would be a prompt that shares when
-- you alt-tab away, which is exactly the thing that promise rules out.

local _, HB = ...
local T = HB.Theme
local W = HB.Widgets
local C = T.colors
local sp = T.space

-- Same shape as the toast's fade, with a hold long enough to read three
-- buttons and decide between them rather than long enough to be a fixture.
local FADE_IN, HOLD, FADE_OUT = 0.25, 15, 0.6

local ICON = 26
local BTN_W, BTN_H, DISMISS_W = 60, 22, 68

local Prompt = {}
HB.SharePrompt = Prompt

---------------------------------------------------------------------------
-- The card
---------------------------------------------------------------------------

local function build()
    if Prompt.frame then return Prompt.frame end
    local f = CreateFrame("Frame", "HearthbeatSharePrompt", UIParent)
    f:SetSize(272, 88)
    f:SetFrameStrata("DIALOG")
    -- Clear of the toast, which owns TOP at -sp(30) and stands 52 tall. The
    -- two always land together on a perfect day - the toast congratulates,
    -- this follows it - and one drawn over the other reads as a single
    -- broken card rather than as two.
    f:SetPoint("TOP", UIParent, "TOP", 0, -sp(48))
    f:SetAlpha(0)
    f:Hide()
    -- The body eats its own clicks. Without this a card sitting under the
    -- cursor passes a miss on "Not now" straight through to the world
    -- behind it, and reaching for a button targets a mob instead.
    f:EnableMouse(true)
    T.Fill(f, C.bg)
    T.Border(f, C.border)
    if UISpecialFrames then table.insert(UISpecialFrames, "HearthbeatSharePrompt") end

    f.icon = T.Icon(f, "Interface\\Icons\\INV_Misc_GroupLooking", ICON)
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", sp(3), -sp(3))

    f.title = T.Text(f, T.type.title, C.good)
    f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", sp(3), -1)
    f.title:SetText("A perfect day")

    f.sub = T.Text(f, T.type.small, C.textDim)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -sp(1))

    -- The two destinations are one group on the right; refusing is a
    -- different kind of answer and sits apart from them, on the far side,
    -- so a hurried click never lands on the wrong sort of button.
    f.party = W.Button(f, "Party", function() Prompt:Send("party") end, BTN_W, BTN_H)
    f.party:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -sp(3), sp(3))

    f.guild = W.Button(f, "Guild", function() Prompt:Send("guild") end, BTN_W, BTN_H)
    f.guild:SetPoint("RIGHT", f.party, "LEFT", -sp(1), 0)

    f.dismiss = W.Button(f, "Not now", function() Prompt:Dismiss() end, DISMISS_W, BTN_H)
    f.dismiss:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", sp(3), sp(3))

    -- Escape closes it through UISpecialFrames, which hides the frame
    -- without going near our own buttons. Stopping the fade here rather
    -- than only in Dismiss means no timer is ever left running against a
    -- card that is already gone.
    f:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)

    Prompt.frame = f
    return f
end

-- The card has two widths to satisfy, and neither one wins outright: a
-- streak line is as long as the streak, and the buttons need what they
-- need. Taking the wider of the two keeps a long subtitle off the edge
-- without ever letting the three buttons crowd each other.
local function fit(f)
    local text = sp(3) + ICON + sp(3)
        + math.max(f.title:GetStringWidth() or 0, f.sub:GetStringWidth() or 0)
        + sp(3)
    local buttons = sp(3) + DISMISS_W + sp(3) + BTN_W + sp(1) + BTN_W + sp(3)
    f:SetWidth(math.max(240, math.ceil(text), buttons))
end

local function present(sub)
    local f = build()
    f.sub:SetText(sub or "")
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
            -- Hide clears the handler through OnHide above, so the card
            -- never has to be told twice to stop.
            if p >= 1 then self:Hide() end
        end
    end)
end

function Prompt:Dismiss()
    local f = self.frame
    if not f then return end
    f:SetScript("OnUpdate", nil)
    f:Hide()
end

-- The only two calls in the add-on that put a line in chat without a slash
-- command, and both of them run from a click. The click is both things at
-- once: the hardware event the client demands before SAY-class output, and
-- the player's answer to the question the card asked.
function Prompt:Send(where)
    local Share = HB.Share
    if Share and type(Share.ShareTo) == "function" then
        Share:ShareTo(where)
    end
    self:Dismiss()
end

-- The streak is the better line whenever there is one: "4 perfect days
-- running" is the thing actually worth showing someone, where a ring count
-- only ever describes today.
local function subtitle(count, streak)
    if (streak or 0) > 1 then
        return streak .. " perfect days running. Show someone?"
    end
    return (count or 0) .. " rings closed today. Show someone?"
end

function Prompt:Ask(count)
    local Share = HB.Share
    local streak = 0
    if Share and type(Share.PerfectStreak) == "function" then
        streak = Share:PerfectStreak() or 0
    end
    present(subtitle(count, streak))
end

---------------------------------------------------------------------------
-- When to ask
--
-- Four reasons not to, and every one of them is a decision the player has
-- already made somewhere else: the Share files can be absent entirely,
-- sharing can be switched off, alerts can be switched off (this is an alert,
-- and a louder one than the toast), or the prompt alone can be unwanted by
-- someone who still shares by hand. `sharePrompt` is read as nil-means-on,
-- which is why it needs no entry in Core/Data.lua's defaults - the same lazy
-- defaulting Share uses for its own settings table.
---------------------------------------------------------------------------
local function shouldAsk()
    local Share = HB.Share
    if not Share or type(Share.ShareTo) ~= "function" then return false end
    if type(Share.IsSharingEnabled) == "function" and not Share.IsSharingEnabled() then
        return false
    end
    local s = HB.db and HB.db.settings
    if s then
        if s.alerts == false then return false end
        if s.sharePrompt == false then return false end
    end
    return true
end

---------------------------------------------------------------------------
-- Wiring
--
-- ALL_GOALS_MET already fires once a day, but the flag behind it is
-- `day.met.all`, which belongs to the goal alerts and is set for their
-- reasons, not ours. A flag of our own on the same day record means anything
-- that replays the event - a goal lowered and re-crossed, a future caller of
-- Fire, a metric added mid-day - still only ever produces one ask. Twice in
-- a day is where a well-meant offer turns into nagging, and it has to live
-- in the day record because that is the only thing here that survives a
-- reload mid-celebration.
---------------------------------------------------------------------------
HB:On("ALL_GOALS_MET", function(count)
    if not shouldAsk() then return end
    local day = HB:GetDay(HB:TodayKey(), true)
    if not day or day.sharePrompted then return end
    day.sharePrompted = true
    Prompt:Ask(count)
end)

return Prompt
