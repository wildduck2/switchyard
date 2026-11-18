---
id: describing-load
title: "Describing load"
summary: "Before anyone can say a system is fast enough or scales, they have to agree on the numbers that describe the load it carries. This lesson names the parameters that matter -- request rate, the read/write ratio, fan-out, payload size and the skew hiding behind every average -- and works the one example that shows why the average is the wrong number to design for: a social timeline, where the cost of a write and the cost of a read trade places depending on how many followers a user has."
minutes: 30
objectives:
  - "Pick the load parameters that describe a system: request rate, read/write ratio, fan-out, payload size"
  - Explain why a distribution, not an average, is the parameter a scaling decision turns on
  - Trace the two ways to build a social timeline and say which load parameter decides between them
  - Compute the write and read work each approach pays for a given follower distribution
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Describing load (Chapter 2)"
    url: https://dataintensive.net/
resources:
  - title: "Timelines at Scale (Raffi Krikorian, Twitter)"
    url: https://www.infoq.com/presentations/Twitter-Timeline/
    kind: video
  - title: "The Universal Scalability Law (Neil Gunther)"
    url: https://arxiv.org/abs/0808.1431
    kind: reference
---

"Can it handle the load?" is not a question until you say what the load is. A number of requests, over
what window, of what shape, against how much data, with what spread between the busy keys and the
quiet ones. Skip that and every later claim -- *it's fast*, *it scales*, *we need another node* -- is a
feeling. This lesson is about turning the load into a short list of numbers you can argue with, and
about the one number on that list people almost always get wrong: they quote an average when the
system is built or broken by the distribution the average came from.

A *load parameter* is any number that, if it changed, would change how much work the system does. The
art is choosing the few that dominate. For one system it is reads per second; for another it is the
size of each object; for a third it is how lopsided the traffic is across keys. The parameters are
different for every system, which is exactly why you have to pick them deliberately rather than reach
for a default dashboard.

## The short list

Most systems are described well enough by five parameters. None of them is the whole truth, and
together they are usually enough to reason about.

**Request rate.** Requests per second, almost always quoted at the peak rather than the mean, because
the system has to stand up at the peak. "A million requests a day" is 11.6 per second on average and
tells you nothing about the lunchtime spike that is ten times that. Carry the peak, and carry the
window it is measured over: a one-second peak and a one-minute peak size very different things.

**Read/write ratio.** The split between requests that only read and requests that change state. It
decides almost everything downstream: a 100-to-1 read-heavy system can be served from caches and
read replicas, while a write-heavy one cannot cache its way out and has to make the write path cheap.
The ratio is why "add a cache" is sound advice for one system and useless for another.

**Fan-out.** How many downstream pieces of work one request turns into. A request that reads one row
has a fan-out of one. A request that asks fifty microservices, or writes to the timelines of ten
thousand followers, has a fan-out of fifty or ten thousand, and the fan-out is the real load even
though the client sent one request. Fan-out is the parameter this lesson's example turns on, and the
parameter the whole next module (tail latency) is about.

**Payload size.** Bytes per request and per response. It converts request rate into bandwidth and
into memory pressure, and it changes which resource saturates first. A thousand requests a second for
a 200-byte row and a thousand requests a second for a 2 MB image are the same request rate and two
completely different systems.

**Skew.** How unevenly the load spreads across keys, users or partitions. Real traffic is never
uniform: a few hot keys take most of the requests, one celebrity has a thousand times the followers
of a median user, Monday morning dwarfs Sunday night. Skew is the parameter that decides whether
sharding helps or just moves the hot spot, and it is the one most often lost when someone reports an
average.

```mermaid The five parameters feed into the work a system does
flowchart LR
  R[Request rate<br/>peak, not mean] --> W[Work the system does]
  M[Read/write ratio] --> W
  F[Fan-out per request] --> W
  P[Payload size] --> W
  S[Skew across keys] --> W
  W --> Q{Which resource<br/>saturates first?}
  Q --> CPU[CPU]
  Q --> NET[Bandwidth]
  Q --> MEM[Memory]
  Q --> IO[Disk I/O]
```

## The average is the trap

The single most common mistake in describing load is to quote a mean and design for it. Means hide the
two things that break systems: the peak and the skew.

A system sized for the mean request rate falls over at the peak, which is the only time it matters.
A system sized for the mean object size allocates buffers that the occasional 2 MB payload blows
through. And a store sharded on the assumption that keys are uniform puts the one hot key on one node
and watches that node melt while the others idle. In every case the mean was a true number and the
wrong one.

The discipline is to carry a distribution wherever one exists, or at least its peak and its tail.
"Median user has 100 followers" is almost useless on its own; "median 100, 99th percentile 30,000, max
130 million" is a design brief. The example below is built entirely on that difference.

## One example: a social timeline

Here is the problem Twitter made famous, and it is the cleanest demonstration that the right load
parameter is a distribution. Two operations:

- **Post a tweet.** A user publishes a message to their followers. In the busy case this is a few
  thousand writes a second across the whole system.
- **Read your home timeline.** A user opens the app and sees a merged, time-ordered feed of tweets
  from everyone they follow. This is a few hundred thousand reads a second -- far more than the
  writes.

So the system is heavily read-skewed, which already tells you the read path is the one to optimise.
There are two ways to build it.

### Approach 1: fan-out on read

Store each tweet once. When a user asks for their home timeline, look up everyone they follow, fetch
those users' recent tweets, merge them by time and return the page.

```mermaid Fan-out on read: the work happens when you open the app
sequenceDiagram
  participant U as User (reads timeline)
  participant S as Timeline service
  participant DB as Tweet store
  U->>S: GET home timeline
  S->>DB: who do I follow? (say 500 accounts)
  S->>DB: recent tweets for each of 500 accounts
  DB-->>S: tweets
  S->>S: merge by time, take top N
  S-->>U: timeline page
```

A write is cheap: one insert, fan-out of one. A read is expensive: it fans out to every account you
follow, every single time you open the app. Since reads outnumber writes by orders of magnitude, and
each read does a pile of work, the read path becomes the bottleneck. The expensive operation is the
frequent one -- exactly backwards.

### Approach 2: fan-out on write

Keep a precomputed home-timeline cache for every user -- effectively a mailbox. When a user posts,
*push* the tweet into the timeline cache of each of their followers. When a user reads, the answer is
already assembled: read your own mailbox, no merge.

```mermaid Fan-out on write: the work happens when you post
sequenceDiagram
  participant A as Author (posts tweet)
  participant S as Delivery service
  participant C as Per-follower timeline caches
  participant R as Reader
  A->>S: POST tweet
  S->>S: look up the author's followers
  loop for each of N followers
    S->>C: insert tweet into that follower's timeline
  end
  R->>C: GET home timeline (already assembled)
  C-->>R: timeline page
```

Now the read is trivial -- one lookup, fan-out of one -- and the write is expensive: a single post
fans out to one cache write per follower. This is the right trade for a read-heavy system, because it
moves the cost onto the rare operation (the post) and off the frequent one (the read). At Twitter's
numbers, a tweet averaged out to roughly 75 timeline writes, so the write-side load was on the order
of a few thousand posts a second times 75 -- hundreds of thousands of cache writes a second, which is
work the system can do in the background and off the user's critical path.

### The parameter that actually decides

If every user had about the same number of followers, fan-out on write would win cleanly and that
would be the end of it. But the follower count is wildly skewed. A median account has a few hundred
followers; a celebrity has tens of millions. And the celebrity is the problem: when they post, fan-out
on write has to do tens of millions of cache inserts for one tweet. That one post can lag the whole
delivery pipeline and arrive in followers' timelines minutes late.

So the load parameter that decides the architecture is not the average follower count. It is the
*distribution* -- specifically its tail. The answer both Twitter and everyone after them reached is a
hybrid: fan-out on write for ordinary users, and fan-out on read for the handful of celebrities whose
tail would poison the write pipeline. When you read your timeline you get your precomputed mailbox,
merged on the fly with the latest from the few mega-accounts you follow. The right design is not one
approach or the other; it is a different approach for the body of the distribution and for its tail.

```mermaid The hybrid splits on the tail of the follower distribution
flowchart TD
  POST[A user posts a tweet] --> Q{How many followers?}
  Q -->|ordinary account| FOW[Fan-out on write:<br/>push into each follower's cache]
  Q -->|celebrity, huge tail| NONE[Do nothing on write]
  READ[A user reads their timeline] --> MB[Read own precomputed mailbox]
  MB --> MERGE[Merge with live fetch<br/>from the few celebrities followed]
  NONE -.handled at read time.-> MERGE
  MERGE --> OUT[Timeline page]
```

That is the whole lesson in one picture: the load parameter you design around is a shape, not a
single number, and the interesting engineering lives in the tail of the shape.

```quiz
id: dl-which-parameter
question: "A service receives 100 reads for every write. Which single fact most changes how you would build it?"
options:
  - text: "The read/write ratio, because a heavily read-skewed system can be served from caches and replicas while a write-heavy one cannot"
    correct: true
  - text: "The mean request rate averaged over a day"
    correct: false
  - text: "The programming language the service is written in"
    correct: false
  - text: "The number of engineers on the team"
    correct: false
explain: "The read/write ratio decides the whole shape of the solution. At 100-to-1 reads, caching and read replicas are on the table and the read path is where the work goes; a write-heavy system cannot cache its way out and has to make writes cheap instead. The mean daily rate hides the peak and tells you little; language and team size are not load parameters."
```

```quiz
id: dl-average-trap
question: "Why is 'the median user follows 200 accounts' a poor parameter to design a timeline system around?"
options:
  - text: "It hides the tail: a few accounts with tens of millions of followers dominate the write-side cost and decide the architecture"
    correct: true
  - text: "The median is always smaller than the mean, so it understates the load"
    correct: false
  - text: "Follower counts do not affect load at all"
    correct: false
  - text: "Medians cannot be measured accurately at scale"
    correct: false
explain: "Fan-out on write costs one cache insert per follower, so the cost of a post is set by the follower count of the poster. The body of the distribution is cheap; the celebrities in the tail are what break the write pipeline. Designing for the median ignores exactly the users that force the hybrid design. The tail is the parameter, not the middle."
```

```quiz
id: dl-fanout-on-write
question: "In a read-heavy social feed, why does fan-out on write usually beat fan-out on read for ordinary users?"
options:
  - text: "It moves the cost onto the rare operation (posting) and off the frequent one (reading), so the expensive work is the infrequent work"
    correct: true
  - text: "It uses less total storage"
    correct: false
  - text: "It avoids ever having to look up a user's followers"
    correct: false
  - text: "Reads become slower but writes become faster, which users prefer"
    correct: false
explain: "Reads outnumber writes by orders of magnitude, so you want the read to be trivial. Fan-out on write precomputes each user's timeline when a tweet is posted, making the read a single mailbox lookup and the write an insert per follower. It costs more storage and more write work, but that work lands on the rare operation and off the user's critical read path. For celebrities the write fan-out is so large that a hybrid falls back to fan-out on read."
```

## Putting a number on it

The only way to stop quoting averages is to compute the real work. Build a tiny follower table and
measure the two approaches against it. The file has one line per user: an id and a follower count,
deliberately skewed so one account is a celebrity.

```sh runnable
mkdir -p ~/lab/load && cd ~/lab/load
cat > followers.csv <<'EOF'
alice,120
bob,340
carol,90
dave,210
celeb,500000
EOF
```

Read it back so the skew is in front of you -- four ordinary accounts and one celebrity:

```console runnable
$ cat followers.csv
alice,120
bob,340
carol,90
dave,210
celeb,500000
```

Fan-out on write charges one timeline insert per follower, so the write cost of each user posting once
is just their follower count. The total write work for one post from every user is the sum of all
follower counts, and the celebrity dominates it:

```console runnable
$ awk -F, '{sum += $2} END {print "total timeline writes for one post each:", sum}' followers.csv
total timeline writes for one post each: 500760
$ awk -F, '{if ($2 > max) {max = $2; who = $1}} END {print "largest single-post fan-out:", who, max}' followers.csv
largest single-post fan-out: celeb 500000
```

The mean follower count is the number a careless brief would quote. Compare it with the max to see how
badly it misleads -- the average says every post is cheap, while the real distribution has one post
that is thousands of times heavier than the rest:

```console runnable
$ awk -F, '{sum += $2; n++} END {printf "mean followers: %.0f\n", sum/n}' followers.csv
mean followers: 100152
```

That gap between the mean and the max is the entire argument for the hybrid design, expressed as two
numbers from the same file.

```task
id: dl-measure-the-fanout
title: "Measure the write fan-out a skewed follower list really costs"
goal: |
  Work in `/home/learner/lab/load/fanout`. The setup has written `followers.csv`, one line per user as
  `id,followers`, with a deliberately skewed distribution.

  Treat "one post from every user" as the unit of work and compare the two timeline designs. Write
  four files, each a single line:

  1. `write_cost.txt`: the total number of timeline inserts fan-out on write pays when every user posts
     once. That is the sum of all follower counts.
  2. `read_cost.txt`: the number of timeline inserts fan-out on **read** pays for the same posts. Reads
     do no work at post time, so this is `0`.
  3. `mean.txt`: the mean follower count, rounded to a whole number.
  4. `max.txt`: the largest single follower count, as `id max` (the id of the heaviest poster and its
     follower count, separated by a space).

  The point of the last two files is the gap between them: the mean says every post is cheap, the max
  shows the one post that is not.
folder: /home/learner/lab/load/fanout
setup: |
  mkdir -p /home/learner/lab/load/fanout
  rm -f /home/learner/lab/load/fanout/*.txt
  cat > /home/learner/lab/load/fanout/followers.csv <<'EOF'
  alice,120
  bob,340
  carol,90
  dave,210
  erin,78
  celeb,500000
  EOF
hints:
  - "The total write cost is one awk pass: accumulate $2 and print the sum at END."
  - "Fan-out on read does nothing when a tweet is posted; the post-time cost is literally zero."
  - "For the max, track the largest $2 and remember the $1 that went with it, then print both at END."
checks:
  - name: "The write cost is the sum of all follower counts"
    run: cd /home/learner/lab/load/fanout && test -s write_cost.txt && cat write_cost.txt
    expect: "500838"
  - name: "The read cost at post time is zero"
    run: cd /home/learner/lab/load/fanout && test -s read_cost.txt && cat read_cost.txt
    expect: "0"
  - name: "The mean is small enough to be misleading"
    run: cd /home/learner/lab/load/fanout && test -s mean.txt && cat mean.txt
    expect: "83473"
  - name: "The max is the celebrity, and it dwarfs the body of the list"
    run: cd /home/learner/lab/load/fanout && test -s max.txt && cat max.txt
    expect: "celeb 500000"
solution: |
  cd /home/learner/lab/load/fanout
  awk -F, '{sum += $2} END {print sum}' followers.csv > write_cost.txt
  echo 0 > read_cost.txt
  awk -F, '{sum += $2; n++} END {printf "%.0f\n", sum/n}' followers.csv > mean.txt
  awk -F, '{if ($2 > max) {max = $2; who = $1}} END {print who, max}' followers.csv > max.txt
```

```command
id: dl-sum-a-column
question: "Write the awk one-liner that sums the second comma-separated field of followers.csv and prints only the total."
accept:
  - "awk -F, '{sum += $2} END {print sum}' followers.csv"
  - "awk -F, '{s += $2} END {print s}' followers.csv"
  - "awk -F',' '{sum += $2} END {print sum}' followers.csv"
placeholder: "awk -F, '...' followers.csv"
explain: "The field separator is a comma (-F,), the body accumulates the second field into a running total, and the END block prints it once after the last line. This is the whole write-side cost of fan-out on write for a single post from every user."
```

## What to carry away

Describing load is the step before every performance conversation, and it is a small, deliberate act:
pick the few parameters that would change the work if they changed -- rate at the peak, the read/write
split, the fan-out, the payload size, the skew -- and carry each one as a distribution wherever a
distribution exists. The social-timeline example is worth remembering not for the numbers but for its
shape: the average follower count would have led you to the wrong architecture, and the tail of the
distribution led you to the right one. The next lesson takes these parameters and drives real load at
a service to watch response time and throughput come apart.

```mistakes
- mistake: "Quoting the mean request rate and sizing the system for it"
  fix: "Size for the peak, over the window that matters. The mean is the one load level at which the system is never actually tested, because the peak is the only time capacity is in question. Carry a peak-per-second and a peak-per-minute; they size different things."
- mistake: "Reporting 'average followers' or 'average object size' as the load parameter"
  fix: "Carry the distribution, or at least its tail. Fan-out on write is priced by the poster's follower count, and the celebrities in the tail -- not the median -- decide whether the write pipeline survives. An average that is true can still send you to the wrong architecture."
- mistake: "Assuming 'add a cache' always helps"
  fix: "It helps a read-heavy system and does nothing for a write-heavy one. Check the read/write ratio first. The ratio, not a cache, is the parameter; the cache is a consequence of a ratio that favours it."
- mistake: "Treating fan-out as one request because the client sent one request"
  fix: "The load is the downstream work, not the inbound count. One timeline read that fetches 500 users' tweets, or one celebrity post that writes 10 million mailboxes, is a fan-out of 500 or 10 million. That number, not the one request, is what the system has to carry."
```
