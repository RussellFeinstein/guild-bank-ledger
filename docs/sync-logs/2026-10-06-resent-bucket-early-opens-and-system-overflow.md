# 2026-10-06 and 2026-10-07: one bucket sent to the same peer three times, two bank opens read before the log arrived, and a restock run past the system capture

## Session header

- Dates: 2026-10-06, 20:58 to 23:22 UTC (session 9 of the capture), and 2026-10-07, 17:03 to 17:49 UTC (session 10). Every time below is UTC, as the saved store holds it.
- Addon version: 0.43.2 on this client. Every peer in the two sync windows advertised v0.43.2.
- Local client: the maintainer's account, the sending side in every sync line here. 19,651 to 19,659 tx and 424 buckets on 2026-10-06; 19,706 tx and 427 buckets on 2026-10-07.
- Peers in the receipts: Flameus (19,489 to 19,513 tx advertised) and Eltherin-Area52 (5,680 to 5,778).

## Provenance, and what is missing

Read on 2026-11-30 from a copy of the SavedVariables file as saved on 2026-10-07, by session index with `scripts/audit-sessions.lua`. Nothing had been written about these lines before that date, 54 days after the sessions. The copy, and the game's own `.bak` of the save before it (2026-10-06), are kept outside the repository. This record is the only copy of the lines inside it.

| Session | Channel | Kept | Dropped | Window kept |
|---|---|---|---|---|
| 9 | sync | 1,000 | 6,168 | 22:46:01 to 23:22:51 |
| 9 | system | 300 | 847 | 21:59:15 to 22:02:58 |
| 9 | ledger | 148 | 0 | 21:05:26 to 23:22:36 |
| 9 | sort | 1,176 | 0 | recorded in `docs/sort-logs/2026-10-06-four-stale-low-bypasses-and-a-full-overflow-space.md` |
| 10 | sync | 1,000 | 2,104 | 17:32:45 to 17:49:12 |
| 10 | system | 5 | 0 | whole |
| 10 | ledger | 4 | 0 | whole |

So the sync lines before 22:46:01 on 2026-10-06 are gone, and with them the start of the first Flameus session below: its request, its prep and its first chunks. Session 10's sync lines before 17:32:45 are gone too, including the request that opened the Eltherin-Area52 session. The system channel of session 9 kept only the last 3 minutes and 43 seconds of a login that ran for over two hours.

## What the lines show

A first reading, counted from the raw lines below. The diagnosis is a later section.

### 1. One bucket went to Flameus three times in a row

- **Session A** ended at 22:49:29: `Send complete to Flameus - 462/462 chunks, 384 records, 467s`. Its start is outside the kept window.
- **Session B** was requested at 22:49:31, two seconds later. `Bucket filter: 424 local bucket(s), 50 remote detail bucket(s), 8 span(s) (8 differing), 18 matching, 406 differing`, then `Sending 392 tx to Flameus in 470 chunk(s), capped: 405 bucket(s) deferred`. It completed at 22:57:29: 470 of 470 chunks in 477 seconds, every chunk acknowledged on the first attempt.
- **Session C** was requested at 22:57:30, one second after B ended. The bucket filter line is the same, then `Sending 393 tx to Flameus in 471 chunk(s), capped: 405 bucket(s) deferred`. It ended at chunk 60 of 471 when Flameus went offline at 22:58:34.
- Each session sent one bucket and deferred the other 405 that differed. The tranche line reads the same in B and C: `Tranche rotation for Flameus: 1 in last tranche, 0 unchanged (demoted), 0 still selected`.
- **The receipts.** After A: `100% duped (365/366 received) - items: 95% (344/362), money: 95% (21/22)`. After B: `100% duped (366/366 received) - items: 93% (344/370), money: 100% (22/22)`.
- **How those two lines are built.** `redundancyText` in `src/Sync.lua` prints `duped / (stored + duped)` for the headline and for each segment. `FinishReceiving` subtracts what the receiver's post-sync cleanup removed from the headline's `stored` (`totalStored = math.max(0, totalStored - cleanupRemoved)`) and leaves the per-type counters as they were. So A reads 19 stored by type (18 items, 1 money) and 1 by the headline, and B reads 26 stored by type and 0 by the headline: the receiver's cleanup removed 18 records after A and at least 26 after B.
- **Flameus's advertised count** went 19,504 at 22:46:30 (inside A), 19,489 at 22:49:30 (one second after A ended), 19,513 at 22:54:30 (inside B). This client read 19,651, 19,658 and 19,659 at the same three moments.

### 2. Eltherin-Area52's receipt

`Send complete to Eltherin-Area52 - 408/408 chunks, 331 records, 423s` at 17:38:30, with `9% duped (29/331 received) - items: 11% (29/254), money: 0% (0/77)`. Here the headline and the segments agree: 302 stored. Its advertised count went from 5,680 at 17:37:09 to 5,778 at 17:38:31 and read 5,778 again at 17:41:09 and 17:47:09.

### 3. Two bank opens read before the log had arrived

Both ran `via=timeout`, the 2-second fallback in `ScanTransactions`, and each was the first bank open of its login.

- **Session 9, 21:05:26.** The open read `read=200 skipped=97`, with the WARN naming `T1=20 T2=19 T3=20 T4=14 T5=9 T6=2 M=13`. The rescan at 21:05:30 stored `new=96`: `T1=20/25 T2=19/25 T3=20/25 T4=14/25 T5=9/25 T6=2/25 T7=0/25 M=12/25`. Each of the 146 reads after it, to 23:22:36, carries `skipped=1`.
- **Session 10, 17:15:56.** The open read `read=0`, every log at `0/0`. The rescan at 17:16:00 stored `new=200`, every log at `25/25`. The next open was at 17:18:38, and the system channel has `Post-scan cleanup: removed 126 duplicate record(s)` at 17:18:39.
- The other seven opens in the two sessions ran `via=event`: six in session 9 and one in session 10. None of them read a log at `0/0`, and none skipped more than the one entry.

### 4. The restock run went past the system capture

Session 9 reads `dropped system:847`. Of the 300 lines kept, 248 are `Restock AH:` and 45 are `Restock pending:`, with 4 `Scan:`, 2 `Post-scan cleanup:` and 1 `Restock tab:`. They hold 22 `start` lines and 22 `COMMODITY_PURCHASE_SUCCEEDED` lines between 21:59:15 and 22:02:58: 293 lines for 22 purchases.

## Diagnosis

Added on 2026-11-30, after a code review of the convergence path on `main` at `3cd3d8e` (what a serve selects, what a receive stores, what the cleanup removes) and a run of the real `CleanupWithEventCounts` over copies of the two saved stores, in memory. Nothing here was read from the receiving side: neither peer's store or log is available.

**Corrected 2026-12-07.** The first version of this section said at least 15 of the 58 removed records were moves that happened. That came from setting a count of ops against a count of records, without reading the records. The measurement on #366 of 2026-12-07 read them: all 58 were this client's own re-reads, stored one or more hours after their entries first appeared (#371), and none was the only record of an event. What the hour lost is in what the store kept, 25 records for the 40 moves of the largest cluster and 22 of the sort's 104 prefixes short. Point 5, the paragraph under it and the first line of "What is not settled" are corrected in place.

### Why the one bucket was sent three times

1. **Each session sent the newest bucket alone.** `capped: 405 bucket(s) deferred` is the session cap doing its work. The tranche line reads `1 in last tranche, 0 unchanged (demoted)`: this client was at the bank, the bucket grew between sessions (384, 392, 393 records), so it never counted as unchanged and went first again.
2. **The receiver stored part of it and its cleanup removed about as much.** That is section 1's reading of the two receipts.
3. **The sender was offering records its own counts do not allow.** Run over the store saved at 23:23 UTC that night, the real cleanup removes 58 records, 45 of them from the six-hour bucket starting 18:00 UTC, which is the bucket being sent. Run over the store saved the next day it removes none.
4. **Those 58 did go, at the next login.** The record totals of the two saves close exactly: 19,687 less 58, plus the 200 stored at the session 10 open, less the 126 its cleanup removed, plus the 3 its later reads stored, is 19,706. Neither login pass writes a line, so the arithmetic is the only trace.
5. **The counts are too small for a busy hour.** An event count is the most identical entries one read of a log has shown (`StoreBatchRecords` in `src/Dedup.lua`), kept as a high-water mark, and a log shows 25 entries. The largest cluster the cleanup trims is 55 records of one move prefix inside one hour, against a count of 25. The sort log for that hour has 40 splits of that item from that tab. The store keeps 25 records for those 40 moves. The 30 it removed were copies scanned one and two hours later (#371), not records of the missing 15.

So the loop in section 1 has a sender half and a receiver half. The sender holds more records in a cluster than any count allows, copies its own rescans stored again. Every receiver's cleanup removes them on arrival, the bucket never matches, and while the sender stays at the bank nothing older than that bucket is sent.

### The review's ten findings against these lines and this store

| # | Finding | What the capture or the store says |
|---|---|---|
| 1 | The demote memory is replaced each session, so a capped serve alternates between its two newest tranches (reproduced in a scratch spec) | Not seen as an alternation. Its neighbour is: a bucket that keeps changing is never demoted, and 405 buckets wait behind it |
| 2 | Two records one hour slot apart with the same prefix and occurrence collapse into one on a receiver, which renames it each session (reproduced) | Not visible from the sending side. The store holds 289 such pairs |
| 3 | Two stores with equal counts and different ids for the same events swap ids every round | Not seen. This client was ahead on every round here |
| 4 | A cleanup's id rebuild leaves a store disagreeing with a peer that has not trimmed (reproduced) | On this store the rebuild after removing 58 left no id that was not already present |
| 5 | A record with an invalid timestamp is re-keyed by a cleanup and then stored again (reproduced) | The epoch-0 bucket heads every `Differing dates` line. The re-keying is not visible here. #93 holds the bucket |
| 6 | A chain of repeats under an hour apart is trimmed to its largest single-hour count, and stores keep different survivors (reproduced) | In the store: 3 chains span more than one hour slot and lose 7 records, one of them 9 records against counts of 4 and 4 |
| 7 | The foreign-realm twin drop is decided from each client's own roster cache | Not seen |
| 8 | A holder of surplus copies with no count is pulled from again every round | The store-and-trim loop is what the receipts show, with the counts present on the sender and too small, not absent |
| 9 | The side ahead by record count never pulls | On every Flameus round: `verdict=superset-skip` and `Bidirectional check: skipped - likely superset`. #345 holds it |
| 10 | A record the receiver rejects stays in the sender's bucket hash and is sent every round | No receipt here carries a rejected count |

### What is not settled

- Settled 2026-12-07: none of the 58 was the only record of an event. Still open is whether the 22 short prefixes lost their records to a cleanup earlier that evening or never had them stored. The saved stores hold the end state only.
- Whether Flameus's cleanup removed the same records the sender's own would. Its store is not here.
- Why Eltherin-Area52's advertised count rose by 98 against a receipt of 302 stored.
- Whether finding 1's alternation happens in play. A third complete session to one peer, with the first bucket unchanged, would show it.

## Raw log

By channel, oldest first, verbatim from `lua scripts/audit-sessions.lua <copy> --session N --channel <channel>`.

### Session 9, ledger channel (148 lines, whole)

```text
[21:05:26] Bank log read: on=open via=timeout new=36 items=24 money=12 read=200 skipped=97 refused=0 [T1=5/25 T2=3/25 T3=3/25 T4=0/25 T5=12/25 T6=1/25 T7=0/25 M=12/25]
[21:05:26] [WARN] Bank log read: on=open entries with no type or name, not recorded: T1=20 T2=19 T3=20 T4=14 T5=9 T6=2 M=13
[21:05:30] Bank log read: on=rescan via=event new=96 items=84 money=12 read=200 skipped=1 refused=0 [T1=20/25 T2=19/25 T3=20/25 T4=14/25 T5=9/25 T6=2/25 T7=0/25 M=12/25]
[21:05:57] Bank log read: on=rescan via=event new=28 items=28 money=0 read=200 skipped=1 refused=0 [T1=14/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=8/25 T7=6/25 M=0/25]
[21:06:21] Bank log read: on=rescan via=event new=8 items=8 money=0 read=200 skipped=1 refused=0 [T1=4/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:06:36] Bank log read: on=rescan via=event new=30 items=30 money=0 read=200 skipped=1 refused=0 [T1=15/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=15/25 M=0/25]
[21:06:51] Bank log read: on=rescan via=event new=14 items=14 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=3/25 T3=4/25 T4=0/25 T5=0/25 T6=7/25 T7=0/25 M=0/25]
[21:07:06] Bank log read: on=rescan via=event new=30 items=30 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=5/25 T4=0/25 T5=10/25 T6=4/25 T7=11/25 M=0/25]
[21:07:22] Bank log read: on=rescan via=event new=32 items=32 money=0 read=200 skipped=1 refused=0 [T1=2/25 T2=0/25 T3=0/25 T4=0/25 T5=6/25 T6=10/25 T7=14/25 M=0/25]
[21:07:37] Bank log read: on=rescan via=event new=12 items=12 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=6/25 T7=6/25 M=0/25]
[21:08:16] Bank log read: on=rescan via=event new=10 items=10 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=5/25 M=0/25]
[21:08:31] Bank log read: on=rescan via=event new=12 items=12 money=0 read=200 skipped=1 refused=0 [T1=2/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=5/25 M=0/25]
[21:09:36] Bank log read: on=rescan via=event new=8 items=8 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=4/25 M=0/25]
[21:12:04] Bank log read: on=open via=event new=0 items=0 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[21:16:00] Bank log read: on=open via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[21:16:48] Bank log read: on=rescan via=event new=15 items=15 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=3/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=11/25 M=0/25]
[21:17:03] Bank log read: on=rescan via=event new=15 items=15 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=10/25 M=0/25]
[21:17:18] Bank log read: on=rescan via=event new=13 items=13 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=9/25 T7=4/25 M=0/25]
[21:17:34] Bank log read: on=rescan via=event new=12 items=12 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=12/25 M=0/25]
[21:17:49] Bank log read: on=rescan via=event new=14 items=14 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=12/25 M=0/25]
[21:18:04] Bank log read: on=rescan via=event new=23 items=23 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=11/25 T7=12/25 M=0/25]
[21:18:20] Bank log read: on=rescan via=event new=16 items=16 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=8/25 T7=8/25 M=0/25]
[21:18:35] Bank log read: on=rescan via=event new=10 items=10 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=5/25 M=0/25]
[21:18:51] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=1/25 M=0/25]
[21:19:06] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:19:21] Bank log read: on=rescan via=event new=8 items=8 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=4/25 M=0/25]
[21:19:36] Bank log read: on=rescan via=event new=10 items=10 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=5/25 M=0/25]
[21:20:00] Bank log read: on=rescan via=event new=11 items=11 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=6/25 T7=5/25 M=0/25]
[21:20:16] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=1/25 M=0/25]
[21:20:59] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:22:33] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=1/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[21:22:36] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=1/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[21:24:13] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:24:17] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:24:24] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:24:28] Bank log read: on=rescan via=event new=6 items=6 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=6/25 M=0/25]
[21:24:31] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:24:35] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:24:42] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=2/25 M=0/25]
[21:24:45] Bank log read: on=rescan via=event new=5 items=5 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=5/25 M=0/25]
[21:24:49] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:24:52] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:24:56] Bank log read: on=rescan via=event new=7 items=7 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=6/25 T7=0/25 M=0/25]
[21:26:20] Bank log read: on=rescan via=event new=13 items=13 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=13/25 M=0/25]
[21:27:07] Bank log read: on=rescan via=event new=14 items=14 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=14/25 M=0/25]
[21:27:30] Bank log read: on=rescan via=event new=11 items=11 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=7/25 T7=4/25 M=0/25]
[21:27:52] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:29:08] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:29:29] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[21:30:30] Bank log read: on=rescan via=event new=5 items=5 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=0/25 M=0/25]
[21:30:37] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=0/25 M=0/25]
[21:30:41] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:30:45] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:31:10] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[21:31:13] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:31:17] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:31:38] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[21:31:42] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[21:31:53] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=2/25 M=0/25]
[21:31:56] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=2/25 M=0/25]
[21:32:11] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:32:14] Bank log read: on=rescan via=event new=5 items=5 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=5/25 M=0/25]
[21:32:18] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:32:43] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[21:32:47] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[21:33:01] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:34:16] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:34:20] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=0/25 M=0/25]
[21:34:24] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:34:27] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:34:31] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=0/25 M=0/25]
[21:34:34] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:35:21] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:35:53] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[21:36:28] Bank log read: on=rescan via=event new=7 items=7 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=3/25 M=0/25]
[21:36:50] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:38:05] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:38:22] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:38:25] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:38:51] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=1/25 M=0/25]
[21:39:06] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:39:21] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=2/25 M=0/25]
[21:40:02] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=1/25 M=0/25]
[21:40:59] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:41:06] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=0/25 M=0/25]
[21:41:10] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=3/25 T7=0/25 M=0/25]
[21:41:17] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:41:21] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:42:30] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=1/25 M=0/25]
[21:42:45] Bank log read: on=rescan via=event new=12 items=12 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=6/25 T7=6/25 M=0/25]
[21:44:00] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[21:44:22] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:45:11] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:47:24] Bank log read: on=rescan via=event new=7 items=7 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=7/25 M=0/25]
[21:56:57] Bank log read: on=open via=event new=0 items=0 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[21:57:14] Bank log read: on=rescan via=event new=5 items=5 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=5/25 T7=0/25 M=0/25]
[21:57:17] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=3/25 T7=0/25 M=0/25]
[21:57:21] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[21:57:28] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=0/25 M=0/25]
[21:57:32] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=0/25 M=0/25]
[21:57:35] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=4/25 T7=0/25 M=0/25]
[21:57:39] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[21:58:15] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:00:14] Bank log read: on=open via=event new=0 items=0 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:00:26] Bank log read: on=open via=event new=0 items=0 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:00:31] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=4/25 M=0/25]
[22:00:34] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[22:00:38] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=2/25 T7=0/25 M=0/25]
[22:00:41] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=3/25 M=0/25]
[22:00:45] Bank log read: on=rescan via=event new=6 items=6 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=6/25 M=0/25]
[22:00:48] Bank log read: on=rescan via=event new=5 items=5 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=5/25 M=0/25]
[22:02:54] Bank log read: on=open via=event new=0 items=0 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:06:34] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=3/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:06:38] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=4/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:06:41] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=3/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:06:45] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=2/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:06:52] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=3/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:07:03] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=1/25 T6=0/25 T7=0/25 M=0/25]
[22:08:27] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=2/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:12:36] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:12:40] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:22:32] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=2/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:22:35] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=1/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:28:23] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=1/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:29:31] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:33:52] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[22:42:39] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=1/25 T7=0/25 M=0/25]
[22:44:33] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=1/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:47:08] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=4/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:47:11] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=3/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[22:53:50] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=1/25 T6=0/25 T7=0/25 M=0/25]
[22:58:15] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:00:32] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[23:06:36] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=4/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:06:39] Bank log read: on=rescan via=event new=3 items=3 money=0 read=200 skipped=1 refused=0 [T1=3/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:06:43] Bank log read: on=rescan via=event new=4 items=4 money=0 read=200 skipped=1 refused=0 [T1=4/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:06:54] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=2/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:06:57] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=1/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:07:08] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=1/25 T6=0/25 T7=0/25 M=0/25]
[23:07:12] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=1/25 T6=0/25 T7=0/25 M=0/25]
[23:08:13] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[23:08:27] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=2/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:08:31] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[23:12:36] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:12:40] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=1/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:16:38] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=1/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
[23:19:32] Bank log read: on=rescan via=event new=1 items=0 money=1 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=1/25]
[23:22:36] Bank log read: on=rescan via=event new=2 items=2 money=0 read=200 skipped=1 refused=0 [T1=0/25 T2=0/25 T3=2/25 T4=0/25 T5=0/25 T6=0/25 T7=0/25 M=0/25]
```

### Session 10, ledger channel (4 lines, whole)

```text
[17:15:56] Bank log read: on=open via=timeout new=0 items=0 money=0 read=0 skipped=0 refused=0 [T1=0/0 T2=0/0 T3=0/0 T4=0/0 T5=0/0 T6=0/0 T7=0/0 M=0/0]
[17:16:00] Bank log read: on=rescan via=event new=200 items=175 money=25 read=200 skipped=0 refused=0 [T1=25/25 T2=25/25 T3=25/25 T4=25/25 T5=25/25 T6=25/25 T7=25/25 M=25/25]
[17:18:38] Bank log read: on=open via=event new=2 items=2 money=0 read=200 skipped=0 refused=0 [T1=1/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
[17:18:45] Bank log read: on=rescan via=event new=1 items=1 money=0 read=200 skipped=0 refused=0 [T1=0/25 T2=0/25 T3=0/25 T4=0/25 T5=0/25 T6=0/25 T7=1/25 M=0/25]
```

### Session 10, system channel (5 lines, whole)

```text
[17:16:00] Scan: T1=71(event) T2=93(event) T3=91(event) T4=91(event) T5=86(event) T6=98(event) T7=67(event) (597 total, 6s)
[17:16:15] Restock tab: watching for Auctionator's shopping frame every 0.5s
[17:16:16] Restock tab: hooked Auctionator's shopping frame
[17:18:39] Post-scan cleanup: removed 126 duplicate record(s)
[17:18:42] Scan: T1=70(event) T2=93(event) T3=91(event) T4=91(event) T5=86(event) T6=98(event) T7=67(event) (596 total, 5s)
```

### Session 9, system channel (300 lines kept of 1,147)

```text
[21:59:15] Restock AH: start state=CONFIRMING pending=it:240155 x4 t=+0.00s busy=yes ready=false via=next
[21:59:15] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:240155 x4 t=+0.00s busy=yes ready=false
[21:59:15] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:240155 x4 t=+0.00s busy=yes ready=false
[21:59:15] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:240155 x4 t=+0.32s busy=yes ready=false
[21:59:15] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:240155 x4 t=+0.32s busy=yes ready=false unit=1382g total=5528g price in, awaiting confirm
[21:59:15] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:240155 x4 t=+0.69s busy=no ready=true ignored (quote awaits confirm)
[21:59:16] Restock AH: confirm click state=CONFIRMING pending=it:240155 x4 t=+0.93s busy=yes ready=true confirm issued
[21:59:16] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:240155 x4 t=+0.93s busy=yes ready=false
[21:59:16] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:240155 x4 t=+1.26s busy=yes ready=false
[21:59:16] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:240155 x4 t=+1.26s busy=yes ready=false handled
[21:59:16] Restock pending: it:240155 x4 added, 4 in the mail
[21:59:16] Restock AH: step done state=READY pending=none t=+1.26s busy=yes ready=false next=3 awaiting click
[21:59:17] Restock AH: start state=CONFIRMING pending=it:243951 x4 t=+0.00s busy=yes ready=true via=next
[21:59:17] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243951 x4 t=+0.00s busy=yes ready=false
[21:59:17] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243951 x4 t=+0.22s busy=yes ready=false
[21:59:17] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243951 x4 t=+0.22s busy=yes ready=false unit=1144g 1s total=4576g 4s price in, awaiting confirm
[21:59:17] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243951 x4 t=+0.60s busy=no ready=true ignored (quote awaits confirm)
[21:59:17] Restock AH: confirm click state=CONFIRMING pending=it:243951 x4 t=+0.79s busy=yes ready=true confirm issued
[21:59:17] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243951 x4 t=+0.79s busy=yes ready=false
[21:59:18] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243951 x4 t=+1.08s busy=yes ready=false
[21:59:18] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243951 x4 t=+1.08s busy=yes ready=false handled
[21:59:18] Restock pending: it:243951 x4 added, 4 in the mail
[21:59:18] Restock AH: step done state=READY pending=none t=+1.08s busy=yes ready=false next=4 awaiting click
[21:59:18] Restock AH: start state=CONFIRMING pending=it:243953 x4 t=+0.00s busy=yes ready=false via=next
[21:59:18] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243953 x4 t=+0.00s busy=yes ready=false
[21:59:19] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243953 x4 t=+0.00s busy=yes ready=false
[21:59:19] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243953 x4 t=+0.43s busy=yes ready=false
[21:59:19] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243953 x4 t=+0.43s busy=yes ready=false unit=879g 1s total=3516g 4s price in, awaiting confirm
[21:59:19] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243953 x4 t=+0.83s busy=no ready=true ignored (quote awaits confirm)
[21:59:19] Restock AH: confirm click state=CONFIRMING pending=it:243953 x4 t=+0.98s busy=yes ready=true confirm issued
[21:59:19] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243953 x4 t=+0.98s busy=yes ready=false
[21:59:20] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243953 x4 t=+1.28s busy=yes ready=false
[21:59:20] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243953 x4 t=+1.28s busy=yes ready=false handled
[21:59:20] Restock pending: it:243953 x4 added, 4 in the mail
[21:59:20] Restock AH: step done state=READY pending=none t=+1.28s busy=yes ready=false next=5 awaiting click
[21:59:20] Restock AH: start state=CONFIRMING pending=it:243957 x4 t=+0.00s busy=yes ready=false via=next
[21:59:20] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243957 x4 t=+0.00s busy=yes ready=false
[21:59:20] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243957 x4 t=+0.19s busy=yes ready=false
[21:59:21] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243957 x4 t=+0.36s busy=yes ready=false
[21:59:21] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243957 x4 t=+0.36s busy=yes ready=false unit=919g 97s total=3679g 88s price in, awaiting confirm
[21:59:21] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243957 x4 t=+0.74s busy=no ready=true ignored (quote awaits confirm)
[21:59:21] Restock AH: confirm click state=CONFIRMING pending=it:243957 x4 t=+0.89s busy=yes ready=true confirm issued
[21:59:21] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243957 x4 t=+0.89s busy=yes ready=false
[21:59:21] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243957 x4 t=+1.16s busy=yes ready=false
[21:59:21] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243957 x4 t=+1.16s busy=yes ready=false handled
[21:59:21] Restock pending: it:243957 x4 added, 4 in the mail
[21:59:21] Restock AH: step done state=READY pending=none t=+1.16s busy=yes ready=false next=6 awaiting click
[21:59:22] Restock AH: start state=CONFIRMING pending=it:243959 x4 t=+0.00s busy=yes ready=false via=next
[21:59:22] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243959 x4 t=+0.00s busy=yes ready=false
[21:59:22] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243959 x4 t=+0.00s busy=yes ready=false
[21:59:22] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243959 x4 t=+0.40s busy=yes ready=false
[21:59:23] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243959 x4 t=+0.60s busy=yes ready=false
[21:59:23] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243959 x4 t=+0.60s busy=yes ready=false unit=849g 96s total=3399g 84s price in, awaiting confirm
[21:59:23] Restock AH: confirm click state=CONFIRMING pending=it:243959 x4 t=+0.91s busy=yes ready=false confirm waits for ready
[21:59:23] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=CONFIRMING pending=it:243959 x4 t=+0.91s busy=yes ready=true confirm issued
[21:59:23] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243959 x4 t=+0.91s busy=yes ready=false
[21:59:23] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243959 x4 t=+1.35s busy=yes ready=false
[21:59:23] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243959 x4 t=+1.35s busy=yes ready=false handled
[21:59:23] Restock pending: it:243959 x4 added, 4 in the mail
[21:59:23] Restock AH: step done state=READY pending=none t=+1.35s busy=yes ready=false next=7 awaiting click
[21:59:24] Restock AH: start state=CONFIRMING pending=it:243963 x4 t=+0.00s busy=yes ready=false via=next
[21:59:24] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243963 x4 t=+0.00s busy=yes ready=false
[21:59:24] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243963 x4 t=+0.17s busy=yes ready=false
[21:59:24] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243963 x4 t=+0.38s busy=yes ready=false
[21:59:24] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243963 x4 t=+0.58s busy=yes ready=false
[21:59:24] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243963 x4 t=+0.58s busy=yes ready=false unit=615g 81s total=2463g 24s price in, awaiting confirm
[21:59:25] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243963 x4 t=+0.95s busy=no ready=true ignored (quote awaits confirm)
[21:59:25] Restock AH: confirm click state=CONFIRMING pending=it:243963 x4 t=+1.07s busy=yes ready=true confirm issued
[21:59:25] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243963 x4 t=+1.07s busy=yes ready=false
[21:59:25] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243963 x4 t=+1.43s busy=yes ready=false
[21:59:25] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243963 x4 t=+1.43s busy=yes ready=false handled
[21:59:25] Restock pending: it:243963 x4 added, 4 in the mail
[21:59:25] Restock AH: step done state=READY pending=none t=+1.43s busy=yes ready=false next=8 awaiting click
[21:59:26] Restock AH: start state=CONFIRMING pending=it:243973 x4 t=+0.00s busy=yes ready=false via=next
[21:59:26] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243973 x4 t=+0.00s busy=yes ready=false
[21:59:26] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243973 x4 t=+0.00s busy=yes ready=false
[21:59:26] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243973 x4 t=+0.36s busy=yes ready=false
[21:59:26] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243973 x4 t=+0.36s busy=yes ready=false unit=1633g 49s total=6533g 96s price in, awaiting confirm
[21:59:27] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243973 x4 t=+0.74s busy=no ready=true ignored (quote awaits confirm)
[21:59:27] Restock AH: confirm click state=CONFIRMING pending=it:243973 x4 t=+0.92s busy=yes ready=true confirm issued
[21:59:27] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243973 x4 t=+0.92s busy=yes ready=false
[21:59:27] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243973 x4 t=+1.29s busy=yes ready=false
[21:59:27] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243973 x4 t=+1.29s busy=yes ready=false handled
[21:59:27] Restock pending: it:243973 x4 added, 4 in the mail
[21:59:27] Restock AH: step done state=READY pending=none t=+1.29s busy=yes ready=false next=9 awaiting click
[21:59:28] Restock AH: start state=CONFIRMING pending=it:243977 x4 t=+0.00s busy=yes ready=false via=next
[21:59:28] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243977 x4 t=+0.00s busy=yes ready=false
[21:59:28] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243977 x4 t=+0.00s busy=yes ready=false
[21:59:28] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243977 x4 t=+0.37s busy=yes ready=false
[21:59:28] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243977 x4 t=+0.60s busy=yes ready=false
[21:59:28] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243977 x4 t=+0.60s busy=yes ready=false unit=2637g 99s total=10551g 96s price in, awaiting confirm
[21:59:29] Restock AH: confirm click state=CONFIRMING pending=it:243977 x4 t=+0.88s busy=yes ready=false confirm waits for ready
[21:59:29] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=CONFIRMING pending=it:243977 x4 t=+0.88s busy=yes ready=true confirm issued
[21:59:29] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243977 x4 t=+0.88s busy=yes ready=false
[21:59:29] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243977 x4 t=+1.41s busy=yes ready=false
[21:59:29] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243977 x4 t=+1.41s busy=yes ready=false handled
[21:59:29] Restock pending: it:243977 x4 added, 4 in the mail
[21:59:29] Restock AH: step done state=READY pending=none t=+1.41s busy=yes ready=false next=10 awaiting click
[21:59:30] Restock AH: start state=CONFIRMING pending=it:243981 x4 t=+0.00s busy=yes ready=false via=next
[21:59:30] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243981 x4 t=+0.00s busy=yes ready=false
[21:59:30] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243981 x4 t=+0.00s busy=yes ready=false
[21:59:30] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243981 x4 t=+0.33s busy=yes ready=false
[21:59:30] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243981 x4 t=+0.57s busy=yes ready=false
[21:59:30] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243981 x4 t=+0.57s busy=yes ready=false unit=1085g 63s total=4342g 52s price in, awaiting confirm
[21:59:31] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243981 x4 t=+0.93s busy=no ready=true ignored (quote awaits confirm)
[21:59:31] Restock AH: confirm click state=CONFIRMING pending=it:243981 x4 t=+1.04s busy=yes ready=true confirm issued
[21:59:31] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243981 x4 t=+1.04s busy=yes ready=false
[21:59:31] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243981 x4 t=+1.42s busy=yes ready=false
[21:59:31] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243981 x4 t=+1.42s busy=yes ready=false handled
[21:59:31] Restock pending: it:243981 x4 added, 4 in the mail
[21:59:31] Restock AH: step done state=READY pending=none t=+1.42s busy=yes ready=false next=11 awaiting click
[21:59:32] Restock AH: start state=CONFIRMING pending=it:243983 x4 t=+0.00s busy=yes ready=false via=next
[21:59:32] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243983 x4 t=+0.00s busy=yes ready=false
[21:59:32] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243983 x4 t=+0.00s busy=yes ready=false
[21:59:32] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243983 x4 t=+0.36s busy=yes ready=false
[21:59:32] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243983 x4 t=+0.36s busy=yes ready=false unit=1333g total=5332g price in, awaiting confirm
[21:59:32] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243983 x4 t=+0.75s busy=no ready=true ignored (quote awaits confirm)
[21:59:33] Restock AH: confirm click state=CONFIRMING pending=it:243983 x4 t=+0.91s busy=yes ready=true confirm issued
[21:59:33] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243983 x4 t=+0.91s busy=yes ready=false
[21:59:33] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243983 x4 t=+1.20s busy=yes ready=false
[21:59:33] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243983 x4 t=+1.20s busy=yes ready=false handled
[21:59:33] Restock pending: it:243983 x4 added, 4 in the mail
[21:59:33] Restock AH: step done state=READY pending=none t=+1.20s busy=yes ready=false next=12 awaiting click
[21:59:33] Restock AH: start state=CONFIRMING pending=it:243987 x4 t=+0.00s busy=yes ready=false via=next
[21:59:33] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243987 x4 t=+0.00s busy=yes ready=false
[21:59:34] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243987 x4 t=+0.00s busy=yes ready=false
[21:59:34] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243987 x4 t=+0.34s busy=yes ready=false
[21:59:34] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243987 x4 t=+0.34s busy=yes ready=false unit=899g total=3596g price in, awaiting confirm
[21:59:34] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243987 x4 t=+0.68s busy=no ready=true ignored (quote awaits confirm)
[21:59:34] Restock AH: confirm click state=CONFIRMING pending=it:243987 x4 t=+0.88s busy=yes ready=true confirm issued
[21:59:34] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243987 x4 t=+0.88s busy=yes ready=false
[21:59:35] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243987 x4 t=+1.16s busy=yes ready=false
[21:59:35] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243987 x4 t=+1.16s busy=yes ready=false handled
[21:59:35] Restock pending: it:243987 x4 added, 4 in the mail
[21:59:35] Restock AH: step done state=READY pending=none t=+1.16s busy=yes ready=false next=13 awaiting click
[21:59:35] Restock AH: start state=CONFIRMING pending=it:243991 x4 t=+0.00s busy=yes ready=false via=next
[21:59:35] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:243991 x4 t=+0.00s busy=yes ready=false
[21:59:35] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243991 x4 t=+0.17s busy=yes ready=false
[21:59:35] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243991 x4 t=+0.36s busy=yes ready=false
[21:59:35] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:243991 x4 t=+0.36s busy=yes ready=false unit=1144g total=4576g price in, awaiting confirm
[21:59:36] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:243991 x4 t=+0.71s busy=no ready=true ignored (quote awaits confirm)
[21:59:36] Restock AH: confirm click state=CONFIRMING pending=it:243991 x4 t=+0.91s busy=yes ready=true confirm issued
[21:59:36] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:243991 x4 t=+0.91s busy=yes ready=false
[21:59:36] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:243991 x4 t=+1.15s busy=yes ready=false
[21:59:36] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:243991 x4 t=+1.15s busy=yes ready=false handled
[21:59:36] Restock pending: it:243991 x4 added, 4 in the mail
[21:59:36] Restock AH: step done state=READY pending=none t=+1.15s busy=yes ready=false next=14 awaiting click
[21:59:37] Restock AH: start state=CONFIRMING pending=it:244003 x4 t=+0.00s busy=yes ready=true via=next
[21:59:37] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244003 x4 t=+0.00s busy=yes ready=false
[21:59:37] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244003 x4 t=+0.00s busy=yes ready=false
[21:59:37] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244003 x4 t=+0.00s busy=yes ready=false unit=1229g total=4916g price in, awaiting confirm
[21:59:37] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244003 x4 t=+0.55s busy=no ready=true ignored (quote awaits confirm)
[21:59:38] Restock AH: confirm click state=CONFIRMING pending=it:244003 x4 t=+0.85s busy=yes ready=true confirm issued
[21:59:38] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244003 x4 t=+0.85s busy=yes ready=false
[21:59:38] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244003 x4 t=+1.08s busy=yes ready=false
[21:59:38] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244003 x4 t=+1.08s busy=yes ready=false handled
[21:59:38] Restock pending: it:244003 x4 added, 4 in the mail
[21:59:38] Restock AH: step done state=READY pending=none t=+1.08s busy=yes ready=false next=15 awaiting click
[21:59:39] Restock AH: start state=CONFIRMING pending=it:244007 x4 t=+0.00s busy=yes ready=false via=next
[21:59:39] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244007 x4 t=+0.00s busy=yes ready=false
[21:59:39] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244007 x4 t=+0.00s busy=yes ready=false
[21:59:39] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244007 x4 t=+0.37s busy=yes ready=false
[21:59:39] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244007 x4 t=+0.57s busy=yes ready=false
[21:59:39] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244007 x4 t=+0.57s busy=yes ready=false unit=1299g 99s total=5199g 96s price in, awaiting confirm
[21:59:40] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244007 x4 t=+0.92s busy=no ready=true ignored (quote awaits confirm)
[21:59:40] Restock AH: confirm click state=CONFIRMING pending=it:244007 x4 t=+1.10s busy=yes ready=true confirm issued
[21:59:40] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244007 x4 t=+1.10s busy=yes ready=false
[21:59:40] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244007 x4 t=+1.42s busy=yes ready=false
[21:59:40] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244007 x4 t=+1.42s busy=yes ready=false handled
[21:59:40] Restock pending: it:244007 x4 added, 4 in the mail
[21:59:40] Restock AH: step done state=READY pending=none t=+1.42s busy=yes ready=false next=16 awaiting click
[21:59:41] Restock AH: start state=CONFIRMING pending=it:244009 x4 t=+0.00s busy=yes ready=false via=next
[21:59:41] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244009 x4 t=+0.00s busy=yes ready=false
[21:59:41] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244009 x4 t=+0.00s busy=yes ready=false
[21:59:41] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244009 x4 t=+0.36s busy=yes ready=false
[21:59:41] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244009 x4 t=+0.57s busy=yes ready=false
[21:59:41] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244009 x4 t=+0.57s busy=yes ready=false unit=988g total=3952g price in, awaiting confirm
[21:59:41] Restock AH: confirm click state=CONFIRMING pending=it:244009 x4 t=+0.81s busy=yes ready=false confirm waits for ready
[21:59:42] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=CONFIRMING pending=it:244009 x4 t=+0.81s busy=yes ready=true confirm issued
[21:59:42] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244009 x4 t=+0.81s busy=yes ready=false
[21:59:42] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244009 x4 t=+1.20s busy=yes ready=false
[21:59:42] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244009 x4 t=+1.20s busy=yes ready=false handled
[21:59:42] Restock pending: it:244009 x4 added, 4 in the mail
[21:59:42] Restock AH: step done state=READY pending=none t=+1.20s busy=yes ready=false next=17 awaiting click
[21:59:42] Restock AH: start state=CONFIRMING pending=it:244015 x4 t=+0.00s busy=yes ready=false via=next
[21:59:42] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244015 x4 t=+0.00s busy=yes ready=false
[21:59:43] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244015 x4 t=+0.20s busy=yes ready=false
[21:59:43] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244015 x4 t=+0.39s busy=yes ready=false
[21:59:43] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244015 x4 t=+0.39s busy=yes ready=false unit=849g 96s total=3399g 84s price in, awaiting confirm
[21:59:43] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244015 x4 t=+0.76s busy=no ready=true ignored (quote awaits confirm)
[21:59:43] Restock AH: confirm click state=CONFIRMING pending=it:244015 x4 t=+0.96s busy=yes ready=true confirm issued
[21:59:43] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244015 x4 t=+0.96s busy=yes ready=false
[21:59:44] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244015 x4 t=+1.36s busy=yes ready=false
[21:59:44] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244015 x4 t=+1.36s busy=yes ready=false handled
[21:59:44] Restock pending: it:244015 x4 added, 4 in the mail
[21:59:44] Restock AH: step done state=READY pending=none t=+1.36s busy=yes ready=false next=18 awaiting click
[21:59:44] Restock AH: start state=CONFIRMING pending=it:244017 x4 t=+0.00s busy=yes ready=false via=next
[21:59:44] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244017 x4 t=+0.00s busy=yes ready=false
[21:59:44] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244017 x4 t=+0.18s busy=yes ready=false
[21:59:45] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244017 x4 t=+0.40s busy=yes ready=false
[21:59:45] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244017 x4 t=+0.40s busy=yes ready=false unit=894g 97s total=3579g 88s price in, awaiting confirm
[21:59:45] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244017 x4 t=+0.75s busy=no ready=true ignored (quote awaits confirm)
[21:59:45] Restock AH: confirm click state=CONFIRMING pending=it:244017 x4 t=+0.97s busy=yes ready=true confirm issued
[21:59:45] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244017 x4 t=+0.97s busy=yes ready=false
[21:59:46] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244017 x4 t=+1.35s busy=yes ready=false
[21:59:46] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244017 x4 t=+1.35s busy=yes ready=false handled
[21:59:46] Restock pending: it:244017 x4 added, 4 in the mail
[21:59:46] Restock AH: step done state=READY pending=none t=+1.35s busy=yes ready=false next=19 awaiting click
[21:59:46] Restock AH: start state=CONFIRMING pending=it:244021 x4 t=+0.00s busy=yes ready=false via=next
[21:59:46] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244021 x4 t=+0.00s busy=yes ready=false
[21:59:46] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244021 x4 t=+0.00s busy=yes ready=false
[21:59:47] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244021 x4 t=+0.35s busy=yes ready=false
[21:59:47] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244021 x4 t=+0.52s busy=yes ready=false
[21:59:47] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244021 x4 t=+0.52s busy=yes ready=false unit=439g 50s total=1758g price in, awaiting confirm
[21:59:47] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244021 x4 t=+0.89s busy=no ready=true ignored (quote awaits confirm)
[21:59:47] Restock AH: confirm click state=CONFIRMING pending=it:244021 x4 t=+1.02s busy=yes ready=true confirm issued
[21:59:47] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244021 x4 t=+1.02s busy=yes ready=false
[21:59:48] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244021 x4 t=+1.76s busy=yes ready=false
[21:59:48] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244021 x4 t=+1.76s busy=yes ready=false handled
[21:59:48] Restock pending: it:244021 x4 added, 4 in the mail
[21:59:48] Restock AH: step done state=READY pending=none t=+1.76s busy=yes ready=false next=20 awaiting click
[21:59:48] Restock AH: start state=CONFIRMING pending=it:244029 x4 t=+0.00s busy=yes ready=false via=next
[21:59:48] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244029 x4 t=+0.00s busy=yes ready=false
[21:59:49] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244029 x4 t=+0.16s busy=yes ready=false
[21:59:49] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244029 x4 t=+0.38s busy=yes ready=false
[21:59:49] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244029 x4 t=+0.58s busy=yes ready=false
[21:59:49] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244029 x4 t=+0.58s busy=yes ready=false unit=1722g 74s total=6890g 96s price in, awaiting confirm
[21:59:49] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244029 x4 t=+0.94s busy=no ready=true ignored (quote awaits confirm)
[21:59:50] Restock AH: confirm click state=CONFIRMING pending=it:244029 x4 t=+1.12s busy=yes ready=true confirm issued
[21:59:50] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244029 x4 t=+1.12s busy=yes ready=false
[21:59:50] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244029 x4 t=+1.45s busy=yes ready=false
[21:59:50] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244029 x4 t=+1.45s busy=yes ready=false handled
[21:59:50] Restock pending: it:244029 x4 added, 4 in the mail
[21:59:50] Restock AH: step done state=READY pending=none t=+1.45s busy=yes ready=false next=21 awaiting click
[21:59:51] Restock AH: start state=CONFIRMING pending=it:244031 x4 t=+0.00s busy=yes ready=false via=next
[21:59:51] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244031 x4 t=+0.00s busy=yes ready=false
[21:59:51] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244031 x4 t=+0.00s busy=yes ready=false
[21:59:51] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244031 x4 t=+0.27s busy=yes ready=false
[21:59:51] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244031 x4 t=+0.27s busy=yes ready=false unit=1595g 98s total=6383g 92s price in, awaiting confirm
[21:59:51] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244031 x4 t=+0.62s busy=no ready=true ignored (quote awaits confirm)
[21:59:51] Restock AH: confirm click state=CONFIRMING pending=it:244031 x4 t=+0.86s busy=yes ready=true confirm issued
[21:59:51] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244031 x4 t=+0.86s busy=yes ready=false
[21:59:52] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244031 x4 t=+1.05s busy=yes ready=false
[21:59:52] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244031 x4 t=+1.05s busy=yes ready=false handled
[21:59:52] Restock pending: it:244031 x4 added, 4 in the mail
[21:59:52] Restock AH: step done state=READY pending=none t=+1.05s busy=yes ready=false next=22 awaiting click
[21:59:52] Restock AH: start state=CONFIRMING pending=it:244641 x4 t=+0.00s busy=yes ready=false via=next
[21:59:52] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244641 x4 t=+0.00s busy=yes ready=false
[21:59:52] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244641 x4 t=+0.00s busy=yes ready=false
[21:59:53] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244641 x4 t=+0.36s busy=yes ready=false
[21:59:53] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244641 x4 t=+0.36s busy=yes ready=false unit=1298g 68s total=5194g 72s price in, awaiting confirm
[21:59:53] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244641 x4 t=+0.70s busy=no ready=true ignored (quote awaits confirm)
[21:59:53] Restock AH: confirm click state=CONFIRMING pending=it:244641 x4 t=+0.90s busy=yes ready=true confirm issued
[21:59:53] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244641 x4 t=+0.90s busy=yes ready=false
[21:59:54] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244641 x4 t=+1.28s busy=yes ready=false
[21:59:54] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244641 x4 t=+1.28s busy=yes ready=false handled
[21:59:54] Restock pending: it:244641 x4 added, 4 in the mail
[21:59:54] Restock AH: step done state=READY pending=none t=+1.28s busy=yes ready=false next=23 awaiting click
[21:59:54] Restock AH: start state=CONFIRMING pending=it:244643 x4 t=+0.00s busy=yes ready=false via=next
[21:59:54] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED state=CONFIRMING pending=it:244643 x4 t=+0.00s busy=yes ready=false
[21:59:54] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244643 x4 t=+0.16s busy=yes ready=false
[21:59:55] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244643 x4 t=+0.36s busy=yes ready=false
[21:59:55] Restock AH: COMMODITY_PRICE_UPDATED state=PRICED pending=it:244643 x4 t=+0.36s busy=yes ready=false unit=1343g 98s total=5375g 92s price in, awaiting confirm
[21:59:55] Restock AH: AUCTION_HOUSE_THROTTLED_SYSTEM_READY state=PRICED pending=it:244643 x4 t=+0.70s busy=no ready=true ignored (quote awaits confirm)
[21:59:55] Restock AH: confirm click state=CONFIRMING pending=it:244643 x4 t=+0.93s busy=yes ready=true confirm issued
[21:59:55] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_SENT state=CONFIRMING pending=it:244643 x4 t=+0.93s busy=yes ready=false
[21:59:55] Restock AH: AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED state=CONFIRMING pending=it:244643 x4 t=+1.11s busy=yes ready=false
[21:59:55] Restock AH: COMMODITY_PURCHASE_SUCCEEDED state=CONFIRMING pending=it:244643 x4 t=+1.11s busy=yes ready=false handled
[21:59:55] Restock pending: it:244643 x4 added, 4 in the mail
[21:59:55] Restock AH: step done state=READY pending=none t=+1.11s busy=yes ready=false list done
[22:00:00] Restock tab: shopping tab hidden, state=READY redrew blocker=ah-closed
[22:00:15] Post-scan cleanup: removed 5 duplicate record(s)
[22:00:19] Scan: T1=98(event) T2=98(event) T3=98(event) T4=95(event) T5=92(event) T6=98(event) T7=64(event) (643 total, 6s)
[22:00:30] Scan: T1=98(event) T2=98(event) T3=98(event) T4=95(event) T5=92(event) T6=98(event) T7=64(event) (643 total, 5s)
[22:00:31] Restock pending: it:243977 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +62s after the purchase)
[22:00:31] Restock pending: it:243973 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +64s after the purchase)
[22:00:31] Restock pending: it:243963 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +66s after the purchase)
[22:00:31] Restock pending: it:243959 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +68s after the purchase)
[22:00:34] Restock pending: it:243951 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +76s after the purchase)
[22:00:34] Restock pending: it:243953 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +74s after the purchase)
[22:00:34] Restock pending: it:243957 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +73s after the purchase)
[22:00:38] Restock pending: it:240155 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +82s after the purchase)
[22:00:38] Restock pending: it:240133 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +84s after the purchase)
[22:00:41] Restock pending: it:244643 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +46s after the purchase)
[22:00:41] Restock pending: it:244641 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +47s after the purchase)
[22:00:41] Restock pending: it:244017 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +55s after the purchase)
[22:00:45] Restock pending: it:244021 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +57s after the purchase)
[22:00:45] Restock pending: it:244029 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +55s after the purchase)
[22:00:45] Restock pending: it:244031 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +53s after the purchase)
[22:00:45] Restock pending: it:244015 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +61s after the purchase)
[22:00:45] Restock pending: it:244009 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +63s after the purchase)
[22:00:45] Restock pending: it:244007 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +65s after the purchase)
[22:00:48] Restock pending: it:244003 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +70s after the purchase)
[22:00:48] Restock pending: it:243981 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +77s after the purchase)
[22:00:48] Restock pending: it:243983 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +75s after the purchase)
[22:00:48] Restock pending: it:243987 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +73s after the purchase)
[22:00:48] Restock pending: it:243991 deposit x4 by Rexxybear-Tichondrius, cleared (recorded +72s after the purchase)
[22:01:03] Scan: T1=98(event) T2=98(event) T3=98(event) T4=95(event) T5=92(event) T6=98(event) T7=64(event) (643 total, 5s)
[22:02:54] Post-scan cleanup: removed 1 duplicate record(s)
[22:02:58] Scan: T1=98(event) T2=98(event) T3=98(event) T4=95(event) T5=92(event) T6=98(event) T7=64(event) (643 total, 5s)
```

### Session 9, sync channel (1,000 lines kept of 7,168)

```text
[22:46:01] Chunk 257 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:02] Chunk 258 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:03] Chunk 259 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:46:04] Sending chunk 260/462 to Flameus (1 records, 338->232 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[22:46:04] Chunk 260 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:04] ACK from Flameus for chunk 260/462, 0.6s RTT, wire-to-ACK=0.63s
[22:46:05] Chunk 261 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:06] Chunk 262 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:46:07] Chunk 263 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:08] Chunk 264 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:09] Chunk 265 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:10] Chunk 266 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:11] Chunk 267 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:12] Chunk 268 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:13] Chunk 269 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:14] Sending chunk 270/462 to Flameus (1 records, 340->232 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.01s)
[22:46:14] Chunk 270 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:15] ACK from Flameus for chunk 270/462, 0.7s RTT, wire-to-ACK=0.70s
[22:46:15] Chunk 271 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:16] Chunk 272 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:17] Chunk 273 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:18] Chunk 274 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:19] Chunk 275 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:20] Chunk 276 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:21] Chunk 277 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:22] Chunk 278 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:23] Chunk 279 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:24] Sending chunk 280/462 to Flameus (1 records, 340->233 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.02s)
[22:46:24] Chunk 280 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:24] ACK from Flameus for chunk 280/462, 0.5s RTT, wire-to-ACK=0.47s
[22:46:25] Chunk 281 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:26] Chunk 282 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:27] Chunk 283 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:46:28] Chunk 284 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:46:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:46:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4531tx refusal=below-floor
[22:46:29] Chunk 285 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:46:30] Chunk 286 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:46:30] RECV GUILD from Flameus (HELLO)
[22:46:30] HELLO round Flameus: verdict=superset-skip reply=sync-active peer=v0.43.2 remote=19504tx local=19651tx hash=2293256779/1731412511 buckets=424
[22:46:31] Chunk 287 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:32] Chunk 288 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:33] Chunk 289 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:34] Sending chunk 290/462 to Flameus (1 records, 338->234 bytes, 69% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.01s)
[22:46:34] Chunk 290 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:35] ACK from Flameus for chunk 290/462, 0.5s RTT, wire-to-ACK=0.54s
[22:46:35] Chunk 291 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:36] Chunk 292 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:37] Chunk 293 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:38] Chunk 294 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:39] Chunk 295 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:40] Chunk 296 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:41] Chunk 297 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:42] Chunk 298 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:43] Chunk 299 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:44] Sending chunk 300/462 to Flameus (1 records, 340->234 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.01s)
[22:46:44] Chunk 300 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:46:45] ACK from Flameus for chunk 300/462, 0.7s RTT, wire-to-ACK=0.67s
[22:46:45] Chunk 301 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:46] Chunk 302 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:46:47] Chunk 303 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:46:48] Chunk 304 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:46:49] Chunk 305 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:46:50] Chunk 306 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:46:51] Sent HELLO (tx: 19651, hash: 2293256779)
[22:46:51] Chunk 307 transmitted (0.00s queue-to-wire, CTL.avail=3680)
[22:46:52] Chunk 308 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:46:53] Chunk 309 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:46:54] Sending chunk 310/462 to Flameus (1 records, 334->227 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.04s)
[22:46:54] Chunk 310 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:46:55] ACK from Flameus for chunk 310/462, 0.5s RTT, wire-to-ACK=0.54s
[22:46:55] Chunk 311 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:46:56] Chunk 312 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:46:57] Chunk 313 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:46:58] Chunk 314 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:46:59] Chunk 315 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:47:00] Chunk 316 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:01] Chunk 317 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:02] Chunk 318 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:03] Chunk 319 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:04] Sending chunk 320/462 to Flameus (1 records, 331->221 bytes, 66% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.00s)
[22:47:04] Chunk 320 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:47:05] ACK from Flameus for chunk 320/462, 0.6s RTT, wire-to-ACK=0.60s
[22:47:05] Chunk 321 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:47:06] Chunk 322 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:07] Chunk 323 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:08] Chunk 324 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:47:09] Chunk 325 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:10] Chunk 326 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:11] Chunk 327 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:12] Chunk 328 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:47:14] Chunk 329 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:15] Sending chunk 330/462 to Flameus (1 records, 330->224 bytes, 67% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.02s)
[22:47:15] Chunk 330 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:15] ACK from Flameus for chunk 330/462, 0.7s RTT, wire-to-ACK=0.73s
[22:47:16] Chunk 331 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:17] Chunk 332 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:18] Chunk 333 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:47:19] Chunk 334 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:20] Chunk 335 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:21] Chunk 336 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:22] Chunk 337 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:23] Chunk 338 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:24] Chunk 339 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:25] Sending chunk 340/462 to Flameus (1 records, 331->224 bytes, 67% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.02s)
[22:47:25] Chunk 340 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:25] ACK from Flameus for chunk 340/462, 0.6s RTT, wire-to-ACK=0.57s
[22:47:26] Chunk 341 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:27] Chunk 342 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:28] Chunk 343 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:29] Chunk 344 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:47:30] Chunk 345 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:31] Chunk 346 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:32] Chunk 347 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:33] Chunk 348 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:34] Chunk 349 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:47:35] Sending chunk 350/462 to Flameus (1 records, 330->222 bytes, 67% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.02s)
[22:47:35] Chunk 350 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:47:35] ACK from Flameus for chunk 350/462, 0.6s RTT, wire-to-ACK=0.58s
[22:47:36] Chunk 351 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:37] Chunk 352 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:38] Chunk 353 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:39] Chunk 354 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:40] Chunk 355 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:41] Chunk 356 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:42] Chunk 357 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:43] Chunk 358 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:44] Chunk 359 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:45] Sending chunk 360/462 to Flameus (1 records, 333->227 bytes, 68% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.02s)
[22:47:45] Chunk 360 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:45] ACK from Flameus for chunk 360/462, 0.5s RTT, wire-to-ACK=0.48s
[22:47:46] Chunk 361 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:47] Chunk 362 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:48] Chunk 363 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:49] Chunk 364 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:47:50] Chunk 365 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:51] Chunk 366 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:52] Chunk 367 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:47:53] Chunk 368 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:54] Chunk 369 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:55] Sending chunk 370/462 to Flameus (1 records, 332->224 bytes, 67% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.00s)
[22:47:55] Chunk 370 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:56] ACK from Flameus for chunk 370/462, 0.6s RTT, wire-to-ACK=0.59s
[22:47:56] Chunk 371 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:57] Chunk 372 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:47:58] Chunk 373 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:47:59] Chunk 374 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:00] Chunk 375 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:01] Chunk 376 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:02] Chunk 377 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:03] Chunk 378 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:04] Chunk 379 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:05] Sending chunk 380/462 to Flameus (1 records, 334->228 bytes, 68% of raw, CTL.avail=3732, CTLq=0/0/0, gap=1.02s)
[22:48:05] Chunk 380 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:06] ACK from Flameus for chunk 380/462, 0.6s RTT, wire-to-ACK=0.64s
[22:48:06] Chunk 381 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:48:07] Chunk 382 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:48:08] Chunk 383 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:48:09] Chunk 384 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:48:10] Chunk 385 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:11] Chunk 386 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:12] Chunk 387 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:13] Chunk 388 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:14] Chunk 389 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:15] Sending chunk 390/462 to Flameus (1 records, 334->227 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.01s)
[22:48:15] Chunk 390 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:16] ACK from Flameus for chunk 390/462, 0.6s RTT, wire-to-ACK=0.57s
[22:48:16] Chunk 391 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:17] Chunk 392 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:18] Chunk 393 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:19] Chunk 394 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:21] Chunk 395 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:22] Chunk 396 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:23] Chunk 397 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:24] Chunk 398 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:25] Chunk 399 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:26] Sending chunk 400/462 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[22:48:26] Chunk 400 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:26] ACK from Flameus for chunk 400/462, 0.6s RTT, wire-to-ACK=0.57s
[22:48:27] Chunk 401 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:28] Chunk 402 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:48:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:48:29] Chunk 403 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:30] Chunk 404 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:31] Chunk 405 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:32] Chunk 406 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:33] Chunk 407 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:34] Chunk 408 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:35] Chunk 409 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:36] Sending chunk 410/462 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[22:48:36] Chunk 410 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:36] ACK from Flameus for chunk 410/462, 0.6s RTT, wire-to-ACK=0.58s
[22:48:37] Chunk 411 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:38] Chunk 412 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:39] Chunk 413 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:40] Chunk 414 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:41] Chunk 415 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:48:42] Chunk 416 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:48:43] Chunk 417 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:48:44] Chunk 418 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:48:45] Chunk 419 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:48:46] Sending chunk 420/462 to Flameus (1 records, 330->225 bytes, 68% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.00s)
[22:48:46] Chunk 420 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:46] ACK from Flameus for chunk 420/462, 0.6s RTT, wire-to-ACK=0.57s
[22:48:47] Chunk 421 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:48] Chunk 422 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:49] Chunk 423 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:48:50] Chunk 424 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:48:51] Chunk 425 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:48:52] Chunk 426 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:53] Chunk 427 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:48:54] Chunk 428 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:48:55] Chunk 429 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:48:56] Sending chunk 430/462 to Flameus (1 records, 330->224 bytes, 67% of raw, CTL.avail=3738, CTLq=0/0/0, gap=1.00s)
[22:48:56] Chunk 430 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:48:56] ACK from Flameus for chunk 430/462, 0.6s RTT, wire-to-ACK=0.61s
[22:48:57] Chunk 431 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:58] Chunk 432 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:48:59] Chunk 433 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:49:00] Chunk 434 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:49:01] Chunk 435 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:49:02] Chunk 436 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:49:03] Chunk 437 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:04] Chunk 438 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:49:05] Chunk 439 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:49:06] Sending chunk 440/462 to Flameus (1 records, 331->224 bytes, 67% of raw, CTL.avail=3738, CTLq=0/0/0, gap=1.01s)
[22:49:06] Chunk 440 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:07] ACK from Flameus for chunk 440/462, 0.6s RTT, wire-to-ACK=0.57s
[22:49:07] Chunk 441 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:08] Chunk 442 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:09] Chunk 443 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:49:10] Chunk 444 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:49:11] Chunk 445 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:49:12] Chunk 446 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:49:13] Chunk 447 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:49:14] Chunk 448 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:15] Chunk 449 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:49:16] Sending chunk 450/462 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3740, CTLq=0/0/0, gap=1.03s)
[22:49:16] Chunk 450 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:49:17] ACK from Flameus for chunk 450/462, 0.6s RTT, wire-to-ACK=0.61s
[22:49:17] Chunk 451 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:49:18] Chunk 452 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:49:19] Chunk 453 transmitted (0.00s queue-to-wire, CTL.avail=3760)
[22:49:20] Chunk 454 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:49:21] Chunk 455 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:49:22] Chunk 456 transmitted (0.00s queue-to-wire, CTL.avail=3749)
[22:49:23] Chunk 457 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:49:24] Chunk 458 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:49:25] Chunk 459 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:49:26] Sending chunk 460/462 to Flameus (2 records, 420->237 bytes, 56% of raw, CTL.avail=3719, CTLq=0/0/0, gap=1.01s)
[22:49:26] Chunk 460 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[22:49:27] ACK from Flameus for chunk 460/462, 0.6s RTT, wire-to-ACK=0.57s
[22:49:27] Chunk 461 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:49:28] Sending chunk 462/462 to Flameus (1 records, 299->204 bytes, 68% of raw, CTL.avail=3721, CTLq=0/0/0, gap=1.02s)
[22:49:28] Chunk 462 transmitted (0.00s queue-to-wire, CTL.avail=3756)
[22:49:29] ACK from Flameus for chunk 462/462, 0.6s RTT, wire-to-ACK=0.57s
[22:49:29] RECV WHISPER from Flameus (SYNC_RECEIPT)
[22:49:29] Receipt from Flameus: 100% duped (365/366 received) - items: 95% (344/362), money: 95% (21/22)
[22:49:29] Send complete to Flameus - 462/462 chunks, 384 records, 467s
[22:49:29] Sync stats: 0 CTL deferrals, 0 overlapped timers, longest stall 0.0s, 1 HELLO replies suppressed, 0 NACKs received
[22:49:29] Sync outcomes for Flameus: 462 on 1st, 0 on 2nd, 0 on 3rd+, aborted: 0 ackTimeout + 0 combat + 0 zone + 0 busy + 0 offline + 0 disabled, session complete
[22:49:29] Retry causes for Flameus: ackTimeout=0, nack=0, chunkFail=0.0%, p_frag=0.0% (n=1.0 frags/chunk)
[22:49:29] Compression for Flameus: 50% / 68% / 71% of raw (min/med/max), 1 chunk(s) over 1 fragment
[22:49:29] Wire-to-ACK for Flameus: 0.20s / 0.57s / 0.78s (min/med/max), timeout 3s
[22:49:30] Bidirectional check: skipped - likely superset (local=19658 > remote=19504)
[22:49:30] Sent HELLO reply to Flameus (tx: 19658, hash: 1732693741)
[22:49:30] Nudged behind peer Flameus to pull (superset, bidirectional hash-gate bypass)
[22:49:30] RECV GUILD from Flameus (HELLO)
[22:49:30] Sent HELLO reply to Flameus (tx: 19658, hash: 1732693741)
[22:49:30] HELLO round Flameus: verdict=superset-skip reply=sent peer=v0.43.2 remote=19489tx local=19658tx hash=1732693741/3096226226 buckets=424
[22:49:31] RECV WHISPER from Flameus (SYNC_REQUEST)
[22:49:31] Bucket filter: 424 local bucket(s), 50 remote detail bucket(s), 8 span(s) (8 differing), 18 matching, 406 differing
[22:49:31] Differing dates: 1969-12-31 19:00, 2026-01-15 19:00, 2026-01-16 01:00, 2026-03-06 01:00, 2026-03-11 20:00, 2026-03-20 20:00, 2026-03-24 20:00, 2026-03-25 02:00, 2026-03-26 20:00, 2026-03-27 14:00, 2026-03-28 14:00, 2026-03-28 20:00, 2026-03-29 14:00, 2026-03-30 20:00, 2026-03-31 14:00, 2026-03-31 20:00, 2026-04-02 20:00, 2026-04-04 20:00, 2026-04-05 02:00, 2026-04-05 14:00, 2026-04-05 20:00, 2026-04-06 20:00, 2026-04-07 02:00, 2026-04-07 08:00, 2026-04-07 14:00, 2026-04-07 20:00, 2026-04-08 14:00, 2026-04-08 20:00, 2026-04-09 20:00, 2026-04-10 02:00, 2026-04-10 08:00, 2026-04-10 14:00, 2026-04-10 20:00, 2026-04-11 02:00, 2026-04-11 08:00, 2026-04-11 14:00, 2026-04-11 20:00, 2026-04-12 02:00, 2026-04-12 08:00, 2026-04-12 14:00, 2026-04-12 20:00, 2026-04-13 08:00, 2026-04-13 14:00, 2026-04-13 20:00, 2026-04-14 02:00, 2026-04-14 08:00, 2026-04-14 14:00, 2026-04-14 20:00, 2026-04-15 02:00, 2026-04-15 08:00, 2026-04-15 14:00, 2026-04-15 20:00, 2026-04-16 02:00, 2026-04-16 14:00, 2026-04-16 20:00, 2026-04-17 08:00, 2026-04-17 14:00, 2026-04-17 20:00, 2026-04-18 02:00, 2026-04-18 08:00, 2026-04-18 14:00, 2026-04-18 20:00, 2026-04-19 02:00, 2026-04-19 08:00, 2026-04-19 14:00, 2026-04-19 20:00, 2026-04-20 02:00, 2026-04-20 14:00, 2026-04-20 20:00, 2026-04-21 14:00, 2026-04-21 20:00, 2026-04-22 02:00, 2026-04-22 08:00, 2026-04-22 14:00, 2026-04-22 20:00, 2026-04-23 02:00, 2026-04-23 08:00, 2026-04-23 14:00, 2026-04-23 20:00, 2026-04-24 08:00, 2026-04-24 14:00, 2026-04-24 20:00, 2026-04-25 02:00, 2026-04-25 08:00, 2026-04-25 14:00, 2026-04-25 20:00, 2026-04-26 02:00, 2026-04-26 14:00, 2026-04-26 20:00, 2026-04-27 08:00, 2026-04-27 14:00, 2026-04-27 20:00, 2026-04-28 08:00, 2026-04-28 14:00, 2026-04-28 20:00, 2026-04-29 02:00, 2026-04-29 08:00, 2026-04-29 14:00, 2026-04-29 20:00, 2026-04-30 14:00, 2026-04-30 20:00, 2026-05-01 08:00, 2026-05-01 20:00, 2026-05-02 02:00, 2026-05-02 20:00, 2026-05-03 08:00, 2026-05-03 14:00, 2026-05-03 20:00, 2026-05-04 02:00, 2026-05-04 08:00, 2026-05-04 14:00, 2026-05-04 20:00, 2026-05-05 02:00, 2026-05-05 08:00, 2026-05-05 14:00, 2026-05-05 20:00, 2026-05-06 02:00, 2026-05-06 08:00, 2026-05-06 14:00, 2026-05-06 20:00, 2026-05-07 20:00, 2026-05-08 02:00, 2026-05-08 08:00, 2026-05-08 14:00, 2026-05-08 20:00, 2026-05-09 08:00, 2026-05-09 14:00, 2026-05-09 20:00, 2026-05-10 14:00, 2026-05-10 20:00, 2026-05-11 02:00, 2026-05-11 08:00, 2026-05-11 14:00, 2026-05-11 20:00, 2026-05-12 14:00, 2026-05-12 20:00, 2026-05-13 14:00, 2026-05-13 20:00, 2026-05-14 14:00, 2026-05-14 20:00, 2026-05-15 08:00, 2026-05-15 14:00, 2026-05-16 02:00, 2026-05-17 08:00, 2026-05-17 20:00, 2026-05-18 08:00, 2026-05-18 14:00, 2026-05-18 20:00, 2026-05-19 14:00, 2026-05-19 20:00, 2026-05-20 02:00, 2026-05-20 08:00, 2026-05-20 20:00, 2026-05-21 08:00, 2026-05-21 14:00, 2026-05-21 20:00, 2026-05-22 02:00, 2026-05-22 08:00, 2026-05-22 14:00, 2026-05-22 20:00, 2026-05-23 14:00, 2026-05-24 20:00, 2026-05-25 14:00, 2026-05-26 20:00, 2026-05-27 14:00, 2026-05-27 20:00, 2026-05-28 14:00, 2026-05-30 20:00, 2026-05-31 20:00, 2026-06-01 14:00, 2026-06-01 20:00, 2026-06-02 08:00, 2026-06-02 14:00, 2026-06-02 20:00, 2026-06-04 20:00, 2026-06-05 20:00, 2026-06-06 14:00, 2026-06-06 20:00, 2026-06-07 08:00, 2026-06-07 14:00, 2026-06-07 20:00, 2026-06-08 14:00, 2026-06-08 20:00, 2026-06-09 02:00, 2026-06-09 08:00, 2026-06-09 14:00, 2026-06-09 20:00, 2026-06-10 20:00, 2026-06-11 20:00, 2026-06-12 08:00, 2026-06-13 02:00, 2026-06-14 08:00, 2026-06-14 14:00, 2026-06-14 20:00, 2026-06-15 14:00, 2026-06-15 20:00, 2026-06-16 02:00, 2026-06-16 14:00, 2026-06-16 20:00, 2026-06-17 20:00, 2026-06-18 20:00, 2026-06-20 02:00, 2026-06-20 14:00, 2026-06-21 14:00, 2026-06-21 20:00, 2026-06-22 08:00, 2026-06-22 14:00, 2026-06-22 20:00, 2026-06-23 08:00, 2026-06-23 14:00, 2026-06-23 20:00, 2026-06-24 14:00, 2026-06-24 20:00, 2026-06-25 20:00, 2026-07-01 02:00, 2026-07-01 14:00, 2026-07-01 20:00, 2026-07-03 20:00, 2026-07-06 08:00, 2026-07-06 14:00, 2026-07-06 20:00, 2026-07-07 14:00, 2026-07-07 20:00, 2026-07-08 14:00, 2026-07-08 20:00, 2026-07-11 14:00, 2026-07-13 20:00, 2026-07-14 02:00, 2026-07-14 08:00, 2026-07-14 14:00, 2026-07-14 20:00, 2026-07-16 08:00, 2026-07-16 20:00, 2026-07-17 02:00, 2026-07-18 14:00, 2026-07-21 14:00, 2026-07-21 20:00, 2026-07-22 02:00, 2026-07-22 20:00, 2026-07-25 08:00, 2026-07-25 14:00, 2026-07-25 20:00, 2026-07-26 14:00, 2026-07-27 20:00, 2026-07-28 14:00, 2026-07-28 20:00, 2026-07-29 02:00, 2026-07-30 20:00, 2026-07-31 08:00, 2026-08-02 20:00, 2026-08-04 14:00, 2026-08-04 20:00, 2026-08-05 20:00, 2026-08-06 14:00, 2026-08-06 20:00, 2026-08-07 02:00, 2026-08-07 08:00, 2026-08-07 14:00, 2026-08-08 20:00, 2026-08-09 20:00, 2026-08-10 14:00, 2026-08-10 20:00, 2026-08-11 20:00, 2026-08-12 08:00, 2026-08-12 14:00, 2026-08-12 20:00, 2026-08-13 02:00, 2026-08-13 08:00, 2026-08-13 14:00, 2026-08-13 20:00, 2026-08-14 02:00, 2026-08-14 08:00, 2026-08-14 14:00, 2026-08-14 20:00, 2026-08-15 02:00, 2026-08-15 08:00, 2026-08-15 14:00, 2026-08-16 20:00, 2026-08-17 20:00, 2026-08-18 02:00, 2026-08-18 08:00, 2026-08-18 14:00, 2026-08-18 20:00, 2026-08-19 02:00, 2026-08-19 08:00, 2026-08-19 14:00, 2026-08-19 20:00, 2026-08-20 08:00, 2026-08-20 14:00, 2026-08-20 20:00, 2026-08-21 02:00, 2026-08-21 08:00, 2026-08-21 14:00, 2026-08-21 20:00, 2026-08-22 14:00, 2026-08-22 20:00, 2026-08-23 02:00, 2026-08-23 14:00, 2026-08-23 20:00, 2026-08-24 02:00, 2026-08-24 08:00, 2026-08-24 14:00, 2026-08-24 20:00, 2026-08-25 02:00, 2026-08-25 08:00, 2026-08-25 14:00, 2026-08-25 20:00, 2026-08-26 02:00, 2026-08-26 08:00, 2026-08-26 14:00, 2026-08-26 20:00, 2026-08-27 02:00, 2026-08-27 08:00, 2026-08-27 14:00, 2026-08-27 20:00, 2026-08-28 08:00, 2026-08-28 14:00, 2026-08-28 20:00, 2026-08-29 02:00, 2026-08-29 14:00, 2026-08-29 20:00, 2026-08-30 08:00, 2026-08-30 14:00, 2026-08-30 20:00, 2026-08-31 08:00, 2026-08-31 14:00, 2026-08-31 20:00, 2026-09-01 08:00, 2026-09-01 14:00, 2026-09-01 20:00, 2026-09-02 02:00, 2026-09-02 08:00, 2026-09-02 14:00, 2026-09-02 20:00, 2026-09-03 02:00, 2026-09-03 08:00, 2026-09-03 14:00, 2026-09-03 20:00, 2026-09-04 02:00, 2026-09-04 08:00, 2026-09-04 14:00, 2026-09-04 20:00, 2026-09-05 02:00, 2026-09-05 14:00, 2026-09-06 14:00, 2026-09-06 20:00, 2026-09-07 14:00, 2026-09-07 20:00, 2026-09-08 02:00, 2026-09-08 08:00, 2026-09-08 14:00, 2026-09-08 20:00, 2026-09-09 14:00, 2026-09-09 20:00, 2026-09-10 08:00, 2026-09-10 14:00, 2026-09-10 20:00, 2026-09-11 02:00, 2026-09-11 14:00, 2026-09-11 20:00, 2026-09-12 08:00, 2026-09-12 14:00, 2026-09-13 02:00, 2026-09-13 14:00, 2026-09-13 20:00, 2026-09-14 14:00, 2026-09-14 20:00, 2026-09-15 08:00, 2026-09-15 14:00, 2026-09-15 20:00, 2026-09-16 02:00, 2026-09-16 08:00, 2026-09-16 14:00, 2026-09-16 20:00, 2026-09-17 08:00, 2026-09-17 14:00, 2026-09-17 20:00, 2026-09-18 02:00, 2026-09-18 08:00, 2026-09-18 20:00, 2026-09-19 14:00, 2026-09-19 20:00, 2026-09-20 08:00, 2026-09-20 14:00, 2026-09-21 14:00, 2026-09-21 20:00, 2026-09-22 14:00, 2026-09-22 20:00, 2026-09-24 02:00, 2026-09-24 08:00, 2026-09-24 14:00, 2026-09-24 20:00, 2026-09-25 02:00, 2026-09-25 08:00, 2026-09-25 20:00, 2026-09-26 02:00, 2026-09-26 14:00, 2026-09-28 20:00, 2026-09-29 14:00, 2026-09-29 20:00, 2026-09-30 14:00, 2026-10-01 20:00, 2026-10-03 14:00, 2026-10-03 20:00, 2026-10-06 02:00, 2026-10-06 14:00
[22:49:32] Sending 13969 item tx + 5437 money tx from differing days
[22:49:32] Tranche rotation for Flameus: 1 in last tranche, 0 unchanged (demoted), 0 still selected
[22:49:32] Send order newest-first: 2026-10-06 14:00 back to 1969-12-31 19:00
[22:49:32] Prep complete for Flameus: 19658 examined, 392 selected, 40 tick(s), 1.47s
[22:49:32] Sending 392 tx to Flameus in 470 chunk(s), capped: 405 bucket(s) deferred
[22:49:32] Sending chunk 1/470 to Flameus (0 records, 396->220 bytes, 55% of raw, CTL.avail=3559, CTLq=0/0/0)
[22:49:32] Chunk 1 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:49:33] ACK from Flameus for chunk 1/470, 0.7s RTT, wire-to-ACK=0.71s
[22:49:33] Chunk 2 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:49:34] Chunk 3 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[22:49:35] Chunk 4 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[22:49:36] Chunk 5 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[22:49:37] Chunk 6 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:49:38] Chunk 7 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:49:39] Chunk 8 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:49:40] Chunk 9 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:49:41] Sending chunk 10/470 to Flameus (0 records, 389->234 bytes, 60% of raw, CTL.avail=3724, CTLq=0/0/0, gap=1.01s)
[22:49:41] Chunk 10 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:49:42] ACK from Flameus for chunk 10/470, 0.5s RTT, wire-to-ACK=0.47s
[22:49:42] Chunk 11 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:49:43] Chunk 12 transmitted (0.00s queue-to-wire, CTL.avail=3710)
[22:49:44] Chunk 13 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:49:45] Chunk 14 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:49:46] Chunk 15 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[22:49:47] Chunk 16 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:49:48] Chunk 17 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:49:49] Chunk 18 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:49:50] Chunk 19 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:49:51] Sending chunk 20/470 to Flameus (0 records, 396->247 bytes, 62% of raw, CTL.avail=3721, CTLq=0/0/0, gap=1.00s)
[22:49:51] Chunk 20 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[22:49:52] ACK from Flameus for chunk 20/470, 0.6s RTT, wire-to-ACK=0.60s
[22:49:52] Chunk 21 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:49:53] Chunk 22 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:49:54] Chunk 23 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[22:49:55] Chunk 24 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[22:49:56] Chunk 25 transmitted (0.00s queue-to-wire, CTL.avail=3753)
[22:49:57] Chunk 26 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:49:58] Chunk 27 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:49:59] Chunk 28 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:50:00] Chunk 29 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:50:01] Sending chunk 30/470 to Flameus (0 records, 397->219 bytes, 55% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[22:50:01] Chunk 30 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:50:02] ACK from Flameus for chunk 30/470, 0.4s RTT, wire-to-ACK=0.40s
[22:50:02] Chunk 31 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:50:03] Chunk 32 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:50:04] Chunk 33 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[22:50:05] Chunk 34 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:50:06] Chunk 35 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:50:07] Chunk 36 transmitted (0.00s queue-to-wire, CTL.avail=3748)
[22:50:08] Chunk 37 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:50:09] Chunk 38 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:50:10] Chunk 39 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:50:11] Sending chunk 40/470 to Flameus (0 records, 390->229 bytes, 58% of raw, CTL.avail=3725, CTLq=0/0/0, gap=1.02s)
[22:50:11] Chunk 40 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:50:12] ACK from Flameus for chunk 40/470, 0.7s RTT, wire-to-ACK=0.67s
[22:50:12] Chunk 41 transmitted (0.00s queue-to-wire, CTL.avail=3746)
[22:50:14] Chunk 42 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[22:50:15] Chunk 43 transmitted (0.00s queue-to-wire, CTL.avail=3755)
[22:50:16] Chunk 44 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:50:17] Chunk 45 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[22:50:18] Chunk 46 transmitted (0.00s queue-to-wire, CTL.avail=3709)
[22:50:19] Chunk 47 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:50:20] Chunk 48 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:50:21] Chunk 49 transmitted (0.00s queue-to-wire, CTL.avail=3742)
[22:50:22] Sending chunk 50/470 to Flameus (0 records, 397->219 bytes, 55% of raw, CTL.avail=3742, CTLq=0/0/0, gap=1.02s)
[22:50:22] Chunk 50 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:50:22] ACK from Flameus for chunk 50/470, 0.5s RTT, wire-to-ACK=0.51s
[22:50:23] Chunk 51 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:50:24] Chunk 52 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:50:25] Chunk 53 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:50:26] Chunk 54 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:50:27] Chunk 55 transmitted (0.00s queue-to-wire, CTL.avail=3751)
[22:50:28] Chunk 56 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[22:50:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:50:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:50:29] Chunk 57 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:50:30] Chunk 58 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:50:31] Chunk 59 transmitted (0.00s queue-to-wire, CTL.avail=3715)
[22:50:32] Sending chunk 60/470 to Flameus (0 records, 389->219 bytes, 56% of raw, CTL.avail=3715, CTLq=0/0/0, gap=1.02s)
[22:50:32] Chunk 60 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:50:32] ACK from Flameus for chunk 60/470, 0.6s RTT, wire-to-ACK=0.57s
[22:50:33] Chunk 61 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[22:50:34] Chunk 62 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:50:35] Chunk 63 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[22:50:36] Chunk 64 transmitted (0.00s queue-to-wire, CTL.avail=3705)
[22:50:37] Chunk 65 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:50:38] Chunk 66 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:50:39] Chunk 67 transmitted (0.00s queue-to-wire, CTL.avail=3748)
[22:50:40] Chunk 68 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:50:41] Chunk 69 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:50:42] Sending chunk 70/470 to Flameus (0 records, 397->196 bytes, 49% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.02s)
[22:50:42] Chunk 70 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[22:50:42] ACK from Flameus for chunk 70/470, 0.6s RTT, wire-to-ACK=0.57s
[22:50:43] Chunk 71 transmitted (0.00s queue-to-wire, CTL.avail=3751)
[22:50:44] Chunk 72 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:50:45] Chunk 73 transmitted (0.00s queue-to-wire, CTL.avail=3754)
[22:50:46] Chunk 74 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:50:47] Chunk 75 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:50:48] Chunk 76 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:50:49] Chunk 77 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:50:50] Chunk 78 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:50:51] Chunk 79 transmitted (0.00s queue-to-wire, CTL.avail=3757)
[22:50:52] Sending chunk 80/470 to Flameus (0 records, 397->202 bytes, 50% of raw, CTL.avail=3757, CTLq=0/0/0, gap=1.00s)
[22:50:52] Chunk 80 transmitted (0.00s queue-to-wire, CTL.avail=3758)
[22:50:53] ACK from Flameus for chunk 80/470, 0.5s RTT, wire-to-ACK=0.54s
[22:50:53] Chunk 81 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[22:50:54] Chunk 82 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:50:55] Chunk 83 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[22:50:56] Chunk 84 transmitted (0.00s queue-to-wire, CTL.avail=3757)
[22:50:57] Chunk 85 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:50:58] Chunk 86 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:50:59] Chunk 87 transmitted (0.00s queue-to-wire, CTL.avail=3660)
[22:51:00] Chunk 88 transmitted (0.00s queue-to-wire, CTL.avail=3755)
[22:51:01] Chunk 89 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:02] Sending chunk 90/470 to Flameus (1 records, 335->228 bytes, 68% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.02s)
[22:51:02] Chunk 90 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:03] ACK from Flameus for chunk 90/470, 0.6s RTT, wire-to-ACK=0.56s
[22:51:03] Chunk 91 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:04] Chunk 92 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:05] Chunk 93 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:06] Chunk 94 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:07] Chunk 95 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:08] Chunk 96 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:09] Chunk 97 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:10] Chunk 98 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:11] Chunk 99 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:12] Sending chunk 100/470 to Flameus (1 records, 334->227 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.02s)
[22:51:12] Chunk 100 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:13] ACK from Flameus for chunk 100/470, 0.7s RTT, wire-to-ACK=0.74s
[22:51:13] Chunk 101 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:14] Chunk 102 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:15] Chunk 103 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:16] Chunk 104 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:17] Chunk 105 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:18] Chunk 106 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:19] Chunk 107 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:20] Chunk 108 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:22] Chunk 109 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:23] Sending chunk 110/470 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[22:51:23] Chunk 110 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:23] ACK from Flameus for chunk 110/470, 0.6s RTT, wire-to-ACK=0.58s
[22:51:24] Chunk 111 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:25] Chunk 112 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:26] Chunk 113 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:27] Chunk 114 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:28] Chunk 115 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:29] Chunk 116 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:51:30] Chunk 117 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:31] Chunk 118 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:32] Chunk 119 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:33] Sending chunk 120/470 to Flameus (1 records, 336->229 bytes, 68% of raw, CTL.avail=3732, CTLq=0/0/0, gap=1.02s)
[22:51:33] Chunk 120 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:33] ACK from Flameus for chunk 120/470, 0.7s RTT, wire-to-ACK=0.72s
[22:51:34] Chunk 121 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:35] Chunk 122 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:36] Chunk 123 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:37] Chunk 124 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:38] Chunk 125 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:39] Chunk 126 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:40] Chunk 127 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:41] Chunk 128 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:42] Chunk 129 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:43] Sending chunk 130/470 to Flameus (1 records, 336->228 bytes, 67% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.03s)
[22:51:43] Chunk 130 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:43] ACK from Flameus for chunk 130/470, 0.6s RTT, wire-to-ACK=0.60s
[22:51:44] Chunk 131 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:45] Chunk 132 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:46] Chunk 133 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:47] Chunk 134 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:48] Chunk 135 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:49] Chunk 136 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:50] Chunk 137 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:51] Chunk 138 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:52] Chunk 139 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:51:53] Sending chunk 140/470 to Flameus (1 records, 336->227 bytes, 67% of raw, CTL.avail=3566, CTLq=0/0/0, gap=1.01s)
[22:51:53] Chunk 140 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:53] ACK from Flameus for chunk 140/470, 0.2s RTT, wire-to-ACK=0.23s
[22:51:54] Chunk 141 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:55] Chunk 142 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:51:56] Chunk 143 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:51:57] Chunk 144 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:51:58] Chunk 145 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:51:59] Chunk 146 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:52:00] Chunk 147 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:52:01] Chunk 148 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:52:02] Chunk 149 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:03] Sending chunk 150/470 to Flameus (1 records, 336->231 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.01s)
[22:52:03] Chunk 150 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:04] ACK from Flameus for chunk 150/470, 0.6s RTT, wire-to-ACK=0.55s
[22:52:04] Chunk 151 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:05] Chunk 152 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:06] Chunk 153 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:07] Chunk 154 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:08] Chunk 155 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:09] Chunk 156 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:10] Chunk 157 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:11] Chunk 158 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:12] Chunk 159 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:13] Sending chunk 160/470 to Flameus (1 records, 337->231 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.01s)
[22:52:13] Chunk 160 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:14] ACK from Flameus for chunk 160/470, 0.5s RTT, wire-to-ACK=0.52s
[22:52:14] Chunk 161 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:15] Chunk 162 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:52:16] Chunk 163 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:17] Chunk 164 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:18] Chunk 165 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:19] Chunk 166 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:20] Chunk 167 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:52:21] Chunk 168 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:22] Chunk 169 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:52:23] Sending chunk 170/470 to Flameus (1 records, 337->231 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.03s)
[22:52:23] Chunk 170 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:24] ACK from Flameus for chunk 170/470, 0.6s RTT, wire-to-ACK=0.57s
[22:52:24] Chunk 171 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:25] Chunk 172 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:26] Chunk 173 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:27] Chunk 174 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:52:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:52:28] Chunk 175 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:29] Chunk 176 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:30] Chunk 177 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:31] Chunk 178 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:32] Chunk 179 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:33] Sending chunk 180/470 to Flameus (1 records, 336->231 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.01s)
[22:52:33] Chunk 180 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:34] ACK from Flameus for chunk 180/470, 0.5s RTT, wire-to-ACK=0.55s
[22:52:34] Chunk 181 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:35] Chunk 182 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:36] Chunk 183 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:38] Chunk 184 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:52:39] Chunk 185 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:40] Chunk 186 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:41] Chunk 187 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:42] Chunk 188 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:43] Chunk 189 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:44] Sending chunk 190/470 to Flameus (1 records, 337->229 bytes, 67% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.02s)
[22:52:44] Chunk 190 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:44] ACK from Flameus for chunk 190/470, 0.6s RTT, wire-to-ACK=0.57s
[22:52:45] Chunk 191 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:46] Chunk 192 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:52:47] Chunk 193 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:52:48] Chunk 194 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:49] Chunk 195 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:52:50] Chunk 196 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:52:51] Chunk 197 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:52:51] Sent HELLO (tx: 19658, hash: 1732693741)
[22:52:52] Chunk 198 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:53] Chunk 199 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:54] Sending chunk 200/470 to Flameus (1 records, 336->230 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.01s)
[22:52:54] Chunk 200 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:54] ACK from Flameus for chunk 200/470, 0.6s RTT, wire-to-ACK=0.57s
[22:52:55] Chunk 201 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:56] Chunk 202 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:52:57] Chunk 203 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:52:58] Chunk 204 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:52:59] Chunk 205 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:53:00] Chunk 206 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:01] Chunk 207 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:02] Chunk 208 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:03] Chunk 209 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:04] Sending chunk 210/470 to Flameus (1 records, 337->231 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.02s)
[22:53:04] Chunk 210 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:04] ACK from Flameus for chunk 210/470, 0.5s RTT, wire-to-ACK=0.47s
[22:53:05] Chunk 211 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:06] Chunk 212 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:07] Chunk 213 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:53:08] Chunk 214 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:09] Chunk 215 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:10] Chunk 216 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:11] Chunk 217 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:12] Chunk 218 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:13] Chunk 219 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:14] Sending chunk 220/470 to Flameus (1 records, 336->230 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[22:53:14] Chunk 220 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:15] ACK from Flameus for chunk 220/470, 0.5s RTT, wire-to-ACK=0.53s
[22:53:15] Chunk 221 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:16] Chunk 222 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:53:17] Chunk 223 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:18] Chunk 224 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:19] Chunk 225 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:20] Chunk 226 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:21] Chunk 227 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:22] Chunk 228 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:23] Chunk 229 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:24] Sending chunk 230/470 to Flameus (1 records, 337->231 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.01s)
[22:53:24] Chunk 230 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:25] ACK from Flameus for chunk 230/470, 0.6s RTT, wire-to-ACK=0.58s
[22:53:25] Chunk 231 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:26] Chunk 232 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:27] Chunk 233 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:28] Chunk 234 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:29] Chunk 235 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:30] Chunk 236 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:31] Chunk 237 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:32] Chunk 238 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:33] Chunk 239 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:34] Sending chunk 240/470 to Flameus (1 records, 338->232 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.02s)
[22:53:34] Chunk 240 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:35] ACK from Flameus for chunk 240/470, 0.5s RTT, wire-to-ACK=0.54s
[22:53:35] Chunk 241 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:36] Chunk 242 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:37] Chunk 243 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:38] Chunk 244 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:39] Chunk 245 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:40] Chunk 246 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:41] Chunk 247 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:42] Chunk 248 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:43] Chunk 249 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:44] Sending chunk 250/470 to Flameus (1 records, 336->231 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[22:53:44] Chunk 250 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:45] ACK from Flameus for chunk 250/470, 0.5s RTT, wire-to-ACK=0.54s
[22:53:45] Chunk 251 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:46] Chunk 252 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:48] Chunk 253 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:53:49] Chunk 254 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:53:50] Chunk 255 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:53:51] Chunk 256 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:52] Chunk 257 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:53] Chunk 258 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:54] Chunk 259 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:53:55] Sending chunk 260/470 to Flameus (1 records, 340->233 bytes, 68% of raw, CTL.avail=3725, CTLq=0/0/0, gap=1.02s)
[22:53:55] Chunk 260 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:55] ACK from Flameus for chunk 260/470, 0.6s RTT, wire-to-ACK=0.55s
[22:53:56] Chunk 261 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:53:57] Chunk 262 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:53:58] Chunk 263 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:53:59] Chunk 264 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:54:00] Chunk 265 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:01] Chunk 266 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:02] Chunk 267 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:54:03] Chunk 268 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:04] Chunk 269 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:05] Sending chunk 270/470 to Flameus (1 records, 338->231 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.03s)
[22:54:05] Chunk 270 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:54:05] ACK from Flameus for chunk 270/470, 0.5s RTT, wire-to-ACK=0.48s
[22:54:06] Chunk 271 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:54:07] Chunk 272 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:54:08] Chunk 273 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:09] Chunk 274 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:10] Chunk 275 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:11] Chunk 276 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:12] Chunk 277 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:13] Chunk 278 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:14] Chunk 279 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:15] Sending chunk 280/470 to Flameus (1 records, 340->234 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.03s)
[22:54:15] Chunk 280 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:15] ACK from Flameus for chunk 280/470, 0.5s RTT, wire-to-ACK=0.46s
[22:54:16] Chunk 281 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:17] Chunk 282 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:18] Chunk 283 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:19] Chunk 284 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:20] Chunk 285 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:21] Chunk 286 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:22] Chunk 287 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:23] Chunk 288 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:24] Chunk 289 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:25] Sending chunk 290/470 to Flameus (1 records, 338->232 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.00s)
[22:54:25] Chunk 290 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:26] ACK from Flameus for chunk 290/470, 0.4s RTT, wire-to-ACK=0.37s
[22:54:26] Chunk 291 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:54:27] Chunk 292 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:28] Chunk 293 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:54:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:54:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:54:29] Chunk 294 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:54:30] Chunk 295 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:30] RECV GUILD from Flameus (HELLO)
[22:54:30] HELLO round Flameus: verdict=superset-skip reply=sync-active peer=v0.43.2 remote=19513tx local=19659tx hash=614816787/3496989339 buckets=424
[22:54:31] Chunk 296 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:32] Chunk 297 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:33] Chunk 298 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:34] Chunk 299 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:54:35] Sending chunk 300/470 to Flameus (1 records, 338->232 bytes, 68% of raw, CTL.avail=3725, CTLq=0/0/0, gap=1.01s)
[22:54:35] Chunk 300 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:36] ACK from Flameus for chunk 300/470, 0.6s RTT, wire-to-ACK=0.57s
[22:54:36] Chunk 301 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:37] Chunk 302 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:54:38] Chunk 303 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:54:39] Chunk 304 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:54:40] Chunk 305 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:41] Chunk 306 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:42] Chunk 307 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:43] Chunk 308 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:44] Chunk 309 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:54:45] Sending chunk 310/470 to Flameus (1 records, 340->233 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.00s)
[22:54:45] Chunk 310 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:46] ACK from Flameus for chunk 310/470, 0.6s RTT, wire-to-ACK=0.57s
[22:54:46] Chunk 311 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[22:54:47] Chunk 312 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:54:48] Chunk 313 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:54:49] Chunk 314 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:54:50] Chunk 315 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:54:51] Chunk 316 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:54:52] Chunk 317 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:54:53] Chunk 318 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:54:55] Chunk 319 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:54:56] Sending chunk 320/470 to Flameus (1 records, 334->228 bytes, 68% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[22:54:56] Chunk 320 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:54:56] ACK from Flameus for chunk 320/470, 0.5s RTT, wire-to-ACK=0.54s
[22:54:57] Chunk 321 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:54:58] Chunk 322 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:54:59] Chunk 323 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:00] Chunk 324 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:01] Chunk 325 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:02] Chunk 326 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:03] Chunk 327 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:04] Chunk 328 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:55:05] Chunk 329 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:06] Sending chunk 330/470 to Flameus (1 records, 331->225 bytes, 67% of raw, CTL.avail=3738, CTLq=0/0/0, gap=1.01s)
[22:55:06] Chunk 330 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:06] ACK from Flameus for chunk 330/470, 0.6s RTT, wire-to-ACK=0.58s
[22:55:07] Chunk 331 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:08] Chunk 332 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:09] Chunk 333 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:10] Chunk 334 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:11] Chunk 335 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:12] Chunk 336 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:13] Chunk 337 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:14] Chunk 338 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:15] Chunk 339 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:16] Sending chunk 340/470 to Flameus (1 records, 331->222 bytes, 67% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.00s)
[22:55:16] Chunk 340 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:16] ACK from Flameus for chunk 340/470, 0.5s RTT, wire-to-ACK=0.50s
[22:55:17] Chunk 341 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:55:18] Chunk 342 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:19] Chunk 343 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:20] Chunk 344 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:21] Chunk 345 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:22] Chunk 346 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:23] Chunk 347 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:24] Chunk 348 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:25] Chunk 349 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:26] Sending chunk 350/470 to Flameus (1 records, 330->224 bytes, 67% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.02s)
[22:55:26] Chunk 350 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:26] ACK from Flameus for chunk 350/470, 0.6s RTT, wire-to-ACK=0.58s
[22:55:27] Chunk 351 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:28] Chunk 352 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:55:29] Chunk 353 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:30] Chunk 354 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:55:31] Chunk 355 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:32] Chunk 356 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:33] Chunk 357 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:34] Chunk 358 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:55:35] Chunk 359 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:36] Sending chunk 360/470 to Flameus (1 records, 332->225 bytes, 67% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.02s)
[22:55:36] Chunk 360 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:37] ACK from Flameus for chunk 360/470, 0.6s RTT, wire-to-ACK=0.63s
[22:55:37] Chunk 361 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:38] Chunk 362 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:39] Chunk 363 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:40] Chunk 364 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:41] Chunk 365 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:42] Chunk 366 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:43] Chunk 367 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:44] Chunk 368 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:45] Chunk 369 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:46] Sending chunk 370/470 to Flameus (1 records, 332->227 bytes, 68% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.01s)
[22:55:46] Chunk 370 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:55:47] ACK from Flameus for chunk 370/470, 0.7s RTT, wire-to-ACK=0.70s
[22:55:47] Chunk 371 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:55:48] Chunk 372 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:55:49] Chunk 373 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:50] Chunk 374 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:51] Chunk 375 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:52] Chunk 376 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:55:53] Chunk 377 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:54] Chunk 378 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:55] Chunk 379 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:56] Sending chunk 380/470 to Flameus (1 records, 332->224 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[22:55:56] Chunk 380 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:55:57] ACK from Flameus for chunk 380/470, 0.7s RTT, wire-to-ACK=0.69s
[22:55:57] Chunk 381 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:55:58] Chunk 382 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:55:59] Chunk 383 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:56:00] Chunk 384 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:01] Chunk 385 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:02] Chunk 386 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:03] Chunk 387 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:04] Chunk 388 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:56:05] Chunk 389 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:06] Sending chunk 390/470 to Flameus (1 records, 335->229 bytes, 68% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.03s)
[22:56:06] Chunk 390 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:56:07] ACK from Flameus for chunk 390/470, 0.5s RTT, wire-to-ACK=0.55s
[22:56:07] Chunk 391 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:09] Chunk 392 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:10] Chunk 393 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:11] Chunk 394 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:12] Chunk 395 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:13] Chunk 396 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:14] Chunk 397 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:15] Chunk 398 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:16] Chunk 399 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:17] Sending chunk 400/470 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.02s)
[22:56:17] Chunk 400 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:17] ACK from Flameus for chunk 400/470, 0.6s RTT, wire-to-ACK=0.57s
[22:56:18] Chunk 401 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:19] Chunk 402 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:20] Chunk 403 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:21] Chunk 404 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:56:22] Chunk 405 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:23] Chunk 406 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:56:24] Chunk 407 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:25] Chunk 408 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:26] Chunk 409 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:27] Sending chunk 410/470 to Flameus (1 records, 334->226 bytes, 67% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.03s)
[22:56:27] Chunk 410 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:27] ACK from Flameus for chunk 410/470, 0.5s RTT, wire-to-ACK=0.53s
[22:56:28] Chunk 411 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:56:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:56:29] Chunk 412 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:30] Chunk 413 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:31] Chunk 414 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:32] Chunk 415 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:33] Chunk 416 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:34] Chunk 417 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:35] Chunk 418 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:36] Chunk 419 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:37] Sending chunk 420/470 to Flameus (1 records, 334->225 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.03s)
[22:56:37] Chunk 420 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:38] ACK from Flameus for chunk 420/470, 0.6s RTT, wire-to-ACK=0.58s
[22:56:38] Chunk 421 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:39] Chunk 422 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:40] Chunk 423 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:56:41] Chunk 424 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:42] Chunk 425 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:56:43] Chunk 426 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:44] Chunk 427 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:45] Chunk 428 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:46] Chunk 429 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:47] Sending chunk 430/470 to Flameus (1 records, 331->226 bytes, 68% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.01s)
[22:56:47] Chunk 430 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:56:48] ACK from Flameus for chunk 430/470, 0.6s RTT, wire-to-ACK=0.63s
[22:56:48] Chunk 431 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:56:49] Chunk 432 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:56:50] Chunk 433 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:51] Chunk 434 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:52] Chunk 435 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:56:53] Chunk 436 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:54] Chunk 437 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:55] Chunk 438 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:56:56] Chunk 439 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:56:57] Sending chunk 440/470 to Flameus (1 records, 331->224 bytes, 67% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.01s)
[22:56:57] Chunk 440 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:58] ACK from Flameus for chunk 440/470, 0.6s RTT, wire-to-ACK=0.56s
[22:56:58] Chunk 441 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:56:59] Chunk 442 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:57:00] Chunk 443 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:57:01] Chunk 444 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:57:02] Chunk 445 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:57:03] Chunk 446 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:57:04] Chunk 447 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:57:05] Chunk 448 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:57:06] Chunk 449 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:57:07] Sending chunk 450/470 to Flameus (1 records, 331->224 bytes, 67% of raw, CTL.avail=3738, CTLq=0/0/0, gap=1.00s)
[22:57:07] Chunk 450 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:57:08] ACK from Flameus for chunk 450/470, 0.6s RTT, wire-to-ACK=0.58s
[22:57:08] Chunk 451 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:57:09] Chunk 452 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:57:10] Chunk 453 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:57:11] Chunk 454 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[22:57:12] Chunk 455 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:57:13] Chunk 456 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:57:14] Chunk 457 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:57:15] Chunk 458 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[22:57:16] Chunk 459 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:57:18] Sending chunk 460/470 to Flameus (2 records, 416->221 bytes, 53% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.01s)
[22:57:18] Chunk 460 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:57:18] ACK from Flameus for chunk 460/470, 0.6s RTT, wire-to-ACK=0.64s
[22:57:19] Chunk 461 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[22:57:20] Chunk 462 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:57:21] Chunk 463 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:57:22] Chunk 464 transmitted (0.00s queue-to-wire, CTL.avail=3749)
[22:57:23] Chunk 465 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[22:57:24] Chunk 466 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:57:25] Chunk 467 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:57:26] Chunk 468 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:57:27] Chunk 469 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[22:57:28] Sending chunk 470/470 to Flameus (1 records, 299->201 bytes, 67% of raw, CTL.avail=3720, CTLq=0/0/0, gap=1.00s)
[22:57:28] Chunk 470 transmitted (0.00s queue-to-wire, CTL.avail=3759)
[22:57:28] ACK from Flameus for chunk 470/470, 0.6s RTT, wire-to-ACK=0.60s
[22:57:28] RECV WHISPER from Flameus (SYNC_RECEIPT)
[22:57:28] Receipt from Flameus: 100% duped (366/366 received) - items: 93% (344/370), money: 100% (22/22)
[22:57:29] Send complete to Flameus - 470/470 chunks, 392 records, 477s
[22:57:29] Sync stats: 0 CTL deferrals, 0 overlapped timers, longest stall 0.0s, 1 HELLO replies suppressed, 0 NACKs received
[22:57:29] Sync outcomes for Flameus: 470 on 1st, 0 on 2nd, 0 on 3rd+, aborted: 0 ackTimeout + 0 combat + 0 zone + 0 busy + 0 offline + 0 disabled, session complete
[22:57:29] Retry causes for Flameus: ackTimeout=0, nack=0, chunkFail=0.0%, p_frag=0.0% (n=1.0 frags/chunk)
[22:57:29] Compression for Flameus: 49% / 68% / 70% of raw (min/med/max), 1 chunk(s) over 1 fragment
[22:57:29] Wire-to-ACK for Flameus: 0.23s / 0.57s / 0.82s (min/med/max), timeout 3s
[22:57:29] Bidirectional check: skipped - likely superset (local=19659 > remote=19513)
[22:57:29] Sent HELLO reply to Flameus (tx: 19659, hash: 614816787)
[22:57:29] Nudged behind peer Flameus to pull (superset, bidirectional hash-gate bypass)
[22:57:30] RECV WHISPER from Flameus (SYNC_REQUEST)
[22:57:30] Bucket filter: 424 local bucket(s), 50 remote detail bucket(s), 8 span(s) (8 differing), 18 matching, 406 differing
[22:57:30] Differing dates: 1969-12-31 19:00, 2026-01-15 19:00, 2026-01-16 01:00, 2026-03-06 01:00, 2026-03-11 20:00, 2026-03-20 20:00, 2026-03-24 20:00, 2026-03-25 02:00, 2026-03-26 20:00, 2026-03-27 14:00, 2026-03-28 14:00, 2026-03-28 20:00, 2026-03-29 14:00, 2026-03-30 20:00, 2026-03-31 14:00, 2026-03-31 20:00, 2026-04-02 20:00, 2026-04-04 20:00, 2026-04-05 02:00, 2026-04-05 14:00, 2026-04-05 20:00, 2026-04-06 20:00, 2026-04-07 02:00, 2026-04-07 08:00, 2026-04-07 14:00, 2026-04-07 20:00, 2026-04-08 14:00, 2026-04-08 20:00, 2026-04-09 20:00, 2026-04-10 02:00, 2026-04-10 08:00, 2026-04-10 14:00, 2026-04-10 20:00, 2026-04-11 02:00, 2026-04-11 08:00, 2026-04-11 14:00, 2026-04-11 20:00, 2026-04-12 02:00, 2026-04-12 08:00, 2026-04-12 14:00, 2026-04-12 20:00, 2026-04-13 08:00, 2026-04-13 14:00, 2026-04-13 20:00, 2026-04-14 02:00, 2026-04-14 08:00, 2026-04-14 14:00, 2026-04-14 20:00, 2026-04-15 02:00, 2026-04-15 08:00, 2026-04-15 14:00, 2026-04-15 20:00, 2026-04-16 02:00, 2026-04-16 14:00, 2026-04-16 20:00, 2026-04-17 08:00, 2026-04-17 14:00, 2026-04-17 20:00, 2026-04-18 02:00, 2026-04-18 08:00, 2026-04-18 14:00, 2026-04-18 20:00, 2026-04-19 02:00, 2026-04-19 08:00, 2026-04-19 14:00, 2026-04-19 20:00, 2026-04-20 02:00, 2026-04-20 14:00, 2026-04-20 20:00, 2026-04-21 14:00, 2026-04-21 20:00, 2026-04-22 02:00, 2026-04-22 08:00, 2026-04-22 14:00, 2026-04-22 20:00, 2026-04-23 02:00, 2026-04-23 08:00, 2026-04-23 14:00, 2026-04-23 20:00, 2026-04-24 08:00, 2026-04-24 14:00, 2026-04-24 20:00, 2026-04-25 02:00, 2026-04-25 08:00, 2026-04-25 14:00, 2026-04-25 20:00, 2026-04-26 02:00, 2026-04-26 14:00, 2026-04-26 20:00, 2026-04-27 08:00, 2026-04-27 14:00, 2026-04-27 20:00, 2026-04-28 08:00, 2026-04-28 14:00, 2026-04-28 20:00, 2026-04-29 02:00, 2026-04-29 08:00, 2026-04-29 14:00, 2026-04-29 20:00, 2026-04-30 14:00, 2026-04-30 20:00, 2026-05-01 08:00, 2026-05-01 20:00, 2026-05-02 02:00, 2026-05-02 20:00, 2026-05-03 08:00, 2026-05-03 14:00, 2026-05-03 20:00, 2026-05-04 02:00, 2026-05-04 08:00, 2026-05-04 14:00, 2026-05-04 20:00, 2026-05-05 02:00, 2026-05-05 08:00, 2026-05-05 14:00, 2026-05-05 20:00, 2026-05-06 02:00, 2026-05-06 08:00, 2026-05-06 14:00, 2026-05-06 20:00, 2026-05-07 20:00, 2026-05-08 02:00, 2026-05-08 08:00, 2026-05-08 14:00, 2026-05-08 20:00, 2026-05-09 08:00, 2026-05-09 14:00, 2026-05-09 20:00, 2026-05-10 14:00, 2026-05-10 20:00, 2026-05-11 02:00, 2026-05-11 08:00, 2026-05-11 14:00, 2026-05-11 20:00, 2026-05-12 14:00, 2026-05-12 20:00, 2026-05-13 14:00, 2026-05-13 20:00, 2026-05-14 14:00, 2026-05-14 20:00, 2026-05-15 08:00, 2026-05-15 14:00, 2026-05-16 02:00, 2026-05-17 08:00, 2026-05-17 20:00, 2026-05-18 08:00, 2026-05-18 14:00, 2026-05-18 20:00, 2026-05-19 14:00, 2026-05-19 20:00, 2026-05-20 02:00, 2026-05-20 08:00, 2026-05-20 20:00, 2026-05-21 08:00, 2026-05-21 14:00, 2026-05-21 20:00, 2026-05-22 02:00, 2026-05-22 08:00, 2026-05-22 14:00, 2026-05-22 20:00, 2026-05-23 14:00, 2026-05-24 20:00, 2026-05-25 14:00, 2026-05-26 20:00, 2026-05-27 14:00, 2026-05-27 20:00, 2026-05-28 14:00, 2026-05-30 20:00, 2026-05-31 20:00, 2026-06-01 14:00, 2026-06-01 20:00, 2026-06-02 08:00, 2026-06-02 14:00, 2026-06-02 20:00, 2026-06-04 20:00, 2026-06-05 20:00, 2026-06-06 14:00, 2026-06-06 20:00, 2026-06-07 08:00, 2026-06-07 14:00, 2026-06-07 20:00, 2026-06-08 14:00, 2026-06-08 20:00, 2026-06-09 02:00, 2026-06-09 08:00, 2026-06-09 14:00, 2026-06-09 20:00, 2026-06-10 20:00, 2026-06-11 20:00, 2026-06-12 08:00, 2026-06-13 02:00, 2026-06-14 08:00, 2026-06-14 14:00, 2026-06-14 20:00, 2026-06-15 14:00, 2026-06-15 20:00, 2026-06-16 02:00, 2026-06-16 14:00, 2026-06-16 20:00, 2026-06-17 20:00, 2026-06-18 20:00, 2026-06-20 02:00, 2026-06-20 14:00, 2026-06-21 14:00, 2026-06-21 20:00, 2026-06-22 08:00, 2026-06-22 14:00, 2026-06-22 20:00, 2026-06-23 08:00, 2026-06-23 14:00, 2026-06-23 20:00, 2026-06-24 14:00, 2026-06-24 20:00, 2026-06-25 20:00, 2026-07-01 02:00, 2026-07-01 14:00, 2026-07-01 20:00, 2026-07-03 20:00, 2026-07-06 08:00, 2026-07-06 14:00, 2026-07-06 20:00, 2026-07-07 14:00, 2026-07-07 20:00, 2026-07-08 14:00, 2026-07-08 20:00, 2026-07-11 14:00, 2026-07-13 20:00, 2026-07-14 02:00, 2026-07-14 08:00, 2026-07-14 14:00, 2026-07-14 20:00, 2026-07-16 08:00, 2026-07-16 20:00, 2026-07-17 02:00, 2026-07-18 14:00, 2026-07-21 14:00, 2026-07-21 20:00, 2026-07-22 02:00, 2026-07-22 20:00, 2026-07-25 08:00, 2026-07-25 14:00, 2026-07-25 20:00, 2026-07-26 14:00, 2026-07-27 20:00, 2026-07-28 14:00, 2026-07-28 20:00, 2026-07-29 02:00, 2026-07-30 20:00, 2026-07-31 08:00, 2026-08-02 20:00, 2026-08-04 14:00, 2026-08-04 20:00, 2026-08-05 20:00, 2026-08-06 14:00, 2026-08-06 20:00, 2026-08-07 02:00, 2026-08-07 08:00, 2026-08-07 14:00, 2026-08-08 20:00, 2026-08-09 20:00, 2026-08-10 14:00, 2026-08-10 20:00, 2026-08-11 20:00, 2026-08-12 08:00, 2026-08-12 14:00, 2026-08-12 20:00, 2026-08-13 02:00, 2026-08-13 08:00, 2026-08-13 14:00, 2026-08-13 20:00, 2026-08-14 02:00, 2026-08-14 08:00, 2026-08-14 14:00, 2026-08-14 20:00, 2026-08-15 02:00, 2026-08-15 08:00, 2026-08-15 14:00, 2026-08-16 20:00, 2026-08-17 20:00, 2026-08-18 02:00, 2026-08-18 08:00, 2026-08-18 14:00, 2026-08-18 20:00, 2026-08-19 02:00, 2026-08-19 08:00, 2026-08-19 14:00, 2026-08-19 20:00, 2026-08-20 08:00, 2026-08-20 14:00, 2026-08-20 20:00, 2026-08-21 02:00, 2026-08-21 08:00, 2026-08-21 14:00, 2026-08-21 20:00, 2026-08-22 14:00, 2026-08-22 20:00, 2026-08-23 02:00, 2026-08-23 14:00, 2026-08-23 20:00, 2026-08-24 02:00, 2026-08-24 08:00, 2026-08-24 14:00, 2026-08-24 20:00, 2026-08-25 02:00, 2026-08-25 08:00, 2026-08-25 14:00, 2026-08-25 20:00, 2026-08-26 02:00, 2026-08-26 08:00, 2026-08-26 14:00, 2026-08-26 20:00, 2026-08-27 02:00, 2026-08-27 08:00, 2026-08-27 14:00, 2026-08-27 20:00, 2026-08-28 08:00, 2026-08-28 14:00, 2026-08-28 20:00, 2026-08-29 02:00, 2026-08-29 14:00, 2026-08-29 20:00, 2026-08-30 08:00, 2026-08-30 14:00, 2026-08-30 20:00, 2026-08-31 08:00, 2026-08-31 14:00, 2026-08-31 20:00, 2026-09-01 08:00, 2026-09-01 14:00, 2026-09-01 20:00, 2026-09-02 02:00, 2026-09-02 08:00, 2026-09-02 14:00, 2026-09-02 20:00, 2026-09-03 02:00, 2026-09-03 08:00, 2026-09-03 14:00, 2026-09-03 20:00, 2026-09-04 02:00, 2026-09-04 08:00, 2026-09-04 14:00, 2026-09-04 20:00, 2026-09-05 02:00, 2026-09-05 14:00, 2026-09-06 14:00, 2026-09-06 20:00, 2026-09-07 14:00, 2026-09-07 20:00, 2026-09-08 02:00, 2026-09-08 08:00, 2026-09-08 14:00, 2026-09-08 20:00, 2026-09-09 14:00, 2026-09-09 20:00, 2026-09-10 08:00, 2026-09-10 14:00, 2026-09-10 20:00, 2026-09-11 02:00, 2026-09-11 14:00, 2026-09-11 20:00, 2026-09-12 08:00, 2026-09-12 14:00, 2026-09-13 02:00, 2026-09-13 14:00, 2026-09-13 20:00, 2026-09-14 14:00, 2026-09-14 20:00, 2026-09-15 08:00, 2026-09-15 14:00, 2026-09-15 20:00, 2026-09-16 02:00, 2026-09-16 08:00, 2026-09-16 14:00, 2026-09-16 20:00, 2026-09-17 08:00, 2026-09-17 14:00, 2026-09-17 20:00, 2026-09-18 02:00, 2026-09-18 08:00, 2026-09-18 20:00, 2026-09-19 14:00, 2026-09-19 20:00, 2026-09-20 08:00, 2026-09-20 14:00, 2026-09-21 14:00, 2026-09-21 20:00, 2026-09-22 14:00, 2026-09-22 20:00, 2026-09-24 02:00, 2026-09-24 08:00, 2026-09-24 14:00, 2026-09-24 20:00, 2026-09-25 02:00, 2026-09-25 08:00, 2026-09-25 20:00, 2026-09-26 02:00, 2026-09-26 14:00, 2026-09-28 20:00, 2026-09-29 14:00, 2026-09-29 20:00, 2026-09-30 14:00, 2026-10-01 20:00, 2026-10-03 14:00, 2026-10-03 20:00, 2026-10-06 02:00, 2026-10-06 14:00
[22:57:31] Sending 13970 item tx + 5437 money tx from differing days
[22:57:31] Tranche rotation for Flameus: 1 in last tranche, 0 unchanged (demoted), 0 still selected
[22:57:31] Send order newest-first: 2026-10-06 14:00 back to 1969-12-31 19:00
[22:57:31] Prep complete for Flameus: 19659 examined, 393 selected, 40 tick(s), 1.38s
[22:57:31] Sending 393 tx to Flameus in 471 chunk(s), capped: 405 bucket(s) deferred
[22:57:31] Sending chunk 1/471 to Flameus (0 records, 396->221 bytes, 55% of raw, CTL.avail=3617, CTLq=0/0/0)
[22:57:31] Chunk 1 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:57:32] ACK from Flameus for chunk 1/471, 0.5s RTT, wire-to-ACK=0.54s
[22:57:32] Chunk 2 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[22:57:33] Chunk 3 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[22:57:34] Chunk 4 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[22:57:35] Chunk 5 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[22:57:36] Chunk 6 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[22:57:37] Chunk 7 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:57:38] Chunk 8 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:57:39] Chunk 9 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:57:40] Sending chunk 10/471 to Flameus (0 records, 389->234 bytes, 60% of raw, CTL.avail=3724, CTLq=0/0/0, gap=1.01s)
[22:57:40] Chunk 10 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:57:41] ACK from Flameus for chunk 10/471, 0.6s RTT, wire-to-ACK=0.58s
[22:57:41] Chunk 11 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:57:42] Chunk 12 transmitted (0.00s queue-to-wire, CTL.avail=3710)
[22:57:43] Chunk 13 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[22:57:44] Chunk 14 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:57:45] Chunk 15 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[22:57:46] Chunk 16 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:57:47] Chunk 17 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:57:48] Chunk 18 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[22:57:49] Chunk 19 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:57:51] Sending chunk 20/471 to Flameus (0 records, 396->247 bytes, 62% of raw, CTL.avail=3721, CTLq=0/0/0, gap=1.03s)
[22:57:51] Chunk 20 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[22:57:51] ACK from Flameus for chunk 20/471, 0.6s RTT, wire-to-ACK=0.58s
[22:57:52] Chunk 21 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[22:57:53] Chunk 22 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:57:54] Chunk 23 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:57:55] Chunk 24 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[22:57:56] Chunk 25 transmitted (0.00s queue-to-wire, CTL.avail=3754)
[22:57:57] Chunk 26 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[22:57:58] Chunk 27 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:57:59] Chunk 28 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:58:00] Chunk 29 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:58:01] Sending chunk 30/471 to Flameus (0 records, 396->218 bytes, 55% of raw, CTL.avail=3725, CTLq=0/0/0, gap=1.00s)
[22:58:01] Chunk 30 transmitted (0.00s queue-to-wire, CTL.avail=3742)
[22:58:01] ACK from Flameus for chunk 30/471, 0.6s RTT, wire-to-ACK=0.64s
[22:58:02] Chunk 31 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[22:58:03] Chunk 32 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:58:04] Chunk 33 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[22:58:05] Chunk 34 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[22:58:06] Chunk 35 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:58:07] Chunk 36 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:58:08] Chunk 37 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:58:09] Chunk 38 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[22:58:10] Chunk 39 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[22:58:11] Sending chunk 40/471 to Flameus (0 records, 392->234 bytes, 59% of raw, CTL.avail=3721, CTLq=0/0/0, gap=1.02s)
[22:58:11] Chunk 40 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:58:11] ACK from Flameus for chunk 40/471, 0.5s RTT, wire-to-ACK=0.47s
[22:58:12] Chunk 41 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[22:58:13] Chunk 42 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:58:14] Chunk 43 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[22:58:15] Chunk 44 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[22:58:16] Chunk 45 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[22:58:17] Chunk 46 transmitted (0.00s queue-to-wire, CTL.avail=3660)
[22:58:18] Chunk 47 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[22:58:19] Chunk 48 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:58:20] Chunk 49 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[22:58:21] Sending chunk 50/471 to Flameus (0 records, 400->219 bytes, 54% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.02s)
[22:58:21] Chunk 50 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[22:58:22] ACK from Flameus for chunk 50/471, 0.6s RTT, wire-to-ACK=0.61s
[22:58:22] Chunk 51 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[22:58:23] Chunk 52 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[22:58:24] Chunk 53 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:58:25] Chunk 54 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[22:58:26] Chunk 55 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[22:58:27] Chunk 56 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[22:58:28] Chunk 57 transmitted (0.00s queue-to-wire, CTL.avail=3753)
[22:58:28] RECV GUILD from Eltherin-Area52 (HELLO)
[22:58:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[22:58:29] Chunk 58 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[22:58:30] Chunk 59 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[22:58:31] Sending chunk 60/471 to Flameus (0 records, 391->209 bytes, 53% of raw, CTL.avail=3720, CTLq=0/0/0, gap=1.00s)
[22:58:31] Chunk 60 transmitted (0.00s queue-to-wire, CTL.avail=3751)
[22:58:34] [WARN] ACK timeout, retrying chunk 60 (attempt 2/11), fragments~=1, gapSinceWire=3.02s, nacksThisChunk=0, target=offline
[22:58:34] Sending chunk 60/471 to Flameus (0 records, 391->209 bytes, 53% of raw, CTL.avail=3751, CTLq=0/0/0, gap=3.02s)
[22:58:34] Blocked whisper to offline player: Flameus
[22:58:34] [ERROR] Target Flameus went offline, aborting send
[22:58:34] Send complete to Flameus - 60/471 chunks, 393 records, 63s
[22:58:34] Sync stats: 0 CTL deferrals, 0 overlapped timers, longest stall 0.0s, 0 HELLO replies suppressed, 0 NACKs received
[22:58:34] Sync outcomes for Flameus: 59 on 1st, 0 on 2nd, 0 on 3rd+, aborted: 0 ackTimeout + 0 combat + 0 zone + 0 busy + 1 offline + 0 disabled, session ended by peer offline at chunk 60/471
[22:58:34] Retry causes for Flameus: ackTimeout=1, nack=0, chunkFail=1.6%, p_frag=1.6% (n=1.0 frags/chunk)
[22:58:34] Compression for Flameus: 51% / 58% / 67% of raw (min/med/max), 1 chunk(s) over 1 fragment
[22:58:34] Wire-to-ACK for Flameus: 0.37s / 0.58s / 0.71s (min/med/max), timeout 3s
[22:58:35] Bidirectional check: skipped - likely superset (local=19660 > remote=19513)
[22:58:35] Blocked whisper to offline player: Flameus
[22:58:35] Nudged behind peer Flameus to pull (superset, bidirectional hash-gate bypass)
[22:58:51] Sent HELLO (tx: 19660, hash: 2734644942)
[23:00:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:00:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:00:51] Sent HELLO (tx: 19661, hash: 2641511520)
[23:02:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:02:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:02:51] Sent HELLO (tx: 19661, hash: 2641511520)
[23:04:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:04:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:04:51] Sent HELLO (tx: 19661, hash: 2641511520)
[23:06:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:06:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:06:51] Sent HELLO (tx: 19672, hash: 1921308813)
[23:08:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:08:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:08:51] Sent HELLO (tx: 19681, hash: 655521348)
[23:10:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:10:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:10:51] Sent HELLO (tx: 19681, hash: 655521348)
[23:12:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:12:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:12:51] Sent HELLO (tx: 19683, hash: 655521347)
[23:14:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:14:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:14:51] Sent HELLO (tx: 19683, hash: 655521347)
[23:16:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:16:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:16:51] Sent HELLO (tx: 19684, hash: 3878853626)
[23:18:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:18:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:18:51] Sent HELLO (tx: 19684, hash: 3878853626)
[23:20:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:20:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:20:51] Sent HELLO (tx: 19685, hash: 2172083483)
[23:22:28] RECV GUILD from Eltherin-Area52 (HELLO)
[23:22:28] HELLO round Eltherin-Area52: verdict=refused-version reply=suppressed peer=v0.41.1 remote=4727tx refusal=below-floor
[23:22:51] Sent HELLO (tx: 19687, hash: 2172083482)
```

### Session 10, sync channel (1,000 lines kept of 3,104)

```text
[17:32:45] Chunk 73 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:32:46] Chunk 74 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:32:47] Chunk 75 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:32:48] Chunk 76 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:32:49] Chunk 77 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:32:50] Chunk 78 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:32:51] Chunk 79 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:32:52] Sending chunk 80/408 to Eltherin-Area52 (1 records, 329->224 bytes, 68% of raw, CTL.avail=3739, CTLq=0/0/0, gap=1.00s)
[17:32:52] Chunk 80 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:32:52] ACK from Eltherin-Area52 for chunk 80/408, 0.7s RTT, wire-to-ACK=0.67s
[17:32:53] Chunk 81 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:32:54] Chunk 82 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:32:55] Chunk 83 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:32:56] Chunk 84 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:32:57] Chunk 85 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:32:58] Chunk 86 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:32:59] Chunk 87 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:33:00] Chunk 88 transmitted (0.00s queue-to-wire, CTL.avail=3641)
[17:33:01] Chunk 89 transmitted (0.00s queue-to-wire, CTL.avail=3707)
[17:33:02] Sending chunk 90/408 to Eltherin-Area52 (0 records, 316->225 bytes, 71% of raw, CTL.avail=3707, CTLq=0/0/0, gap=1.00s)
[17:33:02] Chunk 90 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:02] ACK from Eltherin-Area52 for chunk 90/408, 0.6s RTT, wire-to-ACK=0.63s
[17:33:03] Chunk 91 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:04] Chunk 92 transmitted (0.00s queue-to-wire, CTL.avail=3641)
[17:33:05] Chunk 93 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[17:33:06] Chunk 94 transmitted (0.00s queue-to-wire, CTL.avail=3706)
[17:33:07] Chunk 95 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:33:08] Chunk 96 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:33:09] Chunk 97 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:33:10] Chunk 98 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:33:11] Chunk 99 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:33:12] Sending chunk 100/408 to Eltherin-Area52 (1 records, 421->277 bytes, 65% of raw, CTL.avail=3732, CTLq=0/0/0, gap=1.00s)
[17:33:12] Chunk 100 transmitted (0.00s queue-to-wire, CTL.avail=3641)
[17:33:12] ACK from Eltherin-Area52 for chunk 100/408, 0.5s RTT, wire-to-ACK=0.47s
[17:33:13] Chunk 101 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:33:14] Chunk 102 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:33:15] Chunk 103 transmitted (0.00s queue-to-wire, CTL.avail=3757)
[17:33:16] Chunk 104 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:33:17] Chunk 105 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:33:18] Chunk 106 transmitted (0.00s queue-to-wire, CTL.avail=3760)
[17:33:19] Chunk 107 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:33:20] Chunk 108 transmitted (0.00s queue-to-wire, CTL.avail=3754)
[17:33:21] Chunk 109 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:33:22] Sending chunk 110/408 to Eltherin-Area52 (1 records, 314->223 bytes, 71% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.00s)
[17:33:22] Chunk 110 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:33:22] ACK from Eltherin-Area52 for chunk 110/408, 0.5s RTT, wire-to-ACK=0.47s
[17:33:23] Chunk 111 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:33:24] Chunk 112 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:33:25] Chunk 113 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:33:26] Chunk 114 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:27] Chunk 115 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:33:28] Chunk 116 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:29] Chunk 117 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:33:30] Chunk 118 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:33:31] Chunk 119 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:32] Sending chunk 120/408 to Eltherin-Area52 (1 records, 330->225 bytes, 68% of raw, CTL.avail=3735, CTLq=0/0/0, gap=1.00s)
[17:33:32] Chunk 120 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:32] ACK from Eltherin-Area52 for chunk 120/408, 0.6s RTT, wire-to-ACK=0.63s
[17:33:33] Chunk 121 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:33:34] Chunk 122 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:33:35] Chunk 123 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:33:36] Chunk 124 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:33:37] Chunk 125 transmitted (0.00s queue-to-wire, CTL.avail=3632)
[17:33:39] RECV GUILD from Katorrí-Stormrage (HELLO)
[17:33:39] Sent HELLO reply to Katorrí-Stormrage (tx: 19706, hash: 3296638386)
[17:33:39] Nudged behind peer Katorrí-Stormrage to pull (superset, hash-gate bypass)
[17:33:39] HELLO round Katorrí-Stormrage: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=18998tx local=19706tx hash=3296638386/2342497655 buckets=427
[17:33:39] [WARN] Could not decompress a WHISPER message from Katorrí-Stormrage (452 B); likely a lost or corrupt fragment
[17:33:40] [WARN] ACK timeout, retrying chunk 125 (attempt 2/11), fragments~=2, gapSinceWire=3.00s, nacksThisChunk=0, target=online
[17:33:40] Chunk 125 transmitted (0.00s queue-to-wire, CTL.avail=3632)
[17:33:41] Chunk 126 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:33:42] Chunk 127 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:33:43] Chunk 128 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:33:44] Chunk 129 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:33:45] Sending chunk 130/408 to Eltherin-Area52 (0 records, 386->236 bytes, 61% of raw, CTL.avail=3717, CTLq=0/0/0, gap=1.00s)
[17:33:45] Chunk 130 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:33:45] ACK from Eltherin-Area52 for chunk 130/408, 0.5s RTT, wire-to-ACK=0.54s
[17:33:46] Chunk 131 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:33:47] Chunk 132 transmitted (0.00s queue-to-wire, CTL.avail=3712)
[17:33:48] Chunk 133 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:33:49] Chunk 134 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:33:50] Chunk 135 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[17:33:51] Chunk 136 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:33:52] Chunk 137 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:33:53] Chunk 138 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[17:33:54] Chunk 139 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:33:55] Sending chunk 140/408 to Eltherin-Area52 (0 records, 378->239 bytes, 63% of raw, CTL.avail=3721, CTLq=0/0/0, gap=1.01s)
[17:33:55] Chunk 140 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:33:55] ACK from Eltherin-Area52 for chunk 140/408, 0.7s RTT, wire-to-ACK=0.67s
[17:33:56] Chunk 141 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:33:57] Chunk 142 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:33:58] Chunk 143 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:33:59] Chunk 144 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:33:59] [WARN] Could not decompress a WHISPER message from Katorrí-Stormrage (452 B); likely a lost or corrupt fragment
[17:34:00] Chunk 145 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:34:01] Chunk 146 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:34:02] Chunk 147 transmitted (0.00s queue-to-wire, CTL.avail=3746)
[17:34:03] Chunk 148 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:34:04] Chunk 149 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:34:05] Sending chunk 150/408 to Eltherin-Area52 (0 records, 390->232 bytes, 59% of raw, CTL.avail=3717, CTLq=0/0/0, gap=1.00s)
[17:34:05] Chunk 150 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:34:05] ACK from Eltherin-Area52 for chunk 150/408, 0.6s RTT, wire-to-ACK=0.60s
[17:34:06] Chunk 151 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:34:07] Chunk 152 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:34:08] Chunk 153 transmitted (0.00s queue-to-wire, CTL.avail=3707)
[17:34:09] Chunk 154 transmitted (0.00s queue-to-wire, CTL.avail=3705)
[17:34:10] Chunk 155 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:34:11] Chunk 156 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:34:12] Chunk 157 transmitted (0.00s queue-to-wire, CTL.avail=3712)
[17:34:13] Chunk 158 transmitted (0.00s queue-to-wire, CTL.avail=3642)
[17:34:14] Chunk 159 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:34:15] Sending chunk 160/408 to Eltherin-Area52 (1 records, 334->227 bytes, 67% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.00s)
[17:34:15] Chunk 160 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:34:15] ACK from Eltherin-Area52 for chunk 160/408, 0.6s RTT, wire-to-ACK=0.63s
[17:34:16] Chunk 161 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:34:17] Chunk 162 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:34:18] Chunk 163 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:34:19] Chunk 164 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:34:20] Chunk 165 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:34:21] Chunk 166 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:34:22] Chunk 167 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:34:23] Chunk 168 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:34:24] Chunk 169 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:34:25] Sending chunk 170/408 to Eltherin-Area52 (1 records, 338->233 bytes, 68% of raw, CTL.avail=3740, CTLq=0/0/0, gap=1.01s)
[17:34:25] Chunk 170 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:34:26] ACK from Eltherin-Area52 for chunk 170/408, 0.7s RTT, wire-to-ACK=0.70s
[17:34:26] Chunk 171 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:34:27] Chunk 172 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:34:28] Chunk 173 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:34:29] Chunk 174 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:34:30] RECV WHISPER from Katorrí-Stormrage (SYNC_REQUEST)
[17:34:30] Declined sync from Katorrí-Stormrage (already sending to Eltherin-Area52)
[17:34:30] Sent BUSY to Katorrí-Stormrage
[17:34:30] Chunk 175 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:34:31] Chunk 176 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:34:32] Chunk 177 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:34:33] Chunk 178 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:34:34] Chunk 179 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:34:35] Sending chunk 180/408 to Eltherin-Area52 (1 records, 427->265 bytes, 62% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.00s)
[17:34:35] Chunk 180 transmitted (0.00s queue-to-wire, CTL.avail=3653)
[17:34:38] [WARN] ACK timeout, retrying chunk 180 (attempt 2/11), fragments~=2, gapSinceWire=3.00s, nacksThisChunk=0, target=online
[17:34:38] Sending chunk 180/408 to Eltherin-Area52 (1 records, 427->265 bytes, 62% of raw, CTL.avail=3653, CTLq=0/0/0, gap=3.00s)
[17:34:38] Chunk 180 transmitted (0.00s queue-to-wire, CTL.avail=3653)
[17:34:38] ACK from Eltherin-Area52 for chunk 180/408, 0.6s RTT, wire-to-ACK=0.57s
[17:34:39] Chunk 181 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:34:40] Chunk 182 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:34:41] Chunk 183 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:34:42] Chunk 184 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:34:43] Chunk 185 transmitted (0.00s queue-to-wire, CTL.avail=3709)
[17:34:44] Chunk 186 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:34:45] Chunk 187 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:34:46] Chunk 188 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:34:47] Chunk 189 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:34:48] Sending chunk 190/408 to Eltherin-Area52 (0 records, 384->215 bytes, 55% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.00s)
[17:34:48] Chunk 190 transmitted (0.00s queue-to-wire, CTL.avail=3745)
[17:34:49] ACK from Eltherin-Area52 for chunk 190/408, 0.7s RTT, wire-to-ACK=0.67s
[17:34:49] Chunk 191 transmitted (0.00s queue-to-wire, CTL.avail=3749)
[17:34:50] Chunk 192 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:34:51] Chunk 193 transmitted (0.00s queue-to-wire, CTL.avail=3662)
[17:34:52] Chunk 194 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:34:53] Chunk 195 transmitted (0.00s queue-to-wire, CTL.avail=3742)
[17:34:54] Chunk 196 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:34:55] Chunk 197 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:34:56] Chunk 198 transmitted (0.00s queue-to-wire, CTL.avail=3770)
[17:34:57] Chunk 199 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:34:58] Sending chunk 200/408 to Eltherin-Area52 (1 records, 332->226 bytes, 68% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[17:34:58] Chunk 200 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:34:58] ACK from Eltherin-Area52 for chunk 200/408, 0.5s RTT, wire-to-ACK=0.50s
[17:34:59] Chunk 201 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:00] Chunk 202 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:01] Chunk 203 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:02] Chunk 204 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:03] Chunk 205 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:04] Chunk 206 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:05] Chunk 207 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:06] Chunk 208 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:07] Chunk 209 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:08] Sending chunk 210/408 to Eltherin-Area52 (1 records, 332->227 bytes, 68% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[17:35:08] Chunk 210 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:09] ACK from Eltherin-Area52 for chunk 210/408, 0.7s RTT, wire-to-ACK=0.73s
[17:35:09] Chunk 211 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:10] Chunk 212 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:11] Chunk 213 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:12] Chunk 214 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:13] Chunk 215 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:14] Chunk 216 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:15] Chunk 217 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:35:16] Chunk 218 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:17] Chunk 219 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:18] Sending chunk 220/408 to Eltherin-Area52 (1 records, 333->226 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[17:35:18] Chunk 220 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:19] ACK from Eltherin-Area52 for chunk 220/408, 0.7s RTT, wire-to-ACK=0.70s
[17:35:19] Chunk 221 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:20] Chunk 222 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:21] Chunk 223 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:22] Chunk 224 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:23] Chunk 225 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:24] Chunk 226 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:25] Chunk 227 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:26] Chunk 228 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:27] Chunk 229 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:28] Sending chunk 230/408 to Eltherin-Area52 (1 records, 333->226 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[17:35:28] Chunk 230 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:29] ACK from Eltherin-Area52 for chunk 230/408, 0.6s RTT, wire-to-ACK=0.63s
[17:35:29] Chunk 231 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:30] Chunk 232 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:31] Chunk 233 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:32] Chunk 234 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:33] Chunk 235 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:33] Sent HELLO (tx: 19706, hash: 3296638386)
[17:35:34] Chunk 236 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:35] Chunk 237 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:36] Chunk 238 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:37] Chunk 239 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:38] Sending chunk 240/408 to Eltherin-Area52 (1 records, 334->230 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.00s)
[17:35:38] Chunk 240 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:39] ACK from Eltherin-Area52 for chunk 240/408, 0.6s RTT, wire-to-ACK=0.60s
[17:35:39] Chunk 241 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:40] Chunk 242 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:41] Chunk 243 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:42] Chunk 244 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:43] Chunk 245 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:35:44] Chunk 246 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:45] Chunk 247 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:46] Chunk 248 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:35:47] Chunk 249 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:48] Sending chunk 250/408 to Eltherin-Area52 (1 records, 334->229 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:35:48] Chunk 250 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:35:48] ACK from Eltherin-Area52 for chunk 250/408, 0.5s RTT, wire-to-ACK=0.47s
[17:35:49] Chunk 251 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:35:50] Chunk 252 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:35:51] Chunk 253 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:35:52] Chunk 254 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:53] Chunk 255 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:54] RECV WHISPER from Katorrí-Stormrage (SYNC_REQUEST)
[17:35:54] Declined sync from Katorrí-Stormrage (already sending to Eltherin-Area52)
[17:35:54] Sent BUSY to Katorrí-Stormrage
[17:35:54] Chunk 256 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:35:55] Chunk 257 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:56] Chunk 258 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:35:57] Chunk 259 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:58] Sending chunk 260/408 to Eltherin-Area52 (1 records, 332->226 bytes, 68% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.01s)
[17:35:58] Chunk 260 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:35:59] ACK from Eltherin-Area52 for chunk 260/408, 0.7s RTT, wire-to-ACK=0.70s
[17:35:59] Chunk 261 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:36:00] Chunk 262 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:36:01] Chunk 263 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:02] Chunk 264 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:03] Chunk 265 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:04] Chunk 266 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:36:05] Chunk 267 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:36:06] Chunk 268 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:36:07] Chunk 269 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:08] Sending chunk 270/408 to Eltherin-Area52 (1 records, 333->227 bytes, 68% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[17:36:08] Chunk 270 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:09] ACK from Eltherin-Area52 for chunk 270/408, 0.7s RTT, wire-to-ACK=0.73s
[17:36:09] Chunk 271 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:36:10] Chunk 272 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:11] Chunk 273 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:12] Chunk 274 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:13] Chunk 275 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:14] Chunk 276 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:15] Chunk 277 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:16] Chunk 278 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:17] Chunk 279 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:18] Sending chunk 280/408 to Eltherin-Area52 (1 records, 332->229 bytes, 68% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[17:36:18] Chunk 280 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:19] ACK from Eltherin-Area52 for chunk 280/408, 0.6s RTT, wire-to-ACK=0.63s
[17:36:19] Chunk 281 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:20] Chunk 282 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:21] Chunk 283 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:36:22] Chunk 284 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:23] Chunk 285 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:24] Chunk 286 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:36:25] Chunk 287 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:26] Chunk 288 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:27] Chunk 289 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:28] Sending chunk 290/408 to Eltherin-Area52 (1 records, 334->229 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.00s)
[17:36:28] Chunk 290 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:29] ACK from Eltherin-Area52 for chunk 290/408, 0.7s RTT, wire-to-ACK=0.70s
[17:36:29] Chunk 291 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:30] Chunk 292 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:31] Chunk 293 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:36:32] Chunk 294 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:33] Chunk 295 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:36:34] Chunk 296 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:35] Chunk 297 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:36] Chunk 298 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:37] Chunk 299 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:38] Sending chunk 300/408 to Eltherin-Area52 (1 records, 334->229 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[17:36:38] Chunk 300 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:39] ACK from Eltherin-Area52 for chunk 300/408, 0.6s RTT, wire-to-ACK=0.63s
[17:36:39] Chunk 301 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:36:40] Chunk 302 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:41] Chunk 303 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:36:42] Chunk 304 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:43] Chunk 305 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:44] Chunk 306 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:45] Chunk 307 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:46] Chunk 308 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:47] Chunk 309 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:48] Sending chunk 310/408 to Eltherin-Area52 (1 records, 335->233 bytes, 69% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:36:48] Chunk 310 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:36:49] ACK from Eltherin-Area52 for chunk 310/408, 0.7s RTT, wire-to-ACK=0.67s
[17:36:49] Chunk 311 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:36:50] Chunk 312 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:36:51] Chunk 313 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:52] Chunk 314 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:36:53] Chunk 315 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:54] Chunk 316 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:55] Chunk 317 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:56] Chunk 318 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:36:57] Chunk 319 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:58] Sending chunk 320/408 to Eltherin-Area52 (1 records, 334->228 bytes, 68% of raw, CTL.avail=3732, CTLq=0/0/0, gap=1.01s)
[17:36:58] Chunk 320 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:36:59] ACK from Eltherin-Area52 for chunk 320/408, 0.7s RTT, wire-to-ACK=0.70s
[17:36:59] Chunk 321 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:00] Chunk 322 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:01] Chunk 323 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:37:02] Chunk 324 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:37:03] Chunk 325 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:04] Chunk 326 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:05] Chunk 327 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:06] Chunk 328 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:07] Chunk 329 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:37:08] Sending chunk 330/408 to Eltherin-Area52 (1 records, 332->225 bytes, 67% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.00s)
[17:37:08] Chunk 330 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:09] ACK from Eltherin-Area52 for chunk 330/408, 0.6s RTT, wire-to-ACK=0.63s
[17:37:09] Chunk 331 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:09] RECV GUILD from Eltherin-Area52 (HELLO)
[17:37:09] Sent HELLO reply to Eltherin-Area52 (tx: 19706, hash: 3296638386)
[17:37:09] Nudged behind peer Eltherin-Area52 to pull (superset, hash-gate bypass)
[17:37:09] HELLO round Eltherin-Area52: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=5680tx local=19706tx hash=3296638386/3822621880 buckets=427
[17:37:10] Chunk 332 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:11] Chunk 333 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:12] Chunk 334 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:13] Chunk 335 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:14] Chunk 336 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:15] Chunk 337 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:16] Chunk 338 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:17] Chunk 339 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:18] Sending chunk 340/408 to Eltherin-Area52 (1 records, 333->226 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.00s)
[17:37:18] Chunk 340 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:19] ACK from Eltherin-Area52 for chunk 340/408, 0.7s RTT, wire-to-ACK=0.70s
[17:37:19] Chunk 341 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:20] Chunk 342 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:21] Chunk 343 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:37:22] Chunk 344 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:23] Chunk 345 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:24] Chunk 346 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:25] Chunk 347 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:26] Chunk 348 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:37:27] Chunk 349 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:37:28] Sending chunk 350/408 to Eltherin-Area52 (1 records, 332->225 bytes, 67% of raw, CTL.avail=3734, CTLq=0/0/0, gap=1.01s)
[17:37:28] Chunk 350 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:29] ACK from Eltherin-Area52 for chunk 350/408, 0.5s RTT, wire-to-ACK=0.47s
[17:37:29] Chunk 351 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:30] Chunk 352 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:37:31] Chunk 353 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:37:32] Chunk 354 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:37:32] RECV GUILD from Deemle (HELLO)
[17:37:32] Sent HELLO reply to Deemle (tx: 19706, hash: 3296638386)
[17:37:32] Nudged behind peer Deemle to pull (superset, hash-gate bypass)
[17:37:32] HELLO round Deemle: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=18983tx local=19706tx hash=3296638386/4077743965 buckets=427
[17:37:33] Chunk 355 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:37:34] Chunk 356 transmitted (0.00s queue-to-wire, CTL.avail=3756)
[17:37:35] Chunk 357 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:37:36] Chunk 358 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:37:37] Chunk 359 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:37:38] Sending chunk 360/408 to Eltherin-Area52 (1 records, 283->197 bytes, 69% of raw, CTL.avail=3764, CTLq=0/0/0, gap=1.00s)
[17:37:38] Chunk 360 transmitted (0.00s queue-to-wire, CTL.avail=3763)
[17:37:39] ACK from Eltherin-Area52 for chunk 360/408, 0.6s RTT, wire-to-ACK=0.63s
[17:37:39] Chunk 361 transmitted (0.00s queue-to-wire, CTL.avail=3659)
[17:37:42] [WARN] ACK timeout, retrying chunk 361 (attempt 2/11), fragments~=2, gapSinceWire=3.00s, nacksThisChunk=0, target=online
[17:37:42] Chunk 361 transmitted (0.00s queue-to-wire, CTL.avail=3659)
[17:37:43] Chunk 362 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:37:44] Chunk 363 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:37:45] Chunk 364 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:37:46] Chunk 365 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[17:37:47] Chunk 366 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[17:37:48] Chunk 367 transmitted (0.00s queue-to-wire, CTL.avail=3761)
[17:37:49] Chunk 368 transmitted (0.00s queue-to-wire, CTL.avail=3759)
[17:37:50] Chunk 369 transmitted (0.00s queue-to-wire, CTL.avail=3761)
[17:37:51] Sending chunk 370/408 to Eltherin-Area52 (1 records, 289->200 bytes, 69% of raw, CTL.avail=3761, CTLq=0/0/0, gap=1.01s)
[17:37:51] Chunk 370 transmitted (0.00s queue-to-wire, CTL.avail=3760)
[17:37:52] ACK from Eltherin-Area52 for chunk 370/408, 0.5s RTT, wire-to-ACK=0.47s
[17:37:52] Chunk 371 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:37:53] Chunk 372 transmitted (0.00s queue-to-wire, CTL.avail=3752)
[17:37:54] Chunk 373 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:37:55] Chunk 374 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:37:56] Chunk 375 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:37:57] Chunk 376 transmitted (0.00s queue-to-wire, CTL.avail=3766)
[17:37:58] Chunk 377 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:37:59] Chunk 378 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:38:00] Chunk 379 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:38:01] Sending chunk 380/408 to Eltherin-Area52 (2 records, 422->241 bytes, 57% of raw, CTL.avail=3764, CTLq=0/0/0, gap=1.00s)
[17:38:01] Chunk 380 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:38:02] ACK from Eltherin-Area52 for chunk 380/408, 0.7s RTT, wire-to-ACK=0.67s
[17:38:02] Chunk 381 transmitted (0.00s queue-to-wire, CTL.avail=3760)
[17:38:03] Chunk 382 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:38:04] Chunk 383 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:38:05] Chunk 384 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:38:06] Chunk 385 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:38:07] Chunk 386 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:38:08] Chunk 387 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:38:09] Chunk 388 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[17:38:10] Chunk 389 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[17:38:11] Sending chunk 390/408 to Eltherin-Area52 (1 records, 285->200 bytes, 70% of raw, CTL.avail=3762, CTLq=0/0/0, gap=1.00s)
[17:38:11] Chunk 390 transmitted (0.00s queue-to-wire, CTL.avail=3760)
[17:38:12] ACK from Eltherin-Area52 for chunk 390/408, 0.7s RTT, wire-to-ACK=0.73s
[17:38:12] Chunk 391 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:38:13] Chunk 392 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:38:14] Chunk 393 transmitted (0.00s queue-to-wire, CTL.avail=3746)
[17:38:15] Chunk 394 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:38:16] Chunk 395 transmitted (0.00s queue-to-wire, CTL.avail=3755)
[17:38:17] Chunk 396 transmitted (0.00s queue-to-wire, CTL.avail=3758)
[17:38:18] Chunk 397 transmitted (0.00s queue-to-wire, CTL.avail=3758)
[17:38:19] Chunk 398 transmitted (0.00s queue-to-wire, CTL.avail=3756)
[17:38:20] Chunk 399 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:38:21] Sending chunk 400/408 to Eltherin-Area52 (2 records, 406->210 bytes, 51% of raw, CTL.avail=3740, CTLq=0/0/0, gap=1.00s)
[17:38:21] Chunk 400 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:38:22] ACK from Eltherin-Area52 for chunk 400/408, 0.6s RTT, wire-to-ACK=0.63s
[17:38:22] Chunk 401 transmitted (0.00s queue-to-wire, CTL.avail=3749)
[17:38:23] Chunk 402 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:38:24] Chunk 403 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[17:38:25] Chunk 404 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:38:26] Chunk 405 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:38:27] Chunk 406 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:38:28] Chunk 407 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:38:29] Sending chunk 408/408 to Eltherin-Area52 (1 records, 307->204 bytes, 66% of raw, CTL.avail=3741, CTLq=0/0/0, gap=1.00s)
[17:38:29] Chunk 408 transmitted (0.00s queue-to-wire, CTL.avail=3756)
[17:38:30] ACK from Eltherin-Area52 for chunk 408/408, 0.6s RTT, wire-to-ACK=0.63s
[17:38:30] RECV WHISPER from Eltherin-Area52 (SYNC_RECEIPT)
[17:38:30] Receipt from Eltherin-Area52: 9% duped (29/331 received) - items: 11% (29/254), money: 0% (0/77)
[17:38:30] Send complete to Eltherin-Area52 - 408/408 chunks, 331 records, 423s
[17:38:30] Sync stats: 0 CTL deferrals, 0 overlapped timers, longest stall 0.0s, 0 HELLO replies suppressed, 0 NACKs received
[17:38:30] Sync outcomes for Eltherin-Area52: 403 on 1st, 5 on 2nd, 0 on 3rd+, aborted: 0 ackTimeout + 0 combat + 0 zone + 0 busy + 0 offline + 0 disabled, session complete
[17:38:30] Retry causes for Eltherin-Area52: ackTimeout=5, nack=0, chunkFail=1.2%, p_frag=1.2% (n=1.0 frags/chunk)
[17:38:30] Compression for Eltherin-Area52: 51% / 68% / 72% of raw (min/med/max), 10 chunk(s) over 1 fragment
[17:38:30] Wire-to-ACK for Eltherin-Area52: 0.27s / 0.63s / 0.80s (min/med/max), timeout 3s
[17:38:31] RECV GUILD from Eltherin-Area52 (HELLO)
[17:38:31] Sent HELLO reply to Eltherin-Area52 (tx: 19706, hash: 3296638386)
[17:38:31] Nudged behind peer Eltherin-Area52 to pull (superset, hash-gate bypass)
[17:38:31] HELLO round Eltherin-Area52: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=5778tx local=19706tx hash=3296638386/588601921 buckets=427
[17:38:31] Bidirectional check: skipped - likely superset (local=19706 > remote=5778)
[17:39:33] Sent HELLO (tx: 19706, hash: 3296638386)
[17:41:09] RECV GUILD from Eltherin-Area52 (HELLO)
[17:41:09] Sent HELLO reply to Eltherin-Area52 (tx: 19706, hash: 3296638386)
[17:41:09] Nudged behind peer Eltherin-Area52 to pull (superset, hash-gate bypass)
[17:41:09] HELLO round Eltherin-Area52: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=5778tx local=19706tx hash=3296638386/588601921 buckets=427
[17:41:33] Sent HELLO (tx: 19706, hash: 3296638386)
[17:41:33] RECV WHISPER from Deemle (SYNC_REQUEST)
[17:41:33] Bucket filter: 427 local bucket(s), 50 remote detail bucket(s), 8 span(s) (8 differing), 11 matching, 416 differing
[17:41:33] Differing dates: 1969-12-31 19:00, 2026-01-15 19:00, 2026-01-16 01:00, 2026-03-06 01:00, 2026-03-11 20:00, 2026-03-20 20:00, 2026-03-24 20:00, 2026-03-25 02:00, 2026-03-26 20:00, 2026-03-27 14:00, 2026-03-28 14:00, 2026-03-28 20:00, 2026-03-29 14:00, 2026-03-30 20:00, 2026-03-31 14:00, 2026-03-31 20:00, 2026-04-02 20:00, 2026-04-04 20:00, 2026-04-05 02:00, 2026-04-05 14:00, 2026-04-05 20:00, 2026-04-06 20:00, 2026-04-07 02:00, 2026-04-07 08:00, 2026-04-07 14:00, 2026-04-07 20:00, 2026-04-08 14:00, 2026-04-08 20:00, 2026-04-09 20:00, 2026-04-10 02:00, 2026-04-10 08:00, 2026-04-10 14:00, 2026-04-10 20:00, 2026-04-11 02:00, 2026-04-11 08:00, 2026-04-11 14:00, 2026-04-11 20:00, 2026-04-12 02:00, 2026-04-12 08:00, 2026-04-12 14:00, 2026-04-12 20:00, 2026-04-13 08:00, 2026-04-13 14:00, 2026-04-13 20:00, 2026-04-14 02:00, 2026-04-14 08:00, 2026-04-14 14:00, 2026-04-14 20:00, 2026-04-15 02:00, 2026-04-15 08:00, 2026-04-15 14:00, 2026-04-15 20:00, 2026-04-16 02:00, 2026-04-16 14:00, 2026-04-16 20:00, 2026-04-17 08:00, 2026-04-17 14:00, 2026-04-17 20:00, 2026-04-18 02:00, 2026-04-18 08:00, 2026-04-18 14:00, 2026-04-18 20:00, 2026-04-19 02:00, 2026-04-19 08:00, 2026-04-19 14:00, 2026-04-19 20:00, 2026-04-20 02:00, 2026-04-20 14:00, 2026-04-20 20:00, 2026-04-21 14:00, 2026-04-21 20:00, 2026-04-22 02:00, 2026-04-22 08:00, 2026-04-22 14:00, 2026-04-22 20:00, 2026-04-23 02:00, 2026-04-23 08:00, 2026-04-23 14:00, 2026-04-23 20:00, 2026-04-24 08:00, 2026-04-24 14:00, 2026-04-24 20:00, 2026-04-25 02:00, 2026-04-25 08:00, 2026-04-25 14:00, 2026-04-25 20:00, 2026-04-26 02:00, 2026-04-26 14:00, 2026-04-26 20:00, 2026-04-27 08:00, 2026-04-27 14:00, 2026-04-27 20:00, 2026-04-28 08:00, 2026-04-28 14:00, 2026-04-28 20:00, 2026-04-29 02:00, 2026-04-29 08:00, 2026-04-29 14:00, 2026-04-29 20:00, 2026-04-30 14:00, 2026-04-30 20:00, 2026-05-01 08:00, 2026-05-01 20:00, 2026-05-02 02:00, 2026-05-02 20:00, 2026-05-03 08:00, 2026-05-03 14:00, 2026-05-03 20:00, 2026-05-04 02:00, 2026-05-04 08:00, 2026-05-04 14:00, 2026-05-04 20:00, 2026-05-05 02:00, 2026-05-05 08:00, 2026-05-05 14:00, 2026-05-05 20:00, 2026-05-06 02:00, 2026-05-06 08:00, 2026-05-06 14:00, 2026-05-06 20:00, 2026-05-07 20:00, 2026-05-08 02:00, 2026-05-08 08:00, 2026-05-08 14:00, 2026-05-08 20:00, 2026-05-09 08:00, 2026-05-09 14:00, 2026-05-09 20:00, 2026-05-10 14:00, 2026-05-10 20:00, 2026-05-11 02:00, 2026-05-11 08:00, 2026-05-11 14:00, 2026-05-11 20:00, 2026-05-12 14:00, 2026-05-12 20:00, 2026-05-13 14:00, 2026-05-13 20:00, 2026-05-14 14:00, 2026-05-14 20:00, 2026-05-15 08:00, 2026-05-15 14:00, 2026-05-16 02:00, 2026-05-17 08:00, 2026-05-17 20:00, 2026-05-18 08:00, 2026-05-18 14:00, 2026-05-18 20:00, 2026-05-19 14:00, 2026-05-19 20:00, 2026-05-20 02:00, 2026-05-20 08:00, 2026-05-20 20:00, 2026-05-21 08:00, 2026-05-21 14:00, 2026-05-21 20:00, 2026-05-22 02:00, 2026-05-22 08:00, 2026-05-22 14:00, 2026-05-22 20:00, 2026-05-23 14:00, 2026-05-24 20:00, 2026-05-25 14:00, 2026-05-26 20:00, 2026-05-27 14:00, 2026-05-27 20:00, 2026-05-28 14:00, 2026-05-30 20:00, 2026-05-31 20:00, 2026-06-01 14:00, 2026-06-01 20:00, 2026-06-02 08:00, 2026-06-02 14:00, 2026-06-02 20:00, 2026-06-04 20:00, 2026-06-05 20:00, 2026-06-06 14:00, 2026-06-06 20:00, 2026-06-07 08:00, 2026-06-07 14:00, 2026-06-07 20:00, 2026-06-08 14:00, 2026-06-08 20:00, 2026-06-09 02:00, 2026-06-09 08:00, 2026-06-09 14:00, 2026-06-09 20:00, 2026-06-10 20:00, 2026-06-11 20:00, 2026-06-12 08:00, 2026-06-13 02:00, 2026-06-14 08:00, 2026-06-14 14:00, 2026-06-14 20:00, 2026-06-15 14:00, 2026-06-15 20:00, 2026-06-16 02:00, 2026-06-16 14:00, 2026-06-16 20:00, 2026-06-17 20:00, 2026-06-18 20:00, 2026-06-20 02:00, 2026-06-20 14:00, 2026-06-21 14:00, 2026-06-21 20:00, 2026-06-22 08:00, 2026-06-22 14:00, 2026-06-22 20:00, 2026-06-23 08:00, 2026-06-23 14:00, 2026-06-23 20:00, 2026-06-24 14:00, 2026-06-24 20:00, 2026-06-25 20:00, 2026-07-01 02:00, 2026-07-01 14:00, 2026-07-01 20:00, 2026-07-03 20:00, 2026-07-06 08:00, 2026-07-06 14:00, 2026-07-06 20:00, 2026-07-07 14:00, 2026-07-07 20:00, 2026-07-08 14:00, 2026-07-08 20:00, 2026-07-11 14:00, 2026-07-13 20:00, 2026-07-14 02:00, 2026-07-14 08:00, 2026-07-14 14:00, 2026-07-14 20:00, 2026-07-16 08:00, 2026-07-16 20:00, 2026-07-17 02:00, 2026-07-18 14:00, 2026-07-21 14:00, 2026-07-21 20:00, 2026-07-22 02:00, 2026-07-22 20:00, 2026-07-25 08:00, 2026-07-25 14:00, 2026-07-25 20:00, 2026-07-26 14:00, 2026-07-27 20:00, 2026-07-28 14:00, 2026-07-28 20:00, 2026-07-29 02:00, 2026-07-30 20:00, 2026-07-31 08:00, 2026-08-02 20:00, 2026-08-04 14:00, 2026-08-04 20:00, 2026-08-05 20:00, 2026-08-06 14:00, 2026-08-06 20:00, 2026-08-07 02:00, 2026-08-07 08:00, 2026-08-07 14:00, 2026-08-08 20:00, 2026-08-09 20:00, 2026-08-10 14:00, 2026-08-10 20:00, 2026-08-11 20:00, 2026-08-12 08:00, 2026-08-12 14:00, 2026-08-12 20:00, 2026-08-13 02:00, 2026-08-13 08:00, 2026-08-13 14:00, 2026-08-13 20:00, 2026-08-14 02:00, 2026-08-14 08:00, 2026-08-14 14:00, 2026-08-14 20:00, 2026-08-15 02:00, 2026-08-15 08:00, 2026-08-15 14:00, 2026-08-16 20:00, 2026-08-17 20:00, 2026-08-18 02:00, 2026-08-18 08:00, 2026-08-18 14:00, 2026-08-18 20:00, 2026-08-19 02:00, 2026-08-19 08:00, 2026-08-19 14:00, 2026-08-19 20:00, 2026-08-20 08:00, 2026-08-20 14:00, 2026-08-20 20:00, 2026-08-21 02:00, 2026-08-21 08:00, 2026-08-21 14:00, 2026-08-21 20:00, 2026-08-22 14:00, 2026-08-22 20:00, 2026-08-23 02:00, 2026-08-23 14:00, 2026-08-23 20:00, 2026-08-24 02:00, 2026-08-24 08:00, 2026-08-24 14:00, 2026-08-24 20:00, 2026-08-25 02:00, 2026-08-25 08:00, 2026-08-25 14:00, 2026-08-25 20:00, 2026-08-26 02:00, 2026-08-26 08:00, 2026-08-26 14:00, 2026-08-26 20:00, 2026-08-27 02:00, 2026-08-27 08:00, 2026-08-27 14:00, 2026-08-27 20:00, 2026-08-28 08:00, 2026-08-28 14:00, 2026-08-28 20:00, 2026-08-29 02:00, 2026-08-29 14:00, 2026-08-29 20:00, 2026-08-30 08:00, 2026-08-30 14:00, 2026-08-30 20:00, 2026-08-31 08:00, 2026-08-31 14:00, 2026-08-31 20:00, 2026-09-01 08:00, 2026-09-01 14:00, 2026-09-01 20:00, 2026-09-02 02:00, 2026-09-02 08:00, 2026-09-02 14:00, 2026-09-02 20:00, 2026-09-03 02:00, 2026-09-03 08:00, 2026-09-03 14:00, 2026-09-03 20:00, 2026-09-04 02:00, 2026-09-04 08:00, 2026-09-04 14:00, 2026-09-04 20:00, 2026-09-05 02:00, 2026-09-05 14:00, 2026-09-06 14:00, 2026-09-06 20:00, 2026-09-07 14:00, 2026-09-07 20:00, 2026-09-08 02:00, 2026-09-08 08:00, 2026-09-08 14:00, 2026-09-08 20:00, 2026-09-09 14:00, 2026-09-09 20:00, 2026-09-10 08:00, 2026-09-10 14:00, 2026-09-10 20:00, 2026-09-11 02:00, 2026-09-11 14:00, 2026-09-11 20:00, 2026-09-12 08:00, 2026-09-12 14:00, 2026-09-13 02:00, 2026-09-13 14:00, 2026-09-13 20:00, 2026-09-14 14:00, 2026-09-14 20:00, 2026-09-15 08:00, 2026-09-15 14:00, 2026-09-15 20:00, 2026-09-16 02:00, 2026-09-16 08:00, 2026-09-16 14:00, 2026-09-16 20:00, 2026-09-17 08:00, 2026-09-17 14:00, 2026-09-17 20:00, 2026-09-18 02:00, 2026-09-18 08:00, 2026-09-18 14:00, 2026-09-18 20:00, 2026-09-19 02:00, 2026-09-19 14:00, 2026-09-19 20:00, 2026-09-20 08:00, 2026-09-20 14:00, 2026-09-21 14:00, 2026-09-21 20:00, 2026-09-22 14:00, 2026-09-22 20:00, 2026-09-23 20:00, 2026-09-24 14:00, 2026-09-24 20:00, 2026-09-25 02:00, 2026-09-25 08:00, 2026-09-25 20:00, 2026-09-26 14:00, 2026-09-26 20:00, 2026-09-28 20:00, 2026-09-29 08:00, 2026-09-29 14:00, 2026-09-29 20:00, 2026-09-30 02:00, 2026-09-30 14:00, 2026-10-01 14:00, 2026-10-01 20:00, 2026-10-02 14:00, 2026-10-03 14:00, 2026-10-03 20:00, 2026-10-05 20:00, 2026-10-06 02:00, 2026-10-06 08:00, 2026-10-06 14:00, 2026-10-06 20:00, 2026-10-07 02:00, 2026-10-07 08:00
[17:41:34] Sending 14074 item tx + 5536 money tx from differing days
[17:41:34] Send order newest-first: 2026-10-07 08:00 back to 1969-12-31 19:00
[17:41:34] Prep complete for Deemle: 19706 examined, 448 selected, 27 tick(s), 0.87s
[17:41:34] Sending 448 tx to Deemle in 551 chunk(s), capped: 412 bucket(s) deferred
[17:41:34] Sending chunk 1/551 to Deemle (0 records, 393->244 bytes, 62% of raw, CTL.avail=3627, CTLq=0/0/0)
[17:41:34] Chunk 1 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:41:35] ACK from Deemle for chunk 1/551, 0.4s RTT, wire-to-ACK=0.37s
[17:41:35] Chunk 2 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:41:36] Chunk 3 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:41:37] Chunk 4 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:41:38] Chunk 5 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:41:39] Chunk 6 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:41:40] Chunk 7 transmitted (0.00s queue-to-wire, CTL.avail=3647)
[17:41:41] Chunk 8 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:41:42] Chunk 9 transmitted (0.00s queue-to-wire, CTL.avail=3714)
[17:41:43] Sending chunk 10/551 to Deemle (1 records, 424->256 bytes, 60% of raw, CTL.avail=3714, CTLq=0/0/0, gap=1.00s)
[17:41:43] Chunk 10 transmitted (0.00s queue-to-wire, CTL.avail=3662)
[17:41:44] ACK from Deemle for chunk 10/551, 0.5s RTT, wire-to-ACK=0.53s
[17:41:44] Chunk 11 transmitted (0.00s queue-to-wire, CTL.avail=3641)
[17:41:45] Chunk 12 transmitted (0.00s queue-to-wire, CTL.avail=3708)
[17:41:46] Chunk 13 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:41:47] Chunk 14 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:41:48] Chunk 15 transmitted (0.00s queue-to-wire, CTL.avail=3715)
[17:41:49] Chunk 16 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:41:50] Chunk 17 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[17:41:51] Chunk 18 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:41:52] Chunk 19 transmitted (0.00s queue-to-wire, CTL.avail=3709)
[17:41:53] Sending chunk 20/551 to Deemle (0 records, 397->199 bytes, 50% of raw, CTL.avail=3709, CTLq=0/0/0, gap=1.00s)
[17:41:53] Chunk 20 transmitted (0.00s queue-to-wire, CTL.avail=3761)
[17:41:54] ACK from Deemle for chunk 20/551, 0.4s RTT, wire-to-ACK=0.37s
[17:41:54] Chunk 21 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:41:55] Chunk 22 transmitted (0.00s queue-to-wire, CTL.avail=3759)
[17:41:56] Chunk 23 transmitted (0.00s queue-to-wire, CTL.avail=3763)
[17:41:57] Chunk 24 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:41:58] Chunk 25 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:41:59] Chunk 26 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:42:00] Chunk 27 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:42:01] Chunk 28 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:42:02] Chunk 29 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:42:03] Sending chunk 30/551 to Deemle (0 records, 388->238 bytes, 61% of raw, CTL.avail=3716, CTLq=0/0/0, gap=1.00s)
[17:42:03] Chunk 30 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:42:04] ACK from Deemle for chunk 30/551, 0.5s RTT, wire-to-ACK=0.53s
[17:42:04] Chunk 31 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:42:05] Chunk 32 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:42:06] Chunk 33 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:42:07] Chunk 34 transmitted (0.00s queue-to-wire, CTL.avail=3712)
[17:42:08] Chunk 35 transmitted (0.00s queue-to-wire, CTL.avail=3714)
[17:42:09] Chunk 36 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:42:10] Chunk 37 transmitted (0.00s queue-to-wire, CTL.avail=3661)
[17:42:11] Chunk 38 transmitted (0.00s queue-to-wire, CTL.avail=3753)
[17:42:12] Chunk 39 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:42:13] Sending chunk 40/551 to Deemle (1 records, 326->223 bytes, 68% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.00s)
[17:42:13] Chunk 40 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:42:14] ACK from Deemle for chunk 40/551, 0.6s RTT, wire-to-ACK=0.60s
[17:42:14] Chunk 41 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:15] Chunk 42 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:16] Chunk 43 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:42:17] Chunk 44 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:42:18] Chunk 45 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:42:19] Chunk 46 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:42:20] Chunk 47 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:42:21] Chunk 48 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:42:22] Chunk 49 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:23] Sending chunk 50/551 to Deemle (1 records, 315->219 bytes, 69% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.00s)
[17:42:23] Chunk 50 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:24] ACK from Deemle for chunk 50/551, 0.3s RTT, wire-to-ACK=0.33s
[17:42:24] Chunk 51 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:42:25] Chunk 52 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:26] Chunk 53 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:42:27] Chunk 54 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:42:28] Chunk 55 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:29] Chunk 56 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:42:30] Chunk 57 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:42:31] Chunk 58 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:42:32] Chunk 59 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:33] Sending chunk 60/551 to Deemle (1 records, 317->219 bytes, 69% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.00s)
[17:42:33] Chunk 60 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:34] ACK from Deemle for chunk 60/551, 0.6s RTT, wire-to-ACK=0.57s
[17:42:34] Chunk 61 transmitted (0.00s queue-to-wire, CTL.avail=3742)
[17:42:35] Chunk 62 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:42:36] Chunk 63 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:42:37] Chunk 64 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:38] Chunk 65 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:42:39] Chunk 66 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:40] Chunk 67 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:41] Chunk 68 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:42:42] Chunk 69 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:42:43] Sending chunk 70/551 to Deemle (1 records, 311->216 bytes, 69% of raw, CTL.avail=3733, CTLq=0/0/0, gap=1.00s)
[17:42:43] Chunk 70 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:42:44] ACK from Deemle for chunk 70/551, 0.6s RTT, wire-to-ACK=0.57s
[17:42:44] Chunk 71 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:42:45] Chunk 72 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:42:46] Chunk 73 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:42:47] Chunk 74 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:42:48] Chunk 75 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:42:49] Chunk 76 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:50] Chunk 77 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:42:51] Chunk 78 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:42:52] Chunk 79 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:42:53] Sending chunk 80/551 to Deemle (1 records, 327->221 bytes, 67% of raw, CTL.avail=3738, CTLq=0/0/0, gap=1.00s)
[17:42:53] Chunk 80 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:42:54] ACK from Deemle for chunk 80/551, 0.6s RTT, wire-to-ACK=0.57s
[17:42:54] Chunk 81 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:42:55] Chunk 82 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:42:56] Chunk 83 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:42:57] Chunk 84 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:42:58] Chunk 85 transmitted (0.00s queue-to-wire, CTL.avail=3642)
[17:42:59] Chunk 86 transmitted (0.00s queue-to-wire, CTL.avail=3715)
[17:43:00] Chunk 87 transmitted (0.00s queue-to-wire, CTL.avail=3742)
[17:43:01] Chunk 88 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[17:43:02] Chunk 89 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:43:03] Sending chunk 90/551 to Deemle (0 records, 380->242 bytes, 63% of raw, CTL.avail=3724, CTLq=0/0/0, gap=1.00s)
[17:43:03] Chunk 90 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[17:43:04] ACK from Deemle for chunk 90/551, 0.5s RTT, wire-to-ACK=0.53s
[17:43:04] Chunk 91 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:43:05] Chunk 92 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:43:06] Chunk 93 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:43:07] Chunk 94 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:43:08] Chunk 95 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:43:09] Chunk 96 transmitted (0.00s queue-to-wire, CTL.avail=3711)
[17:43:10] Chunk 97 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:43:11] Chunk 98 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:43:12] Chunk 99 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:43:13] Sending chunk 100/551 to Deemle (0 records, 400->226 bytes, 56% of raw, CTL.avail=3716, CTLq=0/0/0, gap=1.00s)
[17:43:13] Chunk 100 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:43:14] ACK from Deemle for chunk 100/551, 0.6s RTT, wire-to-ACK=0.57s
[17:43:14] Chunk 101 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:43:15] Chunk 102 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[17:43:16] Chunk 103 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:43:17] Chunk 104 transmitted (0.00s queue-to-wire, CTL.avail=3709)
[17:43:18] Chunk 105 transmitted (0.00s queue-to-wire, CTL.avail=3714)
[17:43:19] Chunk 106 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:43:20] Chunk 107 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:43:21] Chunk 108 transmitted (0.00s queue-to-wire, CTL.avail=3749)
[17:43:22] Chunk 109 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:43:23] Sending chunk 110/551 to Deemle (0 records, 401->214 bytes, 53% of raw, CTL.avail=3719, CTLq=0/0/0, gap=1.00s)
[17:43:23] Chunk 110 transmitted (0.00s queue-to-wire, CTL.avail=3746)
[17:43:24] ACK from Deemle for chunk 110/551, 0.5s RTT, wire-to-ACK=0.53s
[17:43:24] Chunk 111 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:43:25] Chunk 112 transmitted (0.00s queue-to-wire, CTL.avail=3748)
[17:43:26] Chunk 113 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[17:43:27] Chunk 114 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:43:29] Chunk 115 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:43:30] Chunk 116 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:43:31] Chunk 117 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:43:32] Chunk 118 transmitted (0.00s queue-to-wire, CTL.avail=3754)
[17:43:33] Chunk 119 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:43:33] RECV GUILD from Deemle (HELLO)
[17:43:33] Sent HELLO reply to Deemle (tx: 19706, hash: 3296638386)
[17:43:33] Nudged behind peer Deemle to pull (superset, hash-gate bypass)
[17:43:33] HELLO round Deemle: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=18993tx local=19706tx hash=3296638386/1118720583 buckets=427
[17:43:34] Sending chunk 120/551 to Deemle (0 records, 392->231 bytes, 58% of raw, CTL.avail=3410, CTLq=0/0/0, gap=1.00s)
[17:43:34] Chunk 120 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:43:34] ACK from Deemle for chunk 120/551, 0.5s RTT, wire-to-ACK=0.53s
[17:43:35] Chunk 121 transmitted (0.00s queue-to-wire, CTL.avail=3754)
[17:43:36] Chunk 122 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:43:37] Chunk 123 transmitted (0.00s queue-to-wire, CTL.avail=3764)
[17:43:38] Chunk 124 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:43:39] Chunk 125 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:43:40] Chunk 126 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:43:41] Chunk 127 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:43:42] Chunk 128 transmitted (0.00s queue-to-wire, CTL.avail=3753)
[17:43:43] Chunk 129 transmitted (0.00s queue-to-wire, CTL.avail=3762)
[17:43:44] Sending chunk 130/551 to Deemle (0 records, 396->212 bytes, 53% of raw, CTL.avail=3762, CTLq=0/0/0, gap=1.00s)
[17:43:44] Chunk 130 transmitted (0.00s queue-to-wire, CTL.avail=3748)
[17:43:44] ACK from Deemle for chunk 130/551, 0.6s RTT, wire-to-ACK=0.57s
[17:43:45] Chunk 131 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:43:46] Chunk 132 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:43:47] Chunk 133 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:43:48] Chunk 134 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[17:43:49] Chunk 135 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:43:50] Chunk 136 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:43:51] Chunk 137 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:43:52] Chunk 138 transmitted (0.00s queue-to-wire, CTL.avail=3755)
[17:43:53] Chunk 139 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:43:54] Sending chunk 140/551 to Deemle (0 records, 395->228 bytes, 57% of raw, CTL.avail=3725, CTLq=0/0/0, gap=1.00s)
[17:43:54] Chunk 140 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:43:54] ACK from Deemle for chunk 140/551, 0.4s RTT, wire-to-ACK=0.41s
[17:43:55] Chunk 141 transmitted (0.00s queue-to-wire, CTL.avail=3750)
[17:43:56] Chunk 142 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:43:57] Chunk 143 transmitted (0.00s queue-to-wire, CTL.avail=3661)
[17:43:58] Chunk 144 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:43:59] Chunk 145 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:44:00] Chunk 146 transmitted (0.00s queue-to-wire, CTL.avail=3751)
[17:44:01] Chunk 147 transmitted (0.00s queue-to-wire, CTL.avail=3747)
[17:44:02] Chunk 148 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:44:03] Chunk 149 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:44:04] Sending chunk 150/551 to Deemle (0 records, 395->217 bytes, 54% of raw, CTL.avail=3722, CTLq=0/0/0, gap=1.00s)
[17:44:04] Chunk 150 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[17:44:04] ACK from Deemle for chunk 150/551, 0.5s RTT, wire-to-ACK=0.53s
[17:44:05] Chunk 151 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:44:06] Chunk 152 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:44:07] Chunk 153 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:44:08] Chunk 154 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:44:09] Chunk 155 transmitted (0.00s queue-to-wire, CTL.avail=3743)
[17:44:10] Chunk 156 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:44:11] Chunk 157 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[17:44:12] Chunk 158 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:44:13] Chunk 159 transmitted (0.00s queue-to-wire, CTL.avail=3746)
[17:44:14] Sending chunk 160/551 to Deemle (0 records, 393->228 bytes, 58% of raw, CTL.avail=3746, CTLq=0/0/0, gap=1.00s)
[17:44:14] Chunk 160 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:44:14] ACK from Deemle for chunk 160/551, 0.5s RTT, wire-to-ACK=0.53s
[17:44:15] Chunk 161 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:44:16] Chunk 162 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:44:17] Chunk 163 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:44:18] Chunk 164 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:44:19] Chunk 165 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:44:20] Chunk 166 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:44:21] Chunk 167 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:44:22] Chunk 168 transmitted (0.00s queue-to-wire, CTL.avail=3740)
[17:44:23] Chunk 169 transmitted (0.00s queue-to-wire, CTL.avail=3756)
[17:44:24] Sending chunk 170/551 to Deemle (0 records, 394->233 bytes, 59% of raw, CTL.avail=3756, CTLq=0/0/0, gap=1.00s)
[17:44:24] Chunk 170 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:44:24] ACK from Deemle for chunk 170/551, 0.6s RTT, wire-to-ACK=0.57s
[17:44:25] Chunk 171 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:44:26] Chunk 172 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:44:27] Chunk 173 transmitted (0.00s queue-to-wire, CTL.avail=3718)
[17:44:28] Chunk 174 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:44:29] Chunk 175 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:44:30] Chunk 176 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:44:31] Chunk 177 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:32] Chunk 178 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:33] Chunk 179 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:34] Sending chunk 180/551 to Deemle (1 records, 336->231 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.00s)
[17:44:34] Chunk 180 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:44:34] ACK from Deemle for chunk 180/551, 0.6s RTT, wire-to-ACK=0.60s
[17:44:35] Chunk 181 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:36] Chunk 182 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:44:37] Chunk 183 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:38] Chunk 184 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:44:39] Chunk 185 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:44:40] Chunk 186 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:41] Chunk 187 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:44:42] Chunk 188 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:43] Chunk 189 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:44] Sending chunk 190/551 to Deemle (1 records, 334->230 bytes, 68% of raw, CTL.avail=3730, CTLq=0/0/0, gap=1.00s)
[17:44:44] Chunk 190 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:44] ACK from Deemle for chunk 190/551, 0.5s RTT, wire-to-ACK=0.53s
[17:44:45] Chunk 191 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:46] Chunk 192 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:47] Chunk 193 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:44:48] Chunk 194 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:49] Chunk 195 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:50] Chunk 196 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:44:51] Chunk 197 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:52] Chunk 198 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:44:53] Chunk 199 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:44:54] Sending chunk 200/551 to Deemle (1 records, 334->230 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:44:54] Chunk 200 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:54] ACK from Deemle for chunk 200/551, 0.6s RTT, wire-to-ACK=0.57s
[17:44:55] Chunk 201 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:56] Chunk 202 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:44:57] Chunk 203 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:44:58] Chunk 204 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:44:59] Chunk 205 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:00] Chunk 206 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:01] Chunk 207 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:02] Chunk 208 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:03] Chunk 209 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:04] Sending chunk 210/551 to Deemle (1 records, 336->231 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:45:04] Chunk 210 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:04] ACK from Deemle for chunk 210/551, 0.6s RTT, wire-to-ACK=0.57s
[17:45:05] Chunk 211 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:06] Chunk 212 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:07] Chunk 213 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:45:08] Chunk 214 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:09] Chunk 215 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:10] Chunk 216 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:11] Chunk 217 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:12] Chunk 218 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:13] Chunk 219 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:14] Sending chunk 220/551 to Deemle (1 records, 336->231 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[17:45:14] Chunk 220 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:14] ACK from Deemle for chunk 220/551, 0.5s RTT, wire-to-ACK=0.53s
[17:45:15] Chunk 221 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:16] Chunk 222 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:17] Chunk 223 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:18] Chunk 224 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:19] Chunk 225 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:20] Chunk 226 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:21] Chunk 227 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:22] Chunk 228 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:23] Chunk 229 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:24] Sending chunk 230/551 to Deemle (1 records, 333->227 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:45:24] Chunk 230 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:45:24] ACK from Deemle for chunk 230/551, 0.6s RTT, wire-to-ACK=0.60s
[17:45:25] Chunk 231 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:26] Chunk 232 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:45:27] Chunk 233 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:28] Chunk 234 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:45:29] Chunk 235 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:45:30] Chunk 236 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:31] Chunk 237 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:32] Chunk 238 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:33] Chunk 239 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:34] Sending chunk 240/551 to Deemle (1 records, 336->232 bytes, 69% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:45:34] Chunk 240 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:34] ACK from Deemle for chunk 240/551, 0.6s RTT, wire-to-ACK=0.57s
[17:45:35] Chunk 241 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:36] Chunk 242 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:37] Chunk 243 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:38] Chunk 244 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:39] Chunk 245 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:40] Chunk 246 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:41] Chunk 247 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:45:42] Chunk 248 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:43] Chunk 249 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:44] Sending chunk 250/551 to Deemle (1 records, 337->230 bytes, 68% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.00s)
[17:45:44] Chunk 250 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:44] ACK from Deemle for chunk 250/551, 0.5s RTT, wire-to-ACK=0.47s
[17:45:45] Chunk 251 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:46] Chunk 252 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:47] Chunk 253 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:48] Chunk 254 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:49] Chunk 255 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:45:50] Chunk 256 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:45:51] Chunk 257 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:52] Chunk 258 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:53] Chunk 259 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:45:54] Sending chunk 260/551 to Deemle (1 records, 336->234 bytes, 69% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:45:54] Chunk 260 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:45:54] ACK from Deemle for chunk 260/551, 0.6s RTT, wire-to-ACK=0.57s
[17:45:55] Chunk 261 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:56] Chunk 262 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:45:57] Chunk 263 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:45:58] Chunk 264 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:45:59] Chunk 265 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:46:00] Chunk 266 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:01] Chunk 267 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:02] Chunk 268 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:03] Chunk 269 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:46:04] Sending chunk 270/551 to Deemle (1 records, 336->230 bytes, 68% of raw, CTL.avail=3731, CTLq=0/0/0, gap=1.00s)
[17:46:04] Chunk 270 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:04] ACK from Deemle for chunk 270/551, 0.5s RTT, wire-to-ACK=0.55s
[17:46:05] Chunk 271 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:06] Chunk 272 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:46:07] Chunk 273 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:08] Chunk 274 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:09] Chunk 275 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:10] Chunk 276 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:11] Chunk 277 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:12] Chunk 278 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:46:13] Chunk 279 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:14] Sending chunk 280/551 to Deemle (1 records, 336->232 bytes, 69% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[17:46:14] Chunk 280 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:15] ACK from Deemle for chunk 280/551, 0.5s RTT, wire-to-ACK=0.53s
[17:46:15] Chunk 281 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:16] Chunk 282 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:17] Chunk 283 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:18] Chunk 284 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:19] Chunk 285 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:20] Chunk 286 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:21] Chunk 287 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:22] Chunk 288 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:23] Chunk 289 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:24] Sending chunk 290/551 to Deemle (1 records, 336->230 bytes, 68% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.00s)
[17:46:24] Chunk 290 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:25] ACK from Deemle for chunk 290/551, 0.6s RTT, wire-to-ACK=0.57s
[17:46:25] Chunk 291 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:26] Chunk 292 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:27] Chunk 293 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:28] Chunk 294 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:29] Chunk 295 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:30] Chunk 296 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:31] Chunk 297 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:32] Chunk 298 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:33] Chunk 299 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:34] Sending chunk 300/551 to Deemle (1 records, 338->236 bytes, 69% of raw, CTL.avail=3729, CTLq=0/0/0, gap=1.03s)
[17:46:34] Chunk 300 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:46:35] ACK from Deemle for chunk 300/551, 0.5s RTT, wire-to-ACK=0.53s
[17:46:35] Chunk 301 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:46:36] Chunk 302 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:37] Chunk 303 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:38] Chunk 304 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:46:39] Chunk 305 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:40] Chunk 306 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:46:41] Chunk 307 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:42] Chunk 308 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:46:43] Chunk 309 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:44] Sending chunk 310/551 to Deemle (1 records, 338->233 bytes, 68% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.00s)
[17:46:44] Chunk 310 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:45] ACK from Deemle for chunk 310/551, 0.6s RTT, wire-to-ACK=0.57s
[17:46:45] Chunk 311 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:46] Chunk 312 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:47] Chunk 313 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:48] Chunk 314 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:49] Chunk 315 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:46:50] Chunk 316 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:46:51] Chunk 317 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:52] Chunk 318 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:46:53] Chunk 319 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:54] Sending chunk 320/551 to Deemle (1 records, 338->235 bytes, 69% of raw, CTL.avail=3727, CTLq=0/0/0, gap=1.00s)
[17:46:54] Chunk 320 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:46:55] ACK from Deemle for chunk 320/551, 0.5s RTT, wire-to-ACK=0.54s
[17:46:55] Chunk 321 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:46:56] Chunk 322 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:57] Chunk 323 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:46:58] Chunk 324 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:46:59] Chunk 325 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:47:00] Chunk 326 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:01] Chunk 327 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:47:02] Chunk 328 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:03] Chunk 329 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:47:04] Sending chunk 330/551 to Deemle (1 records, 338->235 bytes, 69% of raw, CTL.avail=3728, CTLq=0/0/0, gap=1.00s)
[17:47:04] Chunk 330 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:05] ACK from Deemle for chunk 330/551, 0.6s RTT, wire-to-ACK=0.57s
[17:47:05] Chunk 331 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:47:06] Chunk 332 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:47:07] Chunk 333 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:47:08] Chunk 334 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:09] Chunk 335 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:09] RECV GUILD from Eltherin-Area52 (HELLO)
[17:47:09] Sent HELLO reply to Eltherin-Area52 (tx: 19706, hash: 3296638386)
[17:47:09] Nudged behind peer Eltherin-Area52 to pull (superset, hash-gate bypass)
[17:47:09] HELLO round Eltherin-Area52: verdict=superset-nudge reply=hash-suppressed peer=v0.43.2 remote=5778tx local=19706tx hash=3296638386/588596708 buckets=427
[17:47:10] Chunk 336 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:11] Chunk 337 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:47:12] Chunk 338 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:47:13] Chunk 339 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:47:14] Sending chunk 340/551 to Deemle (1 records, 340->235 bytes, 69% of raw, CTL.avail=3723, CTLq=0/0/0, gap=1.00s)
[17:47:14] Chunk 340 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:15] ACK from Deemle for chunk 340/551, 0.5s RTT, wire-to-ACK=0.53s
[17:47:15] Chunk 341 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:16] Chunk 342 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:17] Chunk 343 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:47:18] Chunk 344 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:19] Chunk 345 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:20] Chunk 346 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:21] Chunk 347 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:22] Chunk 348 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:23] Chunk 349 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:47:24] Sending chunk 350/551 to Deemle (1 records, 340->235 bytes, 69% of raw, CTL.avail=3723, CTLq=0/0/0, gap=1.00s)
[17:47:24] Chunk 350 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:25] ACK from Deemle for chunk 350/551, 0.5s RTT, wire-to-ACK=0.53s
[17:47:25] Chunk 351 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:47:26] Chunk 352 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:27] Chunk 353 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:28] Chunk 354 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:47:29] Chunk 355 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:47:30] Chunk 356 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:31] Chunk 357 transmitted (0.00s queue-to-wire, CTL.avail=3730)
[17:47:32] Chunk 358 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:33] Sent HELLO (tx: 19706, hash: 3296638386)
[17:47:33] Chunk 359 transmitted (0.00s queue-to-wire, CTL.avail=3407)
[17:47:34] Sending chunk 360/551 to Deemle (1 records, 338->233 bytes, 68% of raw, CTL.avail=3407, CTLq=0/0/0, gap=1.00s)
[17:47:34] Chunk 360 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:35] ACK from Deemle for chunk 360/551, 0.6s RTT, wire-to-ACK=0.57s
[17:47:35] Chunk 361 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:36] Chunk 362 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:47:37] Chunk 363 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:38] Chunk 364 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:39] Chunk 365 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:47:40] Chunk 366 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:41] Chunk 367 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:42] Chunk 368 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:47:43] Chunk 369 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:47:44] Sending chunk 370/551 to Deemle (1 records, 340->236 bytes, 69% of raw, CTL.avail=3724, CTLq=0/0/0, gap=1.00s)
[17:47:44] Chunk 370 transmitted (0.00s queue-to-wire, CTL.avail=3724)
[17:47:45] ACK from Deemle for chunk 370/551, 0.5s RTT, wire-to-ACK=0.53s
[17:47:45] Chunk 371 transmitted (0.00s queue-to-wire, CTL.avail=3725)
[17:47:46] Chunk 372 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:47:47] Chunk 373 transmitted (0.00s queue-to-wire, CTL.avail=3731)
[17:47:50] [WARN] ACK timeout, retrying chunk 373 (attempt 2/11), fragments~=1, gapSinceWire=3.00s, nacksThisChunk=0, target=offline
[17:47:50] Blocked whisper to offline player: Deemle
[17:47:50] [ERROR] Target Deemle went offline, aborting send
[17:47:50] Send complete to Deemle - 373/551 chunks, 448 records, 376s
[17:47:50] Sync stats: 0 CTL deferrals, 0 overlapped timers, longest stall 0.0s, 0 HELLO replies suppressed, 0 NACKs received
[17:47:50] Sync outcomes for Deemle: 372 on 1st, 0 on 2nd, 0 on 3rd+, aborted: 0 ackTimeout + 0 combat + 0 zone + 0 busy + 1 offline + 0 disabled, session ended by peer offline at chunk 373/551
[17:47:50] Retry causes for Deemle: ackTimeout=1, nack=0, chunkFail=0.3%, p_frag=0.3% (n=1.0 frags/chunk)
[17:47:50] Compression for Deemle: 49% / 68% / 70% of raw (min/med/max), 6 chunk(s) over 1 fragment
[17:47:50] Wire-to-ACK for Deemle: 0.32s / 0.53s / 0.63s (min/med/max), timeout 3s
[17:47:51] Bidirectional check: skipped - likely superset (local=19706 > remote=18993)
[17:47:51] Blocked whisper to offline player: Deemle
[17:47:51] Nudged behind peer Deemle to pull (superset, bidirectional hash-gate bypass)
[17:48:17] RECV GUILD from Voxle (HELLO)
[17:48:17] Sent HELLO reply to Voxle (tx: 19706, hash: 3296638386)
[17:48:17] HELLO round Voxle: verdict=superset-skip reply=sent peer=v0.43.2 remote=18992tx local=19706tx hash=3296638386/3559401691 buckets=427
[17:48:21] RECV WHISPER from Voxle (SYNC_REQUEST)
[17:48:21] Bucket filter: 427 local bucket(s), 50 remote detail bucket(s), 8 span(s) (8 differing), 10 matching, 417 differing
[17:48:21] Differing dates: 1969-12-31 19:00, 2026-01-15 19:00, 2026-01-16 01:00, 2026-03-06 01:00, 2026-03-11 20:00, 2026-03-20 20:00, 2026-03-24 20:00, 2026-03-25 02:00, 2026-03-26 20:00, 2026-03-27 14:00, 2026-03-28 14:00, 2026-03-28 20:00, 2026-03-29 14:00, 2026-03-30 20:00, 2026-03-31 14:00, 2026-03-31 20:00, 2026-04-02 20:00, 2026-04-04 20:00, 2026-04-05 02:00, 2026-04-05 14:00, 2026-04-05 20:00, 2026-04-06 20:00, 2026-04-07 02:00, 2026-04-07 08:00, 2026-04-07 14:00, 2026-04-07 20:00, 2026-04-08 14:00, 2026-04-08 20:00, 2026-04-09 20:00, 2026-04-10 02:00, 2026-04-10 08:00, 2026-04-10 14:00, 2026-04-10 20:00, 2026-04-11 02:00, 2026-04-11 08:00, 2026-04-11 14:00, 2026-04-11 20:00, 2026-04-12 02:00, 2026-04-12 08:00, 2026-04-12 14:00, 2026-04-12 20:00, 2026-04-13 08:00, 2026-04-13 14:00, 2026-04-13 20:00, 2026-04-14 02:00, 2026-04-14 08:00, 2026-04-14 14:00, 2026-04-14 20:00, 2026-04-15 02:00, 2026-04-15 08:00, 2026-04-15 14:00, 2026-04-15 20:00, 2026-04-16 02:00, 2026-04-16 14:00, 2026-04-16 20:00, 2026-04-17 08:00, 2026-04-17 14:00, 2026-04-17 20:00, 2026-04-18 02:00, 2026-04-18 08:00, 2026-04-18 14:00, 2026-04-18 20:00, 2026-04-19 02:00, 2026-04-19 08:00, 2026-04-19 14:00, 2026-04-19 20:00, 2026-04-20 02:00, 2026-04-20 14:00, 2026-04-20 20:00, 2026-04-21 14:00, 2026-04-21 20:00, 2026-04-22 02:00, 2026-04-22 08:00, 2026-04-22 14:00, 2026-04-22 20:00, 2026-04-23 02:00, 2026-04-23 08:00, 2026-04-23 14:00, 2026-04-23 20:00, 2026-04-24 08:00, 2026-04-24 14:00, 2026-04-24 20:00, 2026-04-25 02:00, 2026-04-25 08:00, 2026-04-25 14:00, 2026-04-25 20:00, 2026-04-26 02:00, 2026-04-26 14:00, 2026-04-26 20:00, 2026-04-27 08:00, 2026-04-27 14:00, 2026-04-27 20:00, 2026-04-28 08:00, 2026-04-28 14:00, 2026-04-28 20:00, 2026-04-29 02:00, 2026-04-29 08:00, 2026-04-29 14:00, 2026-04-29 20:00, 2026-04-30 14:00, 2026-04-30 20:00, 2026-05-01 08:00, 2026-05-01 20:00, 2026-05-02 02:00, 2026-05-02 20:00, 2026-05-03 08:00, 2026-05-03 14:00, 2026-05-03 20:00, 2026-05-04 02:00, 2026-05-04 08:00, 2026-05-04 14:00, 2026-05-04 20:00, 2026-05-05 02:00, 2026-05-05 08:00, 2026-05-05 14:00, 2026-05-05 20:00, 2026-05-06 02:00, 2026-05-06 08:00, 2026-05-06 14:00, 2026-05-06 20:00, 2026-05-07 20:00, 2026-05-08 02:00, 2026-05-08 08:00, 2026-05-08 14:00, 2026-05-08 20:00, 2026-05-09 08:00, 2026-05-09 14:00, 2026-05-09 20:00, 2026-05-10 14:00, 2026-05-10 20:00, 2026-05-11 02:00, 2026-05-11 08:00, 2026-05-11 14:00, 2026-05-11 20:00, 2026-05-12 14:00, 2026-05-12 20:00, 2026-05-13 14:00, 2026-05-13 20:00, 2026-05-14 14:00, 2026-05-14 20:00, 2026-05-15 08:00, 2026-05-15 14:00, 2026-05-16 02:00, 2026-05-17 08:00, 2026-05-17 20:00, 2026-05-18 08:00, 2026-05-18 14:00, 2026-05-18 20:00, 2026-05-19 14:00, 2026-05-19 20:00, 2026-05-20 02:00, 2026-05-20 08:00, 2026-05-20 20:00, 2026-05-21 08:00, 2026-05-21 14:00, 2026-05-21 20:00, 2026-05-22 02:00, 2026-05-22 08:00, 2026-05-22 14:00, 2026-05-22 20:00, 2026-05-23 14:00, 2026-05-24 20:00, 2026-05-25 14:00, 2026-05-26 20:00, 2026-05-27 14:00, 2026-05-27 20:00, 2026-05-28 14:00, 2026-05-30 20:00, 2026-05-31 20:00, 2026-06-01 14:00, 2026-06-01 20:00, 2026-06-02 08:00, 2026-06-02 14:00, 2026-06-02 20:00, 2026-06-04 20:00, 2026-06-05 20:00, 2026-06-06 14:00, 2026-06-06 20:00, 2026-06-07 08:00, 2026-06-07 14:00, 2026-06-07 20:00, 2026-06-08 14:00, 2026-06-08 20:00, 2026-06-09 02:00, 2026-06-09 08:00, 2026-06-09 14:00, 2026-06-09 20:00, 2026-06-10 20:00, 2026-06-11 20:00, 2026-06-12 08:00, 2026-06-13 02:00, 2026-06-14 08:00, 2026-06-14 14:00, 2026-06-14 20:00, 2026-06-15 14:00, 2026-06-15 20:00, 2026-06-16 02:00, 2026-06-16 14:00, 2026-06-16 20:00, 2026-06-17 20:00, 2026-06-18 20:00, 2026-06-20 02:00, 2026-06-20 14:00, 2026-06-21 14:00, 2026-06-21 20:00, 2026-06-22 08:00, 2026-06-22 14:00, 2026-06-22 20:00, 2026-06-23 08:00, 2026-06-23 14:00, 2026-06-23 20:00, 2026-06-24 14:00, 2026-06-24 20:00, 2026-06-25 20:00, 2026-07-01 02:00, 2026-07-01 14:00, 2026-07-01 20:00, 2026-07-03 20:00, 2026-07-06 08:00, 2026-07-06 14:00, 2026-07-06 20:00, 2026-07-07 14:00, 2026-07-07 20:00, 2026-07-08 14:00, 2026-07-08 20:00, 2026-07-11 14:00, 2026-07-13 20:00, 2026-07-14 02:00, 2026-07-14 08:00, 2026-07-14 14:00, 2026-07-14 20:00, 2026-07-16 08:00, 2026-07-16 20:00, 2026-07-17 02:00, 2026-07-18 14:00, 2026-07-21 14:00, 2026-07-21 20:00, 2026-07-22 02:00, 2026-07-22 20:00, 2026-07-25 08:00, 2026-07-25 14:00, 2026-07-25 20:00, 2026-07-26 14:00, 2026-07-27 20:00, 2026-07-28 14:00, 2026-07-28 20:00, 2026-07-29 02:00, 2026-07-30 20:00, 2026-07-31 08:00, 2026-08-02 20:00, 2026-08-04 14:00, 2026-08-04 20:00, 2026-08-05 20:00, 2026-08-06 14:00, 2026-08-06 20:00, 2026-08-07 02:00, 2026-08-07 08:00, 2026-08-07 14:00, 2026-08-08 20:00, 2026-08-09 20:00, 2026-08-10 14:00, 2026-08-10 20:00, 2026-08-11 20:00, 2026-08-12 08:00, 2026-08-12 14:00, 2026-08-12 20:00, 2026-08-13 02:00, 2026-08-13 08:00, 2026-08-13 14:00, 2026-08-13 20:00, 2026-08-14 02:00, 2026-08-14 08:00, 2026-08-14 14:00, 2026-08-14 20:00, 2026-08-15 02:00, 2026-08-15 08:00, 2026-08-15 14:00, 2026-08-16 20:00, 2026-08-17 20:00, 2026-08-18 02:00, 2026-08-18 08:00, 2026-08-18 14:00, 2026-08-18 20:00, 2026-08-19 02:00, 2026-08-19 08:00, 2026-08-19 14:00, 2026-08-19 20:00, 2026-08-20 08:00, 2026-08-20 14:00, 2026-08-20 20:00, 2026-08-21 02:00, 2026-08-21 08:00, 2026-08-21 14:00, 2026-08-21 20:00, 2026-08-22 14:00, 2026-08-22 20:00, 2026-08-23 02:00, 2026-08-23 14:00, 2026-08-23 20:00, 2026-08-24 02:00, 2026-08-24 08:00, 2026-08-24 14:00, 2026-08-24 20:00, 2026-08-25 02:00, 2026-08-25 08:00, 2026-08-25 14:00, 2026-08-25 20:00, 2026-08-26 02:00, 2026-08-26 08:00, 2026-08-26 14:00, 2026-08-26 20:00, 2026-08-27 02:00, 2026-08-27 08:00, 2026-08-27 14:00, 2026-08-27 20:00, 2026-08-28 08:00, 2026-08-28 14:00, 2026-08-28 20:00, 2026-08-29 02:00, 2026-08-29 14:00, 2026-08-29 20:00, 2026-08-30 08:00, 2026-08-30 14:00, 2026-08-30 20:00, 2026-08-31 08:00, 2026-08-31 14:00, 2026-08-31 20:00, 2026-09-01 08:00, 2026-09-01 14:00, 2026-09-01 20:00, 2026-09-02 02:00, 2026-09-02 08:00, 2026-09-02 14:00, 2026-09-02 20:00, 2026-09-03 02:00, 2026-09-03 08:00, 2026-09-03 14:00, 2026-09-03 20:00, 2026-09-04 02:00, 2026-09-04 08:00, 2026-09-04 14:00, 2026-09-04 20:00, 2026-09-05 02:00, 2026-09-05 14:00, 2026-09-06 14:00, 2026-09-06 20:00, 2026-09-07 14:00, 2026-09-07 20:00, 2026-09-08 02:00, 2026-09-08 08:00, 2026-09-08 14:00, 2026-09-08 20:00, 2026-09-09 14:00, 2026-09-09 20:00, 2026-09-10 08:00, 2026-09-10 14:00, 2026-09-10 20:00, 2026-09-11 02:00, 2026-09-11 14:00, 2026-09-11 20:00, 2026-09-12 08:00, 2026-09-12 14:00, 2026-09-13 02:00, 2026-09-13 14:00, 2026-09-13 20:00, 2026-09-14 14:00, 2026-09-14 20:00, 2026-09-15 08:00, 2026-09-15 14:00, 2026-09-15 20:00, 2026-09-16 02:00, 2026-09-16 08:00, 2026-09-16 14:00, 2026-09-16 20:00, 2026-09-17 08:00, 2026-09-17 14:00, 2026-09-17 20:00, 2026-09-18 02:00, 2026-09-18 08:00, 2026-09-18 14:00, 2026-09-18 20:00, 2026-09-19 02:00, 2026-09-19 08:00, 2026-09-19 14:00, 2026-09-19 20:00, 2026-09-20 08:00, 2026-09-20 14:00, 2026-09-21 14:00, 2026-09-21 20:00, 2026-09-22 14:00, 2026-09-22 20:00, 2026-09-23 20:00, 2026-09-24 14:00, 2026-09-24 20:00, 2026-09-25 02:00, 2026-09-25 08:00, 2026-09-25 20:00, 2026-09-26 14:00, 2026-09-26 20:00, 2026-09-28 20:00, 2026-09-29 08:00, 2026-09-29 14:00, 2026-09-29 20:00, 2026-09-30 02:00, 2026-09-30 14:00, 2026-10-01 14:00, 2026-10-01 20:00, 2026-10-02 14:00, 2026-10-03 14:00, 2026-10-03 20:00, 2026-10-05 20:00, 2026-10-06 02:00, 2026-10-06 08:00, 2026-10-06 14:00, 2026-10-06 20:00, 2026-10-07 02:00, 2026-10-07 08:00
[17:48:22] Sending 14074 item tx + 5552 money tx from differing days
[17:48:22] Send order newest-first: 2026-10-07 08:00 back to 1969-12-31 19:00
[17:48:22] Prep complete for Voxle: 19706 examined, 448 selected, 27 tick(s), 0.87s
[17:48:22] Sending 448 tx to Voxle in 551 chunk(s), capped: 413 bucket(s) deferred
[17:48:22] Sending chunk 1/551 to Voxle (0 records, 393->244 bytes, 62% of raw, CTL.avail=3619, CTLq=0/0/0)
[17:48:22] Chunk 1 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:48:23] ACK from Voxle for chunk 1/551, 0.6s RTT, wire-to-ACK=0.57s
[17:48:23] Chunk 2 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:48:24] Chunk 3 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:48:25] Chunk 4 transmitted (0.00s queue-to-wire, CTL.avail=3719)
[17:48:26] Chunk 5 transmitted (0.00s queue-to-wire, CTL.avail=3738)
[17:48:27] Chunk 6 transmitted (0.00s queue-to-wire, CTL.avail=3744)
[17:48:28] Chunk 7 transmitted (0.00s queue-to-wire, CTL.avail=3647)
[17:48:29] Chunk 8 transmitted (0.00s queue-to-wire, CTL.avail=3717)
[17:48:30] Chunk 9 transmitted (0.00s queue-to-wire, CTL.avail=3714)
[17:48:31] Sending chunk 10/551 to Voxle (1 records, 424->256 bytes, 60% of raw, CTL.avail=3714, CTLq=0/0/0, gap=1.00s)
[17:48:31] Chunk 10 transmitted (0.00s queue-to-wire, CTL.avail=3662)
[17:48:31] ACK from Voxle for chunk 10/551, 0.5s RTT, wire-to-ACK=0.53s
[17:48:32] Chunk 11 transmitted (0.00s queue-to-wire, CTL.avail=3641)
[17:48:33] Chunk 12 transmitted (0.00s queue-to-wire, CTL.avail=3708)
[17:48:34] Chunk 13 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:48:35] Chunk 14 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:48:36] Chunk 15 transmitted (0.00s queue-to-wire, CTL.avail=3715)
[17:48:37] Chunk 16 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:48:38] Chunk 17 transmitted (0.00s queue-to-wire, CTL.avail=3713)
[17:48:39] Chunk 18 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:48:40] Chunk 19 transmitted (0.00s queue-to-wire, CTL.avail=3709)
[17:48:41] Sending chunk 20/551 to Voxle (0 records, 397->199 bytes, 50% of raw, CTL.avail=3709, CTLq=0/0/0, gap=1.00s)
[17:48:41] Chunk 20 transmitted (0.00s queue-to-wire, CTL.avail=3761)
[17:48:41] ACK from Voxle for chunk 20/551, 0.5s RTT, wire-to-ACK=0.48s
[17:48:42] Chunk 21 transmitted (0.00s queue-to-wire, CTL.avail=3728)
[17:48:43] Chunk 22 transmitted (0.00s queue-to-wire, CTL.avail=3759)
[17:48:44] Chunk 23 transmitted (0.00s queue-to-wire, CTL.avail=3763)
[17:48:45] Chunk 24 transmitted (0.00s queue-to-wire, CTL.avail=3720)
[17:48:46] Chunk 25 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:48:47] Chunk 26 transmitted (0.00s queue-to-wire, CTL.avail=3723)
[17:48:48] Chunk 27 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:48:49] Chunk 28 transmitted (0.00s queue-to-wire, CTL.avail=3727)
[17:48:50] Chunk 29 transmitted (0.00s queue-to-wire, CTL.avail=3716)
[17:48:51] Sending chunk 30/551 to Voxle (0 records, 388->238 bytes, 61% of raw, CTL.avail=3716, CTLq=0/0/0, gap=1.00s)
[17:48:51] Chunk 30 transmitted (0.00s queue-to-wire, CTL.avail=3722)
[17:48:51] ACK from Voxle for chunk 30/551, 0.4s RTT, wire-to-ACK=0.43s
[17:48:52] Chunk 31 transmitted (0.00s queue-to-wire, CTL.avail=3726)
[17:48:53] Chunk 32 transmitted (0.00s queue-to-wire, CTL.avail=3732)
[17:48:54] Chunk 33 transmitted (0.00s queue-to-wire, CTL.avail=3721)
[17:48:55] Chunk 34 transmitted (0.00s queue-to-wire, CTL.avail=3712)
[17:48:56] Chunk 35 transmitted (0.00s queue-to-wire, CTL.avail=3714)
[17:48:57] Chunk 36 transmitted (0.00s queue-to-wire, CTL.avail=3729)
[17:48:58] Chunk 37 transmitted (0.00s queue-to-wire, CTL.avail=3661)
[17:48:59] Chunk 38 transmitted (0.00s queue-to-wire, CTL.avail=3753)
[17:49:00] Chunk 39 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:49:01] Sending chunk 40/551 to Voxle (1 records, 326->223 bytes, 68% of raw, CTL.avail=3737, CTLq=0/0/0, gap=1.00s)
[17:49:01] Chunk 40 transmitted (0.00s queue-to-wire, CTL.avail=3737)
[17:49:02] ACK from Voxle for chunk 40/551, 0.6s RTT, wire-to-ACK=0.57s
[17:49:02] Chunk 41 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:49:03] Chunk 42 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:49:04] Chunk 43 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:49:05] Chunk 44 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:49:06] Chunk 45 transmitted (0.00s queue-to-wire, CTL.avail=3733)
[17:49:07] Chunk 46 transmitted (0.00s queue-to-wire, CTL.avail=3739)
[17:49:08] Chunk 47 transmitted (0.00s queue-to-wire, CTL.avail=3735)
[17:49:09] Chunk 48 transmitted (0.00s queue-to-wire, CTL.avail=3734)
[17:49:10] Chunk 49 transmitted (0.00s queue-to-wire, CTL.avail=3736)
[17:49:11] Sending chunk 50/551 to Voxle (1 records, 315->219 bytes, 69% of raw, CTL.avail=3736, CTLq=0/0/0, gap=1.01s)
[17:49:11] Chunk 50 transmitted (0.00s queue-to-wire, CTL.avail=3741)
[17:49:12] ACK from Voxle for chunk 50/551, 0.4s RTT, wire-to-ACK=0.40s
```
