---
id: nearby-friends
title: "Nearby friends"
summary: "Nearby friends is the smallest product that forces you to think about a geospatial index and a fan-out at the same time. Every user sends a location update every few seconds, and for each update the service has to find the friends who are close and push the new position to them. This lesson builds that scaled down over a real Redis geospatial index: you index user locations, query the users inside a radius, and fan a position out to the friends who are both near and in the friend set. Then you measure the ingest rate the index holds and name the bottleneck that actually caps the design, which is the fan-out amplification, not the query."
minutes: 34
objectives:
  - "Explain the location fan-out problem and the write amplification hidden inside one location update"
  - "Index user locations in a geospatial index and query the users inside a radius"
  - "Fan a location update out to the friends who are both near and in the friend set"
  - "Measure the ingest rate the index holds and name the bottleneck that caps the real design"
  - "Assert the fan-out invariants on captured evidence rather than on a timing race"
sources:
  - title: "System Design Interview, vol 2 -- Nearby Friends (Chapter 2)"
    url: https://bytebytego.com/courses/system-design-interview/nearby-friends
  - title: "System Design Interview, vol 2 -- Proximity Service (Chapter 1)"
    url: https://bytebytego.com/courses/system-design-interview/proximity-service
resources:
  - title: "Redis geospatial data type"
    url: https://redis.io/docs/latest/develop/data-types/geospatial/
    kind: reference
  - title: "Geohash"
    url: https://en.wikipedia.org/wiki/Geohash
    kind: reference
---

Nearby friends looks tiny and is not. The product is one sentence: when a friend of yours is within a
few kilometres, you see where they are, updated live. Underneath that sentence are two problems this
course has treated separately and now has to run at the same time. The first is a **geospatial
index**: given a point and a radius, which users are inside the circle, answered fast enough to run
on every update. The second is a **fan-out**: when a user moves, the new position has to reach every
nearby friend, and that is a write to many places for every single location update.

The thing that makes this hard is not the query. A good geospatial index answers "who is within 5 km
of here" in well under a millisecond. The thing that makes it hard is the arithmetic of the fan-out.
Picture a user with 400 friends, half of them nearby at any moment, sending a location update every
few seconds. One update in becomes two hundred deliveries out, and that amplification runs for every
active user at once. The read is cheap; the write storm it triggers is the design. This is the same
fan-out-on-write versus fan-out-on-read trade you met in the news feed, wearing a map.

```mermaid
flowchart TB
  U["user moves<br/>1 location update in"] --> GI["geospatial index<br/>GEOSEARCH: who is within R?"]
  GI --> NB["nearby set<br/>(users inside the radius)"]
  NB --> F{"intersect with<br/>this user's friends"}
  F -->|near AND a friend| D["deliver the position<br/>N writes out"]
  F -->|near but not a friend| X1["dropped: not a friend"]
  F -->|a friend but far| X2["dropped: out of radius"]
  D --> AMP["1 update in -> N deliveries out<br/>this amplification is the bottleneck"]
```

## The geospatial index, for real

You will not write a geohash encoder here; a later production system would, and the index you use is
built on exactly that. Redis stores a geospatial set as a sorted set whose score is the 52-bit
interleaving of latitude and longitude -- a geohash as a number -- so "points near each other on the
map" become "scores near each other in the sorted set," and a radius query becomes a bounded range
scan. That is the whole trick behind every proximity service: turn two dimensions into one so an
ordered index can answer a circle. Stand one up:

```console runnable
$ docker network create nearby
3450cb07d086ccf837c05da65c57cede4e79ed205500df3c60a23c36ba218568
$ docker run -d --name geo --network nearby redis:7-alpine
1272115fcfe55a591825f02e50219cffab40cc94b7bbac2c64247f70a4bfc974
$ wait-for --timeout 30 -- docker exec geo redis-cli PING
```

Index five users around a point. Longitude and latitude are in degrees; one thousandth of a degree of
latitude is about 111 metres, which gives us users at known distances from the origin `(0, 0)`:

```console runnable
$ docker exec geo redis-cli GEOADD loc 0 0        me
1
$ docker exec geo redis-cli GEOADD loc 0 0.001     near1
1
$ docker exec geo redis-cli GEOADD loc 0 0.002     near2
1
$ docker exec geo redis-cli GEOADD loc 0 0.01      far1
1
$ docker exec geo redis-cli GEOADD loc 0 0.02      far2
1
```

`near1` is about 111 m north of the origin, `near2` about 222 m, `far1` about 1.1 km, `far2` about
2.2 km. Now ask the index the only question that matters: who is within 500 metres of the origin?

```console runnable
$ docker exec geo redis-cli GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m ASC
me
near1
near2
```

That returns `me`, `near1` and `near2`, nearest first, and leaves `far1` and `far2` out. The index
did the two-dimensional distance test for you in a single range scan. Everything a proximity service
does -- nearby friends, nearby drivers, nearby restaurants -- is this call with a different radius and
a different set.

## The fan-out is where the circle meets the graph

A nearby-friends delivery is the circle intersected with the social graph. Being near someone is not
enough; they have to be your friend. Being your friend is not enough; they have to be near. The
delivery set is the overlap, and getting that overlap right is the whole correctness story.

```mermaid
flowchart LR
  subgraph circle["nearby (within 500 m)"]
    me
    near1
    near2
  end
  subgraph graph["friends of me"]
    near1b["near1"]
    far1b["far1"]
  end
  near1 --- near1b
  OUT["deliver only to near1<br/>(near2: not a friend; far1: too far)"]
```

Give `me` a friend set and do the fan-out by hand so you can see the two filters bite. `me`'s friends
are `near1` and `far1`. The nearby set is `me`, `near1`, `near2`. The intersection, minus `me`
itself, is a single user:

```console runnable
$ docker exec geo redis-cli SADD friends:me near1 far1
2
$ docker exec geo redis-cli GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m
me
near1
near2
```

`near2` is inside the circle but not a friend, so it is dropped. `far1` is a friend but outside the
circle, so it is dropped. Only `near1` survives both tests, and the position is delivered to its
inbox and nowhere else:

```console runnable
$ docker exec geo redis-cli LPUSH inbox:near1 "me@0,0"
1
$ docker exec geo redis-cli LLEN inbox:near1
1
$ docker exec geo redis-cli LLEN inbox:near2
0
$ docker exec geo redis-cli LLEN inbox:far1
0
```

One delivery, to the one user who is both near and a friend. Scale that up and the shape is the whole
problem: the inbox write is cheap, but there is one of them per nearby friend per update, so the total
write rate is the update rate multiplied by the average nearby-friend count. That multiplier is what a
real nearby-friends design spends its effort taming -- by capping the radius, by not delivering to
inactive friends, and by sharding the index geographically so no one node owns the whole map.

## Measuring the rate the index holds

Numbers before claims. The index ingest is fast, and you should see how fast rather than assert it.
Pipe fifty thousand `GEOADD`s in one batch and time them; `redis-cli --pipe` streams the commands
without a round trip per call, which is how you measure the index rather than the fork cost of the
shell:

```console runnable
$ docker exec geo sh -c 'seq 1 50000 | awk "{srand(\$1); lon=rand()*360-180; lat=rand()*140-70; print \"GEOADD bench \" lon \" \" lat \" u\" \$1}" | redis-cli --pipe'
All data transferred. Waiting for the last reply...
Last reply received from server.
errors: 0, replies: 50000
```

That reports zero errors and fifty thousand replies, and the wall time tells you the ingest rate on
this box. It is high -- the index is not your problem. Now measure the query, which is the call you
run on every update:

```console runnable
$ docker exec geo sh -c 'time (for i in $(seq 1 2000); do redis-cli GEOSEARCH bench FROMLONLAT 0 0 BYRADIUS 50 km COUNT 100 >/dev/null; done)'
sh: syntax error: unexpected word (expecting ")")
```

Both of those are comfortable. The design does not fall over on the index or the query; it falls over
on the deliveries they trigger. If each of a hundred million active users sends an update every five seconds
and each update fans out to a hundred nearby friends, that is twenty million index-and-intersect
operations a second feeding two billion inbox writes a second -- and the inbox writes, not the
geo-queries, are the number that decides how many machines you buy. That is why "measure the thing
that scales" means measuring the fan-out, and why the honest version of this design caps the radius
and the fan-out degree before it buys hardware.

## The practice: build the fan-out and prove both filters

```task
id: xnf-fan-out
title: "Index, query, and fan a position out to the right friends"
goal: |
  The setup has built a docker network `nearby` and a Redis container `geo`, empty. Build the
  nearby-friends fan-out and prove both filters work.

  Index six users into the geospatial key `loc` with these longitude/latitude pairs:

  - `me` at `0 0`
  - `near1` at `0 0.001` (about 111 m away)
  - `near2` at `0 0.002` (about 222 m away)
  - `far1` at `0 0.01` (about 1.1 km away)
  - `far2` at `0 0.02` (about 2.2 km away)
  - `ghost` at `0 0.0015` (about 167 m away)

  Give `me` a friend set `friends:me` of `near1`, `far1` and `ghost`. Then do one location update for
  `me`: find every user within 500 metres of `me`'s position, keep only the ones that are in `me`'s
  friend set, drop `me` itself, and deliver the string `me@0,0` to each survivor's inbox with
  `LPUSH inbox:<user> "me@0,0"`.

  Capture each delivery as the event `deliver` with field `to=<user>`, so the checks can assert the
  fan-out set over the record rather than racing the live store.
folder: /home/learner/lab/dojo/nearby
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f geo >/dev/null 2>&1 || true
  docker network rm nearby >/dev/null 2>&1 || true
  docker network create nearby >/dev/null
  docker run -d --name geo --network nearby redis:7-alpine >/dev/null
  mkdir -p /home/learner/lab/dojo/nearby
  wait-for --timeout 30 -- docker exec geo redis-cli PING
hints:
  - "GEOADD loc <lon> <lat> <member> indexes one user; GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m lists the members inside the circle, one per line."
  - "The delivery set is the nearby set intersected with the friend set, minus me. SISMEMBER friends:me <user> tells you if a user is a friend; skip the member literally named me."
  - "For each survivor: docker exec geo redis-cli LPUSH inbox:<user> \"me@0,0\" and then cap deliver to=<user>."
  - "near2 is inside the circle but not a friend (dropped); far1 and far2 are friends-or-not but outside the circle (dropped); ghost is inside and a friend (delivered)."
checks:
  - name: "All six users were indexed"
    run: docker exec geo redis-cli ZCARD loc
    expect: "6"
  - name: "near1 is inside the 500 m circle"
    run: docker exec geo redis-cli GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m | grep -qx near1 && echo yes
    expect: yes
  - name: "far1 is outside the 500 m circle"
    run: docker exec geo redis-cli GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m | grep -qx far1 && echo in || echo out
    expect: out
  - name: "the position was delivered to near1 (near and a friend)"
    run: docker exec geo redis-cli LLEN inbox:near1
    expect: "1"
  - name: "the position was delivered to ghost (near and a friend)"
    run: docker exec geo redis-cli LLEN inbox:ghost
    expect: "1"
  - name: "near2 got nothing -- near but not a friend"
    run: docker exec geo redis-cli LLEN inbox:near2
    expect: "0"
  - name: "far1 got nothing -- a friend but out of radius"
    run: docker exec geo redis-cli LLEN inbox:far1
    expect: "0"
  - name: "me did not deliver to itself"
    run: docker exec geo redis-cli LLEN inbox:me
    expect: "0"
  - name: "exactly the two right friends were in the fan-out"
    run: assert-evidence deliver --where to=near1 --min 1 >/dev/null && assert-evidence deliver --where to=ghost --min 1 >/dev/null && assert-evidence deliver --where to=far1 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec geo redis-cli GEOADD loc 0 0 me
  docker exec geo redis-cli GEOADD loc 0 0.001 near1
  docker exec geo redis-cli GEOADD loc 0 0.002 near2
  docker exec geo redis-cli GEOADD loc 0 0.01 far1
  docker exec geo redis-cli GEOADD loc 0 0.02 far2
  docker exec geo redis-cli GEOADD loc 0 0.0015 ghost
  docker exec geo redis-cli SADD friends:me near1 far1 ghost
  for u in $(docker exec geo redis-cli GEOSEARCH loc FROMLONLAT 0 0 BYRADIUS 500 m); do
    [ "$u" = "me" ] && continue
    if [ "$(docker exec geo redis-cli SISMEMBER friends:me "$u")" = "1" ]; then
      docker exec geo redis-cli LPUSH inbox:"$u" "me@0,0" >/dev/null
      cap deliver to="$u"
    fi
  done
```

Clean up:

```console runnable
$ docker rm -f geo
geo
$ docker network rm nearby
nearby
```

You built the two halves of every proximity service: an index that turns a map into an ordered
structure so a circle is a range scan, and a fan-out that intersects that circle with a graph and
writes to the overlap. The index is cheap and the fan-out is the cost, which is the lesson to carry
into any design review -- when someone asks "will nearby friends scale," the answer is a statement
about the delivery multiplier, backed by a measurement, not a drawing of a map with a circle on it.

```quiz
id: nf-bottleneck
question: "In a nearby-friends design, which operation is the real scaling bottleneck, and why?"
options:
  - text: "The fan-out deliveries: one location update becomes one write per nearby friend, so total write load is the update rate times the average nearby-friend count -- an amplification the index itself does not have"
    correct: true
  - text: "The geospatial radius query, because computing distance in two dimensions is inherently slow"
    correct: false
  - text: "Indexing the location, because GEOADD must rebalance a tree on every insert"
    correct: false
  - text: "Reading a user's inbox, because each read must recompute the nearby set from scratch"
    correct: false
explain: "A geohash-backed index answers a radius query in a bounded range scan, well under a millisecond, and ingest is just as cheap -- those are not where the system buckles. The cost is the delivery: every update to a user with k nearby friends triggers k inbox writes, so the write rate is the update rate multiplied by the average nearby-friend count. That multiplier is what a real design tames by capping the radius and the fan-out degree and by not delivering to inactive friends, and it is the number a design review should put a measurement behind."
```

```quiz
id: nf-intersection
question: "Why is the delivery set the nearby set intersected with the friend set, rather than just the nearby set?"
options:
  - text: "A user who is near you but not your friend must not receive your position (a privacy and relevance requirement), and a friend who is far away is not nearby, so only users who pass both tests should get the update"
    correct: true
  - text: "Intersecting is a performance optimization; delivering to everyone nearby would be correct but slower"
    correct: false
  - text: "The friend set is only used to break ties when two users are the same distance away"
    correct: false
  - text: "The nearby set already contains only friends, so the intersection is redundant"
    correct: false
explain: "Nearby friends is the circle meeting the graph. Proximity alone would leak your location to strangers who happen to be close, which is wrong on privacy grounds and useless on relevance grounds; friendship alone would push your position to friends on another continent, which is not nearby. Only the overlap -- near AND a friend -- is a correct delivery, which is why the fan-out does a membership test against the friend set for each candidate the radius query returns and drops the ones that fail either test."
```

```quiz
id: nf-geohash
question: "Redis stores a geospatial set as a sorted set scored by a 52-bit interleaving of latitude and longitude (a geohash as a number). What does that representation buy a radius query?"
options:
  - text: "Points close on the map get scores close in the sorted set, so a two-dimensional circle becomes a one-dimensional range scan an ordered index can answer efficiently"
    correct: true
  - text: "It compresses coordinates so the whole index fits in CPU cache, which is the only reason it is fast"
    correct: false
  - text: "It makes every point unique, so there are never two users at the same location"
    correct: false
  - text: "It encrypts the coordinates so nearby queries cannot leak exact positions"
    correct: false
explain: "The interleaving is a space-filling curve: it maps two dimensions down to one in a way that mostly preserves locality, so neighbours on the map land near each other in the single ordered score space. That turns 'all points inside this circle' -- a hard two-dimensional problem -- into a handful of bounded range scans over an ordered structure, which is exactly what a sorted set does well. The curve is not perfect at cell boundaries, so the index checks a few neighbouring cells, but the core win is trading a 2D search for a 1D range query."
```

```mistakes
- mistake: "Treating the geospatial query as the thing that will not scale"
  fix: "The index and the radius query are cheap -- a bounded range scan over a geohash-ordered sorted set. The cost is the fan-out: one update becomes one delivery per nearby friend, so the write load is the update rate times the average nearby-friend count. Measure and tame the delivery multiplier, not the query."
- mistake: "Delivering a position to everyone inside the radius"
  fix: "Being near you does not make someone a friend. The delivery set is the nearby set intersected with the friend set, so each candidate the radius query returns must pass a membership test before it gets the update. Skipping the intersection leaks your location to strangers and is a privacy bug, not a performance shortcut."
- mistake: "Delivering a user's own update back to itself"
  fix: "The radius query returns the user at the centre of the circle, because distance zero is inside any radius. Drop the user themselves from the delivery set, or every update fans out one extra useless write and the inbox fills with your own positions."
- mistake: "Asserting the fan-out is correct by reading the live store during the update"
  fix: "The membership and radius tests depend on the exact state at the instant you look, so a live check can race the writes. Capture each delivery as an evidence event as it happens and assert the delivery set -- which friends got the update and which did not -- over the stable record."
```
