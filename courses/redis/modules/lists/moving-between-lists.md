---
id: moving-between-lists
title: Moving between lists
summary: "Move elements atomically from one list to another: LMOVE for one, its deprecated ancestor RPOPLPUSH, LMOVEM (8.10) for many with COUNT or EXACTLY and OBO or BULK order, and LMPOP to pop from the first non-empty of several lists. Build the reliable-queue pattern and a rotation from them."
minutes: 35
objectives:
  - Move one element atomically with `LMOVE`, choosing both ends
  - Recognise `RPOPLPUSH` as `LMOVE ... RIGHT LEFT`
  - Move several with `LMOVEM`, with `COUNT` or `EXACTLY`, in `OBO` or `BULK` order
  - Pop several from the first non-empty list with `LMPOP`
  - Build a reliable queue with a processing list, and a circular rotation
sources:
  - title: "LMOVE"
    url: https://redis.io/docs/latest/commands/lmove/
  - title: "LMOVEM"
    url: https://redis.io/docs/latest/commands/lmovem/
  - title: "LMPOP"
    url: https://redis.io/docs/latest/commands/lmpop/
  - title: "RPOPLPUSH"
    url: https://redis.io/docs/latest/commands/rpoplpush/
---

## LMOVE

`LMOVE source destination LEFT|RIGHT LEFT|RIGHT` (6.2) pops an element from one end of `source` and pushes it onto one end of `destination`, in one atomic step, and returns it:

```console runnable
$ redis-cli RPUSH todo a b c
(integer) 3

$ redis-cli LMOVE todo done LEFT RIGHT
"a"

$ redis-cli LMOVE todo done LEFT RIGHT
"b"

$ redis-cli LRANGE todo 0 -1
1) "c"

$ redis-cli LRANGE done 0 -1
1) "a"
2) "b"
```

No client ever sees the element in neither list, or in both. On an empty source it returns nil and moves nothing.

`RPOPLPUSH source destination` is the old form of `LMOVE source destination RIGHT LEFT`, deprecated since 6.2. You will meet it in code written before then.

## A reliable queue

A worker that does `RPOP jobs` and then crashes loses the job. With `LMOVE`, the worker moves the job to its own **processing list** instead, works on it, and only then removes it with `LREM`:

```console runnable
$ redis-cli RPUSH jobs job:1 job:2
(integer) 2

$ redis-cli LMOVE jobs processing:w1 LEFT RIGHT
"job:1"

$ redis-cli LREM processing:w1 1 job:1
(integer) 1

$ redis-cli LRANGE processing:w1 0 -1
(empty array)
```

If the worker dies between the move and the `LREM`, the job is still in `processing:w1`, and a reaper can move it back to `jobs`. The queues module builds this out with timeouts; streams give the same guarantee with less code.

## A rotation

Moving from a list to itself rotates it, which suits round-robin over a fixed set:

```console runnable
$ redis-cli RPUSH servers s1 s2 s3
(integer) 3

$ redis-cli LMOVE servers servers LEFT RIGHT
"s1"

$ redis-cli LMOVE servers servers LEFT RIGHT
"s2"

$ redis-cli LRANGE servers 0 -1
1) "s3"
2) "s1"
3) "s2"
```

Each call returns the next server and puts it at the back.

## LMOVEM: many at once

`LMOVEM` (8.10) moves several elements in one command. It needs a quantity and an order:

- **`COUNT n`** moves up to n, as many as there are. **`EXACTLY n`** moves n or nothing, and returns nil when there are fewer.
- **`OBO`** moves them one by one, as n `LMOVE` calls would, and **`BULK`** moves them as a block, keeping their order.

```console runnable
$ redis-cli RPUSH src 1 2 3 4 5
(integer) 5

$ redis-cli LMOVEM src dst LEFT RIGHT COUNT 3 OBO
1) "1"
2) "2"
3) "3"

$ redis-cli LMOVEM src dst LEFT RIGHT EXACTLY 3 BULK
(nil)

$ redis-cli LRANGE src 0 -1
1) "4"
2) "5"
```

The first moved 1, 2 and 3. The second asked for exactly three when only two were left, so it moved nothing and returned nil. The difference between `OBO` and `BULK` shows when the elements land at the head of the destination:

```console runnable
$ redis-cli RPUSH a1 1 2 3
(integer) 3

$ redis-cli RPUSH a2 1 2 3
(integer) 3

$ redis-cli LMOVEM a1 b1 LEFT LEFT COUNT 3 OBO
1) "3"
2) "2"
3) "1"

$ redis-cli LMOVEM a2 b2 LEFT LEFT COUNT 3 BULK
1) "1"
2) "2"
3) "3"

$ redis-cli LRANGE b1 0 -1
1) "3"
2) "2"
3) "1"

$ redis-cli LRANGE b2 0 -1
1) "1"
2) "2"
3) "3"
```

One by one, each element is pushed in front of the last, so `b1` reads 3 2 1. As a block, `b2` keeps 1 2 3.

## LMPOP: the first non-empty list

`LMPOP numkeys key ... LEFT|RIGHT [COUNT n]` (7.0) pops from the **first** of several lists that is not empty, and says which one it was:

```console runnable
$ redis-cli RPUSH q:low l1 l2
(integer) 2

$ redis-cli RPUSH q:high h1
(integer) 1

$ redis-cli LMPOP 2 q:high q:low LEFT COUNT 5
1) "q:high"
2) 1) "h1"

$ redis-cli LMPOP 2 q:high q:low LEFT COUNT 5
1) "q:low"
2) 1) "l1"
   2) "l2"

$ redis-cli LMPOP 2 q:high q:low LEFT
(nil)
```

The reply is the list's name and the elements popped. Listing the lists by priority gives a priority queue: `q:high` is emptied before `q:low` is touched. When all are empty it returns nil.

```mistakes
- **Popping a job and then pushing it to a processing list in two commands.** A crash between them loses it. Use `LMOVE`.
- **Writing new code with `RPOPLPUSH`.** It is deprecated; `LMOVE` covers it and the other three end pairs.
- **Expecting `EXACTLY` to move what there is.** It moves n or nothing; `COUNT` moves up to n.
- **Forgetting that `LMOVEM`'s `OBO` reverses the order when pushing to the left.** Use `BULK` to keep it.
- **Forgetting `numkeys` in `LMPOP`.** It comes before the keys.
```

## Practice

```quiz
id: mbl-lmove-atomic
question: Why use LMOVE jobs processing LEFT RIGHT rather than LPOP jobs then RPUSH processing?
options:
  - It is faster
  - text: It moves the element in one atomic step, so a crash cannot lose it between two commands
    correct: true
  - LPOP is deprecated
  - RPUSH cannot push popped elements
explain: The element is always in one list or the other.
```

```quiz
id: mbl-exactly
question: src holds two elements. What does LMOVEM src dst LEFT RIGHT EXACTLY 3 BULK do?
options:
  - Moves both
  - text: Moves nothing and returns nil
    correct: true
  - Moves one
  - Fails with an error
explain: EXACTLY moves n or nothing, and returns nil when there are fewer; COUNT moves up to n.
```

```task
id: mbl-claim
title: Claim a job safely
goal: |
  Move the oldest job from the head of `jobs:email` to the tail of `jobs:email:working`, atomically, and save its name to `~/lab/claimed.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL jobs:email jobs:email:working >/dev/null
  redis-cli RPUSH jobs:email mail:1 mail:2 mail:3 >/dev/null
hints:
  - '`LMOVE jobs:email jobs:email:working LEFT RIGHT`'
checks:
  - name: claimed.txt names mail:1
    run: cat /home/learner/lab/claimed.txt
    expect: mail:1
  - name: mail:1 is in the working list and not in the queue
    run: redis-cli --raw LRANGE jobs:email:working 0 -1; redis-cli --raw LPOS jobs:email mail:1
    expect: |
      mail:1

solution: |
  redis-cli --raw LMOVE jobs:email jobs:email:working LEFT RIGHT > ~/lab/claimed.txt
```

```task
id: mbl-priority
title: High priority first
goal: |
  Pop up to 10 jobs in one command from whichever of `pq:urgent`, `pq:normal` and `pq:bulk` is the first non-empty, in that order of priority, and save the reply to `~/lab/batch.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL pq:urgent pq:normal pq:bulk >/dev/null
  redis-cli RPUSH pq:normal n1 n2 >/dev/null
  redis-cli RPUSH pq:bulk b1 b2 b3 >/dev/null
hints:
  - '`LMPOP 3 pq:urgent pq:normal pq:bulk LEFT COUNT 10`'
checks:
  - name: the batch came from pq:normal
    run: cat /home/learner/lab/batch.txt
    expect: |
      pq:normal
      n1
      n2
  - name: pq:bulk is untouched
    run: redis-cli --raw LLEN pq:bulk
    expect: "3"
solution: |
  redis-cli --raw LMPOP 3 pq:urgent pq:normal pq:bulk LEFT COUNT 10 > ~/lab/batch.txt
```
