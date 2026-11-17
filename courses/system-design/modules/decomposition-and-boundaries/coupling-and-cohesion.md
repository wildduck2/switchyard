---
id: coupling-and-cohesion
title: "Coupling and cohesion"
summary: "Coupling is how much one service has to know about another to work, and the sharpest test of it is simple: make a change on one side and count how far it ripples to the other. This lesson runs two real services -- an orders service that reads a price from a pricing service -- and changes the pricing contract two ways. Rename the field the orders service reads and the order breaks across the boundary: that is the ripple of tight, content coupling. Add a new field without touching the old one and nothing breaks, because the orders service is a tolerant reader that takes only what it needs. You capture both outcomes as evidence and assert the invariant that distinguishes a brittle boundary from a resilient one."
minutes: 32
objectives:
  - "Define coupling and cohesion for services, and name the ripple test: a change on one side forcing a change on the other"
  - "Distinguish content coupling (reading another service's internal shape) from a thin, explicit contract"
  - "Reproduce a breaking change that ripples across a service boundary and capture the break as evidence"
  - "Show that an additive change under a tolerant-reader contract does not ripple"
  - "Read co-change and the ripple as two views of the same coupling, and say what lowers it"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Coupling and cohesion"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Software Architecture: The Hard Parts -- Coupling"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
resources:
  - title: "Martin Fowler -- TolerantReader"
    url: https://martinfowler.com/bliki/TolerantReader.html
    kind: article
    note: "Read only the fields you need and ignore the rest, so additive changes on the other side do not break you."
  - title: "Postel's law (robustness principle, RFC 761)"
    url: https://datatracker.ietf.org/doc/html/rfc761
    kind: reference
    note: "Be conservative in what you send, liberal in what you accept -- the oldest statement of the tolerant-reader idea."
---

Coupling is the amount one service has to know about another in order to work. Cohesion is the
flip side, measured inside a single service: how much of what it contains belongs together. You want
every service low on the first and high on the second, and the two are not independent -- a boundary
in the wrong place lowers cohesion (it splits things that belong together) *and* raises coupling (the
split pieces now have to talk constantly). The previous lesson measured coupling in the past tense,
from the change log. This one measures it in the present tense, with the sharpest test there is:
change one service and see how far the change ripples into the other.

The ripple is the whole game. If you can rename a variable, reshape a response, or swap a datastore
inside service A and no other service has to change, A's boundary is doing its job. If the same change
forces an edit-and-deploy in service B, the two are coupled exactly as tightly as that change is
deep. Coupling is not a vibe you sense from a diagram; it is a number you can get by making a change
and counting the services that break.

## Two services and a contract

Here are two services on a network of their own. `pricing` serves a price as JSON. `orders` fetches
that price to build an order total. The only thing connecting them is the shape of that JSON -- the
contract -- and how much `orders` assumes about it is exactly how coupled they are.

```console runnable
$ docker network create shop
58f091dcfc6410e139c3f8fc4d4170716fb490c8fd8d529fbafccd55c6472838
$ docker run -d --name pricing --network shop -w /www alpine:3.21 \
    sh -c 'echo "{\"sku\":\"A1\",\"price\":1200}" > price.json && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
b40d17608cacf950633f7d970f898dae401947dcca7c30875cc7b476b0f3f56d
$ docker run -d --name orders --network shop alpine:3.21 tail -f /dev/null
895022bdb5c3de44aa9aa003d17f2addf2ba3cb8daebb818af742d2b249ddb6a
```

Wait for the pricing service to answer before asking anything of it -- poll for readiness, do not
sleep and hope:

```console runnable
$ wait-for "docker exec orders wget -q -T 2 -O- http://pricing/price.json" --timeout 30
```

The orders service reads the price. In this first version it does the brittle thing: it reaches into
the response and pulls out the `price` field by name, assuming that exact shape. With the contract as
published, it works:

```console runnable
$ docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -o "\"price\":[0-9]*"'
"price":1200
```

That `grep` for `"price":` is content coupling made visible: `orders` depends not on *a price* but on
the literal field name `price` in `pricing`'s internal JSON. `pricing` cannot rename that field
without reaching across the boundary and breaking `orders`. Let us prove it.

## The breaking change ripples across

The pricing team decides `price` was a poor name -- it does not say what currency or what units -- and
renames it to `amount_cents`. From their side this is a local, tidy refactor. Rewrite the served
contract:

```console runnable
$ docker exec pricing sh -c 'echo "{\"sku\":\"A1\",\"amount_cents\":1200}" > /www/price.json'
$ docker exec pricing wget -q -T 2 -O- http://pricing/price.json
{"sku":"A1","amount_cents":1200}
```

Now the orders service runs the exact same code as before and finds nothing, because the field it
depends on is gone. The order cannot be priced:

```console runnable
$ docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -o "\"price\":[0-9]*"' || echo "orders: no price found"
orders: no price found
```

That is the ripple. A change entirely inside `pricing` -- renaming one field -- has forced `orders`
to break and, in real life, to be edited and redeployed in lockstep. The two services are coupled to
the depth of that field name. Multiply this by every field `orders` reaches into and every other
consumer of `pricing`, and you have the reason a "simple rename" in a shared contract turns into a
six-week migration with a deprecation window.

```mermaid
sequenceDiagram
  participant O as orders
  participant P as pricing
  Note over P: rename price -> amount_cents (internal refactor)
  O->>P: GET /price.json
  P-->>O: {"sku":"A1","amount_cents":1200}
  Note over O: reads field "price" -> not found -> order fails
```

## The additive change that does not

Now the version that keeps the boundary thin. The fix has two halves, and you need both. First,
`pricing` makes its change **additive**: it adds the new field but keeps the old one, so nothing that
relied on `price` is broken while consumers migrate. Second, `orders` is a **tolerant reader**: it
reads only the field it needs and ignores everything else, so new fields it has never heard of cannot
upset it. Restore the price with both fields present:

```console runnable
$ docker exec pricing sh -c 'echo "{\"sku\":\"A1\",\"price\":1200,\"amount_cents\":1200,\"currency\":\"USD\"}" > /www/price.json'
$ docker exec pricing wget -q -T 2 -O- http://pricing/price.json
{"sku":"A1","price":1200,"amount_cents":1200,"currency":"USD"}
```

The orders service, reading only `price`, still finds exactly what it needs and ignores the two new
fields completely:

```console runnable
$ docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -o "\"price\":[0-9]*"' || echo "orders: no price found"
"price":1200
```

Same reader, richer response, no ripple. The lesson is not "never change a contract" -- it is that
*additive* changes behind a *tolerant* reader do not cross the boundary, while *breaking* changes
(renaming or removing a field someone reads) always do. A low-coupling boundary is one where the
common kind of change -- adding things -- is free, and only the rare kind -- removing or renaming -- is
expensive, and even that is managed with a deprecation window rather than a synchronized break.

## Assert on the captured outcome

Whether `orders` could price the order is the exact fact that tells you the two services are coupled,
so capture it rather than eyeball it. Record a `1` when `orders` successfully reads a price and a `0`
when it cannot, once after the breaking change and once after the additive change, then assert the
invariant: the breaking change produced a failure and the additive change did not. The capture is a
stable record of a moment; the assertion reads the record, not the live services.

```task
id: xc-ripple-across-the-boundary
title: "Make a change ripple, then stop it rippling"
goal: |
  The setup has built a network `shop` with a `pricing` service serving `http://pricing/price.json`
  as `{"sku":"A1","price":1200}`, and an `orders` service that reads the `price` field. Both are up.

  You will change the pricing contract two ways and capture what each does to orders.

  1. BREAKING CHANGE. In the `pricing` container, overwrite `/www/price.json` so the price field is
     renamed to `amount_cents` (drop `price` entirely): `{"sku":"A1","amount_cents":1200}`.
     Then from `orders`, fetch the JSON and try to read a `price` field. It will fail. Capture the
     outcome as the event `read_breaking` with `ok=1` if orders found a price, `ok=0` if it did not.

  2. ADDITIVE CHANGE. In the `pricing` container, overwrite `/www/price.json` so it keeps `price` and
     also adds `amount_cents` and `currency`:
     `{"sku":"A1","price":1200,"amount_cents":1200,"currency":"USD"}`.
     Then from `orders`, read the `price` field again. It will succeed. Capture it as the event
     `read_additive` with `ok=1` on success, `ok=0` on failure.

  Whether orders could read a price is transient, so record it with `cap` and let the checks assert
  the invariant over the evidence rather than re-running the services.
hints:
  - "Overwrite the served file from inside pricing: docker exec pricing sh -c 'echo ... > /www/price.json'. Escape the double quotes inside the JSON."
  - "Read the field and branch: docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -q \"\\\"price\\\":\" ' && cap read_breaking ok=1 || cap read_breaking ok=0"
  - "cap <event> k=v appends one JSON line to /tmp/evidence.jsonl; assert-evidence <event> --where k=v reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pricing orders >/dev/null 2>&1
  docker network rm shop >/dev/null 2>&1
  docker network create shop >/dev/null
  docker run -d --name pricing --network shop -w /www alpine:3.21 \
    sh -c 'echo "{\"sku\":\"A1\",\"price\":1200}" > price.json && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name orders --network shop alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec orders wget -q -T 2 -O- http://pricing/price.json" --timeout 30
checks:
  - name: "the breaking rename stopped orders from reading a price"
    run: assert-evidence read_breaking --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the additive change left orders working"
    run: assert-evidence read_additive --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "pricing is still serving the additive contract with the price field"
    run: docker exec orders sh -c 'wget -q -T 3 -O- http://pricing/price.json | grep -o "\"price\":[0-9]*"'
    expect: '"price":1200'
    within: 15
solution: |
  docker exec pricing sh -c 'echo "{\"sku\":\"A1\",\"amount_cents\":1200}" > /www/price.json'
  docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -q "\"price\":"' && cap read_breaking ok=1 || cap read_breaking ok=0
  docker exec pricing sh -c 'echo "{\"sku\":\"A1\",\"price\":1200,\"amount_cents\":1200,\"currency\":\"USD\"}" > /www/price.json'
  docker exec orders sh -c 'wget -q -T 2 -O- http://pricing/price.json | grep -q "\"price\":"' && cap read_additive ok=1 || cap read_additive ok=0
```

```console runnable
$ docker rm -f pricing orders
pricing
orders
$ docker network rm shop
shop
```

```quiz
id: cc-ripple-test
question: "What is the sharpest practical test of how tightly two services are coupled?"
options:
  - text: "Make a change inside one service and count how many other services have to change in response -- the ripple"
    correct: true
  - text: "Count the total lines of code in both services"
    correct: false
  - text: "Measure the network latency of a call between them"
    correct: false
  - text: "Count how many times per second one calls the other"
    correct: false
explain: "Coupling is how much one service must know about another to work, and the ripple makes it concrete: if you can rename a field, reshape a response or swap a datastore in service A with no edit required in service B, the boundary is doing its job. If the same change forces B to be edited and redeployed, they are coupled to the depth of that change. Latency and call frequency are real concerns but they are not the measure of coupling."
```

```quiz
id: cc-content-coupling
question: "The orders service reads pricing's response by grepping for the literal field name `price`. What kind of coupling is that, and what change breaks it?"
options:
  - text: "Content coupling: orders depends on pricing's internal field shape, so renaming or removing `price` breaks orders even though the change was internal to pricing"
    correct: true
  - text: "No coupling at all, because they communicate over HTTP rather than a shared library"
    correct: false
  - text: "Temporal coupling: orders breaks only if pricing is slow to respond"
    correct: false
  - text: "Loose coupling, because JSON is a flexible format"
    correct: false
explain: "Reaching into another service's response and depending on a specific field name is content coupling -- orders is tied not to 'a price' but to pricing's internal representation of one. Communicating over HTTP does not make it loose; the coupling lives in the contract, not the transport. A rename or removal of `price` ripples straight across the boundary, which is exactly what the breaking change demonstrated."
```

```quiz
id: cc-additive
question: "Why does adding `currency` and `amount_cents` to pricing's response not break the orders service, while renaming `price` to `amount_cents` does?"
options:
  - text: "Orders is a tolerant reader that takes only the `price` field and ignores the rest, so additive changes are invisible to it while removing the field it reads is not"
    correct: true
  - text: "Because JSON parsers automatically rename fields back to what the reader expects"
    correct: false
  - text: "Because adding fields is a smaller change in bytes than renaming one"
    correct: false
  - text: "It does break; the additive change only appeared to work by luck"
    correct: false
explain: "A tolerant reader reads the fields it needs and ignores everything else, so new fields pass by harmlessly -- this is Postel's robustness principle applied to a contract. Renaming removes the field the reader depends on, so it crosses the boundary and breaks. The design rule that follows: make contract changes additive and keep removals behind a deprecation window, so the common change is free and only the rare one is coordinated."
```

```quiz
id: cc-capture
question: "Why does the task record whether orders could read a price with `cap` and assert with `assert-evidence`, rather than letting a check re-run orders live?"
options:
  - text: "Whether orders succeeds depends on which version of the contract pricing is serving at that instant; capturing each outcome as it happens gives a stable record to assert the invariant against, instead of racing the live services"
    correct: true
  - text: "assert-evidence is the only command allowed to call docker"
    correct: false
  - text: "cap restores the original contract automatically so the check can pass"
    correct: false
  - text: "Capturing is required because wget cannot be run inside a check"
    correct: false
explain: "The outcome you care about -- orders broke under the rename, survived under the addition -- is tied to the exact contract version in place when orders read it. Capturing each result the moment it happens turns a moving situation into a fixed record, and then you assert the invariant (breaking produced ok=0, additive produced ok=1) over that record. It is the same capture-then-assert discipline every reproducible failure in the course uses."
```

Coupling measured from history (co-change) and coupling measured by the ripple are two views of the
same thing: components that change together are components where a change in one forces a change in
the other. The next lesson goes after the worst place that coupling can hide -- not in a visible HTTP
contract you can version and deprecate, but underneath both services in a database they quietly share.
