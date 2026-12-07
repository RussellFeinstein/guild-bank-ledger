# GuildBankLedger Roadmap

## Shipped (v0.1.0 -- v0.37.0)

See [CHANGELOG.md](../CHANGELOG.md) for the full version history.

**Core recording** (v0.1.0--v0.6.0):
- Automatic scanning, transaction recording, item categorization
- Occurrence-based deduplication with event count metadata
- Money tracking (deposits, withdrawals, repairs, tab purchases)
- Per-player statistics (the tiered storage that once shipped beside them never ran and was removed: issue #62)
- Periodic re-scan every 5 seconds while the bank is open
- Tab recording for deposits and withdrawals (v0.37.0): every item transaction now stores the tab it happened in; previously only moves carried one

**Guild-wide sync** (v0.11.0--v0.30.x):
- AceComm protocol (HELLO / SYNC_REQUEST / SYNC_DATA / ACK / NACK / BUSY / LAYOUT_REQUEST / LAYOUT_DATA). MANIFEST shipped in v0.25.0 and was retired in v0.37.6: it existed only to score which peer to sync with next, which gossip does not need.
- Fingerprint-based delta sync with 6-hour bucket hashing
- LibDeflate compression, chunked transfer with 1-fragment chunks (510 B whole-message budget, covering records, event counts and the envelope together) and a 1.0s gap floor for cross-realm reliability
- Epidemic gossip propagation, free-agent pairing (retired the scored peer selection in v0.37.6), hash-gated HELLO reply suppression
- Bounded sessions (v0.37.7): a session carries about 300 records in whole buckets and reports what it held back, so a long backfill completes across a series of short sessions instead of one hours-long lock
- Retry logic, FPS-adaptive throttling, combat / zone change protection
- Peer canonicalization (`CanonicalPeerKey`) handling cross-realm and bare-name ambiguity correctly
- Per-chunk audit outcomes (ok / ackTimeout / nack / combatAbort / zoneAbort / busyAbort / sendFailed)
- Cross-version sync (v0.37.0): a `MIN_SYNC_VERSION` floor replaced the exact-match version gate, enforced at all three doors (`HandleHello`, `HandleSyncRequest`, `RequestSync`), so a mixed-version guild keeps converging; dev builds stay isolated in both directions
- Intake validation and repair (v0.37.0): type, enum, and shape checks on every synced record, `classID`/`subclassID` recomputed from `itemID` when damaged in transit, rejects counted separately from duplicates

**UI** (v0.3.0--v0.32.x):
- Tabbed interface: Transactions, Gold Log, Consumption, Sort, Layout, Restock, Sync, Changelog, About
- Filter bar (date range, category, type, hide moves)
- Sortable columns, minimap button
- Consumption dashboard: guild totals, top 10 consumers, top 15 items with trend columns
- Changelog tab with pagination (10 versions/page)
- Version label with update-available detection
- Right-aligned utility tabs (Sync, Changelog, About)
- Ko-fi donation link and CurseForge link on About tab
- Optional Silvermoon Citizen ambient-chatter filter (chat + bubbles)

**Sort + layout** (v0.28.0--v0.31.1):
- BankLayout: per-guild saved templates (display / overflow / ignore tab modes) with per-item slot counts and stack sizes
- SortPlanner: pure-function move planner with multi-pass cycle resolution
- SortExecutor: fire-and-forget execution on a one-second cadence with cursor-leak safety and a source-lift guard, a stall watchdog, and a full rescan and replan at the end of every pass until the plan converges or stops shrinking. Correctness comes from convergence, not per-op proof
- Layout tab editor with rank-gated write access
- Sort tab preview + rank-gated execute
- Bags as an optional sort source (#139): an "Include bags" toggle deposits any bag item the layout names as part of the sort, layout slots first and surplus to overflow, so a farming run does not have to be deposited by hand first. Source only, never a destination; bound, locked, and unnamed items are left alone. Off by default

**Restock** (v0.34.0, rebuilt through the Restock rework milestone from v0.39.18):
- Restock tab: layout-driven item list grouped by bank tab, on screen in every state of the flow, showing each item's target, current stock, what is in the mail, shortfall and status, with the price, the estimated cost and the outcome on each searched row; gated by sort access
- Auction House buying via the optional Auctionator addon (per-item and Buy next, one purchase per click since the game starts a purchase only from a click), each purchase pausing on its quoted total for Confirm unless the pause is turned off, spending real gold through the commodity flow with an affordability check and an optional per-search gold budget above the list
- Purchases stay counted as in the mail until the bank log records the deposit, so a second search does not offer them again; the search's preconditions are disabled states with the reason on the banner

**Logging** (v0.32.0):
- Per-channel session logs (sync cap 2000, sort cap 3000, system cap 500, ledger cap 500)
- Severity levels (DEBUG / INFO / WARN / ERROR) with `pcall(string.format)` fallback
- Surfaced on demand via `/gbl synclog`, `/gbl sortlog`, `/gbl systemlog`, `/gbl ledgerlog`, `/gbl logs` (master, interleaved by timestamp)
- Audit panel removed from the Sync tab; logs are diagnostic artifacts, not always-visible UI
- Transaction recording logs every bank log read to its own ledger channel (v0.42.0, #85): what each read found and stored per tab, and the entries it could not record
- The duplicate cleanup names what it removed on the same channel (v0.43.6, step 1 of #366): the caller, the trimmed groups of identical records largest first, and whether the removed copies were scanned here or received. Cleanups after a sync are listed up to 120 lines a session
- Persistent capture (v0.36.0): every channel persists to `GuildBankLedgerAuditDB` per session (version-stamped headers, per-channel caps, 10-session rotation), managed via `/gbl audit`. On by default; nothing is transmitted. The opt-in uploader is phases 2-3 of docs/PLAN-audit-log-upload.md and stays unbuilt

**Access control** (v0.15.0):
- GM-configurable rank threshold with 3 restriction modes (full / sync-only / own-transactions-only)
- Settings sync via HELLO protocol

**Accessibility** (v0.3.0):
- 4 colorblind-safe palettes (auto-detected from WoW settings)
- Triple encoding (shape + color + text), high contrast mode (WCAG AAA)
- Keyboard-navigation primitives (`RegisterFocusable`, `AdvanceFocus`, `SetFocusIndicator`); see Pre-1.0 readiness below for the wiring audit
- Font scaling (8-24pt)

**Infrastructure**:
- Schema migrations v1--v11 (all tested)
- GitHub Actions release pipeline (CurseForge + GitHub Releases via BigWigsMods/packager)
- Daily TOC interface-version auto-update workflow
- Doc-sync CI advisory for CurseForge description drift

---

## Current: Beta (v0.43.x)

Per-area status:

- **Mature**: recording, categorization, deduplication.
- **Active** (in guild use, improvements queued): sync (per-peer budgeting shipped; what remains is the capture-verified convergence demonstration), UI (sort and filter polish, the pagination controls, the window resize artifacts, and the Layout tab's refresh flicker, all of them queued behind the visual overhaul, where the native chassis and the one Table component replace the code that produces them rather than patching it), sort + layout (the Sort tab flow design pass and the open sort follow-ups on the tracker). Restock (new in v0.34.0): layout-driven targets and Auctionator buying are in guild use and being rebuilt from the design; the Store field on the Layout tab is the reserve-targets producer, shipped in v0.41.0.
- **Under audit**: accessibility. Palettes, contrast, triple encoding, and font scaling are wired; keyboard-navigation primitives exist but are not threaded through all UI widgets. Sort and Restock register focusables and capture the keys, and the focus ring only started drawing in #139: until then `SetFocusIndicator` recorded the state and painted nothing, so both tabs had a working focus walk that was invisible on screen. Treat that as the shape of the remaining gap rather than a solved problem, because it is exactly what the v0.3.0 primitives-without-wiring miss looked like and the tests could not see either one. Of the other tabs only Changelog registers focusables (its two pagination buttons), and no tab outside Sort and Restock captures a key, so nothing moves that focus. An independent audit pass is the next planned milestone and is a v1.0 release gate.
- **Under audit**: the storage layer. `docs/DATA-MODEL.md` measured the declared schema against a live 12,310-record file and found the defaults block, the record builders and the stored data all disagreeing. Tiered storage was removed rather than repaired, because compaction never once ran (issue #62). Schema migrations work but nothing pins the entry point of the ladder, and roughly 12% of everything ever received via sync arrived with mangled field names. Intake validation and repair shipped in v0.37.0, so new arrivals are checked before they land; the corrupted backlog already on disk is issue #75. Tracked under the Data model integrity milestone and a v1.0 release gate.

---

## Next: Pre-1.0 readiness

Items below block the v1.0 release.

One deliverable ships inside this window without gating the signal: the ledger export for WGA Raid Hub (#186, #187), which #188 builds ahead of the sync and data-model items because the hub's first paste is the first time this data leaves the guild's own installs. It carries its own integration gate rather than a release gate: the epoch-0 leak (#93) and the corrupted records on disk (#75) are repaired before that paste, and the export states what it left out and how much. It is a machine-readable format for one consumer, and is not the v1.7.0 Export row below.

- **Accessibility audit and keyboard-nav completion**: keyboard focus wired through every widget on every view, Tab/Shift+Tab through one shared key rule, focus rings verified to draw and advance across all tabs and modal dialogs, screen-reader audit, palette validation against the contrast targets the docs claim (#234 corrects the high-contrast values and the AAA claim first). The v0.3.0-v0.32.x infrastructure-without-wiring miss surfaced during the May 2026 doc sweep is the reason this is a release gate, not a Post-1.0 polish item. The verification pass is #238 and runs once, over the views the Visual overhaul rebuilds.
- **Data model integrity** (milestone): converge the declared schema, the record builders and the stored data. The MIN_SYNC_VERSION floor (#74) shipped in v0.37.0 carrying the milestone's two id-adjacent items, sync intake validation (#68) and the tab deposits and withdrawals never recorded (#67), because that release was the last compatibility break available cheaply. What remains lands as ordinary releases at no guild cost: repairing the corrupted records already on disk (#75) and the `peers` collision (#72). The exception was #332, which removed 561 records one client had stamped with its own realm, checks again after every sync, and raised the floor to v0.43.0 so the removal holds (Russell's beta-time call). The AceDB write-path test net (#77) and the guard against raising the schemaVersion default (#76) both shipped on 2026-09-24, and the defaults block (#71) was reconciled after them. The per-player category totals that were declared and never accumulated (#64) were removed rather than filled, since nothing read them. This sentence is a summary and not the order: the complete, current list for this milestone lives on the tracking issue (#188).
- **Sync convergence demonstration**: the per-peer budgeting this gate was written for has shipped in pieces (the 1.0s inter-chunk gap floor, the 300-record session cap with whole-bucket slicing, and the 60s superset-nudge throttle), so what remains is not a mechanism but a measurement: a capture from a whole guild showing a backfill converging without starving a peer. Reframed from "rate limiting pending" in v0.39.0 because that wording had outlived the work.
- **Security hardening**: a threat-model pass over every path that acts on a message another client sent, since an AceComm payload is attacker-controlled input: `HandleHello`, `HandleSyncData`, `AdoptRemoteBankLayout` and `MigrateSortAccessShape`. The plan for it is to be re-derived into `docs/PLAN-security-hardening.md` when the gate opens; it belongs on this list and was missing from it.
- **Restock rework** (milestone): the buy flow shipped working but never designed, thirteen steps behind five preconditions that failed into chat. The design landed first (#56, `docs/PLAN-restock-ux.md`) and the rebuild runs in gated steps: purchases are remembered until the ledger sees them deposited, a quote is shown and waits for a click, the list stays on screen in every state, and a blocked Search names its own reason. What is left before this signal is the rest of that order, on the milestone and on the cross-milestone tracker (#188).
- **Visual overhaul** (milestone): the roles, the access modes and the member view My record (`docs/PLAN-views-and-access.md`) over the native chassis, the theme tokens and one Table component (`docs/PLAN-visual-overhaul.md`). It absorbs History views rework: the Transactions, Gold Log and Consumption tabs shipped as data layers with rendering added later and were never designed as a set (#204), with pagination computed but no controls, the player and tab filters the README advertises without a widget, and a Type column that drops the color and icon the triple-encoding claim rests on. The rebuild lands in gated steps behind every functional arc on the cross-milestone tracker (#188). The one piece of it that could not wait shipped on its own in v0.41.2: members were seeing the whole ledger under the Own Transactions banner (#222).
- **Performance audit**: SavedVariables size profile and a UI debouncing pass on the heavy tabs. Compaction verification came off this list when compaction itself was retired.
- **Community feedback iteration**: address reports from active guild testers before the production-readiness signal.

---

## v1.0.0: Public Release

v1.0.0 signals production readiness, not a feature gate. It means:

1. Core features (logging, sync, dedup, storage, UI) are stable and tested.
2. Accessibility audit complete: keyboard navigation wired end-to-end across every UI widget, focus indicators verified, screen-reader audit passed, palettes validated against WCAG AAA contrast targets.
3. Schema migration path is reliable.
4. Sync protocol is rate-limited per peer, and gossip convergence is capture-verified: a guild whose members hold divergent datasets converges to a shared hash through HELLO-driven pairing alone, within a small number of session cycles and with no starved peer. Demonstrated from audit captures, not asserted from reading the code.
5. Breaking changes follow semver from v1.0.0 onward.

---

## Post-1.0

| Version | Feature | Scope |
|---------|---------|-------|
| v1.1.0 | **Analytics dashboard** | Six-section dashboard: headline stats, activity timeline (Tuesday-based WoW weeks via `C_DateAndTime.GetSecondsUntilWeeklyReset()`), category breakdown, gold flow, engagement distribution, item velocity. Consumption tab refocuses to per-player view, renamed "Players." The planned summary schema bump to v9 with `playerCounts` needs rethinking: it was designed against the daily/weekly summary tables that #62 retires |
| v1.2.0 | **Teams** | Raid team assignment (up to 4 teams), per-team consumption reports, team settings sync |
| v1.3.0 | **Alt linking** | Manual alt-main linking + guild note auto-detect, aggregated consumption, team auto-assignment |
| v1.4.0 | **Stock tab** | Passive view of current bank inventory; per-item quantities and categories; composes with existing BankLayout templates without new sync messages |
| v1.5.0 | **Stock alerts** | Configurable minimum stock levels per item; chat + sound notifications with per-item on/off toggle; auto re-arm after restock |
| v1.6.0 | **GBS integration** | Guild Bank Sort detection, pause recording during sorts, single "Sort" meta-transaction |
| v1.7.0 | **Export** | CSV, Discord Markdown, BBCode; filter-aware copy-to-clipboard from Transactions, Gold Log, Players. For people to read, and separate from the pre-1.0 machine-readable hub export (#186) |

## Engineering / Technical debt

Non-feature internal work, scheduled opportunistically (not version-gated).

- **Core.lua decomposition**: `src/Core.lua` is a roughly 3,300-line monolith (AceAddon bootstrap, lifecycle, slash commands, migrations, access control, and more). Break it into focused `src/` modules over time. The identified first slice is access control: extract `IsGuildMaster`, `GetAccessLevel`, `HasFullAccess`, `HasLayoutWrite`, `HasSortAccess`, `SaveSortAccess`, `MigrateSortAccessShape`, and their file-local helpers into a new `src/Access.lua` (methods stay on `GBL`, so the call sites do not change), optionally adding `BuildAccessPayload` / `MergeRemoteAccess` helpers so `src/Sync.lua` stops embedding access internals. Mechanical only, fully covered by existing access specs (`sortaccess_spec`, `access_control_spec`, `layout_write_access_spec`). Best done after the sortAccess sync work lands so those helpers absorb its merge code.
