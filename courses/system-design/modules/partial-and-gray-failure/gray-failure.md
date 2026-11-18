---
id: gray-failure
title: "Gray failure"
summary: "A crashed node is honest -- it refuses connections and failover routes around it. The expensive failure is the node that keeps passing its health check while serving none of its real traffic, because nothing routes around a node that claims to be fine. This lesson builds that node for real: a service whose cheap /healthz answers 200 from a path that touches nothing, and whose real work needs a backend you partition away. The health check stays green, real requests fail, and the only way to see it is a deep probe from the outside that exercises the real path. You capture both views at the same instant and assert the gap that defines gray failure."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define gray failure as differential observability: the system sees itself healthy while an observer sees it failing"
  - "Build a service whose shallow health check passes while its real work fails because a backend is cut"
  - "Show why a load balancer keeps sending traffic to a gray-failed node, and why that is worse than a crash"
  - "Detect gray failure from the outside with a deep end-to-end probe instead of a cheap self-report"
  - "Capture the health view and the work view at the same moment and assert the gap as an invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Gray Failure: The Achilles' Heel of Cloud-Scale Systems (Huang et al., HotOS 2017)"
    url: https://www.microsoft.com/en-us/research/publication/gray-failure-the-achilles-heel-of-cloud-scale-systems/
resources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: guide
  - title: "Health checks and graceful degradation"
    url: https://aws.amazon.com/builders-library/implementing-health-checks/
    kind: article
---

The previous lesson left you with a node that was both usable and failing, and a hint that a health
check must exercise real work rather than report on itself. This lesson is that hint made concrete,
and it is the failure that quietly does the most damage in real systems, because it hides inside the
very mechanism you built to catch failure.

**Gray failure** is a node that is degraded in a way its own monitoring misses. The crisp way to say
it, from the Huang paper that named it, is **differential observability**: the system's internal view
of its own health and an external observer's view of it have *diverged*. Internally the node looks
fine -- the health check passes, the process is up, the dashboard is green. Externally, to the client
trying to get work done, it is failing. A clean crash has no such gap: the node and the client agree
it is dead. Gray failure is the gap itself, and the gap is the problem, because every automated
response you have -- failover, eviction, routing -- is driven by the internal view, and the internal
view says nothing is wrong.

Why is that worse than a crash? A crashed node is self-announcing. Connections are refused instantly,
the failure detector fires, the load balancer pulls it from rotation, traffic flows to the survivors.
The dead node is honest about being dead, and honesty is easy to handle. A gray-failed node *lies by
omission*: it keeps answering the health check from a code path that is not the one doing real work,
so the load balancer sees green and keeps routing to it, and it sinks a large fraction of your traffic
into a black hole while every dashboard stays calm. More information -- the passing health check -- is
worse than none here, because it is wrong information your automation acts on.

```mermaid
flowchart TB
  LB[load balancer] -->|GET /healthz| H["shallow check:<br/>static path, touches nothing"]
  H -->|200 OK| LB
  LB -->|real traffic| W["real work:<br/>needs the backend"]
  W -->|backend cut| X["fails silently"]
  LB -. "sees only green,<br/>keeps routing here" .-> W
  style X fill:#fff,stroke:#c00
```

## Build a node that lies

The ingredients are a frontend whose health check is cheap and self-contained, a backend the frontend
needs for real work, and a cut between them. All three are `nicolaka/netshoot` containers with
`--cap-add NET_ADMIN`, because the cut is a `netsim partition` and the partition installs drop rules
inside the containers on each side.

```console runnable
$ docker network create graynet
4cd64abc7269ba3d13f1581380ced7868403dae522ea1d084b25c18e4cbbfdd2
$ docker run -d --name db     --network graynet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
a9fbde5fdd5026f9c9c84cdd1eaf44370d0a8283814d2f02ab463788e5da7a1a
$ docker run -d --name svc    --network graynet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
d1add31bc891a1f8b11fa2eac351da1bf81f7daf94f8a82bf108e86e5c746245
$ docker run -d --name prober --network graynet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
54157614bc490594d7d7b78c009e2cdf706137320986e3faec6d3bf67b2815f3
```

The backend answers a plain request, standing in for a datastore the real work depends on:

```console runnable
$ docker exec -d db sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\ndb ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
```

Now the service, and this is the whole trick. It runs **two** responders. The health responder on
port 80 answers `healthy` from a static string -- it touches nothing, which is exactly what a cheap
`/healthz` does in the wild. The work responder on port 8080 runs a small script that must reach `db`
to do its job, and reports success only if it can:

```console runnable
$ docker exec svc sh -c 'cat > /work.sh <<"EOF"
> #!/bin/sh
> if wget -q -T 3 -O /dev/null http://db/; then
>   printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nwork ok\n"
> else
>   printf "HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\nwork failed\n"
> fi
> EOF
> chmod +x /work.sh'
$ docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nhealthy\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
$ docker exec -d svc sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/work.sh'
```

Wait for both paths to be live from the prober -- the shallow health path and the deep work path --
before you touch anything, because a responder that has not bound its socket yet looks exactly like a
failed one:

```console runnable
$ wait-for 'docker exec prober sh -c 'wget -q -T 2 -O- http://svc/ | grep -q healthy'' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ wait-for 'docker exec prober sh -c 'wget -q -T 5 -O- http://svc:8080/ | grep -q "work ok"'' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

With the backend reachable, both probes are green, as they should be for a genuinely healthy node:

```console runnable
$ docker exec prober sh -c 'wget -q -T 2 -O- http://svc/'
healthy
$ docker exec prober sh -c 'wget -q -T 5 -O- http://svc:8080/'
work ok
```

## Cut the backend and watch the lie appear

Now cut `svc` from `db` only. The prober's link to `svc` is untouched, so the load balancer's path to
the node is perfectly intact; what is gone is the node's path to the thing it needs to do real work:

```console runnable
$ netsim partition svc db
netsim: partitioned svc<->db
```

The health check is unmoved. It never touched `db`, and the prober can still reach `svc`, so it
answers `healthy` exactly as before:

```console runnable
$ docker exec prober sh -c 'wget -q -T 2 -O- http://svc/'
healthy
```

The real work, over the same intact prober-to-`svc` link, now fails -- because inside `svc` the work
script's `wget` to `db` is dropped at the partition and times out:

```console runnable
$ docker exec prober sh -c 'wget -q -T 8 -O- http://svc:8080/' || echo "WORK FAILED"
wget: server returned error: HTTP/1.0 503 Unavailable
WORK FAILED
```

There it is: a node reporting health it does not have. A load balancer polling `/healthz` sees green
and keeps every client pointed at `svc`, and every client's real request falls into the hole. Nothing
in the system's own view is wrong, so nothing fails over, nothing pages, nothing routes around it. The
node is, in the precise sense, lying -- not because anyone wrote it to lie, but because the signal it
reports (a static string over an intact link) and the capability it is trusted to have (reaching the
backend) were never the same thing.

```mermaid
sequenceDiagram
  participant P as prober / LB
  participant S as svc
  participant D as db
  Note over S,D: netsim partition svc db
  P->>S: GET /healthz
  S-->>P: 200 healthy
  Note over P: internal view = HEALTHY
  P->>S: GET :8080 (real work)
  S->>D: wget db
  D--xS: dropped at the partition
  S-->>P: 503 work failed
  Note over P: external view = FAILING
```

## Detect it from the outside

The fix is not a cleverer health check that the node runs on itself; the node cannot report a
capability it has lost the ability to test, which is the whole trap. The fix is to move the vantage
point. A **deep probe** -- also called an end-to-end or black-box probe -- is a request made from
outside the node that exercises the real path, backend and all, and judges the node by whether real
work completed. That is precisely the `:8080` request the prober just made, and it caught the failure
the health check could not, because it is subject to the same dependency the real traffic is.

The design rule that falls out: the thing you probe should be the thing you promise. If you promise
clients that `svc` can serve work, probe work, not liveness. Shallow health checks are not useless --
they are cheap and they catch clean crashes fast -- but they must not be the only signal, and they must
never be mistaken for a statement about whether real work succeeds. Real monitoring pairs a cheap
liveness check with a periodic deep probe and alarms on the *gap* between them, because the gap is the
gray-failure signal.

Heal the partition and confirm the node recovers real capability on its own:

```console runnable
$ netsim heal svc db
netsim: healed svc<->db
$ docker exec prober sh -c 'wget -q -T 5 -O- http://svc:8080/'
work ok
```

## Assert the gap

The invariant that defines gray failure is the gap itself: at one instant the shallow check says
healthy and the deep probe says failing. Whether a given probe races the healing is timing-dependent,
so you capture each view while the partition holds and assert the two captured records, never a live
pair of requests.

```task
id: gray-two-views
title: "Green on the check, dark on the work"
goal: |
  The setup has built a network `gxnet` with three `nicolaka/netshoot` nodes: a backend `gxdb`, a
  service `gxsvc`, and a `gxprober`, all with NET_ADMIN. `gxsvc` serves a static health responder on
  port 80 (`healthy`, touching nothing) and a work responder on port 8080 that returns `work ok` only
  if it can reach `gxdb`. The setup has confirmed both the health and the work probes are green on a
  healthy backend.

  Reproduce gray failure and capture both views at the same moment.

  1. Cut `gxsvc` from `gxdb` only, with `netsim partition`. Leave the prober's link to `gxsvc` alone.
  2. From `gxprober`, probe the shallow health path `http://gxsvc/`. Capture the event `health` with
     `ok=1` if it returned `healthy`, else `ok=0`.
  3. From `gxprober`, probe the deep work path `http://gxsvc:8080/` with a longer timeout. Capture the
     event `work` with `ok=1` if it returned `work ok`, else `ok=0`.
  4. Heal with `netsim heal gxsvc gxdb`.

  Both outcomes are invariants of the partition -- the health path never touches the backend, the work
  path always needs it -- so capture each with `cap` and let the check assert the gap.
hints:
  - "`netsim partition gxsvc gxdb` cuts both directions between just those two; the prober is untouched."
  - "Health: `docker exec gxprober sh -c 'wget -q -T 2 -O- http://gxsvc/ | grep -q healthy' && cap health ok=1 || cap health ok=0`."
  - "Work needs time for the inner wget to gxdb to time out, so give the outer probe a longer budget: `wget -q -T 8 -O- http://gxsvc:8080/ | grep -q \"work ok\"`."
  - "Heal with `netsim heal gxsvc gxdb` at the end so the final deep probe runs on a restored backend."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f gxdb gxsvc gxprober >/dev/null 2>&1 || true
  docker network rm gxnet >/dev/null 2>&1 || true
  docker network create gxnet >/dev/null
  docker run -d --name gxdb     --network gxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name gxsvc    --network gxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name gxprober --network gxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -d gxdb sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\ndb ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
  docker exec gxsvc sh -c 'printf "#!/bin/sh\nif wget -q -T 3 -O /dev/null http://gxdb/; then printf \"HTTP/1.0 200 OK\\r\\nConnection: close\\r\\n\\r\\nwork ok\\n\"; else printf \"HTTP/1.0 503 Unavailable\\r\\nConnection: close\\r\\n\\r\\nwork failed\\n\"; fi\n" > /work.sh && chmod +x /work.sh'
  docker exec -d gxsvc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nhealthy\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
  docker exec -d gxsvc sh -c 'socat TCP-LISTEN:8080,fork,reuseaddr EXEC:/work.sh'
  wait-for 'docker exec gxprober sh -c 'wget -q -T 2 -O- http://gxsvc/ | grep -q healthy'' --timeout 30
  wait-for 'docker exec gxprober sh -c 'wget -q -T 5 -O- http://gxsvc:8080/ | grep -q "work ok"'' --timeout 30
checks:
  - name: "the shallow health check stayed green during the cut"
    run: assert-evidence health --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the deep work probe failed at the same moment"
    run: assert-evidence work --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "real work recovers once the backend is healed"
    run: docker exec gxprober sh -c 'wget -q -T 5 -O- http://gxsvc:8080/'
    expect: work ok
    within: 20
solution: |
  netsim partition gxsvc gxdb
  docker exec gxprober sh -c 'wget -q -T 2 -O- http://gxsvc/ | grep -q healthy' && cap health ok=1 || cap health ok=0
  docker exec gxprober sh -c 'wget -q -T 8 -O- http://gxsvc:8080/ | grep -q "work ok"' && cap work ok=1 || cap work ok=0
  netsim heal gxsvc gxdb
```

Tidy up:

```console runnable
$ docker rm -f db svc prober
db
svc
prober
$ docker network rm graynet
graynet
```

Gray failure is the reason a green dashboard is not evidence that anything works, and the reason
mature systems treat their own health reports with suspicion and spend real effort on outside-in
probing. It is the same lesson as the intermittent node from before, one level up: the signal a system
reports about itself and the capability a client depends on are different things, and a failure that
hides in the difference is the one that stays hidden longest. The next lesson, the two generals, drills
into the root of why even a correct acknowledgement cannot close that gap for certain.

```quiz
id: gray-diff-obs
question: "What precisely makes a failure a 'gray' failure rather than an ordinary outage?"
options:
  - text: "Differential observability: the system's internal view of its own health and an external observer's view have diverged -- it looks fine to itself while failing for clients"
    correct: true
  - text: "The failure is intermittent, flipping between working and broken several times a second"
    correct: false
  - text: "The failure corrupts data on disk rather than refusing requests"
    correct: false
  - text: "The failure affects only some clients because of a network partition between them and the node"
    correct: false
explain: "Gray failure is defined by the gap between what the node reports about itself and what an observer experiences. The node's own monitoring says healthy -- the process is up, the health check passes -- while a client trying to do real work sees failure. A clean crash has no such gap, which is why it is easy; the gray case is hard precisely because the signal driving all your automation disagrees with reality."
```

```quiz
id: gray-worse-than-crash
question: "Why does a gray-failed node often cause more damage than a cleanly crashed one?"
options:
  - text: "A crash is self-announcing, so failover routes around it; a gray node keeps passing its health check, so the load balancer keeps sending it traffic it silently drops, with every dashboard green"
    correct: true
  - text: "A gray node uses more CPU, which starves its neighbours on the same host"
    correct: false
  - text: "A crash is logged and a gray failure is not, so nobody can debug the gray one afterward"
    correct: false
  - text: "There is no real difference; both are caught by the same timeout on the load balancer"
    correct: false
explain: "A crashed node refuses connections immediately, the failure detector fires, and traffic shifts to the survivors -- the node is honest about being dead. A gray node answers its health check from a path that is not the one doing real work, so nothing routes around it and it sinks a large share of traffic into a black hole while monitoring stays calm. Here the passing health check is worse than no signal at all, because it is wrong and your automation trusts it."
```

```quiz
id: gray-deep-probe
question: "You cannot make the node's self-check catch its own gray failure. What detects it instead?"
options:
  - text: "A deep end-to-end probe from outside the node that exercises the real path, backend and all, and judges the node by whether real work completed"
    correct: true
  - text: "A faster health check that polls /healthz every second instead of every ten"
    correct: false
  - text: "A second health endpoint on the node that returns the node's CPU and memory usage"
    correct: false
  - text: "A longer timeout on the load balancer so it waits out the slow responses"
    correct: false
explain: "The node cannot report a capability it has lost the ability to test -- that is the trap. Moving the vantage point outside the node and probing the real path, subject to the same dependencies real traffic has, is what surfaces the gap. The rule is to probe the thing you promise: if you promise clients that the service can do work, probe work, not liveness, and alarm on the gap between the cheap liveness check and the deep probe."
```
