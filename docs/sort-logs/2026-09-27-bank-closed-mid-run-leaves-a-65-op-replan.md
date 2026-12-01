# 2026-09-27: a run stopped by the bank closing after 19 of 84 ops leaves a 65-op replan reading frag=2 extra=6

One bags-on run on v0.41.10. The bank window closed 18.7 seconds in, with 19
ops issued and 65 remaining, and nothing ran after it: the plan was still 65
ops when it was last printed, 47 minutes later. Session 3 of the capture, read
by index from a copy of the saved store on 2026-11-30.

## What was run

| | Run 1 |
|---|---|
| Started | 04:48:54 |
| Bags | on |
| Planned | 84 ops |
| Ended | aborted (bank closed) |
| Probe | GetCursorInfo [item:16] |

Addon version 0.41.10, session 3 of the capture.

## The figures

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[04:48:38] Sort plan: 8.9ms, 28 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) bags:3/77(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=3) unviewable:none [T1:91 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:48:38]   phases: P0 merge=0(free=0,cross=0) P1a assign=6 P1b spill=3(top=3,r=0,l=0,fe=0,unp=0) P2 pivot=6(abort=0,stranded=0) P3 sweep=0 P4 pack=13(cross=2)
[04:48:38]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:48:38]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:48:44] Sort plan: 7.4ms, 84 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:3/77(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=3) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:48:44]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=3(top=3,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:48:44]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:48:44]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:48:46] Sort plan: 8.2ms, 84 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:3/77(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=3) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:48:46]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=3(top=3,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:48:46]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:48:46]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
```

### Run 1

```
[04:48:54] Sort: starting execution of 84 ops, cadence 1.0s (ping home 76ms / world 77ms) bags=on
[04:49:13] Sort: aborted (bank closed) in 18.7s - 1 passes, 19 ops issued, 65 remaining, avg 0.99s/op (cursorStuck=0 stalls=0 flushes=1)
[04:49:13] Sort bags: 3 deposit(s) issued, 0 skipped, still in bags: unknown (no replan)
[04:49:13] Sort lift probe: GetCursorInfo [item:16], CursorHasItem true=0 false=16
[04:49:13] Sort hitch summary: 1 hitches, max 266ms [<=500ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[04:49:13] Sort plan: 8.3ms, 81 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/74(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:49:13]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:49:13]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:49:13]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:49:21] Sort plan: 8.4ms, 81 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/74(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:49:21]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:49:21]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:49:21]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:49:23] Sort plan: 10.1ms, 81 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/74(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:49:23]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:49:23]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:49:23]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:49:23] Sort plan: 8.5ms, 81 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/74(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:89 T2:96 T3:94 T4:95 T5:92 T6:98 T7:77]
[04:49:23]   phases: P0 merge=0(free=0,cross=0) P1a assign=8 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=73(cross=4)
[04:49:23]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:49:23]   overflow: items=54 frag=0 partials=51 extra=0 unknown=0
[04:49:28] Sort plan: 8.8ms, 65 ops, 0 deficits, 0 unplaced (input: 647 slots / 7 tabs, locked=0) bags:0/74(stay=0,ignored=24,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:77]
[04:49:28]   phases: P0 merge=6(free=2,cross=1) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=59(cross=5)
[04:49:28]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[04:49:28]   overflow: items=54 frag=2 partials=57 extra=6 unknown=0
[04:49:28]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x16
[05:36:08] Sort plan: 8.3ms, 65 ops, 0 deficits, 0 unplaced (input: 647 slots / 7 tabs, locked=0) bags:0/77(stay=0,ignored=27,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:77]
[05:36:08]   phases: P0 merge=6(free=2,cross=1) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=59(cross=5)
[05:36:08]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[05:36:08]   overflow: items=54 frag=2 partials=57 extra=6 unknown=0
[05:36:08]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x16
[05:36:09] Sort plan: 9.1ms, 65 ops, 0 deficits, 0 unplaced (input: 647 slots / 7 tabs, locked=0) bags:0/77(stay=0,ignored=27,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:77]
[05:36:09]   phases: P0 merge=6(free=2,cross=1) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=59(cross=5)
[05:36:09]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[05:36:09]   overflow: items=54 frag=2 partials=57 extra=6 unknown=0
[05:36:09]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x16
[05:36:13] Sort plan: 11.4ms, 65 ops, 0 deficits, 0 unplaced (input: 647 slots / 7 tabs, locked=0) bags:0/77(stay=0,ignored=27,bound=50,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:77]
[05:36:13]   phases: P0 merge=6(free=2,cross=1) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=59(cross=5)
[05:36:13]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[05:36:13]   overflow: items=54 frag=2 partials=57 extra=6 unknown=0
[05:36:13]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x16
```

| Measure | Value |
|---|---|
| Plan lines emitted | 11 |
| Of those reading `0 unplaced` | 11 |
| `phases` lines emitted | 11 |
| Of those reading `abort=0` | 11 |
| Distinct plan signatures | 5 |
| `P2 pivot` values seen | 0 (x10), 6 (x1) |

## What this accounts for

- **The run's ops.** 84 planned, 19 issued, 65 remaining, none refused. The
  probe's 16 bank lifts are the 19 issued less the 3 bag deposits.
- **The plan before the run.** Three previews in eight seconds: 28 ops, then
  84 and 84. Between the first and the second, `T1` went from 91 to 89
  occupied slots and the total from 643 to 641. `P1a assign` went from 6 to 8,
  `P2 pivot` from 6 to 0, and `P4 pack` from 13 to 73.
- **The plans after it.** Four plans from 04:49:13 to 04:49:23 read 81 ops on
  the pre-run slot counts (641 slots, `T6:98`), with `bags:0/74` in place of
  `bags:3/77`, so the three deposits had left the bags. The plan at 04:49:28
  is the first to show the run's bank ops: 647 slots, `T1:91 T2:98 T3:98
  T6:96`, 65 ops, and `overflow: items=54 frag=2 partials=57 extra=6` with
  Gateway Control Shard and Auto-Hammer on the split line.
- **The end of the session.** Three more previews at 05:36 read the same 65
  ops and the same overflow line.

## The limit worth stating

One aborted run and no completed one. Nothing here says what the 65-op plan
would have taken to run, and the session ends with the bank mid-plan. An
aborted run prints `still in bags: unknown (no replan)`, so the three deposits
are known to have landed only from the next plan's `bags:0/74`.

## For the reader of the next capture

- The first plans printed after an aborted run can carry the pre-run slot
  counts, as four did here. Read the `input:` slot count: the plan to compare
  against is the first one where it has moved.
- A two-slot change in a display tab moved the pack from 13 moves to 73. The
  plan line before a run is worth quoting whenever it differs from the one the
  run started from.
