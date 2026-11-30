# vana-client-junk

Junk, a mod for [vana-client](https://github.com/lenonk/vana-client): a list of junk items that are sold to an NPC
shop (or dropped, for things no shop buys), when you say so or as the shop opens.

Selling skips the shop's price prompt, dropping has no confirmation, and neither can be undone. Switch **Dry Run**
on first: a run then prints what it would sell and drop, and does neither.

## Install

`make install` checks the mod and links this folder into the client's mods folder as `junk`. In the client, open
Config > Settings > Mods, switch on Junk, grant it `actions`, `automation` and `ui.native`, then `/lua load junk`.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Selling | Manual | Manual: junk is sold and dropped only on `/junk sell`. Auto: as soon as an NPC shop opens. |
| Dry Run | off | Runs print each sale and drop at the pace of a real run and do neither. |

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
