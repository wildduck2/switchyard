---
id: adding-places
title: Adding places
summary: "A geospatial index stores places by longitude and latitude in a sorted set. Add them with GEOADD and its NX, XX and CH options, learn the coordinate limits and the longitude-first order, and see that a geo key is an ordinary sorted set underneath."
minutes: 25
objectives:
  - Add places with `GEOADD`, longitude before latitude
  - Control updates with `NX`, `XX` and `CH`
  - State the coordinate limits and what happens outside them
  - Show that a geo index is a sorted set, and use sorted-set commands on it
sources:
  - title: "Redis geospatial"
    url: https://redis.io/docs/latest/develop/data-types/geospatial/
  - title: "GEOADD"
    url: https://redis.io/docs/latest/commands/geoadd/
---

## Longitude, then latitude

`GEOADD key longitude latitude member` stores a place. The order is **longitude first**, x before y, which is the opposite of how most maps write it:

```console runnable
$ redis-cli GEOADD shops -9.1427 38.7369 alfama -9.1497 38.7115 belem-corner
(integer) 2

$ redis-cli GEOADD shops 38.72 -9.14 wrong-way-round
(integer) 1
```

The second call put latitude first: -9.14 as a latitude is in the southern hemisphere, and Redis accepted it, so a swapped pair is not an error, it is a place in the wrong ocean. Lisbon is at longitude -9.14, latitude 38.72.

The lab's `geo:cities` holds 52 cities:

```console runnable
$ redis-cli ZCARD geo:cities
(integer) 52

$ redis-cli GEOPOS geo:cities Lisbon Tokyo
1) 1) "-9.139302670955658"
   2) "38.72230020357074"
2) 1) "139.6502986550331"
   2) "35.67619905033516"
```

## The limits

Longitudes go from -180 to 180 and latitudes from -85.05112878 to 85.05112878. The latitude limit comes from the Web Mercator projection the encoding uses: the poles themselves cannot be stored.

```console runnable
$ redis-cli GEOADD shops 0 89 north-pole
(error) ERR invalid longitude,latitude pair 0.000000,89.000000
```

## NX, XX, CH

`GEOADD` takes the same options as `ZADD`: `NX` adds only new members, `XX` updates only existing ones, and `CH` counts changed members as well as added ones:

```console runnable
$ redis-cli GEOADD shops NX -9.1500 38.7000 alfama
(integer) 0

$ redis-cli GEOADD shops XX CH -9.1430 38.7370 alfama
(integer) 1
```

`NX` refused to move `alfama`; `XX CH` moved it and counted the change.

## A sorted set underneath

A geo index is a sorted set whose scores are 52-bit **geohashes**: the longitude and latitude interleaved bit by bit into one number, so places near each other usually have close scores:

```console runnable
$ redis-cli TYPE shops
zset

$ redis-cli ZSCORE shops alfama
"1966354939327794"

$ redis-cli ZREM shops wrong-way-round
(integer) 1

$ redis-cli ZCARD shops
(integer) 2
```

There is no `GEODEL`: `ZREM` removes a place, `ZCARD` counts them, and `ZRANGE` lists them. The last lesson of this module takes the geohash apart.

```mistakes
- **Writing latitude first.** GEOADD takes longitude, then latitude; a swapped pair is a valid place somewhere else.
- **Storing places at the poles.** Latitudes past about 85.05 are refused.
- **Looking for GEODEL.** Use ZREM.
```

## Practice

```quiz
id: geo-order
question: Which GEOADD stores Paris (latitude 48.86, longitude 2.35)?
options:
  - GEOADD m 48.86 2.35 paris
  - text: GEOADD m 2.35 48.86 paris
    correct: true
  - GEOADD m paris 48.86 2.35
  - GEOADD m paris 2.35 48.86
explain: Longitude first, then latitude, then the member.
```

```quiz
id: geo-type
question: How do you remove a place from a geo index?
options:
  - GEODEL
  - text: ZREM
    correct: true
  - DEL
  - GEOREMOVE
explain: The index is a sorted set.
```

```task
id: geo-add
title: Two offices
goal: |
  Add `porto` at longitude -8.6110, latitude 41.1496 and `faro` at longitude -7.9304, latitude 37.0194 to the geo index `offices`, in one command.
setup: |
  redis-cli DEL offices >/dev/null
hints:
  - '`GEOADD offices -8.6110 41.1496 porto -7.9304 37.0194 faro`'
checks:
  - name: offices has two members
    run: redis-cli --raw ZCARD offices
    expect: "2"
  - name: porto is near the given position
    run: redis-cli --raw GEOPOS offices porto | awk '{printf "%.3f\n", $1}'
    expect: |
      -8.611
      41.150
solution: |
  redis-cli GEOADD offices -8.6110 41.1496 porto -7.9304 37.0194 faro
```
