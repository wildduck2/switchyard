---
id: pushing-and-popping
title: Pushing and popping
summary: "A list is an ordered sequence of strings that is fast at both ends. Push with LPUSH and RPUSH, push only to an existing list with LPUSHX and RPUSHX, pop one or several with LPOP and RPOP and COUNT, measure with LLEN, and build a stack and a queue from them."
minutes: 30
objectives:
  - Push to the head with `LPUSH` and the tail with `RPUSH`, and read the order they leave
  - Push only to an existing list with `LPUSHX` and `RPUSHX`
  - Pop from either end with `LPOP` and `RPOP`, several at once with `COUNT`
  - Read a list's length with `LLEN`, and say why it is O(1)
  - Build a stack and a FIFO queue, and say why lists suit them
sources:
  - title: "Redis lists"
    url: https://redis.io/docs/latest/develop/data-types/lists/
  - title: "LPUSH"
    url: https://redis.io/docs/latest/commands/lpush/
  - title: "LPOP"
    url: https://redis.io/docs/latest/commands/lpop/
---

## A list

A Redis list is a sequence of strings in the order they were inserted. Adding or removing at either end is O(1), however long the list is, which is what lists are for. Reaching into the middle is O(N), which the next lesson measures. The docs' [lists page](https://redis.io/docs/latest/develop/data-types/lists/) puts it simply: use a list for stacks and queues, and for "the latest N items".

The **head** is the left end, index 0, and the **tail** the right end, index -1.

## Push

```console runnable
$ redis-cli RPUSH tasks write test
(integer) 2

$ redis-cli RPUSH tasks ship
(integer) 3

$ redis-cli LPUSH tasks plan
(integer) 4

$ redis-cli LRANGE tasks 0 -1
1) "plan"
2) "write"
3) "test"
4) "ship"
```

`RPUSH` adds at the tail, `LPUSH` at the head, and both return the new length. Pushing several elements in one call pushes them one after another, which matters for `LPUSH`:

```console runnable
$ redis-cli LPUSH letters a b c
(integer) 3

$ redis-cli LRANGE letters 0 -1
1) "c"
2) "b"
3) "a"
```

`a` went to the head first, then `b` in front of it, then `c`, so the list reads `c b a`. Pushing to a key that does not exist creates the list; pushing to a key of another type fails with WRONGTYPE.

`LPUSHX` and `RPUSHX` push only if the list already exists, and return 0 otherwise. They let a client append to a list that something else owns, without creating it by accident:

```console runnable
$ redis-cli RPUSHX nolist x
(integer) 0

$ redis-cli EXISTS nolist
(integer) 0

$ redis-cli RPUSHX tasks deploy
(integer) 5
```

## Pop

`LPOP` and `RPOP` remove and return an element from the head or the tail. With a count (6.2) they pop up to that many:

```console runnable
$ redis-cli LPOP tasks
"plan"

$ redis-cli RPOP tasks 2
1) "deploy"
2) "ship"

$ redis-cli LLEN tasks
(integer) 2

$ redis-cli LPOP tasks 10
1) "write"
2) "test"

$ redis-cli LPOP tasks
(nil)
```

`RPOP tasks 2` returned the last two, tail first. `LLEN` is O(1): the list keeps its length. Popping more than there is returns what there is, and the last pop deleted the key, so the final `LPOP` returned nil.

## Stacks and queues

The two ends give two classic structures:

- A **stack**, last in first out: push and pop at the same end, `LPUSH` and `LPOP`.
- A **queue**, first in first out: push at one end, pop at the other, `LPUSH` and `RPOP`, or `RPUSH` and `LPOP`.

```console runnable
$ redis-cli RPUSH jobs job:1 job:2 job:3
(integer) 3

$ redis-cli LPOP jobs
"job:1"

$ redis-cli RPUSH jobs job:4
(integer) 3

$ redis-cli LPOP jobs
"job:2"
```

Jobs come out in the order they went in. Workers that pop from one queue never get the same job, because each pop is atomic. What a plain pop cannot do is survive a worker crashing after the pop and before the work is done: the job is gone from Redis and lost with the worker. The next lesson's `LMOVE` and the queues module solve that.

## Capped lists

A common pattern keeps only the latest N items, such as the last 100 events: push, then trim:

```console runnable
$ for i in $(seq 1 8); do redis-cli LPUSH recent event:$i > /dev/null; redis-cli LTRIM recent 0 4 > /dev/null; done

$ redis-cli LRANGE recent 0 -1
1) "event:8"
2) "event:7"
3) "event:6"
4) "event:5"
5) "event:4"
```

`LTRIM recent 0 4` keeps indexes 0 to 4, the five newest, and drops the rest. The next lesson covers `LTRIM`.

```mistakes
- **Expecting `LPUSH a b c` to read a b c.** Each goes to the head in turn, so the list reads c b a.
- **Using a plain `LPOP` for jobs that must not be lost.** A crash after the pop loses the job. Move it to a processing list with `LMOVE`.
- **Expecting an empty list to remain.** Popping the last element deletes the key.
- **Using `LPUSHX` to create a list.** It pushes only to an existing list and returns 0 otherwise.
```

## Practice

```quiz
id: lpp-order
question: An empty list gets LPUSH l x y z. What does LRANGE l 0 -1 return?
options:
  - x y z
  - text: z y x
    correct: true
  - y x z
  - x z y
explain: Each element goes to the head in turn.
```

```quiz
id: lpp-queue
question: Which pair of commands makes a FIFO queue?
options:
  - LPUSH and LPOP
  - text: RPUSH and LPOP
    correct: true
  - RPUSH and RPOP
  - LLEN and LPOP
explain: Push at one end, pop at the other. Pushing and popping at the same end is a stack.
```

```task
id: lpp-queue-task
title: Serve in order
goal: |
  `queue:print` holds three print jobs, oldest at the head. Take the two oldest off the queue in one command, and save them to `~/lab/printed.txt`, one per line, oldest first. One job must remain.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL queue:print >/dev/null
  redis-cli RPUSH queue:print doc-a doc-b doc-c >/dev/null
hints:
  - '`LPOP key count` pops several from the head.'
checks:
  - name: printed.txt has the two oldest jobs
    run: cat /home/learner/lab/printed.txt
    expect: |
      doc-a
      doc-b
  - name: doc-c remains
    run: redis-cli --raw LRANGE queue:print 0 -1
    expect: doc-c
solution: |
  redis-cli --raw LPOP queue:print 2 > ~/lab/printed.txt
```

```task
id: lpp-latest
title: Keep the latest five
goal: |
  Push `login:1` to `login:7` onto `logins:recent` in that order, newest at the head, keeping only the five newest after each push.
setup: |
  redis-cli DEL logins:recent >/dev/null
hints:
  - '`LPUSH` then `LTRIM logins:recent 0 4` after each push.'
checks:
  - name: the list holds login:7 to login:3, newest first
    run: redis-cli --raw LRANGE logins:recent 0 -1
    expect: |
      login:7
      login:6
      login:5
      login:4
      login:3
solution: |
  for i in 1 2 3 4 5 6 7; do redis-cli LPUSH logins:recent login:$i; redis-cli LTRIM logins:recent 0 4; done
```
