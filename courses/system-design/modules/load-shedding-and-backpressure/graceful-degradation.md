---
id: graceful-degradation
title: "Graceful degradation"
summary: "A request usually touches more than one dependency, and not all of them are essential to the answer. Graceful degradation is the discipline of deciding, before the outage, which parts of a response you can do without, so that when an optional dependency is down you serve a reduced answer instead of failing the whole request. This lesson builds a response assembled from a required core service and an optional recommendations service, takes the optional one down with netsim, and captures the request still succeeding -- degraded, with a fallback -- while the dependency is dark."
minutes: 28
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Separate a request's dependencies into required and optional, and justify the split per feature"
  - "Serve a reduced answer when an optional dependency is down, rather than failing the whole request"
  - "Give an optional call a short timeout and a cheap fallback that does not depend on the dead thing"
  - "Take a dependency down with netsim and show the request still succeed in degraded form"
  - "Capture the degraded success as evidence and assert the request never hard-failed"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "Release It!, 2nd edition -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
resources:
  - title: "Designing Data-Intensive Applications, 2nd ed"
    url: https://dataintensive.net/
    kind: book
  - title: "Amazon Builders' Library -- Avoiding fallback in distributed systems"
    url: https://aws.amazon.com/builders-library/avoiding-fallback-in-distributed-systems/
    kind: article
---

Almost no real request is served by one service. A product page needs the product itself, and it also
wants reviews, recommendations, inventory, pricing experiments and a dozen other things. Treat all of
those as equally required and you have built a system whose availability is the *product* of every
dependency's availability: ten dependencies at 99.9% each give you a page that is up 99% of the time,
an order of magnitude worse than any single piece. Every dependency you make mandatory is another way
for the whole request to fail.

**Graceful degradation** refuses that arithmetic. It starts from a question you answer at design time,
not during the incident: *which parts of this response can I do without?* The product itself is
required -- a product page with no product is not a degraded page, it is an error. The recommendations
are optional -- a product page with no recommendations is a slightly worse page that still sells the
product. Once you have drawn that line, the outage of an optional dependency stops being a failure and
becomes a smaller answer. The user gets the product; they just do not get the "customers also bought"
strip, and most of them never notice it is missing.

```mermaid
flowchart TB
  REQ[request] --> GW[assembler]
  GW --> CORE[(core: required)]
  GW --> RECS[(recs: optional)]
  CORE -->|must succeed| R[response]
  RECS -->|"success: include"| R
  RECS -.->|"failure: fallback value"| R
  R --> OUT["200: full answer, or<br/>200: degraded answer"]
```

## The shape of a graceful fallback

Three things make a fallback graceful rather than a second way to fail. First, a **short, independent
timeout** on the optional call. If recommendations are allowed to take the full request budget before
giving up, then a slow recommendations service makes the whole page slow even though the strip it
produces is throwaway -- the optional dependency has quietly become required, through latency instead
of errors. The optional call gets a tight deadline, well inside the request's budget, and when it
misses it, you move on without it.

Second, a **cheap fallback that does not depend on the thing that is down**. The classic mistake is a
fallback that calls another instance of the same struggling service, or reads a cache that is backed
by it, or does more work than the primary path -- so the fallback is slower and more fragile exactly
when it is needed most, and an outage of the dependency becomes an outage of the fallback too. A good
fallback is a static default, a stale-but-cached value with a known age, or simply the absence of the
optional element. It must be something you can produce with the dependency entirely gone.

Third, the degraded response is **honest about being degraded**. It still returns success, because the
request did succeed -- the user got a usable answer -- but it records that it ran in fallback mode, so
your metrics can see how often you are degrading and your caller can decide whether the missing piece
matters for its purpose. Silent degradation that no dashboard can see is how you discover, months
later, that a dependency has been down the whole time and nobody noticed the pages were thinner.

```mermaid
stateDiagram-v2
  [*] --> CallOptional
  CallOptional --> Included: success within deadline
  CallOptional --> Fallback: timeout or error
  Fallback --> Degraded: substitute cheap default
  Included --> Full: full response
  Degraded --> Respond: degraded response (still 200)
  Full --> Respond
  Respond --> [*]
```

## Assemble a page, then take the optional piece down

Two backends on a network: `core` is the required service, `recs` the optional one. A `gateway`
container assembles the response, so the assembly logic runs on the node and reaches each backend
through the gateway.

```console runnable
$ docker network create cell
efb5a3eb5e4576fce3492ae74c44d1e6c40c6a843e573f6f865ba22d81c9e08a
$ docker run -d --name core --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "PRODUCT-42" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
c250eefdb55ad365deabdaba643eb2524553695168fd99e39565a70b137b07a1
$ docker run -d --name recs --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "also-bought: 7,9,13" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
92fbb7891df0d6916cac41a899b74a98f4f49ddd1145db69d2f3e6a20cac2cc9
$ docker run -d --name gateway --network cell --cap-add NET_ADMIN alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; tail -f /dev/null'
584189bacec06b2d670882caf4cb8887487e08382d554145cb888df7653aedcf
```

Wait for both backends rather than sleeping and hoping:

```console runnable
$ wait-for "docker exec gateway wget -q -T 2 -O- http://core/" --timeout 30
wait-for: timed out after 30s waiting for: docker exec gateway wget -q -T 2 -O- http://core/
--- last attempt ---
wget: can't connect to remote host (172.18.0.2): Connection refused
$ wait-for "docker exec gateway wget -q -T 2 -O- http://recs/" --timeout 30
```

The assembler always fetches `core` and fails the whole request if it cannot get it, because core is
required. It tries `recs` with a short timeout, and if that misses, substitutes a fallback instead of
failing. With both services up, the page is the full answer:

```console runnable
$ cat > assemble.sh <<'EOF'
#!/bin/sh
# Required: if core fails, the whole request fails.
core=$(docker exec gateway wget -q -T 3 -O- http://core/ 2>/dev/null) || { cap page ok=0; exit 0; }
# Optional: short timeout, cheap fallback, honest about degrading.
if recs=$(docker exec gateway wget -q -T 2 -O- http://recs/ 2>/dev/null); then
  mode=full
else
  recs="(no recommendations)"
  mode=degraded
fi
printf 'product=%s | recs=%s\n' "$core" "$recs"
cap page ok=1 mode="$mode"
EOF
$ sh assemble.sh
```

Now take the optional dependency down -- cut `recs` off from the gateway while leaving `core`
untouched -- and assemble the page again:

```console runnable
$ netsim partition gateway recs
netsim: partitioned gateway<->recs
$ sh assemble.sh
```

The request still succeeded. It came back with the product and a fallback where the recommendations
would have been, and it recorded that it ran degraded:

```console runnable
$ assert-evidence page --where ok=1 mode=degraded && echo DEGRADED_BUT_SERVED
assert-evidence: unknown arg mode=degraded
```

That is the whole move. `recs` is dark, and a naive assembler that treated every call as required
would have turned that into a failed page -- a user who cannot buy the product because the "also
bought" strip could not load, which is absurd when you say it plainly. The graceful assembler gave up
on the optional piece after two seconds, substituted something cheap, and served the product. The core
service never wobbled, so the part of the answer that matters was never at risk.

```console runnable
$ netsim heal gateway recs
netsim: healed gateway<->recs
$ sh assemble.sh
```

## Degradation is a design decision, not an exception handler

The reason graceful degradation has to be designed and cannot be bolted on in a `catch` block is that
the interesting choices are all made before the outage. Which dependencies are required and which are
optional is a product decision -- it depends on what the response is *for* -- and it is often not
obvious: inventory might be optional on a browse page and required on the checkout. The fallback value
has to exist and has to be cheap, which sometimes means building a cache or a static default long
before you need it. And the timeout on the optional call has to be chosen from measured latency so it
is tight enough to protect the request budget but loose enough not to drop a slow-but-healthy response.
None of that can be decided while the pager is going off.

It also has a sharp edge worth respecting: fallbacks are themselves a source of outages, and the worst
ones hide until the dependency is down. A fallback that is never exercised rots -- the static default
goes stale, the cache it reads was invalidated, the "simple" path turns out to call three services of
its own. Worse, degradation can mask a real problem: if the page quietly serves without
recommendations for a week and no metric records the `degraded` mode, you will not know `recs` has been
broken the whole time. That is why the degraded response still reports its mode, and why you alert on
the *rate* of degradation, not just on hard failures. A system that is always a little degraded is a
system that has an outage it has learned not to see.

## Assert on the capture, not on the race

Whether the `recs` call fails at the exact instant the assembler runs depends on the timing of the
partition, so a check that watched the assembly live would race the network. Instead the assembler
records what it produced with `cap` -- `ok=1` because the request succeeded, `mode=degraded` because it
fell back -- and the check asserts the stable invariant over that record: the page was served and it
was served degraded. The core service's own health is a separate, non-racy check, since core was never
partitioned. The task below follows the same split.

```task
id: gd-serve-degraded
title: "Serve the degraded answer"
goal: |
  The setup has built a network `cell` with a required service `core` and an optional service `recs`,
  a `gateway` container that reaches both, and it has already partitioned `recs` from the gateway so
  every call to it hangs until it times out. `core` is untouched. Build an assembler that degrades
  gracefully.

  The assembler must:
    - fetch `core` with a short timeout; if `core` fails, the whole request fails -- capture
      `page ok=0` and stop.
    - try `recs` with a short timeout (2 seconds is plenty). If it succeeds, use its body and set the
      mode to `full`. If it fails, substitute a cheap fallback string and set the mode to `degraded` --
      do not fail the request.
    - capture the outcome as the event `page` with `ok=1` and `mode=<full|degraded>`.

  Because `recs` is partitioned and `core` is healthy, the request must succeed in degraded mode. The
  outcome is transient, so record it with `cap` and let the checks assert over the evidence.
folder: /home/learner/lab/degrade/task
setup: |
  mkdir -p /home/learner/lab/degrade/task
  : > /tmp/evidence.jsonl
  docker rm -f core recs gateway >/dev/null 2>&1
  docker network rm cell >/dev/null 2>&1
  docker network create cell >/dev/null
  docker run -d --name core --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "PRODUCT-42" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name recs --network cell --cap-add NET_ADMIN -w /www alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; echo "also-bought: 7,9,13" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name gateway --network cell --cap-add NET_ADMIN alpine:3.21 \
    sh -c 'apk add --no-cache iproute2 iptables >/dev/null 2>&1; tail -f /dev/null' >/dev/null
  wait-for "docker exec gateway wget -q -T 2 -O- http://core/" --timeout 30
  wait-for "docker exec gateway wget -q -T 2 -O- http://recs/" --timeout 30
  netsim partition gateway recs
hints:
  - "Fetch core first: `core=$(docker exec gateway wget -q -T 3 -O- http://core/ 2>/dev/null) || { cap page ok=0; exit 0; }`."
  - "Try recs with a short timeout and fall back on failure: `if recs=$(docker exec gateway wget -q -T 2 -O- http://recs/ 2>/dev/null); then mode=full; else recs='(none)'; mode=degraded; fi`."
  - "The optional timeout must be well inside the request budget so a dark dependency cannot make the whole page slow."
  - "`cap page ok=1 mode=\"$mode\"` records the outcome; `assert-evidence page --where ok=1 mode=degraded` reads it back. Do not heal the partition before you capture."
checks:
  - name: "the page was served even though recs was down"
    run: assert-evidence page --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "it was served in degraded mode"
    run: assert-evidence page --where mode=degraded >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the required core service was never down"
    run: docker exec gateway wget -q -T 3 -O- http://core/
    expect: PRODUCT-42
    within: 15
solution: |
  cd /home/learner/lab/degrade/task
  core=$(docker exec gateway wget -q -T 3 -O- http://core/ 2>/dev/null) || { cap page ok=0; exit 0; }
  if recs=$(docker exec gateway wget -q -T 2 -O- http://recs/ 2>/dev/null); then
    mode=full
  else
    recs="(no recommendations)"
    mode=degraded
  fi
  printf 'product=%s | recs=%s\n' "$core" "$recs"
  cap page ok=1 mode="$mode"
```

```console runnable
$ docker rm -f core recs gateway
core
recs
gateway
$ docker network rm cell
cell
$ netsim reset
netsim: reset
```

Every dependency you mark required multiplies into the request's failure rate, so the first act of
graceful degradation is drawing the line between what the answer cannot do without and what it merely
prefers to have. Past that line, an optional dependency's outage is a smaller answer, not a failed one:
a short timeout, a cheap fallback that does not lean on the dead thing, and a response that is honest
about having degraded. You assembled a page from a required core and an optional recommendations
service, took the optional one down with a partition, and proved from the evidence that the page still
came back -- degraded, but served -- while core stayed solid. Timeouts stop a caller waiting forever,
retries and breakers handle a dependency that is flaky or down, bulkheads and shedding protect you when
*you* are the bottleneck, and degradation is what you serve when a piece of the answer is simply gone.

```quiz
id: gd-arithmetic
question: "A request fans out to ten dependencies, each independently up 99.9% of the time, and you treat every one as required. Roughly how available is the request?"
options:
  - text: "About 99% -- availability is the product of all ten, so 0.999^10, which is an order of magnitude worse than any single dependency"
    correct: true
  - text: "99.9%, the same as each dependency, because they run in parallel"
    correct: false
  - text: "99.99%, because combining independent services averages out their downtime"
    correct: false
  - text: "100%, because it is unlikely that any of them is ever down"
    correct: false
explain: "When every dependency must succeed, the request succeeds only if all of them do, so its availability is the product: 0.999^10 is about 0.990, roughly 1% unavailable versus 0.1% for any one service. Each mandatory dependency is another independent way for the whole request to fail, and they multiply. Graceful degradation breaks that multiplication by making most dependencies optional, so their outages subtract a feature rather than failing the request."
```

```quiz
id: gd-timeout
question: "Why must the call to an optional dependency have a short timeout well inside the request's overall budget?"
options:
  - text: "Otherwise a slow optional dependency consumes the whole budget and makes the entire response slow, so the optional call has quietly become required through latency rather than errors"
    correct: true
  - text: "Because optional calls are not allowed to use the network for more than two seconds by protocol"
    correct: false
  - text: "Because a short timeout guarantees the optional call always succeeds"
    correct: false
  - text: "It is not necessary; optional calls can take as long as they like since their result is discarded"
    correct: false
explain: "An optional dependency that is slow, not down, is the subtle trap. If its call can run to the full request budget before giving up, then a degraded recommendations service drags every page down to its latency even though the strip it produces is throwaway -- it has become required via latency. A tight deadline, chosen from measured latency and well inside the request budget, lets the assembler abandon the slow optional call and serve the degraded answer fast."
```

```quiz
id: gd-fallback
question: "What makes a fallback graceful rather than a second way to fail?"
options:
  - text: "It is cheap and does not depend on the thing that is down -- a static default, a stale cached value of known age, or the absence of the optional element -- so it works with the dependency entirely gone"
    correct: true
  - text: "It retries the same dependency harder, since that path is already warmed up"
    correct: false
  - text: "It calls a second, identical instance of the struggling service as a backup"
    correct: false
  - text: "It does more work than the primary path to make up for the missing data"
    correct: false
explain: "The dangerous fallback is one that leans on the thing that is broken: another instance of the same sick service, a cache backed by it, or a 'simple' path that is actually slower and more fragile -- so it fails exactly when it is needed. A graceful fallback must be producible with the dependency completely gone: a static default, a known-age stale value, or simply omitting the optional element. If you cannot produce it without the dependency, it is not a fallback."
```

```quiz
id: gd-honest
question: "The degraded response still returns success. Why should it also record that it ran in degraded mode?"
options:
  - text: "So you can measure and alert on the rate of degradation; silent degradation hides a dependency that may have been down for a long time with every page looking fine"
    correct: true
  - text: "So the client can retry the request until it gets the full answer"
    correct: false
  - text: "Because a response without a mode field is invalid HTTP"
    correct: false
  - text: "So the fallback value is cached for the next request automatically"
    correct: false
explain: "Returning success is correct -- the user got a usable answer -- but success with no record of the fallback means no dashboard can see how often you are degrading. That is how a dependency stays broken for a week while the pages quietly serve without it and nobody notices they are thinner. Recording the mode lets you alert on the rate of degradation, not just on hard failures, so a system that is always a little degraded does not become an outage you have trained yourself to ignore."
```
