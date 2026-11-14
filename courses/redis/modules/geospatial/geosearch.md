---
id: geosearch
title: GEOSEARCH
summary: "Find places near a member or a point, within a radius or a box, nearest first, with their distances, coordinates and hashes, and store the result with GEOSEARCHSTORE. Meet the deprecated GEORADIUS family it replaced."
minutes: 35
objectives:
  - Search around a member with `FROMMEMBER` or a point with `FROMLONLAT`
  - Search a circle with `BYRADIUS` or a rectangle with `BYBOX`
  - Order with `ASC` and `DESC`, limit with `COUNT` and `ANY`, and add `WITHDIST`, `WITHCOORD` and `WITHHASH`
  - Store results with `GEOSEARCHSTORE`, with `STOREDIST`
  - Map `GEORADIUS`, `GEORADIUSBYMEMBER` and their `_RO` forms to `GEOSEARCH`
sources:
  - title: "GEOSEARCH"
    url: https://redis.io/docs/latest/commands/geosearch/
  - title: "GEOSEARCHSTORE"
    url: https://redis.io/docs/latest/commands/geosearchstore/
  - title: "GEORADIUS"
    url: https://redis.io/docs/latest/commands/georadius/
---

## Around a member, within a radius

`GEOSEARCH key FROMMEMBER m BYRADIUS r unit` returns the places within `r` of member `m`:

```console runnable
$ redis-cli GEOSEARCH geo:cities FROMMEMBER Paris BYRADIUS 1000 km ASC
1) "Paris"
2) "London"
3) "Amsterdam"
4) "Dublin"
5) "Berlin"
6) "Prague"

$ redis-cli GEOSEARCH geo:cities FROMMEMBER Paris BYRADIUS 1000 km ASC COUNT 3 WITHDIST
1) 1) "Paris"
   2) "0.0000"
2) 1) "London"
   2) "343.6268"
3) 1) "Amsterdam"
   2) "429.9827"
```

`ASC` orders nearest first and `DESC` farthest first; without either the order is unspecified. `COUNT n` keeps the first n, and `WITHDIST` adds each distance in the search's unit. Paris itself is in the result, at distance 0.

## Around a point, in a box

`FROMLONLAT lon lat` searches around coordinates, such as a user's phone position, and `BYBOX width height unit` searches a rectangle centred on the point, which matches a map view:

```console runnable
$ redis-cli GEOSEARCH geo:cities FROMLONLAT 10 50 BYBOX 1500 1000 km ASC WITHCOORD
1) 1) "Prague"
   2) 1) "14.437797367572784"
      2) "50.075498776173376"
2) 1) "Berlin"
   2) 1) "13.405002057552338"
      2) "52.51999907056681"
3) 1) "Amsterdam"
   2) 1) "4.904100000858307"
      2) "52.367598960861564"
4) 1) "Vienna"
   2) 1) "16.373799741268158"
      2) "48.20820011474228"
5) 1) "Paris"
   2) 1) "2.35219806432724"
      2) "48.8565995303493"
6) 1) "London"
   2) 1) "-0.12760072946548462"
      2) "51.50720053692975"
7) 1) "Warsaw"
   2) 1) "21.01219743490219"
      2) "52.229699990908884"

$ redis-cli GEOSEARCH geo:cities FROMLONLAT 139.7 35.7 BYRADIUS 500 km WITHDIST WITHHASH
1) 1) "Osaka"
   2) "397.5750"
   3) (integer) 4170458239250719
2) 1) "Tokyo"
   2) "5.2123"
   3) (integer) 4171230808121277
```

`WITHCOORD` adds each place's coordinates and `WITHHASH` its 52-bit geohash score.

## COUNT ANY

`COUNT n ANY` returns as soon as it has found n matches, instead of finding all of them and sorting. On a large index it is much faster, and the results are n matches, not the n nearest:

```console runnable
$ redis-cli GEOSEARCH geo:cities FROMMEMBER London BYRADIUS 2000 km COUNT 2 ANY
1) "London"
2) "Dublin"
```

## GEOSEARCHSTORE

`GEOSEARCHSTORE dest src ...` stores the result as a geo index; with `STOREDIST` it stores each member with its distance as the score instead, which makes a sorted set of "how far from here". Paris's own distance is stored as a tiny float rather than exactly 0, a rounding leftover of the haversine formula:

```console runnable
$ redis-cli GEOSEARCHSTORE near:paris geo:cities FROMMEMBER Paris BYRADIUS 600 km
(integer) 3

$ redis-cli GEOSEARCHSTORE near:paris:dist geo:cities FROMMEMBER Paris BYRADIUS 600 km STOREDIST
(integer) 3

$ redis-cli ZRANGE near:paris:dist 0 -1 WITHSCORES
1) "Paris"
2) "1.2916803633221381e-14"
3) "London"
4) "343.6268433919306"
5) "Amsterdam"
6) "429.98267480351615"
```

## The older commands

Before 6.2, radius searches had four commands, all deprecated now:

- `GEORADIUS key lon lat r unit` is `GEOSEARCH key FROMLONLAT lon lat BYRADIUS r unit`.
- `GEORADIUSBYMEMBER key m r unit` is `GEOSEARCH key FROMMEMBER m BYRADIUS r unit`.
- `GEORADIUS_RO` and `GEORADIUSBYMEMBER_RO` are their read-only forms, for replicas, because the originals take a `STORE` option and are flagged as writes.

```console runnable
$ redis-cli GEORADIUSBYMEMBER geo:cities Madrid 700 km ASC
1) "Madrid"
2) "Lisbon"

$ redis-cli GEORADIUS_RO geo:cities -3.7 40.4 700 km ASC COUNT 1
1) "Madrid"
```

`GEOSEARCH` is read-only, so it runs on replicas as it is.

## Cost

A search is O(N + log M): M is the index size, N the members in the area searched. Redis computes the geohash cells that cover the circle or box and reads each cell's range from the sorted set, then filters the exact shape. Big radii over dense indexes read many members; keep them proportional to what you need.

```mistakes
- **Expecting nearest-first without ASC.** The order is unspecified otherwise.
- **Expecting COUNT n ANY to be the n nearest.** It is the first n found.
- **Using GEORADIUS on a replica.** Use GEOSEARCH or the _RO form.
- **Forgetting the searched member is in its own results.** It is at distance 0.
```

## Practice

```quiz
id: gs-box
question: Which search matches a rectangular map view?
options:
  - BYRADIUS
  - text: BYBOX
    correct: true
  - FROMMEMBER
  - COUNT ANY
explain: BYBOX takes a width and a height around the centre.
```

```quiz
id: gs-old
question: GEORADIUSBYMEMBER k m 50 km is the old form of which command?
options:
  - GEOSEARCH k FROMLONLAT m 50 km
  - text: GEOSEARCH k FROMMEMBER m BYRADIUS 50 km
    correct: true
  - GEODIST k m 50 km
  - GEOSEARCHSTORE k m 50 km
explain: The radius commands map to GEOSEARCH.
```

```task
id: gs-nearest
title: The three nearest
goal: |
  Write the three cities in `geo:cities` nearest to the point at longitude 2.17, latitude 41.39 (Barcelona), nearest first, within 2000 km, names only, to `~/lab/near.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - '`GEOSEARCH geo:cities FROMLONLAT 2.17 41.39 BYRADIUS 2000 km ASC COUNT 3`'
checks:
  - name: near.txt lists the three nearest
    run: test "$(cat /home/learner/lab/near.txt)" = "$(redis-cli --raw GEOSEARCH geo:cities FROMLONLAT 2.17 41.39 BYRADIUS 2000 km ASC COUNT 3)" && wc -l < /home/learner/lab/near.txt | tr -d ' '
    expect: "3"
solution: |
  redis-cli --raw GEOSEARCH geo:cities FROMLONLAT 2.17 41.39 BYRADIUS 2000 km ASC COUNT 3 > ~/lab/near.txt
```

```task
id: gs-store
title: Distances from a hub
goal: |
  Store in `hub:rome` every city in `geo:cities` within 1500 km of `Rome`, with its distance from Rome in kilometres as its score.
setup: |
  redis-cli DEL hub:rome >/dev/null
hints:
  - '`GEOSEARCHSTORE hub:rome geo:cities FROMMEMBER Rome BYRADIUS 1500 km STOREDIST`'
checks:
  - name: Rome is in it at about 0 and Vienna is under 1000
    run: 'r=$(redis-cli --raw ZSCORE hub:rome Rome); s=$(redis-cli --raw ZSCORE hub:rome Vienna); awk -v r="$r" -v s="$s" ''BEGIN { print (r != "" && r < 1) ? "centre" : "no centre"; print (s > 0 && s < 1000) ? "near" : "far" }'''
    expect: |
      centre
      near
solution: |
  redis-cli GEOSEARCHSTORE hub:rome geo:cities FROMMEMBER Rome BYRADIUS 1500 km STOREDIST
```
