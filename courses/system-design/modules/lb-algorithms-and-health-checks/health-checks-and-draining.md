---
id: health-checks-and-draining
title: "Health checks and draining"
summary: "A load balancer is only as good as its idea of which backends are alive, and that idea is always a guess made from a distance. This lesson shows the two ways a backend leaves rotation: it fails, and the balancer notices and routes around it, or you take it out on purpose to deploy. You kill a backend and watch nginx's passive health check mark it down while proxy_next_upstream retries the request onto a live backend so the client never sees the failure. Then you drain a backend gracefully -- mark it down and reload -- so it stops taking new requests while the ones in flight finish. Along the way you meet the difference between a backend that is honestly dead and one that lies about its health, which is the hard case."
minutes: 32
objectives:
  - "Explain passive health checks: how max_fails and fail_timeout take a failing backend out of rotation"
  - "Kill a backend and show proxy_next_upstream retry the request onto a live one so the client sees no failure"
  - "Drain a backend for deploy by marking it down and reloading, so in-flight requests finish and no new ones arrive"
  - "Contrast active and passive health checks, and why a gray-failed backend defeats a cheap check"
sources:
  - title: "Site Reliability Engineering -- Load Balancing in the Datacenter (health checking and the backend subset)"
    url: https://sre.google/sre-book/load-balancing-datacenter/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "nginx ngx_http_upstream_module (server parameters: max_fails, fail_timeout, down)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
    kind: docs
  - title: "nginx ngx_http_proxy_module (proxy_next_upstream)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
    kind: docs
    note: "The directive that retries a failed upstream request onto the next backend before the client ever sees an error."
---

Picking a backend, the subject of the last lesson, assumes you have a pool of backends that all work.
The second half of a load balancer's job is keeping that assumption true: noticing when a backend has
stopped working and taking it out of rotation, and putting it back when it recovers. Get this wrong
and the cleverest balancing rule in the world will cheerfully send a third of your traffic into a
backend that is dead, because as far as the rule knows it is still a member of the pool.

A backend leaves rotation two ways. The first is that it fails -- crashes, hangs, starts returning
errors -- and the balancer has to *detect* that and route around it. The second is that you take it
out *on purpose*, to deploy new code or reboot the box, and here the goal is the opposite of
detection: you know it is going away, and you want it to leave quietly, finishing the requests it is
already holding and refusing no new ones abruptly. The first is a health check. The second is a
drain. They are different problems and this lesson does both.

```mermaid
stateDiagram-v2
  [*] --> Up
  Up --> Suspect: a request to it fails
  Suspect --> Down: max_fails reached
  Down --> Up: fail_timeout passes, a probe succeeds
  Up --> Draining: you mark it down for deploy
  Draining --> Out: in-flight requests finish
  Out --> Up: you bring it back after deploy
```

## Passive health checks: notice by failing

The cheapest health check is no separate check at all. Open-source nginx watches the real traffic it
is already sending: if a request to a backend fails, that counts against the backend, and after
`max_fails` failures inside a `fail_timeout` window nginx marks it unavailable and stops sending it
new requests until the window passes. This is a *passive* check -- the signal is the production
traffic itself, not a side probe. It costs nothing extra and it has one blind spot we will get to.

The directive that makes it invisible to the client is `proxy_next_upstream`. When a request to a
backend fails in one of the listed ways -- a refused connection, a timeout, a 5xx -- nginx does not
return the error to the client. It retries the *same request* on the next backend in the pool, and
only the client-facing reply from a working backend comes back. The user never learns that their
request first hit a dead box. Build a pool wired for exactly that:

```console runnable
$ docker network create lb
f9987b29f1b4d42bb7ab87dc29b0adc15a6ac0094f8d232504dfa0ea199adaf8
$ for n in b1 b2 b3; do docker run -d --name $n --network lb -w /www alpine:3.21 sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; done
1dc1464565de417547dba90005ee8ba9c1b8e74e2cc0883246b31e9cae6a0bc1
150565494ac90d09fd223c7afb3bf99dc060594896555cba3bc0460511aba492
a975e0f4e142d15c5b5125bbeaeeae4d803bb097308ce0d7ef30fcdae6aa7b11
$ docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null
e002b30c10e10252417b12a079168808e2af5893f9bfad923c53b58bb8c1ffec
```

```console runnable
$ mkdir -p /home/learner/lab/lb/health
$ printf 'upstream pool { server b1 max_fails=1 fail_timeout=5s; server b2 max_fails=1 fail_timeout=5s; server b3 max_fails=1 fail_timeout=5s; }\nserver { listen 80; location / { proxy_pass http://pool; proxy_connect_timeout 2s; proxy_next_upstream error timeout http_502 http_503 http_504; } }\n' > /home/learner/lab/lb/health/lb.conf
$ docker run -d --name lb --network lb -v /home/learner/lab/lb/health/lb.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine
a9de767f9b157ea1f9d547c4e841ac466aeb76a3d5a01a8295279f2c37babc17
$ wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lb/
```

All three answer, in rotation:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 6); do wget -qO- http://lb/; done' | sort | uniq -c
      3 b1
      3 b2
```

Now crash a backend. Removing the container is the cleanest possible failure: the port is gone, so a
connection to b2 is refused instantly:

```console runnable
$ docker rm -f b2
b2
```

Send a batch of requests. Here is the thing to notice: *none of them fail*. When a request is routed
to b2, the connection is refused, nginx counts the failure and immediately retries the request on b1
or b3, and the client gets a valid name back. After the first failure (`max_fails=1`) nginx marks b2
down and stops routing to it at all. The client output is all b1 and b3, no errors, no b2:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 12); do wget -qO- --timeout=3 http://lb/ || echo FAIL; done' | sort | uniq -c
      8 b1
      4 b3
```

That is the whole promise of a health check wired to `proxy_next_upstream`: a backend died, the pool
absorbed it, and the blast radius at the client was zero. The failure did not disappear -- nginx saw
it, which is why b2 is now out -- it just did not reach the user.

```mermaid
sequenceDiagram
  participant C as client
  participant LB as load balancer
  participant B2 as b2 (dead)
  participant B3 as b3 (alive)
  C->>LB: GET /
  LB->>B2: forward
  B2--xLB: connection refused
  Note over LB: count failure, mark b2 down,<br/>proxy_next_upstream
  LB->>B3: retry same request
  B3-->>LB: 200 "b3"
  LB-->>C: 200 "b3"
```

## The blind spot: passive checks only see traffic they send

A passive check learns a backend is bad by sending it a real request and watching it fail. That has a
cost you pay in production: the request that *discovers* the failure is a real user's request, and
while `proxy_next_upstream` retries it onto a healthy backend so the user does not see an error, you
have still spent a connection attempt and a timeout on a dead box. If the failure mode is a slow
timeout rather than an instant refusal, that is real latency added to a real request before the retry
kicks in.

An *active* health check fixes this by probing out of band: a dedicated `GET /healthz` every few
seconds, on a schedule, independent of user traffic, so a backend is known-bad before a user's
request ever reaches it. HAProxy, Envoy and nginx's commercial build do this; open-source nginx does
not, which is why its passive check is the one you meet first. Active checks cost a little steady
probe traffic and buy you detection that does not ride on a user's unlucky request.

Both share a deeper blind spot, and it is the one from [[partial-and-gray-failure]]: a health check
is only as honest as the thing it probes. A cheap `GET /healthz` that returns 200 from a thread pool
that is not the one doing real work will keep passing while every real request times out -- the disk
is thrashing, the connection pool is drained, and the backend is a black hole that still answers the
probe. The load balancer sees green and keeps feeding it traffic. A *gray-failed* backend is harder
than a dead one precisely because it lies: the dead backend refuses connections and gets routed
around, while the gray one claims health it does not have. The fix is to make the health check
exercise a real path -- a probe that touches the database or the real work -- rather than a
self-report that a struggling backend can keep answering from the one corner of itself that still
works.

## Draining: leave on purpose, quietly

Crashing is the failure case. Deploying is the planned case, and it wants the opposite behaviour. You
are about to take b3 down to ship new code, and you know it in advance. If you just kill it, every
request in flight to b3 at that instant is a refused connection that has to be retried -- survivable,
thanks to `proxy_next_upstream`, but needless. The polite way is to *drain*: tell the balancer to stop
sending b3 new requests, let the ones it is already handling finish, and only then stop the process.

In nginx you drain by marking the server `down` in the config and reloading. The `down` parameter
takes a backend out of rotation without removing it from the pool, and a reload is graceful: nginx
starts new worker processes with the new config and lets the old workers finish their in-flight
requests before exiting. No connection is cut mid-request. Rewrite the config with b3 down and reload:

```console runnable
$ printf 'upstream pool { server b1 max_fails=1 fail_timeout=5s; server b3 max_fails=1 fail_timeout=5s down; }\nserver { listen 80; location / { proxy_pass http://pool; proxy_connect_timeout 2s; proxy_next_upstream error timeout http_502 http_503 http_504; } }\n' > /home/learner/lab/lb/health/lb.conf
$ docker exec lb nginx -s reload
2026/11/14 02:08:10 [notice] 25#25: signal process started
```

With b2 crashed and b3 drained, b1 is the only backend left taking new requests, and every request
still succeeds:

```console runnable
$ docker exec cli sh -c 'for i in $(seq 9); do wget -qO- --timeout=3 http://lb/ || echo FAIL; done' | sort | uniq -c
      9 b1
```

The difference between the crash and the drain is where the cost lands. The crash took b2 out but
spent a failed connection and a retry to discover it. The drain took b3 out with no failed request at
all, because you told the balancer in advance. That is why a real deploy drains each backend, waits
for it to go quiet, ships, waits for it to pass its check again, and only then moves to the next --
the rolling deploy that keeps the service up throughout, which failover and rollout build on in
[[failover-and-its-failure-modes]].

Put the pool away:

```console runnable
$ docker rm -f lb cli b1 b3
lb
cli
b1
b3
$ docker network rm lb
lb
```

```quiz
id: hcd-passive
question: "A backend crashes and its connections are now refused. With `max_fails=1` and `proxy_next_upstream error ...`, what does the client see for a request that gets routed to the dead backend?"
options:
  - text: "A valid response from a live backend: nginx counts the refused connection as a failure, retries the same request on the next backend, and returns that reply; it also marks the dead backend down so later requests skip it"
    correct: true
  - text: "A 502 error, because the backend it was routed to is down"
    correct: false
  - text: "A hang until the fail_timeout expires, then an error"
    correct: false
  - text: "Nothing changes, because passive checks only work with a separate health endpoint"
    correct: false
explain: "proxy_next_upstream is what makes the failure invisible. The request routed to the dead backend gets a refused connection; nginx does not forward that to the client, it retries the same request on another backend and returns the working reply. The failure still counts against the dead backend, so after max_fails it is marked down and skipped. The user sees a normal response; the pool absorbed the crash."
```

```quiz
id: hcd-active-vs-passive
question: "What does an active health check give you that nginx's passive check does not?"
options:
  - text: "Detection out of band: a scheduled probe marks a backend bad before a user's request ever reaches it, instead of learning from a real request that fails"
    correct: true
  - text: "The ability to retry a failed request on another backend, which passive checks cannot do"
    correct: false
  - text: "Immunity to gray failure, because active checks always probe real work"
    correct: false
  - text: "Lower latency on every request, because active checks cache the backend list"
    correct: false
  - text: "Nothing; active and passive checks are two names for the same mechanism"
    correct: false
explain: "A passive check learns a backend is bad from a real request that fails, so a user's request pays the discovery cost. An active check probes on a schedule, independent of user traffic, so the backend is known-bad before any user hits it. Neither is immune to gray failure on its own -- a cheap probe that hits a healthy-looking corner of a struggling backend passes while real work fails; that takes a probe of real work to catch."
```

```quiz
id: hcd-drain
question: "You need to deploy to a backend. Why drain it (mark it down and reload) instead of just killing the process?"
options:
  - text: "Draining stops new requests while letting in-flight ones finish on a graceful reload, so no request is cut mid-flight; killing it refuses every in-flight request and forces a retry, which is needless when the removal was planned"
    correct: true
  - text: "Draining is faster than killing, so the deploy finishes sooner"
    correct: false
  - text: "Killing the process corrupts the backend's disk, while draining does not"
    correct: false
  - text: "There is no difference; proxy_next_upstream handles both the same way"
    correct: false
explain: "A planned removal should be quiet. Marking the server down takes it out of rotation for new requests, and nginx's graceful reload lets old workers finish the requests they are already handling before exiting -- nothing is cut off. Killing the process instead turns every in-flight request into a refused connection that proxy_next_upstream has to retry. It survives, but it is needless work and added latency for a removal you knew about in advance. That is why rolling deploys drain, wait, ship, and wait again."
```

```quiz
id: hcd-gray
question: "A backend's `GET /healthz` keeps returning 200, so the load balancer keeps sending it traffic, but every real request to it times out. Why is this worse than a clean crash?"
options:
  - text: "The crash is honest -- connections refused, the check fails, traffic routes around it -- while the gray backend lies about its health, so nothing routes around it and it sinks real traffic into a black hole while dashboards stay green"
    correct: true
  - text: "A gray failure always corrupts data, whereas a crash never does"
    correct: false
  - text: "A crash triggers no alert, so nobody notices, which is the worse outcome"
    correct: false
  - text: "There is no difference; a timeout and a refusal are detected by the same check"
    correct: false
explain: "A clean crash announces itself: connections are refused, the health check fails, and the balancer routes around the hole. A gray-failed backend keeps passing a cheap check from a path that is not the one doing real work, so the balancer sees green and keeps feeding it requests it silently drops. More information -- the passing check -- is worse than none here, because it is wrong and you act on it. Catching it needs a health check that exercises real work, not a self-report."
```

## Practice

```task
id: lb-drop-and-drain
title: "Drop a dead backend, drain a live one, lose no request"
goal: |
  The setup has built a docker network `lb` with three backends `b1`, `b2`, `b3`, each serving its own
  name, a client container `cli`, and an nginx balancer `lb` whose config lives in the host file
  `/home/learner/lab/lb/health/lb.conf` (bind-mounted into the container). The pool uses
  `max_fails=1 fail_timeout=5s` and `proxy_next_upstream error timeout http_502 http_503 http_504`,
  and all three backends are up.

  Take two backends out of rotation two different ways, then prove the survivor carried every request.
  Work in `/home/learner/lab/lb/drain` and:

  1. Crash `b2` by removing its container, so its connections are refused.
  2. Drain `b3` gracefully: rewrite `/home/learner/lab/lb/health/lb.conf` so b3's server line carries
     the `down` parameter, then make nginx reload (`docker exec lb nginx -s reload`). Leave b1's line
     alone; do not list b2 at all.
  3. Send fifteen requests through the balancer, printing `FAIL` for any that do not return a backend
     name, and save all fifteen lines to `served.txt`.

  With b2 dead and b3 drained, every request must come back `b1`, and none may fail.
folder: /home/learner/lab/lb/drain
setup: |
  mkdir -p /home/learner/lab/lb/drain /home/learner/lab/lb/health
  rm -f /home/learner/lab/lb/drain/*.txt
  docker rm -f lb cli b1 b2 b3 >/dev/null 2>&1
  docker network rm lb >/dev/null 2>&1
  docker network create lb >/dev/null
  for n in b1 b2 b3; do
    docker run -d --name $n --network lb -w /www alpine:3.21 \
      sh -c "echo $n > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name cli --network lb alpine:3.21 tail -f /dev/null >/dev/null
  printf 'upstream pool { server b1 max_fails=1 fail_timeout=5s; server b2 max_fails=1 fail_timeout=5s; server b3 max_fails=1 fail_timeout=5s; }\nserver { listen 80; location / { proxy_pass http://pool; proxy_connect_timeout 2s; proxy_next_upstream error timeout http_502 http_503 http_504; } }\n' > /home/learner/lab/lb/health/lb.conf
  docker run -d --name lb --network lb -v /home/learner/lab/lb/health/lb.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.27-alpine >/dev/null
  wait-for --timeout 30 -- docker exec cli wget -q -T 2 -O- http://lb/
hints:
  - "Crash b2 with `docker rm -f b2`; the refused connection is what the passive check counts."
  - "To drain b3, rewrite lb.conf with only b1 and b3 listed and `down` on b3's line, then `docker exec lb nginx -s reload`."
  - "Record each request's result with `wget -qO- --timeout=3 http://lb/ || echo FAIL` inside the loop so a failure shows up as a line."
  - "With b2 gone and b3 down, the only backend left is b1, so every line of served.txt should read b1."
checks:
  - name: "No request failed"
    run: cd /home/learner/lab/lb/drain && test -s served.txt && ( grep -q FAIL served.txt && echo HADFAIL || echo CONFIRMED )
    expect: "CONFIRMED"
  - name: "Only the surviving backend answered"
    run: cd /home/learner/lab/lb/drain && sort -u served.txt
    expect: "b1"
  - name: "Fifteen requests were sent"
    run: cd /home/learner/lab/lb/drain && wc -l < served.txt | tr -d ' '
    expect: "15"
solution: |
  cd /home/learner/lab/lb/drain
  docker rm -f b2 >/dev/null
  printf 'upstream pool { server b1 max_fails=1 fail_timeout=5s; server b3 max_fails=1 fail_timeout=5s down; }\nserver { listen 80; location / { proxy_pass http://pool; proxy_connect_timeout 2s; proxy_next_upstream error timeout http_502 http_503 http_504; } }\n' > /home/learner/lab/lb/health/lb.conf
  docker exec lb nginx -s reload
  docker exec cli sh -c 'for i in $(seq 15); do wget -qO- --timeout=3 http://lb/ || echo FAIL; done' > served.txt
```

A backend leaves rotation two ways, and a good balancer handles both without the user finding out: it
detects the crash and retries past it, and it drains the planned removal so nothing is cut off. What
it cannot do is spread load perfectly -- some backends always end up busier than others. The last
lesson measures that imbalance and captures it, so you can tell a healthy spread from a hot spot.
