---
id: what-truetime-buys
title: "What TrueTime buys"
summary: "A tight clock bound is not a luxury in Spanner, it is the thing the whole design is bought with. This lesson spends the module's two ideas -- the interval and commit-wait -- on the question that matters for a real system: what does a small epsilon get you that a large one would not. The answer is three concrete wins (external consistency without a coordinator, lock-free consistent reads at a timestamp, and consistent snapshots across a planet) and one hard cost (write latency of about two epsilon). A loose bound does not change what is possible, it changes what is affordable: the same protocol with second-scale uncertainty is correct and useless. You measure the dependency directly by running commit-wait under a tight and a loose epsilon and watching the cost scale."
minutes: 26
objectives:
  - Name the three guarantees a tight epsilon makes affordable in Spanner
  - Explain that epsilon changes the cost of the protocol, not its correctness
  - Describe lock-free snapshot reads at a timestamp and why they need no commit-wait
  - Contrast Spanner's atomic-and-GPS clocks with systems that assume loose clocks and must coordinate instead
  - Measure commit-wait under two epsilon values and assert that the cost grows with uncertainty
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google.com/archive/spanner-osdi2012.pdf
resources:
  - title: "Living Without Atomic Clocks (CockroachDB)"
    url: https://www.cockroachlabs.com/blog/living-without-atomic-clocks/
    kind: article
    note: "A Spanner-inspired database that assumes a loose, NTP-scale bound and pays for it with uncertainty restarts instead of hardware."
---

The module has built two things: a timestamp that is an interval with a known uncertainty epsilon,
and commit-wait, which spends about `2 * epsilon` of latency to turn that interval into a global
ordering guarantee. This lesson answers the question a working engineer actually has in front of
them -- *was the expensive clock worth it?* -- by being precise about what a tight epsilon buys and
what a loose one would take away.

The headline to hold onto: **epsilon does not change what Spanner can guarantee, it changes what
those guarantees cost.** Commit-wait is correct for any epsilon; the intervals always contain the
true time, the ordering always holds. What a smaller epsilon does is make the price of that
correctness small enough to pay on every write. The genius of Spanner is not a new consistency model
-- external consistency is old -- it is noticing that the price of external consistency is
proportional to clock uncertainty, and then driving clock uncertainty down with hardware until the
price disappeared into the noise.

## Win one: external consistency with no coordinator

Every other way to get a global order of writes requires the writers to talk to each other or to a
shared sequencer: a single leader that stamps everything (a bottleneck and a single region), a
consensus round per operation (expensive and chatty across regions), or a central timestamp oracle
(another thing to scale and keep alive). Spanner gets a global order out of each node independently
picking `TT.now().latest` and waiting. Two transactions in two datacenters that never exchange a
message still come out correctly ordered, because both trust the same epsilon bound against the same
true time. That independence is what lets Spanner span continents and still be externally
consistent. The coordinator you did not have to build is the first thing a tight epsilon buys.

## Win two: reads that take no locks and no wait

The cost of commit-wait falls on read-write transactions. The reads are where the tight clock pays
off most, because TrueTime makes a whole class of reads lock-free.

A **read-only transaction** in Spanner picks a read timestamp `s_read` and reads the version of
every row as of `s_read`, from any replica that is caught up to `s_read`. It takes no locks, blocks
no writer, and can run at a nearby replica instead of the leader. It does not commit-wait, because it
is not establishing a new point in the order -- it is reading an existing one. The only thing it may
do is wait briefly for a chosen replica to catch up to `s_read` (a "safe time" check), which is a
different and usually tiny wait, not `2 * epsilon`.

```mermaid
flowchart TB
  subgraph rw["read-write transaction"]
    L["take locks"] --> P["pick s = latest"] --> CW["commit-wait ~2 epsilon"] --> U["release"]
  end
  subgraph ro["read-only transaction"]
    SR["pick s_read"] --> SAFE["read versions as of s_read<br/>at any caught-up replica"] --> DONE["return -- no locks, no commit-wait"]
  end
```

This is why Spanner can serve enormous read traffic cheaply while still being strongly consistent:
the reads inherit the global order that commit-wait established for the writes, without paying the
writes' cost. Multi-version storage plus a trustworthy timestamp is the mechanism -- the versions
you learned about in snapshot isolation, now ordered by a clock you can believe.

## Win three: a consistent snapshot of a planet

Because every committed value carries a commit timestamp drawn from the same externally-consistent
order, "read everything as of time `s`" is a globally consistent snapshot even across datacenters and
shards that share no leader. You can run an analytical query, take a backup, or do a schema change
against a frozen, consistent view of data spread over the world, with no global lock and no stopping
of writes. A system without a trustworthy global time cannot define "as of time `s`" across shards at
all -- `s` means something slightly different on each machine -- so it cannot offer this without
heavy coordination. Spanner offers it as a cheap read.

## The cost, and what a loose epsilon would do

The bill is the one from the last lesson: a read-write commit holds its locks for about `2 * epsilon`
longer than it otherwise would. With epsilon in the low single-digit milliseconds, that is a few
milliseconds added to a write that already crosses a datacenter -- real, measurable, and acceptable.

Now loosen epsilon and watch the design bend. Ordinary NTP synchronisation over a datacenter network
gives an uncertainty measured in tens of milliseconds at best and, when a time server is slow or a
link is congested, hundreds of milliseconds or more -- and, crucially, a bound NTP does not actually
promise. Commit-wait under a 250 ms epsilon means half a second of lock-holding per write.
Throughput collapses because locks are held through the wait; tail latency explodes. The protocol is
still correct -- the intervals still contain the true time -- but no one would run it. That is the
precise sense in which a tight epsilon is load-bearing: it is the difference between a few
milliseconds and half a second of commit-wait on every write.

This is why a Spanner-inspired system that refuses to buy atomic clocks, like CockroachDB, makes a
different trade. It assumes a loose, NTP-scale bound (its `max_offset`, commonly 250 ms *declared* as
a hard assumption rather than measured), and instead of waiting out that bound on every write it
mostly avoids waiting and instead **restarts** the occasional transaction that reads a value within
the uncertainty window -- trading Spanner's steady commit-wait and special hardware for occasional
retries and a bound it assumes rather than measures. Same physics, different place to pay: Spanner
spends money on clocks to shrink epsilon, CockroachDB spends it on retries to tolerate a large one.

```mermaid
flowchart TB
  TIGHT["tight epsilon (~4 ms)<br/>GPS + atomic masters"] --> A["commit-wait ~8 ms/write<br/>steady, cheap, needs hardware"]
  LOOSE["loose epsilon (~250 ms)<br/>NTP only"] --> B["commit-wait ~500 ms/write<br/>-- unusable"]
  B --> C["so: avoid waiting, restart txns<br/>in the uncertainty window instead"]
```

## Measure the dependency

The claim is quantitative -- commit-wait scales with epsilon -- so measure it. Run the commit-wait
loop under a tight epsilon and a loose one with the model, and compare the elapsed time. The
invariant is not a particular number of milliseconds (that varies with the machine); it is that the
loose bound costs strictly more than the tight one.

```console runnable
$ mkdir -p ~/lab/spanner
$ cat > ~/lab/spanner/tt.sh <<'EOF'
#!/bin/sh
EPS_MS=${EPS_MS:-5}
now_ns=$(date +%s%N)
eps_ns=$((EPS_MS * 1000000))
case "$1" in
  latest) echo $((now_ns + eps_ns)) ;;
  after)  t=$2; [ $((now_ns - eps_ns)) -gt "$t" ] && echo 1 || echo 0 ;;
esac
EOF
```

Time one commit-wait under a 5 ms epsilon and one under a 50 ms epsilon:

```console runnable
$ cd ~/lab/spanner
$ measure() { \
    start=$(date +%s%N); \
    s=$(EPS_MS=$1 sh tt.sh latest); \
    while [ "$(EPS_MS=$1 sh tt.sh after $s)" != 1 ]; do : ; done; \
    end=$(date +%s%N); \
    echo $(( (end - start) / 1000000 )); \
  }
$ echo "tight(5ms epsilon):  $(measure 5) ms waited"
tight(5ms epsilon):  13 ms waited
$ echo "loose(50ms epsilon): $(measure 50) ms waited"
loose(50ms epsilon): 102 ms waited
```

The loose run waits about ten times as long, because commit-wait is about `2 * epsilon`. That ratio
is the whole argument for the expensive clocks, reproduced on one machine.

```task
id: commit-wait-scales-with-epsilon
title: "A looser clock costs more to commit"
goal: |
  The setup has written the TrueTime model to `~/lab/spanner/tt.sh` (answering `latest` and
  `after <ns>`). Epsilon is chosen per call with the `EPS_MS` variable.

  Measure commit-wait under two uncertainty bounds and show the cost grows with epsilon.

  1. Write a routine that, for a given epsilon, records the start time in nanoseconds, assigns
     `s = latest`, spins until `TT.after(s)` is 1, records the end time, and reports the elapsed
     milliseconds.
  2. Run it with epsilon = 5 (tight) and epsilon = 50 (loose). Capture event `wait` with fields
     `eps` and `ms` for each run.
  3. Capture event `compare` with `grows=1` if the loose run waited strictly longer than the tight
     run, else `grows=0`.

  The elapsed times are transient and machine-dependent, so capture them with `cap` and assert only
  the invariant that the loose bound cost more.
hints:
  - "Elapsed ms is `(end - start) / 1000000` with `date +%s%N` taken before and after the spin."
  - "Commit-wait is `s=$(EPS_MS=$e sh tt.sh latest); while [ \"$(EPS_MS=$e sh tt.sh after $s)\" != 1 ]; do : ; done`."
  - "`cap wait eps=5 ms=$tight` and `cap wait eps=50 ms=$loose`, then `cap compare grows=$([ \"$loose\" -gt \"$tight\" ] && echo 1 || echo 0)`."
  - "Assert with `assert-evidence compare --where grows=1`."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/spanner
  cat > /home/learner/lab/spanner/tt.sh <<'EOF'
  #!/bin/sh
  EPS_MS=${EPS_MS:-5}
  now_ns=$(date +%s%N)
  eps_ns=$((EPS_MS * 1000000))
  case "$1" in
    latest) echo $((now_ns + eps_ns)) ;;
    after)  t=$2; [ $((now_ns - eps_ns)) -gt "$t" ] && echo 1 || echo 0 ;;
  esac
  EOF
checks:
  - name: "the tight-epsilon commit-wait was recorded"
    run: assert-evidence wait --where eps=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the loose-epsilon commit-wait was recorded"
    run: assert-evidence wait --where eps=50 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a looser bound cost strictly more commit-wait"
    run: assert-evidence compare --where grows=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/spanner
  wait_ms() {
    start=$(date +%s%N)
    s=$(EPS_MS=$1 sh tt.sh latest)
    while [ "$(EPS_MS=$1 sh tt.sh after $s)" != 1 ]; do : ; done
    end=$(date +%s%N)
    echo $(( (end - start) / 1000000 ))
  }
  tight=$(wait_ms 5)
  loose=$(wait_ms 50)
  cap wait eps=5 ms=$tight
  cap wait eps=50 ms=$loose
  cap compare grows=$([ "$loose" -gt "$tight" ] && echo 1 || echo 0)
```

```console runnable
$ rm -rf ~/lab/spanner
```

So TrueTime buys a global order with no coordinator, strongly-consistent reads that take no locks,
and consistent snapshots across a planet -- and it pays for them in commit-wait latency proportional
to epsilon. The engineering story of Spanner is the decision to attack that latency at its root by
making epsilon small with GPS and atomic clocks, rather than redesigning around a large one. Every
system since has had to pick a side of that same trade: buy the clock and wait a little on every
write, or assume a loose clock and absorb the uncertainty some other way. Knowing which win you need
and what you are willing to pay for it is the whole point of understanding TrueTime, and it closes
the consistency-and-consensus part: you now have the full menu, from eventual consistency through
quorums, consensus, and the strongest option here, an externally-consistent clock.

```quiz
id: wt-epsilon-cost-not-correctness
question: "How does the size of epsilon affect Spanner's guarantees?"
options:
  - text: "It does not change correctness -- commit-wait is correct for any epsilon -- it changes cost: a smaller epsilon makes the guarantees cheap enough to use, a larger one makes the same protocol unusably slow"
    correct: true
  - text: "A larger epsilon makes Spanner eventually consistent instead of externally consistent"
    correct: false
  - text: "A smaller epsilon is required for correctness; with a large epsilon the intervals no longer contain the true time"
    correct: false
  - text: "Epsilon only affects reads; writes cost the same regardless"
    correct: false
explain: "The interval always contains the true time and commit-wait always produces a correct global order, whatever epsilon is. What epsilon controls is the length of commit-wait, about 2 * epsilon, and therefore the latency and lock-hold time of every read-write commit. Spanner's insight was that external consistency's price is proportional to clock uncertainty, so it drove uncertainty down with hardware until the price was a few milliseconds. A loose epsilon leaves the protocol correct but too slow to run -- cost, not correctness."
```

```quiz
id: wt-readonly
question: "Why can a Spanner read-only transaction skip both locks and commit-wait?"
options:
  - text: "It reads versions as of a chosen timestamp from any caught-up replica, so it establishes no new point in the order and only needs the data to exist as of that timestamp -- there is nothing to wait out"
    correct: true
  - text: "Read-only transactions are not externally consistent, so they need no guarantees"
    correct: false
  - text: "They run only on the leader, which already holds every lock, so no new locks are needed"
    correct: false
  - text: "Commit-wait applies only to the first read of a session, not to later ones"
    correct: false
explain: "Commit-wait exists to safely place a new write into the global order; a read does not add anything to the order, it observes it. A read-only transaction picks a read timestamp and reads the multi-version data as of that timestamp at any replica caught up to it, taking no locks and blocking no writer. It may wait briefly for a replica to reach its read timestamp (a safe-time check), but that is not the 2 * epsilon commit-wait. This is how Spanner serves heavy, strongly-consistent read traffic cheaply -- the reads inherit the order the writes paid for."
```

```quiz
id: wt-no-coordinator
question: "What does TrueTime let Spanner avoid that other globally-ordered systems need?"
options:
  - text: "A shared coordinator for ordering -- a single leader, a consensus round per operation, or a central timestamp oracle -- because each node independently picks latest and waits, and both trust the same bound against the same true time"
    correct: true
  - text: "Replication -- TrueTime removes the need to copy data between datacenters"
    correct: false
  - text: "Durability -- commit-wait makes a write-ahead log unnecessary"
    correct: false
  - text: "Locks -- read-write transactions no longer need two-phase locking"
    correct: false
explain: "The expensive part of a global order is usually the coordination: a single sequencer is a bottleneck and a single region, a consensus round per write is chatty across continents, a timestamp oracle is one more thing to scale. TrueTime replaces all of that with local arithmetic -- pick TT.now().latest, commit-wait -- that two datacenters can do without exchanging a message, because they share the same epsilon guarantee against the same underlying true time. Spanner still replicates, still logs, and still uses locking for read-write transactions; what it sheds is the ordering coordinator."
```

```quiz
id: wt-loose-bound
question: "A Spanner-style system that uses only NTP (epsilon of hundreds of milliseconds, assumed not measured) instead of buying atomic clocks. What changes?"
options:
  - text: "Commit-wait on that bound would be half a second per write, so such systems avoid the steady wait and instead restart transactions that touch the uncertainty window, trading Spanner's hardware and commit-wait for retries and an assumed bound"
    correct: true
  - text: "It cannot offer any consistency guarantee and falls back to eventual consistency"
    correct: false
  - text: "Nothing changes; NTP is just as good as atomic clocks for this purpose"
    correct: false
  - text: "Writes become faster, because a larger epsilon means a shorter commit-wait"
    correct: false
explain: "Commit-wait is about 2 * epsilon, so a 250 ms NTP bound would mean half a second of lock-holding per write -- correct but far too slow. A system like CockroachDB therefore makes a different trade: it assumes a loose max_offset rather than measuring a tight one, mostly avoids waiting, and restarts the occasional transaction that reads a value falling inside the uncertainty window. The physics is identical -- uncertainty must be paid for somewhere -- but the payment moves from Spanner's special hardware and steady commit-wait to occasional retries and a bound that is assumed rather than guaranteed. A larger epsilon makes each wait longer, not shorter."
```
