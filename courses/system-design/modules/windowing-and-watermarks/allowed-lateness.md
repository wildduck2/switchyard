---
id: allowed-lateness
title: "Allowed lateness"
summary: "The watermark fires a window on time, but late data is guaranteed to arrive after it, and a window that frees its state at the watermark has nothing left to correct with. Allowed lateness is the bounded answer: keep the window's state alive for a fixed span of event time past its end, fold any late event that lands within that horizon into a re-emitted, corrected result, and drop (or divert) anything that arrives beyond it. This lesson sets an allowed-lateness bound on a tumbling window, re-emits a late pane when a straggler lands inside the horizon, and shows an event that arrives past the horizon being lost on purpose -- making concrete that allowed lateness buys completeness for a price in held state and a finalization deadline, and that it is a bound, not a cure."
minutes: 30
objectives:
  - "Explain why a window must keep state past the watermark to handle late data, and why that state cannot be kept forever"
  - "Set an allowed-lateness bound as a span of event time past the window end"
  - "Fold a late event that lands within the horizon into a re-emitted, corrected late pane"
  - "Show an event beyond the horizon being dropped or diverted, and account for what was lost"
  - "State the trade-off: larger lateness means more completeness, more held state and a later finalization"
sources:
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
  - title: "The world beyond batch: Streaming 102 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-102/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
    kind: book
    note: "Chapter 11 covers late data, grace periods and the state a window must hold to correct itself."
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapter 2 treats allowed lateness and garbage collection of window state as a first-class setting."
---

Two lessons back, the watermark fired a window on time and the late-data lesson showed that stragglers
arrive after it anyway -- late data is a certainty, not an edge case. The triggers lesson showed a
window emitting an on-time pane. Now put the two together and a problem appears. The on-time pane is
the window's answer *as of the watermark*. A straggler that belongs in that window shows up a moment
later. To fold it in and re-emit a corrected answer, the window must still have its state -- its
running count, its accumulator. But a window that keeps every window's state forever runs a stream
processor out of memory in an afternoon, because the number of windows only ever grows. So the window
has to free its state at some point. The question is when.

**Allowed lateness** is the bounded answer. It is a span of event time, `L`, past the window's end,
during which the window keeps its state alive and accepts late events. Within the horizon `window_end
+ L`, a late event is folded in and the window re-fires a corrected **late pane**. Once the watermark
passes `window_end + L`, the window's state is garbage-collected, the window is final, and any event
arriving after that is dropped -- or diverted to a side output, but gone from the window either way.
Allowed lateness turns "keep state forever" (impossible) and "free state at the watermark" (loses all
late data) into a tunable middle: keep it exactly long enough.

## Setting a horizon on a window

Work a single tumbling window `[0,10)` with an allowed lateness of 5, so its finalization horizon is
event time 15. The stream has the window's on-time events, then two stragglers -- one that lands while
the horizon is still open, and one that arrives after it has closed -- so you can see both the fold
and the drop. As before, each event carries an event time and a processing time.

```console runnable
$ mkdir -p ~/lab/windowing/lateness && cd ~/lab/windowing/lateness
$ printf '1\t1\n2\t2\n9\t3\n12\t4\n4\t5\n16\t6\n20\t7\n3\t8\n' > events.tsv
$ sort -t"$(printf '\t')" -k2,2n events.tsv
1	1
2	2
9	3
12	4
4	5
16	6
20	7
3	8
```

Three events belong to window `[0,10)` and arrive before the watermark passes: event times 1, 2 and 9.
The event at event time 12 (arriving fourth) pushes the watermark, with a bound of 2, to 10 and fires
the window on time. Then two events belong to the window but arrive late: event time 4 at processing
time 5, and event time 3 at processing time 8. Between them the events at 16 and 20 drive the
watermark further, which is what moves the horizon.

Fold the whole thing. Compute the watermark from the events seen so far, fire the window on time when
the watermark first reaches 10, and after that classify each arriving window event as folded (within
the horizon) or dropped (beyond it):

```console runnable
$ cd ~/lab/windowing/lateness
$ sort -t"$(printf '\t')" -k2,2n events.tsv | awk -F'\t' -v B=2 -v W=10 -v L=5 '
>         BEGIN { m=-1000000 }
>         { et=$1; pt=$2; wm=m-B;
>           if (et>=0 && et<W) {
>             if (wm<W)            { c++ }
>             else if (wm<=W+L)    { c++; print "late|"pt"|"c }
>             else                 { print "drop|"pt"|"et }
>           }
>           if (et>m) m=et; nwm=m-B;
>           if (nwm>=W && !fired)  { print "ontime|"pt"|"c; fired=1 } }'
ontime|4|3
late|5|4
drop|8|3
```

Read `kind|processing_time|value`. The window fires on time at processing time 4 with a count of
**3** -- the events at 1, 2 and 9. Then the straggler at event time 4 arrives at processing time 5,
when the watermark is 10, well inside the horizon of 15, so it is folded in and the window re-emits a
late pane with a corrected count of **4**. The events at 16 and 20 then push the watermark to 18, past
the horizon of 15. So when the last straggler -- event time 3 -- arrives at processing time 8, the
window is already final: it is dropped, and the window's answer stays at 4.

```mermaid
stateDiagram-v2
  [*] --> Filling: window [0,10) opens
  Filling --> OnTime: watermark reaches 10, emit on-time pane (3)
  OnTime --> Late: late event, watermark <= 15, fold and re-emit (4)
  Late --> Final: watermark passes 15, state freed
  Final --> [*]: later event dropped, answer stays 4
```

## What allowed lateness does and does not buy

Count what happened to this window. Its true, complete count -- every event whose event time is in
`[0,10)` -- is five: 1, 2, 9, 4 and 3. The on-time pane reported three. Allowed lateness recovered one
of the two stragglers, bringing the answer to four. The last straggler arrived after the horizon and
was lost. So the final answer is four, not five, and the one event that fell outside `L` is the
difference.

That is the honest shape of allowed lateness, and it is worth saying plainly: it is a **bound**, not a
cure. A larger `L` would have caught the event at event time 3 too -- if the horizon had been, say, 10
instead of 5, the watermark of 18 would still be inside `window_end + L = 20` when event 3 arrived,
and it would have been folded. But a larger `L` is not free. It means the window holds its state longer
-- every open window is memory the processor cannot reclaim -- and it means the window is not *final*
until later, so any downstream system that needs a settled answer waits longer for it. You are back on
the same completeness-versus-cost curve the watermark bound lived on, pushed one step further out:

```mermaid
flowchart LR
  subgraph small[Small allowed lateness]
    S1[State freed early] --> S2[Low memory, early finalization]
    S2 --> S3[More late events dropped]
  end
  subgraph large[Large allowed lateness]
    L1[State held long] --> L2[Fewer drops, more complete]
    L2 --> L3[High memory, late finalization]
  end
```

There is a second, easy-to-miss cost: every late pane is a *changed answer*. The window said three,
then said four. Just like the triggers lesson, this only works if everything downstream treats an
emission as revisable -- the late pane supersedes the on-time pane, it does not add to it, so the
answer is four, never seven. A sink that wrote three as final and cannot update it is permanently
wrong, and one that sums the panes is wrong the other way. Allowed lateness and triggers are the same
mechanism seen from two sides: a trigger fires panes before the watermark, allowed lateness fires them
after, and in both cases a pane is a refinement that the whole downstream path must be built to accept.

## Drop, or divert

When an event arrives past the horizon, dropping it is one choice and it is often the right one -- a
few events beyond a well-chosen `L` is a rounding error, and finalizing the window frees the state. But
dropping is silent, and silence is dangerous: if a source goes offline in bulk and comes back hours
later, every one of its events is now past the horizon, and a drop that is a rounding error in normal
operation becomes a large, uncounted hole. The discipline from the late-data lesson applies here too:
if you drop, **count the drops**, so that a 0.1% late rate and a 40% one do not look identical from the
outside. The alternative is to divert the past-horizon events to a side output and reconcile them out
of band -- a nightly batch job that recomputes the affected windows from the complete record. Allowed
lateness handles the common, slightly-late case cheaply and inline; the side output is where the rare,
very-late case goes when losing it is not acceptable. A mature pipeline usually has both.

## Practice

```task
id: xa-correct-within-the-horizon
title: "Correct a window within its lateness horizon"
goal: |
  Work in `/home/learner/lab/windowing/late`. The setup has written `events.tsv`: eight events,
  tab-separated, event time first and processing time second. Three events belong to the tumbling
  window `[0,10)` and arrive on time; the event at event time 12 drives the watermark to 10 and fires
  the window; then two stragglers belong to the window -- event time 4 (arriving while the horizon is
  open) and event time 3 (arriving after it closes) -- with events at 16 and 20 pushing the watermark
  between them.

  Run the window with a bounded-out-of-orderness watermark (bound 2) and an allowed lateness of 5, so
  the finalization horizon is event time 15. Write two files. Process the events in processing-time
  order.

  1. `panes.txt`: one line per emission, in order, as `kind|processing_time|value`:
     - `ontime|<pt>|<count>` when the watermark first reaches 10 -- the window's count at that moment.
     - `late|<pt>|<count>` when a late window event lands with the watermark at most 15 -- the
       corrected running count.
     - `drop|<pt>|<event_time>` when a late window event lands with the watermark above 15.
  2. `summary.txt`: one line, `complete|final|lost`: the window's true complete count (every event with
     event time in 0..9), the final emitted count, and how many of the window's events were lost to the
     horizon.

  Classify each late event against the watermark computed from the events that arrived before it; a
  window event counts toward the running total only while the watermark is below 10 or when it is
  folded within the horizon.
folder: /home/learner/lab/windowing/late
setup: |
  mkdir -p /home/learner/lab/windowing/late
  rm -f /home/learner/lab/windowing/late/*.txt
  printf '1\t1\n2\t2\n9\t3\n12\t4\n4\t5\n16\t6\n20\t7\n3\t8\n' > /home/learner/lab/windowing/late/events.tsv
hints:
  - "Sort into arrival order with `sort -t<tab> -k2,2n`; carry a running max m initialised far below any event time, and compute the watermark as m-2 from the events before the current one."
  - "For a window event (event time 0..9): if the watermark is below 10 it is on-time (count it); else if the watermark is at most 15 fold it and print a late pane; else print a drop."
  - "The complete count is the events with event time in 0..9 (five); lost is complete minus final."
checks:
  - name: "The panes show on-time three, a late correction to four, then a drop past the horizon"
    run: cd /home/learner/lab/windowing/late && test -s panes.txt && cat panes.txt
    expect: |
      ontime|4|3
      late|5|4
      drop|8|3
  - name: "The summary accounts for the one event the horizon lost"
    run: cd /home/learner/lab/windowing/late && test -s summary.txt && cat summary.txt
    expect: "5|4|1"
solution: |
  cd /home/learner/lab/windowing/late
  TAB=$(printf '\t')
  sort -t"$TAB" -k2,2n events.tsv | awk -F'\t' -v B=2 -v W=10 -v L=5 '
        BEGIN { m=-1000000 }
        { et=$1; pt=$2; wm=m-B;
          if (et>=0 && et<W) {
            if (wm<W)         { c++ }
            else if (wm<=W+L) { c++; print "late|"pt"|"c }
            else              { print "drop|"pt"|"et }
          }
          if (et>m) m=et; nwm=m-B;
          if (nwm>=W && !fired) { print "ontime|"pt"|"c; fired=1 } }' > panes.txt
  COMPLETE=$(awk -F'\t' '$1>=0 && $1<10' events.tsv | wc -l | tr -d ' ')
  FINAL=$(awk -F'|' '$1=="late"{v=$3} $1=="ontime" && v==""{v=$3} END{print v}' panes.txt)
  printf '%s|%s|%s\n' "$COMPLETE" "$FINAL" "$((COMPLETE-FINAL))" > summary.txt
```

```quiz
id: al-why-state
question: "Why does handling late data force a window to keep its state past the watermark, and why can it not keep that state forever?"
options:
  - text: "To fold a late event into a corrected result the window needs its accumulator, which is gone if freed at the watermark; but the number of windows only grows, so keeping every window's state forever exhausts memory -- allowed lateness keeps it for a bounded span and then frees it"
    correct: true
  - text: "The watermark deletes the events themselves, so the window must re-read them from disk, which is slow"
    correct: false
  - text: "State must be kept because the watermark can move backwards, invalidating earlier answers"
    correct: false
  - text: "It does not need to keep state; a late event simply reopens the window from scratch"
    correct: false
explain: "A corrected answer is the old accumulator plus the late event, so the window must still hold its running count when the straggler arrives -- freeing it at the watermark would leave nothing to correct. But windows accumulate without bound over an endless stream, so retaining all of them forever is not an option. Allowed lateness is the compromise: hold each window's state for a fixed span of event time past its end, then garbage-collect it, trading a little memory and a later finalization for the ability to correct recent lateness."
```

```quiz
id: al-horizon
question: "A tumbling window [0,10) has allowed lateness 5, and the watermark uses bound 2. The window fired on time at count 3. A straggler for the window arrives when the watermark is 10, and another when the watermark is 18. What happens to each?"
options:
  - text: "The first is folded (watermark 10 is within the horizon window_end + L = 15) and the window re-emits a corrected count; the second is dropped (watermark 18 is past 15), so the window's answer does not include it"
    correct: true
  - text: "Both are folded, because they belong to the window regardless of when they arrive"
    correct: false
  - text: "Both are dropped, because the window already fired its on-time pane"
    correct: false
  - text: "The first is dropped and the second is folded, because later events take priority"
    correct: false
explain: "Allowed lateness defines a finalization horizon at window_end + L -- here 10 + 5 = 15 -- measured against the watermark. A late event lands inside the horizon when the watermark is at most 15, so the straggler at watermark 10 is folded and the window re-fires a corrected pane; the straggler at watermark 18 is past the horizon, the window's state has been freed, and it is dropped. The horizon is exactly the bound that says how much lateness you are willing to pay to recover."
```

```quiz
id: al-bound-not-cure
question: "With allowed lateness 5, a window's true complete count is five but it finalizes at four. What does this show about allowed lateness, and what would a larger bound cost?"
options:
  - text: "It is a bound, not a cure: it recovers lateness only up to the horizon, so an event past it is lost. A larger L would catch more, but at the cost of holding the window's state longer and finalizing the answer later"
    correct: true
  - text: "It shows a bug: a correctly configured allowed lateness always recovers every late event"
    correct: false
  - text: "It shows that allowed lateness should be infinite, since memory is cheap"
    correct: false
  - text: "It shows the watermark bound was wrong; fixing the bound would recover the fifth event for free"
    correct: false
explain: "Allowed lateness recovers events that land within window_end + L and nothing beyond it, so an event arriving after the horizon is lost on purpose -- four, not five. A larger L would have caught it, but a larger L means every open window holds its state for longer (more memory) and the window is not final until later (more latency before a settled answer). It is the same completeness-versus-cost trade as the watermark bound, moved one step out, which is why real systems choose a finite L and pair it with a side output for the rare very-late event."
```

```quiz
id: al-revisable
question: "A window emits an on-time pane of 3 and then a late pane of 4. What must be true downstream, and how does this relate to triggers?"
options:
  - text: "Every consumer must treat the late pane as a revision that replaces the on-time pane -- the answer is 4, not 7 -- which is the same refinement contract triggers require; allowed lateness just fires panes after the watermark instead of before"
    correct: true
  - text: "Downstream must sum the panes, so the window's total is 3 + 4 = 7"
    correct: false
  - text: "Downstream must ignore the late pane, since the on-time pane is authoritative once the watermark passes"
    correct: false
  - text: "Nothing special is required, because late panes are identical to on-time panes"
    correct: false
explain: "A late pane is a corrected running total, so it supersedes the earlier pane rather than adding to it -- the answer moves from 3 to 4, never to 7. That is the same accumulating-refinement contract the triggers lesson described for early panes; allowed lateness is simply the post-watermark half of the same mechanism. If any sink treats the first emission as final, or sums the panes, it is wrong, so the whole downstream path has to be built to accept an answer that changes."
```
