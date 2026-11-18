---
id: late-data
title: "Late data"
summary: "A watermark is a guess, and sometimes the guess is wrong: an event turns up whose event time is below the watermark that already passed it. That is late data, and it is not an exotic edge case -- it is the guaranteed consequence of any finite watermark meeting a real source that was slow or offline. This lesson reproduces late data on the fixed dataset, flags the exact events that arrive behind the mark, and works through the three real choices for handling them: drop them, keep the window open for a bounded grace period and re-emit a corrected result, or divert them to a side output. Each choice is a different point on the same completeness-versus-cost curve."
minutes: 30
objectives:
  - "Define a late event precisely as one arriving with an event time at or below the current watermark"
  - "Reproduce late data and flag exactly which events arrive behind the watermark"
  - "Compare the three handling strategies: drop, allowed lateness with re-emission, and a side output"
  - "Correct a window with allowed lateness and show the result move from the on-time pane to the complete count"
sources:
  - title: "The world beyond batch: Streaming 102 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-102/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
resources:
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
    kind: reference
    note: "Frames late data in terms of the four questions -- what results, where in event time, when in processing time, and how refinements relate -- which is the vocabulary of triggers and allowed lateness."
---

The watermark closes an event-time window on a belief: *I have seen everything up to here.* The last
lesson showed that belief being wrong. Window 0 fired at watermark 5 with a count of two, and then,
at processing time 20, the offline batch arrived carrying event times 2, 3 and 4 -- three events that
belong in a window the processor already declared finished and emitted. Those three events are **late
data**.

Say the definition exactly, because the precision matters for the code you write:

> An event is **late** if, at the moment it arrives, its event time is at or below the current
> watermark.

The watermark has already asserted that everything at or below that event time was complete, so an
event showing up under it is a contradiction of that assertion -- the processor was wrong, and here
is the proof, arriving after the fact. Late data is not a bug you can eliminate with better code. It
is the direct, guaranteed consequence of two facts you already accepted: the watermark is finite
(you cannot wait forever), and real sources are sometimes slower than any finite bound (a phone can
be offline longer than any `B` you would dare to set). Put those together and late data is not a
risk, it is a certainty. The only open question is what you do when it arrives.

## Flagging the late events

Reproduce it on the same ten-event dataset and flag precisely which events land behind the watermark.
Process in arrival order, carry the bounded-out-of-orderness watermark with a bound of 2, and for
each arriving event compare its event time against the watermark computed from the events that came
*before* it:

```console runnable
$ mkdir -p ~/lab/event-time/late && cd ~/lab/event-time/late
$ printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > events.tsv
$ sort -t"$(printf '\t')" -k2,2n -k1,1n events.tsv \
    | awk -F'\t' -v B=2 'BEGIN{m=-1000000} { wm=m-B; tag=($1<=wm?"LATE":"on-time"); print $2"|et="$1"|wm="wm"|"tag; if($1>m) m=$1 }'
1|et=0|wm=-1000002|on-time
2|et=1|wm=-2|on-time
6|et=5|wm=-1|on-time
7|et=6|wm=3|on-time
8|et=7|wm=4|on-time
9|et=8|wm=5|on-time
10|et=9|wm=6|on-time
20|et=2|wm=7|LATE
20|et=3|wm=7|LATE
20|et=4|wm=7|LATE
```

Every normal event is on time: as each arrives, the watermark is still below its event time, because
the events came in roughly increasing event-time order and within the bound. Then the offline batch
arrives at processing time 20, by which point the watermark has climbed to 7 (nine minus the bound).
Those events carry event times 2, 3 and 4 -- all at or below 7 -- so all three are flagged late. The
three late events are exactly the three that came from the device that was offline, which is the
point: late data is where the physical delay in the world exceeds the processor's bet about how much
delay to tolerate.

```mermaid
sequenceDiagram
  participant D as Offline device
  participant W as Watermark (event time)
  participant P as Processor
  Note over W: climbs to 7 as events 5..9 arrive
  D->>P: event (event_time=2) at proc_time 20
  P->>W: compare 2 against watermark 7
  Note over P: 2 <= 7, so this event is LATE
```

## The three choices

Once an event is flagged late, the processor has exactly three honest options. They are not ranked;
each is correct for some workloads and wrong for others.

```mermaid
flowchart TD
  L[Late event arrives] --> C{What to do?}
  C -->|cheapest| D[Drop it]
  C -->|most complete| A[Allowed lateness:<br/>keep window, re-emit corrected result]
  C -->|defer| S[Side output:<br/>divert for separate handling]
  D --> D2[Result stays slightly wrong, bounded by lateness rate]
  A --> A2[Result becomes correct, at the cost of held state and a changed answer]
  S --> S2[Main stream stays fast, late data handled out of band]
```

**Drop it.** The simplest policy: once the window has fired, discard anything that arrives for it.
This is the right choice when a small, bounded fraction of late events does not matter -- a live
dashboard of approximate traffic, a trending-topics feed, anything where being a few percent low and
fast beats being exact and slow. The danger is silent loss: if you do not count what you dropped, you
cannot tell a 0.1% late rate from a 40% one, and a source that goes offline in bulk can make the
dropped fraction enormous without any error ever being raised. If you drop, count the drops.

**Allowed lateness.** Keep the window's state around for a bounded grace period past the watermark,
measured in event time, and when a late event arrives within that grace period, add it to the window
and **re-emit a corrected result**. The window now produces more than one output: an *on-time pane*
when the watermark first passed, and one or more *late panes* as stragglers arrive, each refining the
previous answer. This is the most complete option and the backbone of correct event-time analytics,
but it costs two things: you must hold the window's state in memory for the length of the allowed
lateness rather than freeing it at the watermark, and every downstream consumer must be prepared for
a result to *change* -- the count it saw was two, and later it is five. A sink that cannot handle a
revised answer cannot use this strategy.

**Side output.** Divert late events out of the main pipeline into a separate stream -- a side output,
or in other systems a dead-letter-style channel -- and handle them out of band: log them, alert on
them, or feed them into a nightly batch job that recomputes the affected windows from scratch. This
keeps the low-latency main path clean and fast while refusing to lose the data, at the cost of a
second processing path and the delay of whatever reconciles it. It is the common choice when the main
stream must stay fast and simple but the business cannot tolerate silent loss.

The three choices are the same completeness-versus-cost trade the watermark bound was, pushed one
level out. The bound decides how long to wait before firing; these decide what to do about the events
the bound was wrong about. A mature pipeline uses a tuned bound for the fast common-case answer and
one of these -- usually allowed lateness or a side output -- as the correction path.

## Correcting the window with allowed lateness

Walk the allowed-lateness path on the dataset, because it is the one that turns a wrong answer into a
right one. Window 0 fired its on-time pane with a count of two at watermark 5. Keep its state alive,
and when the three late events arrive at processing time 20, fold them in and re-emit:

```console runnable
$ cd ~/lab/event-time/late
$ awk -F'\t' '$1>=0 && $1<5' events.tsv | wc -l
5
```

That is the complete count for window 0 -- five events whose event time falls in the span 0 to 4. The
on-time pane reported two (the events seen before the watermark passed); the late pane, after allowed
lateness folds in the three stragglers, reports five. The window's answer moved from two to five, and
a consumer that understands refinement now has the correct number. A consumer that only ever saw the
first pane, and dropped the rest, is permanently short by three and does not know it.

The next part of the course gives this machinery its proper home: tumbling, sliding and session
windows for shaping the spans; triggers for deciding when each pane fires; and allowed lateness as a
first-class configuration with a bound of its own. The one idea to carry out of this lesson is that
late data is guaranteed, not exceptional, and a pipeline without an explicit policy for it has a
policy anyway -- the silent, uncounted drop -- and that is almost never the one you would have chosen.

## Practice

```task
id: xl-flag-and-correct
title: "Flag the late events and correct the window"
goal: |
  Work in `/home/learner/lab/event-time/latedata`. The setup has written `events.tsv`: ten events,
  tab-separated, event time first and processing time second, with the events at event times 2, 3 and
  4 arriving late at processing time 20.

  Carry the bounded-out-of-orderness watermark with a bound of 2 and handle the late data. Write three
  files:

  1. `late.txt`: one line per late event as `event_time|processing_time`, sorted by event time. An
     event is late if its event time is at or below the watermark computed from the events that arrived
     before it, where the watermark is `(max event time seen so far) - 2`.
  2. `count_late.txt`: one line, the number of late events.
  3. `correct.txt`: two lines showing the correction for event-time window 0 (event times 0 to 4):
     `ontime|<count>` where the count is the window's events that were not late (its on-time pane), and
     `final|<count>` where the count is all of the window's events after allowed lateness folds the
     stragglers back in.

  Process the events in processing-time (arrival) order, and compare each event's event time against
  the watermark built from the events before it, not including itself.
folder: /home/learner/lab/event-time/latedata
setup: |
  mkdir -p /home/learner/lab/event-time/latedata
  rm -f /home/learner/lab/event-time/latedata/*.txt
  printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > /home/learner/lab/event-time/latedata/events.tsv
hints:
  - "Sort into arrival order with `sort -t<tab> -k2,2n -k1,1n`, then fold in awk with a running max m initialised below any event time."
  - "For each line compute the watermark as m minus the bound using the previous m, test whether the event time is at or below it, and only then update m with the current event time."
  - "The complete count for window 0 is the events with event time in 0..4; the on-time count is that total minus the late events that fall in the window."
checks:
  - name: "The three offline-batch events are flagged late, in event-time order"
    run: cd /home/learner/lab/event-time/latedata && test -s late.txt && cat late.txt
    expect: |
      2|20
      3|20
      4|20
  - name: "Exactly three events arrived behind the watermark"
    run: cd /home/learner/lab/event-time/latedata && test -s count_late.txt && cat count_late.txt
    expect: "3"
  - name: "Allowed lateness corrects window 0 from its on-time pane of two to the complete five"
    run: cd /home/learner/lab/event-time/latedata && test -s correct.txt && cat correct.txt
    expect: |
      ontime|2
      final|5
solution: |
  cd /home/learner/lab/event-time/latedata
  TAB=$(printf '\t')
  sort -t"$TAB" -k2,2n -k1,1n events.tsv \
    | awk -F'\t' -v B=2 'BEGIN{m=-1000000} { wm=m-B; if($1<=wm) print $1"|"$2; if($1>m) m=$1 }' > late.txt
  wc -l < late.txt | tr -d ' ' > count_late.txt
  FINAL=$(awk -F'\t' '$1>=0 && $1<5' events.tsv | wc -l | tr -d ' ')
  LATEWIN=$(awk -F'|' '$1>=0 && $1<5' late.txt | wc -l | tr -d ' ')
  printf 'ontime|%s\nfinal|%s\n' "$((FINAL-LATEWIN))" "$FINAL" > correct.txt
```

```quiz
id: ld-definition
question: "Which event is late?"
options:
  - text: "An event that arrives with an event time at or below the current watermark -- the mark already claimed everything up to there was complete, and here is a contradiction arriving after the fact"
    correct: true
  - text: "Any event whose processing time is more than a few seconds after its event time"
    correct: false
  - text: "An event that arrives after the job's wall-clock deadline for the day"
    correct: false
  - text: "The last event in each window, which by definition arrives latest"
    correct: false
explain: "Lateness is defined against the watermark, not against raw skew. An event can have a large gap between its event time and processing time and still be on time, if it arrives before the watermark passes its event time. It is late precisely when the watermark -- the processor's belief that everything up to some event time is complete -- has already moved past it, so its arrival proves that belief was wrong."
```

```quiz
id: ld-inevitable
question: "Why is late data a certainty rather than an edge case you might avoid with careful engineering?"
options:
  - text: "Because the watermark must be finite (you cannot wait forever to close a window) while real sources can be slower than any finite bound (a device can be offline longer than any B you would set), so some events are guaranteed to land behind the mark"
    correct: true
  - text: "Because clocks on different machines drift, and drift always produces late events no matter how the pipeline is built"
    correct: false
  - text: "Because TCP reorders packets, so events always arrive out of order by at least one position"
    correct: false
  - text: "It is not a certainty; a correctly tuned watermark bound eliminates late data entirely"
    correct: false
explain: "The two commitments that make late data unavoidable are both ones you already accepted. You cannot wait forever, so the watermark is finite. And a source can be delayed longer than any finite bound you dare to choose -- a phone offline for an hour beats any bound tuned for ordinary jitter. A finite bound meeting an unbounded possible delay guarantees that some events arrive behind the mark. No tuning removes that; it only changes how often it happens."
```

```quiz
id: ld-choices
question: "A live dashboard shows approximate request volume and must stay low-latency, but the business also runs monthly billing that must not lose a single event. Which handling strategy fits each?"
options:
  - text: "The dashboard can drop late events (counting the drops), while billing needs allowed lateness or a side output so late events are folded in or reconciled rather than lost"
    correct: true
  - text: "Both should drop late events, because a single consistent policy is always simpler to reason about"
    correct: false
  - text: "Both should use allowed lateness, because re-emitting corrected results is always the safest default"
    correct: false
  - text: "The dashboard should use a side output and billing should drop, since billing can tolerate small errors but dashboards cannot"
    correct: false
explain: "The choice follows the cost of being wrong. A dashboard that is a few percent low for a moment is fine, so dropping is acceptable -- but count the drops so a bulk-offline source cannot silently blow the error up. Billing cannot lose events, so it needs either allowed lateness, which keeps the window open and re-emits a corrected total, or a side output that diverts late events to a reconciliation path. Matching the strategy to the tolerance is the whole skill; there is no one policy that is right for both."
```

```quiz
id: ld-retraction
question: "You choose allowed lateness for window 0. It emits a count of two on time, then re-emits five when the stragglers arrive. What must be true of everything downstream for this to be correct?"
options:
  - text: "Every downstream consumer and sink must be able to handle a result that changes -- the earlier answer of two is superseded by five -- rather than treating the first emission as final"
    correct: true
  - text: "Downstream must ignore all but the first emission, since the on-time pane is the authoritative result"
    correct: false
  - text: "Downstream must sum the panes, so the window's total becomes two plus five, or seven"
    correct: false
  - text: "Nothing special is required; allowed lateness is transparent to consumers"
    correct: false
explain: "Allowed lateness makes a window emit a refinement: the later pane replaces the earlier answer, it does not add to it, so the correct total is five, not seven. That only works if every consumer treats emissions as revisable -- a sink that wrote two as final and cannot update it will be permanently wrong, and one that naively sums the panes will be wrong in the other direction. Re-emission buys completeness only if the whole downstream path understands that an answer can change."
```
