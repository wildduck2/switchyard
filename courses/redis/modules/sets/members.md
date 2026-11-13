---
id: members
title: Members
summary: "A set holds unique strings with no order. Add and remove with SADD and SREM, test one or many with SISMEMBER and SMISMEMBER, count with SCARD, read all with SMEMBERS, and move a member atomically with SMOVE. Use sets for tags, unique visitors and anything you ask 'is it in?' about."
minutes: 30
objectives:
  - Add and remove members with `SADD` and `SREM`, and read their replies
  - Test membership with `SISMEMBER` and `SMISMEMBER`, in O(1)
  - Count with `SCARD` and read every member with `SMEMBERS`, and say when not to
  - Move a member between sets atomically with `SMOVE`
  - Use sets for tags, unique items and relations
sources:
  - title: "Redis sets"
    url: https://redis.io/docs/latest/develop/data-types/sets/
  - title: "SMISMEMBER"
    url: https://redis.io/docs/latest/commands/smismember/
  - title: "SMOVE"
    url: https://redis.io/docs/latest/commands/smove/
---

## Unique, unordered

A set is a collection of unique strings. Adding a member twice keeps one copy, and there is no order: `SMEMBERS` returns them in whatever order the set keeps internally. The docs' [sets page](https://redis.io/docs/latest/develop/data-types/sets/) lists the jobs sets do well: tracking unique items, representing relations such as "users who like this", and set operations such as intersection.

```console runnable
$ redis-cli SADD tags:post:1 redis databases caching
(integer) 3

$ redis-cli SADD tags:post:1 redis nosql
(integer) 1

$ redis-cli SMEMBERS tags:post:1
1) "redis"
2) "databases"
3) "caching"
4) "nosql"

$ redis-cli SCARD tags:post:1
(integer) 4
```

`SADD` returns how many members were **added**: the second call added only `nosql`, because `redis` was already there. `SCARD` counts the members in O(1).

## Testing membership

```console runnable
$ redis-cli SISMEMBER tags:post:1 caching
(integer) 1

$ redis-cli SISMEMBER tags:post:1 java
(integer) 0

$ redis-cli SMISMEMBER tags:post:1 redis java nosql
1) (integer) 1
2) (integer) 0
3) (integer) 1
```

`SISMEMBER` answers 1 or 0 for one member, and `SMISMEMBER` (6.2) answers for several in one call, in order. Both are O(1) per member, however big the set: that is the reason to use a set.

## SREM and SMOVE

```console runnable
$ redis-cli SREM tags:post:1 nosql java
(integer) 1

$ redis-cli SADD online user:1 user:2
(integer) 2

$ redis-cli SMOVE online away user:2
(integer) 1

$ redis-cli SMOVE online away user:9
(integer) 0

$ redis-cli SMEMBERS away
1) "user:2"
```

`SREM` returns how many it removed. `SMOVE src dst member` moves a member atomically, returning 1, or 0 if it was not in the source: at no moment is it in both sets or neither. When the last member is removed, the key is deleted.

## SMEMBERS and big sets

`SMEMBERS` returns every member, O(N). A set of a few hundred tags is fine; a set of every user who ever visited is not: it blocks the server and floods the network. Iterate a big set with `SSCAN`, or ask only what you need with `SISMEMBER` and `SCARD`.

```console runnable
$ for i in $(seq 1 1000); do echo "SADD visitors visitor:$i"; done | redis-cli --pipe > /dev/null

$ redis-cli SCARD visitors
(integer) 1000

$ redis-cli SSCAN visitors 0 MATCH 'visitor:99?' COUNT 1000
1) "0"
2)  1) "visitor:994"
    2) "visitor:990"
    3) "visitor:999"
    4) "visitor:992"
    5) "visitor:993"
    6) "visitor:998"
    7) "visitor:995"
    8) "visitor:991"
    9) "visitor:996"
   10) "visitor:997"
```

## Patterns

- **Tags**: a set of tags per item, and a set of items per tag, so both "tags of this post" and "posts with this tag" are one read.
- **Unique visitors**: `SADD visitors:2026-11-13 user:42` on each visit; `SCARD` is the day's unique count. At millions per day, HyperLogLog does the same in 12 KB with a small error.
- **Relations**: `followers:42` and `following:42`, with the set algebra of the next lesson to find mutual follows.
- **Locks on names**: `SADD taken:usernames alice` returns 0 if someone has it.

```mistakes
- **Expecting sets to keep insertion order.** They have none. Use a list or a sorted set for order.
- **Reading `SADD`'s reply as the set size.** It counts members added by this call.
- **Calling `SMEMBERS` on a set that grows without bound.** Use `SSCAN` or `SCARD`.
- **Removing from one set and adding to another in two commands.** A crash between them loses the member. Use `SMOVE`.
```

## Practice

```quiz
id: sm-sadd-reply
question: s holds a and b. What does SADD s b c d return?
options:
  - '4'
  - text: '2'
    correct: true
  - '3'
  - OK
explain: Only c and d were added; b was already a member.
```

```quiz
id: sm-why
question: Why check "has this user voted?" with SISMEMBER rather than LPOS on a list?
options:
  - LPOS does not exist
  - text: SISMEMBER is O(1); LPOS walks the list, O(N)
    correct: true
  - Lists cannot hold user IDs
  - They cost the same
explain: Membership tests are what sets are for.
```

```task
id: sm-voters
title: One vote each
goal: |
  `poll:7:voters` records who voted. Record votes from `user:1`, `user:2` and `user:1` again, then write whether `user:2` and `user:3` have voted, as `1` or `0` on two lines, to `~/lab/voted.txt`, using one command for both checks.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL poll:7:voters >/dev/null
hints:
  - '`SADD` keeps one copy of each member.'
  - '`SMISMEMBER poll:7:voters user:2 user:3`'
checks:
  - name: two distinct voters
    run: redis-cli --raw SCARD poll:7:voters
    expect: "2"
  - name: voted.txt says 1 then 0
    run: cat /home/learner/lab/voted.txt
    expect: |
      1
      0
solution: |
  redis-cli SADD poll:7:voters user:1 user:2 user:1
  redis-cli --raw SMISMEMBER poll:7:voters user:2 user:3 > ~/lab/voted.txt
```

```task
id: sm-move
title: Change of status
goal: |
  `status:online` and `status:away` are sets of users. Move `user:5` from online to away atomically.
setup: |
  redis-cli DEL status:online status:away >/dev/null
  redis-cli SADD status:online user:4 user:5 >/dev/null
hints:
  - '`SMOVE status:online status:away user:5`'
checks:
  - name: user:5 is away and not online
    run: redis-cli --raw SISMEMBER status:away user:5; redis-cli --raw SISMEMBER status:online user:5
    expect: |
      1
      0
solution: |
  redis-cli SMOVE status:online status:away user:5
```
