-- lib/junk.lua: the command's words, the lists, the sell plan and the name index.
local T = require("test.t")
local junk = require("lib.junk")

local function words(line)
  local out = {}
  for w in line:gmatch("%S+") do out[#out + 1] = w end
  return out
end

local function item(slot, id, count, locked)
  return { bag = 0, slot = slot, id = id, count = count, locked = locked or 0 }
end

-- Items for the trade tests: their names and log names.
local FIRE, WATER, DARK, BAT = 4096, 4101, 4103, 922
local NAMES = { [FIRE] = { "Fire Crystal" }, [WATER] = { "Water Crystal" }, [DARK] = { "Dark Crystal" },
  [BAT] = { "Bat Wing", "bat wings" } }
local function names(id) return NAMES[id] or { "item " .. id } end
local function name(id) return names(id)[1] end
local function trade(line) return junk.parse_trade(words(line)).entries end

return {
  ["parse: no words opens the window"] = function()
    T.equal(junk.parse({}), { verb = "window" })
  end,
  ["parse: add, with and without local and a name; global is the default spelled out"] = function()
    T.equal(junk.parse(words("add local")), { verb = "add", scope = "character" })
    T.equal(junk.parse(words("add")), { verb = "add", scope = "global" })
    T.equal(junk.parse(words("add local Bat Wing")), { verb = "add", scope = "character", name = "Bat Wing" })
    T.equal(junk.parse(words("ADD bat wing")), { verb = "add", scope = "global", name = "bat wing" })
    T.equal(junk.parse(words("drop Moldy Ring")), { verb = "drop", scope = "global", name = "Moldy Ring" })
    T.equal(junk.parse(words("drop local")), { verb = "drop", scope = "character" })
    T.equal(junk.parse(words("remove 922")), { verb = "remove", scope = "global", name = "922" })
    T.equal(junk.parse(words("add Global Bat Wing")), { verb = "add", scope = "global", name = "Bat Wing" })
    T.equal(junk.parse(words("drop LOCAL Bat Wing")), { verb = "drop", scope = "character", name = "Bat Wing" })
  end,
  ["parse: keep takes a whole count of 0 or more, then a name"] = function()
    T.equal(junk.parse(words("keep local 12 Bat Wing")), { verb = "keep", scope = "character", n = 12, name = "Bat Wing" })
    T.equal(junk.parse(words("keep 0")), { verb = "keep", scope = "global", n = 0 })
    for _, line in ipairs({ "keep", "keep Bat Wing", "keep -1 Bat Wing", "keep 1.5 Bat Wing", "keep global", "keep local" }) do
      assert(junk.parse(words(line)).error, line .. " should be refused")
    end
  end,
  ["parse: sell, list and help take nothing more; an unknown word is refused"] = function()
    T.equal(junk.parse(words("sell")), { verb = "sell", scope = "global" })
    assert(junk.parse(words("sell global")).error)
    assert(junk.parse(words("sell Bat Wing")).error)
    T.equal(junk.parse(words("bogus")), { error = 'Unknown command "bogus". Try /junk help.' })
  end,

  ["lists: set adds, changes a keep count, and leaves it alone without one"] = function()
    local l = {}
    T.equal(junk.set(l, 922), "added")
    T.equal(junk.set(l, 922), "same")
    T.equal(junk.set(l, 922, 12), "changed")
    T.equal(junk.set(l, 922), "same")
    T.equal(junk.set(l, 922, 12), "same")
    T.equal(l, { ["922"] = { keep = 12 } })
    T.equal(junk.set(l, 922, nil, true), "changed")
    T.equal(junk.set(l, 922, 3), "changed")
    T.equal(l, { ["922"] = { keep = 3, drop = true } })
    T.equal(junk.set(l, 922, 12, false), "changed")
    T.equal(junk.set(l, 17, nil, true), "added")
    T.equal(junk.get(l, 17), { keep = 0, drop = true })
    junk.remove(l, 17)
    T.equal(junk.get(l, 922), { keep = 12 })
    T.equal(junk.remove(l, 922), true)
    T.equal(junk.remove(l, 922), false)
    T.equal(l, {})
  end,
  ["lists: tidy keeps what storage gives back and drops the rest"] = function()
    T.equal(junk.tidy({ ["7"] = { keep = 1, drop = true }, ["8"] = { drop = "yes" } }),
      { ["7"] = { keep = 1, drop = true }, ["8"] = { keep = 0 } })
    T.equal(junk.tidy({ ["922"] = { keep = 3 }, [17] = {}, ["x"] = { keep = 1 }, ["4"] = { keep = -2 }, ["5"] = "y" }),
      { ["922"] = { keep = 3 }, ["17"] = { keep = 0 }, ["4"] = { keep = 0 }, ["5"] = { keep = 0 } })
    T.equal(junk.tidy(nil), {})
  end,
  ["lists: merged takes the character's entry over the global one"] = function()
    T.equal(junk.merged({ ["922"] = { keep = 5 } }, { ["922"] = { keep = 0 }, ["17"] = { keep = 2 } }),
      { [922] = { keep = 5 }, [17] = { keep = 2 } })
    T.equal(junk.merged({ ["922"] = { keep = 0 } }, { ["922"] = { keep = 3, drop = true } }), { [922] = { keep = 0 } })
    T.equal(junk.merged({}, { ["922"] = { keep = 3, drop = true } }), { [922] = { keep = 3, drop = true } })
  end,
  ["lists: rows are by name, the character's before the global one"] = function()
    local names = { [922] = "Bat Wing", [17] = "ash log", [4096] = "Fire Crystal" }
    local rows = junk.rows({ ["922"] = { keep = 5 }, ["4096"] = { keep = 0 } },
      { ["922"] = { keep = 0 }, ["17"] = { keep = 2 } }, function(id) return names[id] end)
    local got = {}
    for i, r in ipairs(rows) do got[i] = ("%s %s %d"):format(r.name, r.scope, r.keep) end
    T.equal(got, { "ash log global 2", "Bat Wing character 5", "Bat Wing global 0", "Fire Crystal character 0" })
  end,

  ["plan: every free stack of a listed item, nothing else"] = function()
    local bag = { item(1, 922, 12), item(2, 17, 3), item(3, 922, 5), item(4, 922, 12, 5), item(5, 4096, 12, 25) }
    T.equal(junk.plan(bag, { [922] = { keep = 0 }, [4096] = { keep = 0 } }),
      { { slot = 3, id = 922, count = 5 }, { slot = 1, id = 922, count = 12 } })
  end,
  ["plan: a keep count sells the excess, the smallest stacks first, the last in part"] = function()
    local bag = { item(1, 922, 12), item(2, 922, 12), item(3, 922, 5) }
    T.equal(junk.plan(bag, { [922] = { keep = 12 } }), { { slot = 3, id = 922, count = 5 }, { slot = 1, id = 922, count = 12 } })
    T.equal(junk.plan(bag, { [922] = { keep = 20 } }), { { slot = 3, id = 922, count = 5 }, { slot = 1, id = 922, count = 4 } })
    T.equal(junk.plan(bag, { [922] = { keep = 29 } }), {})
    T.equal(junk.plan(bag, { [922] = { keep = 99 } }), {})
  end,
  ["plan: a locked stack does not count toward what is kept"] = function()
    T.equal(junk.plan({ item(1, 922, 12, 5), item(2, 922, 12) }, { [922] = { keep = 12 } }), {})
  end,
  ["plan: a drop takes whole stacks only, so it may keep more than asked, never less"] = function()
    local bag = { item(1, 922, 12), item(2, 922, 12), item(3, 922, 5) }
    local d = function(slot, n) return { slot = slot, id = 922, count = n, drop = true } end
    T.equal(junk.plan(bag, { [922] = { keep = 0, drop = true } }), { d(3, 5), d(1, 12), d(2, 12) })
    T.equal(junk.plan(bag, { [922] = { keep = 12, drop = true } }), { d(3, 5), d(1, 12) })
    T.equal(junk.plan(bag, { [922] = { keep = 20, drop = true } }), { d(3, 5) })
    T.equal(junk.plan(bag, { [922] = { keep = 26, drop = true } }), {})
  end,
  ["plan: an item to sell that no shop buys is left out and named; one to drop is not"] = function()
    local bag = { item(1, 922, 12), item(2, 17, 3), item(3, 4096, 1) }
    local no = function(id) return id ~= 4096 end
    local steps, skipped = junk.plan(bag, { [922] = { keep = 0 }, [17] = { keep = 0, drop = true }, [4096] = { keep = 0 } }, no)
    T.equal(steps, { { slot = 2, id = 17, count = 3, drop = true }, { slot = 3, id = 4096, count = 1 } })
    T.equal(skipped, { 922 })
  end,
  ["unsellable: the NoSale flag and linkshell items"] = function()
    T.equal(junk.unsellable(922, 0), false)
    T.equal(junk.unsellable(922, nil), false)
    T.equal(junk.unsellable(922, 0xC000), false)
    T.equal(junk.unsellable(922, 0x1000), true)
    T.equal(junk.unsellable(922, 0xD040), true)
    T.equal(junk.unsellable(0x202, 0), true)
  end,
  ["summary"] = function()
    T.equal(junk.summary({}), "Sold 0 stacks of 0 items.")
    T.equal(junk.summary({ { id = 1 } }), "Sold 1 stack of 1 item.")
    T.equal(junk.summary({ { id = 1 }, { id = 1 }, { id = 2 } }), "Sold 3 stacks of 2 items.")
    T.equal(junk.summary({ { id = 1, drop = true } }), "Dropped 1 stack of 1 item.")
    T.equal(junk.summary({ { id = 1 }, { id = 2, drop = true }, { id = 2, drop = true } }),
      "Sold 1 stack of 1 item, dropped 2 stacks of 1 item.")
    T.equal(junk.summary({ { id = 1 }, { id = 2, drop = true } }, true),
      "Dry run: would have sold 1 stack of 1 item, dropped 1 stack of 1 item.")
    T.equal(junk.summary({ { id = 2, drop = true } }, true), "Dry run: would have dropped 1 stack of 1 item.")
  end,

  ["names: any case, an id as typed, several items under one name, no patterns"] = function()
    local index = {}
    junk.index_add(index, "Bat Wing", 922)
    junk.index_add(index, "Ring", 1)
    junk.index_add(index, "ring", 2)
    junk.index_add(index, "Ring", 1)
    junk.index_add(index, "", 3)
    junk.index_add(index, nil, 4)
    T.equal(junk.resolve(index, "bat wing"), { 922 })
    T.equal(junk.resolve(index, "RING"), { 1, 2 })
    T.equal(junk.resolve(index, "bat*"), {})
    T.equal(junk.resolve(index, "bat"), {})
    T.equal(junk.resolve(index, "4096"), { 4096 })
    T.equal(junk.resolve(index, "0"), {})
    T.equal(junk.resolve(index, "1.5"), {})
  end,
  ["parse_trade: entries split at commas, each an optional count and an item; quotes dropped"] = function()
    local function p(line) return junk.parse_trade(words(line)) end
    T.equal(p("1 water crystal, 1 fire crystal"), { entries = {
      { n = 1, pattern = "water crystal" }, { n = 1, pattern = "fire crystal" } } })
    T.equal(p("*crystal"), { entries = { { pattern = "*crystal" } } })
    T.equal(p("12 *crystal,4096"), { entries = { { n = 12, pattern = "*crystal" }, { pattern = "4096" } } })
    T.equal(p("3 4096"), { entries = { { n = 3, pattern = "4096" } } })
    T.equal(p('"*coffer key"'), { entries = { { pattern = "*coffer key" } } })
    T.equal(p('2 "fire crystal", "*key"'), { entries = { { n = 2, pattern = "fire crystal" }, { pattern = "*key" } } })
    for _, line in ipairs({ "", '""', "bat wing,", ", bat wing", "0 bat wing", "a,,b" }) do
      assert(p(line).error, line .. " should be refused")
    end
  end,
  ["parse: trade is no longer a /junk verb"] = function()
    assert(junk.parse(words("trade fire crystal")).error)
  end,
  ["glob: whole names, any case, * any run and ? one letter, other signs as they are"] = function()
    local m = junk.glob("*crystal")
    assert(m("Fire Crystal") and m("crystal") and not m("Crystal Ball") and not m(nil))
    assert(junk.glob("fire crystal")("FIRE CRYSTAL") and not junk.glob("fire")("Fire Crystal"))
    assert(junk.glob("h?.*")("Hi. Potion") and not junk.glob("h?.*")("Hip"))
    assert(junk.glob("hi-potion +1")("Hi-Potion +1") and junk.glob("50% off")("50% off"))
    assert(junk.glob("*")("anything"))
  end,
  ["trade plan: the example, one of each, smallest stacks first, locked stacks never"] = function()
    local bag = { item(1, WATER, 12), item(2, FIRE, 12), item(3, FIRE, 5), item(4, WATER, 3, 1) }
    local p = junk.trade_plan(bag, trade("1 water crystal, 1 fire crystal"), names, name)
    T.equal(p, { steps = { { slot = 1, id = WATER, count = 1 }, { slot = 3, id = FIRE, count = 1 } }, left = {} })
    T.equal(junk.words(p.steps, name), "1 Water Crystal, 1 Fire Crystal")
  end,
  ["trade plan: no count trades every free stack; a count spans stacks; a glob each item it matches"] = function()
    local bag = { item(1, FIRE, 12), item(2, FIRE, 5), item(3, BAT, 4), item(4, DARK, 7) }
    T.equal(junk.trade_plan(bag, trade("fire crystal"), names, name).steps,
      { { slot = 2, id = FIRE, count = 5 }, { slot = 1, id = FIRE, count = 12 } })
    T.equal(junk.trade_plan(bag, trade("8 fire crystal"), names, name).steps,
      { { slot = 2, id = FIRE, count = 5 }, { slot = 1, id = FIRE, count = 3 } })
    T.equal(junk.trade_plan(bag, trade("2 *CRYSTAL"), names, name).steps,
      { { slot = 2, id = FIRE, count = 2 }, { slot = 4, id = DARK, count = 2 } })
    T.equal(junk.trade_plan(bag, trade("2 4096"), names, name).steps, { { slot = 2, id = FIRE, count = 2 } })
    -- the log name counts too
    T.equal(junk.trade_plan(bag, trade("bat wings"), names, name).steps, { { slot = 3, id = BAT, count = 4 } })
  end,
  ["trade plan: too few, or none, refuses the whole trade"] = function()
    local bag = { item(1, FIRE, 5), item(2, WATER, 1) }
    T.equal(junk.trade_plan(bag, trade("1 fire crystal, 2 water crystal"), names, name),
      { error = "You have only 1 Water Crystal (free to trade), not 2." })
    T.equal(junk.trade_plan(bag, trade("fire crystal, dark crystal"), names, name),
      { error = 'You have no "dark crystal" free to trade.' })
    T.equal(junk.trade_plan(bag, trade("*wing"), names, name), { error = 'You have no "*wing" free to trade.' })
    T.equal(junk.trade_plan({ item(1, FIRE, 5, 1) }, trade("fire crystal"), names, name),
      { error = 'You have no "fire crystal" free to trade.' })
  end,
  ["trade plan: two entries for one item share its stacks, and a slot named twice is one place"] = function()
    local bag = { item(1, FIRE, 5) }
    T.equal(junk.trade_plan(bag, trade("2 fire crystal, 3 *crystal"), names, name),
      { steps = { { slot = 1, id = FIRE, count = 5 } }, left = {} })
    T.equal(junk.trade_plan(bag, trade("2 fire crystal, 4 *crystal"), names, name),
      { error = "You have only 3 Fire Crystal (free to trade), not 4." })
  end,
  ["trade plan: 8 places; an item with no count trades the stacks that fit, one with a count all or none"] = function()
    local bag = {}
    for i = 1, 10 do bag[i] = item(i, FIRE, 12) end
    bag[11] = item(11, WATER, 12)
    bag[12] = item(12, DARK, 1)
    local p = junk.trade_plan(bag, trade("*crystal"), names, name)
    T.equal(#p.steps, 8)
    T.equal(junk.words(p.left, name), "24 Fire Crystal, 12 Water Crystal, 1 Dark Crystal")
    -- a count of 30 needs 3 places: it does not fit after 6, so it waits; the Dark Crystal after it still goes
    p = junk.trade_plan(bag, trade("72 fire crystal, 30 fire crystal, 1 dark crystal"), names, name)
    T.equal(#p.steps, 7)
    T.equal(junk.words(p.steps, name), "72 Fire Crystal, 1 Dark Crystal")
    T.equal(junk.words(p.left, name), "30 Fire Crystal")
  end,
  ["parse_buy: a count, max or all, or none for 1; a lone number is an id; quotes dropped"] = function()
    local function p(line) return junk.parse_buy(words(line)) end
    T.equal(p("12 silent oil"), { n = 12, pattern = "silent oil" })
    T.equal(p("all acheron shield"), { n = "max", pattern = "acheron shield" })
    T.equal(p("MAX *oil"), { n = "max", pattern = "*oil" })
    T.equal(p("silent oil"), { n = 1, pattern = "silent oil" })
    T.equal(p("4096"), { n = 1, pattern = "4096" })
    T.equal(p("3 4096"), { n = 3, pattern = "4096" })
    T.equal(p('2 "silent oil"'), { n = 2, pattern = "silent oil" })
    assert(p("0 silent oil").error, "a count of 0 should be refused")
    T.equal(p("12"), { n = 1, pattern = "12" })
    -- No item: the one the cursor is on.
    T.equal(p(""), { n = 1 })
    T.equal(p('""'), { n = 1 })
    T.equal(p("max"), { n = "max" })
    T.equal(p("All"), { n = "max" })
  end,
  ["shop_match: by name, log name, id or glob; one row per item, the cheapest"] = function()
    local rows = { { index = 1, item = FIRE, price = 10 }, { index = 2, item = WATER, price = 12 },
      { index = 3, item = BAT, price = 50 }, { index = 4, item = FIRE, price = 8 } }
    T.equal(junk.shop_match(rows, "fire crystal", names), { { index = 4, item = FIRE, price = 8 } })
    T.equal(junk.shop_match(rows, "bat wings", names), { { index = 3, item = BAT, price = 50 } })
    T.equal(junk.shop_match(rows, "4101", names), { { index = 2, item = WATER, price = 12 } })
    T.equal(#junk.shop_match(rows, "*crystal", names), 2)
    T.equal(junk.shop_match(rows, "dark crystal", names), {})
  end,
  ["buy_step: at most a stack, what the gil pays, what is wanted; a free slot needed"] = function()
    T.equal({ junk.buy_step(12, 12, 1000, 10, 5) }, { 12 })
    T.equal({ junk.buy_step(30, 12, 1000, 10, 5) }, { 12 })
    T.equal({ junk.buy_step(nil, 12, 55, 10, 5) }, { 5 })
    T.equal({ junk.buy_step(nil, 1, 1000, 10, 5) }, { 1 })
    T.equal({ junk.buy_step(nil, 12, 9, 10, 5) }, { 0, "gil" })
    T.equal({ junk.buy_step(nil, 12, 1000, 10, 0) }, { 0, "space" })
    T.equal({ junk.buy_step(0, 12, 1000, 10, 5) }, { 0, "done" })
    T.equal({ junk.buy_step(3, 12, 1000, 0, 5) }, { 3 })
  end,
  ["quantity_max and quantity_pick: the N of (1 to N); wanted, N and the free space"] = function()
    T.equal(junk.quantity_max("Urbiolaine : And how many would you like? (1 to 12)"), 12)
    T.equal(junk.quantity_max("How many? (1 to 1,500)"), 1500)
    T.equal(junk.quantity_max("How many?"), nil)
    T.equal(junk.quantity_max(nil), nil)
    T.equal({ junk.quantity_pick(20, 12, nil, 5) }, { 12 })
    T.equal({ junk.quantity_pick(5, 12, 12, 5) }, { 5 })
    T.equal({ junk.quantity_pick(nil, 99, 12, 2) }, { 24 })
    T.equal({ junk.quantity_pick(nil, 99, 12, 0) }, { 0, "space" })
    T.equal({ junk.quantity_pick(nil, nil, 12, 3) }, { 0, "max" })
    T.equal({ junk.quantity_pick(nil, 0, 12, 3) }, { 0, "max" })
    T.equal({ junk.quantity_pick(0, 12, 12, 3) }, { 0, "done" })
  end,
  ["stack_add: by every name in any case, the smallest where items share one"] = function()
    local index = {}
    junk.stack_add(index, { "Prize Powder", "pinch of prize powder" }, 99)
    junk.stack_add(index, { "Ring", "" }, 12)
    junk.stack_add(index, { "Ring" }, 1)
    junk.stack_add(index, { "Ring" }, 99)
    T.equal(index, { ["prize powder"] = 99, ["pinch of prize powder"] = 99, ring = 1 })
  end,
  ["option_name: the name before a cost or count"] = function()
    T.equal(junk.option_name("Silent Oil (Cost: 10)"), "Silent Oil")
    T.equal(junk.option_name("Acheron Shield"), "Acheron Shield")
    -- Sparks: each item a sentence, then the cost.
    T.equal(junk.option_name("Acheron shield. (3000)"), "Acheron shield")
    T.equal(junk.option_name("Outrider mask. (3000)"), "Outrider mask")
    T.equal(junk.option_name("Thirty-six. (180 sparks)"), "Thirty-six")
  end,
  ["option_match on a Sparks list: the name without its period or cost"] = function()
    local opts = { "Outrider mask. (3000)", "Acheron shield. (3000)", "Next page.", "None." }
    T.equal(junk.option_match(opts, "acheron shield"), { 2 })
    T.equal(junk.option_match(opts, "Acheron Shield"), { 2 })
    T.equal(junk.option_match(opts, "*acheron*"), { 2 })
  end,
  ["not_an_item: the list's paging and leaving rows"] = function()
    for _, t in ipairs({ "Next page.", "Previous page.", "Return to previous selection.", "None.", "Nothing." }) do
      assert(junk.not_an_item(t), t)
    end
    assert(not junk.not_an_item("Acheron shield. (3000)"))
    assert(not junk.not_an_item("Nothingness Ring. (500)"))
  end,
  ["count_options and count_pick: Sparks' One, Three, Twelve, Thirty-six"] = function()
    local opts = { "One. (5 sparks)", "Three. (15 sparks)", "Twelve. (60 sparks)", "Thirty-six. (180 sparks)", "None." }
    local counts = junk.count_options(opts)
    T.equal(counts, { { place = 1, count = 1 }, { place = 2, count = 3 }, { place = 3, count = 12 }, { place = 4, count = 36 } })
    T.equal({ junk.count_pick(counts, nil) }, { 4, 36 })
    T.equal({ junk.count_pick(counts, 40) }, { 4, 36 })
    T.equal({ junk.count_pick(counts, 20) }, { 3, 12 })
    T.equal({ junk.count_pick(counts, 2) }, { 1, 1 })
    T.equal(junk.count_options({ "Yes.", "No." }), {})
  end,
  ["option_match: the whole text or the name before a cost; a glob"] = function()
    local opts = { "Return to previous selection.", "Acheron Shield (1000 accolades)", "Dark Ring: 500", "Silent Oil" }
    T.equal(junk.option_match(opts, "acheron shield"), { 2 })
    T.equal(junk.option_match(opts, "dark ring"), { 3 })
    T.equal(junk.option_match(opts, "silent oil"), { 4 })
    T.equal(junk.option_match(opts, "*o*"), { 1, 2, 4 })
    T.equal(junk.option_match(opts, "kupo"), {})
  end,
}
