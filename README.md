# GuildBankLedger

Persistent guild bank transaction logging for World of Warcraft. WoW's built-in guild bank log only stores 25 entries per tab, which rolls over in minutes for active guilds. GuildBankLedger captures every transaction before it's lost.

## Features

- **Persistent logging** — Transactions are saved to `SavedVariables` and survive log rollovers
- **Automatic scanning** — Scans all guild bank tabs when you open the bank
- **Slot-level scanning** — Reads all 98 slots per viewable tab
- **Transaction recording** — Reads guild bank transaction logs via `GetGuildBankTransaction`
- **Item categorization** — Classifies items by WoW classID/subclassID (flasks, herbs, ore, gems, weapons, armor, etc.)
- **Deduplication** — Occurrence-based hashing with event count metadata prevents duplicate records across multiple scanners
- **Money tracking** — Records deposits, withdrawals, repairs, tab purchases
- **Per-player statistics** — Tracks deposit/withdrawal counts, money totals, first/last seen timestamps
- **Full history, kept indefinitely**: Every transaction stays a complete record. Nothing is compacted, summarized, or pruned. The tiered-storage layer that once shipped alongside the ledger never ran once and has been removed (issue #62), because compaction is incompatible with sync: a peer that compacted would drop to a 30-day fingerprint, every other peer would read it as far behind and push the records back
- **UI window** — Tabbed interface with Transactions, Gold Log, Consumption, Sort, Layout, Restock, Sync, Changelog, and About views, opened via `/gbl` or minimap button
- **Transaction list** — Scrolling list with sortable columns: Timestamp, Player, Action, Item, Count, Category, Tab
- **Filter bar** — Search by player/item, filter by date range, category, transaction type, tab, with reset button
- **Consumption view** — Guild-wide overview dashboard with guild totals (items + gold in/out/net), top 10 consumers (flat ranked table with gold breakdown), and top 15 most used items (withdrawal counts with 7d/30d/all trend columns). Click player to jump to filtered Transactions tab
- **Guild-wide sync**: AceComm-based sync. Guild members running the addon have their data merged automatically with no duplicates. Cross-version: a `MIN_SYNC_VERSION` floor replaced the exact-version gate in 0.37.0, so a guild spread across several releases keeps converging instead of splitting into islands. The floor is 0.43.0, raised once since for the #332 repair, so members on 0.42.x and earlier sync only with each other until they update. Fingerprint-based delta sync, LibDeflate compression, chunked transfer (each chunk is budgeted as a whole message, event counts and header included, so it fits a single wire fragment), bounded sessions (a session hands over about 300 records in whole 6-hour buckets and says how many buckets it held back, so a long backfill completes across a series of short sessions and neither member is locked out of the gossip pool for hours), retry logic with NACK, FPS-adaptive throttling, zone change protection, peer tracking, validation and repair of records damaged in transit, per-channel session logs (sync, sort, system, and the ledger log of every bank log read) with severity levels, surfaced via `/gbl synclog`, `/gbl sortlog`, `/gbl systemlog`, `/gbl ledgerlog` and `/gbl logs`
- **Sync tab**: Enable/disable sync, view online peers with version and status (newer, older but still syncing, or below the sync floor), GM access control configuration. Sync diagnostics surface on demand via `/gbl synclog` or the master log via `/gbl logs`. Diagnostic logs also persist to SavedVariables across reloads (capped and rotated, 10 sessions, never bank contents), so members can hand over troubleshooting data instead of copying chat; manage with `/gbl audit`. Nothing is ever sent anywhere automatically; sharing a capture stays a manual, deliberate step
- **Changelog tab** — Embedded version history with paginated display (10 versions per page), color-coded sections
- **About tab** — Addon info, author credit, copyable Ko-fi and CurseForge links, library credits
- **Version label** — Addon version displayed in the top-right corner; turns orange with "update available" when a peer has a newer version
- **Auto re-scan** — While the bank is open, re-queries all transaction logs every 5 seconds to capture item movements and gold transactions before they roll off the 25-entry-per-tab limit
- **Minimap button** — Left-click to toggle the ledger window
- **Mute ambient NPC chatter**: Optional client-side filter that suppresses `Silvermoon Citizen` say/yell/emote in chat and hides the matching world speech bubbles. Off by default. Toggle on the personal-preferences row at the top of the ledger window.
- **Access control**: GM configures a rank threshold for full addon access. Players below the threshold get the Member view (the default: the history tabs show that person's own rows and nobody else's) or Sync only (the Sync, Changelog and About tabs, with no history at all, still contributing data). Member covers the characters you have logged in on since updating, not only the one you are on: each character records itself locally the first time it logs in, and that list never leaves your machine. The promise is about what the addon shows rather than what is on disk, since guild-wide sync gives every client the whole history and the Member view is the display rule over it. Settings sync to all guild members via the HELLO protocol
- **Sort**: Preview the moves that would reshape the bank toward your saved layout, then execute them on a one-second cadence, re-planning until the bank matches or nothing further can be placed. Optionally include your bags: with "Include bags" ticked, a bag item your layout names is deposited as part of the run, layout slots first and the surplus to your overflow tabs, so a farming run does not have to be deposited by hand and rescanned first. Bag items your layout does not name stay put, as do bound and locked slots, and bank stock is always used before a bag when both can fill the same slot. Off by default. While the sort runs, the move list marks each move as it gets to it: sent, working on it, or could not be made, with the reason on the row
- **Sort access**: A separate GM-managed, two-tier policy (Layout Write and Sort-only, by rank threshold or named delegate) gates the Sort and Layout tabs. Members without access do not see them. The policy syncs guild-wide via the HELLO protocol, so a grant reaches the granted member without a reload. The saved bank layout itself syncs to members with sort access (advertise-and-pull: HELLO carries only a version cursor, and a member who can sort fetches the full template only when it changes), so a granted officer can sort against the GM's layout without rebuilding it
- **Restock**: Restock the guild bank to your layout targets. The Restock tab lists every layout item grouped by bank tab with its target, current stock, and how many to buy. With the Auctionator addon installed it searches the Auction House and buys the shortfall, per item or one row after another with Buy next, one click per purchase, which the game requires (optionally capped by a per-search gold budget). Gated by sort access, like the Sort tab. Buying spends real gold through WoW's commodity purchase flow, with an up-front affordability check
- **Accessibility**: Colorblind-safe palettes (4 modes, auto-detected from WoW settings), high contrast mode, triple encoding (shape + color + text), keyboard navigation (partial: Tab/Shift+Tab, arrows, and Enter/Space work on the Sort and Restock tabs with a 2px focus ring; the other tabs are still under audit), font scaling (8-24pt)

### Before v1.0

These items block the v1.0 release:

- Accessibility audit and keyboard-nav completion: wire `RegisterFocusable` into every AceGUI widget, hook Tab/Shift+Tab via a key handler, verify focus indicators on every tab, screen-reader audit, palette validation against WCAG AAA contrast targets
- Sync convergence demonstration: the per-peer budgeting has shipped (inter-chunk gap floor, bounded sessions, nudge throttle); what remains is a whole-guild capture showing a backfill converging without starving a member
- Security hardening: a threat-model pass over the paths that act on messages other clients send
- Performance audit (SavedVariables size, UI debouncing). Compaction verification came off this list when compaction itself was retired (#62)
- Community feedback iteration

### Planned (Post-1.0)

- Analytics dashboard: headline stats, activity timeline, category breakdown, gold flow, engagement distribution, item velocity. Consumption tab refocuses to per-player view as "Players" (v1.1.0)
- Raid team management and per-team reports (v1.2.0)
- Alt linking: manual and guild note parsing (v1.3.0)
- Stock tab: passive view of current bank inventory, per-item quantities and categories (v1.4.0)
- Stock alerts: toggleable minimum-level notifications with chat + sound (v1.5.0)
- Guild Bank Sort addon integration (v1.6.0)
- CSV/Discord/BBCode export (v1.7.0)

## Installation

1. Download from CurseForge (or clone this repo)
2. Copy `GuildBankLedger/` to your `Interface/AddOns/` directory
3. If installing from source, run `bash fetch-libs.sh` to download dependencies, or use CurseForge packager

### Dependencies

- Ace3 (AceAddon, AceDB, AceConsole, AceEvent, AceComm, AceSerializer, AceGUI, AceConfig, AceConfigDialog, AceConfigCmd)
- LibDBIcon-1.0, LibDataBroker-1.1, LibSharedMedia-3.0, LibDeflate

Auctionator is an optional dependency. With it installed, the Restock tab can search the Auction House and buy shortfalls. Restock still shows targets and stock without it; only the search and buy steps need it.

## Usage

| Command | Description |
|---------|-------------|
| `/gbl` | Toggle the ledger window |
| `/gbl show` | Toggle the ledger window |
| `/gbl status` | Show addon version, guild name, transaction count, last scan time |
| `/gbl scan` | Manually trigger a full guild bank scan |
| `/gbl restock` | Open the Restock tab |
| `/gbl cleanup` | Remove duplicate records from the database |
| `/gbl sortpreview` | Print the current sort plan without running it |
| `/gbl sortexec` | Run the current sort plan (needs sort access, bank open) |
| `/gbl sortcancel` | Stop a running sort |
| `/gbl deviations` | List every slot where the bank differs from the layout |
| `/gbl synclog` | Show the sync-channel session log in a copy-pastable pop-up |
| `/gbl sortlog` | Show the sort-channel session log in a copy-pastable pop-up |
| `/gbl systemlog` | Show the system-channel session log (restock purchases, bank scans, migrations) in a copy-pastable pop-up |
| `/gbl ledgerlog` | Show what each guild bank log read recorded: how many entries it read and stored per tab, and any entry it could not record. Also what the duplicate cleanup removed, and for now a temporary line per bank visit on what the bank's own log did between reads (#366) |
| `/gbl logs` | Show the master log: every channel, merged in timestamp order |
| `/gbl logs dump [N]` | Dump the last N master entries to chat (default 50) |
| `/gbl logs clear sync\|sort\|system\|ledger\|all` | Truncate a channel |
| `/gbl logs debug sync\|sort\|system\|ledger on\|off` | Toggle per-channel DEBUG-to-chat mirroring |
| `/gbl audit on\|off\|status\|clear` | Manage persistent log capture (on by default; off is the kill switch; clear wipes the whole account's captures) |
| `/gbl syncdiag` | Compare your addon version against every peer the client has seen |
| `/gbl epoch0` | Report records stamped with a zero timestamp (diagnostic for issue #93) |
| `/gbl bubbletest` | Show chat bubble filter diagnostics |
| `/gbl help` | Show available commands |

Scanning happens automatically when you open the guild bank. Results are saved per-guild in `SavedVariables/GuildBankLedgerDB.lua`.

## Restock

The Restock tab shows every item in your guild bank layout, grouped by tab, with its target count (from the layout), current stock, and how many are short; until the bank has been scanned this session the rows say "bank unknown" instead. Open it with `/gbl restock` or the Restock tab. Like the Sort tab, it needs sort access, and sort access alone is not enough: a rank the GM has restricted to Sync only does not get the tab even with a sort grant, and `/gbl restock` says so rather than opening it. The target is the larger of the layout's slots x per slot and the row's Store value on the Layout tab.

To buy the shortfall from the Auction House, install [Auctionator](https://www.curseforge.com/wow/addons/auctionator). Then:

1. Open the Auction House and Auctionator's Shopping tab.
2. Open the guild bank at least once in the session so Restock knows the current stock.
3. On the Restock tab, click Search to price every item the bank is short on. Until every step above is done the button is disabled and the banner says which one is missing. The list stays on screen: each row that was searched adds its lowest price and a Buy button with the estimated cost, and a row the Auction House has no listing for says so.
4. Buy items individually with each row's Buy button, or click Buy next to buy the first row still short; each click buys one row, because the game only starts an Auction House purchase from a click. The button shows how many rows are left, the row being bought says so, and a bought row shows what it cost. A row the Auction House lists as something other than a commodity (gear, a pet) says to buy it by hand.
5. The Auction House quotes the real total for that quantity, and the banner shows it: click Confirm to buy (Enter works too) or Cancel to drop it with nothing spent. Untick "Confirm at price" above the list to skip that pause and confirm each quote automatically, as long as it passes your budget and your gold.
6. Click Search again whenever you want fresh prices; what is in the mail from earlier purchases is kept and still counts as stock.

Restock spends real gold through WoW's commodity purchase flow. It refuses any purchase you cannot afford, and you can set a gold budget above the list to cap everything bought from one search; Buy next skips a row the budget or your gold cannot cover and moves to the next, the row says why, and raising the budget brings the skipped rows back. The line under the banner shows your gold and what the search has spent so far, counting only what Restock itself bought, so gold spent elsewhere while the window was closed changes nothing. Without Auctionator the tab still shows targets and shortfalls; only the search and buy steps need it. Every buy control is disabled until the Auction House window is open. A purchase the Auction House does not price, or does not answer, within a few seconds is given up on with a chat line rather than left waiting; a quote left unconfirmed for a minute is dropped the same way; if a confirmed purchase gets no answer, the run stops and the line says to check your mail before buying that item again. `/gbl logs` shows every auction house event the addon saw around a purchase.

Bought items arrive by mail, so the bank does not see them until you collect and deposit them. Restock remembers what you bought: the row shows "in the mail N" beside the bank count, the shortfall counts it as stock, and the entry clears once the bank log records you depositing that item. Deposit from another character, or send the items elsewhere, and the row's Clear button drops the entry by hand.

The Restock feature was originally created by Katorri (Guild Bank Restock) and is reimplemented here with permission.

## Development

### Requirements

- Lua 5.1
- LuaRocks
- busted (test runner)

### Setup (from source)

```bash
bash fetch-libs.sh    # download Ace3 and supporting libraries
```

### Running Tests

```bash
busted --verbose
```

### Linting

```bash
luacheck .
```

### Git hooks

A `pre-push` hook in `scripts/hooks/` mirrors the CI `Verify DEV_BUILD is nil` step so a forgotten dev flip fails locally in under a second instead of after a CI round-trip. Activate it once per clone:

```bash
git config core.hooksPath scripts/hooks
```

Override for an intentional WIP push: `git push --no-verify`.

### Reading a saved log session

The addon keeps the last ten sessions of its own logs in SavedVariables, and nothing in game renders a past one: `/gbl sortlog` and `/gbl logs` show the current session only. To read an earlier session, point the reader at the SavedVariables file:

```bash
lua scripts/audit-sessions.lua "<WoW>/_retail_/WTF/Account/<accountID>/SavedVariables/GuildBankLedger.lua"
lua scripts/audit-sessions.lua "<path>/GuildBankLedger.lua" --session 9 --md
```

With no options it lists the saved sessions. `--md` emits the skeleton of a capture record; see [docs/sort-logs/README.md](docs/sort-logs/README.md). Ten sessions is roughly nine loads, and a `/reload` counts, so read a run you care about soon after it happens.

## Contributing

Bug reports, feature requests, and pull requests are all welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full guide: quick-start setup, commit / versioning conventions, test expectations, and the PR review process.

## Support

If you find GuildBankLedger useful, consider supporting development:

- [Ko-fi](https://ko-fi.com/rexxybear)
- [GitHub Sponsors](https://github.com/sponsors/RussellFeinstein)

## License

MIT — see [LICENSE](LICENSE).
