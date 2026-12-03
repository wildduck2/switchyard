---
id: stream-stream-joins
title: "Stream-stream joins"
summary: "Joining two tables is easy because both tables end -- you can read all of one side before matching the other. Joining two streams is the hardest common stateful operator because neither side ends, so you can never say you have seen all of one before matching, and you cannot buffer either side forever without the state growing without bound. The answer is to join within a time bound: keep each side's recent records in a windowed buffer, match an arriving record against the other side's buffer, and evict records once they age past the window. This lesson builds exactly that join over an impression stream and a click stream, and shows the two things the bound costs you -- a match whose partner arrives too late is never emitted, and the window size trades matches caught against state held."
minutes: 30
objectives:
  - "Explain why joining two unbounded streams cannot buffer either side forever without unbounded state"
  - "Define a windowed stream-stream join: a bounded buffer per side, matched on arrival, evicted on age"
  - "Build the join over two streams and read which records matched and which fell outside the window"
  - "Show a record whose partner arrives after the window closes being dropped rather than joined"
  - "State the trade-off the window size sets: matches caught against state held and latency to a final result"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Stream Processing (Chapter 12)"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Apache Flink -- Joins in Continuous Queries"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/dev/table/sql/queries/joins/
    kind: reference
    note: "The production forms of interval and windowed joins, including how the engine bounds the state it keeps for each side."
---

A join in a batch system is a solved problem precisely because both inputs end. To join orders with
customers you can read the entire customers table into a hash table, then stream the orders past it,
and every order finds its customer because the whole customer side was available before you started.
The batch-joins module is built on that freedom: one side, or both, is finite and sits still while you
probe it.

Now make both sides streams. You are joining an **impression** stream -- an ad was shown, here is its
id and the time it was shown -- with a **click** stream -- that ad was clicked, here is its id and the
time of the click. You want, for each click, the impression it belongs to, so you can measure
click-through. Both streams are unbounded. Neither ends. And that single fact breaks the batch join in
a way no amount of cleverness fully repairs.

Here is why. A click can arrive before its impression is processed, or after. So to match an arriving
click you need the matching impression to still be available -- which means you have to *keep*
impressions around after you have seen them, because a click for an impression from a minute ago might
land now. The naive fix is to keep every impression forever in a big hash table, exactly like the
batch join. But the impression stream never ends, so "every impression forever" is a table that grows
without bound until it eats all the memory on the machine and the job dies. You cannot hold all of one
side, because one side is infinite. This is the stateful-operator problem from the last lesson in its
sharpest form: the state is not just something you must make durable, it is something that grows
forever unless you actively stop it.

```mermaid
flowchart TB
  I[impression stream, unbounded] --> J[join]
  C[click stream, unbounded] --> J
  J --> B[(buffer of recent records<br/>bounded by a time window)]
  B --> J
  J --> O[joined pairs, emitted as matches are found]
  B -.->|records older than the window| E[evicted, never matched again]
```

## Bound the join by time

The resolution is to admit you cannot keep everything and decide, deliberately, how much of the past
you are willing to hold: a **time window**. You keep each side's records in a buffer only while they
are recent -- within `W` time units of now -- and you evict anything older. An arriving record on one
side is matched against whatever is still in the other side's buffer. If the partner is still there,
you emit the join. If the partner has already aged out, there is no match, and the record goes
unjoined.

That bound is what makes the state finite. At any moment the buffer holds only the last `W` worth of
records, not the whole infinite history, so its size is governed by the rate of the stream times the
window, not by how long the job has been running. The job can run for a year and the join state stays
the same size, because the window throws away the old as fast as the new arrives.

The price is equally concrete, and it is the thing to understand: **a match whose two halves are more
than `W` apart is never emitted.** If the impression was shown and the click comes an hour later but
your window is five minutes, the impression was evicted long before the click arrived, so the join
simply does not happen. The click is not wrong, the impression was not lost -- the two were real and
genuinely related, and the join still missed them, because the operator chose a bound and that pair
fell outside it. A windowed stream-stream join is lossy by construction, and the window size is you
choosing how lossy.

## Build it

Model each stream as records of `id time`. Merge both sides into one time-ordered sequence -- which is
what the stream processor sees, records arriving in roughly time order -- and run a join with a window
`W`, buffering impressions and matching clicks against them. Eviction is driven by the time of the
record being processed: before handling a record at time `t`, drop every buffered impression older
than `t - W`.

```console runnable
$ mkdir -p ~/lab/stream/join && cd ~/lab/stream/join
$ cat > impressions.txt <<'TXT'
ad1 1
ad2 2
ad3 3
TXT
$ cat > clicks.txt <<'TXT'
ad1 3
ad3 5
ad2 100
TXT
$ echo "wrote impressions.txt and clicks.txt"
wrote impressions.txt and clicks.txt
```

The impressions happen at times 1, 2 and 3. Two of the clicks are close behind their impressions
(ad1 clicked at 3, two units after it was shown; ad3 clicked at 5, two units after), and one is far
behind (ad2 shown at 2, clicked at 100). With a window of five units, the first two should join and
ad2 should not, because by the time its click arrives at 100 the impression from time 2 is long
evicted.

```console runnable
$ cd ~/lab/stream/join
$ cat > sjoin.py <<'PY'
import sys
W = 5
events = []
for line in open("impressions.txt"):
    k, t = line.split(); events.append((int(t), "imp", k))
for line in open("clicks.txt"):
    k, t = line.split(); events.append((int(t), "clk", k))
events.sort()                               # the processor sees records in time order

imp_buf = {}                                # id -> impression time, bounded to the window
joined, dropped = [], []
for t, side, k in events:
    imp_buf = {kk: tt for kk, tt in imp_buf.items() if t - tt <= W}   # evict the aged-out
    if side == "imp":
        imp_buf[k] = t
    else:                                   # a click: match against what is still buffered
        if k in imp_buf and t - imp_buf[k] <= W:
            joined.append(k)
        else:
            dropped.append(k)
print("joined:", joined)
print("dropped:", dropped)
PY
$ python3 sjoin.py
joined: ['ad1', 'ad3']
dropped: ['ad2']
```

`ad1` and `ad3` join; `ad2` is dropped. Nothing went wrong -- ad2's impression and ad2's click are
both real and really belong together. The join missed them because the click arrived ninety-eight
units after the impression and the window only remembers five, so by time 100 the buffer had evicted
ad2 long ago. Widen `W` to 200 and ad2 would join too, at the cost of holding every impression for 200
units instead of 5. That is the entire trade in one knob.

```mermaid
sequenceDiagram
  participant S as Stream (time order)
  participant B as Impression buffer (W=5)
  participant O as Join output
  S->>B: imp ad1 at t=1
  S->>B: imp ad2 at t=2
  S->>B: imp ad3 at t=3
  S->>B: click ad1 at t=3 (ad1 still buffered, age 2)
  B->>O: join ad1
  S->>B: click ad3 at t=5 (ad3 still buffered, age 2)
  B->>O: join ad3
  Note over B: at t=100 evict all older than t-5=95; ad2 is gone
  S->>B: click ad2 at t=100 (no match in buffer)
  B->>O: drop ad2
```

## What the window is really choosing

Step back from the mechanics and the window is a single decision with three linked consequences, and
they pull against each other.

A **larger window** catches more matches, because a partner has longer to arrive before its counterpart
is evicted. But it holds more state -- the buffer now spans a larger slice of the stream -- so it costs
more memory, and it holds the possibility of a match open for longer, which means any "final" answer
that depends on the join being complete has to wait longer before it can be trusted.

A **smaller window** holds less state and lets you call a result final sooner, but it drops more real
matches, because any pair separated by more than the window is thrown away unjoined.

There is no window that is simply correct, only a window that is correct for your tolerance: how late a
click can plausibly arrive, how much memory you will spend, and how long you will wait before acting on
the result. This is the same tension the windowing-and-watermarks and event-time-vs-processing-time
modules formalize -- a watermark is exactly the system's judgment that enough time has passed that the
records outside the window are not worth waiting for. Here you are meeting that judgment in its
simplest form: a fixed bound, and the honest admission that everything outside it is lost.

```quiz
id: ss-why-bound
question: "Why can't a stream-stream join keep all of one side in a hash table the way a batch join does?"
options:
  - text: "The stream is unbounded, so keeping every record of one side means state that grows forever until the job runs out of memory and dies"
    correct: true
  - text: "Streams cannot be hashed, so a hash table is not a legal data structure for them"
    correct: false
  - text: "A batch join keeps both sides, so a stream join must keep neither"
    correct: false
  - text: "The records arrive out of order, which a hash table cannot represent"
    correct: false
explain: "A batch join can read all of the customers table into a hash table because that table ends -- it is finite and sits still. A stream never ends, so 'keep every impression forever' is a table that grows without bound as the stream runs, until it exhausts memory and the job crashes. Hashing works fine on stream records, and out-of-order arrival is handled by buffering, not by the data structure. The one unfixable fact is that one side is infinite, so you cannot hold all of it, which is exactly why the join must bound how much of the past it keeps."
```

```quiz
id: ss-windowed-def
question: "What is a windowed stream-stream join, mechanically?"
options:
  - text: "Each side's records are buffered only while they are within W time units of the current record; an arriving record matches against what is still buffered, and records older than W are evicted and never matched again"
    correct: true
  - text: "Both streams are paused every W seconds, joined as two finite batches, then resumed"
    correct: false
  - text: "Only the most recent single record of each side is kept, and a join happens only when both arrive at once"
    correct: false
  - text: "The join waits until both streams end, then matches everything within W of each other"
    correct: false
  - text: "Every record is kept, but matches more than W apart are hidden from the output"
    correct: false
explain: "The window bounds the state: each side holds only its last W worth of records, evicting anything older, so the buffer size depends on the stream rate times W rather than on how long the job has run. An arriving record is matched against whatever is still in the other side's buffer. The streams are never paused or ended -- the join is continuous and emits matches as it finds them. And evicted records are genuinely discarded, not merely hidden, which is why the join is lossy: a partner that arrives after its counterpart was evicted produces no match at all."
```

```quiz
id: ss-dropped
question: "An impression is shown at t=2 and its real click arrives at t=100, with a join window of W=5. What happens, and whose fault is it?"
options:
  - text: "No join is emitted -- the impression was evicted around t=7, long before the click arrived -- and it is nobody's fault; the operator chose a bound and this real pair fell outside it"
    correct: true
  - text: "The join is emitted late but correctly, because the operator kept the impression until its click arrived"
    correct: false
  - text: "The job crashes, because a click with no buffered impression is an error"
    correct: false
  - text: "The click is buffered until a future impression for the same id arrives and joins to that instead"
    correct: false
explain: "With W=5, before processing the click at t=100 the operator evicts every impression older than t-5=95, so the impression from t=2 is long gone and the click finds no match. The pair was real and genuinely related, and the join still missed it -- that is the lossiness a window buys in exchange for bounded state. It is not a bug and not an error: the operator chose a five-unit bound and this pair was separated by ninety-eight. Widening the window to at least 98 would catch it, at the cost of holding every impression that much longer."
```

```quiz
id: ss-tradeoff
question: "You enlarge the join window from five minutes to one hour. What do you gain and what do you pay?"
options:
  - text: "You catch more matches, because partners have longer to arrive before eviction; you pay more memory for the larger buffer and a longer wait before any join-dependent result can be considered final"
    correct: true
  - text: "You catch more matches and reduce memory, because a longer window compresses the buffer"
    correct: false
  - text: "Nothing changes except latency; the set of matches is identical"
    correct: false
  - text: "You catch fewer matches, because a larger window evicts records faster"
    correct: false
explain: "A larger window keeps each side's records longer, so a click that arrives up to an hour after its impression now finds a match that a five-minute window would have dropped -- more matches caught. The cost is that the buffer now spans an hour of the stream instead of five minutes, so it holds far more state and more memory, and any result that depends on the join being complete must wait longer before it can be trusted as final. There is no free window: it trades matches caught against state held and latency to a final answer, which is the same tension watermarks make explicit."
```

## Practice

```task
id: ss-windowed-join
title: "Join two streams within a time bound"
goal: |
  Work in `/home/learner/lab/stream/sjoin`. The setup has written two streams as `id time` records:
  `impressions.txt` (ads shown) and `clicks.txt` (ads clicked). Build a windowed join with a window of
  five time units.

  1. Merge both sides into one time-ordered sequence of events -- that is what a stream processor sees,
     records arriving in time order.
  2. Buffer impressions, bounded to the window: before handling an event at time `t`, evict every
     buffered impression older than `t - 5`.
  3. For each click, if a matching impression is still buffered and within five units, record the id as
     joined; otherwise record it as dropped.
  4. Write the joined ids, one per line, to `joined.txt`, and the dropped ids to `dropped.txt`.

  With the setup's data, two clicks land within five units of their impression and one lands far later;
  the far one must be dropped, because its impression was evicted before it arrived. Do not widen the
  window to rescue it -- the point is that a real pair separated by more than the bound is lost, and a
  correct `dropped.txt` proves you understood the bound.
folder: /home/learner/lab/stream/sjoin
setup: |
  mkdir -p /home/learner/lab/stream/sjoin
  rm -f /home/learner/lab/stream/sjoin/*.txt
  cat > /home/learner/lab/stream/sjoin/impressions.txt <<'TXT'
  ad1 1
  ad2 2
  ad3 3
  TXT
  cat > /home/learner/lab/stream/sjoin/clicks.txt <<'TXT'
  ad1 3
  ad3 5
  ad2 100
  TXT
hints:
  - "Read both files into one list of (time, side, id) tuples and sort it so events are processed in time order."
  - "Keep impressions in a dict id -> time; before each event rebuild it keeping only entries where t - time <= 5, which evicts the aged-out ones."
  - "For a click, it joins only if its id is still in the buffer and the age is within the window; otherwise it is dropped."
  - "ad2's click at time 100 arrives long after its impression at time 2 was evicted, so ad2 belongs in dropped.txt, not joined.txt."
checks:
  - name: "Two pairs joined within the window"
    run: cd /home/learner/lab/stream/sjoin && test -s joined.txt && grep -c . joined.txt
    expect: "2"
  - name: "ad1 joined"
    run: cd /home/learner/lab/stream/sjoin && grep -qx ad1 joined.txt && echo YES
    expect: YES
  - name: "ad3 joined"
    run: cd /home/learner/lab/stream/sjoin && grep -qx ad3 joined.txt && echo YES
    expect: YES
  - name: "ad2 fell outside the window and was dropped, not joined"
    run: cd /home/learner/lab/stream/sjoin && grep -qx ad2 dropped.txt && ! grep -qx ad2 joined.txt && echo DROPPED
    expect: DROPPED
solution: |
  cd /home/learner/lab/stream/sjoin
  cat > sjoin.py <<'PY'
  W = 5
  events = []
  for line in open("impressions.txt"):
      k, t = line.split(); events.append((int(t), "imp", k))
  for line in open("clicks.txt"):
      k, t = line.split(); events.append((int(t), "clk", k))
  events.sort()
  imp_buf, joined, dropped = {}, [], []
  for t, side, k in events:
      imp_buf = {kk: tt for kk, tt in imp_buf.items() if t - tt <= W}
      if side == "imp":
          imp_buf[k] = t
      else:
          if k in imp_buf and t - imp_buf[k] <= W:
              joined.append(k)
          else:
              dropped.append(k)
  open("joined.txt", "w").write("".join(k + "\n" for k in joined))
  open("dropped.txt", "w").write("".join(k + "\n" for k in dropped))
  PY
  python3 sjoin.py
```

## What to carry away

A stream-stream join is the stateful-operator problem at its hardest, because the thing it has to
remember -- one side of the join -- is infinite, and keeping all of it grows the state without bound
until the job dies. The fix is to keep only a time window of each side, matching arrivals against the
buffer and evicting whatever ages past the bound, which holds the state finite no matter how long the
job runs. You built that join and watched two pairs match while a third, separated by more than the
window, was dropped though it was perfectly real. That lossiness is not a flaw in the implementation;
it is the window size you chose, trading matches caught against memory held and how long you wait
before a result is final. That trade is exactly what event time and watermarks exist to make
principled rather than arbitrary, which is where the next module goes.
