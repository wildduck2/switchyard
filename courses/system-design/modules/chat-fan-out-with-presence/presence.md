---
id: presence
title: "Presence"
summary: "The green dot is harder than it looks. Presence -- who is online right now -- is soft, fast-changing state that no node can know globally, and it is the part of a chat system most likely to lie. This lesson builds presence the way real systems do: a heartbeat that refreshes a key with a short time-to-live, so online means a key that has not yet expired, and offline is the absence of a refresh. You watch presence converge as clients join, leave cleanly and crash silently, and you learn why a crash and a clean leave look different, why presence is always a little stale, and why you never store it as a durable boolean."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why presence is soft, eventually-consistent state and must never be a durable online boolean"
  - "Build presence from a heartbeat and a time-to-live, where online means a key that has not expired"
  - "Distinguish a clean leave (the client removes itself) from a crash (the key simply ages out)"
  - "Watch the online set converge as clients join, leave and crash, and reason about the staleness window"
  - "Capture the converged set as evidence and assert it, rather than reading a racing live set"
sources:
  - title: "System Design Interview, vol 1 -- Design a Chat System (presence and the online status)"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (knowledge, truth and failure detection)"
    url: https://dataintensive.net/
resources:
  - title: "Redis key expiration (TTL / EXPIRE)"
    url: https://redis.io/docs/latest/develop/use/keyspace/
    kind: docs
  - title: "Phi Accrual Failure Detector (Hayashibara et al.)"
    url: https://www.researchgate.net/publication/29682135_The_ph_accrual_failure_detector
    kind: reference
    note: "The idea behind a tunable, continuous liveness estimate rather than a hard timeout -- the mature version of the heartbeat-plus-TTL this lesson builds."
---

Presence is the little green dot next to a name, and it is one of the most quietly difficult pieces of
state in a chat system, because it is everything the rest of the course has taught you to be wary of.
It changes constantly: a person's phone goes online and offline dozens of times a day as they walk
into a tunnel, switch from wifi to cellular, or lock the screen. It can never be known globally,
because "is Alice online" is really "did Alice's connection reach some gateway recently", and no
single node has that answer -- it is spread across every gateway holding a connection. And it is the
piece most likely to lie: a green dot for someone whose phone died ten minutes ago is a presence
system that has not noticed a failure yet, which, as you learned in the partial-failure lesson, is the
normal condition of a distributed system, not an edge case.

So the first decision is what presence is *not*. It is not a durable boolean column `online` that you
set to true on connect and false on disconnect. That design breaks on the one event that matters most:
a crash. A client that sets `online = true` and then loses power never runs the code that would set it
back to false, so it is online forever. Presence must be **soft state** -- state that decays on its
own if nobody keeps it alive -- so that the default, the thing that happens when a client does nothing,
is *offline*. You do not mark someone offline; you stop hearing from them and they fade.

## Heartbeat and time-to-live

The mechanism is a **heartbeat** and a **time-to-live** (TTL). While a client is connected it sends a
small periodic signal -- every few seconds -- that says "still here". Each heartbeat writes a key for
that user with a short expiry, a little longer than the heartbeat interval. Online is then defined
entirely by the key: if the key exists, the user is online; if it has expired, they are not. Nobody
ever writes "offline"; offline is simply what a key becomes when it stops being refreshed.

```mermaid
stateDiagram-v2
  [*] --> Offline
  Offline --> Online: first heartbeat sets key, TTL = 5s
  Online --> Online: heartbeat refreshes TTL every 2s
  Online --> Offline: clean leave\n(client deletes its key)
  Online --> Offline: crash\n(no refresh, key expires after TTL)
  note right of Online: "online" is just "the key has not expired yet"
```

This is the same idea as the failure detector from the knowledge-and-truth part, scaled down to one
key per user: a heartbeat you expect at an interval, and a timeout (here the TTL) after which silence
is taken as absence. It is a guess, exactly as that lesson warned -- a user in a tunnel for four
seconds with a five-second TTL is still "online" though no message could reach them -- but it is a
guess that fails the safe way: toward offline, never toward a permanent false green dot.

The two ways a user goes offline are worth separating, because they feel the same to everyone watching
and are completely different underneath. A **clean leave** is the client closing its connection on
purpose -- the app backgrounded, the user signed out -- and a well-behaved client deletes its presence
key on the way out, so it goes offline immediately. A **crash** is the client vanishing without a word:
power loss, a killed process, a network drop. There is no delete, so the key simply ages out when its
TTL runs down. The clean leave is instant; the crash takes up to one TTL to notice. That gap -- the
time between a silent death and the green dot going out -- is the **staleness window**, and it is the
price of a system that cannot tell a slow client from a dead one.

## Build it and watch it converge

Use Redis again, now for its key expiry rather than its pub/sub. A heartbeat is `SET presence:<user> 1
EX <ttl>`; online is the set of `presence:*` keys that currently exist. Bring up the bus and wait for
it.

```console runnable
$ docker network create chat
06ea9262bad01c24117404d8959967fd17c1acee4e3717df7287b3430a117e2e
$ docker run -d --name bus --network chat redis:7-alpine redis-server --protected-mode no
Unable to find image 'redis:7-alpine' locally
7-alpine: Pulling from library/redis
fb602ba0b128: Pull complete
fea5b91588ca: Pull complete
8fe75981dbac: Pull complete
54abef31ddd9: Pull complete
e8978eba2bb2: Pull complete
16cda2556898: Pull complete
4f4fb700ef54: Pull complete
a99ab7f50347: Download complete
4704a97c8705: Download complete
Digest: sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe
Status: Downloaded newer image for redis:7-alpine
ead5ed01ae19f475e3fa51baacd4387f575896c18abfa4bcde7be5af2c77fe64
$ wait-for --timeout 30 -- docker exec bus redis-cli ping
```

Three users come online. Give each a heartbeat with a five-second TTL -- in a real client this exact
`SET` would run every two seconds for as long as the connection lives:

```console runnable
$ docker exec bus redis-cli set presence:alice 1 EX 5
OK
$ docker exec bus redis-cli set presence:bob 1 EX 5
OK
$ docker exec bus redis-cli set presence:carol 1 EX 5
OK
```

The online set is just the keys that exist, and right now all three do:

```console runnable
$ docker exec bus redis-cli --scan --pattern 'presence:*' | sort
presence:alice
presence:bob
presence:carol
```

Now the two kinds of leaving, at the same moment. Bob signs out cleanly -- his client deletes its key
-- while Carol's phone dies and simply stops heartbeating. Alice keeps heartbeating, so refresh her:

```console runnable
$ docker exec bus redis-cli del presence:bob
1
$ docker exec bus redis-cli set presence:alice 1 EX 5
OK
```

Bob is already gone. Carol is still "online" for a few more seconds, because her key has not expired
yet -- that is the staleness window, visible: the system still shows a green dot for a phone that is
already dead. **Wait for** the presence set to converge rather than sleeping a guessed interval; it
settles when Carol's key finally expires and only Alice, who kept heartbeating, remains:

```console runnable
$ docker exec bus redis-cli set presence:alice 1 EX 30
OK
$ wait-for '[ "$(docker exec bus redis-cli --scan --pattern "presence:*" | wc -l)" -eq 1 ]' --timeout 15
$ docker exec bus redis-cli --scan --pattern 'presence:*' | sort
presence:alice
```

Alice alone is online. Presence converged on its own: Bob left and went dark instantly, Carol crashed
and faded after one TTL, and nobody ever wrote the word "offline". That is the whole model, and it is
why presence is built from expiry and not from a flag you flip.

```console runnable
$ docker rm -f bus
bus
$ docker network rm chat
chat
```

## Why not just scan the keys, at scale

`--scan` over `presence:*` is fine for a lab and wrong for a million users, because listing all keys
is proportional to the number of keys. Production presence keeps the same heartbeat-and-TTL idea but
stores it so the common question -- "which of *these* friends are online" -- is cheap. The usual shape
is a sorted set per user of their friends' last-seen timestamps, or a presence service that holds the
live set in memory and answers membership queries directly, with the TTL logic unchanged: a last-seen
older than the timeout is offline. The mechanism you built scales; the `KEYS`/`--scan` way of reading
it does not, and swapping the read path is the first thing you do when the friend list gets long.

A second scale problem is the **thundering** version of presence updates: when a popular user comes
online, telling all hundred thousand of their followers is itself a fan-out as large as a message
broadcast, and most of those followers do not have that user's chat open. Real systems damp this hard
-- they compute presence lazily when a friend list is actually viewed, batch and rate-limit the
updates, and accept more staleness for less-watched users. Presence that is always perfectly fresh for
everyone is not a feature worth its cost; presence that is fresh for the conversation you are looking
at is.

## Assert on the converged set, not the race

Presence is time-dependent by construction: read it a second too early and Carol is still "online",
read it after her TTL and she is gone. A check that read the live set would race the expiry and grade
differently run to run. So the practice task captures the online **count** at the converged point as
evidence and asserts the invariant -- that presence settled to exactly the users still heartbeating --
rather than observing the live, decaying set. The record of what the set converged to is stable; the
set itself is always a moment from changing.

```quiz
id: pr-soft-state
question: "Why is presence modeled as soft state with a TTL, rather than a durable boolean `online` set true on connect and false on disconnect?"
options:
  - text: "A crashing client never runs its disconnect code, so a durable boolean would leave it online forever; soft state decays on its own, making offline the default that happens when a client simply stops heartbeating"
    correct: true
  - text: "A boolean uses more storage than a key with a TTL, so TTLs are chosen to save memory"
    correct: false
  - text: "Durable booleans cannot be read quickly enough for a green dot, while TTL keys can"
    correct: false
  - text: "A TTL makes presence strongly consistent, which a boolean cannot be"
    correct: false
explain: "The failure that defines the problem is the silent crash: power loss, a killed app, a dropped network, where the client never gets to run the code that would clear an online flag. A durable boolean set on connect and cleared on disconnect assumes a clean disconnect always happens, so a crashed client stays green forever. Soft state inverts the default: the key decays unless something keeps refreshing it, so doing nothing means going offline. Presence should fail toward offline, and only expiry-based state does that automatically."
```

```quiz
id: pr-clean-vs-crash
question: "Bob signs out and his client deletes its presence key; at the same instant Carol's phone dies and stops heartbeating, with a 5-second TTL. How do the two look to an observer, and why?"
options:
  - text: "Bob goes offline immediately because his key was deleted; Carol stays 'online' for up to one TTL until her key expires, because a crash leaves no delete and the system cannot tell a dead client from a briefly silent one"
    correct: true
  - text: "Both go offline immediately, because Redis notices the dropped connections and expires their keys at once"
    correct: false
  - text: "Both stay online until the next heartbeat interval, since presence only updates on heartbeats"
    correct: false
  - text: "Carol goes offline first because a crash is detected faster than a clean sign-out"
    correct: false
explain: "A clean leave includes an explicit delete, so Bob's key is gone the moment he leaves and his dot goes out at once. A crash is silence -- no delete runs -- so Carol's key lingers until its TTL expires, up to five seconds here, during which she shows as online though her phone is dead. That gap is the staleness window, and it is unavoidable: distinguishing a crashed client from one that is merely slow or briefly offline is the same impossible problem as distinguishing a dead node from a slow one, so the system waits out a timeout and accepts a bounded lie."
```

```quiz
id: pr-staleness
question: "With a 2-second heartbeat and a 5-second TTL, what is the staleness window for a crash, and what does shrinking the TTL trade?"
options:
  - text: "A crashed client shows online for up to ~5 seconds (one TTL); a shorter TTL shrinks that window but risks marking a briefly-silent live client offline and raises heartbeat/refresh pressure"
    correct: true
  - text: "There is no staleness window because the heartbeat is faster than the TTL; shrinking the TTL changes nothing"
    correct: false
  - text: "The window is 2 seconds (the heartbeat interval); the TTL only affects storage"
    correct: false
  - text: "The window is unbounded until the client reconnects, so the TTL is irrelevant to crashes"
    correct: false
explain: "On a crash the key stops being refreshed and expires one TTL after the last heartbeat, so the green dot can stay lit for up to the TTL -- five seconds here. Shrinking the TTL narrows that window, but the TTL must stay comfortably larger than the heartbeat interval or a single late or dropped heartbeat (a tunnel, a GC pause, a lost packet) expires a client who is actually fine, flapping their dot. Tightening it also means heartbeats must come more often, adding load. It is the same aggressive-versus-patient trade every failure detector makes, here expressed as TTL versus heartbeat interval."
```

```mistakes
- mistake: "Storing presence as a durable `online` boolean flipped on connect and disconnect"
  fix: "A crashed or force-closed client never runs the code that clears the flag, so it stays online forever. Use soft state: a heartbeat that refreshes a key with a short TTL, so online means an unexpired key and offline is the default that happens when refreshes stop. You never write 'offline'; you let it decay."
- mistake: "Setting the TTL equal to or below the heartbeat interval to make presence fresher"
  fix: "The TTL must be a few heartbeats long, or one late or dropped heartbeat expires a perfectly healthy client and their dot flaps. Keep the TTL comfortably above the interval (e.g. 2s heartbeat, 5-10s TTL); accept the resulting staleness window as the cost of not falsely marking live clients offline."
- mistake: "Reading the online set with KEYS or a full scan of presence:* in production"
  fix: "That is proportional to the total number of users and will stall as you grow. Keep the heartbeat-and-TTL mechanism but store it for the real query -- which of a given friend list is online -- with a sorted set of last-seen times or an in-memory presence service, so a read is bounded by the friend list, not the user base."
- mistake: "Broadcasting a user's presence change to every follower the instant it happens"
  fix: "A popular user's online event fans out as widely as a message broadcast, mostly to people not even looking. Compute presence lazily when a friend list is viewed, batch and rate-limit updates, and tolerate more staleness for less-watched users. Fresh-for-everyone presence costs more than it is worth; fresh-for-the-conversation-in-view is what matters."
```

## Practice

```task
id: xpr-converge
title: "Watch presence converge through a leave and a crash"
goal: |
  The setup has built a network `chat` with a Redis bus `bus` and truncated `/tmp/evidence.jsonl`.
  Presence is `SET presence:<user> 1 EX <ttl>`; the online set is the `presence:*` keys that exist.

  Drive three users through join, clean leave and crash, and prove the set converges.

  1. Bring `alice`, `bob` and `carol` online, each with a short TTL (use 4 seconds). Read the online
     count and capture event `joined` with field `n=<count>` (it must be 3).
  2. Bob leaves cleanly: delete his key. Carol crashes: do nothing more for her, so her key will age
     out. Alice stays connected: refresh her with a generous TTL (`EX 30`) so she stays online through
     the grading.
  3. Wait for the online set to converge to just the users still present, then read the count and
     capture event `converged` with field `n=<count>` (it must be 1).

  Presence decays on its own, so capture the counts at join and after convergence and let the checks
  assert the invariant.
hints:
  - "Heartbeat: `docker exec bus redis-cli set presence:alice 1 EX 4` (repeat for bob, carol)."
  - "Online count: `docker exec bus redis-cli --scan --pattern 'presence:*' | wc -l`."
  - "Converge without sleeping: `wait-for --timeout 15 -- sh -c '[ \"$(docker exec bus redis-cli --scan --pattern \"presence:*\" | wc -l)\" -eq 1 ]'`."
  - "Give alice `EX 30` before you wait so she is still online when the checks run; bob is deleted, carol just expires."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f bus >/dev/null 2>&1 || true
  docker network rm chat >/dev/null 2>&1 || true
  docker network create chat >/dev/null
  docker run -d --name bus --network chat redis:7-alpine redis-server --protected-mode no >/dev/null
  wait-for --timeout 30 -- docker exec bus redis-cli ping
checks:
  - name: "three users were online at the join point"
    run: assert-evidence joined --where n=3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "presence converged to one online user"
    run: assert-evidence converged --where n=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the user still online is alice, and bob and carol are gone"
    run: 'docker exec bus redis-cli exists presence:alice presence:bob presence:carol'
    expect: "1"
    within: 20
solution: |
  for u in alice bob carol; do docker exec bus redis-cli set presence:$u 1 EX 4 >/dev/null; done
  j=$(docker exec bus redis-cli --scan --pattern 'presence:*' | wc -l | tr -d ' ')
  cap joined n="$j"
  docker exec bus redis-cli del presence:bob >/dev/null
  docker exec bus redis-cli set presence:alice 1 EX 30 >/dev/null
  wait-for --timeout 15 -- sh -c '[ "$(docker exec bus redis-cli --scan --pattern "presence:*" | wc -l)" -eq 1 ]'
  c=$(docker exec bus redis-cli --scan --pattern 'presence:*' | wc -l | tr -d ' ')
  cap converged n="$c"
```

Presence is the chat system's reading of a truth it can never see directly -- who is actually here --
and you built it the only way that survives a crash: soft state that decays unless a heartbeat keeps
it alive, with offline as the default and a bounded staleness window as the honest cost. You have now
built both halves of a chat system's live state: the fan-out that delivers what is said, and the
presence that tracks who is there to hear it. The last lesson stresses both at once -- it cuts every
connection at a stroke and makes the whole room reconnect together, the moment a careless design falls
over.
