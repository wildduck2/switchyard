---
id: patterns
title: Pattern subscriptions
summary: "Subscribe to every channel matching a glob with PSUBSCRIBE: messages arrive as pmessage with both the pattern and the channel, a client subscribed by name and by pattern gets a message once for each, PUNSUBSCRIBE leaves, and PUBSUB NUMPAT counts pattern subscriptions server-wide. Learn what patterns cost."
minutes: 20
objectives:
  - Subscribe to channel patterns with `PSUBSCRIBE`, and read `pmessage` replies
  - Leave patterns with `PUNSUBSCRIBE`
  - Predict duplicate delivery when channel and pattern subscriptions overlap
  - Count pattern subscriptions with `PUBSUB NUMPAT`, and know what patterns cost
sources:
  - title: "Redis Pub/Sub: pattern matching"
    url: https://redis.io/docs/latest/develop/pubsub/
  - title: "PSUBSCRIBE"
    url: https://redis.io/docs/latest/commands/psubscribe/
---

## PSUBSCRIBE

Channel names usually have a structure, such as `order.created` and `order.paid`. `PSUBSCRIBE pattern...` subscribes to every channel matching a glob pattern, with `*`, `?` and `[...]` as in `KEYS`:

```console runnable
$ (timeout 3 redis-cli PSUBSCRIBE 'order.*' < /dev/null > psub.out 2>&1 &); until [ "$(redis-cli PUBSUB NUMPAT)" = 1 ]; do sleep 0.1; done

$ redis-cli PUBLISH order.created 'id=17'
(integer) 1

$ redis-cli PUBLISH order.paid 'id=17'
(integer) 1

$ redis-cli PUBLISH user.created 'id=3'
(integer) 0

$ sleep 3; cat psub.out
psubscribe
order.*
1
pmessage
order.*
order.created
id=17
pmessage
order.*
order.paid
id=17
```

A pattern message arrives as `pmessage` with four parts: the pattern that matched, the actual channel, and the payload, so one handler can tell `order.created` from `order.paid`. `PUBLISH` counts pattern receivers in its reply too.

## Channel and pattern together

A message goes to every matching subscription: here one client listens to `order.paid` by name and another to `order.*`:

```console runnable
$ (timeout 3 redis-cli SUBSCRIBE order.paid < /dev/null > by-name.out &); (timeout 3 redis-cli PSUBSCRIBE 'order.*' < /dev/null > by-pattern.out &); until [ "$(redis-cli PUBSUB NUMSUB order.paid | tail -1)" = 1 ] && [ "$(redis-cli PUBSUB NUMPAT)" = 1 ]; do sleep 0.1; done

$ redis-cli PUBLISH order.paid 'id=18'
(integer) 2

$ sleep 3; grep -c 'id=18' by-name.out by-pattern.out
by-name.out:1
by-pattern.out:1
```

`PUBLISH` counted both. A single connection subscribed both ways is counted twice too and receives the message twice, once as `message` and once as `pmessage`. Design subscriptions so they do not overlap, or make handlers tolerate repeats.

## PUNSUBSCRIBE and PUBSUB NUMPAT

`PUNSUBSCRIBE [pattern...]` leaves patterns, all of them without arguments. `PUBSUB NUMPAT` counts pattern subscriptions across all clients, a number, not a list:

```console runnable
$ { echo PSUBSCRIBE 'a.*' 'b.*'; echo PUNSUBSCRIBE 'a.*'; echo PUNSUBSCRIBE; sleep 0.2; } | timeout 2 redis-cli
1) "psubscribe"
2) "a.*"
3) (integer) 1
1) "psubscribe"
2) "b.*"
3) (integer) 2
1) "punsubscribe"
2) "a.*"
3) (integer) 1
1) "punsubscribe"
2) "b.*"
3) (integer) 0

$ redis-cli PUBSUB NUMPAT
(integer) 0
```

## What patterns cost

Every `PUBLISH` checks the message's channel against every pattern subscription on the server. A few patterns cost nothing; thousands of clients with their own patterns make every publish slower. Prefer a small number of broad patterns, and plain channels for per-user or per-object traffic.

```mistakes
- **Subscribing by name and by pattern to the same channel.** Messages arrive twice.
- **Expecting PUBSUB CHANNELS to list patterns.** It lists channels; NUMPAT counts patterns.
- **Giving every client its own pattern at scale.** Every publish checks every pattern.
```

## Practice

```quiz
id: pt-format
question: How many parts does a pmessage reply have, and what are they?
options:
  - 'Three: pmessage, channel, payload'
  - text: 'Four: pmessage, the pattern, the channel, the payload'
    correct: true
  - 'Two: channel, payload'
  - Five, with a timestamp
explain: The channel tells a handler which one matched.
```

```quiz
id: pt-twice
question: A client subscribed to news.sport and to news.*. How many copies of a message on news.sport does it get?
options:
  - One
  - text: Two
    correct: true
  - None
  - It depends on the order
explain: One per matching subscription.
```

```task
id: pt-logs
title: Collect log levels
goal: |
  In one command line, subscribe in the background for 3 seconds to every channel starting `log.`, writing to `~/lab/logs.out`; wait until the pattern subscription is registered; publish `disk full` to `log.error` and `started` to `log.info`; and wait for the subscriber to finish.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/logs.out
hints:
  - "`(timeout 3 redis-cli PSUBSCRIBE 'log.*' < /dev/null > ~/lab/logs.out &)`"
  - "`until [ \"$(redis-cli PUBSUB NUMPAT)\" = 1 ]; do sleep 0.1; done`"
checks:
  - name: two pmessages
    run: grep -c -x pmessage /home/learner/lab/logs.out
    expect: "2"
  - name: the error came on log.error
    run: grep -B1 -x 'disk full' /home/learner/lab/logs.out | head -1
    expect: log.error
solution: |
  (timeout 3 redis-cli PSUBSCRIBE 'log.*' < /dev/null > ~/lab/logs.out &); until [ "$(redis-cli PUBSUB NUMPAT)" = 1 ]; do sleep 0.1; done; redis-cli PUBLISH log.error 'disk full'; redis-cli PUBLISH log.info started; sleep 3
```
