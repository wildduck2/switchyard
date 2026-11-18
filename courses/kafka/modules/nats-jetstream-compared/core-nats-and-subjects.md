---
id: core-nats-and-subjects
title: Core NATS and subjects
summary: "NATS is two systems in one server. Core NATS routes each message to whoever is subscribed at that instant and keeps nothing: at most once, no topics to create, subjects with wildcards, queue groups for load balancing and request-reply built in. JetStream, the next four lessons, adds storage on top. This lesson meets nats-server 2.15.3 and the nats CLI beside Kafka, and runs a fan-out, a work split and a request through both."
minutes: 35
objectives:
  - Connect the nats CLI to the lab server by default, with --server, NATS_URL and a context, and read nats account info
  - Publish and subscribe on subject hierarchies with the * and > wildcards, and see a message with no subscriber vanish
  - Share a subject between queue-group subscribers next to a plain subscriber, and set it against a consumer group on a one-partition topic
  - Make a request to a nats reply service, see the no-responders answer, and explain why request-reply fights a Kafka log
sources:
  - title: "NATS docs: what is NATS"
    url: https://docs.nats.io/nats-concepts/what-is-nats
  - title: "NATS docs: subject-based messaging"
    url: https://docs.nats.io/nats-concepts/subjects
  - title: "NATS docs: publish-subscribe"
    url: https://docs.nats.io/nats-concepts/core-nats/publish-subscribe/pubsub
  - title: "NATS docs: queue groups"
    url: https://docs.nats.io/nats-concepts/core-nats/queue-groups/queue
  - title: "NATS docs: request-reply"
    url: https://docs.nats.io/nats-concepts/core-nats/request-reply/reqreply
  - title: "NATS docs: the nats CLI"
    url: https://docs.nats.io/using-nats/nats-tools/nats_cli
  - title: "natscli v0.5.1 source: sub, pub, request and reply commands"
    url: https://github.com/nats-io/natscli/tree/v0.5.1/cli
  - title: "Kafka design: the consumer"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "NATS client protocol"
    url: https://docs.nats.io/reference/reference-protocols/nats-protocol
    kind: spec
    note: The whole core protocol is a dozen text verbs (PUB, SUB, MSG, HPUB...); reading it explains why a client library is so small.
  - title: "natscli README"
    url: https://github.com/nats-io/natscli
    kind: tool
    note: Install notes and the full command tree of the CLI this module uses.
  - title: "NATS by Example"
    url: https://natsbyexample.com
    kind: guide
    note: Short runnable programs for every pattern in this module, in several client languages; maintained by Synadia, the company behind NATS.
---

## Two systems in one binary

[[what-event-streaming-is]] put NATS JetStream in the landscape table as "log or queue, by retention policy". This module runs it. NATS is an open-source messaging system (Apache 2.0, a CNCF project), written in Go, shipped as one static `nats-server` binary of a few tens of megabytes. Synadia is the company that employs most of its maintainers and sells a managed service; this module names their posts as vendor sources wherever it uses them.

NATS has two layers, and keeping them apart is most of understanding it:

- **Core NATS** moves messages and stores none. A publisher sends a message to a **subject**, a dotted string such as `orders.eu.created`. The server hands it to every client subscribed to a matching subject *at that moment*, and forgets it. The docs call it "at most once": "Messages with no subscribers to their subject are automatically discarded." No topic is created first, nothing is on disk, and a subscriber that was offline never sees what it missed.
- **JetStream**, built into the same server since 2.2 and turned on with `-js`, adds **streams** that capture subjects to disk, **consumers** that track who has read what, and a key-value store and an object store built on streams. The next four lessons are JetStream.

Kafka has only the second kind. Every Kafka record is written to a partition before anyone can read it; there is no "deliver if someone is listening" mode. So this lesson compares the one thing Kafka cannot do with what Kafka does instead.

## The add-on

This module's sandbox adds the `nats` add-on: nats-server 2.15.3 with JetStream on, and the `nats` CLI 0.5.1. Every lesson starts with an empty NATS server, as it starts with an empty Kafka: the reset deletes the streams, consumers and buckets, and the CLI's settings in `~/.config/nats`.

| | Kafka in this lab | NATS in this lab |
| --- | --- | --- |
| Client port | 9092 (Kafka protocol) | 4222 (the NATS text protocol) |
| Runs as | the learner | the learner |
| Command-line tool | `kafka-*.sh`, `kcat` | `nats` (one binary, every operation) |
| Data | `/var/lib/kafka/data` | `/var/lib/nats` (JetStream's store) |
| Started with | `kafka-server-start.sh` and `server.properties` | `nats-server -js` with its store directory |

```console runnable
$ nats-server --version
nats-server: v2.15.3

$ nats --version
0.5.1
```

Now ask the server who you are. `nats account info` connects, prints the connection, and asks JetStream for the account's limits:

```console runnable
$ nats account info
Account Information

                           User: 
                        Account: $G ($G)
                 System Account: false
                        Expires: never
                      Client ID: 6
                      Client IP: 127.0.0.1
                            RTT: 101µs
              Headers Supported: true
                Maximum Payload: 1.0 MiB
                  Connected URL: nats://127.0.0.1:4222
              Connected Address: 127.0.0.1:4222
            Connected Server ID: NC4YTNB4LYFJKVXVPNORRJHJZO3KLVQ3XGWX2WGUUIOWPX2TYARAEOH2
       Connected Server Version: 2.15.3
                 TLS Connection: no

JetStream Account Information:

Account Usage:

                        Storage: 0 B
                         Memory: 0 B
                        Streams: 0
                      Consumers: 0

Account Limits:

            Max Message Payload: 1.0 MiB

  Tier: Default:

      Configuration Requirements:

        Stream Requires Max Bytes Set: false
         Consumer Maximum Ack Pending: Unlimited

      Stream Resource Usage Limits:

                               Memory: 0 B of Unlimited 
                    Memory Per Stream: Unlimited
                              Storage: 0 B of Unlimited 
                   Storage Per Stream: Unlimited
                              Streams: 0 of Unlimited
                            Consumers: Unlimited
```

- **`User:`** is empty: the lab's server has no authentication configured, so the CLI connected without a user name.
- **`Connected URL: nats://127.0.0.1:4222`**: no `--server` was given, and the CLI fell back to the NATS default, `nats://127.0.0.1:4222`, which is where the lab's server listens. That is why this module's commands carry no server flag.
- **`Account: $G`**: NATS separates tenants into **accounts**, each with its own subject space. A server with no accounts configured puts everyone in the global account `$G`. Kafka has no such layer; [[security]] showed ACLs and prefixes instead.
- **`Maximum Payload: 1.0 MiB`**: the server's `max_payload`. The docs: "The size is set to 1 MB by default, but can be increased up to 64 MB". Kafka's default `message.max.bytes` is also about 1 MB.
- **`Headers Supported: true`**: NATS messages carry headers since 2.2; JetStream uses them for deduplication in the fourth lesson.
- **`Client ID`, `RTT`, `Connected Server ID`**: this connection's number on the server, the round trip of a ping, and the server's own random id. All three differ on every run.
- **The JetStream section**: `Streams: 0`, `Consumers: 0`. The reset left nothing behind. Every limit under `Tier: Default` reads `Unlimited`: the lab's server sets no JetStream limits on the account, so memory, storage, streams and consumers are bounded only by the machine.

### Pointing the CLI somewhere else

Three ways, from the CLI's README: the `--server` (`-s`) flag, the `NATS_URL` environment variable, or a **context**, a named set of connection settings saved under `~/.config/nats/context/`. A context is how you keep a lab, a staging and a production server apart without retyping URLs:

```console runnable
$ nats context add lab --server nats://localhost:4222 --description "The lab server" --select
NATS Configuration Context "lab"

  Description: The lab server
  Server URLs: nats://localhost:4222
         Path: /home/learner/.config/nats/context/lab.json
   Connection: OK

$ nats context ls
╭───────────────────────╮
│     Known Contexts    │
├──────┬────────────────┤
│ Name │ Description    │
├──────┼────────────────┤
│ lab* │ The lab server │
╰──────┴────────────────╯
```

- **`Connection: OK`**: the CLI connected with the new settings to check that they work. **`Path`** is the JSON file the context is saved in.
- **`--server`**: the global flag, saved into the context instead of used once.
- **`--select`**: makes `lab` the default; the `*` in the list marks it. Every later `nats` command uses it until you select another.
- **`--context NAME`** on any command uses a context once without selecting it.

Kafka's tools have no such store: each `kafka-*.sh` takes `--bootstrap-server`, and settings go in a `--command-config` file.

## Subjects and wildcards

A subject is a string of tokens separated by dots. There is nothing to create: publishing to `orders.eu.created` is legal the first time anyone uses it. Subscribers can use two wildcards:

- **`*`** matches exactly one token: `orders.*.created` matches `orders.eu.created` and `orders.us.created`, not `orders.eu.paid`.
- **`>`** matches one or more tokens and only at the end: `orders.>` matches everything below `orders`.

The docs advise "a maximum of 16 tokens and the subject length to less than 256 characters", the first tokens as a namespace and the last as identifiers, and warn against encoding every detail: `orders.online.store123.order171711` rather than a subject with a dozen tokens.

Subscribe to everything under `orders` in the background, then publish to five subjects:

```sh runnable
mkdir -p ~/lab/nats
rm -f ~/lab/nats/all.txt
nats sub 'orders.>' --count 4 --wait 10s > ~/lab/nats/all.txt 2>&1 &
i=0; until grep -q Subscribing ~/lab/nats/all.txt || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
nats pub orders.eu.created "order 1"
nats pub orders.us.created "order 2"
nats pub orders.eu.paid "order 1 paid"
nats pub invoices.eu.created "invoice 7"
nats pub orders.eu.shipped.express "order 1 shipped"
wait
cat ~/lab/nats/all.txt
```

```text
00:01:02 Published 7 bytes to "orders.eu.created"
00:01:02 Published 7 bytes to "orders.us.created"
00:01:02 Published 12 bytes to "orders.eu.paid"
00:01:02 Published 9 bytes to "invoices.eu.created"
00:01:02 Published 15 bytes to "orders.eu.shipped.express"
00:01:02 Subscribing on orders.> 
[#1] Received on "orders.eu.created"
order 1


[#2] Received on "orders.us.created"
order 2


[#3] Received on "orders.eu.paid"
order 1 paid


[#4] Received on "orders.eu.shipped.express"
order 1 shipped
```

What the block does, line by line:

- **`nats sub 'orders.>'`**: a core NATS subscription. The quotes keep the shell from reading `>` as a redirection.
- **`--count 4`**: quit after four messages. **`--wait 10s`**: quit after ten seconds with no message. Together they bound the command: it ends either way. Every subscription in this module carries `--wait`, and `--count` where the number is known, because a `nats sub` with neither runs until you press Ctrl-C.
- **`> ~/lab/nats/all.txt 2>&1 &`**: in the background, stdout and stderr to a file. **`rm -f`** first, so a file left by an earlier run cannot end the wait below too early.
- **The `until` loop**: waits up to five seconds for the subscriber's `Subscribing on` line, so the publishes do not start before it is listening. It is bounded, as every wait loop in this course is.
- **`nats pub SUBJECT BODY`**: one message, then the CLI exits.
- **`wait`**: waits for the background subscriber to finish.

The first five lines are the publishers', one each on stderr. The rest is the subscriber's file:

- **The time prefix**: the CLI logs to stderr with a clock time; stdout carries the messages.
- **`[#N] Received on "SUBJECT"`**: a counter and the subject the message was *published* to. The wildcard matched; the subject stays exact.
- **`invoices.eu.created` is missing**: no match. And `orders.eu.shipped.express` is there, because `>` spans two tokens.

Now the property that defines core NATS. Publish with nobody listening, then subscribe:

```console runnable
$ nats pub orders.eu.created "order 3"
00:01:02 Published 7 bytes to "orders.eu.created"

$ nats sub 'orders.>' --count 1 --wait 3s
00:01:02 Subscribing on orders.> 
```

The subscriber printed its `Subscribing on` line and nothing else, and quit when `--wait 3s` passed with no message. "Published" means the server accepted it, not that anyone got it. `order 3` is gone; no setting brings it back. That is core NATS's contract, and the reason JetStream exists.

`--raw` (`-r`) prints only the bodies, which is what scripts often want. On a core subscription it also drops the CLI's log lines, the `Subscribing on` line included, and that line is the only sign that the subscriber is listening. So a script that must publish after the subscriber is ready leaves `--raw` out, waits for the line in the log, and picks the bodies out itself:

```sh runnable
rm -f ~/lab/nats/created.txt ~/lab/nats/created.log
nats sub 'orders.*.created' --count 2 --wait 10s > ~/lab/nats/created.txt 2>~/lab/nats/created.log &
i=0; until grep -q Subscribing ~/lab/nats/created.log || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
nats pub orders.eu.created "order 4" 2>/dev/null
nats pub orders.eu.paid "order 4 paid" 2>/dev/null
nats pub orders.us.created "order 5" 2>/dev/null
wait; grep '^order' ~/lab/nats/created.txt
```

```text
order 4
order 5
```

- **`2>~/lab/nats/created.log`**: the subscriber's log, with its `Subscribing on` line, in a file of its own; the `until` loop waits for that line as in the first block. **`rm -f`** first, so an old log cannot end the wait early.
- **`2>/dev/null`** on each `pub`: hides the publishers' `Published` lines.
- **`grep '^order'`**: the bodies, without the `[#N] Received on` lines and the blank lines between messages.

`orders.*.created` took the two `created` messages and skipped `paid`.

### The same routing in Kafka

Kafka has no subjects inside a topic. A topic is the unit you subscribe to; within it, the **key** picks a partition, never a reader. The nearest things to subject routing are:

- **Several topics and a pattern subscription.** A consumer can subscribe to every topic matching a regular expression. The console consumer's `--include` takes one:

```console runnable
$ for t in orders.eu.created orders.us.created orders.eu.paid; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1 2>/dev/null; done
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.eu.created.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.us.created.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.eu.paid.

$ echo "order 1" | kcat -b localhost:9092 -P -t orders.eu.created

$ echo "order 2" | kcat -b localhost:9092 -P -t orders.us.created

$ echo "order 1 paid" | kcat -b localhost:9092 -P -t orders.eu.paid

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'orders\..*\.created' --from-beginning --timeout-ms 8000 2>/dev/null | sort
order 1
order 2
```

- **`WARNING: Due to limitations in metric names...`**: Kafka's metric names turn `.` into `_`, so `orders.eu.created` and `orders_eu_created` would report as the same topic. `kafka-topics.sh` warns for every name with a period, on standard output, which is why `2>/dev/null` did not hide it. Using dots throughout, as here, is safe.
- **`--include REGEX`**: a Java regular expression over topic names, so the dots are escaped. The regex is matched against topics that exist; a pattern subscription picks up new matching topics at the next metadata refresh (`metadata.max.age.ms`, five minutes by default), not instantly.
- **`2>/dev/null`**: hides the console consumer's stderr. Every console consumer first prints a notice that the KIP-848 rebalance protocol is production-ready and that `group.protocol=consumer` turns it on: the tool still uses the classic group protocol by default ([[rebalancing]] covers the new one). When `--timeout-ms` ends the read it logs `ERROR Error processing message, terminating consumer process` with a `TimeoutException`, then `Processed a total of 2 messages`; that is how the tool ends a bounded read, not a failure.
- **`sort`**: two topics are two partitions; Kafka orders records only within a partition.

The difference in cost: a NATS subject is free and "Subjects are ephemeral resources, which will disappear when no longer subscribed to"; the docs say the server handles "10s of millions" of them. A Kafka topic is partitions with segment files, replicas and metadata in the controller quorum; [[topic-design]] counted what a topic costs and why one topic per order is wrong. So the Kafka design is usually one topic `orders` with the region and the event type in the record (a header or the value), and every consumer reads everything and filters. In NATS the filter is the subscription.

## Queue groups

By default every matching subscriber gets every message: a **fan-out**. Give subscribers the same **queue group** name and the group behaves as one subscriber: "only one randomly chosen subscriber of the queue group will consume a message each time". Nothing is configured on the server; "Queue groups are defined by the application and their queue subscribers". A plain subscriber next to the group still gets everything.

Two workers in the group `billing`, plus an auditor outside it:

```sh runnable
rm -f ~/lab/nats/w1.* ~/lab/nats/w2.* ~/lab/nats/audit.*
nats sub orders.eu.created --queue billing --wait 6s > ~/lab/nats/w1.txt 2>~/lab/nats/w1.log &
nats sub orders.eu.created --queue billing --wait 6s > ~/lab/nats/w2.txt 2>~/lab/nats/w2.log &
nats sub orders.eu.created --wait 6s > ~/lab/nats/audit.txt 2>~/lab/nats/audit.log &
i=0; until [ "$(cat ~/lab/nats/w1.log ~/lab/nats/w2.log ~/lab/nats/audit.log 2>/dev/null | grep -c Subscribing)" = 3 ] || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
nats pub orders.eu.created "order {{Count}}" --count 10 2>/dev/null
wait
grep -c '^order' ~/lab/nats/w1.txt ~/lab/nats/w2.txt ~/lab/nats/audit.txt
```

```text
/home/learner/lab/nats/w1.txt:4
/home/learner/lab/nats/w2.txt:6
/home/learner/lab/nats/audit.txt:10
```

- **`--queue billing`**: join the queue group `billing` on that subject.
- **No `--raw`**: each subscriber needs its `Subscribing on` line in its log, so the loop can wait until all three are listening. The loop gives up after 50 tries, five seconds, so a subscriber that never starts cannot hang the block.
- **`--count 10`** on `pub`: publish ten messages. **`{{Count}}`** is a template the CLI fills in with the message's number, 1 to 10. The CLI's other templates are `{{ID}}` (a unique id), `{{Time}}`, `{{TimeStamp}}`, `{{Unix}}`, `{{UnixNano}}` and `{{Random min max}}`. Above 20 messages the CLI draws a progress bar instead of a line per message.
- **No `--count` on the subscribers**: neither worker knows how many it will get, so only `--wait 6s` ends them.
- **`grep -c '^order'`**: counts the body lines in each file, leaving out the `[#N] Received on` lines and the blank ones.

The two workers split the ten between them, at random, and the auditor got all ten. Run it again and the split changes. Start a third worker and it takes a share at once, with no rebalance: the server picks a member per message. Stop one and the others take its share from the next message on. What a stopped worker had *received but not finished* is lost: core NATS has no acknowledgement.

### The same split in Kafka

A Kafka consumer group splits **partitions**, not messages. With one partition, one member reads everything and the other waits:

```sh runnable
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic billing-jobs --partitions 1
for n in 1 2 3 4 5 6 7 8 9 10; do echo "order $n"; done | kcat -b localhost:9092 -P -t billing-jobs
kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic billing-jobs --group billing --from-beginning --timeout-ms 12000 > ~/lab/nats/k1.txt 2>/dev/null &
kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic billing-jobs --group billing --from-beginning --timeout-ms 12000 > ~/lab/nats/k2.txt 2>/dev/null &
wait
wc -l ~/lab/nats/k1.txt ~/lab/nats/k2.txt
```

```text
Created topic billing-jobs.
10 /home/learner/lab/nats/k1.txt
 0 /home/learner/lab/nats/k2.txt
10 total
```

Which file gets the ten changes from run to run; one always has ten and the other none. To keep two members busy the topic needs two partitions or more, chosen up front and costly to change ([[topic-design]]); a share group ([[share-groups]]) lifts that limit with per-record acknowledgement. What Kafka gives in return: the group's committed offset survives a crash, the records are still on disk for the next group, and records with the same key are processed in order by one member. A NATS queue group gives none of the three; JetStream's consumers in the third lesson give the first two.

## Request-reply

Request-reply is a first-class pattern in NATS. A requester publishes with a **reply subject**, a unique **inbox** such as `_INBOX.AbC123...`, and subscribes to it; a responder subscribed to the request subject publishes its answer to that inbox. Responders that share a queue group are load-balanced, the requester takes the first answer, and there is no broker-side state at all.

Start a responder that answers two requests and then exits, and send it two:

```console runnable
$ timeout 20 nats reply 'quote.*' "price=42" --count 2 2>~/lab/nats/reply.log &

$ i=0; until grep -q Listening ~/lab/nats/reply.log || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done

$ nats req quote.acme "how much?"
00:01:57 Sending request on "quote.acme"

how much?
00:01:57 Received with rtt 1.840334ms
price=42

$ nats req quote.globex "how much?" --raw

how much?
price=42
```

The blank line and `how much?` in each answer do not come from `nats req`. The responder in the background prints the body of every request it receives on its standard output, which is this terminal; only its log went to `reply.log`. So each block reads: the request goes out, the responder shows what it got, the answer comes back.

- **`nats reply SUBJECT BODY`**: a responder. It joins the queue group `NATS-RPLY-22` by default (`--queue` to change it), so several `nats reply` processes share the requests. **`--count 2`**: exit after two. **`timeout 20`**: a hard stop in case fewer requests come. Instead of a fixed body, `--command "date"` runs a command per request and returns its output, and `--echo` returns the request.
- **`nats req SUBJECT BODY`**: one request, waiting up to the CLI's `--timeout` (5 s by default) for the first reply. `--replies N` waits for several answers.
- **`Received with rtt`**: the round trip, request to reply, measured by the client.
- **`--raw`** on the second request: the requester's log lines are gone and only the reply's body is left.

Now with no responder (`--count 2` has ended it):

```console runnable
$ nats req quote.acme "how much?"
00:01:57 Sending request on "quote.acme"
00:01:57 No responders are available
```

The CLI logs the answer and still exits with status 0, so a script has to read the output, not `$?`. The server knew at once that nobody subscribes to `quote.acme` and sent back a "no responders" status (a 503 with no body), so the requester failed in microseconds instead of waiting out its timeout. "This allows applications to react immediately", in the docs' words.

### Why request-reply fights a Kafka log

The same exchange on Kafka needs a request topic, a reply topic (or one per requester), a correlation id in a header, a consumer group on the request side, and a consumer on the reply side that has been assigned the reply partition before the answer arrives. Each hop is a write to a partition and a poll. Nothing tells the requester that nobody is consuming requests: it waits out its own timeout. And the requests stay in the log after they are answered. Teams do it (Spring's `ReplyingKafkaTemplate` packages it), but the pattern fights the design: a log is for facts that many readers want later, and a request is a question one reader should answer now. [[event-driven-patterns]] comes back to this.

| | NATS request-reply | Request-reply over Kafka |
| --- | --- | --- |
| Setup | none; subjects appear when used | a request topic, a reply topic, consumer groups |
| Routing the answer back | a unique inbox subject per request | a correlation id and a reply topic, matched by the client |
| No service running | a "no responders" status at once | the requester's timeout |
| Load balancing responders | a queue group, per request | partitions of the request topic |
| What is kept afterwards | nothing | every request and reply, until retention |

## Clean up

```console runnable
$ nats context rm lab --force

$ nats context ls
No known contexts

$ for t in orders.eu.created orders.us.created orders.eu.paid billing-jobs; do kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic $t; done
```

`context rm` and the topic deletes print nothing when they succeed. Core NATS left nothing to remove on the server: no subject, no queue group, no inbox outlives its subscribers.

```mistakes
- **Publishing with core NATS and expecting a late subscriber to get it.** A message with no subscriber at that moment is discarded. Storage is JetStream's job.
- **Running nats sub with neither --count nor --wait.** It runs until Ctrl-C; in a script it never returns.
- **Leaving the wildcard unquoted.** `nats sub orders.>` makes the shell redirect to a file named `orders.`; quote subjects with `>` or `*`.
- **Reading "Published N bytes" as delivered.** It means the server accepted the message, not that anyone received it.
- **Expecting a queue group to protect work in flight.** A member that dies loses what it had received; there are no acknowledgements in core NATS.
- **Building request-reply on Kafka without a reason.** It needs reply topics, correlation ids and timeouts, and keeps every request in the log.
```

## Practice

```quiz
id: cn-atmost
question: A core NATS publisher sends a message to `orders.eu.created` while no client subscribes to a matching subject. What happens?
options:
  - It is stored until the first subscriber arrives
  - text: The server discards it
    correct: true
  - The publisher gets an error and retries
  - It is written to a default stream
explain: Core NATS is at most once; "messages with no subscribers to their subject are automatically discarded". A JetStream stream is what stores messages.
```

```quiz
id: cn-wildcards
question: Which subjects does a subscription to `orders.*.created` receive?
options:
  - text: "`orders.eu.created`"
    correct: true
  - text: "`orders.us.created`"
    correct: true
  - "`orders.eu.west.created`"
  - "`orders.created`"
explain: "`*` matches exactly one token, so `orders.eu.west.created` (two tokens in the middle) and `orders.created` (none) do not match. `orders.>` would match all four."
```

```quiz
id: cn-gt
question: Where may the `>` wildcard appear in a subject?
options:
  - Anywhere, any number of times
  - text: Only as the last token; it matches one or more tokens
    correct: true
  - Only as the first token
  - Only once, in place of exactly one token
explain: "`*` can appear several times and matches one token; `>` only at the end."
```

```quiz
id: cn-queue
question: Two subscribers on `jobs` share the queue group `w`, and a third subscribes to `jobs` with no group. Ten messages are published. How many does each get?
options:
  - Each gets 10
  - The group members get 5 each; the third gets none
  - text: The group members get 10 between them, split at random; the third gets all 10
    correct: true
  - The first subscriber gets all 10
explain: A queue group counts as one subscriber and the server picks one member per message; plain subscribers still get every message.
```

```quiz
id: cn-kafka-split
question: A Kafka topic has one partition and a consumer group has two members. What does the second member do?
options:
  - It reads every other record
  - text: Nothing; the partition is assigned to one member, and the other has none
    correct: true
  - It reads the same records as the first
  - It forces the broker to add a partition
explain: Consumer groups split partitions, not records. A NATS queue group, or a Kafka share group, splits per message.
```

```quiz
id: cn-noresp
question: A NATS request is sent to a subject nobody subscribes to. What does the requester see?
options:
  - Nothing until its timeout
  - text: A no-responders answer from the server at once
    correct: true
  - The request is queued until a responder starts
  - An echo of its own request
explain: The server knows there is no interest and replies with a 503 status, so clients fail fast.
```

```quiz
id: cn-default-url
question: The nats CLI runs with no --server, no NATS_URL and no selected context. Where does it connect?
options:
  - It refuses to run
  - text: To nats://127.0.0.1:4222, the default
    correct: true
  - To localhost:9092
  - To the last server it used
explain: The default URL is the client library's; contexts and NATS_URL override it.
```

```task
id: cn-fanout-and-split
title: Fan out and split the same orders
goal: |
  Make the directory `~/lab/nats`. Start three subscribers on `orders.*.created` in the background, all bounded with `--wait`: two in the queue group `billing` writing their messages to `~/lab/nats/b1.txt` and `~/lab/nats/b2.txt`, and one with no group writing to `~/lab/nats/audit.txt`, each with its log (standard error) in a file of its own. Once all three logs show they are subscribed, publish twelve messages `order 1` to `order 12` to `orders.eu.created` with one `nats pub` command.

  Then show the Kafka side: create the topic `billing-orders` with one partition and produce the same twelve bodies to it.
setup: |
  @include shared/nats.sh
  stop_nats_clients
  lab_dir
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic billing-orders >/dev/null 2>&1 || true
folder: /home/learner/lab/nats
hints:
  - "`nats sub 'orders.*.created' --queue billing --wait 10s > ~/lab/nats/b1.txt 2>~/lab/nats/b1.log &`, and the same for b2 and (without `--queue`) audit. Leave out `--raw`: on a core subscription it also drops the `Subscribing on` log line."
  - "Wait until all three logs contain `Subscribing` with a bounded loop before publishing."
  - "`nats pub orders.eu.created \"order {{Count}}\" --count 12` publishes the twelve."
  - "`for n in $(seq 1 12); do echo \"order $n\"; done | kcat -b localhost:9092 -P -t billing-orders` after creating the topic."
checks:
  - name: The two billing workers received twelve orders between them
    run: cat ~/lab/nats/b1.txt ~/lab/nats/b2.txt 2>/dev/null | grep -c '^order [0-9]*$'
    expect: "12"
    within: 30
  - name: Each order went to exactly one billing worker
    run: cat ~/lab/nats/b1.txt ~/lab/nats/b2.txt 2>/dev/null | grep '^order [0-9]*$' | sort -u | wc -l
    expect: "12"
    within: 30
  - name: The auditor received all twelve
    run: grep -c '^order [0-9]*$' ~/lab/nats/audit.txt 2>/dev/null
    expect: "12"
    within: 30
  - name: billing-orders holds twelve records in one partition
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic billing-orders 2>/dev/null
    expect: "billing-orders:0:12"
    within: 30
solution: |
  mkdir -p ~/lab/nats
  nats sub 'orders.*.created' --queue billing --wait 10s > ~/lab/nats/b1.txt 2>~/lab/nats/b1.log &
  nats sub 'orders.*.created' --queue billing --wait 10s > ~/lab/nats/b2.txt 2>~/lab/nats/b2.log &
  nats sub 'orders.*.created' --wait 10s > ~/lab/nats/audit.txt 2>~/lab/nats/audit.log &
  w=0; until [ "$(cat ~/lab/nats/b1.log ~/lab/nats/b2.log ~/lab/nats/audit.log 2>/dev/null | grep -c Subscribing)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  nats pub orders.eu.created "order {{Count}}" --count 12 2>/dev/null
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic billing-orders --partitions 1
  for n in $(seq 1 12); do echo "order $n"; done | kcat -b localhost:9092 -P -t billing-orders
```
