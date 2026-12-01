# 2026-10-02: a 102-op sort takes four passes and 168 ops, with two stale non-zero bypasses that were not refused and the first cursorStuck=1

One bags-on run on v0.41.26 that converged. Thirty stale-source bypasses
fired, two of them on a move whose read disagreed with the plan by something
other than zero, and neither was refused. The summary also carries
`cursorStuck=1`, which no earlier record in this directory shows above zero.
Session 8 of the capture, read by index from a copy of the saved store on
2026-11-30.

## What was run

| | Run 1 |
|---|---|
| Started | 02:23:15 |
| Bags | on |
| Planned | 102 ops |
| Ended | complete, 4 passes, 0 remaining |
| Probe | GetCursorInfo [item:168 none:1] |

Addon version 0.41.26, session 8 of the capture.

## The figures

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[02:23:06] Sort plan: 15.2ms, 43 ops, 0 deficits, 0 unplaced (input: 604 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:65 T2:92 T3:97 T4:94 T5:89 T6:98 T7:69]
[02:23:06]   phases: P0 merge=1(free=1,cross=0) P1a assign=38 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=2)
[02:23:06]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:23:06]   overflow: items=54 frag=0 partials=53 extra=1 unknown=0
[02:23:14] Sort plan: 19.7ms, 102 ops, 0 deficits, 0 unplaced (input: 604 slots / 7 tabs, locked=0) bags:0/82(stay=0,ignored=27,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:65 T2:92 T3:97 T4:94 T5:89 T6:98 T7:69]
[02:23:14]   phases: P0 merge=1(free=1,cross=0) P1a assign=38 P1b spill=1(top=0,r=0,l=0,fe=1,unp=0) P2 pivot=1(abort=0,stranded=0) P3 sweep=0 P4 pack=61(cross=2)
[02:23:14]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:23:14]   overflow: items=54 frag=0 partials=53 extra=1 unknown=0
```

### Run 1

```
[02:23:15] Sort: starting execution of 102 ops, cadence 1.0s (ping home 77ms / world 78ms) bags=on
[02:25:08] Sort plan: 11.7ms, 65 ops, 0 deficits, 0 unplaced (input: 638 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:67]
[02:25:08]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=1(top=0,r=0,l=0,fe=1,unp=0) P2 pivot=2(abort=0,stranded=0) P3 sweep=0 P4 pack=62(cross=4)
[02:25:08]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:25:08]   overflow: items=52 frag=6 partials=51 extra=0 unknown=0
[02:25:08]   overflow split: Auto-Hammer (it:132514) T6x14, Potion of Recklessness (it:241289) T6x12, Lightfused Mana Potion (it:241301) T6x8, Concentrated Silvermoon Health Potion (it:271883) T7x21, Inky Black Potion (it:124640) T6x8, Thalassian Phoenix Oil (it:243733) T6x17 T7x24
[02:25:08] Sort: pass 1 left 65 move(s); re-running
[02:26:23] Sort plan: 9.4ms, 2 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:26:23]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=2(cross=2)
[02:26:23]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:26:23]   overflow: items=53 frag=1 partials=52 extra=0 unknown=0
[02:26:23]   overflow split: Inky Black Potion (it:124640) T6x7 T7x1
[02:26:23] Sort: pass 2 left 2 move(s); re-running
[02:26:34] Sort plan: 11.1ms, 1 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:97 T7:68]
[02:26:34]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=1(cross=1)
[02:26:34]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:26:34]   overflow: items=53 frag=1 partials=52 extra=0 unknown=0
[02:26:34]   overflow split: Inky Black Potion (it:124640) T6x7 T7x1
[02:26:34] Sort: pass 3 left 1 move(s); re-running
[02:26:45] Sort plan: 12.3ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:26:45]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:26:45]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:26:45]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[02:26:45] Sort: complete in 209.2s - 4 passes, 168 ops issued, 0 remaining, avg 1.25s/op (cursorStuck=1 stalls=0 flushes=11 stalesrc=30 skipped=2) [empty:1 lift-failed:1]
[02:26:45] Sort bags: 0 deposit(s) issued, 0 skipped, still in bags: 0
[02:26:45] Sort lift probe: GetCursorInfo [item:168 none:1], CursorHasItem true=0 false=169
[02:26:45] Sort hitch summary: 18 hitches, max 544ms [<=1000ms:2 <=150ms:9 <=250ms:5 <=500ms:2]
```

### A plan with no run behind it

A preview, or the deviations the Sort tab prints after a sort.

```
[02:26:50] Sort plan: 11.1ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:26:50]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:26:50]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:26:50]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[02:28:44] Sort plan: 6.6ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:28:44]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:28:44]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:28:44]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[02:28:51] Sort plan: 35.8ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:28:51]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:28:51]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:28:51]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[02:29:07] Sort plan: 13.3ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:29:07]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:29:07]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:29:07]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
[02:29:34] Sort plan: 9.4ms, 0 ops, 0 deficits, 0 unplaced (input: 639 slots / 7 tabs, locked=0) bags:0/84(stay=0,ignored=29,bound=55,locked=0,nolink=0,fillops=0,spillops=0) unviewable:none [T1:91 T2:98 T3:98 T4:95 T5:92 T6:98 T7:67]
[02:29:34]   phases: P0 merge=0(free=0,cross=0) P1a assign=0 P1b spill=0(top=0,r=0,l=0,fe=0,unp=0) P2 pivot=0(abort=0,stranded=0) P3 sweep=0 P4 pack=0(cross=0)
[02:29:34]   demands: 474 total (pinned=0, ext-R=423, ext-L=0, first-empty=51)
[02:29:34]   overflow: items=53 frag=0 partials=52 extra=0 unknown=0
```

| Measure | Value |
|---|---|
| Plan lines emitted | 11 |
| Of those reading `0 unplaced` | 11 |
| `phases` lines emitted | 11 |
| Of those reading `abort=0` | 11 |
| Distinct plan signatures | 6 |
| `P2 pivot` values seen | 0 (x8), 1 (x1), 2 (x2) |

### The stale-source bypasses

| Bypasses | The slot read | The plan lifted | Outcome |
|---|---|---|---|
| 27 | 54 | 1 as a split | taken |
| 1 | 54 | 47 as a move | taken, not refused |
| 1 | 20 | 1 as a move | taken, not refused |
| 1 | 0 | 47 as a move | `lift-failed` |

Twenty-nine of the thirty sourced from `T7` with `T1` on screen, and all 27
splits sourced from `T7/68`. The three lines whose read was not what the lift
took, each with the line that followed it:

```
[02:23:57] Sort op 42/102: stale source T7/69 (written this pass, viewing T1) reads 20, lifting 1 per plan as move
[02:23:58] Sort op 43/102: move T7/68->T7/69 Vantus Rune: Tides (it:272195) x47 (viewed T1)
[02:23:58] Sort op 43/102: stale source T7/68 (written this pass, viewing T1) reads 54, lifting 47 per plan as move
[02:23:59] Sort op 44/102: move T7/67->T7/68 Concentrated Silvermoon Health Potion (it:271883) x140 (viewed T1)
[02:25:09] Sort op 2/65: stale source T6/1 (written this pass, viewing T7) reads 0, lifting 47 per plan as move
[02:25:09] [WARN] Sort op 2/65 skipped: T6/1 lift-failed, wanted 47 x Vantus Rune: Tides (it:272195)
```

## What this accounts for

- **The ops.** 102 planned and 1 refused, so 101 issued in pass 1. Pass 2
  planned 65 and refused 1, so 64. Then 2 and 1: 168 on the summary. The
  probe's 169 bank lifts (168 with an item, 1 with none) are the 168 issued
  plus the `lift-failed`, which reached the probe. The `empty` refusal is a
  pre-check and never reaches it.
- **The passes.** Replans of 65, 2 and 1 ops, ending on
  `overflow: items=53 frag=0 partials=52 extra=0`.
- **#191 (v0.39.16).** Ops 42 and 43 of pass 1 moved from `T7/69` and `T7/68`
  with `T1` on screen. The client read 20 and 54, and the plan lifted 1 and
  47. Neither was refused. `T7/68` read 54 on every one of the 27 splits that
  each took 1 from it.
- **The two refusals.** Op 102/102 found `T7/70` empty on a pre-check, wanting
  1. Op 2/65 was a bypass that read 0 at `T6/1`, wanting 47, and failed at the
  guard.
- **`cursorStuck=1`.** One destination pickup swapped where it should have
  placed. The summary does not say which op.

## The limit worth stating

The two non-zero bypasses each put something on the cursor and the run
converged. What either slot held at the lift is not readable from this side.
The capture also cannot place the `cursorStuck` swap, because the count is
only on the summary line.

## For the reader of the next capture

- A read that does not move across a run of splits from one slot is the
  client answering from before the run touched the tab. The split lines agree
  with the plan anyway. The move that follows them is where the read and the
  plan part.
- `cursorStuck` above zero now happens. A per-op line for the swap would say
  which destination it was.
