---
id: correlation-ids
title: "Correlation IDs"
summary: "One request to your system is handled by a gateway, which calls a service, which calls another, and each of those emits its own structured logs on its own machine. Without a shared key, those logs are a pile of unrelated events and there is no way to ask what happened to this one request. A correlation ID is that shared key: a single value minted at the edge, propagated down every call, and stamped on every log line the request touches, so one filter reassembles the whole request from logs scattered across the fleet. This lesson threads an ID through a three-service call chain, stamps it on every event, and proves on captured evidence that one filter recovers exactly the hops that request made and nothing from any other."
minutes: 28
objectives:
  - "Explain why per-service structured logs cannot reconstruct a single request's path without a shared key"
  - "Define a correlation ID and state the three rules that make it work: mint once at the edge, propagate on every downstream call, stamp on every log event"
  - "Generate an ID at the edge when the inbound request has none, and reuse the inbound one when it does"
  - "Thread an ID through a multi-service call chain and recover one request's events with a single filter"
  - "Distinguish a correlation ID from a trace ID and span ID, and say what tracing adds on top"
sources:
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
  - title: "W3C Trace Context"
    url: https://www.w3.org/TR/trace-context/
resources:
  - title: "W3C Trace Context -- traceparent header"
    url: https://www.w3.org/TR/trace-context/#traceparent-header
    kind: spec
    note: "The standard header that carries a trace id and span id across service boundaries; a correlation id is the same idea, standardized."
  - title: "OpenTelemetry -- Context propagation"
    url: https://opentelemetry.io/docs/concepts/context-propagation/
    kind: reference
    note: "How the id is carried across process boundaries so downstream services join the same request."
---

The last lesson made every log an event you can query by field. That fixes one service. It does
nothing for the thing that actually happens when a user clicks *checkout*: a gateway takes the
request, calls an inventory service to reserve the item, calls a payment service to charge the card,
and each of those three programs runs on a different machine and writes its own structured logs to its
own stream. Three good logs, three separate piles. When that checkout fails, you have the payment
service's `payment_declined` event in one pile and the gateway's `request_failed` event in another,
and **nothing that says they are the same request.** You can see that a decline happened and that a
request failed; you cannot prove they are the same story.

The missing thing is a shared key. If every event that belongs to one request carried the same unique
value in a field, then one filter on that field would pull the gateway's event, the inventory
service's event and the payment service's event out of three streams and lay them side by side in
order. That value is a **correlation ID** -- also called a request ID, and closely related to the
trace ID of the next module. It is the join key for a distributed request.

```mermaid
sequenceDiagram
  participant U as User
  participant G as Gateway
  participant I as Inventory
  participant P as Payment
  U->>G: POST /checkout  (no id yet)
  Note over G: mint cid = req-1a2b
  G->>I: reserve  (x-request-id: req-1a2b)
  Note over I: log event, cid=req-1a2b
  I-->>G: ok
  G->>P: charge  (x-request-id: req-1a2b)
  Note over P: log event, cid=req-1a2b
  P-->>G: declined
  Note over G: log request_failed, cid=req-1a2b
  G-->>U: 402
```

Every log line that request produced now carries `cid=req-1a2b`. Filtering three streams for that one
value returns the four events, in the order they happened, and the failure is no longer a decline
*somewhere* and a failure *somewhere else* -- it is one request, one timeline, one story.

## The three rules

A correlation ID only works if three things are true, and each of them is a place teams get it wrong.

**Mint it once, at the edge.** The first component to touch the request -- the load balancer, the
gateway, the ingress -- is responsible for the ID. If the inbound request already carries one (because
a caller, a client SDK, or an upstream gateway set it), reuse it, so the id spans the client's view
and yours. If it does not, generate a fresh unique value right there. Minting it at the edge and
nowhere else is what guarantees one value per request; mint it in two places and you have two ids for
one request and you are back where you started.

**Propagate it on every downstream call.** The id travels with the work. Over HTTP that means a
header -- commonly `X-Request-Id`, or the standardized `traceparent` the next module uses -- added to
every outbound call a service makes while handling the request. A service that calls three others
copies the id onto all three. The link breaks the instant one call forgets to forward it: everything
downstream of that call mints or omits its own id, and that whole subtree falls out of the request's
timeline. Propagation is not optional decoration; it is the chain, and a chain is exactly as strong as
its most forgetful hop.

**Stamp it on every event.** Each service reads the id out of the inbound request once and attaches it
as a field to every log event it emits while handling that request. Not some events -- every event, so
that whatever you later filter for is there. The id field is the one field that is on literally every
log line in the system, which is why it is worth making it automatic: pull it from the request context
at the logging boundary, not by hand on each call, because the one `log.info` that forgets it is the
one you will need.

```mermaid
flowchart LR
  A["edge receives request"] --> B{inbound id present?}
  B -->|yes| C["reuse it"]
  B -->|no| D["mint a fresh unique id"]
  C --> E["put id in request context"]
  D --> E
  E --> F["stamp id on every log event"]
  E --> G["forward id on every downstream call"]
```

## Thread an ID through a call chain

Let us build the three-service chain and watch one id tie it together. Three containers stand in for
the gateway and two downstream services; each one logs a JSON event stamped with whatever correlation
id it was handed. We model the propagation explicitly -- the id is passed to each hop -- because the
point to see is the id arriving unchanged at every service, not the plumbing of HTTP headers, which
the tracing module automates.

```console runnable
$ docker run -d --name gw  alpine:3.21 tail -f /dev/null
69aa53498942b09af1d8e0a81dd121b91f5bfa8d7b26631573991af2815b4a3c
$ docker run -d --name inv alpine:3.21 tail -f /dev/null
5732a6362474aab3f0e5cb2199942d5186d53b56bf13b286943c55b054514e45
$ docker run -d --name pay alpine:3.21 tail -f /dev/null
86f624de887445a2f9a42bb2245998eaea3c42a1acf909b093927e49d3ce75b5
```

A tiny helper logs one structured event from a named service, stamped with a correlation id, appending
to a shared NDJSON file so we can query all three services together:

```console runnable
$ hop() { svc=$1; cid=$2; ev=$3; \
    docker exec "$svc" sh -c "printf '{\"ts\":\"2026-11-13T10:00:00Z\",\"service\":\"%s\",\"event\":\"%s\",\"cid\":\"%s\"}\n' '$svc' '$ev' '$cid'" \
    >> /tmp/chain.ndjson; }
```

Now run one request through the chain. The edge mints `req-1a2b`, and every hop stamps that same id:

```console runnable
$ : > /tmp/chain.ndjson
$ cid=req-1a2b
$ hop gw  "$cid" request_received
$ hop inv "$cid" item_reserved
$ hop pay "$cid" charge_attempted
$ hop gw  "$cid" request_completed
$ cat /tmp/chain.ndjson
{"ts":"2026-11-13T10:00:00Z","service":"gw","event":"request_received","cid":"req-1a2b"}
{"ts":"2026-11-13T10:00:00Z","service":"inv","event":"item_reserved","cid":"req-1a2b"}
{"ts":"2026-11-13T10:00:00Z","service":"pay","event":"charge_attempted","cid":"req-1a2b"}
{"ts":"2026-11-13T10:00:00Z","service":"gw","event":"request_completed","cid":"req-1a2b"}
```

Four events, three services, one id. Filtering for that id reassembles the request across the streams
in the order it happened:

```console runnable
$ jq -c 'select(.cid == "req-1a2b") | {service, event}' /tmp/chain.ndjson
{"service":"gw","event":"request_received"}
{"service":"inv","event":"item_reserved"}
{"service":"pay","event":"charge_attempted"}
{"service":"gw","event":"request_completed"}
```

## Two requests, no bleed

The id earns its keep only if it also *separates* requests. Run a second, independent request through
the same three services at the same time, with its own id, and the two timelines must not mix:

```console runnable
$ cid=req-99zz
$ hop gw  "$cid" request_received
$ hop inv "$cid" item_reserved
$ hop pay "$cid" charge_attempted
$ hop gw  "$cid" request_completed
```

Now the shared file holds eight events from two interleaved requests. Filtering by each id pulls the
right four and only the right four:

```console runnable
$ jq -rs 'map(select(.cid=="req-1a2b").service) | sort | join(",")' /tmp/chain.ndjson
gw,gw,inv,pay
$ jq -rs 'map(select(.cid=="req-99zz").service) | sort | join(",")' /tmp/chain.ndjson
gw,gw,inv,pay
```

Each id recovers exactly its own request's hops -- `gw, gw, inv, pay` for one, the same shape for the
other -- and neither pulls the other's events. That is the whole property: a correlation id is both the
*join* that assembles one request's scattered events and the *partition* that keeps one request's
events out of another's timeline. The structured logging of the previous lesson made each event
queryable; the correlation id makes the *request* queryable.

## Correlation ID, trace ID, span ID

People use *correlation id*, *request id* and *trace id* loosely, and for pulling logs together they
are the same idea: one value shared by everything belonging to one request. The next module makes the
distinction precise, and it is worth planting now.

- A **trace ID** is a correlation id with a standard home. The W3C `traceparent` header carries it so
  that services written by different teams, in different languages, with different SDKs, all agree on
  the format and propagate it without a bespoke agreement. If you are choosing a header today, choose
  the standard one.
- A **span ID** is finer. A trace is made of spans, one per unit of work -- the gateway's handling, the
  inventory call, the payment call -- and each span has its own id plus a pointer to its parent. That
  parent pointer is what lets a tracing system draw the request as a *tree with timing*, showing not
  just that the inventory and payment calls both happened under this request, but that payment started
  after inventory returned and took 1.8 seconds.

A correlation id alone gives you *which events belong to this request*. Spans add *the shape and timing
of the request's path*. Logs filtered by a correlation id answer "what happened to request req-1a2b";
a trace answers "and where did its time go, and which call caused which". You can and should stamp the
trace id as the correlation id on your logs, so that one value joins your logs to your traces -- which
is exactly the exemplar link the tracing module builds.

## Putting it away

```console runnable
$ docker rm -f gw inv pay
gw
inv
pay
$ rm -f /tmp/chain.ndjson
```

A correlation id is one field with an outsized job: it is the join key for a request that no single
machine saw all of. Mint it once at the edge, reuse any inbound one, forward it on every downstream
call, and stamp it on every event, and a single filter turns three piles of unrelated logs back into
one request's timeline. Forget it on one hop and that hop's subtree vanishes from the story. The next
lesson steps back from any one tool and asks the question this part has been circling: given logs,
metrics and traces, which question does each actually answer, and when do you reach for which.

```quiz
id: ci-why-needed
question: "A checkout fails. The payment service logged `payment_declined` and the gateway logged `request_failed`, both as clean structured events on their own machines. Why can you still not prove they are the same request without a correlation id?"
options:
  - text: "The two events live in separate log streams with no shared field linking them, so nothing joins the gateway's failure to the payment service's decline; a correlation id is the shared key that makes them one request's events"
    correct: true
  - text: "Structured logs cannot be queried across machines at all, regardless of fields"
    correct: false
  - text: "The timestamps differ, so the events cannot be correlated by any means"
    correct: false
  - text: "The payment service used a different JSON schema, so the events are incomparable"
    correct: false
explain: "Per-service structured logging makes each event queryable within its own stream, but a request that crosses services produces events in several streams with nothing in common to join on. You can see a decline happened and a request failed, but not that they are the same story. A correlation id is a single value shared by every event the request touches, so one filter on that field reassembles the request from all the streams at once."
```

```quiz
id: ci-mint-once
question: "An inbound request to your gateway already carries an `X-Request-Id` set by the client's SDK. What should the gateway do, and why?"
options:
  - text: "Reuse the inbound id, so the one value spans the client's view and yours; minting a fresh id here would create two ids for one request and break the join across the client-server boundary"
    correct: true
  - text: "Always mint a fresh id at the gateway and ignore the inbound one, because only the server's ids are trustworthy"
    correct: false
  - text: "Mint a fresh id and log both, so there are two keys to join on"
    correct: false
  - text: "Reject the request, since a client must never set the id"
    correct: false
explain: "The rule is mint once, at the edge: if the inbound request already has an id, reuse it so the same value covers the client's logs and the server's, and if it does not, generate one. Minting a new id when one already exists splits a single request into two ids and loses the link to everything the caller already recorded under the original. One request, one id, chosen at the first place that touches it."
```

```quiz
id: ci-broken-chain
question: "A service handling a request calls three downstream services but forgets to forward the correlation id on one of those calls. What is the effect on the request's timeline?"
options:
  - text: "Everything downstream of the forgetful call falls out of the request's timeline, because those services see no inbound id and mint or omit their own, so a filter on the request's id no longer finds them"
    correct: true
  - text: "Nothing, because the downstream services can infer the id from the timestamp"
    correct: false
  - text: "Only that one call is missing; its own downstream calls still carry the original id"
    correct: false
  - text: "The whole request's logging fails, since a broken chain stops all services from logging"
    correct: false
explain: "Propagation is the chain, and it is as strong as its weakest hop. The moment one call omits the id, the service it calls has no id to reuse, so it mints a new one or none, and that entire subtree of work is now stamped with a different id or no id. Filtering for the request's id silently returns a partial timeline, and the gap is exactly the part you were probably trying to debug. The id must ride every outbound call."
```

```quiz
id: ci-trace-vs-correlation
question: "You already stamp a correlation id on every log. What does adding span ids and parent pointers (a trace) give you that the correlation id alone does not?"
options:
  - text: "The shape and timing of the request's path -- which call ran under which, in what order, and how long each took -- whereas a correlation id alone only tells you which events belong to the request"
    correct: true
  - text: "The ability to join events across services, which the correlation id cannot do"
    correct: false
  - text: "Lower storage cost, because spans replace logs"
    correct: false
  - text: "Nothing new; a trace is just a renamed correlation id"
    correct: false
explain: "A correlation id answers membership: these events all belong to request req-1a2b. A trace adds structure: each span is a unit of work with its own id and a pointer to its parent, so a tracing system can draw the request as a tree with timing and show that payment started after inventory returned and took 1.8 seconds. Stamping the trace id as your correlation id links the two, so one value joins your logs to your traces."
```

## Practice

```task
id: ci-thread-the-id
title: "Thread one id through a call chain and keep two requests apart"
goal: |
  The setup has started three service containers -- `gw`, `inv`, and `pay` -- and reset the evidence
  log. You will run two independent requests through the chain `gw -> inv -> pay -> gw`, each stamped
  with its own correlation id, and prove the id both joins one request's hops and separates the two
  requests.

  For each hop a service handles, capture one evidence event named `hop` carrying the service name and
  the correlation id, with `cap hop svc=<name> cid=<id>`. Run two requests:

  1. Request one, id `req-1a2b`, visiting `gw`, then `inv`, then `pay`, then `gw` again (four hops).
  2. Request two, id `req-99zz`, visiting the same four hops with its own id.

  Each request makes four hops, so eight `hop` events in all. The id threaded through a request must
  appear on exactly that request's four hops and on none of the other's.
hints:
  - "`cap hop svc=gw cid=req-1a2b` appends one JSON line to /tmp/evidence.jsonl; run it once per hop."
  - "`assert-evidence hop --where cid=req-1a2b --count 4` checks that id was stamped on exactly four hops."
  - "A single `--where` takes one key=value; assert the per-id counts with `cid=...` and the grand total with no `--where`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f gw inv pay >/dev/null 2>&1
  docker run -d --name gw  alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name inv alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name pay alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec gw true" --timeout 30
checks:
  - name: "request one's id is stamped on exactly its four hops"
    run: assert-evidence hop --where cid=req-1a2b --count 4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "request two's id is stamped on exactly its four hops"
    run: assert-evidence hop --where cid=req-99zz --count 4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "eight hops in all, so neither request's id leaked into the other"
    run: assert-evidence hop --count 8 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  for svc in gw inv pay gw; do cap hop svc=$svc cid=req-1a2b; done
  for svc in gw inv pay gw; do cap hop svc=$svc cid=req-99zz; done
```
