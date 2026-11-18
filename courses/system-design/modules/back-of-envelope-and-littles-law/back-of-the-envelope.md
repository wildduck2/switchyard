---
id: back-of-the-envelope
title: "Back of the envelope"
summary: "The skill of turning a product sentence -- 'a hundred million people, posting twice a day' -- into QPS, storage per year and bandwidth, in two minutes and without a spreadsheet. It is three moves: start from one user-facing number, round everything to powers of ten, and carry a handful of constants (seconds in a day, bytes in a kilobyte, a peak factor). This lesson works a full example end to end, shows where a factor-of-ten error creeps in, ties the write rate back to Little's law, and then does the thing almost no interview makes you do: generates the data and weighs it, to see how close the by-feel estimate really was."
minutes: 34
objectives:
  - Turn daily active users and a per-user action rate into average and peak QPS
  - Estimate storage per year from item count, item size, retention and replication
  - Estimate bandwidth from QPS and payload size, and keep latency and bandwidth separate
  - "Carry the constants that make the arithmetic fast: seconds per day, byte units, a peak factor"
  - Generate a dataset and measure it, confirming a by-feel estimate lands within an order of magnitude
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed., Chapter 1: Reliable, Scalable, and Maintainable Applications"
    url: https://dataintensive.net/
  - title: "Dean, J. -- Numbers Everyone Should Know (Software Engineering Advice from Building Large-Scale Distributed Systems, Stanford)"
    url: https://research.google/pubs/pub37892/
resources:
  - title: "Xu, A. -- System Design Interview: Back-of-the-envelope estimation"
    url: https://bytebytego.com/
    kind: reference
  - title: "Bentley, J. -- Programming Pearls, Column 7: The Back of the Envelope"
    url: https://www.cs.cmu.edu/~15451-f10/Handouts/programming-pearls-column7.pdf
    kind: reference
---

Every system design starts with a sentence about people: "a hundred million daily users, each
posting a couple of times a day." The job of a back-of-the-envelope estimate is to turn that
sentence into numbers an architecture has to survive -- requests per second, terabytes per year,
megabytes per second across the wire -- before a line of code exists, so you can throw out the
designs that cannot possibly work and spend your effort on the ones that might.

The estimate does not need to be right. It needs to be right to within a factor of ten, which is
enough to tell "one database" from "a thousand databases" apart, and that distinction is the only
one that matters this early. Chasing the second significant figure is a waste; a plan that is off by
2x is fine and a plan that is off by 1000x is a disaster, and the whole point of the method is to
tell those two apart in two minutes.

## The three moves

1. **Start from one user-facing number.** Daily active users, or requests per second, or total
   items stored -- whichever the problem hands you. Everything else is derived from it.
2. **Round to powers of ten.** A hundred million is `1e8`. A kilobyte is `1e3` bytes. Do the
   arithmetic in exponents and only convert to a human unit at the end. This is what keeps the math
   on an envelope instead of in a spreadsheet, and it is what makes a factor-of-ten slip visible
   when it happens.
3. **Carry a few constants.** The ones below are the whole toolkit.

| Constant | Value | Rounded for mental math |
| --- | --- | --- |
| Seconds in a day | 86,400 | ~1e5 (call it 100,000) |
| Seconds in a month | ~2.6e6 | ~1e6 |
| Kilobyte / Megabyte / Gigabyte / Terabyte | 1e3 / 1e6 / 1e9 / 1e12 bytes | powers of ten |
| ASCII character | 1 byte | 1 byte |
| Peak-to-average traffic factor | 2x to 10x | start with ~3x |
| Replication factor | typically 3 copies | x3 |

The one worth burning in is seconds per day. A hundred thousand is close enough to 86,400 for any
estimate, and it means "per day" to "per second" is just "divide by `1e5`." Half the back-of-the-
envelope errors in the world are someone dividing a daily number by 86,400 on a calculator and
fat-fingering it, when `1e5` in your head would have been close enough and impossible to mistype.

## A full example: a post-sharing service

Take the sentence: a hundred million daily active users, each posting twice a day, each post about
a kilobyte of text and metadata, reads outnumber writes a hundred to one, kept for five years.

```mermaid
flowchart TB
  DAU["100M daily users (1e8)"] --> WD["writes/day = 1e8 * 2 = 2e8"]
  WD --> WAVG["avg write QPS = 2e8 / 1e5 s = 2,000/s"]
  WAVG --> WPEAK["peak write QPS ~ 3x = 6,000/s"]
  WAVG --> RAVG["avg read QPS = 100x writes = 200,000/s"]
  WD --> STOR["storage/day = 2e8 * 1 KB = 2e11 B = 200 GB"]
  STOR --> YEAR["storage/year ~ 200 GB * 365 ~ 73 TB"]
  YEAR --> REPL["with 3x replication ~ 220 TB over 1 year"]
```

Walk it:

**Write QPS.** `1e8` users times 2 posts is `2e8` writes a day. Divide by `1e5` seconds and you get
`2e3`, two thousand writes per second on average. Multiply by a peak factor of 3 for the busy hour
and call it six thousand writes per second at peak. Two thousand writes a second is comfortably one
well-provisioned database; six thousand at peak is still one, with care. Already the estimate has
told you this is not a thousand-shard problem on the write path.

**Read QPS.** A hundred reads per write is `2e5`, two hundred thousand reads per second. That is a
different story -- no single database serves that from disk -- and the estimate has just told you the
read path needs a cache or read replicas or both, which is the actual design decision. Notice the
estimate did not design anything; it pointed at the one number that forces a decision.

**Storage.** `2e8` writes a day at `1e3` bytes each is `2e11` bytes, which is 200 GB a day. Times
365 is about 73 TB a year of raw data; times a replication factor of 3 is a bit over 200 TB a year
on disk, and over the five-year retention, roughly a petabyte. That tells you this is a sharded or
object-store problem for storage regardless of what the write QPS said, and it tells you roughly how
many machines' worth of disk to budget.

**Bandwidth.** Writes are `2e3/s` times `1e3` bytes, about 2 MB/s inbound -- nothing. Reads are
`2e5/s` times `1e3` bytes, about 200 MB/s outbound -- real, but a cache absorbs most of it. Keep
this separate from latency: 200 MB/s is a bandwidth number you solve with more pipes and more cache
nodes, not a latency number. The lesson before this one is the reminder that you never add bandwidth
and latency in the same column.

## Tie it back to Little's law

The estimate also tells you how many requests are in flight, which sizes your thread and connection
pools -- and that is Little's law, not a new tool. If the read path serves `2e5` requests per second
and each read takes 10 ms end to end (`W = 0.01 s`), then the number of reads in flight is
`L = lambda * W = 2e5 * 0.01 = 2,000`. So the read tier needs on the order of two thousand
concurrent slots -- threads, connections, in-flight handles -- across the fleet, before headroom.
Size each node's pool, divide the two thousand across the nodes, add margin, and you have a capacity
plan. The three tools of this part -- the latency numbers for `W`, Little's law for `L`, and
back-of-the-envelope for `lambda` -- are one method, used together.

## Where the factor-of-ten error hides

Two places, every time.

- **Unit slips.** Milliseconds read as seconds, kilobytes as megabytes, per-month confused with
  per-day. Doing the arithmetic in exponents (`1e3`, `1e8`) instead of in long numbers is the
  defense: a slip becomes a wrong exponent, which stands out, instead of a wrong zero buried in a
  string of them.
- **Forgetting the multipliers.** Raw item size is not storage: multiply by replication, and add the
  indexes, which can equal or exceed the data. Average traffic is not peak: multiply by the peak
  factor or you provision for a load you never actually see at the worst moment. The estimate that
  says 73 TB and forgets the 3x replication is not a little wrong, it is a third of the truth, and
  that is exactly the kind of error that gets a capacity plan signed off and then runs out of disk
  in month four.

The habit that catches both: say the units out loud at every step -- "two hundred million writes per
*day*, divided by a hundred thousand seconds per *day*, gives two thousand writes per *second*" --
and watch the units cancel the way they must.

## Now weigh it

Estimates feel like magic until you check one against a scale, so do that. Guess the size of a
dataset from a rule of thumb, generate it, and measure what it actually takes on disk. The invariant
is not a particular byte count -- that depends on exactly what you store -- but that a sane by-feel
estimate lands within an order of magnitude of the truth, which is the standard the whole method is
held to.

Suppose you are told a user record has a handful of small fields and you estimate, by feel, about
256 bytes each. You need a hundred thousand of them. Your estimate is `1e5 * 256 = 25.6 MB`. Write a
directory and generate the records as one JSON object per line:

```console runnable
$ mkdir -p /home/learner/lab/estimate && cd /home/learner/lab/estimate
$ python3 - <<'PY' > users.jsonl
import json
for i in range(100000):
    print(json.dumps({
        "id": i,
        "name": f"user{i}",
        "email": f"user{i}@example.com",
        "created": "2026-11-12T00:00:00Z",
    }))
PY
$ wc -l users.jsonl
100000 users.jsonl
```

Now weigh the file and compare it to the estimate. Round the per-record guess and the count into an
estimate, read the real byte count off the file, and decide whether you were within a factor of ten:

```console runnable
$ cd /home/learner/lab/estimate
$ N=100000; PER=256
$ EST=$((N * PER))
$ ACT=$(wc -c < users.jsonl)
$ OK=$(awk -v e="$EST" -v a="$ACT" 'BEGIN{hi=(e>a)?e:a; lo=(e>a)?a:e; print (hi/lo<=10)?"yes":"no"}')
$ echo "estimate=$EST actual=$ACT within_order=$OK"
estimate=25600000 actual=10366670 within_order=yes
```

Record the comparison as evidence. The verdict `within_order` is the invariant -- it is `yes` on any
machine, because the file size is set by what you wrote, not by how fast the box is:

```console runnable
$ cd /home/learner/lab/estimate
$ cap estimate kind=storage n="$N" per_bytes="$PER" est_bytes="$EST" actual_bytes="$ACT" within_order="$OK"
$ cat /tmp/evidence.jsonl
{"t":1794611606216,"event":"estimate","kind":"storage","n":100000,"per_bytes":256,"est_bytes":25600000,"actual_bytes":10366670,"within_order":"yes"}
```

The 256-bytes-per-record guess was deliberately loose, and the real records are smaller, so the
estimate comes out high -- but well inside a factor of ten, which is all the method ever promised.
That is the discipline: a quick guess that is reliably in the right order of magnitude beats a slow
precise number you only get after building the thing you were trying to decide whether to build.

```quiz
id: be-qps
question: "Forty million daily users each make five requests a day. What is the average QPS, using the mental-math constant for seconds per day?"
options:
  - text: "About 2,000/s, from (4e7 * 5) / 1e5"
    correct: true
  - text: "About 200,000/s, from 4e7 * 5 / 1000"
    correct: false
  - text: "About 2.3/s, from 4e7 / (5 * 86400 * 4)"
    correct: false
  - text: "Cannot estimate without the peak factor"
    correct: false
explain: "Total requests per day are 4e7 * 5 = 2e8. Seconds per day round to 1e5, so average QPS is 2e8 / 1e5 = 2e3, about two thousand per second. The peak factor comes next, multiplying this by roughly 3 for the busy hour, but the average QPS is well defined without it. Doing the division in exponents is what keeps the arithmetic fast and the errors visible."
```

```quiz
id: be-storage
question: "A service writes 200 GB of raw data per day and keeps it for one year with 3x replication. Roughly how much disk, and which multiplier do people most often forget?"
options:
  - text: "About 220 TB, and the forgotten multiplier is replication: 200 GB/day * 365 ~ 73 TB raw, times 3 copies ~ 220 TB"
    correct: true
  - text: "About 73 TB, because replication does not add to stored bytes"
    correct: false
  - text: "About 200 GB, because retention does not change daily storage"
    correct: false
  - text: "About 600 GB, from 200 GB times 3"
    correct: false
explain: "Raw yearly data is 200 GB times 365, about 73 TB. Then every byte is stored on 3 nodes for durability, so on-disk footprint is about 220 TB, and indexes would add more on top. Forgetting the replication factor is the classic error: the plan looks like it needs a third of the disk it really needs, which is the sort of mistake that gets signed off and then runs out of space a few months in."
```

```quiz
id: be-latency-vs-storage
question: "Your estimate says the read path is 200,000 QPS and storage is a petabyte. Which number forces which design decision?"
options:
  - text: "The 200,000 QPS forces a cache or read replicas; the petabyte forces sharding or an object store. They are independent decisions the estimate surfaces separately"
    correct: true
  - text: "Both are solved by the same bigger database, so they are one decision"
    correct: false
  - text: "The petabyte sets the QPS, so only storage matters"
    correct: false
  - text: "Neither matters until you have measured the real traffic"
    correct: false
explain: "The value of the estimate is that it points at the specific number that forces each decision. Two hundred thousand reads per second is far past what one database serves from disk, so it forces a cache or replicas on the read path. A petabyte is far past one machine's disk, so it forces sharding or an object store. They are separate axes -- throughput and storage -- and a good estimate keeps them in separate columns rather than collapsing them into 'we need a bigger box.'"
```

```task
id: xe-weigh-the-estimate
title: "Estimate a dataset, generate it, and weigh it"
goal: |
  Work in `/home/learner/lab/estimate/check`. Generate a hundred thousand user records as one JSON
  object per line in `users.jsonl`, each with an `id`, a `name`, an `email` and a `created`
  timestamp.

  Estimate the file size from a by-feel rule of thumb of 256 bytes per record, measure the actual
  size, and record one line of evidence for the event `estimate` carrying `n`, `per_bytes`,
  `est_bytes`, `actual_bytes`, and a verdict `within_order` that is `yes` when the estimate and the
  measurement are within a factor of ten of each other.

  The point is the discipline, not the digits: a loose guess that lands in the right order of
  magnitude is a good estimate. Prove yours did.
folder: /home/learner/lab/estimate/check
setup: |
  mkdir -p /home/learner/lab/estimate/check
  cd /home/learner/lab/estimate/check
  rm -f /tmp/evidence.jsonl users.jsonl
hints:
  - "Generate the records with a short python3 heredoc that prints json.dumps(...) in a loop, redirected into users.jsonl."
  - "`wc -c < users.jsonl` gives the actual byte count; EST is 100000 * 256."
  - "Verdict with awk: within_order is yes when max(est,act)/min(est,act) <= 10. Then `cap estimate n=... per_bytes=256 est_bytes=... actual_bytes=... within_order=...`."
checks:
  - name: "The dataset has a hundred thousand records"
    run: cd /home/learner/lab/estimate/check && wc -l < users.jsonl
    expect: "100000"
  - name: "The by-feel estimate landed within an order of magnitude"
    run: assert-evidence estimate --where within_order=yes && echo ok
    expect: ok
solution: |
  cd /home/learner/lab/estimate/check
  python3 - <<'PY' > users.jsonl
  import json
  for i in range(100000):
      print(json.dumps({
          "id": i,
          "name": f"user{i}",
          "email": f"user{i}@example.com",
          "created": "2026-11-12T00:00:00Z",
      }))
  PY
  N=100000; PER=256
  EST=$((N * PER))
  ACT=$(wc -c < users.jsonl)
  OK=$(awk -v e="$EST" -v a="$ACT" 'BEGIN{hi=(e>a)?e:a; lo=(e>a)?a:e; print (hi/lo<=10)?"yes":"no"}')
  cap estimate kind=storage n="$N" per_bytes="$PER" est_bytes="$EST" actual_bytes="$ACT" within_order="$OK"
```

That is the module: Little's law for the count, the latency numbers for the time, and the
back-of-the-envelope for the rate -- three tools that between them size a system on paper and then
check the paper against the machine. The rest of the course is building the machines.
