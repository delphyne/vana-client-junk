-- init.lua run against stand-ins for the client's API (in its own environment, so nothing leaks into the other
-- tests). sleep is recorded, not waited; `on_sleep` lets a test change the world between two sales.
local T = require("test.t")

local NAMES = { [17] = "Ash Log", [922] = "Bat Wing", [4096] = "Fire Crystal", [100] = "Ring", [101] = "Ring",
  [555] = "Moldy Ring", [4097] = "Ice Crystal", [12345] = "Acheron Shield", [5555] = "Silent Oil",
  [5945] = "Prize Powder" }
local LOG_NAMES = { [5945] = "pinch of prize powder" }
local STACK = { [4096] = 12, [4097] = 12, [5555] = 12, [922] = 12, [5945] = 99 }
-- Moldy Ring is Rare, Ex and NoSale.
local FLAGS = { [555] = 0xD000, [17] = 0x8000 }

local function item(slot, id, count, locked)
  return { bag = 0, slot = slot, id = id, count = count, locked = locked or 0 }
end

-- A fresh client with init.lua loaded and its load event fired. `opts`: settings, character, account (the stored
-- tables, kept by the caller to stand for a reload), items, shop.
local function client(opts)
  opts = opts or {}
  local c = {
    lines = {}, sold = {}, dropped = {}, traded = {}, bought = {}, chosen = {}, advanced = 0, target = opts.target, gil = opts.gil or 0,
    bag_size = opts.bag_size or 80, sleeps = {}, saves = 0, timers = {}, next_timer = 0, windows = {}, open = {}, updates = {},
    settings = opts.settings or {}, character = opts.character or {}, account = opts.account or {},
    items = opts.items or {}, shop = opts.shop, held = {},
  }
  local registered, handlers, win = {}, {}, {}
  local env = setmetatable({
    chat = { add = function(text) c.lines[#c.lines + 1] = text end },
    commands = {
      register = function(name, fn) registered[name] = fn end,
      usage = function(name) return { "/" .. name, "/" .. name .. " sell" } end,
    },
    settings = {
      get = function(key)
        local v = c.settings[key]
        if v == nil then v = ({ mode = "Manual", dry_run = false })[key] end
        return v
      end,
    },
    storage = setmetatable({ save = function() c.saves = c.saves + 1 end }, {
      __index = function(_, k) return k == "character" and c.character or k == "account" and c.account or nil end,
    }),
    res = {
      name = function(kind, id) return kind == "item" and NAMES[id] or nil end,
      item = function(id) return NAMES[id] and { name = NAMES[id], log_name = LOG_NAMES[id], flags = FLAGS[id] or 0, stack = STACK[id] or 1 } or nil end,
    },
    game = {
      shop = function() return c.shop end,
      items = function(bag) return bag == 0 and c.items or {} end,
      find_items = function(name) return c.held[name:lower()] or {} end,
      target = function() return c.target end,
      gil = function() return c.gil end,
      event = function()
        if c.ex then return c.ex.view() end
        return c.event
      end,
      bag_size = function(bag) return bag == 0 and c.bag_size or 0 end,
    },
    actions = {
      sell = function(slot, count) c.sold[#c.sold + 1] = { slot = slot, count = count } end,
      drop = function(slot) c.dropped[#c.dropped + 1] = slot end,
      -- The server's answer at once: the stack in a new slot and the gil taken, unless `refuse_buy`.
      buy = function(row, count)
        c.bought[#c.bought + 1] = { row = row, count = count }
        if c.refuse_buy then return end
        local r
        for _, x in ipairs(c.shop) do
          if x.index == row then r = x end
        end
        local slot = 0
        for _, it in ipairs(c.items) do slot = math.max(slot, it.slot) end
        c.items[#c.items + 1] = item(slot + 1, r.item, count)
        c.gil = c.gil - r.price * count
      end,
      choose = function(i)
        c.chosen[#c.chosen + 1] = i
        if c.ex then c.ex.choose(i) end
      end,
      advance = function()
        c.advanced = c.advanced + 1
        if c.ex then c.ex.advance() end
      end,
      trade = function(npc, items)
        if c.trade_error then error(c.trade_error, 0) end
        c.traded[#c.traded + 1] = { npc = npc, items = items }
      end,
    },
    sleep = function(s)
      if s >= 1 then c.sleeps[#c.sleeps + 1] = s end
      if s >= 1 and c.on_sleep then c.on_sleep(#c.sleeps) end
      if c.ex and c.ex.tick then c.ex.tick() end
    end,
    timer = {
      every = function(s, fn)
        c.next_timer = c.next_timer + 1
        c.timers[c.next_timer] = { seconds = s, fn = fn }
        return c.next_timer
      end,
      cancel = function(id) c.timers[id] = nil end,
    },
    events = { on = function(name, fn) handlers[name] = fn end },
    ui = {
      native = { highlighted = function() return c.highlighted end },
      window = function(id, spec) c.windows[id] = spec end,
      open = function(id) c.open[id] = true end,
      close = function(id) c.open[id] = nil end,
      is_open = function(id) return c.open[id] == true end,
      on = function(id, fn) win[id] = fn end,
      prompt = function(text, buttons, handler) c.prompt = { text = text, buttons = buttons, handler = handler } end,
      update = function(id, element, fields)
        c.updates[#c.updates + 1] = { element = element, fields = fields }
        if element == "items" then
          c.rows = fields.rows
          c.cursor = fields.at
        end
      end,
    },
  }, { __index = _G })
  assert(loadfile("init.lua", "t", env))()
  handlers.load()

  -- /junk <line>: the lines it printed.
  function c.run(line)
    c.lines = {}
    local words = {}
    for w in (line or ""):gmatch("%S+") do words[#words + 1] = w end
    registered.junk(table.unpack(words))
    return c.lines
  end
  -- /trade <line>, /buy <line>: the lines it printed.
  local function cmd(name, line)
    c.lines = {}
    local words = {}
    for w in (line or ""):gmatch("%S+") do words[#words + 1] = w end
    registered[name](table.unpack(words))
    return c.lines
  end
  function c.trade(line) return cmd("trade", line) end
  function c.buy(line) return cmd("buy", line) end
  function c.set(key, value)
    c.settings[key] = value
    handlers.settings_changed(key, value)
  end
  -- One turn of every running timer.
  function c.tick()
    c.lines = {}
    for _, t in pairs(c.timers) do t.fn() end
    return c.lines
  end
  -- The window: its rows as text, a button press on a row, a line typed into Add.
  function c.cells()
    local out = {}
    for i, r in ipairs(c.rows or c.windows.lists.elements[1].rows) do out[i] = table.concat(r.cells, " | ") end
    return out
  end
  -- Enter on a row: the prompt it opens. press: that, then one of the prompt's buttons (nil: Escape).
  function c.choose(row)
    c.prompt = nil
    win.lists("lists", { kind = "select", id = "items", index = row })
    return c.prompt
  end
  function c.press(row, button)
    local p = c.choose(row)
    if p then p.handler(button) end
  end
  function c.type(text)
    c.lines = {}
    win.lists("lists", { kind = "change", id = "add", text = text })
    return c.lines
  end
  function c.timer_count()
    local n = 0
    for _ in pairs(c.timers) do n = n + 1 end
    return n
  end
  return c
end


-- A Unity-like exchange as the event script 0xdc9 (zone 230) runs it: the item list; an item one at a time asks
-- "Wow, ..." (waits), then "Buy ...?" Yes / No; Yes hands it over and says a line (waits), then the list again. Not
-- enough accolades: a line (waits), the list. A stackable: "And how many ...? (1 to N)" (the input window follows),
-- N the most the accolades buy, up to a stack. `powder`: the Silent Oil row is Prize Powder instead, written as the
-- real menu writes it (the log name and the cost), its N up to 80 stacks of 99 as the script's.
local function exchange(c, accolades, powder)
  local LIST = { "Return to previous selection.", "Acheron Shield", "Dark Ring", "Silent Oil", "Next page." }
  local PRICE, ID = { ["Acheron Shield"] = 1000, ["Dark Ring"] = 500, ["Silent Oil"] = 10 },
    { ["Acheron Shield"] = 12345, ["Dark Ring"] = 100, ["Silent Oil"] = 5555 }
  local STACKABLE, MOST = "Silent Oil", 12
  if powder then
    STACKABLE, MOST = powder, 7920
    LIST[4], PRICE[powder], ID[powder] = powder, 10, 5945
  end
  local ex = { state = "list", accolades = accolades }
  local function text(t) return { text = { lines = { t }, waiting = true, open = 1 } } end
  function ex.view()
    if ex.state == "list" then return { menu = { question = "Which item?", options = LIST, cursor = 1 } } end
    if ex.state == "wow" then return text("Urbiolaine : Wow, are you sure you want to waste your accolades on those?") end
    if ex.state == "confirm" then
      return { menu = { question = "Buy an " .. ex.item .. "?", options = { "Yes, please. (Cost: 1000 accolades)", "No, thank you." }, cursor = 1 } }
    end
    if ex.state == "poor" then return text("Urbiolaine : And you don't even have enough accolades! Ugh, what did I expect...") end
    if ex.state == "done" then return text("Urbiolaine : That's fine. I didn't want your stinking accolades anyway.") end
    if ex.state == "howmany" then
      return text(("Urbiolaine : And how many would you like? (1 to %d)"):format(math.min(MOST, ex.accolades // 10)))
    end
  end
  -- The player at the input window: types the next of `ex.types` (0 cancels), as the script then sells them.
  ex.types = {}
  function ex.tick()
    if ex.state ~= "howmany" or #ex.types == 0 then return end
    local n = table.remove(ex.types, 1)
    if n == 0 then
      ex.state = "list"
      return
    end
    ex.accolades = ex.accolades - n * PRICE[ex.item]
    local slot = 0
    for _, it in ipairs(c.items) do slot = math.max(slot, it.slot) end
    c.items[#c.items + 1] = item(slot + 1, ID[ex.item], n)
    ex.state = "done"
  end
  function ex.choose(i)
    if ex.state == "list" then
      ex.item = LIST[i]
      if ex.item == STACKABLE then ex.state = "howmany"
      elseif ex.accolades < PRICE[ex.item] then ex.state = "poor"
      else ex.state = "wow" end
    elseif ex.state == "confirm" then
      if i == 1 then
        ex.accolades = ex.accolades - PRICE[ex.item]
        local slot = 0
        for _, it in ipairs(c.items) do slot = math.max(slot, it.slot) end
        c.items[#c.items + 1] = item(slot + 1, ID[ex.item], 1)
        ex.state = "done"
      else
        ex.state = "list"
      end
    end
  end
  function ex.advance()
    if ex.state == "wow" then ex.state = "confirm"
    elseif ex.state == "poor" or ex.state == "done" then ex.state = "list" end
  end
  c.ex = ex
  return ex
end

-- A Sparks exchange as Rolandienne's event 0x3e3 (zone 230) runs it: the list ("Name. (cost)"); an item picked asks
-- "Receive how many?" by word if it stacks, then says "Are you sure you want to expend N sparks ...?" (waits),
-- then "Make the exchange?" Yes. / No.; Yes hands it over (unless the sparks are short) and shows the list again.
local function sparks(c, points)
  local LIST = { "Acheron shield. (3000)", "Silent oil. (5)", "Next page.", "None." }
  local PRICE, ID = { 3000, 5 }, { 12345, 5555 }
  local ex = { state = "list", points = points, cursor = 1 }
  function ex.view()
    if ex.state == "list" then return { menu = { question = "Exchange up to 100000 Spa.", options = LIST, cursor = ex.cursor } } end
    if ex.state == "howmany" then
      return { menu = { question = "Receive how many?", options = { "One. (5 sparks)", "Three. (15 sparks)",
        "Twelve. (60 sparks)", "Thirty-six. (180 sparks)", "None." }, cursor = 1 } }
    end
    if ex.state == "sure" then
      return { text = { lines = { ("Are you sure you want to expend %d sparks of eminence on this?"):format(ex.cost) }, waiting = true, open = 1 } }
    end
    if ex.state == "confirm" then return { menu = { question = "Make the exchange?", options = { "Yes.", "No." }, cursor = 1 } } end
  end
  function ex.choose(i)
    if ex.state == "list" then
      ex.k, ex.n = i, 1
      if i == 2 then ex.state = "howmany" else ex.cost, ex.state = PRICE[i], "sure" end
    elseif ex.state == "howmany" then
      ex.n = ({ 1, 3, 12, 36 })[i]
      ex.cost, ex.state = ex.n * PRICE[ex.k], "sure"
    elseif ex.state == "confirm" then
      if i == 1 and ex.points >= ex.cost then
        ex.points = ex.points - ex.cost
        local slot = 0
        for _, it in ipairs(c.items) do slot = math.max(slot, it.slot) end
        c.items[#c.items + 1] = item(slot + 1, ID[ex.k], ex.n)
      end
      ex.state = "list"
    end
  end
  function ex.advance()
    if ex.state == "sure" then ex.state = "confirm" end
  end
  c.ex = ex
  return ex
end

local BAG = { item(1, 922, 12), item(2, 17, 3), item(3, 922, 5), item(4, 4096, 12) }

return {
  ["add by name goes on the global list, with local on the character's"] = function()
    local c = client()
    T.equal(c.run("add local bat wing"), { "[junk] Bat Wing is on your list: every stack is sold." })
    T.equal(c.run("add Ash Log"), { "[junk] Ash Log is on the global list: every stack is sold." })
    T.equal(c.character.items, { ["922"] = { keep = 0 } })
    T.equal(c.account.items, { ["17"] = { keep = 0 } })
    T.equal(c.saves, 2)
    T.equal(c.run("add local Bat Wing"), { "[junk] Bat Wing is already on your list." })
    T.equal(c.saves, 2)
  end,
  ["add by id; an unknown name or id, a pattern and a shared name are refused"] = function()
    local c = client()
    T.equal(c.run("add local 4096"), { "[junk] Fire Crystal is on your list: every stack is sold." })
    T.equal(c.run("add local dragon"), { '[junk] No item is called "dragon". Give its exact name or its id.' })
    T.equal(c.run("add local bat*"), { '[junk] No item is called "bat*". Give its exact name or its id.' })
    T.equal(c.run("add local 5"), { '[junk] No item is called "5". Give its exact name or its id.' })
    T.equal(c.run("add local ring"), { '[junk] "ring" is 2 items (ids 100, 101). Add the one you mean by its id.' })
    T.equal(c.character.items, { ["4096"] = { keep = 0 } })
  end,
  ["a name the tables lack is tried against what you hold"] = function()
    local c = client()
    c.held["a bat wing"] = { item(1, 922, 12), item(3, 922, 5) }
    T.equal(c.run("add local a bat wing"), { "[junk] Bat Wing is on your list: every stack is sold." })
  end,
  ["add without a name takes the item the cursor is on"] = function()
    local c = client()
    T.equal(c.run("add local"), { "[junk] Put the cursor on an item, or give its name." })
    c.highlighted = { window = "magic", kind = "spell", id = 922 }
    T.equal(c.run("add local"), { "[junk] Put the cursor on an item, or give its name." })
    c.highlighted = { window = "items", kind = "item", id = 922, bag = 0, slot = 1 }
    T.equal(c.run("add"), { "[junk] Bat Wing is on the global list: every stack is sold." })
    T.equal(c.account.items, { ["922"] = { keep = 0 } })
  end,
  ["keep adds an item that is not listed and changes one that is"] = function()
    local c = client()
    T.equal(c.run("keep local 12 Bat Wing"), { "[junk] Bat Wing is on your list: all but 12 are sold." })
    T.equal(c.run("keep local 5 bat wing"), { "[junk] Bat Wing is on your list: all but 5 are sold." })
    T.equal(c.run("keep local 0 bat wing"), { "[junk] Bat Wing is on your list: every stack is sold." })
    T.equal(c.character.items, { ["922"] = { keep = 0 } })
    c.highlighted = { window = "items", kind = "item", id = 17 }
    T.equal(c.run("keep 3"), { "[junk] Ash Log is on the global list: all but 3 are sold." })
  end,
  ["keep local on a global item makes the character's own entry"] = function()
    local c = client({ account = { items = { ["922"] = { keep = 0 } } } })
    c.run("keep local 5 Bat Wing")
    T.equal(c.account.items, { ["922"] = { keep = 0 } })
    T.equal(c.character.items, { ["922"] = { keep = 5 } })
  end,
  ["drop marks an item to be dropped; add marks it to be sold again"] = function()
    local c = client()
    T.equal(c.run("drop local Bat Wing"), { "[junk] Bat Wing is on your list: every stack is dropped." })
    T.equal(c.character.items, { ["922"] = { keep = 0, drop = true } })
    T.equal(c.run("drop local bat wing"), { "[junk] Bat Wing is already on your list." })
    T.equal(c.run("keep local 12 bat wing"), { "[junk] Bat Wing is on your list: all but 12 are dropped." })
    T.equal(c.run("add local bat wing"), { "[junk] Bat Wing is on your list: all but 12 are sold." })
    T.equal(c.character.items, { ["922"] = { keep = 12 } })
    c.highlighted = { window = "items", kind = "item", id = 17 }
    T.equal(c.run("drop"), { "[junk] Ash Log is on the global list: every stack is dropped." })
    T.equal(c.account.items, { ["17"] = { keep = 0, drop = true } })
  end,
  ["an item no shop buys is refused by add and keep, and taken by drop"] = function()
    local c = client()
    local no = "[junk] Moldy Ring cannot be sold to a shop. /junk drop puts it on the list to be dropped."
    T.equal(c.run("add local Moldy Ring"), { no })
    T.equal(c.run("keep local 1 Moldy Ring"), { no })
    c.run("")
    T.equal(c.type("moldy ring"), { no })
    T.equal(c.character.items, {})
    T.equal(c.run("drop local Moldy Ring"), { "[junk] Moldy Ring is on your list: every stack is dropped." })
    T.equal(c.run("keep local 1 Moldy Ring"), { "[junk] Moldy Ring is on your list: all but 1 are dropped." })
    T.equal(c.run("add local Moldy Ring"), { no })
    T.equal(c.character.items, { ["555"] = { keep = 1, drop = true } })
    T.equal(c.cells(), { "Moldy Ring | drop, keep 1 | Character" })
  end,
  ["remove"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 0 } } } })
    T.equal(c.run("remove Bat Wing"), { "[junk] Bat Wing is not on the global list." })
    T.equal(c.run("remove local Bat Wing"), { "[junk] Bat Wing is off your list." })
    T.equal(c.character.items, {})
  end,
  ["list prints both lists"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 5 }, ["17"] = { keep = 0 } } } })
    T.equal(c.run("list"), { "[junk] Character: Ash Log (sell all), Bat Wing (sell, keep 5)", "[junk] Global: empty" })
  end,
  ["help and an unknown word"] = function()
    local c = client()
    T.equal(c.run("help"), { "[junk] /junk", "[junk] /junk sell" })
    T.equal(c.run("bogus"), { '[junk] Unknown command "bogus". Try /junk help.' })
  end,

  ["sell: needs a shop and something listed"] = function()
    local c = client({ items = BAG })
    T.equal(c.run("sell"), { "[junk] Open an NPC shop first." })
    c.shop = {}
    T.equal(c.run("sell"), { "[junk] Nothing on your lists to sell or drop." })
    T.equal(c.sold, {})
  end,
  ["sell: both lists, the character's keep count winning, paced"] = function()
    local c = client({ items = BAG, shop = {}, character = { items = { ["922"] = { keep = 12 } } },
      account = { items = { ["922"] = { keep = 0 }, ["17"] = { keep = 0 } } } })
    T.equal(c.run("sell"), { "[junk] Sold 2 stacks of 2 items." })
    T.equal(c.sold, { { slot = 3, count = 5 }, { slot = 2, count = 3 } })
    T.equal(c.sleeps, { 1.5 })
  end,
  ["sell: a dry run prints each sale at the same pace and sells nothing"] = function()
    local c = client({ items = BAG, shop = {}, settings = { dry_run = true },
      character = { items = { ["922"] = { keep = 0 }, ["17"] = { keep = 0 } } } })
    T.equal(c.run("sell"), {
      "[junk] Dry run: would sell 5 Bat Wing.", "[junk] Dry run: would sell 12 Bat Wing.",
      "[junk] Dry run: would sell 3 Ash Log.", "[junk] Dry run: would have sold 3 stacks of 2 items.",
    })
    T.equal(c.sold, {})
    T.equal(c.sleeps, { 1.5, 1.5 })
  end,
  ["sell: items marked to drop are dropped in the same run, whole stacks only"] = function()
    local c = client({ items = { item(1, 922, 12), item(2, 555, 1), item(3, 17, 3), item(4, 17, 12) }, shop = {},
      character = { items = { ["922"] = { keep = 0 }, ["555"] = { keep = 0, drop = true }, ["17"] = { keep = 5, drop = true } } } })
    T.equal(c.run("sell"), { "[junk] Sold 1 stack of 1 item, dropped 2 stacks of 2 items." })
    T.equal(c.sold, { { slot = 1, count = 12 } })
    T.equal(c.dropped, { 2, 3 })
    T.equal(c.sleeps, { 1.5, 1.5 })
  end,
  ["sell: a dry run prints the drops too and drops nothing"] = function()
    local c = client({ items = { item(1, 922, 12), item(2, 555, 1) }, shop = {}, settings = { dry_run = true },
      character = { items = { ["922"] = { keep = 0 }, ["555"] = { keep = 0, drop = true } } } })
    T.equal(c.run("sell"), {
      "[junk] Dry run: would sell 12 Bat Wing.", "[junk] Dry run: would drop 1 Moldy Ring.",
      "[junk] Dry run: would have sold 1 stack of 1 item, dropped 1 stack of 1 item.",
    })
    T.equal(c.sold, {})
    T.equal(c.dropped, {})
  end,
  ["sell: an item to sell that no shop buys is left alone and named, in auto mode too"] = function()
    local stored = { items = { ["555"] = { keep = 0 }, ["922"] = { keep = 0 } } }
    local skip = "[junk] Moldy Ring cannot be sold to a shop: left alone. /junk drop marks it to be dropped."
    local c = client({ items = { item(1, 922, 12), item(2, 555, 1) }, shop = {}, account = stored })
    T.equal(c.run("sell"), { skip, "[junk] Sold 1 stack of 1 item." })
    T.equal(c.sold, { { slot = 1, count = 12 } })
    T.equal(c.dropped, {})
    T.equal(c.run("list")[2], "[junk] Global: Bat Wing (sell all), Moldy Ring (can't sell)")
    c = client({ items = { item(2, 555, 1) }, settings = { mode = "Auto" }, account = stored })
    c.shop = {}
    T.equal(c.tick(), { skip })
    T.equal(c.sold, {})
  end,
  ["sell: a stack to drop that changed size while the run waited is passed over"] = function()
    local c = client({ items = { item(1, 922, 12), item(2, 17, 3) }, shop = {},
      character = { items = { ["922"] = { keep = 0 }, ["17"] = { keep = 0, drop = true } } } })
    c.on_sleep = function() c.items = { item(2, 17, 5) } end
    T.equal(c.run("sell"), { "[junk] Sold 1 stack of 1 item." })
    T.equal(c.dropped, {})
  end,
  ["sell: stops when the shop closes"] = function()
    local c = client({ items = BAG, shop = {}, character = { items = { ["922"] = { keep = 0 }, ["17"] = { keep = 0 } } } })
    c.on_sleep = function(n) if n == 2 then c.shop = nil end end
    T.equal(c.run("sell"), { "[junk] The shop closed: stopped.", "[junk] Sold 2 stacks of 1 item." })
    T.equal(c.sold, { { slot = 3, count = 5 }, { slot = 1, count = 12 } })
  end,
  ["sell: a stack that changed while the run waited is passed over"] = function()
    local c = client({ items = { item(1, 922, 12), item(3, 922, 5) }, shop = {},
      character = { items = { ["922"] = { keep = 0 } } } })
    c.on_sleep = function() c.items = { item(1, 17, 3), item(3, 922, 5) } end
    T.equal(c.run("sell"), { "[junk] Sold 1 stack of 1 item." })
    T.equal(c.sold, { { slot = 3, count = 5 } })
  end,
  ["sell: a second run while one is going is refused"] = function()
    local c = client({ items = BAG, shop = {}, character = { items = { ["922"] = { keep = 0 } } } })
    local inner
    c.on_sleep = function()
      c.on_sleep = nil
      local outer = c.lines
      inner = c.run("sell")
      c.lines = outer
    end
    c.run("sell")
    T.equal(inner, { "[junk] A sell run is already going." })
    T.equal(#c.sold, 2)
  end,

  ["manual mode has no timer"] = function()
    local c = client({ items = BAG, character = { items = { ["922"] = { keep = 0 } } } })
    T.equal(c.timer_count(), 0)
    c.shop = {}
    c.tick()
    T.equal(c.sold, {})
  end,
  ["auto mode sells once each time a shop opens, and says nothing with nothing to sell"] = function()
    local c = client({ items = BAG, settings = { mode = "Auto" }, character = { items = { ["17"] = { keep = 0 } } } })
    T.equal(c.timer_count(), 1)
    T.equal(c.tick(), {})
    c.shop = {}
    T.equal(c.tick(), { "[junk] Sold 1 stack of 1 item." })
    T.equal(c.tick(), {})
    T.equal(c.sold, { { slot = 2, count = 3 } })
    c.shop = nil
    c.tick()
    c.shop = {}
    c.items = {}
    T.equal(c.tick(), {})
    T.equal(#c.sold, 1)
  end,
  ["auto mode respects the dry run"] = function()
    local c = client({ items = BAG, settings = { mode = "Auto", dry_run = true },
      character = { items = { ["17"] = { keep = 0 } } } })
    c.shop = {}
    T.equal(c.tick(), { "[junk] Dry run: would sell 3 Ash Log.", "[junk] Dry run: would have sold 1 stack of 1 item." })
    T.equal(c.sold, {})
  end,
  ["switching the mode starts and stops the timer; a shop already open is not sold to"] = function()
    local c = client({ items = BAG, shop = {}, character = { items = { ["17"] = { keep = 0 } } } })
    c.set("mode", "Auto")
    T.equal(c.timer_count(), 1)
    c.tick()
    T.equal(c.sold, {})
    c.set("dry_run", true)
    T.equal(c.timer_count(), 1)
    c.set("mode", "Manual")
    T.equal(c.timer_count(), 0)
  end,

  ["the window lists both lists and /junk toggles it"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 5 } } }, account = { items = { ["17"] = { keep = 0 } } } })
    c.run("")
    assert(c.open.lists)
    T.equal(c.cells(), { "Ash Log | sell all | Global", "Bat Wing | sell, keep 5 | Character" })
    c.run("")
    assert(not c.open.lists)
  end,
  ["choosing a row asks what to do with it"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 5 } } },
      account = { items = { ["17"] = { keep = 0, drop = true } } } })
    c.run("")
    local p = c.choose(2)
    T.equal(p.text, "Bat Wing (your list): sell, keep 5")
    T.equal(p.buttons, { "Remove", "To Global", "Drop", "Keep -1", "Keep +1", "Keep +12" })
    p = c.choose(1)
    T.equal(p.text, "Ash Log (the global list): drop all")
    T.equal(p.buttons, { "Remove", "To Character", "Sell", "Keep -1", "Keep +1", "Keep +12" })
    T.equal(c.choose(3), nil)
    c.press(2, nil)
    T.equal(c.character.items, { ["922"] = { keep = 5 } })
    T.equal(c.saves, 0)
  end,
  ["the prompt's buttons act on the chosen row"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 5 } } }, account = { items = { ["17"] = { keep = 0 } } } })
    c.run("")
    c.press(2, 5)
    c.press(2, 6)
    c.press(2, 4)
    T.equal(c.character.items, { ["922"] = { keep = 17 } })
    c.press(1, 4)
    T.equal(c.account.items, { ["17"] = { keep = 0 } })
    c.press(2, 2)
    T.equal(c.character.items, {})
    T.equal(c.account.items, { ["17"] = { keep = 0 }, ["922"] = { keep = 17 } })
    T.equal(c.cells(), { "Ash Log | sell all | Global", "Bat Wing | sell, keep 17 | Global" })
    T.equal(c.cursor, 2)
    c.press(1, 1)
    T.equal(c.cells(), { "Bat Wing | sell, keep 17 | Global" })
    c.press(5, 1)
    T.equal(c.prompt, nil)
    T.equal(c.cells(), { "Bat Wing | sell, keep 17 | Global" })
    assert(c.saves >= 5)
  end,
  ["the prompt's Sell / Drop button switches the rule, but never to selling what no shop buys"] = function()
    local c = client({ character = { items = { ["922"] = { keep = 5 }, ["555"] = { keep = 0, drop = true } } } })
    c.run("")
    T.equal(c.cells(), { "Bat Wing | sell, keep 5 | Character", "Moldy Ring | drop all | Character" })
    c.press(1, 3)
    T.equal(c.character.items["922"], { keep = 5, drop = true })
    c.press(1, 2)
    T.equal(c.account.items, { ["922"] = { keep = 5, drop = true } })
    c.press(1, 3)
    T.equal(c.account.items, { ["922"] = { keep = 5 } })
    c.lines = {}
    c.press(2, 3)
    T.equal(c.lines, { "[junk] Moldy Ring cannot be sold to a shop." })
    T.equal(c.character.items, { ["555"] = { keep = 0, drop = true } })
  end,
  ["the window's Add line adds to the global list and clears itself"] = function()
    local c = client()
    c.run("")
    T.equal(c.type("  bat wing "), { "[junk] Bat Wing is on the global list: every stack is sold." })
    T.equal(c.cells(), { "Bat Wing | sell all | Global" })
    T.equal(c.updates[1], { element = "add", fields = { text = "" } })
    T.equal(c.type("dragon"), { '[junk] No item is called "dragon". Give its exact name or its id.' })
  end,
  ["trade hands the named items to the targeted NPC, in one trade"] = function()
    local c = client({ items = { item(1, 4096, 12), item(2, 922, 5), item(3, 4096, 2) },
      target = { id = 0x110f801, name = "Apururu", kind = "npc" } })
    T.equal(c.trade("1 fire crystal, 2 bat wing"), { "[junk] Traded 1 Fire Crystal, 2 Bat Wing to Apururu." })
    T.equal(c.traded, { { npc = 0x110f801, items = { { slot = 3, count = 1 }, { slot = 2, count = 2 } } } })
  end,
  ["trade: no NPC targeted, too few held, the client refusing, and a dry run trade nothing"] = function()
    local npc = { id = 7, name = "Apururu", kind = "npc" }
    local c = client({ items = { item(1, 4096, 12) } })
    T.equal(c.trade("fire crystal"), { "[junk] Target the NPC to trade to first." })
    c.target = { id = 8, name = "Rabbit", kind = "mob" }
    T.equal(c.trade("fire crystal"), { "[junk] Target the NPC to trade to first." })
    c.target = npc
    T.equal(c.trade("13 fire crystal"),
      { "[junk] You have only 12 Fire Crystal (free to trade), not 13. Nothing traded." })
    c.trade_error = "actions.trade: too far away"
    T.equal(c.trade("fire crystal"), { "[junk] Could not trade: too far away." })
    c.trade_error = nil
    c.set("dry_run", true)
    T.equal(c.trade("*crystal"), { "[junk] Dry run: would trade 12 Fire Crystal to Apururu." })
    T.equal(c.traded, {})
  end,
  ["trade says what did not fit in the 8 places"] = function()
    local bag = {}
    for i = 1, 9 do bag[i] = item(i, 4096, 12) end
    local c = client({ items = bag, target = { id = 7, name = "Apururu", kind = "npc" } })
    T.equal(c.trade("*crystal"), { "[junk] Traded 96 Fire Crystal to Apururu.",
      "[junk] A trade holds 8 stacks; not in this one: 12 Fire Crystal." })
    T.equal(#c.traded[1].items, 8)
  end,
  ["buy 12 silent oil: one purchase of 12"] = function()
    local c = client({ gil = 1000, shop = { { index = 1, item = 5555, price = 20 }, { index = 2, item = 4096, price = 9 } } })
    T.equal(c.buy("12 silent oil"), { "[junk] Bought 12 Silent Oil for 240 gil." })
    T.equal(c.bought, { { row = 1, count = 12 } })
    T.equal(c.gil, 760)
  end,
  ["buy 30: a stack at a time, PACE apart"] = function()
    local c = client({ gil = 1000, shop = { { index = 1, item = 5555, price = 20 } } })
    T.equal(c.buy("30 silent oil"), { "[junk] Bought 30 Silent Oil for 600 gil." })
    T.equal(c.bought, { { row = 1, count = 12 }, { row = 1, count = 12 }, { row = 1, count = 6 } })
    T.equal(c.sleeps, { 1.5, 1.5 })
  end,
  ["buy all: until the gil or the inventory runs out"] = function()
    local c = client({ gil = 2500, bag_size = 80, shop = { { index = 3, item = 12345, price = 1000 } } })
    T.equal(c.buy("all acheron shield"), { "[junk] Bought 2 Acheron Shield for 2000 gil; out of gil." })
    T.equal(c.bought, { { row = 3, count = 1 }, { row = 3, count = 1 } })
    local full = {}
    for i = 1, 78 do full[i] = item(i, 17, 1) end
    c = client({ gil = 100000, bag_size = 80, items = full, shop = { { index = 3, item = 12345, price = 1000 } } })
    T.equal(c.buy("max acheron shield"), { "[junk] Bought 2 Acheron Shield for 2000 gil; your inventory is full." })
  end,
  ["buy: several matches are listed with their ids; nothing matched; no shop; too little gil; refused"] = function()
    local shop = { { index = 1, item = 4096, price = 9 }, { index = 2, item = 4097, price = 9 } }
    local c = client({ gil = 5, shop = shop })
    T.equal(c.buy("*crystal"), { '[junk] "*crystal" matches 2 items: Fire Crystal (id 4096, 9 gil), Ice Crystal (id 4097, 9 gil). Name one, or buy by id.' })
    T.equal(c.buy("silent oil"), { '[junk] This shop sells no "silent oil".' })
    T.equal(c.buy("4097"), { "[junk] Bought no Ice Crystal: out of gil." })
    c.gil = 100
    c.refuse_buy = true
    T.equal(c.buy("3 4097"), { "[junk] Bought no Ice Crystal: the shop sold nothing more." })
    c.shop = nil
    T.equal(c.buy("fire crystal"), { "[junk] Open an NPC shop, or an exchange's item list (Sparks, Unity), first." })
    T.equal(c.buy("12"), { "[junk] Open an NPC shop, or an exchange's item list (Sparks, Unity), first." })
  end,
  ["buy with no name: the row the cursor is on in the shop's list"] = function()
    local c = client({ gil = 1000, shop = { { index = 1, item = 5555, price = 20 }, { index = 2, item = 4096, price = 9 } } })
    T.equal(c.buy("max"), { "[junk] Put the cursor on an item in the shop's list, or give its name." })
    c.highlighted = { window = "shop", kind = "item", id = 4096 }
    T.equal(c.buy(""), { "[junk] Bought 1 Fire Crystal for 9 gil." })
    T.equal(c.bought, { { row = 2, count = 1 } })
    c.highlighted = { window = "items", kind = "item", id = 4096, bag = 0, slot = 4 }
    T.equal(c.buy("max"), { "[junk] Put the cursor on an item in the shop's list, or give its name." })
  end,
  ["buy in a dry run buys nothing and counts its own gil"] = function()
    local c = client({ gil = 50, settings = { dry_run = true }, shop = { { index = 1, item = 5555, price = 20 } } })
    T.equal(c.buy("max silent oil"), { "[junk] Dry run: would buy 2 Silent Oil for 40 gil.",
      "[junk] Dry run: would have bought 2 Silent Oil for 40 gil; out of gil." })
    T.equal(c.bought, {})
  end,
  ["buy at an exchange: picks the item, says yes, until the count"] = function()
    local c = client()
    local ex = exchange(c, 5000)
    T.equal(c.buy("2 acheron shield"), { '[junk] Bought 2 "Acheron Shield".' })
    T.equal(c.chosen, { 2, 1, 2, 1 })
    T.equal(ex.accolades, 3000)
    T.equal(ex.state, "list")
  end,
  ["buy a stackable at an exchange: says what to type, a prompt at a time, and counts what came"] = function()
    local c = client()
    local ex = exchange(c, 5000)
    ex.types = { 12, 8 }
    T.equal(c.buy("20 silent oil"), {
      "[junk] Type 12 and press Enter (the NPC allows 1 to 12).",
      "[junk] Type 8 and press Enter (the NPC allows 1 to 12).",
      '[junk] Bought 20 "Silent Oil".' })
    T.equal(ex.accolades, 4800)
    T.equal(ex.state, "list")
  end,
  ["buy a stackable at an exchange: the free slots cap it; a cancel; max"] = function()
    local c = client({ items = { item(1, 5555, 3) }, bag_size = 2 })
    local ex = exchange(c, 5000)
    ex.types = { 12 }
    T.equal(c.buy("max silent oil"), {
      "[junk] Type 12 and press Enter (the NPC allows 1 to 12).",
      '[junk] Bought 12 "Silent Oil"; your inventory is full.' })
    c = client()
    ex = exchange(c, 5000)
    ex.types = { 0 }
    T.equal(c.buy("5 silent oil"), {
      "[junk] Type 5 and press Enter (the NPC allows 1 to 12).",
      '[junk] Bought 0 of 5 "Silent Oil"; nothing arrived; the NPC said "Urbiolaine : And how many would you like? (1 to 12)".' })
    c = client()
    ex = exchange(c, 25)
    ex.types = { 2 }
    T.equal(c.buy("max silent oil"), {
      "[junk] Type 2 and press Enter (the NPC allows 1 to 2).",
      '[junk] Bought 2 "Silent Oil"; the NPC allows none (out of points, or at a limit); press Escape to leave the quantity window.' })
  end,
  ["buy a stackable at an exchange: the free slots cap it with none held, by the menu's log name"] = function()
    local bag = {}
    for i = 1, 77 do bag[i] = item(i, 17, 1) end
    local c = client({ items = bag })
    local ex = exchange(c, 50000, "Pinch of prize powder: 10 acc.")
    ex.types = { 0 }
    T.equal(c.buy("max *prize powder")[1], "[junk] Type 297 and press Enter (the NPC allows 1 to 5000).")
    -- An item the tables do not have: the N alone, saying so.
    c = client({ items = bag })
    ex = exchange(c, 50000, "Kupo nut: 10 acc.")
    ex.types = { 0 }
    T.equal(c.buy("max kupo nut")[1], "[junk] Type 5000 and press Enter (the NPC allows 1 to 5000; "
      .. "the item's stack size is not known, so check that it fits).")
  end,
  ["buy all at an exchange: until the points run out, quoting the NPC"] = function()
    local c = client()
    exchange(c, 2500)
    T.equal(c.buy("all acheron*"), { '[junk] Bought 2 "Acheron Shield"; nothing arrived; the NPC said "Urbiolaine : And you don\'t even have enough accolades! Ugh, what did I expect..."' .. "." })
  end,
  ["buy at Sparks: the name without its period, the highlighted row, the count menu"] = function()
    local c = client()
    local ex = sparks(c, 10000)
    T.equal(c.buy("2 acheron shield"), { '[junk] Bought 2 "Acheron shield. (3000)".' })
    T.equal(ex.points, 4000)
    c = client()
    ex = sparks(c, 10000)
    T.equal(c.buy("max"), { '[junk] Bought 3 "Acheron shield. (3000)"; nothing arrived; the NPC said "Are you sure you want to expend 3000 sparks of eminence on this?".' })
    c = client()
    ex = sparks(c, 1000)
    ex.cursor = 2
    T.equal(c.buy("max"), { '[junk] Bought 180 "Silent oil. (5)"; nothing arrived; the NPC said "Are you sure you want to expend 180 sparks of eminence on this?".' })
    c = client()
    ex = sparks(c, 1000)
    T.equal(c.buy("15 silent oil"), { '[junk] Bought 15 "Silent oil. (5)".' })
    T.equal(c.chosen, { 2, 3, 1, 2, 2, 1 })
    ex.cursor = 3
    T.equal(c.buy("max"), { "[junk] Put the cursor on an item in the list, or give its name." })
  end,
  ["buy at an exchange: a full inventory, a stackable, several matches, none, a dry run"] = function()
    local full = {}
    for i = 1, 80 do full[i] = item(i, 17, 1) end
    local c = client({ items = full })
    exchange(c, 5000)
    T.equal(c.buy("acheron shield"), { '[junk] Bought 0 of 1 "Acheron Shield"; your inventory is full.' })
    c = client()
    exchange(c, 5000)
    c = client()
    exchange(c, 5000)
    T.equal(c.buy("*r*"), { '[junk] "*r*" matches 3 items: Return to previous selection.; Acheron Shield; Dark Ring. Name one.' })
    T.equal(c.buy("kupo"), { '[junk] No item in this menu is "kupo". Only the items showing can be bought: page to it first.' })
    c.set("dry_run", true)
    T.equal(c.buy("max dark ring"), { '[junk] Dry run: would buy as many as allowed of "Dark Ring" from this menu.' })
    T.equal(c.chosen, {})
  end,
}
