---
id: tumbling-sliding-session
title: "Tumbling, sliding, session"
summary: "An unbounded stream has no end at which to compute a total, so you chop it into windows -- finite spans of event time you can close and answer. There are three shapes worth knowing, and the choice between them is not cosmetic: tumbling windows tile event time into fixed, non-overlapping blocks and put each event in exactly one; sliding windows are fixed-size but overlap, so one event lands in several and a moving average becomes possible; session windows have no fixed size at all, they grow to fit a burst of activity and close on a gap of silence. This lesson windows one event stream all three ways on the same data and reads the different answers out, so you can see why a burst that a tumbling grid chops in half stays whole in a session."
minutes: 30
objectives:
  - "Explain why windowing is the thing that lets an unbounded stream produce a finite answer"
  - "Assign events to tumbling, sliding and session windows and read the counts out"
  - "Compute a sliding window as size plus slide, and see each event counted in several windows"
  - "Define a session window by its inactivity gap and show it hold a burst that a fixed grid splits"
  - "Pick the window shape from the question being asked, not out of habit"
sources:
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
  - title: "The world beyond batch: Streaming 101 (Tyler Akidau)"
    url: https://www.oreilly.com/radar/the-world-beyond-batch-streaming-101/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
    kind: book
    note: "Chapter 11 covers windowing and the three window types over an event-time stream."
  - title: "Streaming Systems (Akidau, Chernyak, Lax)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "Chapter 1 lays out tumbling (fixed), sliding and session windows as answers to where in event time."
---

A batch job has the luxury of an end. The file stops, you have read every row, and you can compute a
total because there is nothing left that could change it. A stream has no end. Events keep arriving,
and the question "how many events were there?" has no answer, because the honest answer is "so far,
this many, and more are coming." To get a finite answer out of an infinite stream you have to draw a
boundary and say *within this span, the answer is settled*. That boundary is a **window**, and
windowing is the single idea that makes aggregation over a stream possible at all.

A window is a span of event time with a rule for which events belong to it. Formally it is a function
from an event's event time to a set of window keys: given an event, which windows does it land in?
Once you have that function, every aggregation you know from batch -- count, sum, average, top-k --
runs per window, and each window closes and emits when its span is complete. The watermark from the
last part is what decides *when* a window is complete; this lesson is about the shapes of the windows
themselves, and there are three you need to know cold.

## One stream, three ways to cut it

Use a single stream of event times for the whole lesson, so the three window shapes are compared on
the exact same data. Eight events, by event time:

```console runnable
$ mkdir -p ~/lab/windowing/shapes && cd ~/lab/windowing/shapes
$ printf '5\n7\n8\n9\n11\n12\n30\n31\n' > events.txt
$ cat events.txt
5
7
8
9
11
12
30
31
```

Read the shape of that data before windowing it. There is a dense burst from event time 5 to 12 --
six events close together -- then a long silence, then a small burst at 30 and 31. Any sensible
windowing should say something about "a burst, then quiet, then another burst." Watch how much of
that each window shape preserves.

## Tumbling windows: tile event time, each event once

A **tumbling window** (also called a fixed window) cuts event time into contiguous, equal-size,
non-overlapping blocks. With a size of 10, the windows are `[0,10)`, `[10,20)`, `[20,30)`, `[30,40)`,
and so on forever. The assignment function is a single floor division: an event at event time `e`
belongs to the one window starting at `floor(e / size) * size`. Every event lands in exactly one
window, which is the defining property -- the windows tile the timeline with no gaps and no overlap.

```console runnable
$ cd ~/lab/windowing/shapes
$ awk -v W=10 '{ print int($1/W)*W }' events.txt | sort -n | uniq -c | awk '{ print $2"|"$1 }'
0|4
10|2
30|2
```

That prints `window_start|count`. The burst from 5 to 12 does not survive intact: events 5, 7, 8 and
9 fall in `[0,10)` and events 11 and 12 fall in `[10,20)`, so the grid chops one burst of six into a
four and a two. The window `[20,30)` has no events and does not appear at all -- tumbling windows are
only emitted when something lands in them. Events 30 and 31 give `[30,40)` a count of two.

```mermaid
flowchart LR
  subgraph W0["window [0,10)"]
    A["5, 7, 8, 9"]
  end
  subgraph W1["window [10,20)"]
    B["11, 12"]
  end
  subgraph W3["window [30,40)"]
    C["30, 31"]
  end
  A -->|count 4| R0[emit]
  B -->|count 2| R1[emit]
  C -->|count 2| R3[emit]
```

The invariant worth holding onto: the counts across all tumbling windows sum to the number of events,
because every event is in exactly one window. Here that is 4 + 2 + 2 = 8. Tumbling windows are the
right tool when you want a clean partition of time -- hourly totals, daily active users, a billing
period -- where each event must be counted once and only once.

## Sliding windows: fixed size, overlapping, each event several times

A **sliding window** (or hopping window) keeps the fixed size but adds a second parameter, the
**slide** (or period): how far apart the window starts are. A window of size 10 that slides every 5
starts at `0, 5, 10, 15, ...`, and because the size is larger than the slide, consecutive windows
overlap. An event now belongs to every window whose span covers its event time -- with size 10 and
slide 5 that is two windows for every event, because `size / slide = 2`.

```console runnable
$ cd ~/lab/windowing/shapes
$ awk -v S=10 -v P=5 '{ e=$1; s=int(e/P)*P; while (s>e-S) { print s; s-=P } }' events.txt \
    | sort -n | uniq -c | awk '{ print $2"|"$1 }'
0|4
5|6
10|2
25|2
30|2
```

The inner loop walks every window start `s` that covers the event (`s <= e < s+size`), which for this
geometry is two starts per event. The output shows the overlap directly. Window `[5,15)` catches the
whole dense burst -- 5, 7, 8, 9, 11, 12 -- for a count of six, the thing the tumbling grid split in
half. That is the point of a sliding window: by overlapping, it can center a span on a burst that a
fixed grid would cut, which is exactly what a moving average or a "requests in the last 10 seconds,
updated every 5" needs.

```mermaid
flowchart TB
  E["event at event time 11"] --> W1["window [5,15)"]
  E --> W2["window [10,20)"]
  N["one event, two windows:<br/>size 10, slide 5 means size/slide = 2 overlaps"]
```

The cost is in that same sentence. Each event is now counted in two windows, so the counts across all
sliding windows sum to twice the number of events: 4 + 6 + 2 + 2 + 2 = 16, which is 2 x 8. Make the
slide smaller relative to the size and the overlap -- and the per-event work, and the state the
processor holds -- grows in proportion. A sliding window of size one hour that slides every second is
3600 windows per event, which is a real and common way to melt a stream processor. Choose the slide
for the resolution you actually need.

## Session windows: no fixed size, closed by a gap

The first two windows impose a grid the data knows nothing about. A **session window** does the
opposite: it has no fixed size and no fixed boundaries. A session is a run of events with no gap
larger than a configured **inactivity gap**; the moment event time goes quiet for longer than the
gap, the session closes, and the next event starts a fresh one. The window grows to fit the activity
rather than forcing the activity into a window.

```console runnable
$ cd ~/lab/windowing/shapes
$ sort -n events.txt | awk -v G=5 '
>     NR==1 { s=$1; last=$1; c=1; next }
>     { if ($1-last>G) { print s"|"last"|"c; s=$1; c=1 } else { c++ } last=$1 }
>     END { print s"|"last"|"c }'
5|12|6
30|31|2
```

That prints `session_start|session_end|count`. With a gap of 5, the events from 5 to 12 are one
session -- every consecutive gap inside it (5 to 7, 7 to 8, ... 11 to 12) is at most 5, so nothing
breaks it -- and it holds all six events. Then the jump from 12 to 30 is a gap of 18, far larger than
5, so the session closes and 30, 31 open a second session of two. The burst that tumbling split into
4 and 2, and that sliding could only recover by overlapping, the session holds whole in one window
because that is what sessions are built to do.

```mermaid
stateDiagram-v2
  [*] --> Open: first event opens a session
  Open --> Open: next event within gap G, extend session
  Open --> Closed: gap larger than G, no event
  Closed --> [*]: emit session, next event opens a new one
```

Sessions are the natural shape for anything driven by bursts of human or device activity: a user's
visit to a site (clicks until they go idle for 30 minutes), a vehicle's trip, a conversation. You do
not know in advance how long a session will be, which is the whole point, and it is also why session
state is the trickiest to manage -- a session has no fixed end, so the processor cannot free its state
until the gap elapses, and two events that arrive out of order can merge two sessions it thought were
separate.

## The same data, three answers

Lay the three results side by side and the lesson is in the contrast. The same eight events, counted
three ways:

| shape | windows and counts | each event counted | burst 5..12 |
|---|---|---|---|
| tumbling (size 10) | `[0,10)=4`, `[10,20)=2`, `[30,40)=2` | once | split 4 + 2 |
| sliding (size 10, slide 5) | `[0,10)=4`, `[5,15)=6`, `[10,20)=2`, `[25,35)=2`, `[30,40)=2` | twice | whole in `[5,15)` |
| session (gap 5) | `5..12=6`, `30..31=2` | once | whole in one session |

None of these is the right answer in the abstract; each is the right answer to a different question.
If you want hourly billing where every event counts once, tumbling. If you want a smoothed "rate over
the last N seconds" that updates more often than N, sliding. If you want to measure bursts of activity
whose length you cannot predict, session. The most common mistake is reaching for a tumbling window
out of habit and then being surprised when a burst that straddles a boundary shows up as two
unremarkable windows instead of one notable one. Pick the window from the shape of the question.

## Practice

```task
id: xw-window-three-ways
title: "Window one stream three ways"
goal: |
  Work in `/home/learner/lab/windowing/threeways`. The setup has written `events.txt`: eight event
  times, one per line -- a dense burst from 5 to 12, then a gap, then 30 and 31.

  Window the same stream three ways and write three files. In every file the lines must be sorted by
  the window start, ascending.

  1. `tumbling.txt`: tumbling windows of size 10, one line per non-empty window as
     `window_start|count`, where the start is `floor(event_time / 10) * 10`.
  2. `sliding.txt`: sliding windows of size 10 with a slide of 5, one line per non-empty window as
     `window_start|count`. An event belongs to every window start `s` (a multiple of 5) with
     `s <= event_time < s + 10`, which is two windows per event here.
  3. `session.txt`: session windows with an inactivity gap of 5, one line per session as
     `session_start|session_end|count`. A session breaks when the gap to the next event is greater
     than 5.

  The tumbling counts must sum to 8 (each event once); the sliding counts must sum to 16 (each event
  twice).
folder: /home/learner/lab/windowing/threeways
setup: |
  mkdir -p /home/learner/lab/windowing/threeways
  rm -f /home/learner/lab/windowing/threeways/*.txt
  printf '5\n7\n8\n9\n11\n12\n30\n31\n' > /home/learner/lab/windowing/threeways/events.txt
hints:
  - "Tumbling: `awk -v W=10 '{print int($1/W)*W}'` then `sort -n | uniq -c` and swap the two columns."
  - "Sliding: for each event walk the window starts with `s=int(e/P)*P; while(s>e-S){print s; s-=P}` with S=10 and P=5, then count like the tumbling case."
  - "Session: sort by event time, carry the session start and the last event time, and break when `$1-last>5`; print the open session in END."
checks:
  - name: "Tumbling splits the burst into four and two"
    run: cd /home/learner/lab/windowing/threeways && test -s tumbling.txt && cat tumbling.txt
    expect: |
      0|4
      10|2
      30|2
  - name: "Sliding overlaps and catches the whole burst in [5,15)"
    run: cd /home/learner/lab/windowing/threeways && test -s sliding.txt && cat sliding.txt
    expect: |
      0|4
      5|6
      10|2
      25|2
      30|2
  - name: "The session holds the burst whole, then a second session"
    run: cd /home/learner/lab/windowing/threeways && test -s session.txt && cat session.txt
    expect: |
      5|12|6
      30|31|2
solution: |
  cd /home/learner/lab/windowing/threeways
  awk -v W=10 '{ print int($1/W)*W }' events.txt | sort -n | uniq -c | awk '{ print $2"|"$1 }' > tumbling.txt
  awk -v S=10 -v P=5 '{ e=$1; s=int(e/P)*P; while (s>e-S) { print s; s-=P } }' events.txt \
    | sort -n | uniq -c | awk '{ print $2"|"$1 }' > sliding.txt
  sort -n events.txt | awk -v G=5 '
    NR==1 { s=$1; last=$1; c=1; next }
    { if ($1-last>G) { print s"|"last"|"c; s=$1; c=1 } else { c++ } last=$1 }
    END { print s"|"last"|"c }' > session.txt
```

```quiz
id: win-why
question: "Why does an unbounded stream need windowing to compute an aggregate like a count, when a batch job over a file does not?"
options:
  - text: "A batch job has an end -- once the file is read, nothing more can change the total -- while a stream never ends, so you must draw a boundary in event time and declare the answer within it settled before you can emit anything"
    correct: true
  - text: "Streams cannot hold more than one value in memory, so they must be chopped into pieces small enough to fit"
    correct: false
  - text: "Windowing makes the stream faster; without it the aggregate would be computed too slowly to keep up"
    correct: false
  - text: "A batch job is also windowed, into one window per file, so there is no real difference"
    correct: false
explain: "The difference is the end. A batch total is well defined because the input is finite and complete. A stream's 'total' is never final -- more events are always possible -- so the only way to produce a finite, emittable answer is to bound a span of event time and treat it as complete once its window closes. Windowing is precisely the act of imposing that boundary, and the watermark is what decides when the boundary has been reached."
```

```quiz
id: win-tumbling-sum
question: "You count a stream with tumbling windows of size 10. Across all the windows, how do the counts relate to the number of events, and why?"
options:
  - text: "They sum to exactly the number of events, because tumbling windows tile event time with no overlap, so every event falls into exactly one window"
    correct: true
  - text: "They sum to more than the number of events, because events near a boundary are counted in both adjacent windows"
    correct: false
  - text: "They sum to fewer than the number of events, because events in an empty window are dropped"
    correct: false
  - text: "There is no fixed relationship; it depends on how the events are distributed"
    correct: false
explain: "Tumbling (fixed) windows partition the timeline: the windows are contiguous, equal-size and non-overlapping, so the assignment function sends each event to one and only one window. Summing the per-window counts therefore recovers the total event count exactly. This is the property that makes tumbling windows correct for billing-style aggregates where double-counting or dropping would be a real error."
```

```quiz
id: win-sliding-cost
question: "A sliding window has size 10 and slide 5. What is the consequence of that geometry, and what happens if you shrink the slide to 1?"
options:
  - text: "Each event lands in size/slide = 2 windows, so counts double-count on purpose; shrinking the slide to 1 puts each event in 10 windows, multiplying the per-event work and held state tenfold"
    correct: true
  - text: "Each event lands in exactly one window regardless of the slide; the slide only moves where the boundaries fall"
    correct: false
  - text: "A smaller slide reduces the work, because each window covers less time"
    correct: false
  - text: "Shrinking the slide to 1 turns it into a session window, since the windows now follow the data"
    correct: false
explain: "With size S and slide P, consecutive windows overlap and each event belongs to S/P of them -- two when S=10 and P=5, ten when P drops to 1. That overlap is the feature: it lets a sliding window center a span on a burst that a fixed grid would split, which a moving average needs. But the overlap is also the cost: the processor emits and holds state for S/P windows per event, so a fine slide over a large window is a classic way to overload a pipeline. Pick the slide for the resolution you need, not finer."
```

```quiz
id: win-session-gap
question: "A session window uses an inactivity gap of 5. The stream has events at event times 5, 7, 8, 9, 11, 12, then 30, 31. How many sessions, and why does the first burst stay in one window?"
options:
  - text: "Two sessions: 5..12 with six events and 30..31 with two. The first burst stays whole because every consecutive gap inside it is at most 5; the jump from 12 to 30 is 18, which exceeds the gap and closes the session"
    correct: true
  - text: "Four sessions, because a session can hold at most two events before it must close"
    correct: false
  - text: "One session, because all eight events are part of the same stream"
    correct: false
  - text: "Three sessions, split on the tumbling boundaries at 10, 20 and 30"
    correct: false
explain: "A session grows as long as no gap between consecutive events exceeds the inactivity gap, and closes on the first gap that does. Inside 5..12 the largest step is 2, well under 5, so all six events merge into one session; the 18-step from 12 to 30 breaks it, and 30, 31 (gap 1) form a second. Sessions follow the data instead of imposing a grid, which is exactly why they hold a burst that a tumbling window of size 10 would have split into a four and a two."
```
