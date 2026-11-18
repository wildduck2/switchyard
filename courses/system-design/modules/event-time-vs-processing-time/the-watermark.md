---
id: the-watermark
title: "The watermark"
summary: "An event-time window cannot be closed on a wall clock, because the events that belong in it may still be in flight. The watermark is how a stream processor decides anyway: it is a moving assertion in event time that says 'I believe I have now seen every event with an event time at or below this mark.' This lesson defines the watermark as a belief rather than a fact, builds a heuristic watermark from a real event stream with the bounded-out-of-orderness rule, watches it advance as events arrive, and shows the trade-off baked into it -- advance it eagerly and you close windows before the stragglers land, advance it cautiously and every result is late."
minutes: 30
objectives:
  - "Define a watermark as the system's belief about how far event time has progressed, not a fact"
  - "Compute a heuristic watermark from an event stream with the max-seen-minus-bound rule"
  - "Use a watermark to decide when an event-time window is safe to close"
  - "Explain the eager-versus-cautious trade-off and why a perfect watermark is impossible"
sources:
  - title: "The world beyond batch: Streaming 102 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-102/
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
    kind: book
    note: "Chapter 11 covers event time, windows and the problem of knowing when a window is complete."
---

The previous lesson ended on an uncomfortable question. You want to count events per five-second
event-time window, which is the right question about the world. But a window covers a span of event
time, and events belonging to that span can arrive at any processing time -- the offline batch landed
fifteen seconds after it happened. So *when is an event-time window finished?* On a wall clock there
is no answer: processing time can run to infinity and a straggler from window 0 might still be out
there.

A stream processor cannot wait forever, so it does the only thing it can: it makes a decision, and
owns that the decision might be wrong. That decision is the **watermark**. A watermark is a value in
*event time* that flows through the pipeline alongside the data, and it carries a single claim:

> I believe I have now seen every event whose event time is at or below W.

Read that carefully, because every word of it is chosen. It is a **belief**, not a measurement. It is
about **event time**, not processing time -- the watermark is itself a timestamp from the world's
clock, a moving low mark that says how far along the world's timeline the processor thinks it has
reached. And it is the trigger for action: when the watermark passes the end of an event-time window,
the processor concludes that window is complete and emits its result.

This is the same shape as the timeout from the partial-failure lesson, and the resemblance is not a
coincidence. A timeout says "I have waited long enough that I will assume the node is dead." A
watermark says "event time has advanced far enough that I will assume no earlier events are still
coming." Both are guesses forced by the same underlying fact: you cannot distinguish a message that
is merely slow from one that will never arrive. A straggler event and a lost event produce the same
silence, so any rule for declaring "we are done with that span of time" is a heuristic, never a
certainty.

## Building a heuristic watermark

A **perfect watermark** -- one that is exactly the event time below which no future event will ever
appear -- would require knowing the future, which you do not. So in practice you build a **heuristic
watermark** from what you have observed. The most common rule, the one worth knowing cold, is
*bounded out-of-orderness*: assume events can be out of order by at most some bound `B`, and set

> W = (maximum event time seen so far) - B

The idea is a bet about the world: "I think events can run late relative to each other by up to `B`,
so once I have seen an event at event time 7 and my bound is 2, I am willing to believe nothing below
5 is still coming." The bound `B` is the single knob, and the whole trade-off lives in it.

Take the same ten-event dataset from the last lesson -- the one where the events at event times 2, 3
and 4 came from an offline device and did not arrive until processing time 20. Process the events in
the order they actually arrive, which is processing-time order, and after each one recompute the
watermark with a bound of 2. Processing order is what the pipeline really sees, so sort by the second
column:

```console runnable
$ mkdir -p ~/lab/event-time/wm && cd ~/lab/event-time/wm
$ printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > events.tsv
$ sort -t"$(printf '\t')" -k2,2n -k1,1n events.tsv
0	1
1	2
5	6
6	7
7	8
8	9
9	10
2	20
3	20
4	20
```

That sorted stream is the order of arrival: event time 0 first (seen at processing time 1), then 1,
then 5, 6, 7, 8, 9, and only then the offline batch 2, 3, 4 all at processing time 20. Now fold the
watermark across that stream. Keep a running maximum event time, subtract the bound, and print the
mark after each arrival:

```console runnable
$ sort -t"$(printf '\t')" -k2,2n -k1,1n events.tsv | awk -F'\t' -v B=2 '{ if($1>m) m=$1; print $2"|"(m-B) }'
1|-2
2|-1
6|3
7|4
8|5
9|6
10|7
20|7
20|7
20|7
```

Each line is `processing_time|watermark`. The watermark starts negative -- with only event times 0
and 1 seen, the mark sits at -1 -- and then climbs as larger event times arrive: 3, 4, 5, 6, 7. It
reaches 5 the moment the event at event time 7 is processed (at processing time 8), because 7 minus
the bound of 2 is 5. The full trajectory:

| processing time | event time seen | max so far | watermark (max - 2) |
|---|---|---|---|
| 1  | 0 | 0 | -2 |
| 2  | 1 | 1 | -1 |
| 6  | 5 | 5 | 3 |
| 7  | 6 | 6 | 4 |
| 8  | 7 | 7 | **5** |
| 9  | 8 | 8 | 6 |
| 10 | 9 | 9 | 7 |
| 20 | 2 | 9 | 7 |
| 20 | 3 | 9 | 7 |
| 20 | 4 | 9 | 7 |

Notice two things. First, the watermark only ever goes up; it is monotonic by construction, because
the running maximum never decreases. A watermark that went backwards would be meaningless -- you
cannot un-believe that you have passed a point in event time. Second, the offline batch at the bottom
does nothing to the watermark at all: those events carry event times 2, 3 and 4, all well below the
running maximum of 9, so they do not raise the mark. They arrive on the wrong side of a watermark that
has already moved past them, which is exactly the definition of late data, and the subject of the next
lesson.

## Closing a window with the watermark

The point of the watermark is to fire windows. The rule is simple: an event-time window `[start,
end)` is closed and emitted the moment the watermark reaches `end`. For event-time window 0, covering
event times 0 to 4, that means the window fires when the watermark first reaches 5 -- which from the
table above happens at processing time 8, when the event at event time 7 is processed.

```mermaid
stateDiagram-v2
  [*] --> Open: window 0 created
  Open --> Open: event arrives, watermark below 5
  Open --> Fired: watermark reaches 5
  Fired --> [*]: emit count for [0,5)
```

Now the uncomfortable payoff. When window 0 fires at processing time 8, which of its events has the
processor actually seen? Only the events at event times 0 and 1 -- seen at processing times 1 and 2.
The events at 2, 3 and 4 are still sitting on an offline device and will not arrive until processing
time 20. So the window fires with a count of **two**, when the true count for that span of the world
is **five**. The watermark advanced past 5 on the strength of having seen event time 7, and the bound
of 2 was simply too small a bet for a device that was offline for eighteen seconds.

```console runnable
$ sort -t"$(printf '\t')" -k2,2n -k1,1n events.tsv | awk -F'\t' -v B=2 '
>         { if($1>m) m=$1; wm=m-B;
>           if(wm>=5 && !fired){ print "window [0,5) fires at proc="$2", watermark="wm; fired=1 } }'
window [0,5) fires at proc=8, watermark=5
```

This is not a bug in the watermark; it is the watermark doing its job. It was asked to guess when
event time had moved past 5, and with the information available -- and a bound of 2 -- that guess was
reasonable and wrong. The alternative is worse: a processor that refuses to guess never closes any
window and emits nothing, forever.

## The knob and the trade-off

Everything about a watermark reduces to the bound `B`, and `B` is a direct trade of **completeness**
against **latency**.

Make `B` small (eager): the watermark races ahead, windows close quickly, results come out with low
latency -- and stragglers routinely land after their window has already fired, so the results are
incomplete. Our bound of 2 closed window 0 at processing time 8 and missed three of its five events.

Make `B` large (cautious): the watermark hangs back, windows stay open longer, more late events make
it in before the window fires -- and every result is delayed by the full bound even when nothing is
actually late. If we had set `B` to, say, 19, the watermark would not have reached 5 until the
offline batch pushed... except the offline batch carries low event times and never raises the maximum,
so no finite bound built from *observed event times* catches a device that was simply absent. A larger
bound buys you ordinary network jitter; it cannot buy you a source that produced no events to raise
the mark. That is the honest limit of a heuristic watermark, and it is why the next lesson is about
handling the late data that *will* arrive no matter how you tune the bound.

```mermaid
flowchart LR
  subgraph eager[Small bound]
    E1[Windows close fast] --> E2[Low latency]
    E2 --> E3[Stragglers missed]
  end
  subgraph cautious[Large bound]
    C1[Windows stay open] --> C2[More completeness]
    C2 --> C3[Every result delayed]
  end
```

There is no bound that gives you both low latency and completeness, because the two are in genuine
tension: being more complete means waiting longer, and waiting longer is latency. Production systems
pick a bound that is good enough for the common case and then add a separate mechanism -- allowed
lateness, side outputs, retractions -- to deal with the events that fall outside it. The watermark is
the fast, usually-right answer; the late-data machinery is the correction. Build both, because the
watermark alone is a guess and the whole lesson is that the guess is sometimes wrong.

## Practice

```task
id: xw-build-a-watermark
title: "Fold a heuristic watermark across a stream"
goal: |
  Work in `/home/learner/lab/event-time/watermark`. The setup has written `events.tsv`: ten events,
  tab-separated, event time in the first column and processing time in the second. The events at event
  times 2, 3 and 4 arrive late, at processing time 20.

  Build the bounded-out-of-orderness watermark with a bound of 2 and prove when window 0 closes. Write
  two files:

  1. `wm.txt`: process the events in processing-time order and emit one line per event as
     `processing_time|watermark`, where the watermark after each event is `(max event time seen so
     far) - 2`.
  2. `fire.txt`: one line, `window|watermark|count`, describing event-time window 0 (event times 0 to
     4): the window start `0`, the watermark value at the instant it first reaches 5, and the number of
     that window's events the processor has actually seen at that instant (events whose event time is
     below 5 and whose processing time is at or before the processing time when the watermark hit 5).

  The watermark is monotonic because the running maximum never decreases; the late batch carries low
  event times, so it does not raise the mark.
folder: /home/learner/lab/event-time/watermark
setup: |
  mkdir -p /home/learner/lab/event-time/watermark
  rm -f /home/learner/lab/event-time/watermark/*.txt
  printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > /home/learner/lab/event-time/watermark/events.tsv
hints:
  - "Sort into arrival order with `sort -t<tab> -k2,2n -k1,1n`; the tab for -t comes from `printf '\\t'`."
  - "Fold with awk: keep a running max m, and after each line print the processing time, a pipe, and m minus the bound."
  - "Window 0 fires when the watermark first reaches 5, which happens at processing time 8; count the window-0 events (event time below 5) whose processing time is 8 or less."
checks:
  - name: "The watermark trajectory climbs monotonically and plateaus at 7"
    run: cd /home/learner/lab/event-time/watermark && test -s wm.txt && cat wm.txt
    expect: |
      1|-2
      2|-1
      6|3
      7|4
      8|5
      9|6
      10|7
      20|7
      20|7
      20|7
  - name: "Window 0 fires at watermark 5 having seen only two of its five events"
    run: cd /home/learner/lab/event-time/watermark && test -s fire.txt && cat fire.txt
    expect: "0|5|2"
solution: |
  cd /home/learner/lab/event-time/watermark
  TAB=$(printf '\t')
  sort -t"$TAB" -k2,2n -k1,1n events.tsv | awk -F'\t' -v B=2 '{ if($1>m) m=$1; print $2"|"(m-B) }' > wm.txt
  sort -t"$TAB" -k2,2n -k1,1n events.tsv | awk -F'\t' -v B=2 '
        { if($1>m) m=$1; wm=m-B;
          if($1<5 && $2<=8) seen++;
          if(wm>=5 && !done){ print "0|"wm"|"seen; done=1 } }' > fire.txt
```

```quiz
id: wm-definition
question: "What exactly does a watermark of value 5 assert?"
options:
  - text: "The processor believes it has now seen every event whose event time is at or below 5, so any window ending at or before 5 can be closed"
    correct: true
  - text: "The processing-time clock has reached 5, so five seconds of wall-clock time have elapsed since the job started"
    correct: false
  - text: "Exactly five events have been received so far and are ready to be windowed"
    correct: false
  - text: "No event with an event time above 5 will ever arrive, which the processor has verified"
    correct: false
explain: "A watermark is a position in event time carrying a belief: everything up to and including that event time is assumed to have arrived. It says nothing about processing time, nothing about how many events there are, and it makes no claim about events above the mark -- those are still expected. Crucially it is a belief, not a verified fact, because verifying it would require knowing that no straggler is still in flight, which is exactly what you cannot know."
```

```quiz
id: wm-heuristic
question: "With the bounded-out-of-orderness rule W = max_event_time_seen - B and a bound B of 2, the processor has seen event times 0, 1, 5, 6 and 7 (in arrival order). What is the watermark, and what does it do to event-time window 0 covering event times 0 to 4?"
options:
  - text: "The watermark is 5 (7 minus 2), which reaches the end of window 0, so the window closes and emits even though the events at event times 2, 3 and 4 have not arrived yet"
    correct: true
  - text: "The watermark is 7, the maximum event time seen, so window 0 closed two steps ago"
    correct: false
  - text: "The watermark is 2, because the earliest unseen event time is 2, so window 0 stays open"
    correct: false
  - text: "The watermark cannot be computed until all ten events have been seen"
    correct: false
explain: "The rule subtracts the bound from the maximum event time observed, so 7 minus 2 gives 5. Window 0 ends at 5, and a window closes when the watermark reaches its end, so it fires now -- with only the events at event times 0 and 1 present, because 2, 3 and 4 came from an offline device and have not arrived. The bound of 2 was a bet that events run at most 2 out of order, and that bet is wrong for a source that was offline for far longer."
```

```quiz
id: wm-tradeoff
question: "Why can you not simply choose a watermark bound that gives both low latency and complete results?"
options:
  - text: "Because completeness and latency are in direct tension: waiting longer before closing a window catches more late events but delays every result, including the ones with nothing late in them"
    correct: true
  - text: "Because the bound must always equal the network round-trip time, which is fixed by the hardware"
    correct: false
  - text: "Because a watermark can only ever move in whole-second steps, so fine tuning is impossible"
    correct: false
  - text: "Because low latency requires processing time and completeness requires event time, and a pipeline can use only one clock at a time"
    correct: false
explain: "A small bound closes windows fast (low latency) but misses stragglers (incomplete); a large bound waits for stragglers (complete) but delays every result by the full bound even when nothing is late. The two goals pull in opposite directions, so there is no single bound that wins both. Real systems pick a bound that is right for the common case and add allowed lateness or side outputs to correct the events that fall outside it -- the fast guess plus a separate correction path."
```

```quiz
id: wm-like-timeout
question: "The lesson compares a watermark to a timeout. What is the shared underlying reason both are guesses rather than measurements?"
options:
  - text: "You cannot distinguish a message that is merely slow from one that will never arrive, so any rule for declaring 'we are done waiting' -- whether for a reply or for a span of event time -- is a heuristic"
    correct: true
  - text: "Both are configured in milliseconds, and millisecond precision is never exact on real hardware"
    correct: false
  - text: "Both are set by the operator rather than computed, and anything a human sets is a guess"
    correct: false
  - text: "Both can be eliminated entirely by using a faster network, which removes the need to guess"
    correct: false
explain: "A timeout declares a node dead because silence could mean dead or merely slow, and those are indistinguishable from a distance. A watermark declares a span of event time complete because a missing event could be gone for good or still in flight, and those are indistinguishable too. The same impossibility -- telling slow from never -- forces both into being tunable guesses, and a faster network narrows the gap but never closes it, because an offline source produces silence no bandwidth can fill."
```
