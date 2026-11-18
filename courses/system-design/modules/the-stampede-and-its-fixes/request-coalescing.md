---
id: request-coalescing
title: "Request coalescing"
summary: "The thundering herd is many concurrent requests all computing the same value at once. Request coalescing is the direct answer: let one of them do the work and make the rest wait for its result instead of repeating it. This lesson adds a Redis lock to the cache-aside read so that on a miss, exactly one reader -- the leader -- acquires the lock, calls the backend, and populates the key, while every other reader becomes a follower that waits for the key to appear and reuses it. You fire the same twenty-wide herd from the previous lesson and prove the backend was called once, not twenty times, with every reader still served the right value. You also meet the sharp edges the lock brings: it needs a TTL so a crashed leader cannot deadlock the followers, and coalescing trades a burst of backend load for a burst of followers blocked on one recompute."
minutes: 32
objectives:
  - "Explain request coalescing (single-flight): one request does the work, the rest wait for and reuse its result"
  - "Implement coalescing over a shared cache with an atomic Redis lock (SET NX) electing one leader per key"
  - "Prove a twenty-wide herd produces exactly one backend call while every reader is still served the value"
  - "Say why the lock must carry a TTL, and what happens to followers if the leader crashes mid-recompute"
  - "Capture the coalesced call count as evidence and assert the herd is gone rather than racing the burst"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "System Design Interview, Alex Xu -- Design a key-value store and caching the web tier"
    url: https://bytebytego.com/
resources:
  - title: "Go singleflight package"
    url: https://pkg.go.dev/golang.org/x/sync/singleflight
    kind: reference
    note: "In-process coalescing: duplicate calls for the same key share one execution. The idea this lesson builds across processes with a Redis lock."
  - title: "Redis distributed locks"
    url: https://redis.io/docs/latest/develop/use/patterns/distributed-locks/
    kind: reference
    note: "SET key value NX PX, why the lock needs an expiry, and the correctness limits of a single-instance lock."
---

The previous lesson left you with a precise diagnosis: a stampede is N concurrent requests all
computing the *same value* in the window where a hot key is absent. Say that out loud and the fix
names itself. If they are all computing the same value, only one of them needs to. The others should
wait for that one to finish and then reuse what it produced. That is **request coalescing**, also
called **single-flight**: duplicate work in flight for the same key is collapsed into a single
execution, and every caller shares its result.

The leverage is exactly inverted from the herd. Where the stampede turned one expiry into N backend
calls, coalescing turns N concurrent misses into one backend call, no matter how wide the window or
how many readers pile in. The backend's load for a hot key is now *one recompute per expiry*,
independent of the request rate -- which is the capacity guarantee the naive cache could not give you.

```mermaid
sequenceDiagram
  participant L as Leader (one reader)
  participant F as Followers (the other N-1)
  participant Lock as Cache lock
  participant Backend
  L->>Lock: SET lock NX -> OK (I win)
  F->>Lock: SET lock NX -> nil (someone else has it)
  L->>Backend: recompute (the only call)
  Note over F: wait for the key to appear
  L->>Lock: write value, release lock
  F->>Lock: GET key -> value
  Note over L,F: one backend call, N readers served
```

## Electing one leader per key

The mechanism is a lock, and the only property it must have is atomic *election*: of the N readers
that miss at the same instant, exactly one is told "you win." Redis gives you that in a single
command. `SET key value NX` sets the key only if it does not already exist, and because Redis
executes it atomically, exactly one of a thousand simultaneous `SET ... NX` calls returns `OK` and
the rest return nil. The winner is the leader; everyone else is a follower.

The read path branches on that election:

- **Leader** (won the lock): call the backend, populate the key, release the lock, return the value.
- **Follower** (lost the lock): the leader is already working, so do not call the backend -- wait
  for the key to appear, then return it.

Build the cache and reader as before, and write the coalesced read. Note the lock key carries a TTL
(`EX 10`); that is not an optimisation, it is a safety requirement the next section explains.

```console runnable
$ docker network create herd
5bd6a1849eb97e04b4676cc695e828d8bf31541bb6342db80065f8218574bf07
$ docker run -d --name redis --network herd redis:7-alpine
5209903b519cfedb0e4a922c5854d3377b454a6fd4ad0e3e41bde8b9bad78d5c
$ docker run -d --name rc --network herd redis:7-alpine tail -f /dev/null
1062ee319444f31ddcace5790833bf81d6b15620091ec970560b869e8723a8b9
```

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

```sh runnable
docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
key="$1"
v=$(redis-cli -h redis GET "$key")
if [ -n "$v" ]; then
  echo "hit $v"
else
  got=$(redis-cli -h redis SET "$key:lock" 1 NX EX 10)
  if [ "$got" = "OK" ]; then
    redis-cli -h redis INCR calls >/dev/null
    sleep 1
    v=built
    redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
    redis-cli -h redis DEL "$key:lock" >/dev/null
    echo "leader $v"
  else
    tries=0
    while [ -z "$v" ] && [ "$tries" -lt 100 ]; do
      sleep 0.1
      v=$(redis-cli -h redis GET "$key")
      tries=$((tries + 1))
    done
    echo "follower $v"
  fi
fi
EOF
```

## The same herd, one backend call

Reset the counter, clear the key and its lock, and fire the identical twenty-wide herd from the last
lesson:

```console runnable
$ docker exec rc redis-cli -h redis SET calls 0
OK
$ docker exec rc redis-cli -h redis DEL hot hot:lock
0
$ docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait'
follower built
follower built
leader built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
follower built
```

One line will say `leader built`; the other nineteen say `follower built`. Every reader was served
the value, but only the leader went to the backend. The counter proves the herd collapsed:

```console runnable
$ docker exec rc redis-cli -h redis GET calls
1
```

One. Twenty concurrent misses, one backend call, nineteen readers that waited a beat and reused the
leader's work. Compare that with the twenty from the previous lesson: same herd, same concurrency,
same expiry -- the only change is that the readers coordinated through a lock instead of each charging
the backend alone. The backend's load for this key no longer depends on how popular it is.

## Why the lock must expire

The follower branch waits for the key to appear, trusting the leader to produce it. That trust is a
liability, and it is why the lock has `EX 10` on it. Ask what happens if the leader acquires the lock
and then *dies* mid-recompute -- the container is killed, the process crashes, the query hangs
forever. The key is never populated. If the lock had no expiry, it would sit there held by a dead
leader, every follower would wait out its full timeout and return empty, and the next herd would find
the lock still present and elect no new leader. A crashed leader would wedge the key permanently.

The TTL breaks that. If the leader does not finish within the lock's lifetime, the lock expires on
its own, and the next reader to miss can win it and become the new leader. You trade a permanent
deadlock for a bounded stall: at worst, followers wait out the lock TTL before a replacement leader
is elected.

```mermaid
stateDiagram-v2
  [*] --> Miss
  Miss --> Leader: won SET NX
  Miss --> Follower: lost SET NX
  Leader --> Populated: recompute ok, write key, release lock
  Leader --> LockExpired: leader crashed, TTL fires
  LockExpired --> Miss: next reader re-elects a leader
  Follower --> Served: key appeared
  Follower --> Retry: lock expired, key still absent
  Retry --> Miss
  Populated --> Served
```

This is the central tension of any lock-based coordination: the lock TTL has to be longer than the
slowest legitimate recompute (or a slow-but-alive leader will have its lock yanked out from under it,
and two leaders will both hit the backend), yet short enough that a *dead* leader does not stall
followers for ages. Pick it from the recompute's tail latency, not its average. Getting this wrong is
the subject of a much deeper rabbit hole -- a single-instance Redis lock is not a correctness-grade
distributed lock, as the Redis docs are careful to say -- but for the purpose coalescing needs it, a
TTL a comfortable margin above the recompute time is the right tool.

## What coalescing costs

Coalescing is close to free, but not quite, and it is worth being honest about the two things it
moves rather than removes.

First, it converts a burst of *backend* load into a burst of *followers blocked on one recompute*.
The nineteen followers each wait roughly the leader's recompute time. In the naive herd they would
have waited that long too -- each was going to run the recompute itself -- so coalescing does not add
latency in the common case; it just makes the waiting explicit and shared. But it does mean a slow
leader now stalls everyone waiting on that key, where before each request was independent. A recompute
that hangs hurts more readers under coalescing, which is the flip side of their sharing its result.

Second, it adds a round trip and a failure mode: the lock itself. Every miss now does a `SET NX`
before it can proceed, and the follower path adds a poll loop. On a hot key that misses rarely this is
nothing; on a cache with a low hit rate where misses are the norm, the lock traffic and the follower
polling are real, and a pub/sub notification (the leader publishes "done" and followers subscribe)
beats a poll. The next lesson removes the waiting entirely for the common case by serving the stale
value while the refresh happens in the background, so no follower blocks at all.

## Assert on the capture, not on the race

Which reader wins the lock is nondeterministic, so you never grade the live election. You **capture**
the outcome once it has settled -- the number of backend calls and the number of readers served -- as
one JSON line in `/tmp/evidence.jsonl` via `cap`, then assert the **invariant** that defines
coalescing: the herd produced exactly one backend call and every reader still got the value. The
practice task reproduces the herd against the coalesced read and asserts exactly that.

```task
id: rc-prove-coalesced
title: "Coalesce the herd into one call"
goal: |
  The setup has built a Redis cache `redis` and a reader container `rc` carrying `read.sh`, a
  coalesced cache-aside read: on a miss it tries `SET key:lock 1 NX EX 10`, and the one reader that
  wins calls the backend (increments the Redis counter `calls`, sleeps one second, populates key `hot`
  with a 30-second TTL, releases the lock), while every reader that loses waits for `hot` to appear and
  reuses it. Reproduce the same twenty-wide herd from the thundering-herd lesson and prove it coalesced.

  1. Reset the counter (`calls` to 0) and clear both `hot` and `hot:lock` so the next reads miss.
  2. Fire twenty readers concurrently against `hot`, each in its own background subshell inside `rc`,
     and capture their combined output.
  3. From that output, count how many readers were served the value `built` (leader plus followers).
  4. Capture event `coalesced` with `calls=<GET calls>` and `served=<count of lines containing built>`.

  Which reader wins the lock is nondeterministic, so capture the settled counts with `cap` and let the
  checks assert the invariant rather than watching the election.
hints:
  - "Reset with `docker exec rc redis-cli -h redis SET calls 0` and `docker exec rc redis-cli -h redis DEL hot hot:lock`."
  - "Fire and capture: `out=$(docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait')`."
  - "Count the served readers with `served=$(echo \"$out\" | grep -c built)` -- both `leader built` and `follower built` count."
  - "Capture both numbers: `c=$(docker exec rc redis-cli -h redis GET calls); cap coalesced calls=$c served=$served`, then assert `--where calls=1` and `--where served=20`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc >/dev/null 2>&1 || true
  docker network rm herd >/dev/null 2>&1 || true
  docker network create herd >/dev/null
  docker run -d --name redis --network herd redis:7-alpine >/dev/null
  docker run -d --name rc --network herd redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
  key="$1"
  v=$(redis-cli -h redis GET "$key")
  if [ -n "$v" ]; then
    echo "hit $v"
  else
    got=$(redis-cli -h redis SET "$key:lock" 1 NX EX 10)
    if [ "$got" = "OK" ]; then
      redis-cli -h redis INCR calls >/dev/null
      sleep 1
      v=built
      redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
      redis-cli -h redis DEL "$key:lock" >/dev/null
      echo "leader $v"
    else
      tries=0
      while [ -z "$v" ] && [ "$tries" -lt 100 ]; do
        sleep 0.1
        v=$(redis-cli -h redis GET "$key")
        tries=$((tries + 1))
      done
      echo "follower $v"
    fi
  fi
  EOF
checks:
  - name: "the herd produced exactly one backend call"
    run: assert-evidence coalesced --where calls=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every reader was still served the value"
    run: assert-evidence coalesced --where served=20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the backend counter really shows one call"
    run: docker exec rc redis-cli -h redis GET calls
    expect: "1"
    within: 15
solution: |
  docker exec rc redis-cli -h redis SET calls 0
  docker exec rc redis-cli -h redis DEL hot hot:lock
  out=$(docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait')
  served=$(echo "$out" | grep -c built)
  c=$(docker exec rc redis-cli -h redis GET calls)
  cap coalesced calls=$c served=$served
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm herd
herd
```

Request coalescing is the smallest change that makes an expiry safe: elect one leader, let it do the
work, and have everyone else reuse the result. It caps the backend at one recompute per expiry no
matter how hot the key, which is the guarantee the bare cache could not give. The cost is a lock --
which must expire so a dead leader cannot wedge the key -- and a set of followers who now share the
leader's fate while they wait on it. The next lesson removes even that wait for the common case:
instead of blocking on the recompute, serve the value you already have, slightly stale, and refresh it
in the background.

```quiz
id: rc-what-is-coalescing
question: "What does request coalescing (single-flight) do to a thundering herd?"
options:
  - text: "It lets one request compute the value while the rest wait for and reuse its result, so N concurrent misses become one backend call no matter how many readers pile in"
    correct: true
  - text: "It spreads the N requests evenly over time so the backend sees them one per second"
    correct: false
  - text: "It drops all but one of the requests and returns an error to the rest"
    correct: false
  - text: "It makes the cache compute the value itself so the backend is never called"
    correct: false
explain: "The herd is N requests computing the same value at once, so only one of them needs to do the work. Coalescing elects one leader to call the backend and makes the other N-1 followers wait for the key it produces and reuse it. The backend's load for a key becomes one recompute per expiry, independent of the request rate -- the inverse of the stampede, which turned one expiry into N calls. No request is dropped and no error is returned; every caller is still served the value, just by sharing one computation."
```

```quiz
id: rc-lock-election
question: "The coalesced read uses `SET key:lock 1 NX EX 10` on a miss. What property of that command makes it the right tool for electing a leader?"
options:
  - text: "NX sets the key only if it does not already exist, and Redis executes it atomically, so of many simultaneous attempts exactly one returns OK and becomes the leader while the rest get nil"
    correct: true
  - text: "EX 10 guarantees the backend call finishes within ten seconds, so every reader can rely on the key appearing"
    correct: false
  - text: "SET always overwrites, so the last reader to run wins and does the work"
    correct: false
  - text: "NX makes the command run on every Redis replica, so the lock is globally consistent"
    correct: false
explain: "Election needs exactly one winner among many simultaneous contenders, and atomic set-if-absent gives precisely that: Redis serialises the NX attempts, so one succeeds and returns OK and all the others see the key already set and return nil. The winner is the leader and runs the backend call; the losers become followers and wait. EX 10 is a separate concern -- it bounds how long a crashed leader can hold the lock -- and a single-instance lock is not a correctness-grade distributed lock, but for coalescing duplicate work it is exactly right."
```

```quiz
id: rc-lock-ttl
question: "Why does the lock carry a TTL (EX 10), and how should its value be chosen?"
options:
  - text: "So a leader that crashes mid-recompute cannot hold the lock forever and wedge the key; the TTL must be longer than the slowest legitimate recompute but short enough that a dead leader does not stall followers for long"
    correct: true
  - text: "To make the leader finish faster, since the recompute is cancelled when the TTL fires"
    correct: false
  - text: "Purely to save memory, since the lock key would otherwise live forever"
    correct: false
  - text: "So followers can read the lock value to learn the computed result directly"
    correct: false
explain: "Without a TTL, a leader that dies after acquiring the lock but before populating the key leaves the lock held forever: followers wait out their timeouts and return empty, and no new leader is ever elected, so the key is wedged. The TTL lets a dead leader's lock expire so the next miss can elect a replacement. Choosing it is a genuine trade: too short and a slow-but-alive leader loses its lock and a second leader also hits the backend; too long and a crashed leader stalls followers. Pick it from the recompute's tail latency with a margin, not its average."
```

```quiz
id: rc-cost
question: "What does coalescing move rather than remove, compared with the naive herd?"
options:
  - text: "It converts a burst of backend load into a burst of followers blocked on one recompute; they would have waited anyway, but now a slow or hung leader stalls everyone waiting on that key"
    correct: true
  - text: "It removes all waiting entirely, so no reader ever blocks under any circumstances"
    correct: false
  - text: "It moves the work to the followers, who each recompute a share of the value"
    correct: false
  - text: "It eliminates the need for a backend, since the leader's result is permanent"
    correct: false
explain: "Coalescing does not add latency in the common case -- each follower waits roughly the recompute time, which it would have spent running the recompute itself in the naive herd. What it changes is coupling: the followers now share the leader's fate, so a leader whose recompute hangs stalls every reader waiting on that key, where before each request was independent. It also adds the lock's round trip and a follower poll (or pub/sub) loop. On a rarely-missing hot key this is negligible; stale-while-revalidate removes the wait altogether by serving the old value during the refresh."
```

```mistakes
- mistake: "Using a lock with no expiry to coalesce misses"
  fix: "A leader that crashes after taking the lock but before populating the key holds the lock forever, so every follower times out empty and no replacement leader is ever elected -- the key is permanently wedged. Always give the lock a TTL (SET ... NX EX) so a dead leader's lock self-releases and the next miss re-elects. Size the TTL above the recompute's tail latency so a slow-but-alive leader does not lose its lock to a second one."
- mistake: "Having followers call the backend if the lock is already held"
  fix: "That defeats the entire purpose -- if a follower falls back to the backend on a lost election, the herd is back. The follower's job is to wait for the leader's result, not to produce its own. The only time a follower should proceed to the backend is after the lock has expired and the key is still absent, which means the leader failed and a new election is needed."
- mistake: "Coalescing in process memory and expecting it to protect a shared backend across many app servers"
  fix: "In-process single-flight (like Go's singleflight) collapses duplicate calls within one process, which is enough when each key's traffic lands on one server. Across a fleet, every server can still elect its own leader, so a hot key stampedes the backend with one call per server. To coalesce across processes you need a shared lock (a Redis SET NX, as here) that all servers contend on, not a per-process map."
- mistake: "Setting the lock TTL from the average recompute time"
  fix: "Averages hide the tail, and it is the slow recomputes that matter: if the TTL is shorter than a legitimate slow recompute, the lock expires while the leader is still working, a second reader wins a fresh lock, and both hit the backend -- a partial stampede that is hard to reproduce. Choose the TTL from the recompute's p99 or worse, with a margin, so only a genuinely dead leader ever loses its lock."
```
