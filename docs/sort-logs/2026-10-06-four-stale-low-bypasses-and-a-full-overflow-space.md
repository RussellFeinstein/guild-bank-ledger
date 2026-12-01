# 2026-10-06: four stale-low reads are lifted per plan and none is refused, and a full overflow space strands a 77-move pack

Eleven runs in 42 minutes on v0.43.2, six with bags on and then five with bags
off. Six completed and five were cancelled by hand. Two things in it had not
been seen in a capture: a stale-source bypass whose read was lower than the
plan's count and whose lift worked, four times, and the overflow space full
with bag stacks still arriving. Session 9 of the capture, read by index from a
copy of the saved store on 2026-11-30. The bank-log, restock and sync lines of
the same session are in
`docs/sync-logs/2026-10-06-resent-bucket-early-opens-and-system-overflow.md`.

## What was run

| | Run 1 | Run 2 | Run 3 | Run 4 | Run 5 | Run 6 | Run 7 | Run 8 | Run 9 | Run 10 | Run 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Started | 21:05:40 | 21:06:06 | 21:16:32 | 21:26:03 | 21:26:53 | 21:36:16 | 21:37:20 | 21:38:36 | 21:42:15 | 21:45:00 | 21:47:05 |
| Bags | on | on | on | on | on | on | off | off | off | off | off |
| Planned | 132 ops | 119 ops | 188 ops | 38 ops | 25 ops | 65 ops | 77 ops | 63 ops | 52 ops | 31 ops | 7 ops |
| Ended | aborted (cancelled) | complete, 4 passes, 0 remaining | complete, 3 passes, 0 remaining | aborted (cancelled) | complete, 1 passes, 0 remaining | aborted (cancelled) | aborted (cancelled) | complete, 2 passes, 0 remaining | complete, 2 passes, 0 remaining | aborted (cancelled) | complete, 1 passes, 0 remaining |
| Probe | GetCursorInfo [item:13] | GetCursorInfo [item:168 none:1] | GetCursorInfo [item:150 none:1] | - | - | - | GetCursorInfo [item:58] | GetCursorInfo [item:64] | GetCursorInfo [item:55] | GetCursorInfo [item:4] | GetCursorInfo [item:7] |

Addon version 0.43.2, session 9 of the capture.

## The figures

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:05:33] Sort plan: 15.9ms, 132 ops, 2 deficits, 0 unplaced (input: 570 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:52 T2:93 T3:89 T4:95 T5:76 T6:98 T7:67]
[21:05:33]   phases: P0 merge=0(free=0,cross=0) P1a assign=82 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=48(cross=13)
[21:05:33]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:05:33]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
```

### Run 1

```
[21:05:40] Sort: starting execution of 132 ops, cadence 1.0s (ping home 77ms / world 78ms) bags=on
[21:05:53] Sort: aborted (cancelled) in 12.7s - 1 passes, 13 ops issued, 119 remaining, avg 0.98s/op (cursorStuck=0 stalls=0 flushes=0)
[21:05:53] Sort bags: 0 deposit(s) issued, 0 skipped, still in bags: unknown (no replan)
[21:05:53] Sort lift probe: GetCursorInfo [item:13], CursorHasItem true=0 false=13
[21:05:53] Sort hitch summary: 1 hitches, max 822ms [<=1000ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:05:58] Sort plan: 45.0ms, 132 ops, 2 deficits, 0 unplaced (input: 570 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:52 T2:93 T3:89 T4:95 T5:76 T6:98 T7:67]
[21:05:58]   phases: P0 merge=0(free=0,cross=0) P1a assign=82 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=48(cross=13)
[21:05:58]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:05:58]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:06:00] Sort plan: 28.3ms, 119 ops, 1 deficits, 0 unplaced (input: 577 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:59 T2:93 T3:89 T4:95 T5:76 T6:98 T7:67]
[21:06:00]   phases: P0 merge=5(free=2,cross=0) P1a assign=60 P1b spill=3(top=1,r=2,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=49(cross=13)
[21:06:00]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:06:00]   overflow: items=53 frag=0 partials=58 extra=6 unknown=0
[21:06:05] Sort plan: 40.4ms, 119 ops, 1 deficits, 0 unplaced (input: 577 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:59 T2:93 T3:89 T4:95 T5:76 T6:98 T7:67]
[21:06:05]   phases: P0 merge=5(free=2,cross=0) P1a assign=60 P1b spill=3(top=1,r=2,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=49(cross=13)
[21:06:05]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:06:05]   overflow: items=53 frag=0 partials=58 extra=6 unknown=0
```

### Run 2

```
[21:06:06] Sort: starting execution of 119 ops, cadence 1.0s (ping home 77ms / world 78ms) bags=on
[21:08:15] Sort plan: 6.4ms, 47 ops, 1 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:66]
[21:08:15]   phases: P0 merge=11(free=3,cross=4) P1a assign=0 P1b spill=2(top=1,r=1,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=33(cross=1)
[21:08:15]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:08:15]   overflow: items=52 frag=2 partials=62 extra=11 unknown=0
[21:08:15]   overflow split: Thalassian Phoenix Oil (it:243733) T6x20 T7x21, Potion of Recklessness (it:241289) T6x11 T7x1
[21:08:15] Sort: pass 1 left 47 move(s); re-running
[21:09:11] Sort plan: 7.1ms, 3 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:09:11]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=0)
[21:09:11]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:09:11]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:09:11] Sort: pass 2 left 3 move(s); re-running
[21:09:23] Sort plan: 16.8ms, 1 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:97 T7:65]
[21:09:23]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=1(cross=1)
[21:09:23]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:09:23]   overflow: items=52 frag=1 partials=51 extra=0 unknown=0
[21:09:23]   overflow split: Inky Black Potion (it:124640) T6x7 T7x1
[21:09:23] Sort: pass 3 left 1 move(s); re-running
[21:09:32] Sort plan: 6.9ms, 0 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:09:32]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:09:32]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:09:32]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:09:32] Sort: complete in 206.2s - 4 passes, 168 ops issued, 0 remaining, avg 1.23s/op (cursorStuck=0 stalls=0 flushes=11 stalesrc=3 skipped=2) [empty:1 lift-failed:1]
[21:09:32] Sort bags: 0 deposit(s) issued, 0 skipped, still in bags: 0
[21:09:32] Sort lift probe: GetCursorInfo [item:168 none:1], CursorHasItem true=0 false=169
[21:09:32] Sort hitch summary: 3 hitches, max 657ms [<=1000ms:1 <=150ms:2]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:09:37] Sort plan: 6.5ms, 0 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:09:37]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:09:37]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:09:37]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:10:37] Sort plan: 11.6ms, 0 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:10:37]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:10:37]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:10:37]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:12:06] Sort plan: 5.9ms, 0 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:12:06]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:12:06]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:12:06]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:12:09] Sort plan: 6.1ms, 0 ops, 1 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:12:09]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:12:09]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:12:09]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:16:15] Sort plan: 38.1ms, 188 ops, 0 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:64/148(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=3,spillops=70) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:16:15]   phases: P0 merge=0(free=0,cross=0) P1a assign=3 P1b spill=70(top=40,r=28,l=0,fe=2,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=113(cross=38)
[21:16:15]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:16:15]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
[21:16:29] Sort plan: 31.8ms, 188 ops, 0 deficits, 0 unplaced (input: 634 slots / 7 tabs, locked=0) bags:64/148(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=3,spillops=70) unviewable:none [T1:91 T2:96 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:16:29]   phases: P0 merge=0(free=0,cross=0) P1a assign=3 P1b spill=70(top=40,r=28,l=0,fe=2,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=113(cross=38)
[21:16:29]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:16:29]   overflow: items=52 frag=0 partials=51 extra=0 unknown=0
```

### Run 3

```
[21:16:32] Sort: starting execution of 188 ops, cadence 1.0s (ping home 77ms / world 79ms) bags=on
[21:19:52] Sort plan: 7.4ms, 40 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:3/87(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=6) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:95]
[21:19:52]   phases: P0 merge=3(free=3,cross=1) P1a assign=0 P1b spill=6(top=3,r=3,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=31(cross=2)
[21:19:52]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:19:52]   overflow: items=53 frag=2 partials=55 extra=3 unknown=0
[21:19:52]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x2, Thalassian Phoenix Oil (it:243733) T7x38
[21:19:52] Sort: pass 1 left 40 move(s); re-running
[21:20:41] Sort plan: 7.1ms, 5 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:1/85(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=2) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:94]
[21:20:41]   phases: P0 merge=1(free=1,cross=1) P1a assign=0 P1b spill=2(top=1,r=1,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=1)
[21:20:41]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:20:41]   overflow: items=53 frag=1 partials=53 extra=1 unknown=0
[21:20:41]   overflow split: Potion of Recklessness (it:241289) T6x20 T7x1
[21:20:41] Sort: pass 2 left 5 move(s); re-running
[21:20:55] Sort plan: 7.4ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:20:55]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:20:55]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:20:55]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:20:55] Sort: complete in 263.0s - 3 passes, 231 ops issued, 0 remaining, avg 1.14s/op (cursorStuck=0 stalls=0 flushes=15 stalesrc=33 skipped=2) [empty:1 lift-failed:1]
[21:20:55] Sort bags: 81 deposit(s) issued, 0 skipped, still in bags: 0
[21:20:55] Sort lift probe: GetCursorInfo [item:150 none:1], CursorHasItem true=0 false=151
[21:20:55] Sort hitch summary: 4 hitches, max 2159ms [<=150ms:3 >1000ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:23:41] Sort plan: 17.6ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:23:41]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:23:41]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:23:41]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:23:49] Sort plan: 14.1ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:23:49]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:23:49]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:23:49]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:23:51] Sort plan: 10.1ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:23:51]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:23:51]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:23:51]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:13] Sort plan: 11.4ms, 9 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:3/87(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=5) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:13]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=5(top=2,r=2,l=0,fe=1,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=3(cross=0)
[21:24:13]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:13]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:17] Sort plan: 6.7ms, 7 ops, 0 deficits, 3 unplaced (input: 665 slots / 7 tabs, locked=0) bags:5/89(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=7) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:17]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=7(top=2,r=4,l=0,fe=1,unp=0) P2 pivot=0(abort=1,stranded=3) P3 sweep=0 P4 pack=3(cross=0)
[21:24:17]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:17]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:24] Sort plan: 7.2ms, 7 ops, 0 deficits, 3 unplaced (input: 665 slots / 7 tabs, locked=0) bags:6/90(stay=1,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=7) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:24]   bags stay: Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full)
[21:24:24]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=7(top=2,r=4,l=0,fe=1,unp=1) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:24]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:24]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:28] Sort plan: 6.9ms, 8 ops, 0 deficits, 9 unplaced (input: 665 slots / 7 tabs, locked=0) bags:12/96(stay=7,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=8) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:28]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full)
[21:24:28]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=8(top=3,r=4,l=0,fe=1,unp=7) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:28]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:28]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:31] Sort plan: 6.7ms, 8 ops, 0 deficits, 11 unplaced (input: 665 slots / 7 tabs, locked=0) bags:14/98(stay=9,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=8) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:31]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x19 at Bag3/5 (overflow-full)
[21:24:31]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=8(top=3,r=4,l=0,fe=1,unp=9) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:31]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:31]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:35] Sort plan: 7.6ms, 8 ops, 0 deficits, 17 unplaced (input: 665 slots / 7 tabs, locked=0) bags:20/104(stay=15,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=8) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:35]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 5 more
[21:24:35]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=8(top=3,r=4,l=0,fe=1,unp=15) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:35]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:35]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:42] Sort plan: 7.3ms, 9 ops, 0 deficits, 17 unplaced (input: 665 slots / 7 tabs, locked=0) bags:21/105(stay=15,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=9) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:42]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 5 more
[21:24:42]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=9(top=4,r=4,l=0,fe=1,unp=15) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:42]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:42]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:45] Sort plan: 8.5ms, 9 ops, 0 deficits, 23 unplaced (input: 665 slots / 7 tabs, locked=0) bags:26/110(stay=21,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=9) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:45]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 11 more
[21:24:45]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=9(top=4,r=4,l=0,fe=1,unp=21) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:45]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:45]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:49] Sort plan: 7.5ms, 9 ops, 0 deficits, 28 unplaced (input: 665 slots / 7 tabs, locked=0) bags:31/115(stay=26,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=9) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:49]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 16 more
[21:24:49]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=9(top=4,r=4,l=0,fe=1,unp=26) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:49]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:49]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:52] Sort plan: 8.3ms, 10 ops, 0 deficits, 28 unplaced (input: 665 slots / 7 tabs, locked=0) bags:32/116(stay=26,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:52]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 16 more
[21:24:52]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=10(top=5,r=4,l=0,fe=1,unp=26) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:52]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:52]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:24:56] Sort plan: 8.5ms, 10 ops, 0 deficits, 35 unplaced (input: 665 slots / 7 tabs, locked=0) bags:38/122(stay=33,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:24:56]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 23 more
[21:24:56]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=10(top=5,r=4,l=0,fe=1,unp=33) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:24:56]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:24:56]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:25:48] Sort plan: 9.8ms, 10 ops, 0 deficits, 35 unplaced (input: 665 slots / 7 tabs, locked=0) bags:38/122(stay=33,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=10) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:25:48]   bags stay: Thalassian Phoenix Oil (it:243733) x19 at Bag2/31 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag2/32 (overflow-full), Concentrated Silvermoon Health Potion (it:271883) x120 at Bag2/23 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/1 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/2 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/3 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/4 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/6 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/7 (overflow-full), Thalassian Phoenix Oil (it:243733) x20 at Bag3/8 (overflow-full), and 23 more
[21:25:48]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=10(top=5,r=4,l=0,fe=1,unp=33) P2 pivot=0(abort=1,stranded=2) P3 sweep=0 P4 pack=2(cross=0)
[21:25:48]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:25:48]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:25:56] Sort plan: 8.1ms, 38 ops, 0 deficits, 0 unplaced (input: 627 slots / 7 tabs, locked=0) bags:38/122(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=38) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:62]
[21:25:56]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=38(top=0,r=38,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:25:56]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:25:56]   overflow: items=53 frag=1 partials=48 extra=0 unknown=0
[21:25:56]   overflow split: Potion of Recklessness (it:241289) T6x14
```

### Run 4

```
[21:26:03] Sort: starting execution of 38 ops, cadence 1.0s (ping home 77ms / world 78ms) bags=on
[21:26:16] Sort: aborted (cancelled) in 13.1s - 1 passes, 13 ops issued, 25 remaining, avg 1.01s/op (cursorStuck=0 stalls=0 flushes=0)
[21:26:16] Sort bags: 13 deposit(s) issued, 0 skipped, still in bags: unknown (no replan)
[21:26:16] Sort hitch summary: 0 hitches, max 0ms
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:26:44] Sort plan: 8.2ms, 25 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:25/109(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=25) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:75]
[21:26:44]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=25(top=0,r=25,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:26:44]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:26:44]   overflow: items=53 frag=1 partials=49 extra=0 unknown=0
[21:26:44]   overflow split: Potion of Recklessness (it:241289) T6x14
[21:26:51] Sort plan: 8.8ms, 25 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:25/109(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=25) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:75]
[21:26:51]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=25(top=0,r=25,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:26:51]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:26:51]   overflow: items=53 frag=1 partials=49 extra=0 unknown=0
[21:26:51]   overflow split: Potion of Recklessness (it:241289) T6x14
[21:26:52] Sort plan: 7.1ms, 25 ops, 0 deficits, 0 unplaced (input: 640 slots / 7 tabs, locked=0) bags:25/109(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=25) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:75]
[21:26:52]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=25(top=0,r=25,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:26:52]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:26:52]   overflow: items=53 frag=1 partials=49 extra=0 unknown=0
[21:26:52]   overflow split: Potion of Recklessness (it:241289) T6x14
```

### Run 5

```
[21:26:53] Sort: starting execution of 25 ops, cadence 1.0s (ping home 77ms / world 78ms) bags=on
[21:27:27] Sort plan: 11.6ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:27:27]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:27:27]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:27:27]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:27:27] Sort: complete in 34.1s - 1 passes, 25 ops issued, 0 remaining, avg 1.36s/op (cursorStuck=0 stalls=0 flushes=1)
[21:27:27] Sort bags: 25 deposit(s) issued, 0 skipped, still in bags: 0
[21:27:27] Sort hitch summary: 0 hitches, max 0ms
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:27:32] Sort plan: 9.7ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:27:32]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:27:32]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:27:32]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:27:32] Sort plan: 7.2ms, 0 ops, 0 deficits, 0 unplaced (input: 665 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:93]
[21:27:32]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:27:32]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:27:32]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[21:28:56] Sort plan: 6.7ms, 1 ops, 0 deficits, 0 unplaced (input: 664 slots / 7 tabs, locked=0) bags:1/85(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=1) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:93]
[21:28:56]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=1(top=0,r=1,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:28:56]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:28:56]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:29:21] Sort plan: 9.6ms, 7 ops, 0 deficits, 0 unplaced (input: 663 slots / 7 tabs, locked=0) bags:2/86(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=2) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:93]
[21:29:21]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=2(top=0,r=1,l=0,fe=1,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=4(cross=0)
[21:29:21]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:29:21]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:30:46] Sort plan: 8.4ms, 8 ops, 0 deficits, 83 unplaced (input: 663 slots / 7 tabs, locked=0) bags:13/97(stay=6,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=8) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:93]
[21:30:46]   bags stay: Inky Black Potion (it:124640) x100 at Bag2/23 (overflow-full), Potion of Recklessness (it:241289) x20 at Bag3/1 (overflow-full), Potion of Recklessness (it:241289) x200 at Bag3/2 (overflow-full), Potion of Recklessness (it:241289) x200 at Bag3/3 (overflow-full), Potion of Recklessness (it:241289) x200 at Bag3/4 (overflow-full), Potion of Recklessness (it:241289) x20 at Bag3/5 (overflow-full)
[21:30:46]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=8(top=1,r=5,l=0,fe=2,unp=6) P2 pivot=0(abort=1,stranded=77) P3 sweep=0 P4 pack=77(cross=10)
[21:30:46]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:30:46]   overflow: items=53 frag=0 partials=51 extra=0 unknown=0
[21:35:44] Sort plan: 13.1ms, 65 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:28/112(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=28) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:92 T7:71]
[21:35:44]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=28(top=0,r=15,l=4,fe=9,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:35:44]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:35:44]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:36:06] Sort plan: 10.0ms, 65 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:28/112(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=28) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:92 T7:71]
[21:36:06]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=28(top=0,r=15,l=4,fe=9,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:36:06]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:36:06]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:36:14] Sort plan: 10.5ms, 65 ops, 0 deficits, 0 unplaced (input: 637 slots / 7 tabs, locked=0) bags:28/112(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=28) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:92 T7:71]
[21:36:14]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=28(top=0,r=15,l=4,fe=9,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:36:14]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:36:14]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
```

### Run 6

```
[21:36:16] Sort: starting execution of 65 ops, cadence 1.0s (ping home 76ms / world 79ms) bags=on
[21:36:25] Sort: aborted (cancelled) in 9.1s - 1 passes, 9 ops issued, 56 remaining, avg 1.01s/op (cursorStuck=0 stalls=0 flushes=0)
[21:36:25] Sort bags: 9 deposit(s) issued, 0 skipped, still in bags: unknown (no replan)
[21:36:25] Sort hitch summary: 1 hitches, max 164ms [<=250ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:36:30] Sort plan: 9.9ms, 56 ops, 0 deficits, 0 unplaced (input: 646 slots / 7 tabs, locked=0) bags:19/103(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=19) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:74]
[21:36:30]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=19(top=0,r=14,l=0,fe=5,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:36:30]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:36:30]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:36:30]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:36:30] Sort plan: 9.3ms, 57 ops, 0 deficits, 0 unplaced (input: 646 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:74]
[21:36:30]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=55(cross=4)
[21:36:30]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:36:30]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:36:30]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:37:04] Sort plan: 19.6ms, 57 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) bags:20/104(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=20) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:37:04]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=20(top=0,r=15,l=0,fe=5,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:37:04]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:37:04]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:37:04]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:37:08] Sort plan: 17.2ms, 57 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) bags:20/104(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=20) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:37:08]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=20(top=0,r=15,l=0,fe=5,unp=0) P2 pivot=3(abort=0,stranded=0) P3 sweep=0 P4 pack=34(cross=8)
[21:37:08]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:37:08]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:37:08]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:37:09] Sort plan: 12.9ms, 77 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:37:09]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=75(cross=3)
[21:37:09]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:37:09]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:37:09]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:37:17] Sort plan: 9.1ms, 77 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:37:17]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=75(cross=3)
[21:37:17]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:37:17]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:37:17]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:37:18] Sort plan: 8.8ms, 77 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:37:18]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=75(cross=3)
[21:37:18]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:37:18]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:37:18]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
```

### Run 7

```
[21:37:20] Sort: starting execution of 77 ops, cadence 1.0s (ping home 76ms / world 78ms) bags=off
[21:38:18] Sort: aborted (cancelled) in 58.3s - 1 passes, 58 ops issued, 19 remaining, avg 1.01s/op (cursorStuck=0 stalls=0 flushes=3)
[21:38:18] Sort lift probe: GetCursorInfo [item:58], CursorHasItem true=0 false=58
[21:38:18] Sort hitch summary: 4 hitches, max 394ms [<=150ms:1 <=250ms:1 <=500ms:2]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:38:23] Sort plan: 10.3ms, 77 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:38:23]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=75(cross=3)
[21:38:23]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:38:23]   overflow: items=53 frag=3 partials=47 extra=0 unknown=0
[21:38:23]   overflow split: Potion of Recklessness (it:241289) T6x19 T7x1, Inky Black Potion (it:124640) T6x7 T7x1, Light's Potential (it:241309) T6x14 T7x1
[21:38:25] Sort plan: 6.8ms, 28 ops, 0 deficits, 0 unplaced (input: 645 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:74]
[21:38:25]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=28(cross=5)
[21:38:25]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:38:25]   overflow: items=53 frag=5 partials=47 extra=0 unknown=0
[21:38:25]   overflow split: Concentrated Silvermoon Health Potion (it:271883) T6x1 T7x19, Auto-Hammer (it:132514) T6x13 T7x1, Potion of Recklessness (it:241289) T6x18 T7x2, Thalassian Phoenix Oil (it:243733) T7x28, Light's Potential (it:241309) T6x14 T7x1
[21:38:34] Sort plan: 8.1ms, 63 ops, 0 deficits, 0 unplaced (input: 644 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:96 T7:74]
[21:38:34]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=62(cross=4)
[21:38:34]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:38:34]   overflow: items=53 frag=5 partials=46 extra=0 unknown=0
[21:38:34]   overflow split: Concentrated Silvermoon Health Potion (it:271883) T6x1 T7x19, Auto-Hammer (it:132514) T6x13 T7x1, Potion of Recklessness (it:241289) T6x18 T7x2, Thalassian Phoenix Oil (it:243733) T7x28, Light's Potential (it:241309) T6x14 T7x1
```

### Run 8

```
[21:38:36] Sort: starting execution of 63 ops, cadence 1.0s (ping home 76ms / world 78ms) bags=off
[21:39:49] Sort plan: 6.7ms, 1 ops, 0 deficits, 0 unplaced (input: 644 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:73]
[21:39:49]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=1(cross=1)
[21:39:49]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:39:49]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:39:49] Sort: pass 1 left 1 move(s); re-running
[21:39:59] Sort plan: 6.7ms, 0 ops, 0 deficits, 0 unplaced (input: 644 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:72]
[21:39:59]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:39:59]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:39:59]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:39:59] Sort: complete in 82.5s - 2 passes, 64 ops issued, 0 remaining, avg 1.29s/op (cursorStuck=0 stalls=0 flushes=4)
[21:39:59] Sort lift probe: GetCursorInfo [item:64], CursorHasItem true=0 false=64
[21:39:59] Sort hitch summary: 2 hitches, max 174ms [<=150ms:1 <=250ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:40:04] Sort plan: 8.4ms, 0 ops, 0 deficits, 0 unplaced (input: 644 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:72]
[21:40:04]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:40:04]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:40:04]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:40:04] Sort plan: 6.9ms, 0 ops, 0 deficits, 0 unplaced (input: 644 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:72]
[21:40:04]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:40:04]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:40:04]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:42:06] Sort plan: 10.3ms, 53 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:71]
[21:42:06]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=53(cross=7)
[21:42:06]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:42:06]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:42:14] Sort plan: 14.0ms, 52 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:91 T7:71]
[21:42:14]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=52(cross=7)
[21:42:14]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:42:14]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
```

### Run 9

```
[21:42:15] Sort: starting execution of 52 ops, cadence 1.0s (ping home 76ms / world 78ms) bags=off
[21:43:17] Sort plan: 6.2ms, 3 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:43:17]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=3(cross=0)
[21:43:17]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:43:17]   overflow: items=53 frag=1 partials=46 extra=0 unknown=0
[21:43:17]   overflow split: Concentrated Silvermoon Health Potion (it:271883) T7x20
[21:43:17] Sort: pass 1 left 3 move(s); re-running
[21:43:28] Sort plan: 6.2ms, 0 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:43:28]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:43:28]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:43:28]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:43:28] Sort: complete in 72.8s - 2 passes, 55 ops issued, 0 remaining, avg 1.32s/op (cursorStuck=0 stalls=0 flushes=3)
[21:43:28] Sort lift probe: GetCursorInfo [item:55], CursorHasItem true=0 false=55
[21:43:28] Sort hitch summary: 3 hitches, max 119ms [<=150ms:3]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:44:47] Sort plan: 6.3ms, 0 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:44:47]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:44:47]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:44:47]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:44:49] Sort plan: 6.2ms, 0 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:44:49]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:44:49]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:44:49]   overflow: items=53 frag=0 partials=46 extra=0 unknown=0
[21:44:58] Sort plan: 6.2ms, 31 ops, 0 deficits, 0 unplaced (input: 635 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:64]
[21:44:58]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=31(cross=1)
[21:44:58]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:44:58]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
```

### Run 10

```
[21:45:00] Sort: starting execution of 31 ops, cadence 1.0s (ping home 75ms / world 78ms) bags=off
[21:45:04] Sort: aborted (cancelled) in 4.0s - 1 passes, 4 ops issued, 27 remaining, avg 0.99s/op (cursorStuck=0 stalls=0 flushes=0)
[21:45:04] Sort lift probe: GetCursorInfo [item:4], CursorHasItem true=0 false=4
[21:45:04] Sort hitch summary: 0 hitches, max 0ms
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:45:09] Sort plan: 6.4ms, 31 ops, 0 deficits, 0 unplaced (input: 635 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:64]
[21:45:09]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=31(cross=1)
[21:45:09]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:45:09]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:45:11] Sort plan: 6.4ms, 27 ops, 0 deficits, 0 unplaced (input: 635 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:64]
[21:45:11]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=27(cross=1)
[21:45:11]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:45:11]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:45:48] Sort plan: 7.9ms, 0 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:45:48]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:45:48]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[21:45:48]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:46:55] Sort plan: 6.9ms, 7 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:46:55]   phases: P0 merge=0(free=0,cross=0) P1a assign=7 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:46:55]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:46:55]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:47:03] Sort plan: 7.1ms, 7 ops, 0 deficits, 0 unplaced (input: 636 slots / 7 tabs, locked=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:47:03]   phases: P0 merge=0(free=0,cross=0) P1a assign=7 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:47:03]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:47:03]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
```

### Run 11

```
[21:47:05] Sort: starting execution of 7 ops, cadence 1.0s (ping home 76ms / world 77ms) bags=off
[21:47:20] Sort plan: 7.0ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:47:20]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:47:20]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:47:20]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:47:20] Sort: complete in 15.7s - 1 passes, 7 ops issued, 0 remaining, avg 2.24s/op (cursorStuck=0 stalls=0 flushes=0)
[21:47:20] Sort lift probe: GetCursorInfo [item:7], CursorHasItem true=0 false=7
[21:47:20] Sort hitch summary: 1 hitches, max 144ms [<=150ms:1]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[21:57:00] Sort plan: 7.1ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:00]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:00]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:00]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:03] Sort plan: 47.2ms, 186 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) bags:48/133(stay=0,ignored=30,bound=55,locked=0,nolink=0,fillops=0,spillops=48) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:03]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=48(top=20,r=16,l=0,fe=12,unp=0) P2 pivot=8(abort=0,stranded=0) P3 sweep=0 P4 pack=130(cross=20)
[21:57:03]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:03]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:07] Sort plan: 6.3ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:07]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:07]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:07]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:14] Sort plan: 7.7ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:14]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:14]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:14]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:17] Sort plan: 10.1ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:17]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:17]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:17]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:21] Sort plan: 9.7ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:21]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:21]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:21]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:28] Sort plan: 10.8ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:28]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:28]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:28]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:32] Sort plan: 7.3ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:32]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:32]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:32]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:35] Sort plan: 8.3ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:35]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:35]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:35]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[21:57:39] Sort plan: 6.4ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[21:57:39]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[21:57:39]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[21:57:39]   overflow: items=52 frag=0 partials=45 extra=0 unknown=0
[22:01:02] Sort plan: 7.2ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:01:02]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:01:02]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:01:02]   overflow: items=52 frag=0 partials=44 extra=0 unknown=0
[22:01:06] Sort plan: 7.0ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:01:06]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:01:06]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:01:06]   overflow: items=52 frag=0 partials=42 extra=0 unknown=0
[22:02:53] Sort plan: 7.4ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:02:53]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:02:53]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:02:53]   overflow: items=52 frag=0 partials=42 extra=0 unknown=0
[22:02:54] Sort plan: 5.7ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:02:54]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:02:54]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:02:54]   overflow: items=52 frag=0 partials=42 extra=0 unknown=0
[22:02:54] Sort plan: 6.4ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:02:54]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:02:54]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:02:54]   overflow: items=52 frag=0 partials=42 extra=0 unknown=0
[22:08:40] Sort plan: 12.8ms, 0 ops, 0 deficits, 0 unplaced (input: 643 slots / 7 tabs, locked=0) unviewable:none [T1:98 T2:98 T3:98 T4:95 T5:92 T6:98 T7:64]
[22:08:40]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[22:08:40]   demands: 481 total (pinned=0, ext-R=430, ext-L=0, first-empty=51)
[22:08:40]   overflow: items=52 frag=0 partials=42 extra=0 unknown=0
```

| Measure | Value |
|---|---|
| Plan lines emitted | 88 |
| Of those reading `0 unplaced` | 76 |
| `phases` lines emitted | 88 |
| Of those reading `abort=0` | 76 |
| Distinct plan signatures | 46 |
| `P2 pivot` values seen | 0 (x65), 1 (x5), 2 (x11), 3 (x6), 8 (x1) |

### The stale-source bypasses

Thirty-six lines: 3 in run 2 and 33 in run 3. Thirty-three of them sourced
from `T7` with `T6` on screen.

| Bypasses | The slot read | The plan lifted | Outcome |
|---|---|---|---|
| 30 | the plan's count | the same, as a move | taken |
| 4 | 150, 40, 60 and 79 | 200 as a move | taken, not refused |
| 2 | 0 | 100 and 20 as a move | `lift-failed` |

The six lines whose read was not what the lift took, each with the line that
followed it:

```
[21:08:59] Sort op 45/47: stale source T6/7 (written this pass, viewing T7) reads 0, lifting 100 per plan as move
[21:08:59] [WARN] Sort op 45/47 skipped: T6/7 lift-failed, wanted 100 x Inky Black Potion (it:124640)
[21:09:00] Sort op 46/47: stale source T6/8 (written this pass, viewing T7) reads 150, lifting 200 per plan as move
[21:09:02] Sort op 47/47: move T7/65->T6/8 Inky Black Potion (it:124640) x100 (viewed T7)
[21:18:53] Sort op 139/188: stale source T7/93 (written this pass, viewing T6) reads 40, lifting 200 per plan as move
[21:18:54] Sort op 140/188: move T7/63->T7/93 Concentrated Silvermoon Health Potion (it:271883) x160 (viewed T6)
[21:18:57] Sort op 143/188: stale source T7/69 (written this pass, viewing T6) reads 60, lifting 200 per plan as move
[21:18:58] Sort op 144/188: move T7/39->T7/69 Enchant Weapon - Arcane Mastery (it:244031) x16 (viewed T6)
[21:19:18] Sort op 164/188: stale source T7/68 (written this pass, viewing T6) reads 79, lifting 200 per plan as move
[21:19:19] Sort op 165/188: move T7/38->T7/68 Enchant Weapon - Acuity of the Ren'dorei (it:244029) x16 (viewed T6)
[21:20:02] Sort op 11/40: stale source T6/72 (written this pass, viewing T7) reads 0, lifting 20 per plan as move
[21:20:02] [WARN] Sort op 11/40 skipped: T6/72 lift-failed, wanted 20 x Potion of Recklessness (it:241289)
```

### The overflow space full, 21:24:17 to 21:30:46

Twelve plans in this stretch read something other than `0 unplaced`, all
quoted above. Through the first eleven, `T6` is at 98 of 98 and `T7` at 93.
The `bags:` term's admitted count climbs from 5 to 38 as stacks arrive in the
bags, and `stay=` climbs from 0 to 33, each stack named on a `bags stay:` line
as `overflow-full`. Each of those plans also carries one Phase 2 abort, with 2
or 3 assignments stranded.

The twelfth, at 21:30:46, reads `83 unplaced`. Its `phases:` line has
`P1b spill=8(top=1,r=5,l=0,fe=2,unp=6)`, `P4 pack=77(cross=10)` and
`P2 pivot=0(abort=1,stranded=77)`: six bag stacks with nowhere to go, and one
abort stranding every one of the pack's 77 moves. The next plan, at 21:35:44,
reads `T6:92 T7:71`, 65 ops and `0 unplaced`.

## What this accounts for

- **Run 2's ops.** 119 planned and issued in pass 1. Pass 2 planned 47 and
  refused 2, so 45. Then 3 and 1: 168 on the summary. The probe's 169 bank
  lifts are the 168 issued plus the `lift-failed`.
- **Run 3's ops.** 188 planned and 1 refused, so 187. Pass 2 planned 40 and
  refused 1, so 39. Then 5: 231 on the summary. The probe's 151 bank lifts
  (150 with an item, 1 with none) are the 231 issued less the 81 deposits,
  plus the `lift-failed`.
- **Runs 8 and 9.** 63 then 1, and 52 then 3: 64 and 55 on their summaries,
  with no refusal and no bypass. Both ran with bags off.
- **Runs 4, 5 and 6.** Every op they issued was a bag deposit (13, 25 and 9),
  and none of the three prints a probe line.
- **#191 (v0.39.16).** Four moves lifted 200 from a slot the client read as
  150, 40, 60 and 79, with the other overflow tab on screen. None was refused
  and both runs converged. A pre-check on those reads would have refused all
  four as `short-stack`. The 2026-09-20 record named this as the case it had
  not observed.
- **The four refusals.** Two bypasses read 0 and failed at the guard (op 45/47
  in run 2, op 11/40 in run 3). Two pre-checks found a slot empty (op 47/47 in
  run 2, op 96/188 in run 3). There is no `short-stack` refusal anywhere in
  the session.
- **The full space.** The sort notes record that a space with no free slot
  cannot be reordered, because every pack cycle needs a pivot. The 21:30:46
  plan is that limit with a number on it: one abort, 77 moves stranded.
- **One long hitch.** Run 3's hitch summary reads `max 2159ms`.

## The limit worth stating

The four rescued lifts each put something on the cursor and their runs
converged. What each slot held at the lift is not readable from this side.
Every run here is one bank on one client, and five of the eleven were
cancelled by hand, so those five say nothing about convergence.

## For the reader of the next capture

- The rescue reads as a `stale source` line whose `reads` is below `lifting`
  on a move, followed by the next op and not by a WARN.
- With bags on and the overflow tabs near full, read `stay=` and the
  `bags stay:` line before the op count: a small plan can be hiding a large
  one behind `overflow-full`.
- A `P2 pivot=0(abort=1,stranded=N)` where N equals `P4 pack` is the space
  with no pivot left. The next plan here was whole again once slots had freed.
