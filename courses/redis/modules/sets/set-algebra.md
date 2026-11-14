---
id: set-algebra
title: Set algebra
summary: "Combine sets on the server: SINTER, SUNION and SDIFF return the result, their STORE forms save it, and SINTERCARD, SUNIONCARD and SDIFFCARD (8.10) return only its size, with a LIMIT to stop early. Find mutual friends, products in every category asked, and who has not done something yet, with their costs."
minutes: 35
objectives:
  - Intersect, unite and subtract sets with `SINTER`, `SUNION` and `SDIFF`
  - Save a result with `SINTERSTORE`, `SUNIONSTORE` and `SDIFFSTORE`
  - Count a result without building it with `SINTERCARD`, `SUNIONCARD` and `SDIFFCARD`, and stop early with `LIMIT`
  - Say what each operation costs, and why `SDIFF`'s order matters
  - Build "mutual friends", "has every tag" and "not yet" queries
sources:
  - title: "Redis sets: set operations"
    url: https://redis.io/docs/latest/develop/data-types/sets/
  - title: "SINTERCARD"
    url: https://redis.io/docs/latest/commands/sintercard/
  - title: "SUNIONCARD"
    url: https://redis.io/docs/latest/commands/sunioncard/
  - title: "SDIFFCARD"
    url: https://redis.io/docs/latest/commands/sdiffcard/
---

## Three operations

```console runnable
$ redis-cli SADD friends:ana ben carl dina
(integer) 3

$ redis-cli SADD friends:ben ana carl dina eve
(integer) 4

$ redis-cli SINTER friends:ana friends:ben
1) "carl"
2) "dina"

$ redis-cli SUNION friends:ana friends:ben
1) "dina"
2) "carl"
3) "ben"
4) "eve"
5) "ana"

$ redis-cli SDIFF friends:ana friends:ben
1) "ben"

$ redis-cli SDIFF friends:ben friends:ana
1) "eve"
2) "ana"
```

- **`SINTER`**: members in **every** set. Ana and Ben's mutual friends are carl and dina.
- **`SUNION`**: members in **any** set.
- **`SDIFF first rest...`**: members of the **first** set that are in none of the others. Order matters: Ana's friends who are not Ben's is `ben` himself, and Ben's who are not Ana's are `ana` and `eve`.

All take any number of keys. A missing key is an empty set, so `SINTER` with a missing key is always empty.

## Saving the result

The `STORE` forms write the result to a destination key and return its size, overwriting what was there:

```console runnable
$ redis-cli SINTERSTORE mutual:ana:ben friends:ana friends:ben
(integer) 2

$ redis-cli SMEMBERS mutual:ana:ben
1) "carl"
2) "dina"

$ redis-cli SDIFFSTORE empty friends:ana friends:ana
(integer) 0

$ redis-cli EXISTS empty
(integer) 0
```

An empty result deletes the destination, as the last `SDIFFSTORE` did. A stored result is a snapshot: it does not follow later changes to its sources.

## Counting without building

Often only the size matters: "how many friends in common?". `SINTERCARD` (7.0) returns it without sending the members, and `SUNIONCARD` and `SDIFFCARD` (8.10) do the same for the other two operations. They take the number of keys first, and a `LIMIT` to stop counting early:

```console runnable
$ redis-cli SINTERCARD 2 friends:ana friends:ben
(integer) 2

$ redis-cli SUNIONCARD 2 friends:ana friends:ben
(integer) 5

$ redis-cli SDIFFCARD 2 friends:ben friends:ana
(integer) 2

$ redis-cli SINTERCARD 2 friends:ana friends:ben LIMIT 1
(integer) 1
```

`LIMIT 1` answers "is there at least one in common?" and stops at the first match, which on large sets is much cheaper than counting them all.

## Costs

- **`SINTER`** is O(N*M) in the worst case, where N is the size of the **smallest** set and M the number of sets: Redis walks the smallest set and tests each member against the others. Intersecting a 10-member set with a million-member one is cheap.
- **`SUNION`** and **`SDIFF`** are O(N) in the total size of all the sets.

On large sets these are long commands on the server's one thread. Keep the sets you combine small, or store results and refresh them on a schedule.

## Queries built from them

```console runnable
$ redis-cli SADD tag:waterproof product:1 product:2 product:5
(integer) 3

$ redis-cli SADD tag:lightweight product:2 product:5 product:9
(integer) 3

$ redis-cli SADD tag:sale product:5 product:9
(integer) 2

$ redis-cli SINTER tag:waterproof tag:lightweight tag:sale
1) "product:5"

$ redis-cli SADD users:all u1 u2 u3 u4
(integer) 4

$ redis-cli SADD users:confirmed u2 u4
(integer) 2

$ redis-cli SDIFF users:all users:confirmed
1) "u3"
2) "u1"
```

Products with every tag asked for is an intersection of tag sets. Users who have not confirmed their email is a difference. These replace whole classes of SQL `JOIN` and `NOT IN` queries, as long as the sets fit comfortably in memory.

```mistakes
- **Forgetting that `SDIFF` is not symmetric.** It returns members of the first set only.
- **Expecting a stored result to stay current.** It is a copy at that moment.
- **Fetching an intersection only to count it.** Use `SINTERCARD`, with `LIMIT` if a yes or no is enough.
- **Intersecting huge sets on a busy server.** The cost is set by the smallest set; keep it small, or precompute.
```

## Practice

```quiz
id: sa-sdiff-order
question: a is {1,2,3} and b is {2,3,4}. What does SDIFF b a return?
options:
  - '{1}'
  - text: '{4}'
    correct: true
  - '{1, 4}'
  - '{2, 3}'
explain: Members of the first set not in the others.
```

```quiz
id: sa-limit
question: What is SINTERCARD 2 a b LIMIT 1 good for?
options:
  - Returning one common member
  - text: Answering whether a and b share any member, stopping at the first match
    correct: true
  - Limiting the size of the sets
  - Intersecting only the first member
explain: It counts up to 1 and stops.
```

```task
id: sa-mutual
title: Mutual follows
goal: |
  `follows:kim` and `follows:lee` are the users each one follows. Store the users both of them follow in `mutual:kim:lee`, and write how many users at least one of them follows to `~/lab/either.txt`, without building that union.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL follows:kim follows:lee mutual:kim:lee >/dev/null
  redis-cli SADD follows:kim u1 u2 u3 u4 >/dev/null
  redis-cli SADD follows:lee u3 u4 u5 >/dev/null
hints:
  - '`SINTERSTORE` stores the intersection.'
  - '`SUNIONCARD 2 follows:kim follows:lee` counts the union.'
checks:
  - name: mutual:kim:lee holds u3 and u4
    run: redis-cli --raw SMEMBERS mutual:kim:lee | sort
    expect: |
      u3
      u4
  - name: either.txt says 5
    run: cat /home/learner/lab/either.txt
    expect: "5"
solution: |
  redis-cli SINTERSTORE mutual:kim:lee follows:kim follows:lee
  redis-cli --raw SUNIONCARD 2 follows:kim follows:lee > ~/lab/either.txt
```

```task
id: sa-not-yet
title: Who has not finished?
goal: |
  `course:enrolled` holds every enrolled student and `course:done` those who finished. Store the students who have not finished in `course:pending`.
setup: |
  redis-cli DEL course:enrolled course:done course:pending >/dev/null
  redis-cli SADD course:enrolled s1 s2 s3 s4 s5 >/dev/null
  redis-cli SADD course:done s2 s5 >/dev/null
hints:
  - '`SDIFFSTORE course:pending course:enrolled course:done`'
checks:
  - name: course:pending holds s1, s3 and s4
    run: redis-cli --raw SMEMBERS course:pending | sort
    expect: |
      s1
      s3
      s4
solution: |
  redis-cli SDIFFSTORE course:pending course:enrolled course:done
```
