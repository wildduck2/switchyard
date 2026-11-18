---
id: the-strangler-fig
title: "The strangler fig"
summary: "The strangler fig is how you split a monolith without a big-bang rewrite: you put a facade in front of it, route all traffic through the facade to the monolith unchanged, then carve out one capability at a time into a new service and re-point just that route at the new service. Clients keep calling the same facade URL throughout and never see the migration. The monolith shrinks route by route until it is strangled and can be deleted. You stand up a facade over a monolith, carve the catalog endpoint into its own service, flip that one route, and prove the client's URL did not change while catalog moved and orders stayed put."
minutes: 34
objectives:
  - "Explain the strangler fig pattern and why incremental migration beats a big-bang rewrite"
  - "Put a facade in front of a monolith and route all traffic through it unchanged"
  - "Carve one capability into a new service and re-point only that route at it, behind the facade"
  - "Show the client's URL is unchanged while one route moves and the rest stays on the monolith"
  - "Capture which backend served each route and assert the migration invariant on the evidence"
sources:
  - title: "StranglerFigApplication -- Martin Fowler"
    url: https://martinfowler.com/bliki/StranglerFigApplication.html
  - title: "Building Microservices, 2nd ed -- Sam Newman (Chapter 3: Splitting the Monolith)"
    url: https://samnewman.io/books/building_microservices_2nd_edition/
resources:
  - title: "Software Architecture: The Hard Parts -- component-based decomposition"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
    kind: book
---

The obvious way to turn a monolith into services is to stop, rewrite it all as services, and switch
over. This is the big-bang rewrite, and it is the most reliable way to fail. The rewrite takes longer
than planned, the old system keeps changing while you clone it, the switchover is a single terrifying
moment with no incremental proof it works, and for the entire duration you ship no new value. The
industry has a graveyard of these.

The strangler fig is the opposite shape, and it takes its name from the plant: a fig that grows up
around a host tree, branch by branch, until it has replaced the tree and the original rots away inside
it. You migrate the same way. Put something in front of the monolith that every request flows through
-- a **facade**, usually a reverse proxy or API gateway -- and at first route everything straight to
the monolith, changing nothing. Then take *one* capability, build it as a new service, and change the
facade so just that route goes to the new service. Repeat, one route at a time, and the monolith
shrinks until nothing is left pointing at it and you delete it.

The power of the pattern is entirely in the facade. Because clients only ever talk to the facade, the
migration is invisible to them: the URL they call is the same before and after a capability moves. Each
step is small, independently deployable, and reversible -- if the new service misbehaves you re-point
the route back at the monolith in one config change. You are never more than one flip away from the
last known-good state, and you ship continuously the whole time.

```mermaid
flowchart LR
  subgraph Before
    C1[Client] --> F1[Facade]
    F1 -->|/catalog| M1[Monolith]
    F1 -->|/orders| M1
  end
  subgraph After
    C2[Client] --> F2[Facade]
    F2 -->|/catalog| S2[Catalog service]
    F2 -->|/orders| M2[Monolith]
  end
```

The client arrow into the facade is identical in both pictures. Only an arrow *behind* the facade
moved. That is the whole trick, and the rest of this lesson is making it concrete.

## Phase 0: the facade in front, changing nothing

Start the monolith serving its two capabilities, and put a facade in front that forwards everything to
it. No capability has moved yet; this step exists only to get the facade into the request path while
the system behaves exactly as before, so that the thing you flip later is already there.

```console runnable
$ docker network create shop
ea78f5469584aae1e9bffbe5351002e869906db75ccb68db692005dc36c878dc
$ docker run -d --name monolith --network shop nginx:1.27-alpine
caba7ab1ef7a6b5d4468218b17a45d2d79072013012bbba0e3a8eb579552620c
$ docker run -d --name facade   --network shop -p 8080:80 nginx:1.27-alpine
9bf52bfcde83e3a5169226dd1455c768a9c03c35a9aeb52452d73cf559f462a8
$ docker run -d --name client   --network shop alpine:3.21 tail -f /dev/null
24f01a0fe55f2fc015c8c7f2f98331cbc4c7784a4a2dfed84177c0e08fdfc4d1
$ docker exec client sh -c 'apk add --no-cache curl >/dev/null'
```

The monolith serves `/catalog` and `/orders`, each stamped with `served-by=monolith` so you can see
which backend answered. (Configs are shown for reading; the runnable blocks write them
base64-encoded.)

```nginx
# monolith: two capabilities in one process
server {
  listen 80;
  location = /catalog { default_type text/plain; return 200 "catalog v1 served-by=monolith\n"; }
  location = /orders  { default_type text/plain; return 200 "orders served-by=monolith\n"; }
}
```

The facade, for now, forwards every path to the monolith:

```nginx
# facade, phase 0: everything goes to the monolith
server {
  listen 80;
  location / { proxy_pass http://monolith; }
}
```

```console runnable
$ docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec monolith nginx -s reload
2026/11/14 02:36:28 [notice] 42#42: signal process started
$ docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IHByb3h5X3Bhc3MgaHR0cDovL21vbm9saXRoOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec facade nginx -s reload
2026/11/14 02:36:28 [notice] 42#42: signal process started
$ wait-for "docker exec client curl -s http://facade/catalog -o /dev/null" --timeout 30
```

The client calls the **facade**, and both routes come back stamped by the monolith. Remember this URL
-- `http://facade/...` -- because it is the thing that will not change:

```console runnable
$ docker exec client curl -s http://facade/catalog
catalog v1 served-by=monolith
$ docker exec client curl -s http://facade/orders
orders served-by=monolith
```

## Phase 1: carve out the catalog, flip one route

Now build the catalog as its own service. It is a brand-new container with its own code; here it
returns `catalog v2 served-by=service` so the move is visible. In a real migration this service would
be the rewritten, cleaned-up catalog, with its own datastore, deployed and tested on its own while the
monolith still serves live catalog traffic.

```nginx
# new catalog service: serves the catalog capability at its own root
server {
  listen 80;
  location / { default_type text/plain; return 200 "catalog v2 served-by=service\n"; }
}
```

```console runnable
$ docker run -d --name catalog --network shop nginx:1.27-alpine
a5187596d61d4b891d8acded1bd9603bd5ed10151b6f1c7f3b814b1a8c1d7437
$ docker exec catalog sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYyIHNlcnZlZC1ieT1zZXJ2aWNlXG4iOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec catalog nginx -s reload
2026/11/14 02:36:29 [notice] 42#42: signal process started
$ wait-for "docker exec client curl -s http://catalog/ -o /dev/null" --timeout 30
```

The service is up but no live traffic reaches it yet, because the facade still sends everything to the
monolith. The migration happens in exactly one place: the facade's routing. Re-point `/catalog` at the
new service and leave everything else on the monolith.

```nginx
# facade, phase 1: catalog moves, orders stays
server {
  listen 80;
  location /catalog { proxy_pass http://catalog/; }
  location / { proxy_pass http://monolith; }
}
```

```console runnable
$ docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gL2NhdGFsb2cgeyBwcm94eV9wYXNzIGh0dHA6Ly9jYXRhbG9nLzsgfQogIGxvY2F0aW9uIC8geyBwcm94eV9wYXNzIGh0dHA6Ly9tb25vbGl0aDsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec facade nginx -s reload
2026/11/14 02:36:30 [notice] 60#60: signal process started
```

Now call the **same facade URLs as before**. Catalog is served by the new service; orders is still
served by the monolith. The client did nothing differently:

```console runnable
$ docker exec client curl -s http://facade/catalog
catalog v2 served-by=service
$ docker exec client curl -s http://facade/orders
orders served-by=monolith
```

That is a complete strangler step. One capability left the monolith, one stayed, and the client's URL
was unchanged across the flip. Repeat for orders and every other route, and when the last route points
away from the monolith, the monolith is dead code you can delete. If catalog v2 had misbehaved, the
rollback is to restore the phase-0 facade config and reload -- one change, back to known-good.

```mermaid
stateDiagram-v2
  [*] --> AllMonolith: facade forwards everything
  AllMonolith --> CatalogMoved: re-point /catalog at new service
  CatalogMoved --> OrdersMoved: re-point /orders at new service
  OrdersMoved --> MonolithDeleted: no route points at the monolith
  MonolithDeleted --> [*]
  CatalogMoved --> AllMonolith: rollback (restore facade config)
```

## What makes this honest

Two details decide whether a strangler migration actually works or just looks like one.

**The facade must be the only way in.** If clients can still reach the monolith directly, bypassing
the facade, then re-pointing a route moves nothing -- the old path is still live. The facade has to be
a true chokepoint: every request flows through it, and the monolith is not reachable except behind it.
In production that means network rules, not just hope.

**The moved capability must own its data.** This lesson moved a stateless read to keep the mechanics
clear, but the hard part of a real strangler step is the data. If the catalog service and the monolith
both read and write the same catalog tables, you have not split anything -- you have two services
sharing a database, which is the distributed monolith again. A real catalog carve-out migrates the
catalog data to the service's own store (often with a period of dual-writing or change-data-capture to
keep them in sync during cutover), so that after the flip the monolith no longer touches catalog data
at all. The module on decomposition and the shared-database trap takes that problem up directly; the
point here is that the facade flip is the easy half.

```task
id: strangler-flip-one-route
title: "Flip one route behind the facade"
goal: |
  The setup has built a `shop` network with a `monolith` serving `/catalog` and `/orders`, a `facade`
  that currently forwards everything to the monolith, a new `catalog` service already running, and a
  `client` with curl. Perform one strangler step and prove it.

  1. Before changing anything, capture what the facade serves for each route. Request
     `http://facade/catalog` and capture the event `before_catalog` with field `src=monolith` if the
     response contains `served-by=monolith` (else `src=service`). Do the same for `http://facade/orders`
     as `before_orders`.
  2. Re-point only `/catalog` at the `catalog` service by writing the phase-1 facade config and
     reloading nginx. Leave `/orders` on the monolith.
  3. Capture the routes again from the same facade URLs: `after_catalog` with `src=service` if the
     response now contains `served-by=service` (else `src=monolith`), and `after_orders` as
     `src=monolith` if it still contains `served-by=monolith`.

  Capture each observation with `cap` and let the checks assert the invariant on the evidence.
hints:
  - "The phase-1 facade config is: server { listen 80; location /catalog { proxy_pass http://catalog/; } location / { proxy_pass http://monolith; } }"
  - "Write it with: docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gL2NhdGFsb2cgeyBwcm94eV9wYXNzIGh0dHA6Ly9jYXRhbG9nLzsgfQogIGxvY2F0aW9uIC8geyBwcm94eV9wYXNzIGh0dHA6Ly9tb25vbGl0aDsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf' then docker exec facade nginx -s reload"
  - "Decide the field in the shell: R=$(docker exec client curl -s http://facade/catalog); echo \"$R\" | grep -q served-by=service && cap after_catalog src=service || cap after_catalog src=monolith"
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f monolith facade catalog client >/dev/null 2>&1
  docker network rm shop >/dev/null 2>&1
  docker network create shop >/dev/null
  docker run -d --name monolith --network shop nginx:1.27-alpine >/dev/null
  docker run -d --name facade   --network shop nginx:1.27-alpine >/dev/null
  docker run -d --name catalog  --network shop nginx:1.27-alpine >/dev/null
  docker run -d --name client   --network shop alpine:3.21 tail -f /dev/null >/dev/null
  docker exec client sh -c 'apk add --no-cache curl >/dev/null'
  docker exec monolith sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gPSAvY2F0YWxvZyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYxIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uID0gL29yZGVycyAgeyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAib3JkZXJzIHNlcnZlZC1ieT1tb25vbGl0aFxuIjsgfQogIGxvY2F0aW9uIC8geyBkZWZhdWx0X3R5cGUgdGV4dC9wbGFpbjsgcmV0dXJuIDIwMCAibW9ub2xpdGggcm9vdFxuIjsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec monolith nginx -s reload
  docker exec catalog sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IGRlZmF1bHRfdHlwZSB0ZXh0L3BsYWluOyByZXR1cm4gMjAwICJjYXRhbG9nIHYyIHNlcnZlZC1ieT1zZXJ2aWNlXG4iOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec catalog nginx -s reload
  docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7IHByb3h5X3Bhc3MgaHR0cDovL21vbm9saXRoOyB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec facade nginx -s reload
  wait-for "docker exec client curl -s http://facade/catalog -o /dev/null" --timeout 30
checks:
  - name: "before the flip, catalog came from the monolith"
    run: assert-evidence before_catalog --where src=monolith >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "after the flip, catalog comes from the new service"
    run: assert-evidence after_catalog --where src=service >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "orders stayed on the monolith across the flip"
    run: assert-evidence after_orders --where src=monolith >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the client still reaches the same facade URL and gets the moved catalog"
    run: docker exec client curl -s http://facade/catalog
    expect: "catalog v2 served-by=service"
    within: 15
solution: |
  R=$(docker exec client curl -s http://facade/catalog); echo "$R" | grep -q served-by=service && cap before_catalog src=service || cap before_catalog src=monolith
  R=$(docker exec client curl -s http://facade/orders);  echo "$R" | grep -q served-by=monolith && cap before_orders src=monolith || cap before_orders src=service
  docker exec facade sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gL2NhdGFsb2cgeyBwcm94eV9wYXNzIGh0dHA6Ly9jYXRhbG9nLzsgfQogIGxvY2F0aW9uIC8geyBwcm94eV9wYXNzIGh0dHA6Ly9tb25vbGl0aDsgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec facade nginx -s reload
  wait-for "docker exec client curl -s http://facade/catalog | grep -q served-by=service" --timeout 15
  R=$(docker exec client curl -s http://facade/catalog); echo "$R" | grep -q served-by=service && cap after_catalog src=service || cap after_catalog src=monolith
  R=$(docker exec client curl -s http://facade/orders);  echo "$R" | grep -q served-by=monolith && cap after_orders src=monolith || cap after_orders src=service
```

```console runnable
$ docker rm -f monolith facade catalog client
monolith
facade
catalog
client
$ docker network rm shop
shop
```

The strangler fig turns a terrifying rewrite into a sequence of boring, reversible config flips, each
one shippable and each one provable. What it does not do is make the new boundary free: the moment
`/catalog` crossed the facade to a separate process, the call stopped being a function call and became
a network call, with everything that implies. That bill is the next lesson.

```quiz
id: strangler-why-not-bigbang
question: "Why is the strangler fig preferred over stopping to rewrite the monolith as services and switching over at the end?"
options:
  - text: "It migrates one capability at a time behind a facade, so every step is small, independently shippable and reversible, and the system keeps delivering value throughout"
    correct: true
  - text: "It is faster to complete than a big-bang rewrite in every case"
    correct: false
  - text: "It avoids needing a facade or any routing layer"
    correct: false
  - text: "It lets the new services share the monolith's database, which simplifies the data migration"
    correct: false
explain: "The strangler's advantage is incrementalism, not raw speed: each route moves on its own, each move is a small reversible config flip, and you ship continuously instead of going dark for a rewrite that may never land. A big-bang rewrite is one terrifying switchover with no incremental proof. The facade is essential, not optional -- it is the chokepoint that makes the migration invisible to clients. And sharing the database is the trap to avoid, not a simplification."
```

```quiz
id: strangler-facade-role
question: "In a strangler migration, the client calls http://facade/catalog before and after the catalog capability moves to a new service. What makes this possible?"
options:
  - text: "The facade is the single entry point; moving a capability changes only the facade's routing behind it, so the client-facing URL is unchanged"
    correct: true
  - text: "The client is reconfigured to point at the new service's address after the move"
    correct: false
  - text: "The new service is given the same IP address as the monolith"
    correct: false
  - text: "nginx automatically discovers the new service and clients are notified to switch"
    correct: false
explain: "Everything flows through the facade, so the migration lives entirely in the facade's routing table. Re-pointing /catalog from the monolith to the catalog service is a change behind the facade; the URL the client calls does not move. That invisibility is the whole value of the pattern: no client coordination, and a one-line rollback if the new service misbehaves. If clients could reach the monolith directly, bypassing the facade, re-pointing a route would move nothing."
```

```quiz
id: strangler-data-trap
question: "You flip /catalog to a new catalog service, but the service reads and writes the same catalog tables the monolith still uses. What have you actually achieved?"
options:
  - text: "Almost nothing: the two now share a database, which is the distributed-monolith trap -- a real carve-out must migrate the capability's data to its own store"
    correct: true
  - text: "A complete, correct split, since the catalog code now runs in its own service"
    correct: false
  - text: "Better fault isolation, because the service and monolith are separate processes"
    correct: false
  - text: "A faster catalog, because the service has less code than the monolith"
    correct: false
explain: "Moving the code behind the facade is the easy half; the hard half is the data. If the new service and the monolith share the catalog tables, they are coupled at the worst layer -- a schema change or a lock in one hits the other -- and you have the cost of a network hop with none of the independence. A real strangler step migrates the capability's data to the service's own store, often with dual-writing or change-data-capture during cutover, so that after the flip the monolith no longer touches that data at all."
```
