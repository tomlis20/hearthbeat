-- Loads the whole add-on against a mock client and drives it: boot, walk,
-- eat, sleep, open every page, run every slash command. Catches the runtime
-- mistakes a syntax check cannot - a missing global, a bad method, a page
-- that errors while laying out.
--
--   lua5.1 Tests/integration.lua       (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"
package.path = root .. "Tests/?.lua;" .. package.path

io.stdout:setvbuf("no")

local mock = require("mock_wow")
mock.install(_G)

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-34s got %-14s want %s",
            name, tostring(got), tostring(want)))
    end
end
local function ok(name, cond, detail)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-34s %s", name, tostring(detail or "")))
    end
end
local function try(name, fn)
    local good, err = pcall(fn)
    if good then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-34s %s", name, tostring(err)))
    end
end

---------------------------------------------------------------------------
print("== load ==")
local HB, files = mock.load(root)
-- A count would break every time a module is added, so assert the floor.
ok("every .toc file loaded", #files >= 21, #files .. " files")
is("namespace exported", _G.Hearthbeat, HB)

print("== boot ==")
try("ADDON_LOADED", function() mock.fire("ADDON_LOADED", "Hearthbeat") end)
ok("db created", HB.db ~= nil)
try("PLAYER_LOGIN", function() mock.fire("PLAYER_LOGIN") end)
ok("character created", HB.char ~= nil)
is("character label", HB:CharLabel(), "Bybsie")

print("== modules ==")
ok("the core modules are registered", (function()
    for _, id in ipairs({ "summary", "steps", "sleep", "food" }) do
        if not HB:GetModule(id) then return false end
    end
    return true
end)())
ok("metrics are tracked", #HB:Metrics() >= 3, #HB:Metrics())
local ids = {}
for _, m in ipairs(HB.moduleList) do table.insert(ids, m.id) end
is("sidebar order", table.concat({ ids[1], ids[2], ids[3], ids[4] }, ","),
   "summary,steps,sleep,food")

print("== goal defaults ==")
is("step goal", HB:GetGoal("steps"), 10000)
is("sleep goal", HB:GetGoal("sleep"), 8 * 3600)
is("meal goal", HB:GetGoal("meals"), 3)

print("== badge ==")
ok("badge built", HB.Badge.frame ~= nil)
is("one tile per metric", #HB.Badge.frame.tiles, 3)
try("badge tooltip", function()
    HB.Badge.frame.__scripts.OnEnter(HB.Badge.frame)
end)
ok("tooltip wrote lines", #mock.tooltipLines > 0, #mock.tooltipLines)

print("== walking counts steps ==")
local before = HB:GetToday().steps or 0
mock.state.speed = 7          -- running
mock.tick(0.1, 100)           -- ten seconds
local after = HB:GetToday().steps or 0
ok("steps went up", after > before, before .. " -> " .. after)
ok("about 3 steps a second", after > 20 and after < 45, after)
ok("distance recorded", (HB:GetToday().dist or 0) > 0)
mock.state.speed = 0

print("== mounted does not count ==")
mock.state.mounted = true
mock.state.speed = 14
local m0 = HB:GetToday().steps
mock.tick(0.1, 50)
is("no steps while mounted", HB:GetToday().steps, m0)
mock.state.mounted, mock.state.speed = false, 0

print("== eating ==")
local Food = HB:GetModule("food")
-- Click food in a bag, then let the game confirm with the Food aura.
try("candidate from bag", function() Food:Candidate(2287, "Haunch of Meat") end)
ok("candidate held", Food.candidate ~= nil)
mock.state.auras = { { name = "Food", spellId = 433, applications = 1 } }
try("aura confirms", function() mock.fire("UNIT_AURA", "player") end)
is("one meal logged", Food:GetToday().meals, 1)
is("favourite", Food:GetToday().favourite, "Haunch of Meat")
ok("eating state on", Food.eating == true)
mock.tick(1, 5)
ok("time eating recorded", (Food:GetToday().eatSecs or 0) > 0)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")
ok("eating state off", Food.eating == false)

print("== an unconfirmed click is not a meal ==")
try("candidate dropped", function() Food:Candidate(1114, "Pumpkin Pie") end)
mock.state.auras = {}
-- No aura, no cast: nothing should be committed.
is("still one meal", Food:GetToday().meals, 1)
Food.candidate = nil

print("== drinks are counted apart from meals ==")
Food:Candidate(1179, "Ice Cold Milk")
mock.state.auras = { { name = "Drink", spellId = 430 } }
mock.fire("UNIT_AURA", "player")
is("meals unchanged", Food:GetToday().meals, 1)
is("one drink", Food:GetToday().drinks, 1)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")

print("== non-food is ignored ==")
Food:Candidate(6948, "Hearthstone")
is("hearthstone is not food", Food.candidate, nil)

print("== an unrecognised item still counts (Tomasz\'s fish) ==")
-- A low-level fish the client reports under an unexpected subclass. The
-- gate must not reject it into nothing: the eating aura is what decides.
mock.items[6291] = { name = "Raw Brilliant Smallfish", class = 0, subclass = 8, sub = "Other" }
mock.items[787]  = { name = "Slitherskin Mackerel" }   -- nothing known at all
local fishBefore = Food:GetToday().meals
Food:Candidate(6291, "Raw Brilliant Smallfish")
ok("odd-subclass item is held", Food.candidate ~= nil)
mock.state.auras = { { name = "Food", spellId = 433 } }
mock.fire("UNIT_AURA", "player")
is("the fish counted", Food:GetToday().meals, fishBefore + 1)
is("and it was named", Food:GetToday().favourite ~= nil, true)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")

-- And an item the client knows nothing about at all.
local blankBefore = Food:GetToday().meals
Food:Candidate(787, "Slitherskin Mackerel")
ok("unknown-class item is held", Food.candidate ~= nil)
mock.state.auras = { { name = "Food", spellId = 433 } }
mock.fire("UNIT_AURA", "player")
is("it counted too", Food:GetToday().meals, blankBefore + 1)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")

print("== one mouthful is not counted twice ==")
-- The cast, the added aura and the aura scan all confirm the same eat.
local dupBefore = Food:GetToday().meals
Food:Candidate(2287, "Haunch of Meat")
mock.state.auras = { { name = "Food", spellId = 433 } }
mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 433)
mock.fire("UNIT_AURA", "player")
mock.fire("UNIT_AURA", "player")
is("counted once", Food:GetToday().meals, dupBefore + 1)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")

print("== a confirmed eat with nothing clicked still counts ==")
local blindBefore = Food:GetToday().meals
Food.candidate = nil
mock.state.auras = { { name = "Food", spellId = 433 } }
mock.fire("UNIT_AURA", "player")
is("counted anyway", Food:GetToday().meals, blindBefore + 1)
mock.state.auras = {}
mock.fire("UNIT_AURA", "player")

print("== diet breakdown ==")
local rows, total = Food:Breakdown(HB:TodayKey())
ok("items logged", total >= 2, total)
local groups = {}
for _, r in ipairs(rows) do groups[r.id] = r.count end
ok("meat counted", (groups.meat or 0) >= 1, groups.meat)
ok("drink counted", (groups.drink or 0) >= 1, groups.drink)

print("== sleep ==")
local Sleep = HB:GetModule("sleep")
mock.state.resting = true
try("refresh state", function() Sleep:RefreshState() end)
ok("resting cached", Sleep.cache.resting == true)
try("mark logout", function() Sleep:MarkLogout() end)
ok("logout noted", HB.char.pendingSleep ~= nil)
-- Rewind the note by eight hours and come back.
HB.char.pendingSleep.out = HB.char.pendingSleep.out - 8 * 3600
HB.char.pendingSleep.outSrv = HB.char.pendingSleep.outSrv - 8 * 3600
try("resolve login", function() Sleep:ResolveLogin() end)
is("verdict", Sleep.lastVerdict, "slept")
local slept = Sleep:GetToday().sleep
ok("eight hours banked", slept >= 8 * 3600 - 5 and slept <= 8 * 3600 + 5, slept)
is("note cleared", HB.char.pendingSleep, nil)

print("== logging out awake is not sleep ==")
mock.state.resting = false
Sleep:RefreshState()
Sleep:MarkLogout()
HB.char.pendingSleep.out = HB.char.pendingSleep.out - 3 * 3600
HB.char.pendingSleep.outSrv = HB.char.pendingSleep.outSrv - 3 * 3600
local sleptBefore = Sleep:GetToday().sleep
Sleep:ResolveLogin()
is("verdict awake", Sleep.lastVerdict, "awake")
is("nothing added", Sleep:GetToday().sleep, sleptBefore)

print("== sleeping bag is detected by its aura ==")
mock.state.resting = false
mock.state.auras = { { name = "Well-Rested", spellId = 429959, applications = 2 } }
Sleep:RefreshState()
ok("bedroll seen", Sleep.cache.bed == true)
ok("counts as restful", Sleep.cache.resting == true)
mock.state.auras = {}
Sleep:RefreshState()

print("== standing at an innkeeper is not a bedroll ==")
-- A player reported sleep ticking up just from standing at an innkeeper:
-- the city/inn rested buff on this client is named "Well Rested", which
-- used to be a plain substring match in BED_WORDS and so was indistin-
-- guishable from the sleeping bag's own aura.
mock.state.resting = true
mock.state.auras = { { name = "Well Rested", applications = 1 } }
Sleep:RefreshState()
ok("not read as a bedroll", Sleep.cache.bed == false)
ok("still just resting", Sleep.cache.resting == true)
mock.state.auras = {}

print("== sitting at a campfire is not a bedroll ==")
-- Same report: sitting at a campfire (not resting, not in a bag) also
-- ticked sleep up, because any buff whose name happened to contain
-- "camp" used to match too.
mock.state.resting = false
mock.state.auras = { { name = "Campfire's Warmth", applications = 1 } }
Sleep:RefreshState()
ok("not read as a bedroll", Sleep.cache.bed == false)
ok("not read as resting either", Sleep.cache.resting == false)
mock.state.auras = {}
Sleep:RefreshState()

print("== a bedroll named plainly is still found without the spell id ==")
-- The spell id is a guess from a fan guide; the name fallback has to keep
-- working for a bedroll item that does not use it.
mock.state.resting = false
mock.state.auras = { { name = "Traveler's Bedroll", applications = 1 } }
Sleep:RefreshState()
ok("bedroll seen by name alone", Sleep.cache.bed == true)
mock.state.auras = {}
Sleep:RefreshState()

print("== settings no longer overflows the window ==")
-- A player reported the Settings page spilling past the bottom of the
-- window - Window size and Reset positions painting onto the game world
-- behind it. W.ScrollPanel (UI/Widgets.lua) is the fix: content that does
-- not fit clips instead of spilling, and the mouse wheel reaches the rest.
-- The mock cannot lay frames out for real, so this drives the panel's
-- clamp math directly rather than through pixel measurement.
do
    local outer, inner = HB.Widgets.ScrollPanel(UIParent)
    outer:SetHeight(300)
    ok("starts unscrolled", inner.scrollY == 0)

    -- The first version anchored the inner frame by its top corners only,
    -- so it had no height at all and the clipping parent had nothing to
    -- show: Settings came up completely blank in game while every test
    -- here still passed. A scroll child must always carry a real height,
    -- so both of these assert the height it actually carries - asserting
    -- merely that it has one passes against the bug, because a mock frame
    -- defaults to 100px where a real one would be zero.
    inner:SetContentHeight(0)
    is("scroll child fills the viewport when content is shorter",
       inner:GetHeight(), 300)

    inner:SetContentHeight(200)
    is("content fits: nothing to scroll", inner.scrollY, 0)

    inner:SetContentHeight(500)
    is("still unscrolled until the wheel moves it", inner.scrollY, 0)
    is("scroll child grows to hold the content", inner:GetHeight(), 500)

    local wheel = outer:GetScript("OnMouseWheel")
    wheel(outer, -1)  -- one notch down
    is("one notch down", inner.scrollY, 40)
    wheel(outer, -10) -- far past the bottom
    is("clamped at the real overflow (500-300)", inner.scrollY, 200)
    wheel(outer, 1)   -- one notch up
    is("one notch up", inner.scrollY, 160)
    wheel(outer, 100) -- far past the top
    is("clamped at the top", inner.scrollY, 0)

    -- Shrinking the window back below the content's height must not
    -- strand the scroll position past the new overflow.
    inner.scrollY = 200
    outer:SetHeight(450) -- overflow now only 50
    local resize = outer:GetScript("OnSizeChanged")
    resize(outer, 0, 450)
    is("window resize reclamps the scroll", inner.scrollY, 50)
end

print("== settings page still builds and shows without overflow wiring errors ==")
try("show settings", function() HB.Dashboard:Show("settings") end)
ok("settings page returned something showable", HB.Dashboard.frame.pages.settings ~= nil)

print("== goals and toast ==")
HB:SetGoal("steps", 10)       -- already passed, so it should fire
local fired = {}
HB:On("GOAL_MET", function(def) table.insert(fired, def.id) end)
try("check goals", function() HB:CheckGoals() end)
is("step goal fired", fired[1], "steps")
try("toast shown", function() ok("toast frame", HB.Toast.frame ~= nil) end)
local again = #fired
HB:CheckGoals()
is("fires only once a day", #fired, again)

print("== day score ==")
local closed, totalRings = HB:DayScore(HB:TodayKey())
is("rings counted", totalRings, 3)
ok("at least one closed", closed >= 1, closed)

print("== dashboard: every page builds and refreshes ==")
try("open dashboard", function() HB:ToggleDashboard() end)
ok("window exists", HB.Dashboard.frame ~= nil)
-- The native framing must actually be applied, not quietly fall back to
-- the flat look - a silent fallback would look fine in tests and wrong in
-- game.
ok("window uses the game's metal frame", HB.Dashboard.frame.__nineSliced == true)
ok("window has a title bar", HB.Dashboard.frame.titleBar ~= nil)

-- The title band and the content below it are positioned by two separate
-- expressions, and when they disagreed the page heading printed straight
-- over the window title in game. This is pure arithmetic, so it can be
-- checked here even though nothing renders.
local L = HB.DashboardLayout
ok("layout geometry is published", L ~= nil)
ok("content starts below the title band",
   L.contentTop >= L.bandTop + L.bandHeight,
   "band ends " .. (L.bandTop + L.bandHeight) .. ", content starts " .. L.contentTop)
-- The band sits inside the window, below the frame's border art, rather
-- than straddling it: drawn above that line it paints over the frame's
-- own edge and reads as stuck on rather than part of the window.
ok("title band sits inside the frame, not on its border",
   L.bandTop >= L.frameInset, "band top " .. L.bandTop .. ", inset " .. L.frameInset)
-- The band has to be taller than the close button or the button fills it
-- edge to edge with no margin, which is what left it hanging off the
-- strip. UIPanelCloseButton is 24x24.
-- The band has to clear the button by a real margin, not a tight fit:
-- the template close button looked contained by this same arithmetic
-- twice and still drew past its own box in game (its atlas art ignores
-- the frame it is pinned to), which is why the button is now drawn from
-- scratch instead of inherited - see UI/Dashboard.lua. 20px of margin is
-- the only way left to be sure after that.
ok("title band clears the close button by a real margin",
   L.bandHeight >= L.closeH + 20,
   "band " .. L.bandHeight .. ", button " .. L.closeH)
-- The content starts far enough down that the title bar is a title bar.
ok("content is pushed clear of the title bar",
   L.contentTop >= 60, "content starts at " .. L.contentTop)

-- The content pane's own gap from the frame, once the border art (which
-- the gap has to clear first) is accounted for, must equal the visible
-- gap between the sidebar and content - the same void, even on every
-- side that isn't shared with the sidebar. The right/bottom gap used to
-- be sized as if there were no border to clear, so it landed almost on
-- top of the border art rather than past it with a real gap.
is("content's gap from the frame matches the sidebar's gap from content",
   L.contentEdgeGap - L.frameInset, L.sidebarContentGap)

-- The window drags from anywhere that is not a control, not just from
-- the title bar: the big empty content area is the obvious place to
-- grab it and used not to work.
ok("the window itself is a drag handle",
   HB.Dashboard.frame:GetScript("OnDragStart") ~= nil)
ok("the title bar is a drag handle",
   HB.Dashboard.frame.titleBar:GetScript("OnDragStart") ~= nil)
-- The rings must draw as a Cooldown swipe, not fall back to the sprite
-- ring whose composited anti-aliased edges rippled visibly in game. Test
-- the widget directly: reaching into the page's internals made this pass
-- vacuously when the structure did not match.
local probe = HB.Widgets.Ring(HB.Dashboard.frame, { size = 96, thickness = 10 })
ok("ring uses a swipe", probe.arc ~= nil)
ok("ring lays down no sprites", #probe.segments == 0)
probe:SetProgress(0.47)
ok("swipe is frozen at a fraction", probe.arc and probe.arc:IsPaused() == true)
ok("swipe uses the ring art", probe.arc and probe.arc.__swipe ~= nil)
ok("swipe is tinted", probe.arc and probe.arc.__swipeColor ~= nil)
-- The badge deliberately does NOT take the window's metal frame: the
-- corner art has a natural size far bigger than the badge, so it sprouted
-- outside it in game.
ok("badge does not take panel art", HB.Badge.frame and not HB.Badge.frame.__nineSliced)
for _, id in ipairs({ "summary", "steps", "sleep", "food", "settings" }) do
    try("page " .. id, function()
        HB:OpenDashboard(id)
        local page = HB.Dashboard.frame.pages[id]
        if not page then error("page not created") end
        if page.Refresh then page:Refresh() end
    end)
end
try("resize reflows", function()
    HB.Dashboard.frame:SetSize(1000, 700)
    HB:OpenDashboard("summary")
    HB.Dashboard.frame:SetSize(700, 530)   -- the smallest the window can go
end)
try("close dashboard", function() HB:ToggleDashboard() end)

print("== slash commands ==")
local cmds = {
    "", "goal 8000", "today", "sleep", "food", "auras", "bedspell 12345",
    "bedspell", "badge", "badge", "lock", "lock", "reset", "nonsense",
}
for _, c in ipairs(cmds) do
    try("/hb " .. (c == "" and "(bare)" or c), function()
        _G.SlashCmdList.HEARTHBEAT(c)
    end)
end
is("goal was set", HB:GetGoal("steps"), 8000)

print("== day rollover ==")
try("day changed", function() HB:Fire("DAY_CHANGED", HB:TodayKey(), "2026-12-17") end)

print("== history over empty days ==")
try("90 day summary", function()
    for _, m in ipairs(HB:Metrics()) do
        HB:Summarise(m.metric, 90, HB:GetGoal(m.metric))
    end
end)

print("== nothing leaked into _G ==")
local allowed = {
    Hearthbeat = true, HearthbeatDB = true, HearthbeatBadge = true,
    HearthbeatDashboard = true, HearthbeatToast = true,
    SLASH_HEARTHBEAT1 = true, SLASH_HEARTHBEAT2 = true,
    Hearthbeat_OnCompartmentClick = true,
}
local leaked = {}
for _, key in ipairs({ "Steps", "Sleep", "Food", "Summary", "Theme", "Widgets",
                       "Badge", "Dashboard", "Toast", "Ring", "HB", "T", "W", "C" }) do
    if _G[key] ~= nil and not allowed[key] then table.insert(leaked, key) end
end
is("no stray globals", table.concat(leaked, ","), "")

-- Informational: widget keys the add-on read that the mock does not
-- implement. Real widgets return nil for these too, so it is only a hint.
local unknown = {}
for k in pairs(mock.unknown) do table.insert(unknown, k) end
table.sort(unknown)
if #unknown > 0 and os.getenv("HB_VERBOSE") then
    print()
    print("mock gaps (" .. #unknown .. "): " .. table.concat(unknown, ", "))
end

print()
print(string.format("%d passed, %d failed", pass, fail))
if fail > 0 then
    print()
    print("last chat lines:")
    for i = math.max(1, #mock.chat - 8), #mock.chat do
        print("  " .. tostring(mock.chat[i]))
    end
end
os.exit(fail == 0 and 0 or 1)
