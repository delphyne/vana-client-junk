-- Junk's logic that needs nothing of the client: the command's words, the two lists, what a sell run sells, and
-- finding an item by name. Plain Lua, tested under test/.
local M = {}

M.SCOPES = { "character", "global" }

--------------------------------------------------------------------------------------------------------------------
-- The command: /junk [add | drop | remove | keep | sell | list | help] [local] [<n>] [<name>]
-- An item goes on the global list unless `local` says the character's (the user's choice, 2026-11-30: it was the
-- other way round, with `global` the word). `global` is still taken, as the default spelled out.
--------------------------------------------------------------------------------------------------------------------

local VERBS = { add = true, drop = true, remove = true, keep = true, sell = true, list = true, help = true }

-- The words typed after /junk as { verb, scope, n, name }, or { error = "..." }. No words: verb "window".
function M.parse(words)
  local at = 1
  local verb = (words[at] or ""):lower()
  if verb == "" then return { verb = "window" } end
  if not VERBS[verb] then return { error = ('Unknown command "%s". Try /junk help.'):format(words[at]) } end
  at = at + 1
  local out = { verb = verb, scope = "global" }
  if verb == "sell" or verb == "list" or verb == "help" then
    if words[at] then return { error = ("/junk %s takes no more words."):format(verb) } end
    return out
  end
  local scope = (words[at] or ""):lower()
  if scope == "local" or scope == "global" then
    out.scope = scope == "local" and "character" or "global"
    at = at + 1
  end
  if verb == "keep" then
    local n = tonumber(words[at])
    if not n or n < 0 or n ~= math.floor(n) then
      return { error = "/junk keep [local] <n> [item]: <n> is how many to keep, 0 or more." }
    end
    out.n = math.floor(n)
    at = at + 1
  end
  local name = table.concat(words, " ", at):match("^%s*(.-)%s*$")
  if name ~= "" then out.name = name end
  return out
end

--------------------------------------------------------------------------------------------------------------------
-- The lists. A list is { ["<item id>"] = { keep = n, drop = true or nil } }: `drop` marks an item a run drops in
-- place of selling. The keys are text because the client saves a table's number keys as text anyway (storage
-- reference), so a list read back is the list written.
--------------------------------------------------------------------------------------------------------------------

local function key(id) return tostring(math.floor(id)) end

-- A stored list made safe to use: only entries with a numeric id and a whole keep count of 0 or more survive.
function M.tidy(list)
  local out = {}
  if type(list) ~= "table" then return out end
  for k, v in pairs(list) do
    local id = tonumber(k)
    if id and id == math.floor(id) and id > 0 then
      local keep = type(v) == "table" and tonumber(v.keep) or 0
      out[key(id)] = { keep = (keep and keep > 0) and math.floor(keep) or 0,
        drop = (type(v) == "table" and v.drop == true) or nil }
    end
  end
  return out
end

function M.get(list, id) return list[key(id)] end

-- Puts the item on the list, or changes its entry. `keep` nil leaves an entry's count alone (0 for a new one);
-- `drop` nil leaves it to be sold or dropped as it was (sold, for a new one). Returns "added", "changed" or "same".
function M.set(list, id, keep, drop)
  local e = list[key(id)]
  if not e then
    list[key(id)] = { keep = keep or 0, drop = drop or nil }
    return "added"
  end
  local was_keep, was_drop = e.keep, e.drop
  if keep then e.keep = keep end
  if drop ~= nil then e.drop = drop or nil end
  return (e.keep ~= was_keep or e.drop ~= was_drop) and "changed" or "same"
end

function M.remove(list, id)
  if not list[key(id)] then return false end
  list[key(id)] = nil
  return true
end

-- What a run goes by: id -> { keep, drop } over both lists, the character's entry winning.
function M.merged(character, global)
  local out = {}
  for _, l in ipairs({ global, character }) do
    for k, e in pairs(l) do out[tonumber(k)] = { keep = e.keep, drop = e.drop or nil } end
  end
  return out
end

-- The window's rows: every entry of both lists as { id, keep, scope, name }, by name, then the character's first.
function M.rows(character, global, name_of)
  local out = {}
  for _, s in ipairs({ { "character", character }, { "global", global } }) do
    for k, e in pairs(s[2]) do
      local id = tonumber(k)
      out[#out + 1] = { id = id, keep = e.keep, drop = e.drop or nil, scope = s[1], name = name_of(id) }
    end
  end
  table.sort(out, function(a, b)
    local x, y = a.name:lower(), b.name:lower()
    if x ~= y then return x < y end
    if a.id ~= b.id then return a.id < b.id end
    return a.scope < b.scope
  end)
  return out
end

--------------------------------------------------------------------------------------------------------------------
-- A sell run
--------------------------------------------------------------------------------------------------------------------

-- Whether an NPC shop never buys the item: the NoSale flag (0x1000 of the item's flags) and linkshell items
-- (0x201 to 0x203), as the client's own sell list greys them.
function M.unsellable(id, flags)
  return (id >= 0x201 and id <= 0x203) or ((flags or 0) & 0x1000) ~= 0
end

-- A run's steps for an inventory (the client's Item tables: slot, id, count, locked) and the merged lists: a list
-- of { slot, id, count, drop }, and the ids left out because they are to be sold and `cannot_sell(id)` says no shop
-- buys them. Only free stacks count, to act on and toward what is kept. With a keep count the smallest stacks go
-- first, so what stays is in as few stacks as it can be. A sale may take part of a stack; a drop is always a whole
-- stack, so a dropped item may keep more than its count, never less.
function M.plan(items, rules, cannot_sell)
  local by_id, order = {}, {}
  for _, it in ipairs(items) do
    if rules[it.id] and it.locked == 0 and it.count > 0 then
      if not by_id[it.id] then
        by_id[it.id] = {}
        order[#order + 1] = it.id
      end
      local stacks = by_id[it.id]
      stacks[#stacks + 1] = it
    end
  end
  local out, skipped = {}, {}
  for _, id in ipairs(order) do
    local rule = rules[id]
    if not rule.drop and cannot_sell and cannot_sell(id) then
      skipped[#skipped + 1] = id
    else
      local stacks, total = by_id[id], 0
      for _, it in ipairs(stacks) do total = total + it.count end
      local left = total - rule.keep
      table.sort(stacks, function(a, b)
        if a.count ~= b.count then return a.count < b.count end
        return a.slot < b.slot
      end)
      for _, it in ipairs(stacks) do
        if left <= 0 or (rule.drop and it.count > left) then break end
        local n = math.min(left, it.count)
        out[#out + 1] = { slot = it.slot, id = id, count = n, drop = rule.drop or nil }
        left = left - n
      end
    end
  end
  return out, skipped
end

-- "3 stacks of 2 items" for a list of steps.
function M.count(steps)
  local seen, items = {}, 0
  for _, s in ipairs(steps) do
    if not seen[s.id] then
      seen[s.id] = true
      items = items + 1
    end
  end
  return ("%d stack%s of %d item%s"):format(#steps, #steps == 1 and "" or "s", items, items == 1 and "" or "s")
end

-- "Sold 3 stacks of 2 items, dropped 1 stack of 1 item." for the steps a run did; `dry` words it as a dry run.
function M.summary(steps, dry)
  local sold, dropped = {}, {}
  for _, s in ipairs(steps) do
    local l = s.drop and dropped or sold
    l[#l + 1] = s
  end
  local parts = {}
  if #sold > 0 or #dropped == 0 then parts[#parts + 1] = (dry and "sold " or "Sold ") .. M.count(sold) end
  if #dropped > 0 then parts[#parts + 1] = ((dry or #parts > 0) and "dropped " or "Dropped ") .. M.count(dropped) end
  return (dry and "Dry run: would have " or "") .. table.concat(parts, ", ") .. "."
end

--------------------------------------------------------------------------------------------------------------------
-- Items by name
--------------------------------------------------------------------------------------------------------------------

-- Adds a name to an index (lower-case name -> ids, in the order added). Several items can share a name.
function M.index_add(index, name, id)
  if type(name) ~= "string" or name == "" then return end
  local k = name:lower()
  local ids = index[k]
  if not ids then
    index[k] = { id }
    return
  end
  for _, have in ipairs(ids) do
    if have == id then return end
  end
  ids[#ids + 1] = id
end

-- Adds an item to an index of stack sizes by name (any case), under each of `names`. Items that share a name keep
-- the smallest stack, so a quantity worked out from it fits whichever is meant.
function M.stack_add(index, names, stack)
  for _, name in ipairs(names) do
    if type(name) == "string" and name ~= "" then
      local k = name:lower()
      index[k] = math.min(index[k] or stack, stack)
    end
  end
end

-- The ids a typed name means: a whole number is that id, else the index's ids for the name (any case). No patterns.
function M.resolve(index, text)
  local id = tonumber(text)
  if id then return (id > 0 and id == math.floor(id)) and { math.floor(id) } or {} end
  return index[text:lower()] or {}
end

--------------------------------------------------------------------------------------------------------------------
-- A trade: items handed to the targeted NPC, at most 8 stacks at once (the trade window's 8 places)
--------------------------------------------------------------------------------------------------------------------

M.TRADE_SLOTS = 8

local TRADE_USAGE = "/trade [<n>] <item>[, [<n>] <item> ...]"

-- The words typed after /trade as { entries = { { n, pattern } ... } }, or { error = "..." }: entries split at
-- commas, each an optional count (nil: all you hold) and an item's name, id or glob. Quotes are dropped: the client
-- passes a mod's command its words split at spaces with the quotes kept, and no item's name has one.
function M.parse_trade(words)
  local text = table.concat(words, " "):gsub('"', ""):match("^%s*(.-)%s*$")
  if text == "" then return { error = TRADE_USAGE .. ": name what to trade." } end
  local entries = {}
  for raw in (text .. ","):gmatch("([^,]*),") do
    local part = raw:match("^%s*(.-)%s*$")
    if part == "" then return { error = TRADE_USAGE .. ": an item is missing between two commas, or at the end." } end
    local n, pattern = part:match("^(%d+)%s+(.+)$")
    if not n then pattern = part end -- (a number alone is an item's id)
    n = n and tonumber(n)
    if n and n < 1 then return { error = ("%s: the count of %s must be 1 or more."):format(TRADE_USAGE, pattern) } end
    entries[#entries + 1] = { n = n, pattern = pattern }
  end
  return { entries = entries }
end

-- A function telling whether a name matches a typed pattern, any case: the whole name, `*` standing for any run of
-- letters (none included) and `?` for one.
function M.glob(pattern)
  local lua = pattern:lower():gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".")
  lua = "^" .. lua .. "$"
  return function(name) return type(name) == "string" and name:lower():find(lua) ~= nil end
end

-- What one trade hands over, for an inventory (the client's Item tables: slot, id, count, locked), the parsed
-- entries ({ n, pattern }) and `names(id)`, the names an item answers to (its name, its log name). Returns
-- { steps = { { slot, id, count } ... }, left = { { id, count } ... } } or { error = "..." }.
--
-- Only free stacks count. An entry with no count takes every stack of each item it matches; one with a count takes
-- that many of each item it matches, and is refused when you hold fewer. A pattern without * or ? names an item
-- exactly (or by its id). The smallest stacks go first. Items are placed in the order typed (a glob's in bag
-- order): one that does not fit in the places left trades the stacks that fit if it has no count, and nothing if it
-- has one (all of its count or none); what did not fit is in `left`, for another trade. Two entries naming the same item share its stacks:
-- the second takes what the first left.
function M.trade_plan(items, entries, names, name_of)
  local free, order = {}, {}
  for _, it in ipairs(items) do
    if it.locked == 0 and it.count > 0 then
      if not free[it.id] then
        free[it.id] = {}
        order[#order + 1] = it.id
      end
      local stacks = free[it.id]
      stacks[#stacks + 1] = { slot = it.slot, count = it.count }
    end
  end
  for _, stacks in pairs(free) do
    table.sort(stacks, function(a, b)
      if a.count ~= b.count then return a.count < b.count end
      return a.slot < b.slot
    end)
  end

  -- Each entry as units, one per item: { id, parts = { {slot, count} ... }, whole }. `whole`: all or none.
  local units = {}
  for _, e in ipairs(entries) do
    local id_typed = tonumber(e.pattern)
    local matches = M.glob(e.pattern)
    local found = 0
    for _, id in ipairs(order) do
      local hit = id_typed == id
      if not hit and not id_typed then
        for _, n in ipairs(names(id)) do
          if matches(n) then
            hit = true
            break
          end
        end
      end
      if hit then
        local stacks, total = free[id], 0
        for _, st in ipairs(stacks) do total = total + st.count end
        if total > 0 then
          found = found + 1
          local want = e.n or total
          if want > total then
            return { error = ("You have only %d %s (free to trade), not %d."):format(total, name_of(id), want) }
          end
          local parts = {}
          for _, st in ipairs(stacks) do
            if want == 0 then break end
            local take = math.min(want, st.count)
            if take > 0 then
              parts[#parts + 1] = { slot = st.slot, count = take }
              st.count = st.count - take
              want = want - take
            end
          end
          units[#units + 1] = { id = id, parts = parts, whole = e.n ~= nil }
        end
      end
    end
    if found == 0 then
      return { error = ('You have no "%s" free to trade.'):format(e.pattern) }
    end
  end

  -- Into the 8 places. A slot named twice is one place.
  local steps, at, left = {}, {}, {}
  local function room(parts)
    local new = 0
    for _, p in ipairs(parts) do
      if not at[p.slot] then new = new + 1 end
    end
    return #steps + new <= M.TRADE_SLOTS
  end
  local function put(id, p)
    local s = at[p.slot]
    if s then
      s.count = s.count + p.count
    else
      s = { slot = p.slot, id = id, count = p.count }
      steps[#steps + 1] = s
      at[p.slot] = s
    end
  end
  local function leave(id, n)
    for _, l in ipairs(left) do
      if l.id == id then
        l.count = l.count + n
        return
      end
    end
    left[#left + 1] = { id = id, count = n }
  end
  for _, u in ipairs(units) do
    if room(u.parts) then
      for _, p in ipairs(u.parts) do put(u.id, p) end
    else
      for _, p in ipairs(u.parts) do
        if not u.whole and room({ p }) then put(u.id, p) else leave(u.id, p.count) end
      end
    end
  end
  return { steps = steps, left = left }
end

-- "12 Water Crystal, 1 Fire Crystal": a list of { id, count } (steps or what was left), an item's counts added up,
-- in the order first named.
function M.words(list, name_of)
  local order, total = {}, {}
  for _, s in ipairs(list) do
    if not total[s.id] then
      total[s.id] = 0
      order[#order + 1] = s.id
    end
    total[s.id] = total[s.id] + s.count
  end
  local parts = {}
  for _, id in ipairs(order) do parts[#parts + 1] = ("%d %s"):format(total[id], name_of(id)) end
  return table.concat(parts, ", ")
end

--------------------------------------------------------------------------------------------------------------------
-- /buy: one item from the open NPC shop, a count of it or as many as gil and the bag allow
--------------------------------------------------------------------------------------------------------------------

local BUY_USAGE = "/buy [<n> | max] [<item>]"

-- The words typed after /buy as { n, pattern }, `n` a count of 1 or more or "max" (also typed "all"); no count is
-- 1. A lone number is an item id. No item (pattern nil): the one the cursor is on. Quotes are dropped, as for
-- /trade. Or { error = "..." }.
function M.parse_buy(words)
  local text = table.concat(words, " "):gsub('"', ""):match("^%s*(.-)%s*$")
  local first, rest = text:match("^(%S+)%s+(.+)$")
  local n = 1
  if first and (first:lower() == "max" or first:lower() == "all") then
    n, text = "max", rest
  elseif first and first:match("^%d+$") then
    n, text = tonumber(first), rest
    if n < 1 then return { error = BUY_USAGE .. ": the count must be 1 or more." } end
  end
  -- No item: the one the cursor is on (/buy, /buy max).
  if text == "" then return { n = n } end
  if text:lower() == "max" or text:lower() == "all" then return { n = "max" } end
  return { n = n, pattern = text }
end

-- The shop's rows (the client's: index, item, price) for a typed name, id or glob, as `trade_plan` matches names:
-- one row per item, its cheapest. A list, in the shop's order.
function M.shop_match(rows, pattern, names)
  local id_typed = tonumber(pattern)
  local matches = M.glob(pattern)
  local out, at = {}, {}
  for _, r in ipairs(rows) do
    local hit = id_typed == r.item
    if not hit and not id_typed then
      for _, n in ipairs(names(r.item)) do
        if matches(n) then
          hit = true
          break
        end
      end
    end
    if hit then
      local k = at[r.item]
      if not k then
        out[#out + 1] = r
        at[r.item] = #out
      elseif r.price < out[k].price then
        out[k] = r
      end
    end
  end
  return out
end

-- How many the next purchase asks for: at most a stack (the shop's quantity window goes no higher), what the gil
-- pays for, and what is still wanted (nil: no limit). 0 and the reason when none can be bought: "space" (a purchase
-- needs a free inventory slot), "gil" or "done".
function M.buy_step(want, stack, gil, price, free)
  if want and want <= 0 then return 0, "done" end
  if free < 1 then return 0, "space" end
  local n = math.max(1, stack or 1)
  if price > 0 then n = math.min(n, gil // price) end
  if want then n = math.min(n, want) end
  if n < 1 then return 0, "gil" end
  return n
end

-- The options of an event menu (an exchange such as Sparks or Unity) a typed name or glob picks, by their places
-- (from 1). An option matches on its whole text or on its name alone: the text before a " (", a ":", a tab or two
-- spaces, where a menu adds a cost or a count.
function M.option_match(options, pattern)
  local matches = M.glob(pattern)
  local out = {}
  for i, text in ipairs(options) do
    local name = M.option_name(text)
    if matches(text) or (name ~= text and matches(name)) then out[#out + 1] = i end
  end
  return out
end

-- An exchange option's item name: its text before a " (", a ":", a tab or two spaces, or the whole text.
function M.option_name(text)
  local name = text:match("^(.-)%s*%(") or text:match("^(.-)%s*:") or text:match("^(.-)\t") or text:match("^(.-)  ")
  if not name or name == "" then name = text end
  -- Sparks writes each item as a sentence: "Acheron shield. (3000)".
  local bare = name:match("^(.-)%.$")
  if bare and bare ~= "" then return bare end
  return name
end

-- Whether an option of an exchange's list moves about the menu rather than naming an item ("Next page.",
-- "Return to previous selection.", "None.").
function M.not_an_item(text)
  local t = text:lower()
  return t:find("^next page") or t:find("^previous page") or t:find("^return") or t:find("^none%.?$")
    or t:find("^nothing%.?$") or false
end

-- The counts a "how many" menu offers by word (Sparks: "One. (5 sparks)", "Three. ...", "Twelve. ...",
-- "Thirty-six. ..."), as { place, count } from the menu's options; empty when the options are not counts.
local COUNT_WORDS = { one = 1, three = 3, twelve = 12, ["thirty-six"] = 36 }
function M.count_options(options)
  local out = {}
  for i, text in ipairs(options) do
    local n = COUNT_WORDS[M.option_name(text):lower()]
    if n then out[#out + 1] = { place = i, count = n } end
  end
  return out
end

-- Which of `count_options` to pick: the largest that is not more than what is still wanted (nil: no limit), or the
-- smallest when even that is more. The place, and its count.
function M.count_pick(counts, want)
  local best
  for _, c in ipairs(counts) do
    if (not want or c.count <= want) and (not best or c.count > best.count) then best = c end
  end
  if not best then
    for _, c in ipairs(counts) do
      if not best or c.count < best.count then best = c end
    end
  end
  if best then return best.place, best.count end
end

-- The most an exchange's "how many" line allows: the N of its "(1 to N)", commas allowed; nil without one.
function M.quantity_max(line)
  local n = line and line:match("%(%s*1%s+to%s+([%d,]+)%s*%)")
  return n and tonumber((n:gsub(",", ""))) or nil
end

-- How many to type at an exchange's "how many": what is still wanted (nil for as many as allowed), the line's most,
-- and what fits in the free slots when the stack size is known. Returns n, or 0 and "done", "space" or "max" (the
-- line gave no number).
function M.quantity_pick(want, max, stack, free)
  if want and want <= 0 then return 0, "done" end
  if free < 1 then return 0, "space" end
  if not max or max < 1 then return 0, "max" end
  local n = max
  if stack then n = math.min(n, free * math.max(1, stack)) end
  if want then n = math.min(n, want) end
  return n
end

return M
