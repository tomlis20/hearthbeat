-- Food module: the sensor.
--
-- Knowing *that* you ate is easy - the game applies an eating aura. Knowing
-- *what* you ate is the hard part, because the aura is just called "Food"
-- and says nothing about the item. There is no spell-to-item lookup in the
-- API, so the only way to get "Roasted Boar Meat" instead of "Food" is to
-- watch the item being used and wait for the game to confirm:
--
--   1. A hook on every route an item can be used by records a "candidate" -
--      the thing you just clicked - if it is Food & Drink.
--   2. The candidate is committed when the game confirms it, either by a
--      successful Food/Drink cast or by the eating aura appearing.
--   3. If no confirmation arrives, the candidate is dropped.
--
-- Step 3 is the point. Clicking food while moving, in combat, or already
-- full does nothing, and counting those would turn every interrupted snack
-- into a meal. Waiting for confirmation means the log matches what the
-- character actually swallowed.
--
-- Notes on this client (retail 12.1 API, Classic content), all of which bite
-- if ignored: the old globals GetItemInfo, UseItemByName, UseContainerItem
-- and GetContainerItemID are *removed*, not deprecated - the compatibility
-- shims are switched off - so only the C_Item / C_Container namespaces work.
-- The combat log is no longer readable by add-ons at all, which rules out
-- the usual SPELL_AURA_APPLIED approach. And vanilla uses one Food spell id
-- per food tier rather than a single generic one, so the whole set is listed
-- below.
--
-- Items are logged by name, not id: the name is what the diet breakdown
-- classifies and what the UI shows, so storing it skips every later lookup.

local _, HB = ...
local T = HB.Theme
local S = HB.SafeCall

-- FoodTypes.lua already filled HB.Food with the classifier.
local Food = HB.Food or {}
HB.Food = Food

Food.title = "Food"
Food.icon = "Interface\\Icons\\INV_Misc_Food_15"
Food.order = 30
Food.metric = "meals"
Food.unit = "meals"
Food.goalTitle = "Meal goal reached"
Food.defaultGoal = 3
Food.goalStep, Food.goalMin, Food.goalMax = 1, 1, 50
Food.Format = function(v) return HB.FormatNumber(v) end
Food.color = T.accent("food")

HB:RegisterModule("food", Food)

Food.CONFIRM_WINDOW = 4          -- seconds a candidate waits for confirmation
Food.MAX_ITEMS = 60              -- distinct item names kept per day

---------------------------------------------------------------------------
-- The eating auras. Vanilla has one spell id per food and drink tier, all
-- displaying as "Food" or "Drink", so matching needs the set rather than a
-- single id. Taken from this client's own spell data.
---------------------------------------------------------------------------
local FOOD_IDS = {
    433, 434, 435, 1127, 1129, 1131, 2639, 5004, 5005, 5006, 5007, 6410,
    7737, 10256, 10257, 18229, 18230, 18231, 18232, 18233, 18234, 22731,
    24005, 24707, 24800, 24869, 25660, 25695, 25700, 25702, 25886, 25888,
    26260, 26401, 26472, 26474, 28616, 29008, 29073,
}
local DRINK_IDS = {
    430, 431, 432, 1133, 1135, 1137, 10250, 22734, 24355, 25696, 26261,
    26402, 26473, 26475, 29007,
}

Food.EAT_SPELLS = {}
for _, id in ipairs(FOOD_IDS) do Food.EAT_SPELLS[id] = "food" end
for _, id in ipairs(DRINK_IDS) do Food.EAT_SPELLS[id] = "drink" end

-- Localised names of the generic auras, as a second way in.
Food.EAT_NAMES = { ["food"] = true, ["drink"] = true }

---------------------------------------------------------------------------
-- Item lookup
---------------------------------------------------------------------------

-- Classification uses GetItemInfoInstant: it reads local item data, so it
-- answers synchronously and never needs the GET_ITEM_INFO_RECEIVED dance.
-- It does not return a name, which is why the name is fetched separately.
local function itemClass(item)
    local get = C_Item and C_Item.GetItemInfoInstant
    if type(get) ~= "function" then return nil end
    local itemID, _, itemSubType, _, _, classID, subClassID = S(get, item)
    if not itemID then return nil end
    return { id = itemID, subType = itemSubType, classID = classID, subClassID = subClassID }
end

local CONSUMABLE = (Enum and Enum.ItemClass and Enum.ItemClass.Consumable) or 0
-- Note the spelling: the enum really is Fooddrink, with a lower-case d.
local FOOD_DRINK = (Enum and Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Fooddrink) or 5

-- Whether an item might be something you eat. The item class is a hint and
-- nothing more: this client reports some perfectly edible food - a
-- low-level fish, or anything not yet in the item cache - under another
-- subclass, or gives no class at all. Tomasz lost a fish that way.
--
-- So the only confident answer is "no": an item whose class we know and
-- which is not a consumable, like a Hearthstone or a weapon. Everything
-- else is a maybe, and the eating aura is what actually decides. Holding a
-- maybe costs nothing, because a candidate is only ever committed once the
-- game confirms you really ate.
local function couldBeFood(info)
    if not info then return "maybe" end          -- not cached, cannot tell
    if info.classID == CONSUMABLE and info.subClassID == FOOD_DRINK then return "yes" end
    local sub = tostring(info.subType or ""):lower()
    if sub:find("food", 1, true) or sub:find("drink", 1, true) then return "yes" end
    if info.classID == CONSUMABLE then return "maybe" end   -- odd subclass
    if info.classID == nil then return "maybe" end          -- class unknown
    return "no"
end

-- The display name. Cached item data is the normal case here, because the
-- item was just sitting in a bag being drawn; the async load is a backstop.
local function itemName(itemID)
    local get = C_Item and C_Item.GetItemInfo
    if type(get) == "function" then
        local name = S(get, itemID)
        if name then return name end
    end
    if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
        S(C_Item.RequestLoadItemDataByID, itemID)
    end
    return nil
end

---------------------------------------------------------------------------
-- Candidates
---------------------------------------------------------------------------

-- `item` may be an item id or a name. `knownName` short-circuits the lookup
-- when the caller already had it (the bag API hands over both at once).
function Food:Candidate(item, knownName)
    if not item then return end
    local info = itemClass(item)
    local chance = couldBeFood(info)
    if chance == "no" then return end
    local id = info and info.id
    local name = knownName or (id and itemName(id)) or (type(item) == "string" and item or nil)
    self.candidate = { id = id, name = name, at = (S(GetTime) or 0), sure = (chance == "yes") }
    HB:Debug("food candidate: " .. tostring(name or id) .. " (" .. chance .. ")")
    if self.watching then
        HB:Print(("watch: used %s id=%s class=%s/%s -> %s"):format(
            tostring(name or "?"), tostring(id),
            tostring(info and info.classID), tostring(info and info.subClassID), chance))
    end
end

local function freshCandidate(self)
    local c = self.candidate
    if not c then return nil end
    local nowT = S(GetTime) or 0
    if nowT - (c.at or 0) > Food.CONFIRM_WINDOW then
        self.candidate = nil
        return nil
    end
    return c
end

---------------------------------------------------------------------------
-- Committing
---------------------------------------------------------------------------
function Food:Commit(candidate, kind)
    if not candidate then return end
    local name = candidate.name
        or (candidate.id and itemName(candidate.id))
        or (kind == "drink" and "Unknown drink" or "Unknown food")

    local day = HB:GetDay(HB:TodayKey(), true)
    if not day then return end

    local group = Food.Classify(name)
    local drink = Food.IsDrink(group)

    day.foodLog = day.foodLog or {}
    if day.foodLog[name] == nil then
        local count = 0
        for _ in pairs(day.foodLog) do count = count + 1 end
        -- A pathological day must not grow the save file without end.
        if count >= Food.MAX_ITEMS then name = "Other" end
    end
    day.foodLog[name] = (day.foodLog[name] or 0) + 1

    if drink then
        day.drinks = (day.drinks or 0) + 1
    else
        day.meals = (day.meals or 0) + 1
    end

    self.candidate = nil
    self.lastMeal = name
    HB:Debug((drink and "drank " or "ate ") .. name)
    HB:CheckGoals()
    HB:Fire("FOOD_UPDATED")
end

-- A cast, an added aura and the aura scan can all confirm the same
-- mouthful. That used to be harmless because the first one consumed the
-- candidate and the rest found nothing; now that a confirmation counts on
-- its own, they would bank three meals, so dedupe by time.
Food.EPISODE_WINDOW = 3

function Food:Confirm(kind)
    local nowT = S(GetTime) or 0
    if self.counted and (nowT - self.counted) < Food.EPISODE_WINDOW then return end
    self.counted = nowT
    -- The game says you ate. If nothing we hook was clicked, or the item
    -- was unknown, the count must still be right even when the name cannot
    -- be - a meal counted as "Unknown food" beats a meal lost.
    self:Commit(freshCandidate(self) or { at = nowT }, kind)
end

---------------------------------------------------------------------------
-- The eating aura: the "currently eating" state, and time spent eating
---------------------------------------------------------------------------

-- One call returns every buff where this client supports it; otherwise walk
-- the indices. Secret values in combat are dropped by SafeCall.
local function playerBuffs()
    if C_UnitAuras and type(C_UnitAuras.GetUnitAuras) == "function" then
        local list = S(C_UnitAuras.GetUnitAuras, "player", "HELPFUL")
        if type(list) == "table" then return list end
    end
    local out = {}
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for i = 1, 40 do
            local d = S(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
            if type(d) ~= "table" or not d.name or HB.IsSecret(d.name) then break end
            out[#out + 1] = d
        end
    end
    return out
end

-- Returns true, kind, name while an eating aura is up.
function Food:IsEatingAura()
    for _, aura in ipairs(playerBuffs()) do
        -- Field is spellId, lower-case d.
        local kind = aura.spellId and Food.EAT_SPELLS[aura.spellId]
        if kind then return true, kind, aura.name end
        local n = tostring(aura.name or ""):lower()
        if Food.EAT_NAMES[n] then return true, n, aura.name end
    end
    return false, nil, nil
end

function Food:RefreshEating()
    local eating, kind = self:IsEatingAura()
    if eating and not self.eating then
        self.eating = true
        local c = freshCandidate(self)
        self.eatingWhat = c and c.name or nil
        -- The aura appearing is itself a confirmation that the eat started.
        self:Confirm(kind)
        HB:Fire("FOOD_UPDATED")
    elseif not eating and self.eating then
        self.eating = false
        self.eatingWhat = nil
        self.counted = nil
        HB:Fire("FOOD_UPDATED")
    end
end

function Food:TickEating(dt)
    if not self.eating then return end
    local day = HB:GetDay(HB:TodayKey(), true)
    if not day then return end
    day.eatSecs = (day.eatSecs or 0) + dt
end

---------------------------------------------------------------------------
-- Today
---------------------------------------------------------------------------
function Food:GetToday()
    local day = HB:GetDay(HB:TodayKey(), false) or {}
    local favourite, best = nil, 0
    for name, count in pairs(day.foodLog or {}) do
        if count > best then favourite, best = name, count end
    end
    return {
        meals = day.meals or 0,
        drinks = day.drinks or 0,
        eatSecs = day.eatSecs or 0,
        log = day.foodLog or {},
        favourite = favourite,
    }
end

-- Diet breakdown for a day key. Names are the keys, so the lookup is the
-- identity function.
function Food:Breakdown(key)
    local day = HB:GetDay(key or HB:TodayKey(), false)
    return Food.GroupBreakdown(day and day.foodLog or {}, function(k) return k, nil end)
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
function Food:OnEnable()
    -- Every route an item can be used by, hooked only where it exists. The
    -- bag hook alone would miss action bars, keybinds and /use macros.
    if C_Container and C_Container.UseContainerItem then
        hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
            -- GetContainerItemInfo hands over id and name together.
            local info = type(C_Container.GetContainerItemInfo) == "function"
                and S(C_Container.GetContainerItemInfo, bag, slot) or nil
            if type(info) == "table" and info.itemID then
                Food:Candidate(info.itemID, info.itemName)
                return
            end
            local id = type(C_Container.GetContainerItemID) == "function"
                and S(C_Container.GetContainerItemID, bag, slot) or nil
            if id then Food:Candidate(id) end
        end)
    end

    if C_Item and type(C_Item.UseItemByName) == "function" then
        hooksecurefunc(C_Item, "UseItemByName", function(name) Food:Candidate(name) end)
    end

    -- Still plain globals on this client.
    if type(UseAction) == "function" then
        hooksecurefunc("UseAction", function(slot)
            local kind, id = S(GetActionInfo, slot)
            if kind == "item" and id then Food:Candidate(id) end
        end)
    end
    if type(UseInventoryItem) == "function" then
        hooksecurefunc("UseInventoryItem", function(slot)
            local get = C_Item and C_Item.GetInventoryItemID
            local id = type(get) == "function" and S(get, "player", slot) or nil
            if id then Food:Candidate(id) end
        end)
    end

    -- Confirmation: a Food or Drink cast that actually succeeded. Only those
    -- spells count - confirming on any cast would let an unrelated spell
    -- bank a meal you never finished.
    -- Payload on this client: unitTarget, castGUID, spellID, castBarID.
    HB:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
        if unit ~= "player" then return end
        local kind = spellID and Food.EAT_SPELLS[spellID]
        if kind then Food:Confirm(kind) end
    end)

    -- Confirmation: the eating aura turning up. updateInfo.addedAuras gives
    -- the new auras directly, so the common case needs no rescan.
    HB:RegisterEvent("UNIT_AURA", function(_, unit, updateInfo)
        if unit and unit ~= "player" then return end
        if type(updateInfo) == "table" and type(updateInfo.addedAuras) == "table" then
            for _, aura in ipairs(updateInfo.addedAuras) do
                local kind = type(aura) == "table" and aura.spellId and Food.EAT_SPELLS[aura.spellId]
                if kind then Food:Confirm(kind) end
            end
        end
        Food:RefreshEating()
    end)

    local acc = 0
    local frame = CreateFrame("Frame")
    frame:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        if acc >= 1 then
            local dt = math.min(acc, 5)
            acc = 0
            Food:RefreshEating()
            Food:TickEating(dt)
        end
    end)
    Food.frame = frame
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
HB:RegisterCommand("food", "print what you have eaten today", function()
    local t = Food:GetToday()
    HB:Print(string.format("%s eaten and %s drunk today, goal %s meals.",
        HB.FormatNumber(t.meals), HB.FormatNumber(t.drinks),
        HB.FormatNumber(HB:GetGoal("meals"))))
    local rows, total = Food:Breakdown(HB:TodayKey())
    if total == 0 then
        HB:Print("nothing logged yet - eat something and it will appear here.")
        return
    end
    for _, row in ipairs(rows) do
        HB:Print(string.format("  %s: %d (%d%%)", row.label, row.count,
            math.floor(row.share * 100 + 0.5)))
    end
    local names = {}
    for name, count in pairs(t.log) do
        table.insert(names, { name = name, count = count })
    end
    table.sort(names, function(a, b) return a.count > b.count end)
    for i, e in ipairs(names) do
        if i > 5 then break end
        HB:Print(string.format("  %s x%d", e.name, e.count))
    end
end)
