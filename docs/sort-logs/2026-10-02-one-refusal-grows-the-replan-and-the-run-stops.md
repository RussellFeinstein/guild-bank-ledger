# 2026-10-02: one refused lift grows the replan from 20 ops to 29, and the run ends "complete" with 29 remaining

Two bags-on runs on v0.41.24, ten seconds apart. The first issued 19 of its 20
ops, its last op failed at the cursor guard, and the replan came back at 29
ops, more than the pass had planned, so the run ended there. The second run
cleared the 29 in two passes. Session 7 of the capture, read by index from a
copy of the saved store on 2026-11-30.

## What was run

| | Run 1 | Run 2 |
|---|---|---|
| Started | 00:48:57 | 00:49:36 |
| Bags | on | on |
| Planned | 20 ops | 29 ops |
| Ended | complete, 1 passes, 29 remaining | complete, 2 passes, 0 remaining |
| Probe | GetCursorInfo [item:19 none:1] | GetCursorInfo [item:30] |

Addon version 0.41.24, session 7 of the capture.

## The figures

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[00:48:44] Sort plan: 15.4ms, 80 ops, 0 deficits, 0 unplaced (input: 624 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:88 T2:93 T3:97 T4:90 T5:89 T6:98 T7:69]
[00:48:44]   phases: P0 merge=0(free=0,cross=0) P1a assign=77 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=0)
[00:48:44]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:48:44]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[00:48:48] Sort plan: 13.9ms, 80 ops, 0 deficits, 0 unplaced (input: 624 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:88 T2:93 T3:97 T4:90 T5:89 T6:98 T7:69]
[00:48:48]   phases: P0 merge=0(free=0,cross=0) P1a assign=77 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=0)
[00:48:48]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:48:48]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[00:48:56] Sort plan: 9.9ms, 20 ops, 0 deficits, 0 unplaced (input: 624 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:88 T2:93 T3:97 T4:90 T5:89 T6:98 T7:69]
[00:48:56]   phases: P0 merge=0(free=0,cross=0) P1a assign=17 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=0)
[00:48:56]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:48:56]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
```

### Run 1

```
[00:48:57] Sort: starting execution of 20 ops, cadence 1.0s (ping home 77ms / world 69ms) bags=on
[00:49:26] Sort plan: 7.3ms, 29 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[00:49:26]   phases: P0 merge=2(free=1,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=27(cross=1)
[00:49:26]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:49:26]   overflow: items=54 frag=0 partials=54 extra=2 unknown=0
[00:49:26] Sort: complete in 28.8s - 1 passes, 19 ops issued, 29 remaining, avg 1.51s/op (cursorStuck=0 stalls=0 flushes=1 stalesrc=1 skipped=1) [lift-failed:1]
[00:49:26] Sort bags: 0 deposit(s) issued, 0 skipped, still in bags: 0
[00:49:26] Sort lift probe: GetCursorInfo [item:19 none:1], CursorHasItem true=0 false=20
[00:49:26] Sort hitch summary: 0 hitches, max 0ms
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[00:49:31] Sort plan: 8.6ms, 29 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[00:49:31]   phases: P0 merge=2(free=1,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=27(cross=1)
[00:49:31]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:49:31]   overflow: items=54 frag=0 partials=54 extra=2 unknown=0
[00:49:31] Sort plan: 6.8ms, 29 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[00:49:31]   phases: P0 merge=2(free=1,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=27(cross=1)
[00:49:31]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:49:31]   overflow: items=54 frag=0 partials=54 extra=2 unknown=0
```

### Run 2

```
[00:49:36] Sort: starting execution of 29 ops, cadence 1.0s (ping home 77ms / world 68ms) bags=on
[00:50:14] Sort plan: 9.6ms, 1 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:68]
[00:50:14]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=1(cross=0)
[00:50:14]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:50:14]   overflow: items=54 frag=1 partials=52 extra=0 unknown=0
[00:50:14]   overflow split: Thalassian Phoenix Oil (it:243733) T6x17 T7x24
[00:50:14] Sort: pass 1 left 1 move(s); re-running
[00:50:24] Sort plan: 8.7ms, 0 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:68]
[00:50:24]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[00:50:24]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:50:24]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[00:50:24] Sort: complete in 47.7s - 2 passes, 30 ops issued, 0 remaining, avg 1.59s/op (cursorStuck=0 stalls=0 flushes=2)
[00:50:24] Sort bags: 0 deposit(s) issued, 0 skipped, still in bags: 0
[00:50:24] Sort lift probe: GetCursorInfo [item:30], CursorHasItem true=0 false=30
[00:50:24] Sort hitch summary: 1 hitches, max 143ms [<=150ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[00:50:29] Sort plan: 30.4ms, 0 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:68]
[00:50:29]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[00:50:29]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:50:29]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[00:50:29] Sort plan: 28.6ms, 0 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:68]
[00:50:29]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[00:50:29]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:50:29]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[00:54:24] Sort plan: 7.4ms, 0 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:68]
[00:54:24]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[00:54:24]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[00:54:24]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
```

| Measure | Value |
|---|---|
| Plan lines emitted | 11 |
| Of those reading `0 unplaced` | 11 |
| `phases` lines emitted | 11 |
| Of those reading `abort=0` | 11 |
| Distinct plan signatures | 7 |
| `P2 pivot` values seen | 0 (x8), 1 (x3) |

### The refused op

The session's one stale-source bypass, with the line that followed it:

```
[00:49:17] Sort op 20/20: stale source T7/70 (written this pass, viewing T6) reads 0, lifting 180 per plan as move
[00:49:17] [WARN] Sort op 20/20 skipped: T7/70 lift-failed, wanted 180 x Concentrated Silvermoon Health Potion (it:271883)
```

## What this accounts for

- **Run 1's ops.** 20 planned, 19 issued, 1 refused. The probe's 20 bank lifts
  are the 19 issued plus the refused lift, which reached the probe with
  nothing on the cursor.
- **Why it stopped.** The replan after pass 1 reads 29 ops against the 20 that
  pass planned. The executor ends a run whose replan is not smaller than the
  pass before it, and the summary reads `complete` with `29 remaining`.
- **The replan.** `P0 merge=2(free=1,cross=0)` and `P4 pack=27(cross=1)`, with
  `overflow: items=54 frag=0 partials=54 extra=2`.
- **Run 2.** 29 planned and issued in pass 1, then 1 in pass 2: 30 on the
  summary, ending on `frag=0 partials=52 extra=0`.
- **#191 (v0.39.16).** One bypass, and its read was 0: `T7/70` with `T6` on
  screen, wanted 180. It failed at the guard.

## The limit worth stating

The capture does not say why `T7/70` held nothing when the plan expected 180
there, and one run is one sighting of a replan growing after a single refusal.

## For the reader of the next capture

- `complete` with a non-zero `remaining` is the non-decreasing stop, not
  convergence. Read `remaining`, not the word.
- When a run stops that way, quote the replan's `phases:` line beside the plan
  the pass started from: the difference is what the refusal displaced.
