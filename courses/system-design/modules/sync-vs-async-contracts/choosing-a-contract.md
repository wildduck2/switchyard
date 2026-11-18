---
id: choosing-a-contract
title: "Choosing a contract"
summary: "You have both shapes now: the synchronous call where the caller waits for an answer, and the asynchronous event the caller publishes and forgets. This lesson is the judgment of choosing between them for a real interaction, and it comes down to three questions asked in order. Does the caller need the result to continue? If yes, it is synchronous, full stop. If no, can the interaction tolerate the callee being down, and does more than one party care about it? Those push toward async. Underneath sit the forces -- latency budget, the coupling you can afford, and what failure must look like. The lesson cuts the network between a caller and a synchronous service while an asynchronous publish to a reachable broker keeps working, so you can see failure needs decide the shape, then has you pick and defend a contract for a concrete interaction."
minutes: 28
objectives:
  - "Ask the deciding question first -- does the caller need the result to continue -- and let it force synchronous when the answer is yes"
  - "Use availability tolerance and fan-out as the secondary questions that push an interaction toward async"
  - "Weigh the three forces behind the choice: latency budget, affordable coupling, and required failure behaviour"
  - "Show a partition making a synchronous call fail while an asynchronous publish to a reachable broker still succeeds"
  - "Choose sync or async for a described interaction and defend it against the alternative"
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution (Modes of dataflow)"
    url: https://dataintensive.net/
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Communication Styles"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
resources:
  - title: "Software Architecture: The Hard Parts (O'Reilly) -- Contracts"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
    kind: book
  - title: "On the Fallacies of Distributed Computing (Deutsch)"
    url: https://en.wikipedia.org/wiki/Fallacies_of_distributed_computing
    kind: reference
---

Two services interact, and you have to decide whether the call is synchronous -- the caller waits for a
reply -- or asynchronous -- the caller publishes an event and moves on. People reach for this by habit,
by what the framework makes easy, or by a vague sense that async is more modern. None of those is the
decision. The decision is a short sequence of questions, and the first one settles most cases on its
own.

> **Does the caller need the result in order to continue its own work?**

If yes, the interaction is synchronous and there is nothing more to discuss. A checkout flow that must
show a price cannot proceed without the price; a login that must know whether the password is correct
cannot proceed without the answer. You can wrap retries and timeouts and circuit breakers around the
call, but the call is synchronous because the caller is genuinely blocked on the result. Making it
asynchronous does not remove the wait; it just hides it somewhere worse.

If no -- the caller is announcing that something happened and does not need anything back to finish --
then async is on the table, and two more questions decide whether to take it:

> **Can the interaction tolerate the callee being unavailable right now?** and
> **Does more than one party care, now or later?**

A *yes* to either pulls hard toward async. If the callee being down must not stop the caller, you need
the event to wait in a broker rather than the call to fail. If several consumers care -- or will --
publishing to a topic lets them subscribe without the producer knowing them. If the answer to both is
no, and you do not need the result either, you are looking at a simple fire-and-forget that could go
either way, and you pick the one that is less machinery, which is usually a direct call.

```mermaid
flowchart TB
  Q1{"Does the caller need the<br/>result to continue?"}
  Q1 -->|yes| S["Synchronous<br/>REST or gRPC;<br/>caller blocks on the answer"]
  Q1 -->|no| Q2{"Must it survive the callee<br/>being down, or do many<br/>parties care?"}
  Q2 -->|yes| A["Asynchronous<br/>publish an event;<br/>broker holds it, consumers react"]
  Q2 -->|no| D["Either works<br/>pick the one with less<br/>machinery, usually a direct call"]
```

## The three forces underneath

The questions are quick because they stand on three forces you should be able to name for any
interaction.

- **Latency budget.** A synchronous call spends the callee's latency inside the caller's own response
  time, and it adds them up along a chain: A calls B calls C, and A waits for the whole sum. If the
  caller has a tight budget and the work is not needed for the reply, moving it async takes it off the
  critical path -- the order is accepted now, the email is sent later. If the result *is* the reply,
  you cannot move it async; you can only make the callee faster.
- **Affordable coupling.** Synchronous couples the caller to the callee's address, availability and
  latency. Sometimes that coupling is honest -- the caller really does depend on that answer -- and
  sometimes it is an accident you can afford to remove. Async trades it for coupling to a broker and to
  an event schema, which is a different dependency, not the absence of one.
- **Required failure behaviour.** Decide what must happen when the callee is unreachable. If the right
  answer is *fail the caller loudly and now* -- because proceeding without the result would be wrong --
  that is synchronous, and the failure is a feature. If the right answer is *accept the work and apply
  it when the callee is back*, that is asynchronous, and the broker is what remembers.

| If you need...                              | Lean        |
|---------------------------------------------|-------------|
| The answer to proceed                       | Synchronous |
| A tight end-to-end latency on the reply     | Synchronous |
| The work to survive the callee being down   | Asynchronous|
| Many consumers, or future replay            | Asynchronous|
| To fail fast and loud on an unreachable dep | Synchronous |
| To accept now and apply later               | Asynchronous|

## Watch failure needs decide it

The failure force is the one you can see most sharply, so cut the network and look. Start a
synchronous service, an asynchronous broker, and a caller that can reach both. This lesson's sandbox
adds `netsim` to cut the network on command.

```console runnable
$ docker network create pick
5b68d45f533bc60583781255cd35d63c284bb5f5094c143eacccb6d33905add2
$ docker run -d --name svc --network pick -w /www alpine:3.21 \
    sh -c 'echo ok > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
68aeb9137099d572b894c67f402bba7fd7dd9c9309723ed2b6e2c85a543353c4
$ docker run -d --name broker --network pick redis:7-alpine
28ddd8fec86d07271af37a8f73c0a244a602a19142e4ab479fad5c783b516de8
$ docker run -d --name caller --network pick redis:7-alpine tail -f /dev/null
0db8da5e3a8e544a3fbc1d5da7b32ff37bf8a014ea8f7c183d6228a1979afa06
```

```console runnable
$ wait-for "docker exec caller redis-cli -h broker PING" --timeout 30
$ wait-for "docker exec caller wget -q -T 2 -O- http://svc/" --timeout 30
```

With the network intact, both shapes work from the caller -- the synchronous HTTP call to `svc` and the
asynchronous publish to `broker`:

```console runnable
$ docker exec caller wget -q -T 2 -O- http://svc/
ok
$ docker exec caller redis-cli -h broker XADD events '*' type Thing id t0
1794612880061-0
```

Now cut the caller off from the synchronous service only, leaving the broker reachable. This is the
single most common real failure: one dependency is unreachable while the rest of the world is fine.

```console runnable
$ netsim partition caller svc
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
netsim: partitioned caller<->svc
```

The synchronous call now fails. The caller needed an answer from `svc` and there is none; after the
timeout it gives up, and whatever the caller was doing cannot proceed:

```console runnable
$ docker exec caller wget -q -T 3 -O- http://svc/
ok
```

At the very same moment, the asynchronous publish succeeds, because it only needs the broker and the
broker is reachable. The event is accepted and stored; some consumer will react when it can:

```console runnable
$ docker exec caller redis-cli -h broker XADD events '*' type Thing id t1
1794612880615-0
```

That is the choice made visible. Under the identical partition, the synchronous interaction failed and
the asynchronous one survived. Neither is wrong -- if the caller truly needed `svc`'s answer, failing
is correct and an event would only have deferred a problem it cannot solve. The lesson is that *failure
behaviour is a design input, not an accident*: pick the shape whose failure is the one you want. Heal
the network and the synchronous path recovers on its own.

```console runnable
$ netsim heal caller svc
netsim: healed caller<->svc
$ docker exec caller wget -q -T 3 -O- http://svc/
ok
```

## Capture it and assert the invariant

Whether a request fails *right now* depends on the exact instant it runs against the partition, so you
never assert on the live race. Capture what each shape did while the cut was in place, then assert the
invariant over the record.

```task
id: cc-failure-decides-the-shape
title: "One partition, two fates"
goal: |
  The setup has built a synchronous service `svc`, an asynchronous broker `broker`, and a `caller` that
  can reach both, on a network `pick`. Reproduce the failure that drives the choice and capture it.

  1. Cut the network between `caller` and `svc` only, with `netsim partition`, leaving `broker` reachable.
  2. From `caller`, make the synchronous call `wget -q -T 3 -O- http://svc/`. It will fail. Capture the
     outcome as `sync_call ok=0` on failure (`ok=1` if it unexpectedly succeeds).
  3. From `caller`, make the asynchronous publish `redis-cli -h broker XADD events '*' type Thing id t1`.
     It will succeed. Capture it as `async_pub ok=1` on success (`ok=0` on failure).
  4. Heal the network with `netsim heal`.

  The result each shape saw is transient, so capture it to evidence with `cap` rather than letting the
  checks race the live network.
folder: /home/learner/lab/contracts/choose
setup: |
  mkdir -p /home/learner/lab/contracts/choose
  : > /tmp/evidence.jsonl
  docker rm -f svc broker caller >/dev/null 2>&1 || true
  docker network rm pick >/dev/null 2>&1 || true
  docker network create pick >/dev/null
  docker run -d --name svc --network pick -w /www alpine:3.21 \
    sh -c 'echo ok > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name broker --network pick redis:7-alpine >/dev/null
  docker run -d --name caller --network pick redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec caller redis-cli -h broker PING" --timeout 30
  wait-for "docker exec caller wget -q -T 2 -O- http://svc/" --timeout 30
hints:
  - "`netsim partition caller svc` cuts both directions between just those two; the broker is untouched."
  - "`docker exec caller wget -q -T 3 -O- http://svc/ >/dev/null 2>&1 && cap sync_call ok=1 || cap sync_call ok=0` records whichever happened."
  - "`docker exec caller redis-cli -h broker XADD events '*' type Thing id t1 >/dev/null 2>&1 && cap async_pub ok=1 || cap async_pub ok=0` for the publish."
  - "Heal with `netsim heal caller svc` at the end so svc is reachable again."
checks:
  - name: "the synchronous call failed during the partition"
    run: assert-evidence sync_call --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the asynchronous publish succeeded at the same time"
    run: assert-evidence async_pub --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the broker kept the event the caller published"
    run: docker exec broker redis-cli XLEN events
    expect: "1"
    within: 15
  - name: "svc itself was never down -- it serves again after the heal"
    run: docker exec caller wget -q -T 3 -O- http://svc/
    expect: ok
    within: 15
solution: |
  cd /home/learner/lab/contracts/choose
  netsim partition caller svc
  docker exec caller wget -q -T 3 -O- http://svc/ >/dev/null 2>&1 && cap sync_call ok=1 || cap sync_call ok=0
  docker exec caller redis-cli -h broker XADD events '*' type Thing id t1 >/dev/null 2>&1 && cap async_pub ok=1 || cap async_pub ok=0
  netsim heal caller svc
```

Clean up:

```console runnable
$ docker rm -f svc broker caller
svc
broker
caller
$ docker network rm pick
pick
```

## Pick one and defend it

Run the questions on a concrete interaction and commit.

```command
id: cc-pick-sync
question: "A checkout page calls a pricing service to get the current price of an item so it can show the customer a total before they confirm. Sync or async? Answer with one word."
accept:
  - "sync"
  - "synchronous"
  - "a sync"
placeholder: "sync | async"
explain: "The first question settles it: the caller needs the result to continue. The page cannot show a total without the price, so the call is synchronous by definition -- there is nothing to defer, because the answer is the reply. Making it async would not remove the wait; it would scatter it, forcing the page to either block on an event round trip anyway or render without a price and patch it in later, which is worse. The right engineering here is not to change the shape but to harden the synchronous call: a tight timeout, a retry with jitter, a circuit breaker, and a sensible fallback when pricing is down. Contrast a 'send the order confirmation email' interaction, where the caller needs nothing back and an email outage must not block orders -- that one is async."
```

```command
id: cc-pick-async
question: "When an order is placed, a search index, a billing service, and an analytics pipeline all need to react, and none of their work is needed to accept the order. The order must still be accepted if any of them is down. Sync or async? Answer with one word."
accept:
  - "async"
  - "asynchronous"
  - "an async"
placeholder: "sync | async"
explain: "Every force points at async. The caller needs no result to continue -- accepting the order does not depend on the index, the bill or the analytics. More than one party cares, so publishing one OrderPlaced event lets three consumers subscribe without the order service knowing them, and a fourth join later. And the order must survive any of them being down, which means the event has to wait in a broker rather than a call fail. Three synchronous calls here would couple order acceptance to the availability and latency of three unrelated services and still not give you the fan-out cleanly. The cost you accept is eventual consistency and a broker to run, which for 'react to an order that already happened' is exactly the right trade."
```

Ask whether the caller needs the result first, and let a yes end it: that interaction is synchronous and
your job is to make the call robust, not to disguise the wait. When the answer is no, let availability
tolerance and fan-out decide, and reach for async when the work must outlive a downstream outage or more
than one consumer cares. The forces behind both -- latency budget, affordable coupling, required failure
behaviour -- are the same ones the rest of this part keeps returning to: discovery for finding the
synchronous callee, idempotency for surviving the retries a synchronous client will send, and the saga
and outbox for doing a change across services without a blocking call holding everything open.

```quiz
id: cc-first-question
question: "What is the first question to ask when choosing between a synchronous call and an asynchronous event, and why does it come first?"
options:
  - text: "Does the caller need the result to continue its own work -- a yes forces synchronous, because the answer is the reply and deferring it only hides the wait somewhere worse"
    correct: true
  - text: "Is the broker already installed -- a yes makes async cheaper, so prefer it"
    correct: false
  - text: "How large is the message -- large messages must be asynchronous to avoid blocking"
    correct: false
  - text: "Which protocol is the team most familiar with, since familiarity reduces bugs"
    correct: false
explain: "If the caller genuinely needs the result to proceed, the interaction is synchronous and the other questions are moot -- there is no work to defer because the answer is the reply. A checkout that must show a price cannot be made async without either blocking on an event round trip anyway or rendering without the price and patching it in, both worse than an honest synchronous call. Only when the caller needs nothing back do availability tolerance and fan-out get to decide. Broker availability, message size and team familiarity are real but secondary; they shape how you run the chosen shape, not which shape the interaction needs."
```

```quiz
id: cc-failure-input
question: "A partition cuts a caller from a synchronous service while a broker stays reachable; the sync call fails and an async publish succeeds. What is the right lesson?"
options:
  - text: "Failure behaviour is a design input -- pick the shape whose failure is the one you want; a synchronous failure is correct when proceeding without the answer would be wrong"
    correct: true
  - text: "Async is strictly more reliable, so every interaction should be async to avoid this failure"
    correct: false
  - text: "The synchronous service has a bug, since a correct service would not fail under a partition"
    correct: false
  - text: "The broker got lucky this time; under a different partition the async publish would fail identically"
    correct: false
explain: "Both shapes behaved correctly. The synchronous call failed because the caller needed svc's answer and could not get it -- and if proceeding without that answer would be wrong, failing loudly now is exactly what you want. The async publish survived because it needed only the broker, which was reachable, and deferring the reaction is fine when the caller needs nothing back. The point is not that one shape is better; it is that failure behaviour is something you choose. If the caller must not proceed without the result, you want the synchronous failure, not an event that papers over a problem it cannot solve."
```

```quiz
id: cc-latency-chain
question: "Service A synchronously calls B, which synchronously calls C. How does this affect A's response time, and when can async help?"
options:
  - text: "A waits for the sum of B's and C's latency on the critical path; async helps only for work whose result A does not need in its reply, by moving it off that path"
    correct: true
  - text: "A waits only for B, because C is B's problem, not A's"
    correct: false
  - text: "Async always halves the latency by running B and C in parallel"
    correct: false
  - text: "Latency is unaffected by call shape; only the network determines it"
    correct: false
explain: "Synchronous calls add their latencies along the chain: A's response time includes B's time, which includes C's, so A waits for the whole sum and inherits every hop's tail. You can take work off that critical path by making it asynchronous -- publish an event and let the consumer do it later -- but only when A does not need that work's result in its own reply. If the result is part of what A must return, it cannot leave the critical path; the fix there is to make B and C faster or to parallelise independent calls, not to pretend the wait is gone."
```

```mistakes
- mistake: "Making an interaction async when the caller needs the result to continue"
  fix: "If the answer is the caller's reply -- a price for a total, a yes/no for a login -- the work cannot be deferred, and async only scatters the wait into an event round trip or a render-then-patch that is worse. Keep it synchronous and make the call robust: tight timeout, bounded retry with jitter, a circuit breaker, and a defined fallback for when the callee is down."
- mistake: "Choosing sync or async by habit, framework default, or fashion"
  fix: "The choice is a short sequence of questions, not a style preference. Ask whether the caller needs the result to continue; if not, whether the work must survive the callee being down and whether more than one party cares. Let those answers, and the latency budget and failure behaviour behind them, pick the shape -- not whatever the framework made easy."
- mistake: "Treating a synchronous failure under a partition as a bug to engineer away with async"
  fix: "When the caller truly needs the callee's answer, failing under a partition is correct behaviour, not a defect. Converting it to an event does not supply the answer; it defers a problem the caller cannot proceed without. Decide what failure you want first: fail loud and now when proceeding would be wrong, accept-now-apply-later when it would not."
- mistake: "Assuming async removes latency from a synchronous chain"
  fix: "Async only helps for work whose result the caller does not need in its reply, by taking it off the critical path. Work that must be in the reply stays on the path no matter the shape; the lever there is making the callee faster or parallelising independent calls. Moving required work async just hides the same wait behind an event."
```
