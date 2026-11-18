---
id: dead-letter-queues
title: "Dead-letter queues"
summary: "At-least-once delivery means a message that fails is redelivered, which is exactly what you want for a transient failure and exactly wrong for a message that can never succeed. A poison message -- malformed, referencing data that is gone, triggering a bug -- fails every attempt, is redelivered forever, and holds up everything behind it. The fix is a delivery count and a limit: after a message has failed a fixed number of times, stop retrying it and move it to a dead-letter queue, a side channel you inspect out of band, so the main stream keeps moving. This lesson builds a consumer that counts attempts and dead-letters a poison message after three tries while every good message around it is processed. You capture the attempt count and the processed count and assert the poison was quarantined after exactly its limit and the stream drained."
minutes: 30
objectives:
  - "Define a poison message and explain why at-least-once redelivery turns it into an unbounded retry loop"
  - "Explain head-of-line blocking: a message that cannot be processed holds up the ones behind it"
  - "Route a repeatedly failing message to a dead-letter queue after a bounded number of attempts and keep the stream moving"
  - "Treat a dead-letter queue as a quarantine to alert on and inspect, not a trash can, and know that replay closes the loop"
  - "Name the delivery-count mechanisms real brokers use: SQS redrive, RabbitMQ dead-letter exchanges, Kafka error handling"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (message acknowledgement and redelivery)"
    url: https://dataintensive.net/
  - title: "Designing Event-Driven Systems (Ben Stopford) -- handling failures and poison messages"
    url: https://www.confluent.io/designing-event-driven-systems/
resources:
  - title: "Amazon SQS dead-letter queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html
    kind: docs
    note: "maxReceiveCount and the redrive policy: the canonical managed-broker version of the pattern built here."
  - title: "RabbitMQ dead letter exchanges"
    url: https://www.rabbitmq.com/docs/dlx
    kind: docs
    note: "How a message becomes dead-lettered (rejected, expired, or over the length limit) and the x-death header that records why."
---

Every message broker that guarantees at-least-once delivery makes the same promise: if a consumer
takes a message and does not acknowledge it -- because it crashed, timed out, or raised an error -- the
broker will deliver it again. This is the right behaviour, and it is what makes at-least-once useful.
A consumer that fails because the database was briefly unreachable should get the message back and try
again once the database returns; a transient failure deserves a retry, and redelivery is how the
broker provides one without the producer having to know anything went wrong.

The promise has a dark corner. Redelivery assumes the failure was transient -- that trying again might
work. Some failures are not transient. A message whose body is malformed and cannot be parsed will
fail to parse every single time. A message that references a row that has since been deleted will fail
to find it on every attempt. A message that hits a genuine bug in the consumer will hit it on every
delivery. These are **poison messages**: messages that fail not because of bad luck but because of
something permanent about the message itself, so no number of retries will ever succeed. And
at-least-once, faithfully keeping its promise, will redeliver a poison message forever.

## Forever is the problem

An unbounded retry loop is bad in two distinct ways. The first is waste, the same waste as any
pointless work: the consumer spends cycles failing on a message that will never succeed, over and
over, producing nothing. The second is worse and specific to ordered delivery: **head-of-line
blocking.** If the consumer processes a partition in order and will not advance past a message until
it succeeds, then a poison message at the head stops the line. Every good message behind it -- and
there may be millions -- waits for a message that will never be done. The queue is not slow and it is
not full; it is stuck, pinned by a single record it can neither process nor get past.

```mermaid
flowchart TB
  D["Deliver poison message"] --> P["Process it"]
  P --> F["Fails -- permanent, not transient"]
  F --> N["Not acknowledged"]
  N --> R["At-least-once redelivers it"]
  R --> D
  F -.-> B["Meanwhile: good messages behind it<br/>wait forever (head-of-line blocking)"]
```

Even without strict ordering -- where the consumer can skip ahead and the poison message merely
cycles to the back and returns -- the loop never terminates on its own. The message keeps coming
back, keeps failing, keeps consuming a delivery slot and, if you built the previous lesson, keeps
holding a credit. Flow control does not help here: the buffer is bounded, but one of its slots is
occupied by a message that will never leave under its own power. Something has to decide the message
is hopeless and take it out of the stream.

## Count the attempts, then give up deliberately

That decision is a **delivery count** and a limit. The broker, or the consumer, records how many times
each message has been delivered. On each failure, if the count is still below a threshold -- say three
-- the message is retried, because the failure might yet have been transient. But once the count
reaches the threshold, the system stops treating the failure as bad luck and concludes the message is
poison. It removes the message from the main queue and places it on a separate queue: the
**dead-letter queue**. The main stream is now unblocked and keeps moving; the problem message is set
aside, intact, where it can be looked at without holding anything up.

Build it over Redis. The work queue is a list, the dead-letter queue is a second list, and a hash
tracks how many times each message has been attempted. Start a Redis and a reader.

```console runnable
$ docker network create dlq
13a493ecb634b450327d75d27c0f0391fd1bab47e067b3b248ac439de91b7264
$ docker run -d --name redis --network dlq redis:7-alpine
4a6bd9c242d36009de69f0c55dd757eb1945fba1181632470ae9df79ce404df3
$ docker run -d --name rc --network dlq redis:7-alpine tail -f /dev/null
826d548e0998ce73f669bea0e22db18dd0aa7eace475479a2c0fea7582a5de79
```

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

The consumer's logic is the whole lesson in a dozen lines: take a message; if it is good, count it as
processed; if it is the poison one, bump its attempt count, and either retry it by sending it to the
back of the queue (if it is under the limit) or dead-letter it (if it has reached the limit). The
limit here is three.

```sh runnable
docker exec -i rc sh -c 'cat > /root/consume.sh' <<'EOF'
MAX=3
while true; do
  m=$(redis-cli -h redis LPOP work)
  [ -z "$m" ] && break
  if [ "$m" = "POISON" ]; then
    a=$(redis-cli -h redis HINCRBY attempts "$m" 1)
    if [ "$a" -ge "$MAX" ]; then
      redis-cli -h redis RPUSH dlq "$m" >/dev/null
    else
      redis-cli -h redis RPUSH work "$m" >/dev/null
    fi
  else
    redis-cli -h redis INCR processed >/dev/null
  fi
done
EOF
```

Load the queue with four good messages and one poison message among them, and reset the counters:

```console runnable
$ docker exec rc redis-cli -h redis DEL work dlq attempts
0
$ docker exec rc redis-cli -h redis SET processed 0
OK
$ docker exec rc redis-cli -h redis RPUSH work g1 g2 POISON g3 g4
5
```

Run the consumer until the work queue is empty:

```console runnable
$ docker exec rc sh /root/consume.sh
```

Trace what happened. The consumer processed `g1` and `g2`, reached `POISON` and failed it (attempt
one, under the limit, so back to the tail), then processed `g3` and `g4` -- the good messages did not
wait for the poison, they went around it. `POISON` came back, failed again (attempt two, requeued),
came back once more, and on the third attempt hit the limit and went to the dead-letter queue instead
of the tail. Four good messages processed, one poison message quarantined after exactly three tries:

```console runnable
$ docker exec rc redis-cli -h redis GET processed
4
$ docker exec rc redis-cli -h redis HGET attempts POISON
3
$ docker exec rc redis-cli -h redis LRANGE dlq 0 -1
POISON
$ docker exec rc redis-cli -h redis LLEN work
0
```

`processed` is 4, the poison was attempted 3 times, the dead-letter queue holds the one `POISON`
record, and the work queue is empty. The stream kept moving the entire time; the poison message is the
only thing that stopped, and it stopped in a place where it bothers no one.

## A dead-letter queue is a quarantine, not a trash can

The most common mistake with dead-letter queues is to build one and then ignore it, treating it as a
place messages go to disappear. It is the opposite. A message in the dead-letter queue is a message
your system received and could not handle -- which is to say it is a bug report, a data problem, or a
missed edge case, delivered to you with the exact payload that caused it. The right posture is:

- **Alert on it.** A dead-letter queue that is growing is a signal that something is systematically
  failing -- a schema change, a bad deploy, a dependency returning garbage. An empty dead-letter queue
  is healthy; a filling one is an incident in progress. Monitor its depth and its rate.
- **Inspect it.** Each message carries why it died -- the attempt count, and in real brokers a header
  recording the failure. That is the start of a diagnosis you could not get any other way, because you
  are holding the precise input that broke the consumer.
- **Replay it.** Once the cause is fixed -- the bug patched, the missing row restored, the parser
  taught the new format -- the messages in the dead-letter queue can be moved back to the main queue
  and processed. This is the step that makes dead-lettering safe rather than lossy: the messages were
  never thrown away, only set aside, so no data is lost, it is merely *deferred* until you can handle
  it. A dead-letter queue with no replay path is a slow data-loss mechanism wearing a safety label.

```mermaid
stateDiagram-v2
  [*] --> Main: produced
  Main --> Processed: succeeds
  Main --> Main: fails, under the limit (retry)
  Main --> DeadLetter: fails, at the limit
  DeadLetter --> Inspect: alert fires, engineer looks
  Inspect --> Main: cause fixed, replay
  Processed --> [*]
```

## How the real brokers spell it

The pattern is standard enough that managed brokers build it in. **Amazon SQS** attaches a *redrive
policy* to a queue: you name a dead-letter queue and a `maxReceiveCount`, and once a message has been
received that many times without being deleted, SQS moves it to the dead-letter queue automatically --
exactly the delivery-count-and-limit you just built, run by the broker. **RabbitMQ** uses a
*dead-letter exchange*: a message is dead-lettered when it is rejected without requeue, when it
expires, or when the queue hits a length limit, and RabbitMQ stamps it with an `x-death` header
recording how many times and why, which is your inspection data. **Kafka** has no built-in notion --
the log does not remove or redeliver messages, consumers advance offsets at their own pace -- so
dead-lettering is done in the application or by Kafka Connect's error-handling, which on a failing
record can be told to skip it and write it, with its failure context, to a dead-letter *topic*. Same
idea, three mechanisms: count the deliveries, cap them, and divert the loser to a side channel that a
human eventually reads. The delivery guarantees underneath -- why a message is redelivered at all, and
what an acknowledgement means -- are [[delivery-semantics]]; dead-lettering is what you do when the
guarantee's redelivery would otherwise never stop.

## Assert on the capture, not on the race

The order in which good messages and the poison message interleave as the queue is drained is
deterministic here, but the attempt count and the dead-lettering are the kind of state you assert
after the fact, not mid-drain. You **capture** the final attempt count, the processed count, and the
dead-lettered message as one JSON line with `cap`, then assert the **invariant** that defines the
pattern: the poison was dead-lettered after exactly its limit of attempts, and every good message was
processed -- the stream drained rather than stalling on the poison. The practice task runs the consumer
and asserts exactly that.

```task
id: dl-quarantine-the-poison
title: "Dead-letter the poison, keep the stream moving"
goal: |
  The setup has built a Redis `redis` and a reader `rc` carrying `consume.sh`, a consumer that takes
  messages from `work`, processes good ones (incrementing `processed`), and for the message `POISON`
  bumps its attempt count in the hash `attempts`, retrying it to the tail while it is under the limit
  of 3 and routing it to the `dlq` list once it reaches the limit. The queue `work` is seeded with
  `g1 g2 POISON g3 g4`.

  Drain the queue and capture the outcome:

  1. Run `docker exec rc sh /root/consume.sh` until the work queue is empty.
  2. Capture the event `deadletter` with fields `poison=<the LRANGE dlq 0 -1 value>`,
     `attempts=<HGET attempts POISON>`, and `processed=<GET processed>`.

  The poison message should be dead-lettered after exactly 3 attempts, and all 4 good messages should
  be processed. Capture the final counters and let the checks assert the invariants.
hints:
  - "Run the consumer in the foreground; it loops until `LPOP work` returns nothing and then exits on its own."
  - "Read the three values into variables: `d=$(docker exec rc redis-cli -h redis LRANGE dlq 0 -1); a=$(docker exec rc redis-cli -h redis HGET attempts POISON); p=$(docker exec rc redis-cli -h redis GET processed)`."
  - "Capture them together: `cap deadletter poison=$d attempts=$a processed=$p`."
  - "Assert the quarantine with `assert-evidence deadletter --where attempts=3` and the throughput with `assert-evidence deadletter --where processed=4`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc >/dev/null 2>&1 || true
  docker network rm dlq >/dev/null 2>&1 || true
  docker network create dlq >/dev/null
  docker run -d --name redis --network dlq redis:7-alpine >/dev/null
  docker run -d --name rc --network dlq redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec -i rc sh -c 'cat > /root/consume.sh' <<'EOF'
  MAX=3
  while true; do
    m=$(redis-cli -h redis LPOP work)
    [ -z "$m" ] && break
    if [ "$m" = "POISON" ]; then
      a=$(redis-cli -h redis HINCRBY attempts "$m" 1)
      if [ "$a" -ge "$MAX" ]; then
        redis-cli -h redis RPUSH dlq "$m" >/dev/null
      else
        redis-cli -h redis RPUSH work "$m" >/dev/null
      fi
    else
      redis-cli -h redis INCR processed >/dev/null
    fi
  done
  EOF
  docker exec rc redis-cli -h redis DEL work dlq attempts >/dev/null
  docker exec rc redis-cli -h redis SET processed 0 >/dev/null
  docker exec rc redis-cli -h redis RPUSH work g1 g2 POISON g3 g4 >/dev/null
checks:
  - name: "the poison was dead-lettered after exactly its limit of three attempts"
    run: assert-evidence deadletter --where attempts=3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the message that landed in the dead-letter queue is the poison one"
    run: assert-evidence deadletter --where poison=POISON >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every good message was processed -- the stream kept moving"
    run: assert-evidence deadletter --where processed=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the work queue drained and the dead-letter queue holds exactly the one poison record"
    run: docker exec rc sh -c 'echo "$(redis-cli -h redis LLEN work)|$(redis-cli -h redis LLEN dlq)"'
    expect: "0|1"
    within: 15
solution: |
  docker exec rc sh /root/consume.sh
  d=$(docker exec rc redis-cli -h redis LRANGE dlq 0 -1)
  a=$(docker exec rc redis-cli -h redis HGET attempts POISON)
  p=$(docker exec rc redis-cli -h redis GET processed)
  cap deadletter poison=$d attempts=$a processed=$p
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm dlq
dlq
```

A dead-letter queue is the admission that at-least-once's promise -- we will keep trying -- is a
promise you have to be able to break on purpose, because some messages make trying pointless and
holding the line behind them harmful. The delivery count is how you tell a transient failure, which
deserves a retry, from a permanent one, which deserves a quarantine; the limit is where you draw that
line; and the side channel is where the hopeless message waits for a human instead of blocking a
million good ones. Build the queue, set the limit, alert on the depth, and keep a replay path, and a
poison message becomes a bug you investigate on your own schedule rather than an outage that
investigates you. That completes the module: a slow consumer you watched fall behind, the credit that
paces a producer to it, and the dead-letter queue that gets the one unprocessable message out of the
way so the credit and the consumer can do their work.

```quiz
id: dl-what-is-poison
question: "What is a poison message, and why does at-least-once delivery handle it badly?"
options:
  - text: "A message that fails for a permanent reason about the message itself -- malformed, referencing deleted data, triggering a bug -- so it fails every attempt; at-least-once faithfully redelivers any unacknowledged message, so it redelivers the poison one forever"
    correct: true
  - text: "A message carrying a security exploit, which at-least-once delivery spreads to every consumer"
    correct: false
  - text: "A message that is too large for the broker's buffer, which at-least-once silently truncates"
    correct: false
  - text: "A duplicate message, which at-least-once creates by design and cannot remove"
    correct: false
explain: "A poison message fails for a reason that is permanent rather than transient -- its body cannot be parsed, the data it names is gone, it hits a real bug -- so retrying it cannot help; the next attempt fails identically. At-least-once delivery exists precisely to redeliver a message whose consumer did not acknowledge it, on the assumption that the failure might have been transient. For a poison message that assumption is false, so the mechanism that rescues transient failures becomes an infinite loop: deliver, fail, redeliver, fail, with no termination. Duplicates and oversize messages are different problems."
```

```quiz
id: dl-hol-blocking
question: "What is head-of-line blocking in the context of a poison message?"
options:
  - text: "When the consumer processes in order and will not advance past a message until it succeeds, a poison message at the head stops the entire line, so every good message behind it waits for a message that will never be done"
    correct: true
  - text: "When the broker runs out of memory and refuses all new messages at the head of the queue"
    correct: false
  - text: "When two consumers both try to take the head message and deadlock"
    correct: false
  - text: "When the newest messages are served before the oldest, starving the head of the queue"
    correct: false
explain: "Head-of-line blocking is the ordered-delivery failure mode: if the consumer must process messages in sequence and cannot acknowledge past a message until it succeeds, then a message that never succeeds freezes the queue at that point. The queue is neither slow nor full -- it is stuck, pinned by one record it can neither finish nor skip -- and the millions of good messages behind it wait indefinitely. This is why a poison message is not merely wasted work: under ordering it is an outage for everything downstream of it, which is what makes getting it out of the line urgent rather than cosmetic."
```

```quiz
id: dl-the-mechanism
question: "How does a dead-letter queue break the infinite-retry loop without losing the message?"
options:
  - text: "A delivery count is incremented on each failure; while it is under a limit the message is retried, but once it reaches the limit the system stops retrying and moves the message, intact, to a separate dead-letter queue, unblocking the main stream while preserving the message for inspection and replay"
    correct: true
  - text: "The broker detects the malformed message by inspecting its contents and deletes it before it can be delivered"
    correct: false
  - text: "The consumer acknowledges the poison message on its first failure so it is never redelivered"
    correct: false
  - text: "The message's TTL expires, so the broker drops it automatically after a fixed time"
    correct: false
explain: "The mechanism is a counter and a threshold. Each failure bumps the message's delivery count; below the threshold it is retried, because the failure might have been transient; at the threshold the system concludes the message is poison and diverts it to a separate queue instead of retrying again. The main stream is unblocked immediately, and the message is not destroyed -- it is set aside whole, with its attempt count and failure context, so it can be inspected and, once the cause is fixed, replayed. Acknowledging on first failure would lose transient-failure retries; content inspection and TTL are not how the pattern works."
```

```quiz
id: dl-quarantine
question: "Why is an ignored dead-letter queue described as a slow data-loss mechanism rather than a safety feature?"
options:
  - text: "Messages in it were received but not handled -- bug reports with their exact payloads -- so a dead-letter queue is safe only with alerting, inspection and a replay path; without replay the messages are merely set aside to be forgotten, which is deferred data loss"
    correct: true
  - text: "The dead-letter queue corrupts messages over time, so they become unreadable if left too long"
    correct: false
  - text: "Redis lists have a maximum length, so an ignored dead-letter queue eventually overflows and drops its oldest entries"
    correct: false
  - text: "Dead-lettering doubles each message, so an ignored queue wastes storage"
    correct: false
explain: "Dead-lettering preserves the message rather than dropping it, but preservation is only valuable if you act on it. A message in the dead-letter queue is one your system could not handle, delivered with the precise input that broke it -- a diagnosis waiting to happen. The pattern is safe because the messages can be replayed once the cause is fixed, so nothing is lost, only deferred. Build the queue and then never look at it, and you have simply relocated the failures to a place where they are quietly forgotten, which is data loss with a delay. Alert on its depth, inspect what lands there, and keep a replay path."
```

```mistakes
- mistake: "Retrying a failed message forever on the assumption that it will eventually succeed"
  fix: "At-least-once redelivery is built for transient failures, where trying again might work. A poison message -- malformed, referencing missing data, hitting a bug -- fails permanently, so infinite retry is wasted work and, under ordered delivery, head-of-line blocking that freezes everything behind it. Count the deliveries and cap them: retry while the count is low enough that the failure might be transient, and dead-letter the message once it has clearly proven permanent."
- mistake: "Setting the retry limit so high that a poison message blocks the stream for a long time before dead-lettering"
  fix: "Every attempt on a poison message is wasted and, under ordering, is time the queue is blocked. A limit of thousands means the poison message stalls the line for thousands of cycles before it is finally quarantined. The limit trades off against transient failures that need a few tries to clear -- too low and you dead-letter a message that would have succeeded on the next attempt -- so set it to cover realistic transient recovery (a handful of tries, often with backoff) and no higher."
- mistake: "Building a dead-letter queue and never monitoring it"
  fix: "A dead-letter queue is an incident detector: an empty one is healthy, a filling one means something is systematically failing -- a schema change, a bad deploy, a dependency returning garbage. If nobody is alerted when it grows, the one signal that would have caught a widespread failure early is sitting unread. Alert on its depth and its arrival rate, and treat a sudden rise as a page, not a cleanup task for later."
- mistake: "Treating the dead-letter queue as the end of the line, with no way to reprocess what lands there"
  fix: "Without a replay path, dead-lettering is deferred data loss: the messages are set aside and then forgotten. The point of preserving the message intact is that once the root cause is fixed -- the bug patched, the row restored, the parser updated -- you can move the messages back to the main queue and process them for real. Build the redrive-back path before you need it, so a dead-letter queue is a pause, not a grave."
```
