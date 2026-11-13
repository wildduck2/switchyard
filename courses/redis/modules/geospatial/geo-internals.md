---
id: geo-internals
title: How geo indexes work
summary: "Take a geohash score apart: 26 bits of longitude and 26 of latitude, interleaved, so a range of scores is a rectangle on the map. See why searches read several cells, what precision 52 bits gives, and when to use the query engine's GEO and GEOSHAPE fields instead."
minutes: 25
objectives:
  - Explain how a 52-bit geohash interleaves longitude and latitude bits
  - Say why nearby places usually, but not always, have close scores
  - Explain how a radius search reads neighbouring cells
  - Say what precision the score gives, and when the query engine's geo fields fit better
sources:
  - title: "Redis geospatial"
    url: https://redis.io/docs/latest/develop/data-types/geospatial/
---

## Interleaved bits

A place's score is a geohash of 52 bits. Longitude is scaled to 26 bits and latitude to 26 bits, and the two are **interleaved**: bit 1 from longitude, bit 2 from latitude, and so on. Each pair of bits halves the area twice, so the first bits pick a quarter of the world, the next a quarter of that, and the 52 bits pick a cell about 0.6 m across.

```console runnable
$ redis-cli GEOADD g 0 0 origin 0.0001 0 east 0 0.0001 north 179 0 farside
(integer) 4

$ redis-cli ZRANGE g 0 -1 WITHSCORES
1) "origin"
2) "3377699720527872"
3) "east"
4) "3377699720528392"
5) "north"
6) "3377699720528917"
7) "farside"
8) "4128262572384776"
```

The three places near (0, 0) have scores close together; `farside` is far away in score too. Because a prefix of the bits is a cell, a range of scores is a cell, and the sorted set can answer "what is in this cell" with one `ZRANGE BYSCORE`.

## Why searches read several cells

Two places can be a metre apart on either side of a cell boundary and have very different scores, because the boundary splits them at a high bit. So a search does not take one cell: it picks a cell size that covers the radius, takes the cell containing the centre and its eight neighbours, reads each one's score range, and filters the members by exact distance. That is the O(N + log M) cost: nine range lookups, then the members found.

## Precision and limits

52 bits give about 0.6 m at the equator, more than enough for "nearby". The positions read back with `GEOPOS` are the cell's centre, which is why they move in the last digits. The Web Mercator latitude limit, about 85.05 degrees, comes from the projection the hash assumes.

## When to use the query engine instead

A geo sorted set does one thing: distance and box queries on points, with nothing else attached. When places carry attributes you also filter on (open now, rating above 4, category is pharmacy), store them as hashes or JSON and index them with the query engine's `GEO` field, which combines geo filters with every other kind of filter in one query, and `GEOSHAPE` for polygons. The search modules cover both.

```mistakes
- **Expecting places a metre apart to have close scores.** Across a cell boundary they can be far apart; that is why searches read neighbours.
- **Using a geo set when you also filter by attributes.** Use the query engine's GEO field.
- **Expecting polygon searches from GEOSEARCH.** It does circles and boxes; GEOSHAPE in the query engine does polygons.
```

## Practice

```quiz
id: gi-interleave
question: How are longitude and latitude combined into the score?
options:
  - Longitude times latitude
  - text: Their bits are interleaved into one 52-bit number
    correct: true
  - Latitude in the high 32 bits, longitude in the low 32
  - A hash of the member name
explain: Interleaving makes a score prefix a cell on the map.
```

```quiz
id: gi-neighbours
question: Why does a radius search read the centre cell and its neighbours?
options:
  - For redundancy
  - text: Nearby places across a cell boundary can have very different scores
    correct: true
  - To sort by distance
  - Neighbours hold replicas
explain: Reading only one cell would miss them.
```

```task
id: gi-score
title: A score near zero
goal: |
  Add `zero` at longitude 0, latitude 0 and `tokyo` at longitude 139.69, latitude 35.69 to `gi`, and write the member with the lower score to `~/lab/lower.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL gi >/dev/null
hints:
  - '`ZRANGE gi 0 0` returns the member with the lowest score.'
checks:
  - name: lower.txt names the lower score
    run: test "$(cat /home/learner/lab/lower.txt)" = "$(redis-cli --raw ZRANGE gi 0 0)" && redis-cli --raw ZCARD gi
    expect: "2"
solution: |
  redis-cli GEOADD gi 0 0 zero 139.69 35.69 tokyo
  redis-cli --raw ZRANGE gi 0 0 > ~/lab/lower.txt
```
