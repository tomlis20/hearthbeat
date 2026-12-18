-- Tests for the food classifier. Pure Lua, no game needed:
--   lua5.1 Tests/food_types.lua      (run from the addon root)

local root = (arg and arg[0] or ""):match("^(.*)Tests[/\\][^/\\]+$") or "./"

local HB = {}
local chunk = assert(loadfile(root .. "Modules/Food/FoodTypes.lua"))
chunk("Hearthbeat", HB)
local Food = HB.Food

local pass, fail = 0, 0
local function is(name, got, want)
    if got == want then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format("  FAIL  %-28s got %-9s want %s", name, tostring(got), tostring(want)))
    end
end

local function classify(name) return Food.Classify(name) end

print("== real vanilla food names ==")
-- Meat
is("Roasted Boar Meat",      classify("Roasted Boar Meat"), "meat")
is("Tough Jerky",            classify("Tough Jerky"), "meat")
is("Crispy Bat Wing",        classify("Crispy Bat Wing"), "other")
-- A dish named after its ingredient is still the dish.
is("Beer Basted Boar Ribs",  classify("Beer Basted Boar Ribs"), "meat")
is("Honeyed Ale",            classify("Honeyed Ale"), "booze")
is("Carrot Soup is soup",    classify("Carrot Soup"), "soup")
is("Banana Bread is bread",  classify("Soft Banana Bread"), "bread")
is("Cured Ham Steak",        classify("Cured Ham Steak"), "meat")
is("Haunch of Meat",         classify("Haunch of Meat"), "meat")
is("Seasoned Wolf Kabob",    classify("Seasoned Wolf Kabob"), "meat")
is("Mutton Chop",            classify("Mutton Chop"), "meat")

-- The trap: "whale" ends in "ale" but is not booze.
is("Whale Meat",             classify("Whale Meat"), "meat")
is("Steamed Mandu",          classify("Steamed Mandu"), "other")

-- Fish
is("Slitherskin Mackerel",   classify("Slitherskin Mackerel"), "fish")
is("Longjaw Mud Snapper",    classify("Longjaw Mud Snapper"), "fish")
is("Bristle Whisker Catfish",classify("Bristle Whisker Catfish"), "fish")
is("Goldenscale Vendorfish", classify("Goldenscale Vendorfish"), "fish")
is("Raw Rockscale Cod",      classify("Raw Rockscale Cod"), "fish")

-- Bread, including the compound word
is("Freshly Baked Bread",    classify("Freshly Baked Bread"), "bread")
is("Mulgore Spice Bread",    classify("Mulgore Spice Bread"), "bread")
is("Crusty Flatbread",       classify("Crusty Flatbread"), "bread")
is("Soft Banana Bread",      classify("Soft Banana Bread"), "bread")

-- Sweets
is("Pumpkin Pie",            classify("Pumpkin Pie"), "sweet")
is("Red Velvet Cupcake",     classify("Red Velvet Cupcake"), "sweet")
is("Candy Cane",             classify("Candy Cane"), "sweet")

-- Soup
is("Westfall Stew",          classify("Westfall Stew"), "soup")
is("Clam Chowder",           classify("Clam Chowder"), "soup")
is("Murloc Fin Soup",        classify("Murloc Fin Soup"), "soup")

-- Drinks vs sweets: "Sweet Nectar" is a drink.
is("Sweet Nectar",           classify("Sweet Nectar"), "drink")
is("Ice Cold Milk",          classify("Ice Cold Milk"), "drink")
is("Moonberry Juice",        classify("Moonberry Juice"), "drink")
is("Tea with Sugar",         classify("Tea with Sugar"), "drink")
is("Conjured Spring Water",  classify("Conjured Spring Water"), "drink")
is("Melon Juice",            classify("Melon Juice"), "drink")

-- "steamed" contains the letters t-e-a; it must not become tea.
is("Steamed Crab",           classify("Steamed Crab"), "fish")

-- Booze
is("Rumsey Rum Black Label", classify("Rumsey Rum Black Label"), "booze")
is("Thunder Ale",            classify("Thunder Ale"), "booze")
is("Bottle of Pinot Noir",   classify("Bottle of Pinot Noir"), "other")
is("Jug of Bourbon",         classify("Jug of Bourbon"), "booze")
is("Flask of Port",          classify("Flask of Port"), "other")

-- Produce, and the words that must stay whole
is("Tel'Abim Banana",        classify("Tel'Abim Banana"), "produce")
is("Shiny Red Apple",        classify("Shiny Red Apple"), "produce")
is("Snapjaw Melon",          classify("Snapjaw Melon"), "produce")
is("Watermelon",             classify("Watermelon"), "produce")
is("Goldenbark Apple",       classify("Goldenbark Apple"), "produce")

-- Cheese and egg
is("Fine Aged Cheddar",      classify("Fine Aged Cheddar"), "cheese")
is("Stormwind Brie",         classify("Stormwind Brie"), "cheese")
is("Darnassian Bleu",        classify("Darnassian Bleu"), "cheese")
is("Hard Boiled Egg",        classify("Hard Boiled Egg"), "cheese")

print("== whole-word guards ==")
-- Each of these would be misfiled by naive substring matching.
is("drumstick not rum",      classify("Chimaerok Drumstick"), "meat")
is("peach not pea",          classify("Juicy Peach"), "produce")
is("pear whole word",        classify("Ripe Pear"), "produce")
is("apostrophe safe",        classify("Dwarven Mild"), "other")

print("== subtype fallback ==")
is("unknown + Drink subtype", Food.Classify("Blorptonic", "Drink"), "drink")
is("unknown + Food subtype",  Food.Classify("Blorptonic", "Food & Drink"), "other")
is("empty name",              Food.Classify(nil, nil), "other")

print("== breakdown ==")
local counts = { ["Roasted Boar Meat"] = 3, ["Tough Jerky"] = 1, ["Pumpkin Pie"] = 2, ["Ice Cold Milk"] = 2 }
local rows, total = Food.GroupBreakdown(counts, function(k) return k, nil end)
is("breakdown total", total, 8)
is("biggest group", rows[1].id, "meat")
is("biggest count", rows[1].count, 4)
is("groups found", #rows, 3)
local sum = 0
for _, r in ipairs(rows) do sum = sum + r.share end
is("shares sum to 1", math.abs(sum - 1) < 1e-9, true)

is("IsDrink booze", Food.IsDrink("booze"), true)
is("IsDrink meat", Food.IsDrink("meat"), false)

print()
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
