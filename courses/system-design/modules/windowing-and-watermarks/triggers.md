---
id: triggers
title: "Triggers"
summary: "A window says where in event time an answer lives; a trigger says when, in processing time, that answer is emitted. Those are different questions, and separating them is what lets one window fire more than once: early firings give you a fast, incomplete, speculative answer before the watermark arrives, and the on-time firing gives you the complete-ish answer when the watermark passes the window's end. This lesson drives a single window with a count-based early trigger and a watermark trigger on the same arriving stream, watches the partial answers climb toward the final, and makes the trade-off concrete -- an early answer is timely and wrong, the on-time answer is right and late, and the trigger is where you choose between them."
minutes: 28
objectives:
  - "Separate the three questions a windowed aggregation answers: what is computed, where in event time, and when it fires"
  - "Fire a window early with a count-based (or processing-time) trigger before the watermark arrives"
  - "Fire a window on time when the watermark passes the window end, and compare it with the early panes"
  - "Explain why a window can emit several times and why each emission is a refinement of the last"
  - "State the latency-versus-completeness trade-off that choosing a trigger forces"
sources:
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
  - title: "The world beyond batch: Streaming 102 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-102/
resources:
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapters 2-3 treat triggers and accumulation modes as first-class answers to when a window fires."
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
    kind: book
    note: "Chapter 11 frames emitting partial results and the latency-completeness trade."
---

The windowing lesson answered one question: given an event, which span of event time does it belong
to? That is the *where*. It left another question untouched, and in a real pipeline it is the one that
causes arguments: *when* does the window actually produce output? The naive answer -- "when the window
is complete" -- hides a decision, because the window is complete only when the watermark says so, and
the watermark is a guess that can be slow. If you always wait for it, every answer is as late as your
most cautious bound. If you never wait, you have no idea when to emit at all.

The Dataflow model pulls these apart into three independent questions, and keeping them separate is
most of the clarity in this part of the course:

- **What** is being computed -- the aggregation. Count, sum, top-k. This is the batch logic.
- **Where** in event time -- the window. Tumbling, sliding, session. The previous lesson.
- **When** in processing time -- the **trigger**. This lesson.

A trigger is a rule attached to a window that decides, as events and watermarks flow past, at which
processing-time moments the window emits its current result. The key consequence is that a window is
no longer a thing that fires once. It can fire many times: an **early** firing while it is still
filling, an **on-time** firing when the watermark passes its end, and -- the next lesson -- **late**
firings when stragglers arrive afterward. Each firing is a *pane*, and each pane is a refinement of
the one before it.

## Two triggers on one window

Work a single tumbling window, `[0,10)`, and watch it fire. Because triggers are about *when* in
processing time, the data now needs two timestamps per event: its event time (which window it belongs
to) and its processing time (when it arrives). This is the same two-column shape as the watermark
lesson. The setup writes a stream that arrives roughly in order, with one out-of-order straggler, and
then a few higher events that push the watermark past 10.

```console runnable
$ mkdir -p ~/lab/windowing/triggers && cd ~/lab/windowing/triggers
$ printf '1\t1\n2\t2\n3\t3\n4\t4\n6\t5\n7\t6\n5\t7\n10\t8\n11\t9\n12\t10\n' > events.tsv
$ sort -t"$(printf '\t')" -k2,2n events.tsv
1	1
2	2
3	3
4	4
6	5
7	6
5	7
10	8
11	9
12	10
```

The second column is arrival order. Seven of these events belong to window `[0,10)` -- event times 1,
2, 3, 4, 6, 7 and the out-of-order 5 that arrives seventh, at processing time 7. The last three (10,
11, 12) belong to later windows and exist only to drive the watermark forward so the on-time firing
has something to fire on.

Attach two triggers. The first is an **early** trigger that fires every time the window accumulates
two more elements -- a count-based trigger, the simplest speculative one. The second is the
**on-time** trigger: fire once when the watermark (bounded out-of-orderness, bound 2) reaches the
window's end of 10. Fold both across the arriving stream:

```console runnable
$ cd ~/lab/windowing/triggers
$ sort -t"$(printf '\t')" -k2,2n events.tsv | awk -F'\t' -v B=2 -v W=10 -v K=2 '
>         { et=$1; pt=$2;
>           if (et>=0 && et<W) { c++; if (c%K==0) print "early|"pt"|"c }
>           if (et>m) m=et; wm=m-B;
>           if (wm>=W && !fired) { print "ontime|"pt"|"c; fired=1 } }'
early|2|2
early|4|4
early|6|6
ontime|10|7
```

Read the output as `kind|processing_time|count`. The early trigger fires three times -- at processing
times 2, 4 and 6, with running counts of 2, 4 and 6 -- each a speculative partial answer emitted long
before the window is known to be complete. Then at processing time 7 the out-of-order event 5 arrives
and the window's count climbs to 7, but 7 is not a multiple of the trigger's two, so no early pane
fires for it. Finally at processing time 10 the event at event time 12 pushes the watermark to 10, the
on-time trigger fires, and the window emits its complete count of **7**.

```mermaid
stateDiagram-v2
  [*] --> Filling: window [0,10) opens
  Filling --> Filling: every 2 elements, emit an early pane (partial)
  Filling --> OnTime: watermark reaches 10
  OnTime --> [*]: emit the on-time pane (count 7)
```

The on-time count of 7 is larger than the last early count of 6, and that gap is the whole lesson in
miniature. The early panes reported 2, then 4, then 6 -- each timely, each wrong, each an
underestimate of where the window would end up. The straggler at event time 5 landed after the last
early firing, so only the on-time pane includes it. If a downstream consumer had acted on the early
answer of 6, it would have acted on a number that was never the final truth.

## The trade-off the trigger chooses

Lay the two policies against each other. They are not different features; they are two settings of the
same dial.

```mermaid
flowchart LR
  subgraph early[Early trigger]
    E1[Fire while filling] --> E2[Low latency: answer at proc 2]
    E2 --> E3[Incomplete: count 2, not 7]
  end
  subgraph ontime[Watermark trigger only]
    O1[Fire when watermark passes end] --> O2[Complete-ish: count 7]
    O2 --> O3[High latency: nothing until proc 10]
  end
```

An **early** trigger optimizes for latency. You get a number fast -- at processing time 2 you already
have an answer -- at the price of that number being partial and destined to change. This is what a
live dashboard wants: a count that is approximately right now beats a count that is exactly right in
ten seconds. The danger is a consumer that treats an early pane as final, because every early pane is
a lower bound that has not finished growing.

The **on-time** trigger optimizes for completeness. You wait for the watermark, so the answer you get
has had the best chance to be whole -- but you get nothing until the watermark arrives, and the
watermark is paced by your out-of-orderness bound, so a cautious bound means a slow first answer.
This is what a correctness-sensitive sink wants: one answer, as right as the watermark can make it,
emitted once.

Most real pipelines use both: an early trigger firing on a processing-time period (say every second)
to keep a dashboard live, plus the on-time watermark firing for the authoritative result. The two
together are the Dataflow model's answer to the latency-completeness tension -- do not choose one
answer, emit a fast speculative one and then correct it. That correction continues past the watermark
too, when late data arrives, which is exactly where allowed lateness picks up in the next lesson. The
trigger is simply the place in the system where you decide how eager to be, and the honest framing is
that you are choosing *when to be wrong fast* versus *when to be right slow*, pane by pane.

## Why panes refine rather than add

One trap is worth killing now. A window that fires counts of 2, 4, 6, then 7 did not receive 2 + 4 +
6 + 7 = 19 events. Each pane reports the window's *current running answer*, not an increment. Pane
four replaces pane three; it does not add to it. This is the **accumulating** mode, and it is the one
that makes intuitive sense: the window's answer is 7, and the earlier panes were just earlier,
less-complete views of that same 7. A downstream consumer must therefore treat each emission as "the
answer is now this," overwriting the previous value, never summing the stream of panes. Get that wrong
and a window that fires four times looks like four times the traffic -- a bug that is easy to write and
annoying to find, because every individual pane is correct and only their interpretation is wrong.

## Practice

```task
id: xt-fire-early-and-on-time
title: "Fire a window early and on time"
goal: |
  Work in `/home/learner/lab/windowing/trig`. The setup has written `events.tsv`: ten events,
  tab-separated, event time first and processing time second. Seven events belong to the tumbling
  window `[0,10)`, including one out-of-order event (event time 5) that arrives at processing time 7;
  the last three events drive the watermark past 10.

  Drive window `[0,10)` with two triggers and write two files. Process the events in processing-time
  (arrival) order.

  1. `early.txt`: one line per early firing as `processing_time|count`. The early trigger fires every
     time the window's running count of its own events (event time in 0..9) reaches a multiple of 2;
     the count is the running total at that moment.
  2. `ontime.txt`: one line, `processing_time|count`, for the on-time firing: the moment the
     bounded-out-of-orderness watermark (bound 2, so `max event time seen - 2`) first reaches 10, and
     the window's running count at that moment.

  The last early count will be 6 and the on-time count will be 7, because the out-of-order event lands
  after the last early firing -- the on-time pane is a refinement, not a sum.
folder: /home/learner/lab/windowing/trig
setup: |
  mkdir -p /home/learner/lab/windowing/trig
  rm -f /home/learner/lab/windowing/trig/*.txt
  printf '1\t1\n2\t2\n3\t3\n4\t4\n6\t5\n7\t6\n5\t7\n10\t8\n11\t9\n12\t10\n' > /home/learner/lab/windowing/trig/events.tsv
hints:
  - "Sort into arrival order with `sort -t<tab> -k2,2n`, where the tab comes from `printf '\\t'`."
  - "Count only events with event time in 0..9 toward the window; print an early pane when that count mod 2 is zero."
  - "Carry a running max event time m; the watermark is m-2; fire on-time once when it first reaches 10, printing the processing time and the current window count."
checks:
  - name: "The early trigger fires three times with climbing partial counts"
    run: cd /home/learner/lab/windowing/trig && test -s early.txt && cat early.txt
    expect: |
      2|2
      4|4
      6|6
  - name: "The on-time firing reports the complete count of seven"
    run: cd /home/learner/lab/windowing/trig && test -s ontime.txt && cat ontime.txt
    expect: "10|7"
solution: |
  cd /home/learner/lab/windowing/trig
  TAB=$(printf '\t')
  sort -t"$TAB" -k2,2n events.tsv | awk -F'\t' -v W=10 -v K=2 '{ et=$1; if (et>=0 && et<W) { c++; if (c%K==0) print $2"|"c } }' > early.txt
  sort -t"$TAB" -k2,2n events.tsv | awk -F'\t' -v B=2 -v W=10 '
        { et=$1; pt=$2;
          if (et>=0 && et<W) c++;
          if (et>m) m=et; wm=m-B;
          if (wm>=W && !fired) { print pt"|"c; fired=1 } }' > ontime.txt
```

```quiz
id: tr-three-questions
question: "The Dataflow model separates a windowed aggregation into three questions. Which one does a trigger answer?"
options:
  - text: "When, in processing time, the window emits its current result -- distinct from what is computed (the aggregation) and where in event time the data belongs (the window)"
    correct: true
  - text: "What is computed -- a trigger chooses between count, sum and average"
    correct: false
  - text: "Where in event time the events belong -- a trigger assigns events to tumbling or session windows"
    correct: false
  - text: "Which node the window runs on, so a trigger is a placement decision"
    correct: false
explain: "What (the aggregation), where (the window) and when (the trigger) are independent. The window decides which events belong together in event time; the trigger decides at which processing-time moments the window fires its running answer. Keeping them separate is what lets one window emit several times -- an early speculative pane, an on-time pane, a late pane -- each answering 'when' differently while 'what' and 'where' stay fixed."
```

```quiz
id: tr-early-vs-ontime
question: "A window fires early counts of 2, 4, 6 and then an on-time count of 7. Why is the on-time pane larger, and what does the gap represent?"
options:
  - text: "An out-of-order event belonging to the window arrived after the last early firing, so only the on-time pane includes it; the gap is the completeness the early panes were missing because they fired before all the data had arrived"
    correct: true
  - text: "The on-time pane sums the early panes, so 2 + 4 + 6 rounded down is 7"
    correct: false
  - text: "The watermark added a synthetic event to reach the window end, inflating the count by one"
    correct: false
  - text: "The early panes were wrong and the on-time pane corrected an off-by-one error in the trigger"
    correct: false
explain: "Each early pane is a timely but incomplete view: it reports the window's count at the moment it fired, before late or out-of-order events have all landed. The straggler at event time 5 arrived after the last early firing, so the early panes topped out at 6 while the on-time pane, fired when the watermark passed the window end, sees all seven. The gap of one is precisely the completeness you trade away by emitting early."
```

```quiz
id: tr-accumulate
question: "A downstream consumer receives the panes 2, 4, 6, 7 from one window. How should it interpret them?"
options:
  - text: "Each pane replaces the previous one -- the window's answer is now 7 -- so the consumer overwrites, and must never sum the panes into 19"
    correct: true
  - text: "It should sum the panes, because each firing reports the events that arrived since the last firing"
    correct: false
  - text: "It should keep only the first pane, since the on-time pane is speculative"
    correct: false
  - text: "It should average the panes to smooth out the speculation"
    correct: false
explain: "In accumulating mode each pane reports the window's current running total, not an increment, so a later pane supersedes the earlier one -- the answer is 7, and 2, 4, 6 were just earlier, less-complete views of that same 7. A consumer that sums the panes turns one window's seven events into nineteen, a bug where every individual pane is correct and only the interpretation is wrong. Treat an emission as 'the answer is now this' and overwrite."
```

```quiz
id: tr-tradeoff
question: "What trade-off does choosing between an early trigger and a watermark-only trigger force?"
options:
  - text: "Latency against completeness: the early trigger emits a fast but partial answer that will change, while the watermark trigger waits for the mark and emits a complete-ish answer once, so you choose when to be wrong fast versus right slow"
    correct: true
  - text: "Memory against CPU: early triggers use more memory and watermark triggers use more CPU"
    correct: false
  - text: "Ordering against throughput: early triggers require sorted input and watermark triggers do not"
    correct: false
  - text: "There is no trade-off; the watermark trigger is strictly better and the early trigger exists only for legacy pipelines"
    correct: false
explain: "An early trigger gives low latency -- an answer at processing time 2 -- at the cost of completeness, because that answer is a partial lower bound still growing. A watermark trigger gives the best completeness the mark can offer, at the cost of latency, because it emits nothing until the watermark reaches the window end and the watermark is paced by the out-of-orderness bound. Real pipelines run both: an early pane to stay live and the on-time pane for the authoritative result, which is the model's answer to the tension rather than a winner between the two."
```
