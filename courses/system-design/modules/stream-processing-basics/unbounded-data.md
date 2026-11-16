---
id: unbounded-data
title: "Unbounded data"
summary: "Batch processing rests on an assumption so quiet you never say it: the dataset ends. The file has a last byte, the table has a last row, and almost every interesting batch answer -- the total, the maximum, the sort, the top ten -- is computed at that end, once everything is in. A stream has no end. This lesson makes the difference physical: you point a batch operator and a streaming operator at the same endless producer and watch one of them never answer while the other answers continuously. From that you get the real shift stream processing forces -- from computing an answer over a finished dataset to maintaining an answer over one that never finishes -- and why completeness stops being a fact you can wait for."
minutes: 28
objectives:
  - "Name the hidden assumption batch processing makes about its input and the operations that depend on it"
  - "Explain why an unbounded stream has no end at which a global answer could be computed"
  - "Point a batch operator and a streaming operator at the same endless source and observe which one can answer"
  - "Restate a batch question as a streaming one: maintain an answer as data arrives, or answer over a window"
  - "Say why completeness becomes a belief rather than a fact once the input never ends"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Stream Processing (Chapter 11)"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Streaming Systems (Akidau, Chernyak, Lax -- O'Reilly)"
    url: https://www.oreilly.com/library/view/streaming-systems/9781491983867/
    kind: book
    note: "The book-length treatment of unbounded data, event time, windows and watermarks that this part of the course follows."
---

Every batch job you have ever written rests on an assumption so quiet that you have never had to say
it out loud: the input ends. The file has a last byte. The table has a last row. `wc -l` works
because standard input eventually closes; `sort` works because there is a moment when the last record
has been read and the sorted output can begin; `SELECT max(amount)` works because the scan reaches the
end of the table and the running maximum is now the real one. The end is not a detail of these
operations. It is the thing that makes them answerable at all.

A stream does not end. Clicks on a website, rows changing in a database, sensor readings, log lines,
payments -- these arrive one after another with no last element, because the business that produces
them has not stopped. This is **unbounded data**, and the whole discipline of stream processing is
what you do when the assumption that let batch work is simply false. It is not batch made faster or
batch made incremental as a convenience. It is a different question, because the moment every batch
answer waited for -- the end -- never arrives.

Think about which batch operations actually depend on the end, because it is more of them than you
would guess. A total depends on it: you cannot emit "the total is 4,000,197" until you are sure no
more records are coming, or the number is wrong the instant you print it. A maximum depends on it for
the same reason -- the next record might be larger. A sort depends on it absolutely: the first line of
sorted output could be the very last record read, so no output can leave until all input is in. "Did
event X ever happen?" can answer *yes* early but can only answer *no* at the end. Every one of these
is a function of the complete dataset, and on a stream the complete dataset never exists.

```mermaid
flowchart LR
  subgraph Bounded[Bounded input, a batch]
    B1[record] --> B2[record] --> B3[record] --> BE([end of input])
    BE --> BANS[compute the answer: total, max, sort]
  end
  subgraph Unbounded[Unbounded input, a stream]
    U1[record] --> U2[record] --> U3[record] --> U4[record] --> UDOTS[...no end...]
  end
```

## The same source, one answer and no answer

The difference is not philosophical; you can watch it happen. Build a producer that emits a record
forever and never closes its output -- a stand-in for a real event source that keeps producing because
the world keeps happening:

```console runnable
$ mkdir -p ~/lab/stream/unbounded && cd ~/lab/stream/unbounded
$ cat > produce.py <<'PY'
import itertools, time
for i in itertools.count(1):
    print(i, flush=True)
    time.sleep(0.05)
PY
$ echo "wrote produce.py"
wrote produce.py
```

Now point a batch operator at it. `wc -l` is the simplest batch operation there is: count the lines.
It cannot emit the count until it sees end-of-input, so against an endless producer it waits. We give
it three seconds with `timeout` only so the lesson can continue -- on a real stream there is no
`timeout`, there is just waiting forever:

```console runnable
$ cd ~/lab/stream/unbounded
$ timeout 3 sh -c 'python3 produce.py | wc -l'
$ echo "exit status: $?"
exit status: 124
```

Nothing. Three seconds of a producer emitting twenty records a second, and the count never printed,
because `wc` is still holding out for the end that defines its answer. The exit status is `124`, the
code `timeout` uses when it had to kill a process that would not finish. That is the honest result of
asking a bounded question of an unbounded source: the question has no answer, so you get none.

Now point a streaming operator at the same producer. A streaming operator does not wait for the end;
it maintains an answer and emits it as the data arrives:

```console runnable
$ cd ~/lab/stream/unbounded
$ cat > running.py <<'PY'
import sys
n = 0
for line in sys.stdin:
    n += 1
    print(f"records_so_far={n}", flush=True)
PY
$ timeout 3 sh -c 'python3 produce.py | python3 running.py' | tail -4
Terminated                 timeout 3 sh -c 'python3 produce.py | python3 running.py' | tail -4
```

Answers, continuously. Each one is the true count *so far* -- correct as of the record that produced
it and obsolete the moment the next record arrives. The streaming operator never claims to know the
total, because there is no total; it claims to know the running count up to now, which is a question
the stream can actually answer. Same source, same three seconds. The batch operator produced nothing
because its question has no answer here; the streaming operator produced a steady answer because its
question was asked about the data seen so far, not about a completed whole.

## The shift the stream forces

So the move from batch to streaming is not "do the same computation, but incrementally and quickly."
It is a change in what question you are allowed to ask. On bounded data you ask *what is the answer
over the whole dataset*, and you compute it once at the end. On unbounded data the end is gone, so you
are left with two legitimate questions and no others.

The first is: *what is the answer over everything seen so far*, maintained and re-emitted as a running
result. That is what `running.py` did. The result is always provisional, always correct-as-of-now,
never final, and that is not a defect -- it is the only honest thing a count over an endless stream
can be.

The second is: *what is the answer over a bounded slice of the stream*, carved out by time. "How many
clicks in each one-minute window" turns an unanswerable global count into a sequence of answerable
local ones, because a one-minute window does eventually end even though the stream does not. This is
**windowing**, and it is how you recover batch-shaped answers -- totals, maxima, joins -- from a stream
that would otherwise never let you compute them. The windowing-and-watermarks module is built entirely
on this move.

```mermaid
flowchart TB
  Q["Batch question: the answer over the whole dataset"] --> E{Does the input end?}
  E -->|yes, bounded| A[Compute once at the end]
  E -->|no, unbounded| S[Restate it]
  S --> R["Running answer: maintained over everything seen so far"]
  S --> W["Windowed answer: computed over a bounded slice of time"]
```

## Completeness becomes a belief

Here is the subtler cost, and it is the thread that runs through the rest of this part. In batch, you
*know* when you have everything: you reached the end of the file. In a stream there is no end, so you
can never know you have everything -- and worse, because the network and the sources are themselves
distributed and unreliable, a record from ten seconds ago might still arrive now, out of order, after
records that are newer than it.

So when a windowed stream processor decides "the one-minute window ending at 12:01 is now complete,
emit its count," it is not stating a fact. It is stating a *belief*: "I believe no more records for
that window will arrive, so I am willing to act as if it is closed." That belief can be wrong, and a
late record can show up after the window was declared done. The machinery for making that belief
explicit, and for deciding how long to hold out for stragglers, is the **watermark**, and the whole
event-time-vs-processing-time module exists because on unbounded data, "do I have everything yet?" is
no longer a question the input can answer for you.

That is the real inheritance of unboundedness. Batch handed you completeness for free, at the end.
A stream never ends, so completeness is something you choose to believe, bound with a window, and
remain prepared to be wrong about.

```quiz
id: ud-hidden-assumption
question: "What hidden assumption do batch operations like sort, total and max depend on, and why?"
options:
  - text: "That the input ends -- each of those answers is a function of the complete dataset, so it can only be emitted once the last record is known to be in"
    correct: true
  - text: "That the input is sorted, which is why they run in a single pass"
    correct: false
  - text: "That the input fits in memory, so the whole dataset can be held at once"
    correct: false
  - text: "That the records are unique, so counting cannot double-count"
    correct: false
explain: "A total cannot be emitted until no more records are coming, or the next record makes it wrong. A maximum has the same problem -- the next record might be larger. A sort is the starkest case: the first line of output could be the last record read, so nothing can leave until everything is in. All three are functions of the finished dataset, and the quiet thing that makes them answerable is that the dataset finishes. Neither sortedness, fitting in memory, nor uniqueness is the dependency; the end is."
```

```quiz
id: ud-batch-on-stream
question: "You pipe an endless producer into `wc -l`. Nothing prints and after a timeout the process is killed. Why?"
options:
  - text: "`wc -l` emits its count only at end-of-input, and an unbounded stream never closes, so the count it is waiting to compute never becomes computable"
    correct: true
  - text: "`wc -l` crashed because the input was too large to buffer"
    correct: false
  - text: "The pipe dropped the records, so there was nothing to count"
    correct: false
  - text: "`wc -l` printed the count but the pipe swallowed it"
    correct: false
explain: "Counting lines is a function of the whole input: the answer is only right once the last line has been read. The producer never closes its output, so end-of-input never arrives, so `wc` keeps waiting. It did not crash and nothing was dropped -- it is doing exactly what a batch operator does, holding out for the end that defines its answer. On an unbounded source that end never comes, which is precisely why a global count is the wrong question to ask of a stream."
```

```quiz
id: ud-restate
question: "You need counts from an unbounded click stream. Which questions can a stream processor actually answer?"
options:
  - text: "The running count over everything seen so far, re-emitted as data arrives, and the count over bounded slices such as each one-minute window"
    correct: true
  - text: "The exact final total, as long as the processor is fast enough to keep up"
    correct: false
  - text: "Only the count in the most recent single record, since nothing older can be kept"
    correct: false
  - text: "None -- counting is a batch-only operation and cannot be done on a stream"
    correct: false
explain: "Unboundedness removes the end, so the global total is never final. What remains answerable is a running answer -- correct as of now, provisional forever -- and a windowed answer over a slice of time that does end even though the stream does not. Windowing is how you get batch-shaped results such as per-minute totals back from a stream. Keeping older records is fine within a window; the thing you cannot have is the one final number, no matter how fast the processor runs."
```

```quiz
id: ud-completeness
question: "A windowed stream processor declares the 12:00-12:01 window complete and emits its count. What is the status of that decision?"
options:
  - text: "It is a belief, not a fact -- the processor is choosing to assume no more records for that window will arrive, and a late one still can"
    correct: true
  - text: "It is a fact, because the processor read every record up to 12:01 before deciding"
    correct: false
  - text: "It is a fact, because windows are closed by a clock and clocks are exact"
    correct: false
  - text: "It is meaningless, because a windowed count on a stream is never correct"
    correct: false
explain: "On bounded data, reaching the end tells you that you have everything. A stream has no end, and because the sources and network are distributed and unreliable, a record from ten seconds ago can still arrive now, out of order. So closing a window is the processor stating a belief -- I expect no more records for this window -- which a late record can falsify. Watermarks are how that belief is made explicit and how long the processor waits before acting on it. Completeness stops being free and becomes a choice you can be wrong about."
```

## Practice

```task
id: ud-batch-vs-stream
title: "Ask a bounded question of an unbounded source"
goal: |
  Work in `/home/learner/lab/stream/ask`. The setup has written `produce.py`, a producer that prints
  an increasing integer every 50 ms and never closes its output -- a stand-in for an endless event
  source.

  Point a batch operator and a streaming operator at it and capture what each can answer. Each run is
  cut off at three seconds with `timeout` so the task can finish; on a real stream there is no cutoff.

  1. Run the producer into `wc -l` -- a batch count that only answers at end-of-input -- under a
     three-second timeout, and redirect its standard output to `batch.txt`. Because the source never
     ends, `batch.txt` must come out empty: the global count has no answer here.
  2. Run the producer into a streaming running-count operator under a three-second timeout, and
     redirect its standard output to `stream.txt`. The running count answers continuously, so
     `stream.txt` must have many lines, each the true count so far.

  Do not try to make `wc -l` answer by shrinking the timeout or bounding the producer -- the point is
  that a global count over an unbounded source has no answer, and an empty `batch.txt` is the correct
  result.
folder: /home/learner/lab/stream/ask
setup: |
  mkdir -p /home/learner/lab/stream/ask
  rm -f /home/learner/lab/stream/ask/*.txt
  cat > /home/learner/lab/stream/ask/produce.py <<'PY'
  import itertools, time
  for i in itertools.count(1):
      print(i, flush=True)
      time.sleep(0.05)
  PY
hints:
  - "Wrap the whole pipeline in one shell so timeout kills all of it: timeout 3 sh -c 'python3 produce.py | wc -l' > batch.txt"
  - "A streaming running-count reads stdin line by line, increments a counter, and prints it each time with flush=True so the output is not held in a buffer."
  - "Redirect standard output with > file; let the timeout do the stopping so you never wait forever."
checks:
  - name: "The batch count never answered -- batch.txt is empty"
    run: cd /home/learner/lab/stream/ask && test ! -s batch.txt && echo EMPTY
    expect: EMPTY
  - name: "The streaming operator did answer -- stream.txt has output"
    run: cd /home/learner/lab/stream/ask && test -s stream.txt && echo HASOUTPUT
    expect: HASOUTPUT
  - name: "The streaming answer was emitted many times, not once at an end"
    run: cd /home/learner/lab/stream/ask && [ "$(wc -l < stream.txt)" -gt 1 ] && echo MANY
    expect: MANY
solution: |
  cd /home/learner/lab/stream/ask
  cat > running.py <<'PY'
  import sys
  n = 0
  for line in sys.stdin:
      n += 1
      print(f"records_so_far={n}", flush=True)
  PY
  timeout 3 sh -c 'python3 produce.py | wc -l' > batch.txt
  timeout 3 sh -c 'python3 produce.py | python3 running.py' > stream.txt
```

```command
id: ud-which-waits
question: "Of a total, a running count, and a sort, which one or more can emit a correct result before an unbounded stream ends? Answer with just: running count"
accept:
  - "running count"
  - "the running count"
  - "running-count"
explain: "A total and a sort are both functions of the complete dataset -- the total can be made wrong by the next record, and a sort cannot emit its first line until the last input line is in -- so neither can produce a correct result before the end, which on a stream never comes. The running count is the exception: it answers over everything seen so far, so each value it emits is correct as of that moment. That is the whole move stream processing makes, from an answer over a finished whole to an answer maintained over an input that never finishes."
```

## What to carry away

Batch worked because the input ended, and almost every batch answer was computed at that end. A stream
removes the end, which does not make the old answers harder -- it makes the global ones impossible, and
you saw that directly: a batch count against an endless source produced nothing, while a streaming
count answered continuously. What is left is a running answer over everything so far, or a windowed
answer over a slice of time that does end. And because the input never ends, completeness is no longer
a fact you reach but a belief you declare and can be wrong about -- which is exactly the problem the
next lessons on state, event time and watermarks are built to handle. The next lesson asks the first
structural question about any stream operator: does it need to remember anything, and if so, where does
that memory live?
