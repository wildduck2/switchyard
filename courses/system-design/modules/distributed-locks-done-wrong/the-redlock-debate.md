---
id: the-redlock-debate
title: "The Redlock debate"
summary: "When the single-Redis lock's weaknesses became well known, Redis's author proposed Redlock: acquire the same lock on a majority of independent Redis masters, within a time budget, so no single node failure drops your lock. Martin Kleppmann then wrote a widely-cited critique arguing Redlock is unsafe for correctness and unnecessary for efficiency, and Redis's author replied. The argument is famous because both sides are largely right about different questions. This lesson lays out the Redlock algorithm, runs a majority acquisition across three real Redis instances with one of them down, and then walks the two critiques and the two replies carefully, so you can state what each side is actually claiming and reach the distinction -- efficiency versus correctness -- that dissolves most of the disagreement."
minutes: 28
objectives:
  - "State the Redlock algorithm: acquire on a majority of N independent masters within a validity budget"
  - "Run a majority acquisition across three Redis instances and show it survives one instance being down"
  - "Lay out Kleppmann's two critiques: the timing assumptions and the absence of a fencing token"
  - "Lay out antirez's replies: relative time not synchronized clocks, and fencing applies to every lock"
  - "Separate efficiency from correctness and say which lock each goal actually calls for"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 9: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Kleppmann, 2016)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "Is Redlock safe? (antirez's reply, 2016)"
    url: https://antirez.com/news/101
    kind: article
    note: "The direct response to Kleppmann; read both end to end before taking a side."
  - title: "Distributed Locks with Redis"
    url: https://redis.io/docs/latest/develop/use/patterns/distributed-locks/
    kind: docs
    note: "The reference description of the Redlock algorithm and its safety and liveness arguments."
---

The last lesson left a single-Redis lock that a pause can hand to two holders at once. A reasonable
first reaction is that the problem is the *single* Redis: one node is a single point of failure, so
spread the lock across several. That is the idea behind **Redlock**, proposed by Redis's author
(Salvatore Sanfilippo, "antirez"), and it is a genuinely more robust lock than the single key. It is
also the subject of the most-cited safety argument in the distributed-locks literature, because Martin
Kleppmann -- the author of the book this course leans on -- wrote a careful post explaining why he
thinks Redlock does not deliver the safety its users want, and antirez replied in kind. Understanding
that exchange is the fastest way to understand what a distributed lock can and cannot promise.

## What Redlock does

Redlock runs against **N independent Redis masters** -- not replicas of one master, but N separate
nodes with no replication between them, typically five. To acquire the lock, a client does roughly
this:

```mermaid
flowchart TB
  A["Record start time t0"] --> B["Try SET NX PX on each of the N masters,<br/>same random value, small per-node timeout"]
  B --> C{"Got OK from a majority<br/>(N/2 + 1)?"}
  C -->|no| F["Release on all masters, fail"]
  C -->|yes| D["elapsed = now - t0<br/>validity = TTL - elapsed - drift"]
  D --> E{"validity > 0?"}
  E -->|no| F
  E -->|yes| G["Lock held for 'validity' ms"]
```

Three ideas carry the design. First, **majority**: because the N masters are independent, the lock is
held as long as a majority grant it, so the lock survives up to a minority of those masters crashing
or being unreachable -- no single Redis is a single point of failure any more. Second, a **time
budget**: acquisition is not free, and the client measures how long the round of SETs took. The lock's
real validity is the TTL minus that elapsed time minus an allowance for clock drift, so a client that
spent most of the TTL just acquiring the lock is told it holds it for only the sliver that remains.
Third, **unanimity on release**: to give the lock back, or on any failure, the client sends a delete
to all N masters, so a partial acquisition does not leave stragglers holding the key.

## A majority acquisition, with one master down

Make the robustness concrete. Start three independent Redis instances and a client that can reach all
of them, then acquire the lock on a majority.

```console runnable
$ docker network create rl
d0b46aa62ffb3b29caac45a49a5e5d658d0797a2bed06849ed9e2c3193f9f1f3
$ docker run -d --name redis-a --network rl redis:7-alpine
3d4067deb147c7b63b6a81e9e6fe6acdb7a7879898e4477ad4c43ad0c5f82d56
$ docker run -d --name redis-b --network rl redis:7-alpine
31dce23edf47c3a1dacef728bbf24b1f237f959210818bc4146493d021dd4502
$ docker run -d --name redis-c --network rl redis:7-alpine
cfa7a71d08b586a0b98dd7f4c886a2eb9cb1c9c00c65c3505793fb4edf19d59c
$ docker run -d --name client --network rl redis:7-alpine tail -f /dev/null
a42e8b914694717a4794781724a3ecb76a7e86e432ee2425e7ef787fb9703266
```

```console runnable
$ wait-for "docker exec client redis-cli -h redis-a PING" --timeout 30
$ wait-for "docker exec client redis-cli -h redis-b PING" --timeout 30
$ wait-for "docker exec client redis-cli -h redis-c PING" --timeout 30
```

A tiny acquire script tries the lock on all three and counts how many granted it. It succeeds if a
majority -- two of three -- said `OK`:

```sh runnable
docker exec -i client sh -c 'cat > /acquire.sh' <<'EOF'
val="$1"; ttl="$2"; got=0
for h in redis-a redis-b redis-c; do
  r=$(redis-cli -h "$h" SET rl "$val" NX PX "$ttl" 2>/dev/null)
  [ "$r" = "OK" ] && got=$((got + 1))
done
echo "acquired=$got of 3"
[ "$got" -ge 2 ]
EOF
```

With all three up, the client gets a clean three-of-three:

```console runnable
$ docker exec client sh /acquire.sh token-1 10000
acquired=3 of 3
```

Release on all three, then take one master down entirely and acquire again. This is the failure
Redlock is built to ride out:

```console runnable
$ docker exec client sh -c 'for h in redis-a redis-b redis-c; do redis-cli -h $h DEL rl; done'
1
1
1
$ docker stop redis-c
redis-c
$ docker exec client sh /acquire.sh token-2 10000
acquired=2 of 3
```

The client reports `acquired=2 of 3` and the script still succeeds, because two is a majority of three.
A whole Redis instance died and the lock service kept working. That is the real and genuine value
Redlock adds over the single key: it removes the single point of failure from the *availability* of the
lock. Hold onto that word -- availability -- because the debate is about whether it also adds anything
to *safety*.

## Kleppmann's critique

Kleppmann's post makes two distinct arguments, and it is worth keeping them apart because they fail
differently.

The first is about **timing**. Redlock's safety argument leans on time: the per-node timeouts, the
elapsed-time measurement, and the drift allowance all assume that the client's clock and the Redis
nodes' behaviour stay within bounded error. But this entire part of the course is about systems where
those bounds do not hold. A process can pause for an unbounded time in GC. A clock can jump when NTP
steps it. A packet can sit in a queue for far longer than any timeout anticipated. If any of that
happens in the wrong window, the validity calculation is wrong: the client believes it holds the lock
for the computed validity, but a pause after acquisition can push the real time past the TTL on every
master while the client sits frozen, computing nothing. This is the same pause from the previous
lesson, and majority acquisition does nothing to stop it -- all five masters can expire the key during
one client pause just as readily as one can.

The second argument is the one that matters most, and it is not about Redis at all: **a lock with no
fencing token cannot provide correctness, no matter how it is implemented.** We built this in the
previous module. The resource being protected has to be able to reject a write from a holder whose lock
has been superseded, and the only way it can is if every write carries a monotonically increasing
number that the resource checks. Redlock does not issue such a number. So even in the happy case where
every clock behaves, a client that pauses after acquiring a Redlock lock and before writing can still
corrupt the resource, because nothing at the resource knows to refuse it. Kleppmann's conclusion
follows directly: for any use where correctness matters, you need a fencing token, and once you need a
fencing token you need a system that can mint monotonic numbers -- which Redlock does not and a
consensus service like ZooKeeper or etcd does. For uses where correctness does *not* matter and you
only want to avoid duplicate work, a single Redis lock is simpler and Redlock is overkill. In neither
case, he argues, is Redlock the right tool.

```mermaid
flowchart TB
  Q{"What do you need the lock for?"}
  Q -->|"Efficiency:<br/>avoid duplicate work,<br/>occasional overlap is fine"| E["A single simple lock is enough.<br/>Redlock is overkill."]
  Q -->|"Correctness:<br/>overlap corrupts data"| C["You need a fencing token<br/>checked at the resource.<br/>Redlock does not issue one."]
```

## antirez's reply

antirez's response accepts some of this and pushes back hard on the rest.

On **timing**, he argues Redlock does not assume *synchronized* clocks the way Kleppmann's framing
suggests; it assumes only that each node's local clock advances at roughly the right *rate* during the
short acquisition window, with the drift allowance covering the slack. He agrees that an unbounded
process pause can break the validity assumption -- but points out that this is true of essentially
every lease-based lock, including one built on ZooKeeper: any system that frees a lock on a timeout can
be fooled by a holder that pauses past the timeout. So the pause objection, in his view, is not a
Redlock-specific flaw; it is a property of timeouts, and singling out Redlock for it is unfair.

On **fencing**, he makes the sharpest point in the exchange: the fencing-token argument, if accepted,
is an argument against relying on *any* lock for correctness, not against Redlock in particular. If the
resource must validate a monotonic token on every write, then the resource is already doing the real
safety work, and the lock underneath becomes an optimization rather than the thing you are trusting.
He also argues that Redlock *can* be made to emit an increasing token in practice for many setups, and
that for a large class of real applications the honest requirement is "mostly mutual exclusion, and we
can tolerate the rare overlap" -- for which Redlock's extra robustness over a single node is a real
improvement and the fencing demand is beside the point.

## Where it lands

The reason this debate has outlived its original posts is that the two authors are mostly answering
different questions, and once you separate the questions the heat drains out of it.

For **efficiency** -- you want one worker to rebuild a cache or send a batch, and if two occasionally
both do it the cost is wasted work, not wrong data -- any of these locks is fine, and the simplest one
that meets your availability needs wins. Redlock buys you lock availability across a Redis failure; a
single key is simpler if you can tolerate the lock service itself being a single point of failure. The
pause-induced overlap is a rare, harmless event by assumption, so none of the safety machinery is worth
its cost.

For **correctness** -- an overlap corrupts the resource -- the lock algorithm is almost beside the
point, and both authors effectively agree on the real answer even as they argue about Redlock. The
resource must fence: it must refuse a write from a superseded holder, which means every write carries a
monotonic token the resource checks. That token must be trustworthy across failures, which means it is
minted by something that can guarantee monotonicity across crashes -- a consensus-backed store, not a
set of independent Redis nodes that share no state. Redlock, by design, has no agreement between its N
masters, so it is not a natural source of a globally monotonic number. That is the honest case against
using Redlock *as your correctness mechanism*, and it is also the reason the fix in the next lesson is
not a better lock but a fence -- the same conclusion this course reached from the lease and the pause,
now reached again from the most popular distributed lock in production.

The practical rule to carry out of the debate: **decide whether your lock is for efficiency or for
correctness before you choose one.** If efficiency, pick the simplest available lock and stop. If
correctness, the lock is a performance optimization and the fencing token is the thing you are actually
trusting -- so put a monotonic token on every write and validate it at the resource, and source that
token from a system that can promise it will only ever go up.

## Prove the availability claim

The one concrete, gradable property in this lesson is Redlock's availability win: a majority
acquisition survives a minority of masters being down. The task reproduces it and captures the result,
so the invariant asserted is the one the debate agrees on -- robustness against a crash, which is real
-- rather than the one it disputes.

```task
id: rl-majority-survives
title: "A majority holds when one master is down"
goal: |
  The setup has built three independent Redis masters `redis-a`, `redis-b`, `redis-c`, a `client`
  container that can reach all three, and an `/acquire.sh` on the client that tries SET NX PX on all
  three masters and succeeds only if a majority grant the key. All three start empty and reachable.

  Show that the lock survives one master going down.

  1. Stop `redis-c` entirely with `docker stop redis-c`.
  2. From `client`, run `/acquire.sh token-x 10000` with `redis-c` down. It should still succeed on
     the two survivors. Capture the result as event `maj` with `ok=1` if the script exits zero
     (`ok=0` otherwise).
  3. Capture the count of masters that granted the key as event `grants` with
     `n=<the number from the acquired=N of 3 line>`.

  The acquisition outcome is transient, so capture it with `cap` and let the checks assert the
  invariant rather than reading a live acquire.
hints:
  - "`/acquire.sh` exits zero when a majority (two of three) grant the key, so `docker exec client sh /acquire.sh token-x 10000 && cap maj ok=1 || cap maj ok=0` records the outcome."
  - "Pull the count out of the script's output: `n=$(docker exec client sh /acquire.sh token-y 10000 | sed -n 's/acquired=\\([0-9]*\\).*/\\1/p')` -- but acquire only once per key value, or the second NX will fail on the survivors."
  - "Capture the grant count and the success from a single run: save the output to a variable, grep the number for `grants`, and test the exit status for `maj`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis-a redis-b redis-c client >/dev/null 2>&1 || true
  docker network rm rl >/dev/null 2>&1 || true
  docker network create rl >/dev/null
  docker run -d --name redis-a --network rl redis:7-alpine >/dev/null
  docker run -d --name redis-b --network rl redis:7-alpine >/dev/null
  docker run -d --name redis-c --network rl redis:7-alpine >/dev/null
  docker run -d --name client --network rl redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec client redis-cli -h redis-a PING" --timeout 30
  wait-for "docker exec client redis-cli -h redis-b PING" --timeout 30
  wait-for "docker exec client redis-cli -h redis-c PING" --timeout 30
  docker exec -i client sh -c 'cat > /acquire.sh' <<'EOF'
  val="$1"; ttl="$2"; got=0
  for h in redis-a redis-b redis-c; do
    r=$(redis-cli -h "$h" SET rl "$val" NX PX "$ttl" 2>/dev/null)
    [ "$r" = "OK" ] && got=$((got + 1))
  done
  echo "acquired=$got of 3"
  [ "$got" -ge 2 ]
  EOF
checks:
  - name: "the lock was acquired with one master down"
    run: assert-evidence maj --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "exactly a majority of two masters granted the key"
    run: assert-evidence grants --where n=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "redis-c really was down for the acquisition"
    run: docker inspect -f '{{.State.Running}}' redis-c
    expect: "false"
    within: 15
solution: |
  docker stop redis-c
  out=$(docker exec client sh /acquire.sh token-x 10000); rc=$?
  n=$(echo "$out" | sed -n 's/acquired=\([0-9]*\).*/\1/p')
  cap grants n=$n
  [ "$rc" -eq 0 ] && cap maj ok=1 || cap maj ok=0
```

Clean up:

```console runnable
$ docker rm -f redis-a redis-b redis-c client
redis-a
redis-b
redis-c
client
$ docker network rm rl
rl
```

```quiz
id: rl-algorithm
question: "What does acquiring a Redlock lock require, beyond getting OK from the Redis nodes?"
options:
  - text: "OK from a majority of the N independent masters, and a check that the time spent acquiring left a positive validity -- TTL minus elapsed time minus a drift allowance -- so a slow acquisition shortens or voids the lock"
    correct: true
  - text: "OK from all N masters, since a single refusal means another client may hold the lock"
    correct: false
  - text: "OK from any one master, because the masters replicate the key to each other"
    correct: false
  - text: "OK from a majority of masters and a synchronized wall-clock timestamp shared by all nodes"
    correct: false
explain: "Redlock needs a majority (N/2 + 1) of the independent masters to grant the key, which is what lets it survive a minority of masters failing. It also measures how long acquisition took: the usable validity is the TTL minus the elapsed acquisition time minus a clock-drift allowance, so a client that spent most of the TTL acquiring is told it holds the lock for only what remains, and a client that blew the whole budget holds nothing. The masters do not replicate to each other -- their independence is the whole point of the majority."
```

```quiz
id: rl-majority-value
question: "In the experiment, with redis-c stopped the client still acquires the lock (2 of 3). What property does this demonstrate, and what does it not?"
options:
  - text: "It demonstrates availability -- the lock service tolerates a minority of masters being down -- but it does not demonstrate safety against a paused holder, which a majority does nothing to prevent"
    correct: true
  - text: "It demonstrates that Redlock is linearizable, so two clients can never overlap under any failure"
    correct: false
  - text: "It demonstrates that the three masters replicated the key, so losing one lost no state"
    correct: false
  - text: "It demonstrates nothing, because two of three is not a real majority"
    correct: false
explain: "Surviving one dead master is a genuine availability win and the real reason to prefer Redlock over a single key: no single Redis is a single point of failure for the lock. But availability of the lock service is a different question from safety of the critical section. A pause after a successful majority acquisition expires the key on all masters just as it did on the single key in the previous lesson, so the two-holders bug is untouched by the majority. The experiment shows robustness against a crash, not against a pause."
```

```quiz
id: rl-fencing-argument
question: "What is Kleppmann's fencing-token argument, and why does antirez say it is not really an argument against Redlock specifically?"
options:
  - text: "Kleppmann: for correctness the resource must reject a superseded holder's write by checking a monotonic token, which Redlock does not issue. antirez: if the resource must check such a token, the resource is already doing the safety work and the lock is only an optimization -- so the point applies to every lock, not just Redlock"
    correct: true
  - text: "Kleppmann: Redlock's tokens are not random enough. antirez: the tokens are random enough because they use a cryptographic source"
    correct: false
  - text: "Kleppmann: Redlock uses too few masters. antirez: five masters is always sufficient"
    correct: false
  - text: "Kleppmann: Redlock is too slow to acquire. antirez: acquisition latency does not matter for correctness"
    correct: false
explain: "The fencing argument is the strongest thread in the debate. Kleppmann observes that only a monotonic token checked at the resource can stop a paused, superseded holder from corrupting data, and Redlock issues no such token. antirez's reply turns it around: if correctness truly rests on the resource validating a token, then the resource is the safety mechanism and the lock is a performance optimization -- so the demand applies to any lock, including a ZooKeeper-based one, not to Redlock uniquely. Both are right, which is why the resolution is to separate efficiency from correctness rather than to crown a winner."
```

```quiz
id: rl-decision
question: "You need a lock so that only one worker regenerates a large cache entry; if two occasionally both regenerate it, the only cost is some wasted CPU. Which reading of the debate applies?"
options:
  - text: "This is an efficiency use, not a correctness one, so the simplest lock that meets your availability needs is the right choice and the fencing machinery is unnecessary"
    correct: true
  - text: "This is a correctness use, so you must add a fencing token validated at the cache before using any lock"
    correct: false
  - text: "You must use Redlock with five masters, because any fewer cannot guarantee mutual exclusion"
    correct: false
  - text: "No lock is safe for this, so you should not use one at all"
    correct: false
explain: "The whole debate turns on this distinction. If an occasional overlap costs only wasted work and never corrupts data, the requirement is efficiency, and both authors agree the right move is the simplest lock that gives you the lock-service availability you want -- a single Redis key, or Redlock if you need the lock itself to survive a node failure. Fencing tokens exist to protect correctness, and spending that complexity on a job where overlap is harmless is effort misplaced. The time to reach for fencing is when an overlap would corrupt the resource, which is the next lesson."
```

```mistakes
- mistake: "Concluding that Redlock fixes the two-holders bug because it uses a majority"
  fix: "The majority protects the availability of the lock service against a minority of masters crashing. It does nothing about a holder that pauses after acquiring the lock: the key expires on all masters during the pause exactly as it did on the single key, and a second client acquires a fresh majority. Majority quorum and pause safety are orthogonal, and only the former is what Redlock adds."
- mistake: "Reading the debate as one author being simply right and the other simply wrong"
  fix: "They are mostly answering different questions. Kleppmann argues Redlock is wrong for correctness and unnecessary for efficiency; antirez argues the fencing requirement indicts every lock equally and that many real workloads only need best-effort mutual exclusion. Both hold once you separate efficiency from correctness, which is the actual lesson -- decide which one you need before choosing a lock."
- mistake: "Using Redlock as the correctness mechanism for a resource that corrupts on overlap"
  fix: "Redlock's N masters share no state, so it is not a natural source of a globally monotonic, crash-surviving token, which is what correctness demands at the resource. If an overlap corrupts data, the token you validate at the resource must come from something that guarantees monotonicity across failures -- a consensus store like ZooKeeper or etcd -- and the lock becomes an optimization in front of that, not the thing you trust."
- mistake: "Treating the clock-drift allowance as protection against a process pause"
  fix: "The drift allowance covers small differences in clock rate during the short acquisition window. An unbounded GC pause, a descheduled container, or an NTP step is a different and larger failure that the allowance was never sized for, and it breaks the validity reasoning on every master at once. antirez concedes this; his point is only that the same is true of any timeout-based lease, not that Redlock is immune."
```
