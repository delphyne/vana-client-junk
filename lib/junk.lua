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

-- The ids a typed name means: a whole number is that id, else the index's ids for the name (any case). No patterns.
function M.resolve(index, text)
  local id = tonumber(text)
  if id then return (id > 0 and id == math.floor(id)) and { math.floor(id) } or {} end
  return index[text:lower()] or {}
end

return M
