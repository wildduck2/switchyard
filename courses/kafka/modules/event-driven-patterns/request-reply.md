---
id: request-reply
title: Request-reply, and why it fights the log
summary: "Sometimes a service needs an answer, not an event: what does tea cost, now. On Kafka that takes a request topic, a reply topic per client instance, a correlation id header to match each reply to its request, and a timeout, and this lesson builds all four in TypeScript. Then it shows what the log does to them: requests outlive the client that gave up on them, a slow request holds up every one behind it, late replies need dropping, and nobody tells you when no one is listening. The module ends with how RabbitMQ, NATS, a dedicated event store and the cloud queues handle the module's patterns, and when to use each pattern at all."
minutes: 45
objectives:
  - Build a request-reply round trip on Kafka with a correlation id header, a reply-to header and a reply topic per client instance
  - Time out a request cleanly, and drop a late or unknown reply
  - Show requests outliving their client, and skip them with a deadline header
  - Explain head-of-line blocking, the latency of a round trip, and the choice between reply topics, reply partitions and a shared reply topic
  - Say what to use instead of request-reply on a log, and when
  - Compare RabbitMQ's direct reply-to, NATS request-reply and an event store with optimistic concurrency, and choose a pattern for a job
sources:
  - title: "Spring for Apache Kafka: ReplyingKafkaTemplate"
    url: https://docs.spring.io/spring-kafka/reference/kafka/sending-messages.html
  - title: "RabbitMQ: Direct Reply-To"
    url: https://www.rabbitmq.com/docs/direct-reply-to
  - title: "NATS: Request-reply"
    url: https://docs.nats.io/learn/core-nats/request-reply
  - title: "KurrentDB Java client: appending events"
    url: https://docs.kurrent.io/clients/java/v1.2/appending-events
  - title: "KurrentDB: upgrade guide (the rename from EventStoreDB)"
    url: https://docs.kurrent.io/server/v26.0/quick-start/upgrade-guide
  - title: "Martin Fowler: What do you mean by \"Event-Driven\"?"
    url: https://martinfowler.com/articles/201701-event-driven.html
  - title: "NATS: JetStream headers"
    url: https://docs.nats.io/reference/jetstream/api/headers
  - title: "Azure Service Bus: messages, payloads and serialization (routing and correlation)"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-messages-payloads
  - title: "Amazon SQS: temporary queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-temporary-queues.html
---

## An answer, not an event

Every pattern so far was one-way: a service published, others reacted when they got to it, and nobody waited. Some interactions are not like that. A checkout page needs the price now, to show it; a fraud check must say yes or no before the payment goes through. That is **request-reply**: send a request, wait for its answer, give up after a while.

On Kafka there is no reply built in. A record goes to a topic, and the producer learns only that the broker stored it. A reply is just another record, sent by the responder to some topic, that the requester must find. Three things make that work, and the same three appear in every request-reply over messaging:

- **A reply address**: which topic (and perhaps which partition) the responder should answer on, carried in the request, here in a `reply-to` header.
- **A correlation id**: a unique id per request, copied by the responder onto the reply, so the requester can match replies to requests, here in a `correlation-id` header. Spring for Apache Kafka's `ReplyingKafkaTemplate` does the same: it "sets a header (named `KafkaHeaders.CORRELATION_ID` by default), which must be echoed back by the server side", and uses `KafkaHeaders.REPLY_TOPIC` "to indicate the topic to which the reply goes" ([Spring Kafka](https://docs.spring.io/spring-kafka/reference/kafka/sending-messages.html)).
- **A timeout**: how long the requester waits before it gives up. Spring's template uses its `defaultReplyTimeout`, "5 seconds by default", when a call gives none.

This lesson uses the TypeScript client from [[node-clients]].

## The lab

```console runnable
$ mkdir -p ~/lab/rr && cd ~/lab/rr

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic price-requests --partitions 1
Created topic price-requests.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic price-replies-a --partitions 1
Created topic price-replies-a.
```

`price-requests` is the service's inbox. `price-replies-a` is the reply topic of one client instance, `a`; every instance gets its own, for reasons the section on many instances explains.

The responder, the price service:

```sh runnable
cat > ~/lab/rr/responder.mts <<'EOF'
@include shared/responder.mts
EOF
```

- **The consumer**, in the group `price-service`, reads `price-requests` from the earliest offset the first time and from its committed offset after that. Automatic commits are on, the client's default.
- **`header(message, name)`**: a header's value as text. The client hands header values over as `Buffer`s, and as an array when a name repeats.
- **`correlation-id`** and **`reply-to`**: a request without them cannot be answered, and is skipped with a log line rather than failing the partition.
- **`deadline`** and **`mode === 'fresh'`**: a request whose deadline has passed is skipped in `fresh` mode. In the default mode, `all`, every request is answered; the difference is the point of a later section.
- **`producer.send({ topic: replyTo, ... headers: { 'correlation-id': cid } })`**: the reply, to the topic the request named, with the id copied over, keyed by the SKU. The responder knows nothing else about the requester.
- **`'linger.ms': 0`**: send each reply at once rather than waiting to batch; a request-reply path is latency-bound ([[producer-basics]]).
- **`setTimeout(() => stop(...), 300000)`**: the program stops by itself after five minutes, so a lab never leaves it running for ever.

The requester:

```sh runnable
cat > ~/lab/rr/requester.mts <<'EOF'
@include shared/requester.mts
EOF
```

- **Its own reply topic and group**, `price-replies-a` and `requester-a`, from the instance name.
- **`pending`**: a map from correlation id to the function that completes the wait. This is the whole of request-reply's state on the client side.
- **`eachMessage`**: for each reply, look up its correlation id. If someone is waiting, hand the reply over and forget the id; if not, the reply is late or from an earlier run, and it is logged and dropped.
- **The assignment loop**: waits, at most 30 seconds, until the consumer has its partition, before sending anything. Spring has the same step, `waitForAssignment`, "to avoid sending a request and a reply sent before the container is initialized". Here the group starts from its committed offset or the earliest, so a reply would not be lost, but the wait for the group to form (about three seconds for a new classic group) would eat the timeout.
- **`ask(sku)`**: a fresh `randomUUID()` as the correlation id; a promise that the reply or the timer resolves, whichever comes first (`pending.delete(cid)` returns `true` only if no reply took it already); the request, with `reply-to` and a `deadline` of now plus the timeout, in epoch milliseconds.
- **`Promise.all(skus.map(ask))`**: all requests in flight at once, the results printed in the order asked.

Start the responder in the background and wait until its group is formed:

```console runnable
$ node ~/lab/rr/responder.mts > ~/lab/rr/responder.log 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group price-service --state 2>/dev/null | grep -q Stable || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/rr/responder.log
price service running, delay 0 ms, mode all
```

- **`&`**: run it in the background; its output goes to `responder.log`. Typed into a terminal, bash also prints a job number and a process id, such as `[1] 4242`, and a `Done` line at a later prompt once the job ends; the numbers vary.
- **The `until` loop** checks the group's state each second until it is `Stable`: the responder has its partition. It gives up after 60 tries, so a group that never forms cannot hang the lab.

## A round trip

```console runnable
$ node ~/lab/rr/requester.mts a 5000 tea coffee bread
tea 450 cid=5d012774-3682-4802-9d15-79fb197cd142 164ms
coffee 600 cid=0ff1ab5d-bd2f-4550-9992-e2a1ca8af53e 174ms
bread error=unknown-sku cid=dc67e73c-430c-47cd-9fd1-a4345e392225 191ms
```

Three requests in flight at once, three replies, each matched by its correlation id. The unknown SKU got an answer too, an error, which is better than silence: a requester cannot tell silence from slowness.

What travelled, on both topics:

```console runnable
$ kcat -b localhost:9092 -C -t price-requests -o beginning -e -q -f '%k %h\n' 2>/dev/null
tea correlation-id=5d012774-3682-4802-9d15-79fb197cd142,reply-to=price-replies-a,deadline=1794751926029
coffee correlation-id=0ff1ab5d-bd2f-4550-9992-e2a1ca8af53e,reply-to=price-replies-a,deadline=1794751926033
bread correlation-id=dc67e73c-430c-47cd-9fd1-a4345e392225,reply-to=price-replies-a,deadline=1794751926033

$ kcat -b localhost:9092 -C -t price-replies-a -o beginning -e -q -f '%k %h %s\n' 2>/dev/null
tea correlation-id=5d012774-3682-4802-9d15-79fb197cd142 {"sku":"tea","price":450}
coffee correlation-id=0ff1ab5d-bd2f-4550-9992-e2a1ca8af53e {"sku":"coffee","price":600}
bread correlation-id=dc67e73c-430c-47cd-9fd1-a4345e392225 {"sku":"bread","error":"unknown sku"}
```

kcat prints the headers in the order the requester set them: `correlation-id`, `reply-to`, `deadline`. Each `deadline` is the time the request was made plus the 5000 ms timeout, in epoch milliseconds, so the three differ by the few milliseconds between them.

Every request carries its three headers; every reply carries the request's correlation id and nothing that names the requester. The `reply-to` header is the only link.

### What the round trip costs

The three round trips above took 164 to 191 ms, in a run where everything was new: the topics, both groups and both programs. They climb because the responder answers one request at a time. A later round trip on the same topics took 16 ms (coffee, below), and the slow responder's tea, at the end, took about 20 ms more than its 1.5-second answer. The times vary from run to run. A round trip is four network hops: the request to the broker, the broker to the responder's fetch, the reply to the broker, the broker to the requester's fetch, each written to the log on the way. An HTTP call between two services on one network does one round trip. Each hop is short, because a fetch that is waiting returns as soon as data arrives, and `linger.ms` is 0 on both sides; with the client's defaults, batching adds a few milliseconds per send ([[producer-basics]]), and on a cluster with `acks=all` each write also waits for the followers ([[delivery-guarantees]]). It adds up to something fine for a page that waits a second, and poor for a call made a hundred times per request.

## Timeouts, and requests that outlive their client

Stop the responder, as a deploy or a crash would, and ask again:

```console runnable
$ pkill -f '^node .*responder[.]mts'; w=0; while pgrep -f '^node .*responder[.]mts' >/dev/null && [ $w -lt 30 ]; do w=$((w+1)); sleep 1; done

$ node ~/lab/rr/requester.mts a 3000 tea milk
tea timeout cid=3fdda788-7526-49f4-8eb9-5b84c11880b0 after 3002ms
milk timeout cid=93de2933-e402-43b9-891e-d132ef3a9bdc after 3001ms
```

`pkill -f` sends SIGTERM to the process whose command line matches, and the responder leaves its group cleanly; the `while` waits until it has exited, and gives up after 30 tries. The requester waited three seconds, gave up and exited 0: a clean timeout, the caller's code decides what to do next (show "price unavailable", retry, fall back to a cached price).

But the two requests are still in `price-requests`. A log does not know that their sender has given up; it keeps records for the retention period whether or not anyone wants them. Start the responder again:

```console runnable
$ node ~/lab/rr/responder.mts > ~/lab/rr/responder.log 2>&1 &

$ w=0; until grep -q 'milk: answered' ~/lab/rr/responder.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/rr/responder.log
price service running, delay 0 ms, mode all
3fdda788-7526-49f4-8eb9-5b84c11880b0 tea: answered on price-replies-a
93de2933-e402-43b9-891e-d132ef3a9bdc milk: answered on price-replies-a
```

It resumed from its group's committed offset and answered both: work for nobody. The next run of instance `a` finds the two replies waiting in its topic:

```console runnable
$ node ~/lab/rr/requester.mts a 5000 coffee
dropped a reply nobody is waiting for: cid=3fdda788-7526-49f4-8eb9-5b84c11880b0
dropped a reply nobody is waiting for: cid=93de2933-e402-43b9-891e-d132ef3a9bdc
coffee 600 cid=3aeffce3-c097-48f1-82a1-56783bf31917 16ms
```

The correlation ids are what saved it: without them, the first reply on the topic, the stale tea price, would have been taken for the answer to "coffee". Matching by id, never by order, is the rule.

On a queue with per-message expiry, or on a broker that drops a reply when its requester disconnects, these stale requests would have vanished. On a log, the responder has to decide. That is what the `deadline` header is for: the requester says until when an answer is useful, and the responder skips requests past it. Stop it, send a request nobody will answer in time, and start it in `fresh` mode:

```console runnable
$ pkill -f '^node .*responder[.]mts'; w=0; while pgrep -f '^node .*responder[.]mts' >/dev/null && [ $w -lt 30 ]; do w=$((w+1)); sleep 1; done

$ node ~/lab/rr/requester.mts a 2000 milk
milk timeout cid=63200cb9-c47a-4f97-bf41-1734349f1fe6 after 2001ms

$ node ~/lab/rr/responder.mts 0 fresh > ~/lab/rr/responder.log 2>&1 &

$ w=0; until grep -q 'past its deadline' ~/lab/rr/responder.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/rr/responder.log
price service running, delay 0 ms, mode fresh
63200cb9-c47a-4f97-bf41-1734349f1fe6 milk: past its deadline, skipped
```

No reply was sent. The deadline compares two machines' clocks, the requester's and the responder's, so it needs clocks that agree to well within the timeout; a margin of a second or so is usual.

## A slow responder

The responder answers in `eachMessage`, one record at a time per partition. Make every answer take 1.5 seconds and ask for two prices with a 2-second timeout:

```console runnable
$ pkill -f '^node .*responder[.]mts'; w=0; while pgrep -f '^node .*responder[.]mts' >/dev/null && [ $w -lt 30 ]; do w=$((w+1)); sleep 1; done

$ node ~/lab/rr/responder.mts 1500 > ~/lab/rr/responder.log 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group price-service --state 2>/dev/null | grep -q Stable || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ node ~/lab/rr/requester.mts a 2000 tea coffee
tea 450 cid=8a777484-034f-4b91-8086-7022fb860a77 1522ms
coffee timeout cid=9bd604d9-7b19-48f2-9d50-1d860cb619f7 after 2001ms
dropped a reply nobody is waiting for: cid=9bd604d9-7b19-48f2-9d50-1d860cb619f7
```

Tea took 1.5 seconds and made it. Coffee was behind tea in the same partition, so its answer started only after tea's finished and arrived at about 3 seconds, after the requester had given up at 2. The results print only once both have settled, so the `dropped` line for coffee's late reply, which came during the requester's 2-second linger, is last. That is **head-of-line blocking**: one slow request delays every request behind it in its partition. More partitions and more responder instances spread requests, but within a partition the order is strict; share groups, which hand records of one partition to several consumers, remove that limit for work queues ([[share-groups]]).

```console runnable
$ pkill -f '^node .*responder[.]mts'
```

## Many requester instances

One reply topic per instance, as here, is the simplest correct design: each instance reads only its own replies. It costs a topic per instance, created when an instance starts and deleted when it goes, which an autoscaling service turns into a stream of topic creations and leftovers. Spring's documentation describes the alternatives:

- **A shared reply topic, a group per instance.** "When configuring with a single reply topic, each instance must use a different `group.id`. In this case, all instances receive each reply, but only the instance that sent the request finds the correlation ID." Correct, and every instance reads every reply: with twenty instances, nineteen twentieths of the reading is wasted.
- **A reply partition per instance.** "An alternative is to set the `KafkaHeaders.REPLY_PARTITION` and use a dedicated partition for each instance." The request carries the partition number in a header, the responder produces to that partition, and the requester reads only it. "In this case, though, the reply container must not use Kafka's group management feature and must be configured to listen on a fixed partition": the instance assigns itself its partition by hand, and something must hand out the numbers so no two instances share one.

And in every design, the requester must survive a duplicate reply (Kafka is at-least-once, and a responder that crashed before committing answers again): the `pending` map does, since a second reply finds no one waiting.

## Why it fights the log

Put together, the costs are the log doing what it is designed to do:

- **Requests outlive their requesters.** Retention keeps them; a responder that was down answers them all when it comes back. Deadlines patch it.
- **Order per partition** becomes head-of-line blocking for independent requests.
- **Nobody says "no one is listening".** A request to a topic without a responder is stored and waits; the requester learns only from its timeout. (NATS answers that case at once, below.)
- **The reply address is managed by hand**: topics or partitions per instance, created, assigned and cleaned up.
- **Rebalances pause the responder.** When a responder instance joins or leaves, its group rebalances, and requests can wait for seconds ([[rebalancing]]); a stateless HTTP service behind a load balancer has no such pause.
- **Latency is four hops through a disk log** for what is often a lookup.

## What to use instead

- **Ask the owner directly**, over HTTP or gRPC, when you need an answer now and the owner must be up anyway. It is simpler, faster and has timeouts, retries and load balancing that every platform already provides.
- **Keep a local copy**, when the question is a lookup: event-carried state (the first lesson) or a read model (the third) answers "what does tea cost" from your own data, with no round trip and no dependency on the price service being up.
- **Ask a Streams application's state**, when the answer is a computed table: interactive queries answer from the store that already holds it ([[streams-state-and-windows]]).
- **Make it asynchronous**, when the answer can come later: the request becomes a command, the reply an event, and the requester reacts when it arrives instead of waiting, as the orchestrated saga of the previous lesson does. The correlation id stays; the waiting goes.
- **Use a broker built for it**, when you want request-reply over messaging: RabbitMQ and NATS do it natively.

Kafka request-reply is worth it when the request must be durable and auditable, must survive the responder being down for a while, or when the responder is a Kafka-native batch worker that answers in its own time: then the log's habits are features, and a deadline and a correlation id are all you add.

## How others do it

The module's patterns on other systems, from their own documentation:

| | Request-reply | Event sourcing | Read models and state transfer |
| --- | --- | --- | --- |
| **Kafka** | reply topics or partitions, a correlation id header, client timeouts (this lesson) | a topic per kind of entity with infinite retention; no read by entity, no conditional append | compacted topics, Streams tables, interactive queries |
| **RabbitMQ** | direct reply-to: the `amq.rabbitmq.reply-to` pseudo-queue, no reply queue | not an event store; RabbitMQ streams keep a replayable log | queues per consumer; a stream for replay |
| **NATS** | built in: a per-request `_INBOX.` subject, a timeout, an immediate "no responders" | JetStream streams with per-subject reads, and a publish that is stored only if the subject's last sequence is the expected one | JetStream KV for current state |
| **KurrentDB** | not a messaging system | a stream per entity, reads by stream, appends with an expected revision | subscriptions and projections |
| **Redpanda** | as Kafka: it is the Kafka API | as Kafka | as Kafka |
| **Azure Service Bus** | `ReplyTo` and `CorrelationId` properties; `ReplyToSessionId` lets requesters share one reply queue | a queue, not an event store | a topic with a subscription per reader |

- **RabbitMQ.** The requester consumes from the `amq.rabbitmq.reply-to` pseudo-queue, "used in `basic.consume` and the `reply-to` property as if it were a queue", and the broker delivers replies straight to the requester's channel, because creating even an "unreplicated queue is relatively expensive" compared with receiving a reply. The other side of the bargain is the opposite of Kafka's: the page says direct reply-to "has at-most-once delivery semantics for replies". Over AMQP 0.9.1, replies are "dropped if the client that published the request disconnects", and the requester must consume in automatic-acknowledgement mode and use the same connection and channel to consume and to publish the request. The correlation id is the AMQP `correlation-id` (or `correlation_id`) property ([Direct Reply-To](https://www.rabbitmq.com/docs/direct-reply-to)). The lab's add-on runs RabbitMQ 4.0.5, which has direct reply-to over AMQP 0.9.1; RabbitMQ 4.2 added it for AMQP 1.0. [[rabbitmq-compared]] runs RabbitMQ hands-on.
- **NATS.** Request-reply is part of the core protocol: the reply subject is "called an inbox, and clients generate it under the reserved _INBOX. prefix", one per request, so no correlation bookkeeping is needed. A request to a subject with no subscribers gets an immediate reply with a 503 status, "the server knows immediately that nobody can answer", which clients report as a distinct error rather than a timeout. A plain request returns the first reply; queue groups spread requests across responder instances. Core NATS is at-most-once and keeps nothing, so there are no stale requests ([NATS request-reply](https://docs.nats.io/learn/core-nats/request-reply)); [[nats-jetstream-compared]] runs it. For the second lesson's lost update, JetStream has the conditional append Kafka lacks: a message published with the header `Nats-Expected-Last-Subject-Sequence` is stored only "if the last sequence for this subject matches this value" ([JetStream headers](https://docs.nats.io/reference/jetstream/api/headers)), so a subject per entity gives optimistic concurrency.
- **KurrentDB**, the event store called EventStoreDB until its 25.0 release ([upgrade guide](https://docs.kurrent.io/server/v26.0/quick-start/upgrade-guide)), is built for the second lesson's pattern. Each entity has its own stream, read directly by name, so loading acct-1 does not scan anyone else's events. An append can carry the stream state it expects, such as `StreamState.streamRevision(long revision)`, "Stream should be at specific revision", and if the stream has moved on "an exception will be thrown": "This check can be used to implement optimistic concurrency", the conditional append Kafka lacks. Two appends of an event with the same id in quick succession are deduplicated: KurrentDB will "only append one of the events to the stream" ([appending events](https://docs.kurrent.io/clients/java/v1.2/appending-events)). The two can be paired: the event store as the system of record, Kafka to distribute the events.
- **Redpanda** speaks the Kafka protocol, so every pattern and every limit in this module carries over unchanged ([[redpanda-compared]]).
- **The cloud queues** build request-reply into the message or a client library. In Azure Service Bus the request's `ReplyTo` names the reply queue, the responder "copies the MessageId of the handled message into the CorrelationId property of the reply message", and `ReplyToSessionId` enables multiplexed replies, "allowing several publishers to share a reply queue", each waiting for its own session ([Service Bus messages](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-messages-payloads)). For Amazon SQS, the Java Temporary Queue Client gives each request a temporary queue for its reply and maps them onto one real queue, without an SQS API call per temporary queue ([SQS temporary queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-temporary-queues.html)). Both are queues, not logs: a reply is deleted once it is handled, and neither is an event store.

When you would pick each: **NATS** for request-reply between services that need it fast and can lose a reply; **RabbitMQ**'s direct reply-to for RPC beside existing AMQP messaging; **Service Bus** or **SQS** for request-reply between services already on that cloud's queues; **KurrentDB** or a database with an outbox as the system of record for an event-sourced domain with per-entity rules; **Kafka** for distributing events to many consumers, carried state, read models and long replayable history.

## When you would use each pattern, and when not

| Pattern | Use it when | Avoid it when |
| --- | --- | --- |
| **Event notification** | consumers only need to know that something changed; the data is large or sensitive; coupling must stay minimal | every consumer would call back for the data anyway, or must work while the source is down |
| **Event-carried state transfer** | many services read the same reference data and must keep working without its owner | the data must be exactly current at the moment of use, or must not be copied |
| **Event sourcing** | the history is the business (ledgers, orders, audits), temporal queries matter, many read models come from one truth | the domain is CRUD, nobody asks about the past, or the team cannot keep event schemas compatible for years |
| **CQRS** | reads and writes differ sharply in shape or load, on a specific part of the system | everywhere else; Fowler: "for most systems CQRS adds risky complexity" |
| **Saga, choreography** | a short flow across a few services, each owning its step | a long flow with timeouts and many branches that nobody can draw any more |
| **Saga, orchestration** | long or branching flows, timeouts, a need to see each instance's state | a two-step flow where a central coordinator is overhead |
| **Request-reply on Kafka** | the request must be durable and survive the responder being down; the answer may take a while | a lookup that needs an answer in milliseconds; use HTTP, a local copy, or NATS |
| **Transactional outbox** | a service must change its database and publish, atomically | the service has no database of its own, or already writes events as its record (event sourcing) |
| **Idempotent consumer** | always, wherever delivery is at-least-once, which is everywhere above | never skip it |

```mistakes
- **Matching replies by order instead of correlation id.** A stale or duplicate reply is taken for the answer.
- **A requester without a timeout.** A request nobody answers waits for ever; Kafka never says no one is listening.
- **Sharing one reply topic and one group among instances.** Each reply goes to one member, often not the one waiting.
- **No deadline on requests.** A responder that comes back answers every request its clients gave up on.
- **Sending before the reply consumer is assigned.** The group's first join takes seconds and eats the timeout.
- **Request-reply for hot lookups.** Four hops through a log; keep a local copy or call the owner.
- **Silence for errors.** Answer an unknown request with an error; a requester cannot tell silence from slowness.
```

## Practice

```quiz
id: rr-cid
question: Why does every request carry a correlation id that the responder copies onto its reply?
options:
  - Kafka needs it to route the reply
  - text: So the requester can match each reply to its request, and drop replies it is not waiting for
    correct: true
  - It makes the reply exactly-once
  - It chooses the reply partition
explain: Replies can arrive late, twice, out of order, or from an earlier run; only the id says which request they answer.
```

```quiz
id: rr-stale
question: The responder was down while three requesters timed out. It starts again. What happens on Kafka, unless something prevents it?
options:
  - The requests were deleted when the requesters timed out
  - text: It answers all three requests, though nobody is waiting for the replies
    correct: true
  - The broker rejects the old requests
  - It answers only the newest
explain: The log keeps requests for the retention period. A deadline header lets the responder skip them.
```

```quiz
id: rr-hol
question: Every answer takes 1.5 seconds. Two requests land in the same partition, each with a 2-second timeout. What happens to the second?
options:
  - It is answered in parallel and arrives at about 1.5 seconds
  - text: It is answered after the first, at about 3 seconds, after its requester has given up
    correct: true
  - It is never answered
  - Kafka moves it to another partition
explain: 'One consumer handles a partition''s records in order: head-of-line blocking.'
```

```quiz
id: rr-shared
question: Several instances share one reply topic. What does Spring's documentation require of them?
options:
  - One group id for all of them
  - text: A different group id per instance, so each receives every reply and keeps only those with its correlation ids
    correct: true
  - A transactional producer
  - Nothing; Kafka routes replies to the right instance
explain: The alternatives are a reply topic per instance or a fixed reply partition per instance, assigned by hand.
```

```quiz
id: rr-nats
question: What does NATS do with a request sent to a subject nobody subscribes to?
options:
  - Stores it until a responder appears
  - text: Answers at once with a 503 "no responders" status, which the client reports apart from a timeout
    correct: true
  - Drops it silently and lets the client time out
  - Sends it to a dead-letter subject
explain: Kafka has no equivalent; a request to a topic with no consumer just waits in the log.
```

```quiz
id: rr-instead
question: A product page needs the current price of an item on every view. Which design is usually best?
options:
  - Request-reply over Kafka for each view
  - text: A local copy of prices kept from event-carried state, or an HTTP call to the price service
    correct: true
  - Event sourcing the product page
  - A saga per page view
explain: A lookup on every view is the case request-reply on a log handles worst.
```

```quiz
id: rr-kurrent
question: What does KurrentDB offer an event-sourced service that a Kafka topic does not?
options:
  - Higher throughput
  - text: A stream per entity read directly, and an append that fails if the stream is not at the expected revision
    correct: true
  - Exactly-once delivery to every consumer
  - Compaction of old events
explain: Optimistic concurrency is the fix for the second lesson's lost update.
```

```task
id: rr-roundtrip
title: A round trip
goal: |
  `~/lab/rr` holds the lesson's `responder.mts` and `requester.mts`, and the topics `price-requests` and `price-replies-t1` exist. Start the responder in the background (default delay and mode), with its output in `~/lab/rr/responder.log`, and wait until its group `price-service` is `Stable`. Then, as instance `t1` with a timeout of 5000 ms, ask for the prices of `tea` and `milk`, saving the requester's output to `~/lab/rr/t1.txt`.
setup: |
  @include shared/edp.sh
  stop_programs
  labdir rr
  @include shared/rr.sh
  drop_group price-service
  drop_group requester-t1
  fresh_topic price-requests 1
  fresh_topic price-replies-t1 1
folder: /home/learner/lab/rr
hints:
  - "`node ~/lab/rr/responder.mts > ~/lab/rr/responder.log 2>&1 &`, then a bounded `until` loop on `kafka-consumer-groups.sh --describe --group price-service --state`."
  - "`node ~/lab/rr/requester.mts t1 5000 tea milk > ~/lab/rr/t1.txt`"
checks:
  - name: t1.txt has both prices, each with a correlation id
    run: grep -v '^dropped' /home/learner/lab/rr/t1.txt
    match: 'tea 450 cid=[0-9a-f-]{36} [0-9]+ms\nmilk 120 cid=[0-9a-f-]{36} [0-9]+ms'
  - name: price-replies-t1 holds two replies, carrying the same correlation ids
    run: |
      a=$(kcat -b localhost:9092 -C -t price-replies-t1 -o beginning -e -q -f '%h\n' 2>/dev/null | tr ',' '\n' | sed -n 's/^correlation-id=//p' | sort)
      b=$(grep -o 'cid=[0-9a-f-]*' /home/learner/lab/rr/t1.txt | cut -d= -f2 | sort)
      echo "$a" | grep -c .
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: |
      2
      same
solution: |
  node ~/lab/rr/responder.mts > ~/lab/rr/responder.log 2>&1 &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group price-service --state 2>/dev/null | grep -q Stable || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  node ~/lab/rr/requester.mts t1 5000 tea milk > ~/lab/rr/t1.txt
```

```task
id: rr-deadline
title: Time out, then skip the stale request
goal: |
  No responder is running. As instance `t2`, ask for the price of `coffee` with a timeout of 2000 ms, saving the output to `~/lab/rr/t2.txt`; it will time out. Then start the responder in `fresh` mode (delay 0) in the background, with its output in `~/lab/rr/responder.log`, and wait until it has skipped the stale request. No reply may reach `price-replies-t2`.
setup: |
  @include shared/edp.sh
  stop_programs
  labdir rr
  @include shared/rr.sh
  drop_group price-service
  drop_group requester-t2
  fresh_topic price-requests 1
  fresh_topic price-replies-t2 1
folder: /home/learner/lab/rr
hints:
  - "`node ~/lab/rr/requester.mts t2 2000 coffee > ~/lab/rr/t2.txt`"
  - "`node ~/lab/rr/responder.mts 0 fresh > ~/lab/rr/responder.log 2>&1 &`, then wait, bounded, for `past its deadline` in the log."
checks:
  - name: t2.txt shows a clean timeout with a correlation id
    run: cat /home/learner/lab/rr/t2.txt
    match: 'coffee timeout cid=[0-9a-f-]{36} after [0-9]+ms'
  - name: the responder skipped exactly that request
    run: |
      cid=$(grep -o 'cid=[0-9a-f-]*' /home/learner/lab/rr/t2.txt | cut -d= -f2)
      grep -c "^$cid coffee: past its deadline, skipped$" /home/learner/lab/rr/responder.log
    expect: "1"
    within: 60
  - name: price-replies-t2 is empty after the responder ran
    run: grep -q 'past its deadline' /home/learner/lab/rr/responder.log && kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic price-replies-t2 2>/dev/null
    expect: "price-replies-t2:0:0"
solution: |
  node ~/lab/rr/requester.mts t2 2000 coffee > ~/lab/rr/t2.txt
  node ~/lab/rr/responder.mts 0 fresh > ~/lab/rr/responder.log 2>&1 &
  w=0; until grep -q 'past its deadline' ~/lab/rr/responder.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```
