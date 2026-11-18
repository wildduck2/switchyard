---
id: the-two-times
title: "The two times"
summary: "Every event in a stream carries two clocks that almost never agree: the event time, when the thing actually happened at the source, and the processing time, when your stream processor finally saw it. The gap between them is not noise you can average away -- it is caused by batching, retries, queues, backfills and devices that were offline, and it can be seconds or days. This lesson makes the two clocks diverge on a fixed dataset and shows that the same ten events, grouped by the same five-second windows, give completely different answers depending on which clock you window by. Only one of those answers is about the world; the other is about your infrastructure."
minutes: 28
objectives:
  - "Define event time and processing time and name the forces that pull them apart"
  - "Show that windowing by processing time answers a question about your pipeline, not about the world"
  - "Window one fixed dataset by both clocks and watch the counts diverge"
  - "Explain why the skew between the two clocks is unbounded and cannot be assumed small"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
  - title: "The world beyond batch: Streaming 101 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-101/
resources:
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
    kind: reference
    note: "The paper that named event time, processing time and the skew between them, and built windowing on top of the distinction."
---

A batch job has one clock. You run it at midnight over yesterday's data, every record is already
sitting in the file, and the only time that matters is the timestamp written inside each record. A
stream processor has two clocks, and keeping them straight is the whole discipline of this part of
the course.

The first clock is **event time**: the instant the thing actually happened, out in the world, at the
source. A user tapped *buy* at 12:00:03. A sensor read 21 degrees at 12:00:03. That time is stamped
into the event at its origin and travels with it forever; it is a fact about the world and it never
changes no matter how long the event takes to reach you.

The second clock is **processing time**: the instant your stream processor observed the event and
got to work on it. The tap that happened at 12:00:03 might be seen by your consumer at 12:00:04, or
at 12:07, or -- if the phone was in airplane mode -- at 14:30 the next afternoon when it finally
reconnected and flushed its buffer. Processing time is a fact about your infrastructure, and it is
whatever the wall clock on the machine happens to say when the event arrives.

These two clocks diverge, always, and the gap is called **skew**. It is tempting to treat the skew
as small and bounded -- "events arrive a second or two late, we can ignore it" -- and that
assumption is the source of a large fraction of the wrong numbers in production analytics. The skew
is caused by things that are not small and not bounded:

- **The network**, which delays and reorders packets, so events do not even arrive in the order they
  happened.
- **Queues and brokers**, where an event can sit behind a backlog for as long as the backlog takes
  to drain.
- **Batching**, where a client or an agent holds events and ships them in groups to save round
  trips, so a whole batch lands at once carrying a spread of event times.
- **Retries**, where a failed send is attempted again later, moving the event's arrival arbitrarily
  far into the future.
- **Offline sources**, the worst case: a phone, a car, a point-of-sale terminal that loses
  connectivity and buffers events for minutes, hours or days, then uploads the lot the moment it
  comes back.
- **Backfill and reprocessing**, where you deliberately replay last month's data through today's
  pipeline, so event time is a month behind processing time on purpose.

```mermaid
flowchart LR
  E["Event happens<br/>event_time = 12:00:03"] --> N[Network]
  N --> Q[Broker / queue]
  Q --> B[Client batching]
  B --> R[Retry on failure]
  R --> P["Processor sees it<br/>processing_time = 14:30:00"]
  E -. "skew = 2h 29m 57s" .- P
```

## Why the choice of clock changes the answer

Here is the trap, stated plainly. You want to answer a question that sounds innocent: *how many
events happened in each five-second window?* That question is about event time -- it is about the
world. But the easiest thing for a stream processor to do is to bucket events by the clock on its own
wall, which is processing time. And those two give different answers for the same data, because the
skew shoves events into the wrong buckets.

Build a tiny, fixed dataset so the divergence is exact rather than hand-waved. Ten events, one column
for the event time and one for the time the processor saw it, both in whole seconds to keep the
arithmetic in your head. Nine of the ten arrive promptly. Three of them -- the events that happened
at seconds 2, 3 and 4 -- came from a device that was offline and did not upload until second 20.

```console runnable
$ mkdir -p ~/lab/event-time/two && cd ~/lab/event-time/two
$ printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > events.tsv
$ cat events.tsv
0	1
1	2
2	20
3	20
4	20
5	6
6	7
7	8
8	9
9	10
```

The columns are `event_time` and `processing_time`. Read the file as a story: the event at event
time 2 was not seen until processing time 20, and the same for 3 and 4. Everything else was seen
within a second of happening.

Now window it by **event time** -- the true question. Five-second tumbling windows means window 0
covers event times 0 through 4, window 5 covers 5 through 9. Group on the first column:

```console runnable
$ awk -F'\t' '{w=int($1/5)*5; c[w]++} END{for(w in c) print w"|"c[w]}' events.tsv | sort -n
0|5
5|5
```

The world's answer is five events in window 0 and five in window 1, because that is genuinely how the
events are distributed in time: one per second, ten seconds, two windows. Now ask the same pipeline
the same question but let it bucket by the clock on its own wall -- window on the **second** column:

```console runnable
$ awk -F'\t' '{w=int($2/5)*5; c[w]++} END{for(w in c) print w"|"c[w]}' events.tsv | sort -n
0|2
5|4
10|1
20|3
```

This is a different set of numbers for the identical ten events. Processing-time window 0 (the wall
clock's first five seconds) holds only two events, because only the events seen at processing times 1
and 2 had arrived yet. Window 5 holds four. And a window that does not correspond to anything that
happened in the world -- the one starting at processing time 20 -- holds three events, the offline
batch, all dumped into a bucket more than fifteen seconds after they actually occurred.

The two results side by side:

| window start | by event time (the world) | by processing time (your pipeline) |
|---|---|---|
| 0  | 5 | 2 |
| 5  | 5 | 4 |
| 10 | - | 1 |
| 20 | - | 3 |

The event-time result is a property of the data and would be the same no matter when you ran the
job, how fast your network was, or whether that one device was offline. The processing-time result is
a property of this run on this day on this infrastructure; run it again with the device online and you
get yet another shape. If the question is "how many purchases happened between 12:00 and 12:05," the
processing-time answer is simply wrong, and wrong in a way no amount of re-running fixes, because it
is answering a different question: "how many purchase events did my consumer happen to receive in a
five-second slice of its own afternoon."

## When processing time is the right clock

Processing time is not a mistake you should always avoid; it is the correct clock for a narrow set of
questions, the ones that really are about your infrastructure. *How many events did we ingest per
second last hour?* is a processing-time question -- it is about load on your pipeline, and the whole
point is to see the offline batch as a spike at processing time 20, because that spike is a real event
in the life of your system. *What is our current ingestion lag?* is processing time minus event time,
which needs both clocks. The rule is not "always use event time." The rule is: know which clock your
question is about, and window by that one. Almost every question a user or an analyst asks is about
the world, which means event time, which means you have to confront the skew rather than wish it away.

Processing time has exactly one genuine advantage, and it is why naive pipelines reach for it: it is
*complete the instant it passes*. When your wall clock reads 12:00:05, the processing-time window that
ends at 12:00:05 is finished, by definition, because no event can arrive with a processing time in the
past. Event-time windows have no such luxury. When is event-time window 0 (seconds 0 to 4) finished?
You saw events 0 and 1 almost immediately, but events 2, 3 and 4 did not show up until processing time
20. If you had closed the window at processing time 6 you would have reported two and been wrong by
three. The entire problem of knowing *when an event-time window is safe to close* is the subject of
the next lesson, and the answer -- the watermark -- is a guess, for exactly the same reason a timeout
is a guess: you cannot tell a laggard event that is still coming from one that will never come.

## Practice

```task
id: xt-two-clocks-diverge
title: "Window one dataset by both clocks"
goal: |
  Work in `/home/learner/lab/event-time/diverge`. The setup has written `events.tsv`: ten events, a
  `processing_time` for each, one tab-separated line per event, event time in the first column and the
  time the processor saw it in the second. Three events -- the ones at event times 2, 3 and 4 -- came
  from an offline device and were not seen until processing time 20.

  Window the data two ways with five-second tumbling windows and write two files:

  1. `by_event.txt`: one line per non-empty window as `window_start|count`, bucketed by the event-time
     column, sorted by window start ascending.
  2. `by_proc.txt`: the same, bucketed by the processing-time column.

  A five-second tumbling window puts a time `t` in the window whose start is `int(t/5)*5`, so event
  times 0 through 4 share window 0 and 5 through 9 share window 5.
folder: /home/learner/lab/event-time/diverge
setup: |
  mkdir -p /home/learner/lab/event-time/diverge
  rm -f /home/learner/lab/event-time/diverge/*.txt
  printf '0\t1\n1\t2\n2\t20\n3\t20\n4\t20\n5\t6\n6\t7\n7\t8\n8\t9\n9\t10\n' > /home/learner/lab/event-time/diverge/events.tsv
hints:
  - "Bucket a time into its window start with int(t/5)*5 in awk; accumulate counts in an array keyed by the window start."
  - "Use the first column for by_event.txt and the second column for by_proc.txt; everything else about the two commands is identical."
  - "Pipe the awk output through `sort -n` so the window starts come out in order, then redirect to the file."
checks:
  - name: "By event time, the world splits evenly into two windows"
    run: cd /home/learner/lab/event-time/diverge && test -s by_event.txt && cat by_event.txt
    expect: |
      0|5
      5|5
  - name: "By processing time, the same events land in four different buckets"
    run: cd /home/learner/lab/event-time/diverge && test -s by_proc.txt && cat by_proc.txt
    expect: |
      0|2
      5|4
      10|1
      20|3
  - name: "The two clocks disagree about window 0"
    run: cd /home/learner/lab/event-time/diverge && e=$(awk -F'|' '$1==0{print $2}' by_event.txt) && p=$(awk -F'|' '$1==0{print $2}' by_proc.txt) && test "$e" != "$p" && echo "DIVERGE $e vs $p"
    expect: "DIVERGE 5 vs 2"
solution: |
  cd /home/learner/lab/event-time/diverge
  awk -F'\t' '{w=int($1/5)*5; c[w]++} END{for(w in c) print w"|"c[w]}' events.tsv | sort -n > by_event.txt
  awk -F'\t' '{w=int($2/5)*5; c[w]++} END{for(w in c) print w"|"c[w]}' events.tsv | sort -n > by_proc.txt
```

```quiz
id: tt-two-clocks
question: "A user taps buy at 12:00:03 on a phone in airplane mode; the phone reconnects and uploads the event at 14:30:00, when your consumer processes it. What are the event time and the processing time?"
options:
  - text: "Event time is 12:00:03 and processing time is 14:30:00; the event time is a fact about the world fixed at the source, the processing time is whatever your wall clock said when you saw it"
    correct: true
  - text: "Event time is 14:30:00 and processing time is 12:00:03; the processor assigns the earlier time because it corrects for the delay"
    correct: false
  - text: "Both are 12:00:03, because a correct system stamps the event once at the source and never changes it"
    correct: false
  - text: "Both are 14:30:00, because the event does not exist from the system's point of view until it is received"
    correct: false
explain: "Event time is stamped at the origin and travels with the event unchanged -- the tap happened at 12:00:03 and that is true forever. Processing time is read from the processor's own wall clock at the moment of observation, which here is 14:30:00. The gap of two and a half hours is the skew, and it exists precisely because the source was offline; nothing in the pipeline can shrink it after the fact."
```

```quiz
id: tt-which-question
question: "You window the ten-event dataset by processing time and report two events in the first five-second window, where windowing by event time reports five. An analyst asks which number is correct for 'how many events happened in the first five seconds.' What do you tell them?"
options:
  - text: "Five. That question is about the world, so it is an event-time question; the processing-time count of two answers a different question -- how many events the consumer happened to receive in a five-second slice of its own clock"
    correct: false
  - text: "Five is correct, and the processing-time number is simply a bug that a faster network would fix"
    correct: false
  - text: "Five is the answer to the question asked; the two is a correct answer to a different question (ingestion in a processing-time slice), and no faster network changes that, because the offline batch is intrinsic to the data"
    correct: true
  - text: "Two, because you can only count events you have actually received, so the processing-time number is the only honest one"
    correct: false
explain: "The analyst's question -- what happened in the world in a span of real time -- is an event-time question, and the honest answer is five. The processing-time count of two is not wrong in general; it correctly answers 'how many events did my consumer see in the first five seconds of its run.' The trap is using one to answer the other. And a faster network would not help: the three late events came from an offline device, so their arrival is bounded by when the device reconnected, not by your bandwidth."
```

```quiz
id: tt-skew-unbounded
question: "Why is it dangerous to design a pipeline on the assumption that the skew between event time and processing time is small, say a few seconds?"
options:
  - text: "Because skew is caused by queues, retries, backfills and offline sources, none of which are bounded by a small constant; one buffered mobile device or one replay of last month's data produces skew of hours or days"
    correct: true
  - text: "Because the skew is always exactly zero on a correctly configured system, so any non-zero value indicates a misconfiguration to fix"
    correct: false
  - text: "Because a small skew makes processing-time and event-time windows identical, which hides real bugs in the data"
    correct: false
  - text: "Because the skew grows without limit over time on every pipeline, so a few seconds today becomes hours tomorrow regardless of the workload"
    correct: false
explain: "The forces that create skew are not small-constant phenomena. A mobile client in a tunnel buffers for the length of the tunnel; a broker backlog lasts as long as it takes to drain; a deliberate backfill sets event time a month behind on purpose. Any one of these produces skew measured in hours or days. A pipeline that assumes a few seconds will silently drop or misbucket every event that exceeds the assumption, and it will look fine in testing where nothing was ever offline."
```
