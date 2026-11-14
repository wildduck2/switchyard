---
id: distances-and-positions
title: Positions and distances
summary: "Read places back with GEOPOS, measure between two with GEODIST in metres, kilometres, miles or feet, and get a standard geohash string with GEOHASH. Learn the precision of a stored position and what the distance formula assumes."
minutes: 25
objectives:
  - Read positions with `GEOPOS`, and say why they differ slightly from what was stored
  - Measure distances with `GEODIST` in `m`, `km`, `mi` and `ft`
  - Get standard geohash strings with `GEOHASH`, and say what their prefixes mean
  - Say what the haversine formula assumes and how far off it can be
sources:
  - title: "GEOPOS"
    url: https://redis.io/docs/latest/commands/geopos/
  - title: "GEODIST"
    url: https://redis.io/docs/latest/commands/geodist/
  - title: "GEOHASH"
    url: https://redis.io/docs/latest/commands/geohash/
---

## GEOPOS

```console runnable
$ redis-cli GEOADD here -9.1393 38.7223 lisbon
(integer) 1

$ redis-cli GEOPOS here lisbon nowhere
1) 1) "-9.139302670955658"
   2) "38.72230020357074"
2) (nil)
```

The position comes back close to what was stored but not exact: a 52-bit geohash keeps about 0.6 metres of precision, so the last digits move. A missing member returns nil.

## GEODIST

`GEODIST key a b [m|km|mi|ft]` returns the distance between two members, in metres by default:

```console runnable
$ redis-cli GEODIST geo:cities Lisbon Madrid km
"502.5891"

$ redis-cli GEODIST geo:cities London Paris mi
"213.5204"

$ redis-cli GEODIST geo:cities Tokyo Osaka
"392551.7956"

$ redis-cli GEODIST geo:cities Lisbon Atlantis
(nil)
```

Lisbon to Madrid is about 503 km in a straight line. A missing member returns nil. The distance is great-circle distance by the **haversine** formula, which treats the Earth as a sphere; the real Earth is slightly flattened, so the answer can be off by up to about 0.5%. That is fine for "within 5 km" and wrong for surveying.

## GEOHASH

`GEOHASH` returns each place as an 11-character standard geohash string, the format other tools and sites understand:

```console runnable
$ redis-cli GEOHASH geo:cities Lisbon Madrid London Paris
1) "eycs210vwz0"
2) "ezjmgtwuzj0"
3) "gcpvj0e54w0"
4) "u09tvw0f640"
```

Places that share a prefix are near each other: each character narrows the area, from thousands of kilometres for one character to centimetres for eleven. Lisbon and Madrid share the prefix `e`. London (`gcp...`) and Paris (`u09...`) share nothing, though they are 344 km apart: a boundary between the top-level cells runs between them. That is the edge case of the prefix rule, and the reason Redis searches read neighbouring cells, not a single prefix.

```mistakes
- **Comparing GEOPOS with the stored coordinates exactly.** The geohash rounds to about 0.6 m.
- **Forgetting the unit.** GEODIST is in metres unless told otherwise.
- **Using geo distances where centimetres matter.** The haversine sphere can be off by about 0.5%.
```

## Practice

```quiz
id: geodist-unit
question: What unit does GEODIST use by default?
options:
  - km
  - text: metres
    correct: true
  - miles
  - degrees
explain: Pass km, mi or ft for others.
```

```task
id: geo-dist-task
title: How far?
goal: |
  Write the distance from `Berlin` to `Warsaw` in `geo:cities`, in kilometres, rounded to a whole number, to `~/lab/dist.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --raw GEODIST geo:cities Berlin Warsaw km`, then round with `printf "%.0f"`.'
checks:
  - name: dist.txt has the rounded distance
    run: test "$(cat /home/learner/lab/dist.txt)" = "$(printf '%.0f' $(redis-cli --raw GEODIST geo:cities Berlin Warsaw km))" && echo right
    expect: right
solution: |
  printf '%.0f\n' $(redis-cli --raw GEODIST geo:cities Berlin Warsaw km) > ~/lab/dist.txt
```
