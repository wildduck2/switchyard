---
id: the-retry-storm
title: "The retry storm"
summary: "Retries do not just synchronise, they multiply. When every layer of a system retries the layer below it, the retry counts compound: a front tier retrying three times through a mid tier that also retries three times puts nine requests on the backend for every one the user made. A dependency with a small, survivable failure suddenly faces several times its normal load -- all of it retries -- and the retries become the outage, a self-sustaining storm that does not stop when the original trigger does. This lesson builds a two-layer call path, develops a small failure in the backend, and measures the load multiplier directly: one user request landing as nine backend hits."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Define retry amplification: how per-layer retry counts multiply into a load multiplier on the deepest dependency"
  - "Explain why a retry storm is self-sustaining and can outlast the failure that triggered it (metastable failure)"
  - "Reproduce a small backend failure amplified through a retrying middle tier and capture the load multiplier"
  - "Contrast the healthy multiplier of one with the storm multiplier and read the product of the per-layer retries"
  - "Name the mitigations: retry budgets, retrying at a single layer, deadlines, and the circuit breaker to come"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "Release It!, 2nd ed -- Stability Antipatterns and Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
resources:
  - title: "Amazon Builders' Library -- Timeouts, retries, and backoff with jitter"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
    kind: guide
  - title: "Metastable Failures in Distributed Systems (HotOS 2021)"
    url: https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf
    kind: reference
---

The last lesson spread retries out in time so they would not land together. This lesson is about a
second way retries go wrong, one that backoff and jitter do not touch at all: retries that **multiply
through the layers of a system.** Spreading them out in time does nothing about their total number,
and the total number is what takes the dependency down.

Real systems are not one client and one server. They are stacks: a user hits an edge service, which
calls a product service, which calls a database. Each hop is a place where someone, reasonably, added
a retry. And retries compose by multiplication, not addition. If the edge retries a failed call three
times, and each of those attempts goes through a product service that itself retries the database
three times, then a single user request that ultimately fails has hit the database **nine** times.
Add a third retrying layer and it is twenty-seven. The deepest, most precious, usually least scalable
component in your system is the one that gets amplified the hardest.

```mermaid
flowchart TB
  U["1 user request"] --> E["edge: retries x3"]
  E --> P["product: retries x3<br/>(per edge attempt)"]
  P --> D["database"]
  U -. "3 x 3" .-> M["9 database hits<br/>load multiplier = 9"]
```

This is **retry amplification**, and the number nine is the **load multiplier**: the ratio between the
requests arriving at the backend and the logical requests the users actually made. When everything is
healthy the multiplier is one -- first attempt succeeds, no retries fire, one user request is one
backend request. The instant the backend develops a failure, every retry in every layer switches on at
once and the multiplier jumps to the product of all the per-layer retry counts. The backend, already
struggling with whatever small problem it had, is now also handling several times its normal traffic,
and that extra traffic is the least useful traffic imaginable: duplicate attempts at work it is
already failing to do.

## Why the storm feeds itself

The cruel property of a retry storm is that it is **self-sustaining**. Picture the backend running at
80% capacity normally. It hiccups -- a brief GC pause, a slow query, a momentary dependency of its
own -- and starts returning errors or responding slowly. The multiplier jumps to nine, so now it is
being asked to do roughly nine times the work, which it cannot, so it fails more, which triggers more
retries, which is more load. The system has entered a state where the load is high *because* it is
failing, and it is failing *because* the load is high. This is a **metastable failure**: the trigger
that started it (the brief hiccup) is long gone, but the system stays wedged in the failed state under
its own retry load and will not recover on its own even though nothing is wrong anymore. Only shedding
the load -- turning the retries off -- lets it climb back out, which is why the mitigations below are
really about limiting retries rather than making them smarter.

```mermaid
stateDiagram-v2
  [*] --> Healthy
  Healthy --> Degraded: brief hiccup
  Degraded --> Storm: retries multiply load
  Storm --> Storm: high load causes failure causes retries causes load
  Storm --> Healthy: shed retries (budget, breaker)
  note right of Storm
    the original hiccup is gone;
    the retries are now the outage
  end note
```

## Measure the multiplier

Build the two-layer path for real and count the backend hits per user request. Three
`nicolaka/netshoot` containers: a backend `be`, a middle tier `mid` that retries `be` up to three
times, and a `client` that retries `mid` up to three times. The backend counts every request it
receives and can be flipped from healthy to failing with a flag file, standing in for a dependency
that develops a small problem.

```console runnable
$ docker network create stormnet
1edbfe6ed02689f8196abc0cd242808941e50cf9adccdd4336f88a6bf4e4d031
$ docker run -d --name be     --network stormnet nicolaka/netshoot:v0.13 sleep infinity
160cbaa260416723e672b099d2b98d0e73202a23ae43b562a5963a35cd10e4c1
$ docker run -d --name mid    --network stormnet nicolaka/netshoot:v0.13 sleep infinity
6fa3c30fcc492347a14a2c93a2ede74008834c4a52c907bc6a56dc71123afaf1
$ docker run -d --name client --network stormnet nicolaka/netshoot:v0.13 sleep infinity
398f281538a9206e9761ca9377be390e360d1689aeabc5bce75ca1ca53aacc44
```

The backend records each hit, then answers 200 normally and 503 once `/tmp/fail` exists:

```console runnable
$ docker exec be sh -c 'cat > /be.sh <<"EOF"
> #!/bin/sh
> echo hit >> /tmp/be_hits
> if [ -f /tmp/fail ]; then
>   printf "HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\nbe down\n"
> else
>   printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nbe ok\n"
> fi
> EOF
> chmod +x /be.sh'
$ docker exec -d be sh -c 'socat TCP-LISTEN:80,fork,reuseaddr EXEC:/be.sh'
```

The middle tier retries the backend up to three times per incoming request, succeeding the moment the
backend does and giving up with a 503 only after three failures:

```console runnable
$ docker exec mid sh -c 'cat > /mid.sh <<"EOF"
> #!/bin/sh
> i=0
> while [ $i -lt 3 ]; do
>   i=$((i+1))
>   if wget -q -T 3 -O /dev/null http://be/; then
>     printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nmid ok\n"
>     exit 0
>   fi
> done
> printf "HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\nmid failed\n"
> EOF
> chmod +x /mid.sh'
$ docker exec -d mid sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/mid.sh'
```

Wait for the path to be live end to end before measuring, rather than guessing with a sleep:

```console runnable
$ wait-for "docker exec client wget -q -T 5 -O- http://mid:8080/" --timeout 30
```

**Healthy baseline.** Clear the backend's hit log, then make one user request with the client's
up-to-three retry loop. The backend is healthy, so the first attempt succeeds everywhere and no retry
fires:

```console runnable
$ docker exec be sh -c ': > /tmp/be_hits'
$ docker exec client sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); wget -q -T 5 -O /dev/null http://mid:8080/ && break; done'
$ docker exec be sh -c 'grep -c hit /tmp/be_hits'
1
```

One backend hit for one user request: the multiplier is one, the way it should be when nothing is
wrong.

**Develop the small failure.** Flip the backend to failing and clear the log again. Now make the exact
same single user request:

```console runnable
$ docker exec be sh -c 'touch /tmp/fail'
$ docker exec be sh -c ': > /tmp/be_hits'
$ docker exec client sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); wget -q -T 5 -O /dev/null http://mid:8080/ && break; done'
wget: server returned error: HTTP/1.0 503 Unavailable
wget: server returned error: HTTP/1.0 503 Unavailable
wget: server returned error: HTTP/1.0 503 Unavailable
$ docker exec be sh -c 'grep -c hit /tmp/be_hits'
9
```

Nine backend hits from one user request. The client made three attempts; each attempt drove the middle
tier through its own three attempts against the backend; three times three is nine. Nothing about the
request changed -- the only difference is that the backend started failing, and the retry machinery
that was invisible at the baseline instantly multiplied one request into nine. Picture ten thousand
real users behind that client and the backend is suddenly taking ninety thousand requests while it is
least able to serve them.

## Turning the storm off

Because the damage is the *number* of retries, the mitigations all cap or remove retries rather than
reschedule them:

- **Retry at a single layer.** The cheapest fix by far: decide which layer owns the retry and turn it
  off everywhere else. If only the edge retries, the multiplier is three, not nine. Retrying at every
  layer is almost always an accident, not a design.
- **Retry budgets.** Cap retries as a fraction of total requests -- for example, allow retries to add
  at most 10% to the request rate. When the budget is exhausted, failed calls fail fast instead of
  retrying. This bounds the multiplier no matter how many layers exist and is what mature RPC
  libraries (gRPC, Finagle) implement.
- **Deadlines.** Propagate a deadline across the whole call chain, as the timeouts lessons showed, so
  that once the overall budget is spent, no layer starts a fresh retry it has no time to complete.
- **Circuit breakers.** When a dependency is clearly down, stop calling it at all for a while and fail
  fast. A storm cannot form if the calls are not being made. That is the whole of the next module.

The one thing that does *not* help is backoff and jitter from the previous lesson. They are essential
for the synchronisation problem and do nothing for this one: spreading nine requests out over a few
seconds still delivers nine requests. You need both tools, because they solve different halves of the
retry problem -- jitter for *when* the retries land, budgets and breakers for *how many* there are.

## Clean up

```console runnable
$ docker rm -f be mid client
be
mid
client
$ docker network rm stormnet
stormnet
```

A retry is a loaded tool: indispensable against transient failure, and, stacked blindly through a
system, a load multiplier that converts a survivable blip into an outage that sustains itself. The
number to keep in your head is the product of every retry count on the path to your most fragile
dependency, because that is the factor by which its worst day gets worse. The next module adds the
circuit breaker, the piece that notices a dependency is down and stops the calls -- and therefore the
storm -- before the multiplier can do its work.

```task
id: storm-measure-the-multiplier
title: "One request, nine hits"
goal: |
  The setup has built a network `smnet` with three `nicolaka/netshoot` containers: a backend `smbe`
  that counts every request in `/tmp/be_hits` and returns 503 when `/tmp/fail` exists (200 otherwise);
  a middle tier `smmid` on port 8080 that retries `smbe` up to three times per request; and a
  `smclient`. The path is confirmed live and healthy, and `/tmp/fail` does not exist yet.

  Measure the load multiplier when healthy and when the backend fails, capturing each.

  1. Healthy baseline: clear `smbe`'s hit log with `: > /tmp/be_hits`. From `smclient`, make one user
     request with an up-to-three retry loop against `http://smmid:8080/`. Read the backend hit count
     and capture it as the event `calm` with field `mult=<count>`.
  2. Develop the failure: `touch /tmp/fail` in `smbe`. Clear the hit log again.
  3. Storm: make the identical single user request again from `smclient`. Read the backend hit count
     and capture it as the event `storm` with field `mult=<count>`.

  The invariant is the amplification: one user request is one backend hit when healthy, and the product
  of the two layers' retries -- three times three, nine -- once the backend fails.
hints:
  - "The client's retry loop: `docker exec smclient sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); wget -q -T 5 -O /dev/null http://smmid:8080/ && break; done'`."
  - "Count hits into a bare number: `n=$(docker exec smbe sh -c 'grep -c hit /tmp/be_hits'); cap calm mult=$n`."
  - "Clear the hit log between the two phases with `docker exec smbe sh -c ': > /tmp/be_hits'` so each count reflects one user request."
  - "Flip the backend to failing with `docker exec smbe sh -c 'touch /tmp/fail'` before the storm phase."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f smbe smmid smclient >/dev/null 2>&1 || true
  docker network rm smnet >/dev/null 2>&1 || true
  docker network create smnet >/dev/null
  docker run -d --name smbe     --network smnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name smmid    --network smnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name smclient --network smnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec smbe sh -c 'cat > /be.sh <<"EOF"
  #!/bin/sh
  echo hit >> /tmp/be_hits
  if [ -f /tmp/fail ]; then printf "HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\nbe down\n"; else printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nbe ok\n"; fi
  EOF
  chmod +x /be.sh'
  docker exec smmid sh -c 'cat > /mid.sh <<"EOF"
  #!/bin/sh
  i=0
  while [ $i -lt 3 ]; do
    i=$((i+1))
    if wget -q -T 3 -O /dev/null http://smbe/; then printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nmid ok\n"; exit 0; fi
  done
  printf "HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\nmid failed\n"
  EOF
  chmod +x /mid.sh'
  docker exec -d smbe  sh -c 'socat TCP-LISTEN:80,fork,reuseaddr EXEC:/be.sh'
  docker exec -d smmid sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/mid.sh'
  wait-for "docker exec smclient wget -q -T 5 -O- http://smmid:8080/" --timeout 30
checks:
  - name: "healthy, one user request is one backend hit"
    run: assert-evidence calm --where mult=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "failing, the two retry layers multiply one request into nine backend hits"
    run: assert-evidence storm --where mult=9 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec smbe sh -c ': > /tmp/be_hits'
  docker exec smclient sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); wget -q -T 5 -O /dev/null http://smmid:8080/ && break; done'
  n=$(docker exec smbe sh -c 'grep -c hit /tmp/be_hits'); cap calm mult=$n
  docker exec smbe sh -c 'touch /tmp/fail'
  docker exec smbe sh -c ': > /tmp/be_hits'
  docker exec smclient sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); wget -q -T 5 -O /dev/null http://smmid:8080/ && break; done'
  m=$(docker exec smbe sh -c 'grep -c hit /tmp/be_hits'); cap storm mult=$m
```

```quiz
id: storm-multiplier
question: "An edge service retries up to 3 times, each attempt calling a product service that itself retries a database up to 3 times. A single user request ultimately fails. How many times is the database hit, and why?"
options:
  - text: "Nine times: retries compose by multiplication across layers, so the load multiplier is 3 x 3, and the deepest dependency absorbs the full product"
    correct: true
  - text: "Six times: the retries add, 3 + 3, across the two layers"
    correct: false
  - text: "Three times: only the edge's retries reach the database"
    correct: false
  - text: "Once: a failed request is only attempted a single time end to end"
    correct: false
explain: "Each of the edge's three attempts is a full request through the product service, and each of those drives the product service's own three attempts against the database, so the counts multiply: 3 x 3 = 9. This is retry amplification, and the multiplier is the product of every per-layer retry count on the path. A third retrying layer would make it 27. The deepest dependency, usually the hardest to scale, takes the largest amplification."
```

```quiz
id: storm-metastable
question: "A brief backend hiccup triggers a retry storm. The hiccup ends seconds later, but the system stays down. Why doesn't it recover on its own?"
options:
  - text: "The retries have become the load: the backend is failing because of the amplified retry traffic and generating retries because it is failing, a self-sustaining metastable state the original trigger no longer controls"
    correct: true
  - text: "The hiccup permanently corrupted the backend, so it cannot serve requests anymore"
    correct: false
  - text: "The clients stopped retrying, so no requests reach the backend at all"
    correct: false
  - text: "Backoff and jitter slowed the retries so much that recovery simply takes a long time"
    correct: false
explain: "A metastable failure is a state the system stays trapped in under its own feedback after the trigger is gone. The amplified retry load keeps the backend overloaded, the overload keeps it failing, and the failures keep generating retries -- high load causes failure causes retries causes high load. Nothing is broken anymore, yet it will not climb out until the retry load is shed, which is why the fixes are about limiting retries (budgets, breakers) rather than tuning them."
```

```quiz
id: storm-backoff-insufficient
question: "A team already uses exponential backoff with jitter. Does that prevent the retry storm from amplifying a backend failure?"
options:
  - text: "No: backoff and jitter control when retries land, not how many there are; spreading nine requests over a few seconds still delivers nine requests to the backend"
    correct: true
  - text: "Yes: jitter reduces the total number of retries to one per client"
    correct: false
  - text: "Yes: exponential backoff caps the multiplier at the base delay"
    correct: false
  - text: "No, but only because the jitter window is too short; a longer window would prevent it"
    correct: false
explain: "Backoff and jitter solve the synchronisation problem from the previous lesson -- they stop retries from landing in the same instant -- but they do nothing about the count. Amplification is about the product of per-layer retry counts, and spreading those retries out in time leaves the total unchanged. You need a separate class of tool for the count: retry budgets, retrying at a single layer, deadlines, and circuit breakers. The two problems are orthogonal and both must be addressed."
```

```quiz
id: storm-single-layer
question: "What is the simplest and most effective way to keep retry amplification small in a multi-layer call path?"
options:
  - text: "Decide on one layer to own the retry and disable retries at every other layer, so the counts do not multiply"
    correct: true
  - text: "Increase the retry count at the deepest layer so failures are caught closest to the source"
    correct: false
  - text: "Add retries at every layer so each has its own chance to recover independently"
    correct: false
  - text: "Remove all timeouts so that slow calls are given time to succeed before a retry"
    correct: false
explain: "Retrying at every layer is usually an accident -- each team adds a reasonable-looking retry to its own client -- and the result is a multiplied count. Choosing a single layer to own retries collapses the product to that one layer's count: if only the edge retries three times, the multiplier is three, not nine. Retry budgets and deadlines bound it further, but the first and cheapest move is simply not retrying the same logical work at multiple levels of the stack."
```
</content>
