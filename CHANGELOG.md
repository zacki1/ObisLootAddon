# Changelog

## [3.2.0] - 2026-12-25

### Fixed
- **Memory leak** - An error while building the loot panel left it empty and leaked all its frames on every update, until the game could run out of memory. Broken rows now show a placeholder and the panel keeps working
- **Winner selection** - All rollers are compared by fewest wins, not only neighbouring rolls. Ties of three or more players and ties on multi-drops are handled correctly
- **Rerolls** - Tied players can roll again after a draw, and managers get a reroll button in the panel
- **Repeat drops** - Items that already dropped earlier in the week or on another difficulty can be rolled again
- **Sync** - Winners of different difficulties no longer overwrite each other, and manager messages are only accepted from managers
- **Token handling** - Separate win counts now also apply to boss drops
- **Trades** - Items are only placed in a trade with the actual winner, and only placed items are marked as traded
- **Names with umlauts** - Can be selected as winner
- **Finished items** - Disappear from the pre-selection of all raid members
- **/ola reset** - Also clears the current week in the history
- **Minimap button** - Position is saved, and the tooltip text no longer runs out of its box
- **Prompts** - Loot master and auto-pass prompts appear only inside raid instances
- **Combat** - The trade range check no longer calls a protected function in combat
- **Standalone use** - The addon loads its own AceGUI widgets. Before, its windows only opened if another addon provided them
- **Roster window** - No longer fails on WoW 12.1
- **/ola debug loot** - Simulated items are shown in the panel again
- **Resizing** - Dragging the size of the loot or roster window no longer recalculates every row on each step. Rows adjust once the mouse button is released
- **Button labels** - MS, TMog, Pass, Roll and Handeln are no longer cut off
- **Overlapping rolls** - A second roll can no longer be started while one is running. Before, it took over the rolls of the first
- **Roll starten** - Saved choices are now rolled for items without a winner too
- **/ola stop** - No longer fails when no roll is running
- **Set tokens** - Set pieces are counted for all pending tokens, not only the last one
- **Changed winners** - A new winner shows their own roll, or none if they did not roll, instead of the roll of the previous winner. The recorded rolls stay unchanged
- **Open dropdowns** - No longer close when a roll or sync message arrives
- **Auto-pass prompt** - Asks again in the next raid if it was declined
- **/ola roll** - Opens the panel if it is closed, and also works for raid members
- **Winner rows** - Raid members no longer see the winning roll twice, but whether the item was handed over

### Changed
- **Libraries** - Updated Ace3 to r1403 and LibDBIcon to v12.1.2
- **Loot panel** - Smaller and more compact. Open loot is at the top, then the newest boss first. Finished bosses are collapsed while loot is open
- **Pre-selection** - Your choice is highlighted, the buttons show how many players chose them, and managers see who has not chosen yet
- **Possible candidates** - The loot master sees how many raid members could use an item: right class, and their equipped item is not better in both item level and upgrade track. During a roll the panel names who has not rolled yet, and a button reminds them in raid chat. Works for players without the addon
- **Roll buttons** - MS, OS and TMog roll at once if the item is being rolled. Before the roll they save the choice as before. Raid members see which item is being rolled, and tied players reroll their choice automatically
- **Roll announcement** - Tells players without the addon how to roll for MS, OS and TMog
- **Next item** - One button ends the roll and starts the next item
- **Countdown** - Announces the last 10 seconds in raid chat and then ends the roll
- **Ranking** - The roll list is sorted by what decides the roll, including earlier wins, and marks who is ahead or tied
- **Remove winner** - The winner dropdown can take an item back, so it can be rolled or assigned again
- **Settings** - New window for loot master mode, set tokens and auto-pass. Open it in the loot panel, with a shift click on the minimap button or `/ola config`
- **Commands** - `/ola` lists all commands, `/ola autopass` is new, and the loot master can use the manager commands without assist
- **Notices** - Raid members get a message with a sound when they win an item, and when a roll starts while they closed the panel
- **Posting rolls** - All rolls for an item are sent in one or two raid messages instead of one per roll
- **Rest passen** - One button passes on all items without a choice
- **Item links** - Compare with the equipped item, can be tried on with ctrl click and linked in chat with shift click
- **Roll list** - Shows earlier wins, which decide before the roll value, and names players who rolled with a wrong range
- **Trades** - If a winner opens the trade with the loot master, their items are placed automatically
- **Late joiners** - Players who joined the raid after an item dropped cannot receive it. They no longer count as candidates, and their rolls are listed separately instead of winning
- **Reset** - `/ola reset` asks before it deletes the loot of the week
- **Faster panel** - Choosing MS/OS/TMog/Pass only updates that row, your own clicks no longer wait, and player lists are filled when the mouse is over them
- **Boss fights** - The panel closes at the pull and comes back after the fight. It stays open during trash
- **Windows** - Remember size and position and close with Escape
- **Winner rows** - Show the winning roll. Posting the rolls in chat moved to the expanded details
- **Roster window** - Has a search field and explains the checkboxes
- **Language** - All panel texts are German
- **History** - Opens on the current week and keeps the last 12 recorded weeks. Older weeks are deleted
- **Performance** - Panel updates are combined, and sync messages are smaller

## [3.1.1] - 2026-04-06

### Fixed
- **Expand/collapse lag** - Toggling roll details, pre-selection details, or boss sections no longer rebuilds the entire panel, eliminating the game freeze on click
- **Scroll position lost on expand** - Clicking expand/collapse no longer jumps the scroll to the top; the view stays in place
- **History empty on first open** - Fixed layout issue where the history scroll area rendered with zero height due to nested AceGUI layout incompatibility
- **Roll details synced to viewers** - Winner broadcasts now include full roll data, so non-manager raid members can expand and see all rolls per item

## [3.1.0] - 2026-04-05

### Added
- **Variant grouping** - Items with the same base item but different tertiary stats (Leech, Speed, Avoidance, Indestructible) or sockets are now grouped into a single roll. The highest-priority winner receives the best variant (most bonus properties), second winner gets the next best, and so on.
- **Multi-item trade** - When trading with a winner, all their untraded items are placed into the trade window at once (up to 6 slots). No more opening separate trades for each item.
- **Trade target verification** - The addon now checks that an open trade window matches the intended recipient before placing items.
- **Variant indicator** - Resolved items in the boss panel show a `*` marker when the winner received a different variant than the group key, with the correct tooltip for that specific variant.
- **Auto-pass prompt** - When entering a non-LFR raid, the addon asks whether to enable auto-pass on loot items. Managers are asked about loot master mode first; if declined, the auto-pass prompt follows. Auto-pass is automatically disabled when leaving the raid. LFR is excluded from all addon actions.
- **Expandable roll details** on resolved items for all users (not just managers)
- **Traded badge** visible to all raid members, not just the loot manager

### Fixed
- **Sync live updates** - The boss loot panel now auto-opens when loot is detected, fixing the issue where viewers saw no live updates
- **Reroll** - Fixed phantom items appearing and the command not working (IsReroll flag not being reset, currentItem not cleared)
- **History scroll position** - The history window no longer resets to the top when non-lootmasters click buttons
- **Minimap button** - Fixed the button not showing for some users (removed unnecessary HasLDBDisplay check)

### Changed
- **Boss sections collapsible** in active loot mode (not just history)
- **Roll preselect buttons** are now hidden once an item is won (for viewers)
- **History dropdown** shows full rolls (not just preselects)

## [3.0.0] - 2026-03-31

### Major: Unified Boss Loot Panel

The three separate UI windows (loot history, live rolls, loot popup) have been merged into a single unified boss panel that handles the entire loot lifecycle in one place.

### Added
- **Unified boss panel** (`BossLootPanel.lua`) - one window for all loot phases: pre-select, rolling, results, trade
- **Inline live rolls** - scrollable roll area embedded in the panel, grouped by tier (MS/OS/TMog) with roll counts
- **Expandable reroll history** - collapsed "Previous roll" section below new rolls, click to expand
- **UIHelpers.lua** - shared color palette, backdrop constants, and styling factory functions
- **Copy labels** on multi-drop items - resolved winners show (1/2), (2/2) when an item dropped multiple times
- **Collapsible boss sections** in history mode - click boss name to expand/collapse item list
- **Single range ticker** for trade buttons instead of one ticker per item (performance improvement)

### Changed
- **Dark minimal visual style** - semi-transparent backgrounds, thin borders, color-coded roll badges (MS red, OS blue, TMog purple)
- **Boss sections** use accent markers and item counts instead of plain AceGUI headings
- **Pre-selection buttons** are color-coded by type (MS/OS/TMog/Pass) with filled state for current selection
- **Summary badges** show colored count per roll type (e.g. "3 MS 1 OS") instead of plain text
- **Token info** displayed inline with class-colored names and set piece counts
- **IsManager()** now also checks the `isLootMaster` flag, so manager controls (winner dropdown, roll, trade) work outside raid instances
- **MainRosterGUI** restyled with dark backdrop to match the new panel
- Panel title corrected to "ObisLootAddon"

### Removed
- `gui.lua` - replaced by BossLootPanel.lua
- `liverolls.lua` - live rolls now inline in the panel
- `LootPopup.lua` - pre-selection now part of the panel

### Fixed
- Manager controls (winner dropdown, start roll, trade buttons) now visible when `isLootMaster` is enabled, even outside a raid group
- Unicode characters (arrows, bullets, checkmarks) replaced with ASCII equivalents that render correctly in WoW's default fonts

## [2.1.0] and earlier

See git history.
