-- Hearthbeat food classification: turn an item name into a food group, so
-- the diet page can say "mostly meat and pie" without shipping an item
-- database.
--
-- Name matching beats an ID list here: Azeroth names its food plainly
-- ("Roasted Boar Meat", "Tough Jerky", "Sweet Nectar"), the same words carry
-- across every expansion, and nothing breaks when the server adds an item.
--
-- A word written "=ale" must match as a whole word; anything else matches as
-- a substring. That distinction matters: plain "ale" would make whale meat
-- booze, while demanding whole words would stop "bread" matching flatbread.
--
-- Pure Lua on purpose - no game API is touched, so Tests/ can run it.

local _, HB = ...

local Food = HB.Food or {}
HB.Food = Food

-- Display order is the order of this list.
Food.GROUPS = {
    { id = "meat",    label = "Meat",         color = { 0.85, 0.35, 0.33, 1 } },
    { id = "fish",    label = "Fish",         color = { 0.33, 0.68, 0.85, 1 } },
    { id = "bread",   label = "Bread",        color = { 0.88, 0.72, 0.40, 1 } },
    { id = "produce", label = "Fruit & veg",  color = { 0.45, 0.80, 0.42, 1 } },
    { id = "cheese",  label = "Cheese & egg", color = { 0.93, 0.85, 0.45, 1 } },
    { id = "sweet",   label = "Pie & sweets", color = { 0.90, 0.52, 0.78, 1 } },
    { id = "soup",    label = "Soup & stew",  color = { 0.78, 0.58, 0.38, 1 } },
    { id = "booze",   label = "Booze",        color = { 0.72, 0.45, 0.88, 1 } },
    { id = "drink",   label = "Drink",        color = { 0.38, 0.72, 0.95, 1 } },
    { id = "other",   label = "Other",        color = { 0.60, 0.62, 0.68, 1 } },
}

Food.GROUP_BY_ID = {}
for i, g in ipairs(Food.GROUPS) do
    g.order = i
    Food.GROUP_BY_ID[g.id] = g
end

-- Checked top to bottom, first hit wins, so the order encodes two rules:
-- a named dish beats an ingredient ("Beer Basted Boar Ribs" is meat, not
-- booze), and a beverage beats a flavour ("Sweet Nectar" is a drink, not a
-- dessert).
local RULES = {
    { group = "soup", words = {
        "soup", "stew", "broth", "chowder", "gumbo", "bisque", "goulash",
    } },
    { group = "meat", words = {
        "meat", "steak", "ribs", "beef", "pork", "venison", "boar",
        "mutton", "sausage", "bacon", "jerky", "haunch", "shank",
        "drumstick", "kebab", "=ham", "flank", "=loin", "brisket",
        "tenderloin", "roast", "liver", "kidney", "tripe", "turkey",
        "chicken", "poultry", "=wolf", "raptor", "mammoth", "rump",
    } },
    { group = "fish", words = {
        "fish", "trout", "salmon", "=cod", "clam", "crab", "lobster",
        "sardine", "herring", "mackerel", "=eel", "shrimp", "oyster",
        "snapper", "=bass", "catfish", "squid", "calamari", "tuna", "=carp",
        "=pike", "=roe", "caviar", "mussel", "scallop", "prawn", "crayfish",
    } },
    { group = "bread", words = {
        "bread", "loaf", "loaves", "=roll", "=rolls", "biscuit", "bagel",
        "cracker", "crouton", "pretzel", "dough", "toast", "scone",
    } },
    { group = "cheese", words = {
        "cheese", "cheddar", "brie", "=egg", "=eggs", "yolk", "omelet",
        "omelette", "curd", "butter", "yoghurt", "yogurt", "swiss", "bleu",
    } },
    { group = "drink", words = {
        "=water", "milk", "juice", "=tea", "coffee", "nectar", "cocoa",
        "lemonade", "soda", "=pop", "refreshment", "spring water",
    } },
    { group = "booze", words = {
        "=ale", "=ales", "beer", "stout", "lager", "wine", "grog", "brandy",
        "=rum", "=mead", "whiskey", "whisky", "bourbon", "cider", "liquor",
        "vodka", "schnapps", "moonshine", "firewater", "=brew", "bitters",
        "bourbon", "tequila", "absinthe",
    } },
    { group = "sweet", words = {
        "pie", "cake", "candy", "pastry", "tart", "cookie", "chocolate",
        "pudding", "sugar", "sweet", "honey", "=jam", "muffin", "=bun",
        "=buns", "frosting", "truffle", "fudge", "lollipop", "gingerbread",
        "brownie", "dessert", "custard", "syrup", "toffee",
    } },
    { group = "produce", words = {
        "apple", "banana", "melon", "berry", "berries", "grape", "orange",
        "plum", "=pear", "peach", "cherry", "carrot", "tomato", "mushroom",
        "potato", "onion", "cabbage", "turnip", "squash", "pumpkin",
        "=corn", "bean", "=pea", "=peas", "lettuce", "kelp", "herb",
        "fruit", "citrus", "=fig", "=figs", "=date", "=dates", "raisin",
        "=nut", "=nuts", "almond", "walnut", "=seed", "=seeds", "grain",
        "=rice", "radish", "spinach",
    } },
}

-- A last-resort hint from the item's own subtype, when the name says
-- nothing useful (a server-added item, say).
local SUBTYPE_HINT = {
    ["food & drink"] = "other",
    ["food"] = "other",
    ["drink"] = "drink",
}

-- Lua patterns treat several punctuation marks as magic; food names contain
-- apostrophes and hyphens, so escape before building a frontier pattern.
local function escape(word)
    return (word:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

local wholeCache = {}
local function matchesWhole(haystack, word)
    local pattern = wholeCache[word]
    if not pattern then
        pattern = "%f[%a]" .. escape(word) .. "%f[%A]"
        wholeCache[word] = pattern
    end
    return haystack:find(pattern) ~= nil
end

-- name: the item name. subType: optional item subtype string.
-- Returns a group id from Food.GROUPS.
function Food.Classify(name, subType)
    local n = tostring(name or ""):lower()
    if n ~= "" then
        for _, rule in ipairs(RULES) do
            for _, word in ipairs(rule.words) do
                if word:sub(1, 1) == "=" then
                    if matchesWhole(n, word:sub(2)) then return rule.group end
                elseif n:find(word, 1, true) then
                    return rule.group
                end
            end
        end
    end
    local hint = SUBTYPE_HINT[tostring(subType or ""):lower()]
    return hint or "other"
end

function Food.GroupLabel(id)
    local g = Food.GROUP_BY_ID[id]
    return g and g.label or "Other"
end

function Food.GroupColor(id)
    local g = Food.GROUP_BY_ID[id]
    return g and g.color or Food.GROUP_BY_ID.other.color
end

-- Is this group something you drink rather than eat?
function Food.IsDrink(id)
    return id == "drink" or id == "booze"
end

-- Turn a { [itemKey] = count } table into a sorted group breakdown.
-- Named GroupBreakdown, not Breakdown: the module table is this same table,
-- and Food:Breakdown(dayKey) is the method the UI calls.
-- lookup(itemKey) must return name, subType.
-- Returns { {id, label, color, count, share}, ... } biggest first, and total.
function Food.GroupBreakdown(counts, lookup)
    local byGroup, total = {}, 0
    for key, count in pairs(counts or {}) do
        local name, subType
        if lookup then name, subType = lookup(key) end
        local group = Food.Classify(name or key, subType)
        byGroup[group] = (byGroup[group] or 0) + count
        total = total + count
    end
    local out = {}
    for id, count in pairs(byGroup) do
        table.insert(out, {
            id = id,
            label = Food.GroupLabel(id),
            color = Food.GroupColor(id),
            count = count,
            share = total > 0 and (count / total) or 0,
        })
    end
    table.sort(out, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return (Food.GROUP_BY_ID[a.id].order or 99) < (Food.GROUP_BY_ID[b.id].order or 99)
    end)
    return out, total
end
