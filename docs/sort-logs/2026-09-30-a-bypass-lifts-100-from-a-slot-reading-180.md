# 2026-09-30: two bags-on runs converge to frag=0 extra=0, and one bypass lifts 100 from a slot the client read as 180

Two runs on v0.41.17. The first took three passes and 265 ops. The second
started five minutes after the first ended and took one pass and 30 ops, 11 of
them deposits. Fourteen stale-source bypasses fired in the first run, and one
of them carried a read that disagreed with the plan by something other than
zero, which the 2026-09-20 record had not seen. Session 4 of the capture, read
by index from a copy of the saved store on 2026-11-30.

## What was run

| | Run 1 | Run 2 |
|---|---|---|
| Started | 21:45:55 | 21:55:42 |
| Bags | on | on |
| Planned | 205 ops | 30 ops |
| Ended | complete, 3 passes, 0 remaining | complete, 1 passes, 0 remaining |
| Probe | GetCursorInfo [item:264 none:1] | GetCursorInfo [item:19] |

Addon version 0.41.17, session 4 of the capture.

## The figures

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:45:32] Sort plan: 21.5ms, 266 ops, 1 deficits, 0 unplaced (input: 569 slots / 7 tabs, locked=0) bags:1/83(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=1) unviewable:none [T1:85 T2:87 T3:79 T4:79 T5:62 T6:95 T7:82]
[21:45:32]   phases: P0 merge=6(free=2,cross=1) P1a assign=140 P1b spill=1(top=0,r=1,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=119(cross=25)
[21:45:32]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:45:32]   overflow: items=58 frag=3 partials=57 extra=6 unknown=0
[21:45:32]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x15, Slitherscale Girdle (it:271436) T7x2
[21:45:49] Sort plan: 15.8ms, 205 ops, 1 deficits, 0 unplaced (input: 564 slots / 7 tabs, locked=0) bags:1/83(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=1) unviewable:none [T1:85 T2:87 T3:79 T4:79 T5:62 T6:95 T7:77]
[21:45:49]   phases: P0 merge=6(free=2,cross=1) P1a assign=81 P1b spill=1(top=0,r=1,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=117(cross=25)
[21:45:49]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:45:49]   overflow: items=54 frag=2 partials=57 extra=6 unknown=0
[21:45:49]   overflow split: Gateway Control Shard (it:188152) T6x15, Auto-Hammer (it:132514) T6x15
```

### Run 1

```
[21:45:55] Sort: starting execution of 205 ops, cadence 1.0s (ping home 78ms / world 76ms) bags=on
[21:49:32] Sort plan: 9.8ms, 59 ops, 1 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:90 T6:93 T7:76]
[21:49:32]   phases: P0 merge=21(free=4,cross=0) P1a assign=1 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=37(cross=6)
[21:49:32]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:49:32]   overflow: items=54 frag=5 partials=73 extra=21 unknown=0
[21:49:32]   overflow split: Auto-Hammer (it:132514) T6x13 T7x1, Gateway Control Shard (it:188152) T6x14 T7x1, Potion of Recklessness (it:241289) T6x11 T7x1, Lightfused Mana Potion (it:241301) T6x7 T7x1, Concentrated Silvermoon Health Potion (it:271883) T7x19
[21:49:32] Sort: pass 1 left 59 move(s); re-running
[21:50:41] Sort plan: 6.9ms, 2 ops, 1 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:97 T7:67]
[21:50:41]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=1)
[21:50:41]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:50:41]   overflow: items=53 frag=2 partials=51 extra=0 unknown=0
[21:50:41]   overflow split: Gateway Control Shard (it:188152) T6x14 T7x1, Thalassian Phoenix Oil (it:243733) T6x16 T7x25
[21:50:41] Sort: pass 2 left 2 move(s); re-running
[21:50:51] Sort plan: 7.8ms, 0 ops, 1 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:50:51]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:50:51]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:50:51]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:50:51] Sort: complete in 297.4s - 3 passes, 265 ops issued, 0 remaining, avg 1.12s/op (cursorStuck=0 stalls=0 flushes=17 stalesrc=14 skipped=1) [lift-failed:1]
[21:50:51] Sort bags: 1 deposit(s) issued, 0 skipped, still in bags: 0
[21:50:51] Sort lift probe: GetCursorInfo [item:264 none:1], CursorHasItem true=0 false=265
[21:50:51] Sort hitch summary: 6 hitches, max 2934ms [<=150ms:2 <=250ms:3 >1000ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:50:56] Sort plan: 8.6ms, 0 ops, 1 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:50:56]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:50:56]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:50:56]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:55:29] Sort plan: 10.6ms, 30 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:9/90(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=1,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:55:29]   phases: P0 merge=0(free=0,cross=0) P1a assign=1 P1b spill=10(top=7,r=1,l=0,fe=2,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=18(cross=0)
[21:55:29]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:55:29]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:55:33] Sort plan: 15.0ms, 30 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:9/90(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=1,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:55:33]   phases: P0 merge=0(free=0,cross=0) P1a assign=1 P1b spill=10(top=7,r=1,l=0,fe=2,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=18(cross=0)
[21:55:33]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:55:33]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:55:39] Sort plan: 9.2ms, 30 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:9/90(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=1,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:55:39]   phases: P0 merge=0(free=0,cross=0) P1a assign=1 P1b spill=10(top=7,r=1,l=0,fe=2,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=18(cross=0)
[21:55:39]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:55:39]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:55:41] Sort plan: 11.5ms, 30 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:9/90(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=1,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:91 T6:98 T7:66]
[21:55:41]   phases: P0 merge=0(free=0,cross=0) P1a assign=1 P1b spill=10(top=7,r=1,l=0,fe=2,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=18(cross=0)
[21:55:41]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:55:41]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
```

### Run 2

```
[21:55:42] Sort: starting execution of 30 ops, cadence 1.0s (ping home 78ms / world 76ms) bags=on
[21:56:21] Sort plan: 6.3ms, 0 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/81(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[21:56:21]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:56:21]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:56:21]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[21:56:21] Sort: complete in 38.6s - 1 passes, 30 ops issued, 0 remaining, avg 1.29s/op (cursorStuck=0 stalls=0 flushes=2)
[21:56:21] Sort bags: 11 deposit(s) issued, 0 skipped, still in bags: 0
[21:56:21] Sort lift probe: GetCursorInfo [item:19], CursorHasItem true=0 false=19
[21:56:21] Sort hitch summary: 0 hitches, max 0ms
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:56:26] Sort plan: 9.5ms, 0 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/81(stay=0,ignored=26,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[21:56:26]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:56:26]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:56:26]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[21:57:18] Sort plan: 14.1ms, 0 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[21:57:18]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:18]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:57:18]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
[21:57:20] Sort plan: 29.3ms, 0 ops, 0 deficits, 0 unplaced (input: 641 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:69]
[21:57:20]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:20]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:57:20]   overflow: items=54 frag=0 partials=52 extra=0 unknown=0
```

| Measure | Value |
|---|---|
| Plan lines emitted | 14 |
| Of those reading `0 unplaced` | 14 |
| `phases` lines emitted | 14 |
| Of those reading `abort=0` | 14 |
| Distinct plan signatures | 9 |
| `P2 pivot` values seen | 0 (x10), 1 (x4) |

### The stale-source bypasses

All fourteen are in run 1.

| Bypasses | The slot read | The plan lifted | Outcome |
|---|---|---|---|
| 9 | 180 | 20 as a split | taken |
| 2 | 180 | 180 as a move | taken |
| 1 | 20 | 20 as a move | taken |
| 1 | 180 | 100 as a move | taken, not refused |
| 1 | 0 | 19 as a move | `lift-failed` |

The nine splits sourced from five slots. The two lines whose read was not what
the lift took, each with the line that followed it:

```
[21:47:28] Sort op 92/205: stale source T6/25 (written this pass, viewing T5) reads 0, lifting 19 per plan as move
[21:47:28] [WARN] Sort op 92/205 skipped: T6/25 lift-failed, wanted 19 x Auto-Hammer (it:132514)
[21:48:20] Sort op 143/205: stale source T6/86 (written this pass, viewing T5) reads 180, lifting 100 per plan as move
[21:48:21] Sort op 144/205: move T6/88->T6/83 Light's Potential (it:241309) x1 (viewed T5)
```

## What this accounts for

- **Run 1's ops.** 205 planned and 1 refused, so 204 issued in pass 1, then 59
  in pass 2 and 2 in pass 3: 265 on the summary. The probe's 265 bank lifts
  (264 with an item, 1 with none) are the 265 issued less the 1 bag deposit,
  plus the refused lift, which reached the probe with nothing on the cursor.
- **The overflow figures.** Run 1's replans read `frag=5 extra=21`, then
  `frag=2 extra=0`, then `frag=0 partials=51 extra=0`. Run 2 ends on
  `frag=0 partials=52 extra=0`.
- **The deficit.** Run 1's three replans each read `1 deficits`. Run 2's
  final plan reads `0 deficits` after its 11 deposits.
- **#191 (v0.39.16).** Op 143/205 moved from `T6/86` with `T5` on screen. The
  client read 180 and the plan lifted 100. The op was not refused, and the run
  converged two passes later. A pre-check on that read would have split 100
  out of a slot it believed held 180.
- **The zero read.** Op 92/205 at `T6/25` read 0 and failed at the cursor
  guard, the same shape as both refusals in the 2026-09-20 record.
- **One long hitch.** Run 1's hitch summary reads `max 2934ms`, one frame gap
  over a second, in a run of 297 seconds.

## The limit worth stating

The lift at op 143 put something on the cursor and the run converged. What the
slot held at that moment is not readable from this side, so the capture shows
a stale read and a lift that worked, not which of the two numbers was true.
`stalesrc=14` on the summary says nothing about that either: nine of the
fourteen are splits from a 180 stack, where a read at or above the count is
agreement.

## For the reader of the next capture

- For a split, a read at or above the count agrees with the plan. The
  mechanism is doing work only on a move whose read differs from its count, or
  on a split whose read is below it. Count those lines, not `stalesrc=`.
- A read of 0 that then fails at the guard is the plan being wrong about its
  own write, as before.
