# vana-client-junk

Junk, a mod for [vana-client](https://github.com/lenonk/vana-client): a list of junk items that are sold to an NPC
shop (or dropped, for things no shop buys), when you say so or as the shop opens. It also trades items to an NPC by
name or pattern (`/trade`), and buys from an NPC shop by name, a count or as many as you can (`/buy`).

Selling skips the shop's price prompt, dropping has no confirmation, and neither can be undone. Switch **Dry Run**
on first: a run then prints what it would sell and drop, and does neither.

## Install

`make install` checks the mod and links this folder into the client's mods folder as `junk`. In the client, open
Config > Settings > Mods, switch on Junk, grant it `actions`, `automation` and `ui.native`, then `/lua load junk`.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Selling | Manual | Manual: junk is sold and dropped only on `/junk sell`. Auto: as soon as an NPC shop opens. |
| Dry Run | off | Runs print each sale and drop at the pace of a real run and do neither. `/trade` and `/buy` print what they would do and do nothing. |

## Commands

There are two lists: a global one every character shares, and your character's own. Commands work on the global
list; `local` picks your character's. (`global` is still taken and means the same as leaving it out.)

| Command | What it does |
| --- | --- |
| `/junk` | Opens the lists. Choose an item (Enter, or the controller's confirm button) to remove it, move it between the character's and the global list, switch it between sell and drop, or change how many to keep. |
| `/junk add [local] <item>` | Puts an item on the list by its exact name or its id. No wildcards. |
| `/junk add [local]` | Puts the item the cursor is on on the list. |
| `/junk drop [local] [item]` | Marks an item (named, or under the cursor) to be dropped by a run, not sold. `/junk add` marks it to be sold again. |
| `/junk keep [local] <n> [item]` | Keeps `n` of the item and sells the rest, adding it to the list if needed. `0` sells every stack. |
| `/junk remove [local] <item>` | Takes an item off the list. |
| `/junk sell` | Sells your junk to the open NPC shop now, and drops the items marked to drop. |
| `/junk list` | Prints both lists in the log. |

An item on both lists follows your character's entry. Only free inventory stacks are sold or dropped: nothing
equipped, nothing in your bazaar. Guild shops are not supported.

An item no NPC shop buys (the game's "cannot be sold" flag, and linkshell items) is refused by `/junk add`; put it
on the list with `/junk drop`. If one is on a list to be sold anyway, a run leaves it alone and names it, and the
window shows it as "can't sell".

A drop always takes a whole stack. With a keep count, a dropped item may therefore keep more than the count, never
less. Drops happen only in a run, so only with a shop open.

## Trading

`/trade [<n>] <item>[, ...]` (a command of its own, not under `/junk`) hands items from your inventory to the NPC you target, in one trade. It goes by what you hold, not by
the lists.

- Each item, separated by commas, is a name, an id, or a pattern: `*` stands for any run of letters and `?` for one,
  any case, matched against the whole name (or the long log name). `*crystal` is every crystal you hold.
- A count before an item trades that many of each item it names; with none, every free stack of it.
  `/trade 1 water crystal, 1 fire crystal` trades one of each; `/trade 2 *crystal` two of every crystal.
- Holding fewer than a count, or none of an item, refuses the whole trade: nothing is traded.
- A trade holds 8 stacks. The items go in the order typed (a pattern's in bag order). One with no count that does
  not fit trades the stacks that fit; one with a count trades all of it or waits. What did not fit is named, so
  running the command again trades it.
- The smallest stacks go first. Equipped and bazaar items are never traded.
- Quotes are fine and ignored: `/trade "*coffer key"`.
- The client's stock Sell and Hand In mod has a `/trade` command too; with both on, which one runs is the client's
  choice. Junk's is the one described here.

## Buying

`/buy [<n> | max] [<item>]` buys from the NPC shop you have open (not a guild shop), or from an exchange's item
list (see "Exchanges" below).

- The item is a name, an id or a pattern, as for `/trade`, and must match only one item in the shop. When it
  matches more, nothing is bought and the matches are listed with their ids and prices, so you can buy by id.
- `/buy 12 silent oil` buys 12. No count buys 1. `max` (or `all`) buys as many as your gil and inventory allow:
  `/buy all acheron shield`.
- With no item, the one the cursor is on in the shop's (or the exchange's) list is bought: highlight it, then
  `/buy max`, or `/buy` for one. (`/buy 12` alone is still item id 12.)
- A purchase is at most one stack and needs a free inventory slot, as the shop's own quantity window, so a larger
  buy is several purchases 1.5 seconds apart. It stops when the count is reached, the gil or the inventory runs out,
  the shop closes, or a purchase does not arrive (the server refused it). One line at the end says what was bought
  and for how much.

### Exchanges (Sparks, Unity and the like)

These NPCs sell through a conversation's menus, not a shop window. Open the menu page that lists the item, then
`/buy [<n> | max] [<item>]`, or highlight the item and `/buy max`:

- The item is matched against the options on screen (the whole text, or the name before a cost in brackets or after
  a colon, without the period Sparks puts after it: `Acheron shield. (3000)` is `acheron shield`). Only what is
  showing can be bought: page or pick the category to it first.
- Each purchase picks the item, moves the NPC's lines on, answers Yes to "Buy ...?", and waits for the list to come
  back and the item to arrive. It repeats until the count, a full inventory, or a purchase that brings nothing; then
  it quotes the NPC's last line (not enough points, the weekly limit).
- Sparks asks how many of a stackable by its options (One, Three, Twelve, Thirty-six): `/buy` picks the largest
  that is not more than you still want (Thirty-six for `max`). A lot the sparks cannot pay for brings nothing and
  ends the run, so `max` can stop with a few sparks left that a smaller lot would still buy.
- Elsewhere a stackable item asks "how many (1 to N)" in a number window a mod cannot type into yet, so `/buy` tells you
  what to type: the least of what you still want, the N, and what fits in your free slots (full stacks; room
  left in a stack you already hold is not counted). Type it and press Enter; `/buy` waits up to 2 minutes for the items, then
  goes on, asking again for the next lot if you wanted more. Typing a different number is fine: it counts what
  arrives. Escape (or "No") at the window ends the run.
- Dry Run only says what it would buy.
