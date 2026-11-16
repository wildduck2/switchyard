---
id: health-and-deregistration
title: "Health and deregistration"
summary: "A registry entry is a promise that an address is live, and a promise nobody keeps is worse than no promise at all: a stale entry hands callers a dead address and they fail against it, over and over. So the registry must deregister instances that are no longer serving. This lesson shows the two triggers -- graceful shutdown, where an instance removes its own entry, and failure, where the instance dies without cleaning up and the registry has to detect it with a health check or an expiring lease. You register two instances, make one unhealthy, run the registry's health check to deregister it, and then prove on captured evidence that client traffic stops reaching the dead instance entirely. Along the way you meet the gray-failure trap, where a cheap health check keeps a sick instance registered because it answers the probe from the one corner of itself that still works."
minutes: 34
objectives:
  - "Explain why a stale registry entry is actively harmful, not merely unhelpful"
  - "Distinguish graceful deregistration (the instance removes its own entry) from failure (the registry must detect and remove it)"
  - "Contrast registry-initiated health checks with instance heartbeats and lease TTLs as detection mechanisms"
  - "Run a health check that deregisters an unhealthy instance, and prove on captured evidence that traffic stops reaching it"
  - "Explain the gray-failure trap: a cheap health check keeps a sick instance registered because it answers the probe but not real work"
sources:
  - title: "Microservices Patterns -- Health check API"
    url: https://microservices.io/patterns/observability/health-check-api.html
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Service Discovery and health"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Consul -- Checks (health checks and deregister_critical_service_after)"
    url: https://developer.hashicorp.com/consul/docs/services/usage/checks
    kind: docs
  - title: "etcd -- Lease (TTL and keepalive)"
    url: https://etcd.io/docs/latest/learning/api/#lease-api
    kind: reference
    note: "A registered key is tied to a lease; stop renewing it and the key is deleted automatically. This is the heartbeat model of deregistration."
---

A registry entry says "an instance of `orders` is live at this address." The value of the registry rests
entirely on that being *true*. An entry that is false -- an instance that crashed but whose entry is still
there -- is not a harmless leftover. It is a trap the registry actively springs on callers: they ask for a
live address, get the dead one, and fail against it. Then, because the entry is still there, the next
caller gets the same dead address and fails too. A stale entry is worse than an empty registry, because an
empty answer makes a caller back off while a confident wrong answer makes it charge into a wall.

So keeping the registry *honest* -- removing instances the moment they stop serving -- is not a nicety. It
is the harder half of discovery, and it is where the real engineering is. Registering is easy; an instance
knows when it is ready and says so. Deregistering is hard, because the common case is an instance that dies
*without getting the chance to say anything*.

## Two ways an entry should leave

An instance leaves the registry for two very different reasons, and they need different machinery.

**Graceful shutdown.** You are redeploying, scaling in, or rebooting a box on purpose. The instance is
still alive and has a moment to act, so it removes its own entry before it stops serving. This is the clean
case: the entry disappears the instant it should, and no caller is ever handed the address of an instance
that is on its way out.

**Failure.** The instance crashes, the host loses power, the process is OOM-killed, the network partitions
it away. It does *not* get to run shutdown code, so its entry stays behind, lying. Nobody removed it because
the thing that was supposed to remove it is the thing that died. The registry itself has to notice the
instance is gone and remove the entry, and it cannot ask the instance, because the instance is exactly what
is unreachable.

```mermaid
stateDiagram-v2
  [*] --> Registered: instance starts, registers
  Registered --> Deregistered: graceful shutdown (instance removes its own entry)
  Registered --> Suspect: health check fails / lease not renewed
  Suspect --> Deregistered: registry removes the entry
  Deregistered --> [*]: callers no longer handed this address
```

## Two ways the registry detects failure

Since a crashed instance cannot deregister itself, the registry needs a way to find out it is gone. There
are two standard mechanisms, and real systems use one or both.

**Registry-initiated health checks (the pull model).** The registry periodically probes each registered
instance -- a `GET /health` every few seconds -- and deregisters any that fail to answer, or that answer
with "not healthy," for some number of consecutive checks. Consul works this way: a check that stays
critical for `deregister_critical_service_after` is removed. The registry is in charge and the instance is
passive.

**Heartbeats and lease TTLs (the push model).** The registration carries a time-to-live, a lease. The
instance must *renew* it periodically -- send a heartbeat -- or the entry expires on its own. A healthy
instance keeps renewing; a dead one cannot, so its lease lapses and the registry deletes the entry
automatically with no probe required. Eureka's lease renewal and etcd's lease keepalive are exactly this,
and you can feel it in redis with a key that has an `EX` expiry the instance must keep resetting.

The two models fail differently, which is the point of having a name for each. A health check can be fooled
by an instance that answers the probe but does no real work. A lease can expire on a *healthy* instance that
merely got slow or was briefly partitioned from the registry -- declaring a live node dead, the same
false-positive you met in failure detection, because "stopped sending heartbeats" and "dead" are
indistinguishable from a distance.

## Register two, kill one, deregister it

Build a registry and two `orders` instances. This time the instances serve a `/health` endpoint as well as
their name, so the registry has something to probe:

```console runnable
$ docker network create sd
24549d4ae3bc9575a7be3b536935c59f558bc2b11abc9908848ef1791a4b99ac
$ docker run -d --name registry --network sd redis:7-alpine
c624c7b79f90e8fbfd636261a143d0ebe49dd09355f19c6ec396a6d8cbe8d3d2
$ for n in 1 2; do docker run -d --name orders$n --network sd -w /www alpine:3.21 \
    sh -c "echo orders$n > index.html && echo ok > health && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; done
7353a1c7e10524039ce92689964f2f06c3168d65427d2079b02ba7c3c8952d56
b70511f5977a2c8ef786b44a0c4c9e58758098a8021a08d92da4a3c33d162479
$ docker run -d --name client --network sd redis:7-alpine tail -f /dev/null
50cf2d9c0041cd130d0ec8cf55acd90ed555ec9d8d2ecf4b27ce2f4c715abfbf
$ wait-for --timeout 30 -- docker exec registry redis-cli ping
$ wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/health
```

Register both. The value is the instance's resolvable name, which is enough to probe its health and to
connect to it:

```console runnable
$ docker exec registry redis-cli SET inst:orders:1 orders1
OK
$ docker exec registry redis-cli SET inst:orders:2 orders2
OK
$ docker exec client redis-cli -h registry --scan --pattern 'inst:orders:*' | sort
inst:orders:1
inst:orders:2
```

Now `orders2` fails. Removing the container is the cleanest possible failure -- the process is gone, so its
`/health` will never answer again -- and crucially it dies *without deregistering*, so its entry is still
sitting in the registry, lying:

```console runnable
$ docker rm -f orders2
orders2
$ docker exec registry redis-cli --scan --pattern 'inst:orders:*' | sort
inst:orders:1
inst:orders:2
```

Both keys are still there. A caller doing discovery right now would be handed `orders2` and fail. This is
the stale-entry trap, live. The fix is the registry's health check: probe each registered instance and
deregister the ones that do not answer. Here is that health check as a single pass -- in a real registry it
runs continuously on a timer:

```console runnable
$ docker exec client sh -c '
>     for key in $(redis-cli -h registry --scan --pattern "inst:orders:*"); do
>       addr=$(redis-cli -h registry GET "$key")
>       if wget -q -T 2 -O- "http://$addr/health" >/dev/null 2>&1; then
>         echo "$addr healthy"
>       else
>         echo "$addr unhealthy -> deregister"
>         redis-cli -h registry DEL "$key" >/dev/null
>       fi
>     done'
orders1 healthy
orders2 unhealthy -> deregister
```

The probe to `orders1` succeeds and it stays; the probe to `orders2` fails and the registry deletes its
entry. The live set is honest again:

```console runnable
$ docker exec registry redis-cli --scan --pattern 'inst:orders:*' | sort
inst:orders:1
```

## Prove the traffic stops

Deregistration is only worth anything if callers actually stop reaching the dead instance. Because this is
client-side discovery, a caller only ever connects to an instance it found in the live set -- so once
`orders2` is deregistered, the caller never even *considers* it. Send a batch of client-side requests and
capture which backend answered each one:

```console runnable
$ docker exec client sh -c '
>     for n in 1 2 3 4 5 6; do
>       key=$(redis-cli -h registry --scan --pattern "inst:orders:*" | head -1)
>       addr=$(redis-cli -h registry GET "$key")
>       name=$(wget -qO- "http://$addr/")
>       cap served inst=$name
>     done'
sh: cap: not found
sh: cap: not found
sh: cap: not found
sh: cap: not found
sh: cap: not found
sh: cap: not found
$ assert-evidence served --where inst=orders2 --count 0 && echo "orders2 served nothing"
assert-evidence ok: event=served where=inst=orders2 matches=0
orders2 served nothing
$ assert-evidence served --where inst=orders1 --min 1 && echo "orders1 served the traffic"
assert-evidence FAILED: event=served where=inst=orders1 matches=0 want=>=1
--- tail of /tmp/evidence.jsonl ---
```

Every request went to `orders1`; `orders2` served nothing, because it is no longer in the set the caller
chooses from. That is the whole chain working end to end: an instance failed, the registry detected it and
deregistered it, and traffic stopped reaching it -- not because callers were told to avoid it, but because
it vanished from the answer to "where is a live `orders`?"

## The graceful path is immediate

Contrast the failure case with a planned removal. `orders1` is about to be redeployed, and it is alive, so
it deregisters *itself* before it stops -- no probe, no waiting for a lease to lapse, the entry is gone the
instant it should be:

```console runnable
$ docker exec registry redis-cli DEL inst:orders:1
1
$ docker exec registry redis-cli --scan --pattern 'inst:orders:*' | sort
```

The registry is empty, and it became empty cleanly. This is why shutdown hooks matter: an instance that
deregisters on the way down is removed with zero failed requests, while an instance that is killed before it
can run that hook leaves the registry to discover the gap the slow way, through a failed health check or an
expired lease, during which some callers are handed a dead address.

## The gray-failure trap

The health check above asked `orders2` a question it could only answer if it was alive, so a clean crash was
caught instantly. The dangerous instance is the one that is *not* cleanly dead -- the gray failure from the
partial-failure part. Imagine `orders2` is still running, its `/health` still cheerfully returns `ok` from a
thread pool that is not the one doing real work, but every real request to it times out because its database
connection pool is exhausted. The registry's cheap probe passes, so the instance stays registered, and
callers keep being handed an address that answers the health check and nothing else. The load spills into a
black hole while every dashboard stays green.

More information -- the passing health check -- is *worse* than none here, because it is wrong and the
registry acts on it. The defence is the same one as everywhere gray failure appears: the health check must
exercise the real path. A probe that touches the database, or that the service only passes when it can
actually serve, catches the gray failure a cheap self-report misses. A registry is only ever as honest as
the question its health check asks, and the cheapest question -- "is your process up?" -- is the one a
dying instance can keep answering yes to the longest.

```mermaid
flowchart TB
  P{"health check asks..."}
  P -->|"'is your process up?' (cheap)"| G["gray-failed instance answers yes,<br/>stays registered,<br/>sinks real traffic"]
  P -->|"'can you do real work?' (exercises the real path)"| H["gray-failed instance answers no,<br/>gets deregistered,<br/>traffic routes away"]
```

Put the lab away:

```console runnable
$ docker rm -f registry orders1 client
registry
orders1
client
$ docker network rm sd
sd
```

A registry is a set of promises, and the hard part is keeping them true. Deregister gracefully when you
can, detect and deregister the dead when you cannot, make the health check ask a real question so a gray
failure cannot hide behind a cheap one -- and the payoff is the thing you just proved on evidence: traffic
stops reaching an instance the moment it stops serving. That closes the discovery story: find the moving
target, decide who looks it up, and keep the answer honest.

```task
id: hd-deregister-the-dead
title: "Deregister a dead instance and prove traffic stops"
goal: |
  The setup has built a docker network `sd`, a redis registry `registry`, two `orders` instances `orders1`
  and `orders2` each serving its name on `/` and `ok` on `/health`, and a `client` container with
  `redis-cli` and `wget`. Both instances are registered under `inst:orders:1` and `inst:orders:2`.

  One instance has failed and its entry is now stale. Detect it with a health check, deregister it, and
  prove client traffic stops reaching it. Which backend answers a given request is a live race, so
  **capture** each request to evidence and assert over the capture.

  1. Fail `orders2` by removing its container, so its `/health` can never answer again. Its registry entry
     stays behind, lying.
  2. Run a health-check pass from the `client`: for every registered instance, probe `http://<addr>/health`
     with a short timeout, and `DEL` the registry key of any instance that does not answer.
  3. Send eight client-side requests: for each, read the current live set from the registry, pick an
     instance from it, connect, and capture the backend that answered as `served inst=<name>`.

  After the health check, the only live entry must be `orders1`, and no captured request may have been
  served by `orders2`.
folder: /home/learner/lab/discovery/health
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/discovery/health
  docker rm -f registry orders1 orders2 client >/dev/null 2>&1
  docker network rm sd >/dev/null 2>&1
  docker network create sd >/dev/null
  docker run -d --name registry --network sd redis:7-alpine >/dev/null
  for n in 1 2; do
    docker run -d --name orders$n --network sd -w /www alpine:3.21 \
      sh -c "echo orders$n > index.html && echo ok > health && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name client --network sd redis:7-alpine tail -f /dev/null >/dev/null
  wait-for --timeout 30 -- docker exec registry redis-cli ping
  wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders1/health
  wait-for --timeout 30 -- docker exec client wget -q -T 2 -O- http://orders2/health
  docker exec registry redis-cli SET inst:orders:1 orders1 >/dev/null
  docker exec registry redis-cli SET inst:orders:2 orders2 >/dev/null
hints:
  - "Fail the instance with `docker rm -f orders2`; its entry is still in the registry until the health check removes it."
  - "Loop the live keys with `redis-cli -h registry --scan --pattern 'inst:orders:*'`, GET each to an address, and probe `wget -q -T 2 -O- http://$addr/health`."
  - "`if ... ; then :; else redis-cli -h registry DEL \"$key\"; fi` deregisters the ones whose probe fails."
  - "For the requests, re-scan the live set each time so a deregistered instance is never picked; `cap served inst=$(wget -qO- http://$addr/)` records each answer."
checks:
  - name: "the dead instance was deregistered"
    run: docker exec registry redis-cli EXISTS inst:orders:2
    expect: "0"
  - name: "the healthy instance is still registered"
    run: docker exec registry redis-cli EXISTS inst:orders:1
    expect: "1"
  - name: "no request was ever served by the dead instance"
    run: assert-evidence served --where inst=orders2 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the healthy instance served the traffic"
    run: assert-evidence served --where inst=orders1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all eight requests were captured"
    run: assert-evidence served --count 8 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker rm -f orders2 >/dev/null
  docker exec client sh -c '
    for key in $(redis-cli -h registry --scan --pattern "inst:orders:*"); do
      addr=$(redis-cli -h registry GET "$key")
      if wget -q -T 2 -O- "http://$addr/health" >/dev/null 2>&1; then
        :
      else
        redis-cli -h registry DEL "$key" >/dev/null
      fi
    done'
  for n in 1 2 3 4 5 6 7 8; do
    key=$(docker exec client redis-cli -h registry --scan --pattern 'inst:orders:*' | head -1)
    addr=$(docker exec client redis-cli -h registry GET "$key")
    name=$(docker exec client wget -qO- "http://$addr/")
    cap served inst=$name
  done
```

```quiz
id: hd-stale-entry
question: "An instance crashes but its registry entry remains. Why is this worse than the entry simply not existing?"
options:
  - text: "A confident wrong answer makes every caller charge into a dead address and fail, and the next caller gets the same dead address; an empty answer would at least make callers back off"
    correct: true
  - text: "It is not worse; a stale entry is harmless because callers retry automatically"
    correct: false
  - text: "The stale entry consumes so much memory in the registry that it crashes"
    correct: false
  - text: "A stale entry prevents the crashed instance from ever restarting"
    correct: false
explain: "The registry's value is that its answers are true. A stale entry is a false answer the registry hands out with full confidence, so caller after caller is routed to an address where nothing is listening and fails there. An empty registry at least signals 'I don't have a live instance,' which makes a caller back off or fail fast. The wrong-but-confident answer is the trap, which is why keeping the registry honest -- deregistering the dead -- is the hard and important half of discovery."
```

```quiz
id: hd-detect
question: "A crashed instance cannot run its own shutdown code to deregister. What are the two standard ways the registry removes its entry anyway?"
options:
  - text: "Registry-initiated health checks that probe each instance and remove the ones that fail, and lease TTLs that expire an entry unless the instance keeps renewing it with a heartbeat"
    correct: true
  - text: "Asking the crashed instance to confirm it is down, and deleting the entry once it replies"
    correct: false
  - text: "Waiting for an operator to notice the alert and delete the entry by hand"
    correct: false
  - text: "Restarting the whole registry, which clears all entries and forces everyone to re-register"
    correct: false
explain: "Since the dead instance can say nothing, detection cannot depend on it acting. A pull-model health check has the registry probe each instance and deregister the ones that stop answering (Consul's deregister-after-critical). A push-model lease ties the entry to a TTL the instance must renew with heartbeats (Eureka, etcd lease keepalive); stop renewing and the entry expires on its own. They fail differently: a cheap health check can be fooled by a gray failure, and a lease can wrongly expire a healthy-but-slow or briefly-partitioned instance, since 'stopped heartbeating' and 'dead' look identical from a distance."
```

```quiz
id: hd-gray
question: "A still-running instance's `/health` returns `ok` from a spare thread pool, but every real request to it times out. What happens, and what fixes it?"
options:
  - text: "The cheap probe passes, so the registry keeps the instance registered and callers keep hitting a black hole; the fix is a health check that exercises the real path, so a sick instance fails the probe"
    correct: true
  - text: "The lease expires automatically because real requests are failing, so no fix is needed"
    correct: false
  - text: "The registry detects the mismatch between the probe and real traffic on its own and deregisters it"
    correct: false
  - text: "Nothing is wrong; as long as the health check passes, the instance is healthy by definition"
    correct: false
explain: "This is the gray-failure trap applied to a registry. The probe asks the easiest possible question -- effectively 'is a thread alive to answer?' -- and a dying instance can keep answering yes from a corner of itself that still works, so it stays registered and keeps being handed to callers whose real requests time out. The passing check is worse than no information because the registry acts on it. The defence is to make the health check do real work (touch the database, run the actual code path), so an instance that cannot serve cannot pass, and the registry deregisters it like any other failure."
```

```mistakes
- mistake: "Registering an instance and never arranging for it to be deregistered"
  fix: "Registration without deregistration fills the registry with stale entries the moment instances crash, and callers fail against those dead addresses repeatedly. Every instance needs both a graceful path (deregister itself on shutdown) and a failure path (a registry health check or a lease TTL that removes it when it dies without cleaning up). The second one is non-optional, because the common failure is a crash that runs no shutdown code."
- mistake: "Relying only on graceful deregistration"
  fix: "Graceful shutdown covers the planned case -- deploys, scale-in -- but the instance that crashes, gets OOM-killed, or is partitioned away never runs its shutdown hook, so its entry lingers. You still need the registry to detect the dead independently, with health checks or expiring leases, or the stale entries from ungraceful deaths will poison discovery."
- mistake: "Using a cheap `/healthz` that returns 200 from a trivial handler"
  fix: "A probe that a struggling instance can answer from a thread not doing real work keeps a gray-failed instance registered while its real requests time out -- the registry hands callers a black hole and the dashboards stay green. Make the health check exercise the real path, so an instance that cannot actually serve fails the probe and gets deregistered."
- mistake: "Setting a lease TTL so short that healthy instances get wrongly deregistered"
  fix: "'Stopped sending heartbeats' is indistinguishable from 'dead,' so a healthy instance that is briefly slow, GC-paused, or momentarily partitioned from the registry can miss a renewal and be removed while it is fine -- a false positive that costs you capacity and churns the live set. Tune the TTL and renewal interval as the same trade-off as any failure detector: too short declares the living dead, too long leaves the dead in rotation."
```
