-- Junk: a list of items to sell to NPC shops (or to drop), on /junk sell or as a shop opens; /trade, which hands
-- items to the targeted NPC; and /buy, which buys from the open NPC shop.
--
-- The command's words, the lists, what a run sells and the name matching live in lib/junk.lua (plain Lua, tested
-- under test/); this file is the glue to the client: storage for the two lists, res.name for the item names,
-- game.shop and game.items for the shop and the bag, actions.sell, the timer of Auto mode, and the window.
local junk = require("lib.junk")

local PREFIX = "[junk] "
local INVENTORY = 0
-- Seconds between two sales (Sell and Hand In's pace), and between two looks for an open shop in Auto mode.
local PACE = 1.5
local WATCH = 0.5
-- The item ids walked for the name index, and how many between two pauses.
local LAST_ID = 0x7FFF
local SLICE = 2000
local WIN = "lists"

local function say(line)
  chat.add(PREFIX .. line)
end

--------------------------------------------------------------------------------------------------------------------
-- The lists: the character's in storage.character, the shared one in storage.account. Read afresh each time (the
-- character's table is another one after a character switch).
--------------------------------------------------------------------------------------------------------------------

local function list(scope)
  local s = scope == "global" and storage.account or storage.character
  s.items = junk.tidy(s.items)
  return s.items
end

local SCOPE_NAME = { character = "your list", global = "the global list" }
local SCOPE_CELL = { character = "Character", global = "Global" }

--------------------------------------------------------------------------------------------------------------------
-- Item names
--------------------------------------------------------------------------------------------------------------------

local function name_of(id)
  local n = res.name("item", id)
  return (n and n ~= "") and n or ("item " .. id)
end

-- No NPC shop buys it (its flags say so; an item the tables do not have counts as sellable).
local function cannot_sell(id)
  local r = res.item(id)
  return junk.unsellable(id, r and r.flags)
end

-- Every item's name -> ids, built on the first lookup in slices (as Auction Desk's). Not kept while it is empty:
-- just after login the names may not be loaded.
local index
local function names()
  if index then return index end
  local built = {}
  for id = 1, LAST_ID do
    junk.index_add(built, res.name("item", id), id)
    if id % SLICE == 0 then sleep(0.01) end
  end
  if next(built) then index = built end
  return built
end

-- The one item a typed name means, or nil having said why. A name the tables do not have is tried against what
-- you hold (the client's own matching, which knows the log names too).
local function item_named(text)
  local ids = junk.resolve(names(), text)
  if tonumber(text) and ids[1] and not res.item(ids[1]) then ids = {} end
  if #ids == 0 and not tonumber(text) then
    local seen = {}
    for _, it in ipairs(game.find_items(text)) do
      if not seen[it.id] then
        seen[it.id] = true
        ids[#ids + 1] = it.id
      end
    end
  end
  if #ids == 1 then return ids[1] end
  if #ids == 0 then
    say(('No item is called "%s". Give its exact name or its id.'):format(text))
  else
    table.sort(ids)
    say(('"%s" is %d items (ids %s). Add the one you mean by its id.'):format(text, #ids, table.concat(ids, ", ")))
  end
end

-- The item the cursor is on in a game window, or nil having said so.
local function item_highlighted()
  local h = ui.native.highlighted()
  if h and h.kind == "item" then return h.id end
  say("Put the cursor on an item, or give its name.")
end

--------------------------------------------------------------------------------------------------------------------
-- The window: both lists as rows. Enter (the controller's confirm) on a row asks what to do with it, in a prompt
-- of buttons. The choices are not a row of buttons under the list: Down only leaves a list from its last row, so
-- from a controller such buttons could never act on any row but the last.
--------------------------------------------------------------------------------------------------------------------

local view = { at = 1 }

-- An entry's rule as the window and the log word it: "sell all", "sell, keep 12", "drop all", "can't sell".
local function rule(e)
  if not e.drop and cannot_sell(e.id) then return "can't sell" end
  local verb = e.drop and "drop" or "sell"
  return e.keep > 0 and ("%s, keep %d"):format(verb, e.keep) or (verb .. " all")
end

local function entries()
  return junk.rows(list("character"), list("global"), name_of)
end

local function rows(es)
  local out = {}
  for i, e in ipairs(es) do
    out[i] = {
      cells = { e.name, rule(e), SCOPE_CELL[e.scope] },
      icon = { kind = "item", id = e.id },
      items = { [1] = e.id },
    }
  end
  return out
end

-- Redraws the open window, the cursor on the entry (id, scope) when given, else where it was.
local function refresh(id, scope)
  if not ui.is_open(WIN) then return end
  local es = entries()
  for i, e in ipairs(es) do
    if e.id == id and e.scope == scope then view.at = i end
  end
  view.at = math.max(1, math.min(view.at, #es))
  ui.update(WIN, "items", { rows = rows(es), at = view.at })
end

local function changed(id, scope)
  storage.save()
  refresh(id, scope)
end

local function open()
  local es = entries()
  view.at = math.max(1, math.min(view.at, #es))
  ui.window(WIN, {
    title = "Junk", width = 560,
    help = "Items sold to NPC shops (or dropped) by /junk sell, or as a shop opens in Auto mode. Choose an item to change or remove it; type an exact name under the list to add one.",
    elements = {
      { type = "list", id = "items", rows = rows(es), height = 12, at = view.at,
        columns = { { title = "Item" }, { title = "Rule", width = 120 }, { title = "List", width = 90 } } },
      { type = "input", id = "add", label = "Add to the global list", text = "", max = 60 },
    },
  })
  ui.open(WIN)
end

--------------------------------------------------------------------------------------------------------------------
-- Changing the lists
--------------------------------------------------------------------------------------------------------------------

-- Puts the item on a list to be sold (`drop` false), dropped (true) or as it already is (nil), keeping `keep` of
-- it (nil: as it is). An item no shop buys can only go on to be dropped.
local function add(scope, id, keep, drop)
  local had = junk.get(list(scope), id)
  local dropping = drop
  if dropping == nil then dropping = had and had.drop or false end
  if not dropping and cannot_sell(id) then
    say(("%s cannot be sold to a shop. /junk drop puts it on the list to be dropped."):format(name_of(id)))
    return
  end
  local what = junk.set(list(scope), id, keep, drop)
  if what == "same" and not keep then
    say(("%s is already on %s."):format(name_of(id), SCOPE_NAME[scope]))
    return
  end
  if what ~= "same" then changed(id, scope) end
  local e = junk.get(list(scope), id)
  local verb = e.drop and "dropped" or "sold"
  local how = e.keep > 0 and ("all but %d are %s"):format(e.keep, verb)
    or ("every stack is " .. verb)
  say(("%s is on %s: %s."):format(name_of(id), SCOPE_NAME[scope], how))
end

local function remove(scope, id)
  if junk.remove(list(scope), id) then
    changed()
    say(("%s is off %s."):format(name_of(id), SCOPE_NAME[scope]))
  else
    say(("%s is not on %s."):format(name_of(id), SCOPE_NAME[scope]))
  end
end

-- What can be done with an entry, as the prompt's buttons: the caption and what it does.
local function choices(e)
  local other = e.scope == "character" and "global" or "character"
  local function keep(step)
    return function()
      junk.set(list(e.scope), e.id, math.max(0, e.keep + step))
      changed(e.id, e.scope)
    end
  end
  return {
    { "Remove", function()
      junk.remove(list(e.scope), e.id)
      changed()
    end },
    { other == "global" and "To Global" or "To Character", function()
      junk.remove(list(e.scope), e.id)
      junk.remove(list(other), e.id)
      junk.set(list(other), e.id, e.keep, e.drop)
      changed(e.id, other)
    end },
    { e.drop and "Sell" or "Drop", function()
      if e.drop and cannot_sell(e.id) then
        say(("%s cannot be sold to a shop."):format(e.name))
        return
      end
      junk.set(list(e.scope), e.id, nil, not e.drop)
      changed(e.id, e.scope)
    end },
    { "Keep -1", keep(-1) },
    { "Keep +1", keep(1) },
    { "Keep +12", keep(12) },
  }
end

-- Enter on a row: asks what to do with that entry. A press does it and closes the prompt, the list's cursor
-- staying on the entry, so Enter asks again (to step the keep count further). Escape does nothing.
local function ask(row)
  local e = entries()[row]
  if not e then return end
  view.at = row
  local cs, captions = choices(e), {}
  for i, c in ipairs(cs) do captions[i] = c[1] end
  ui.prompt(("%s (%s): %s"):format(e.name, SCOPE_NAME[e.scope], rule(e)), captions, function(i)
    if i and cs[i] then cs[i][2]() end
  end)
end

ui.on(WIN, function(_, e)
  if e.kind == "select" and e.id == "items" then
    ask(e.index)
  elseif e.kind == "change" and e.id == "add" then
    local text = (e.text or ""):match("^%s*(.-)%s*$")
    if text == "" then return end
    local id = item_named(text)
    if id then
      ui.update(WIN, "add", { text = "" })
      add("global", id, nil, false)
    end
  end
end)

--------------------------------------------------------------------------------------------------------------------
-- A run: the sales and the drops
--------------------------------------------------------------------------------------------------------------------

local running = false

-- The slot still holds what the plan saw: the bag can change while the run waits between sales.
local function still_there(sale)
  -- (a drop takes the whole stack, so its count must be the stack's still)
  for _, it in ipairs(game.items(INVENTORY)) do
    if it.slot == sale.slot then
      return it.id == sale.id and it.locked == 0 and (sale.drop and it.count == sale.count or not sale.drop and it.count >= sale.count)
    end
  end
  return false
end

-- Sells the listed items to the open shop and drops the ones marked to drop, one stack every PACE seconds; in a
-- dry run prints each step instead. An item to sell that no shop buys is left alone and named.
-- `quiet` (a run Auto mode started): nothing is said when there is nothing to sell.
local function sell(quiet)
  if running then
    if not quiet then say("A sell run is already going.") end
    return
  end
  if not game.shop() then
    if not quiet then say("Open an NPC shop first.") end
    return
  end
  local sales, skipped = junk.plan(game.items(INVENTORY), junk.merged(list("character"), list("global")), cannot_sell)
  for _, id in ipairs(skipped) do
    say(("%s cannot be sold to a shop: left alone. /junk drop marks it to be dropped."):format(name_of(id)))
  end
  if #sales == 0 then
    if not quiet and #skipped == 0 then say("Nothing on your lists to sell or drop.") end
    return
  end
  local dry = settings.get("dry_run")
  running = true
  local done = {}
  -- An error in the run (the client refusing a sale) must not leave `running` set for good.
  local ok, err = pcall(function()
    for i, sale in ipairs(sales) do
      if i > 1 then sleep(PACE) end
      if not game.shop() then
        say("The shop closed: stopped.")
        break
      end
      if still_there(sale) then
        if dry then
          say(("Dry run: would %s %d %s."):format(sale.drop and "drop" or "sell", sale.count, name_of(sale.id)))
        elseif sale.drop then
          actions.drop(sale.slot)
        else
          actions.sell(sale.slot, sale.count)
        end
        done[#done + 1] = sale
      end
    end
  end)
  running = false
  say(junk.summary(done, dry))
  if not ok then error(err, 0) end
end

--------------------------------------------------------------------------------------------------------------------
-- /trade: items handed to the targeted NPC, by name or glob, 8 stacks at most. It goes by what you hold, not by
-- the lists.
--------------------------------------------------------------------------------------------------------------------

-- The names an item answers to: its name and its log name.
local function names_for(id)
  local r = res.item(id)
  local out = { name_of(id) }
  if r and type(r.log_name) == "string" and r.log_name ~= "" then out[2] = r.log_name end
  return out
end

-- Every item's stack size by its name and its log name, built on the first lookup in slices (res.item reads more
-- than res.name, so smaller ones than names()). Not kept while it is empty, as names().
local STACK_SLICE = 500
local stacks
local function stack_sizes()
  if stacks then return stacks end
  local built = {}
  for id = 1, LAST_ID do
    local r = res.item(id)
    if r then junk.stack_add(built, { r.name, r.log_name }, math.max(1, r.stack or 1)) end
    if id % STACK_SLICE == 0 then sleep(0.01) end
  end
  if next(built) then stacks = built end
  return built
end

local function trade(entries)
  local npc = game.target()
  if not npc or npc.kind ~= "npc" then
    say("Target the NPC to trade to first.")
    return
  end
  local plan = junk.trade_plan(game.items(INVENTORY), entries, names_for, name_of)
  if plan.error then
    say(plan.error .. " Nothing traded.")
    return
  end
  local what = junk.words(plan.steps, name_of)
  if settings.get("dry_run") then
    say(("Dry run: would trade %s to %s."):format(what, npc.name))
  else
    local list = {}
    for i, s in ipairs(plan.steps) do list[i] = { slot = s.slot, count = s.count } end
    local ok, err = pcall(actions.trade, npc.id, list)
    if not ok then
      local why = tostring(err):gsub("^actions%.trade: ", "")
      say(("Could not trade: %s."):format(why))
      return
    end
    say(("Traded %s to %s."):format(what, npc.name))
  end
  if #plan.left > 0 then
    say(("A trade holds %d stacks; not in this one: %s."):format(junk.TRADE_SLOTS, junk.words(plan.left, name_of)))
  end
end

--------------------------------------------------------------------------------------------------------------------
-- /buy: one item from the open NPC shop. A purchase is at most a stack and needs a free slot (as the shop's own
-- quantity window), so a larger buy is several, PACE apart. Each is sized from the gil, the free slots and what is
-- held as they are then, and counted by what arrives in the bag: the server decides what is sold.
--------------------------------------------------------------------------------------------------------------------

-- How long to wait for a purchase to show in the bag before taking it as refused.
local ARRIVE = 3

local function held(id)
  local n = 0
  for _, it in ipairs(game.items(INVENTORY)) do
    if it.id == id then n = n + it.count end
  end
  return n
end

local function free_slots()
  return math.max(0, (game.bag_size(INVENTORY) or 0) - #game.items(INVENTORY))
end

local WHY = { space = "your inventory is full", gil = "out of gil" }

--------------------------------------------------------------------------------------------------------------------
-- /buy at an exchange run by an event (Sparks, Unity, ...): no shop window, a menu. For now only an item in the
-- menu showing (no paging or sub-menus). Each purchase picks the item, moves the waiting text on, says yes to
-- "Buy ...?", and waits for the list to come back and the item to arrive; the server decides, and its "not enough"
-- or "limit" line is quoted when nothing came. A stackable item asks "how many (1 to N)" in the event's input
-- window, which a mod cannot type into (input.press gives keys, not characters): the mod works out the number (what
-- is still wanted, the N, what fits in the free slots) and asks the player to type it, then waits for the items.
--------------------------------------------------------------------------------------------------------------------

-- Seconds a purchase may take, from the pick to the list showing again.
local EXCHANGE_TIMEOUT = 15
-- Seconds the player has to type a quantity.
local TYPE_TIMEOUT = 120
local STEP = 0.2

local function total_held()
  local n = 0
  for _, it in ipairs(game.items(INVENTORY)) do n = n + it.count end
  return n
end

local function has_option(menu, label)
  for i, text in ipairs(menu.options) do
    if text == label then return i end
  end
end

local function yes_option(menu)
  for i, text in ipairs(menu.options) do
    if text:lower():match("^yes") then return i end
  end
end

-- One purchase, the item already picked: drives the event until its list shows again. Returns how it ended
-- ("back", "ended", "quantity", "timeout") and the NPC's last line. `typed` is set once the quantity is in: the
-- event is past its list and its "how many" line. `want`: how many are still wanted (nil: no limit), for a menu
-- that asks how many by its options (Sparks: One, Three, Twelve, Thirty-six), answered once.
local function drive(label, typed, want)
  local left, confirmed, counted, last = typed or false, false, false, nil
  local t = 0
  while t < EXCHANGE_TIMEOUT do
    local ev = game.event()
    if not ev then return "ended", last end
    if ev.menu then
      if has_option(ev.menu, label) then
        if left then return "back", last end
      else
        left = true
        local yes = yes_option(ev.menu)
        local counts = junk.count_options(ev.menu.options)
        if #counts > 0 and not counted then
          counted = true
          actions.choose((junk.count_pick(counts, want)))
        elseif yes and not confirmed then
          confirmed = true
          actions.choose(yes)
        end
      end
    elseif ev.text then
      left = true
      last = table.concat(ev.text.lines or {}, " ")
      local asks = last:lower():find("how many", 1, true)
      if asks and not typed then return "quantity", last end
      if ev.text.waiting and not asks then actions.advance() end
    end
    sleep(STEP)
    t = t + STEP
  end
  return "timeout", last
end

-- The player is typing a quantity: wait until items arrive, the list comes back without them, the event ends or
-- the time runs out. Returns "arrived", "back", "ended" or "timeout", and the NPC's last line.
local function await_typed(label, before)
  local t, last = 0, nil
  while t < TYPE_TIMEOUT do
    if total_held() > before then return "arrived", last end
    local ev = game.event()
    if not ev then return "ended", last end
    if ev.text then last = table.concat(ev.text.lines or {}, " ") end
    if ev.menu and has_option(ev.menu, label) then return "back", last end
    sleep(STEP)
    t = t + STEP
  end
  return "timeout", last
end

local function exchange(c, menu)
  local found
  if c.pattern then
    found = junk.option_match(menu.options, c.pattern)
  elseif menu.cursor and menu.options[menu.cursor] and not junk.not_an_item(menu.options[menu.cursor]) then
    found = { menu.cursor }
  else
    say("Put the cursor on an item in the list, or give its name.")
    return
  end
  if #found == 0 then
    say(('No item in this menu is "%s". Only the items showing can be bought: page to it first.'):format(c.pattern))
    return
  end
  if #found > 1 then
    local parts = {}
    for i, k in ipairs(found) do parts[i] = menu.options[k] end
    say(('"%s" matches %d items: %s. Name one.'):format(c.pattern, #found, table.concat(parts, "; ")))
    return
  end
  local label = menu.options[found[1]]
  local want = c.n ~= "max" and c.n or nil
  if settings.get("dry_run") then
    say(("Dry run: would buy %s of \"%s\" from this menu."):format(want or "as many as allowed", label))
    return
  end
  if running then
    say("A sell or buy run is already going.")
    return
  end
  running = true
  local bought, why = 0, nil
  local ok, err = pcall(function()
    -- Before the pick: the first lookup takes a moment, and the player could type a quantity meanwhile.
    local stack = stack_sizes()[junk.option_name(label):lower()]
    while not want or bought < want do
      if free_slots() < 1 then
        why = "your inventory is full"
        break
      end
      local ev = game.event()
      local at = ev and ev.menu and has_option(ev.menu, label)
      if not at then
        why = "the item list is no longer showing"
        break
      end
      local before = total_held()
      actions.choose(at)
      local how, last = drive(label, false, want and want - bought)
      if how == "quantity" then
        -- The N counts the points and not the free slots (Unity's goes up to 80 full stacks), so the space is ours to
        -- work out. The menu names items by their log names ("Pinch of prize powder: 10 acc.").
        local max = junk.quantity_max(last)
        local n, reason = junk.quantity_pick(want and want - bought, max, stack, free_slots())
        if n == 0 then
          why = (reason == "space" and "your inventory is full"
            or max and "the NPC allows none (out of points, or at a limit)"
            or ('the NPC gave no range: "%s"'):format(last))
            .. "; press Escape to leave the quantity window"
          break
        end
        say(("Type %d and press Enter (the NPC allows 1 to %d%s)."):format(n, max,
          stack and "" or "; the item's stack size is not known, so check that it fits"))
        local got
        got, last = await_typed(label, before)
        if got ~= "arrived" then
          why = got == "timeout" and "no quantity was typed in time"
            or last and ('nothing arrived; the NPC said "%s"'):format(last) or "nothing arrived"
          break
        end
        how, last = drive(label, true)
      end
      local waited = 0
      while total_held() <= before and waited < ARRIVE do
        sleep(0.25)
        waited = waited + 0.25
      end
      if total_held() <= before then
        why = last and ('nothing arrived; the NPC said "%s"'):format(last) or "nothing arrived"
        break
      end
      bought = bought + (total_held() - before)
      if how ~= "back" then
        why = how == "ended" and "the exchange ended" or "the exchange did not come back to its list"
        break
      end
    end
  end)
  running = false
  local of = want and bought < want and ("%d of %d"):format(bought, want) or tostring(bought)
  say(("Bought %s \"%s\"%s."):format(of, label, (not want or bought < want) and why and ("; " .. why) or ""))
  if not ok then error(err, 0) end
end

local function buy(c)
  if running then
    say("A sell or buy run is already going.")
    return
  end
  local rows = game.shop()
  if not rows then
    local ev = game.event()
    if ev and ev.menu then
      exchange(c, ev.menu)
    else
      say("Open an NPC shop, or an exchange's item list (Sparks, Unity), first.")
    end
    return
  end
  local found
  if c.pattern then
    found = junk.shop_match(rows, c.pattern, names_for)
  else
    -- The row the cursor is on in the shop's list (its item: the shop may list an item twice, the cheapest is bought).
    local h = ui.native.highlighted()
    if not (h and h.kind == "item" and h.window == "shop") then
      say("Put the cursor on an item in the shop's list, or give its name.")
      return
    end
    found = junk.shop_match(rows, tostring(h.id), names_for)
  end
  if #found == 0 then
    say(('This shop sells no "%s".'):format(c.pattern or name_of(ui.native.highlighted().id)))
    return
  end
  if #found > 1 then
    local parts = {}
    for i, r in ipairs(found) do parts[i] = ("%s (id %d, %d gil)"):format(name_of(r.item), r.item, r.price) end
    say(('"%s" matches %d items: %s. Name one, or buy by id.'):format(c.pattern, #found, table.concat(parts, ", ")))
    return
  end
  local row = found[1]
  local id, name = row.item, name_of(row.item)
  local r = res.item(id)
  local stack = r and r.stack or 1
  local want = c.n ~= "max" and c.n or nil
  local dry = settings.get("dry_run")
  -- A dry run counts its own gil and slots, since nothing changes.
  local gil, free = game.gil(), free_slots()
  local start_gil, start_held = gil, held(id)
  local bought, why, purchases = 0, nil, 0
  running = true
  local ok, err = pcall(function()
    while true do
      if not game.shop() then
        why = "the shop closed"
        break
      end
      if not dry then gil, free = game.gil(), free_slots() end
      local n, reason = junk.buy_step(want and want - bought, stack, gil, row.price, free)
      if n == 0 then
        why = WHY[reason]
        break
      end
      if purchases > 0 then sleep(PACE) end
      purchases = purchases + 1
      if dry then
        say(("Dry run: would buy %d %s for %d gil."):format(n, name, n * row.price))
        bought, gil, free = bought + n, gil - n * row.price, free - 1
      else
        actions.buy(row.index, n)
        local waited = 0
        while held(id) - start_held <= bought and waited < ARRIVE do
          sleep(0.25)
          waited = waited + 0.25
        end
        local now = held(id) - start_held
        if now <= bought then
          why = "the shop sold nothing more"
          break
        end
        bought = now
      end
    end
  end)
  running = false
  local spent = dry and (start_gil - gil) or (start_gil - game.gil())
  local line
  if bought == 0 then
    line = ("Bought no %s%s."):format(name, why and (": " .. why) or "")
  else
    local short = not want or bought < want
    local of = want and bought < want and ("%d of %d"):format(bought, want) or tostring(bought)
    line = ("%s %s %s for %d gil%s."):format(dry and "Dry run: would have bought" or "Bought", of, name, spent,
      short and why and ("; " .. why) or "")
  end
  say(line)
  if not ok then error(err, 0) end
end

commands.register("buy", function(...)
  local c = junk.parse_buy({ ... })
  if c.error then say(c.error) else buy(c) end
end)

--------------------------------------------------------------------------------------------------------------------
-- Auto mode: a timer that sees a shop open. Manual mode has no timer at all.
--------------------------------------------------------------------------------------------------------------------

local watch, shop_open

local function set_mode()
  local auto = settings.get("mode") == "Auto"
  if auto and not watch then
    -- A shop already open when Auto is switched on is not sold to: only one that opens after.
    shop_open = game.shop() ~= nil
    watch = timer.every(WATCH, function()
      local open_now = game.shop() ~= nil
      local opened = open_now and not shop_open
      shop_open = open_now
      if opened then sell(true) end
    end)
  elseif not auto and watch then
    timer.cancel(watch)
    watch = nil
  end
end

events.on("load", set_mode)
events.on("settings_changed", function(key)
  if key == "mode" then set_mode() end
end)

--------------------------------------------------------------------------------------------------------------------
-- /junk
--------------------------------------------------------------------------------------------------------------------

local function print_lists()
  for _, scope in ipairs(junk.SCOPES) do
    local parts = {}
    for _, e in ipairs(junk.rows(scope == "character" and list(scope) or {}, scope == "global" and list(scope) or {}, name_of)) do
      parts[#parts + 1] = ("%s (%s)"):format(e.name, rule(e))
    end
    say(("%s: %s"):format(SCOPE_CELL[scope], #parts > 0 and table.concat(parts, ", ") or "empty"))
  end
end

commands.register("junk", function(...)
  local c = junk.parse({ ... })
  if c.error then
    say(c.error)
  elseif c.verb == "window" then
    if ui.is_open(WIN) then ui.close(WIN) else open() end
  elseif c.verb == "help" then
    for _, line in ipairs(commands.usage("junk")) do say(line) end
  elseif c.verb == "list" then
    print_lists()
  elseif c.verb == "sell" then
    sell(false)
  else
    local id
    if c.name then id = item_named(c.name) else id = item_highlighted() end
    if not id then return end
    if c.verb == "remove" then
      remove(c.scope, id)
    elseif c.verb == "keep" then
      add(c.scope, id, c.n, nil)
    else
      add(c.scope, id, nil, c.verb == "drop")
    end
  end
end)

commands.register("trade", function(...)
  local c = junk.parse_trade({ ... })
  if c.error then say(c.error) else trade(c.entries) end
end)
