---
id: consumers-and-acknowledgement
title: Consumers and acknowledgement
summary: "A JetStream consumer is a named, stateful view of a stream that hands each message to whichever client pulls next and tracks every delivery until it is acknowledged. Create durable pull consumers with explicit acks, an ack wait and a delivery limit, share one between two workers, leave a message unacknowledged and watch it come back, nak and term it, see the max-deliveries advisory, run a work-queue stream and an interest stream, and start consumers at all, last, new, a sequence and a time. Then run the same work queue and the same replays on Kafka, with a share group and with offsets."
minutes: 45
objectives:
  - Create a durable pull consumer with --pull, --ack explicit, --wait, --max-deliver, --deliver and --filter, and read nats consumer info and state line by line
  - Fetch with nats consumer next, with and without acknowledgement, and with --nak and --term, and explain consumer sequence, stream sequence, tries and pending
  - Share one consumer between two workers and set it against a consumer group and a share group on Kafka
  - Watch an unacknowledged message come back after the ack wait, stop after max-deliver, and catch the max-deliveries advisory
  - Run a work-queue stream and an interest stream and say when each deletes a message
  - Start consumers by all, last, new, sequence and time, and do the same replays on Kafka with --offset and kafka-consumer-groups.sh --reset-offsets --to-datetime
sources:
  - title: "NATS docs: consumers"
    url: https://docs.nats.io/nats-concepts/jetstream/consumers
  - title: "NATS docs: JetStream model deep dive"
    url: https://docs.nats.io/using-nats/jetstream/model_deep_dive
  - title: "NATS docs: streams (retention policies)"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "natscli v0.5.1 source: consumer command"
    url: https://github.com/nats-io/natscli/blob/v0.5.1/cli/consumer_command.go
  - title: "Kafka design: the consumer and the share consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Kafka group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
resources:
  - title: "NATS by Example: work-queue stream"
    url: https://natsbyexample.com/examples/jetstream/workqueue-stream/go
    kind: guide
    note: The one-consumer-per-subject rule of work queues, shown in code (Synadia-maintained).
  - title: "ADR-42: pull consumer priority groups"
    url: https://github.com/nats-io/nats-architecture-and-design/blob/main/adr/ADR-42.md
    kind: reference
    note: Pinned clients and overflow groups, the NATS answer to "exactly one active worker" that Kafka gets from partition assignment.
---

## A consumer is a view with memory

A stream stores messages; a **consumer** reads them for someone. The docs: "A consumer is a stateful view of a stream. It acts as an interface for clients to consume a subset of messages stored in a stream and will keep track of which messages were delivered and acknowledged by clients." Core NATS gave at most once; a consumer gives **at least once**, because a message that is not acknowledged is delivered again.

The kinds, by two choices:

- **Pull or push.** A **pull** consumer waits for clients to ask for a batch; a **push** consumer sends messages to a delivery subject. The docs: "We recommend pull consumers for new projects." The CLI warns that push consumers "are deprecated and will be removed in a future release". This module uses pull only.
- **Durable or ephemeral.** A **durable** consumer has a name and stays until it is deleted; an **ephemeral** one is cleaned up after a period of inactivity. The last lesson's `nats sub --all` used an **ordered consumer**, an ephemeral one with no acknowledgements that the client recreates if it sees a gap: for replays, not for work.

Where the state lives is the whole difference from Kafka. A Kafka consumer group stores **one committed offset per partition**: everything below it is done. A JetStream consumer stores an **ack floor** (everything below it is done) *plus* every delivered-but-unacknowledged message above it, each with its delivery count and its timer. That is what lets many clients share one consumer, and it is what Kafka added with share groups ([[share-groups]]).

## A durable pull consumer

A stream of jobs, then a consumer for workers:

```console runnable
$ nats stream add JOBS --subjects 'jobs.>' --retention limits --defaults > /dev/null

$ nats pub -J jobs.email "job {{Count}}" --count 3 2>/dev/null

$ nats pub -J jobs.sms "job {{Count}}" --count 2 2>/dev/null

$ nats consumer add JOBS workers --pull --ack explicit --deliver all --wait 10s --max-deliver 3 --defaults
Information for Consumer JOBS > workers created 2026-11-16 00:19:17

Configuration:

                    Name: workers
               Pull Mode: true
          Deliver Policy: All
              Ack Policy: Explicit
                Ack Wait: 10.00s
           Replay Policy: Instant
      Maximum Deliveries: 3
         Max Ack Pending: 1,000
       Max Waiting Pulls: 512

State:

            Host Version: 2.15.3
      Required API Level: 0 hosted at level 5
  Last Delivered Message: Consumer sequence: 0 Stream sequence: 0
    Acknowledgment Floor: Consumer sequence: 0 Stream sequence: 0
        Outstanding Acks: 0 out of maximum 1,000
    Redelivered Messages: 0
    Unprocessed Messages: 5
           Waiting Pulls: 0 of maximum 512
```

The flags (as with `stream add`, `--defaults` stops the CLI asking about the rest):

- **`JOBS workers`**: the stream and the consumer's name, which makes it durable. **`Name: workers`**.
- **`--pull`**: a pull consumer. **`Pull Mode: true`**.
- **`--ack explicit`**: **`Ack Policy: Explicit`**, every message acknowledged on its own. `all` acknowledges everything up to the one acknowledged (Kafka's commit model), `none` treats delivery as done.
- **`--deliver all`**: **`Deliver Policy: All`**, start at the first message. The other starts are below.
- **`--wait 10s`**: **`Ack Wait: 10.00s`**: how long a delivered message may stay unacknowledged before it is delivered again. The server's default is 30 seconds.
- **`--max-deliver 3`**: **`Maximum Deliveries: 3`**, then stop redelivering. The default, -1, is "redeliver until acknowledged".
- **`Replay Policy: Instant`**: deliver stored messages as fast as clients pull them. `original` would replay them at the pace they were published.
- **`Max Ack Pending: 1,000`**: at most 1,000 unacknowledged messages across all clients of this consumer; at the cap, delivery pauses. The docs' default. `--max-pending` sets it.
- **`Max Waiting Pulls: 512`**: how many pull requests may wait at once, the server's default.
- **`Unprocessed Messages: 5`**: what is left to deliver, the consumer's lag. The two sequences are 0: nothing delivered yet. `Host Version` and `Required API Level` mean what they meant for a stream.

## Fetching and acknowledging

`nats consumer next` makes one pull request per message, prints it, and acknowledges it unless told otherwise:

```console runnable
$ nats consumer next JOBS workers --count 2
[00:19:17] subj: jobs.email / tries: 1 / cons seq: 1 / str seq: 1 / pending: 4

job 1

Acknowledged message

[00:19:17] subj: jobs.email / tries: 1 / cons seq: 2 / str seq: 2 / pending: 3

job 2

Acknowledged message
```

- **`--count 2`**: two messages. If fewer are available, the last pull waits out the CLI's `--timeout` (5 s) and the command ends with an error. So every `consumer next` in this module asks for what is there, sets a `--timeout` long enough for a redelivery, or, to show that nothing comes, is stopped by `timeout` as the redelivery section below explains.
- **`subj`**: the message's subject. **`tries: 1`**: this is its first delivery.
- **`cons seq`**: the consumer's own counter, one per *delivery*, redeliveries included. **`str seq`**: the message's place in the stream. They match until something is redelivered.
- **`pending: 4`**: messages still to deliver after this one.
- **`Acknowledged message`**: the CLI sent `+ACK` on the message's reply subject.

```console runnable
$ nats consumer state JOBS workers
State for Consumer JOBS > workers created 2026-11-16 00:19:17

State:

            Host Version: 2.15.3
      Required API Level: 0 hosted at level 5
  Last Delivered Message: Consumer sequence: 2 Stream sequence: 2 Last delivery: 15ms ago
    Acknowledgment Floor: Consumer sequence: 2 Stream sequence: 2 Last Ack: 14ms ago
        Outstanding Acks: 0 out of maximum 1,000
    Redelivered Messages: 0
    Unprocessed Messages: 3
           Waiting Pulls: 0 of maximum 512
```

- **`Last Delivered Message`**: the last delivery, by both counters, and how long ago it was.
- **`Acknowledgment Floor`**: every message up to here is acknowledged, 2 and 2. Kafka's committed offset is this number and nothing else.
- **`Outstanding Acks: 0`**: delivered and not acknowledged, none. **`Unprocessed Messages: 3`**: three of the five are still to deliver.

### Two workers, one consumer

Many clients may pull from one consumer; the server gives each message to one of them. No partitions, no assignment, no rebalance:

```sh runnable
mkdir -p ~/lab/nats
nats consumer next JOBS workers --count 2 --raw > ~/lab/nats/w1.txt 2>&1 &
nats consumer next JOBS workers --count 1 --raw > ~/lab/nats/w2.txt 2>&1 &
wait
cat ~/lab/nats/w1.txt; echo ---; cat ~/lab/nats/w2.txt
```

```text
job 3
job 1
---
job 2
```

The split changes from run to run: the three left are `job 3` on `jobs.email` and `job 1` and `job 2` on `jobs.sms`, and each shows up once, in one of the two files.

- **`--raw`**: only the bodies, still acknowledged; the CLI drops its `Acknowledged message` lines too.
- **Three pulls for three messages**: each worker asks for what it will get, so neither waits out a timeout.

Each job went to one worker. A Kafka consumer group would need two partitions to keep two workers busy, and would split by partition, not by message (the first lesson showed one member idle on one partition).

## Redelivery, nak and term

A worker that takes a message and never acknowledges it (it crashed, or it is stuck) does not lose it. `--no-ack` plays that worker. Make a fresh job and a consumer with a short ack wait:

```console runnable
$ nats pub -J jobs.email "job 4" 2>/dev/null

$ nats consumer add JOBS flaky --pull --ack explicit --deliver new --wait 3s --max-deliver 3 --defaults > /dev/null

$ nats pub -J jobs.email "job 5" 2>/dev/null

$ nats consumer next JOBS flaky --no-ack
[00:19:17] subj: jobs.email / tries: 1 / cons seq: 1 / str seq: 7 / pending: 0

job 5

$ nats consumer state JOBS flaky | grep -E 'Outstanding|Redelivered'
        Outstanding Acks: 1 out of maximum 1,000
    Redelivered Messages: 0
```

- **`--deliver new`**: only messages published after the consumer was created, so `job 4` is skipped and `job 5` is its first. **`str seq: 7`**: the first five jobs are sequences 1 to 5, `job 4` is 6 and `job 5` is 7, while **`cons seq: 1`** is this consumer's first delivery.
- **`--no-ack`**: print and do not acknowledge. **`Outstanding Acks: 1`**: the server is waiting on it, with a 3-second timer.

Ask again, with a timeout longer than the ack wait:

```console runnable
$ nats consumer next JOBS flaky --no-ack --timeout 10s
[00:19:20] subj: jobs.email / tries: 2 / cons seq: 2 / str seq: 7 / pending: 0

job 5

$ nats consumer next JOBS flaky --no-ack --timeout 10s
[00:19:23] subj: jobs.email / tries: 3 / cons seq: 3 / str seq: 7 / pending: 0

job 5

$ timeout 5 nats consumer next JOBS flaky --timeout 10s; echo "exit $?"
exit 124
```

- **`--timeout 10s`**: the global flag, here the pull's expiry: the server holds the request open until a message is available or ten seconds pass. That waits for the redelivery without a fixed sleep.
- **`tries: 2`, `tries: 3`**: the same stream sequence 7, delivered again each time the 3-second ack wait ran out (the times are three seconds apart). **`cons seq`** counts each delivery: 2, then 3.
- **The fourth pull gets nothing**: three deliveries was `--max-deliver`. `timeout 5` stops the CLI after five seconds, longer than the 3-second ack wait, so a fourth delivery would have arrived by then if there were one. `exit 124` is the status `timeout` returns when it had to stop the command; the CLI printed nothing.
- **Why `timeout` and not `--timeout` alone**: natscli 0.5.1 uses one value both as the pull's expiry on the server and as its own wait. When both run out, the server's answer to the expired pull (a `408 Request Timeout` status) and the CLI's timer race, and the error printed depends on which comes first. Stopping the CLI well inside the expiry leaves one outcome.
- The message is still in the stream (a limits stream keeps it; the docs: "Messages that have reached the maximum delivery count will stay in the stream"), but this consumer will not deliver it again.

When a message reaches its limit, the server publishes an **advisory**, a JSON event on a `$JS.EVENT.ADVISORY...` subject that any client can subscribe to. Repeat the sequence with a listener on it:

```sh runnable
nats sub '$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.JOBS.flaky' --count 1 --raw --wait 30s > ~/lab/nats/advisory.json 2>/dev/null &
nats pub -J jobs.email "job 6" 2>/dev/null
for n in 1 2 3; do nats consumer next JOBS flaky --no-ack --raw --timeout 10s; done
timeout 5 nats consumer next JOBS flaky --timeout 10s > /dev/null
wait
python3 -m json.tool ~/lab/nats/advisory.json | grep -E '"(type|stream|consumer|stream_seq|deliveries)"'
```

```text
job 6
job 6
job 6
    "type": "io.nats.jetstream.advisory.v1.max_deliver",
    "stream": "JOBS",
    "consumer": "flaky",
    "stream_seq": 8,
    "deliveries": 3
```


- **The fourth pull, `timeout 5 nats consumer next ...`**: the server checks the delivery limit when it next tries to deliver the message, once the third ack wait has run out, and on a pull consumer it delivers only to a waiting pull. Without this pull nothing asks, and the listener waits its 30 seconds for an advisory that never comes. It is also why the listener started here hears about `job 6` and not `job 5`: `job 5`'s advisory went out during the last block's fourth pull, before anyone listened.
- **`type`** `io.nats.jetstream.advisory.v1.max_deliver`, **`stream`** and **`consumer`** say what happened and where; **`stream_seq: 8`** is `job 6`, and **`deliveries: 3`** is the limit it reached. `--count 1 --raw` made the listener write that one event, as it came, and exit; `python3 -m json.tool` indents it, so each field is on a line of its own for `grep`.
- **`$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.<stream>.<consumer>`**: the advisory's subject, in single quotes so the shell does not read `$JS` as a variable. A program that wants a dead-letter queue subscribes to it, fetches `stream_seq` with a direct get and stores it elsewhere. JetStream has no built-in dead-letter stream; the message simply stays where it is.

Two more answers a worker can give, besides ack and silence:

```console runnable
$ nats pub -J jobs.email "job 7" 2>/dev/null

$ nats consumer next JOBS flaky --nak --raw
job 7

$ nats consumer next JOBS flaky --term --raw
job 7

Terminated message

$ timeout 5 nats consumer next JOBS flaky --timeout 10s; echo "exit $?"
exit 124
```

With `--raw` the CLI prints only the body for an ack or a nak, and still says `Terminated message` for a term. The term fetch got `job 7` again at once: the nak had made it available without waiting out the ack wait.

- **`--nak`** (`-NAK`): "the message will not be processed now"; it is available again at once, without waiting out the ack wait. Client libraries also offer a nak with a delay.
- **`--term`** (`+TERM`): "stop redelivery of a message without acknowledging it as successfully processed": a poison message, given up on. It too stays in the stream.
- A fifth answer, **in progress** (`+WPI`), resets the ack-wait timer for a slow job. The CLI has no flag for it; client libraries do (`msg.InProgress()` in Go, `m.working()` in JavaScript).

The last pull is the redelivery section's empty pull again: five seconds, longer than the 3-second ack wait, and nothing came. The termed `job 7` is not delivered again, and nothing else is left for `flaky`.

| Answer | JetStream | Kafka share group ([[share-groups]]) | Kafka consumer group |
| --- | --- | --- | --- |
| done | ack (`+ACK`) | ACCEPT | commit the offset after it |
| try again now | nak (`-NAK`), optionally with a delay | RELEASE | seek back, or do not commit |
| give up | term (`+TERM`) | REJECT | skip it, and send it to a dead-letter topic yourself ([[consumer-patterns]]) |
| still working | in progress (`+WPI`) | RENEW (4.2) | keep polling inside `max.poll.interval.ms` |
| silence | redelivered after `AckWait` (30 s default) | released after `share.record.lock.duration.ms` (30 s) | the group rebalances when the member leaves |
| delivery limit | `MaxDeliver` (default unlimited), then an advisory | `share.delivery.count.limit` (5), then archived or, with 4.4, a dead-letter topic | none |

## Work queues and interest

### Work queue: deleted on ack

A stream with `--retention work` deletes each message when its consumer acknowledges it, the RabbitMQ model:

```console runnable
$ nats stream add TASKS --subjects 'tasks.>' --retention work --defaults > /dev/null

$ nats pub -J tasks.email "task {{Count}}" --count 3 2>/dev/null

$ nats consumer add TASKS taskers --pull --ack explicit --deliver all --defaults > /dev/null

$ nats consumer next TASKS taskers --count 2 --raw
task 1
task 2

$ nats stream info TASKS --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["first_seq"], s["last_seq"])'
1 3 3
```

One message left, sequence 3: the two acknowledged ones are gone from the stream, not just from the consumer. And a work queue allows one consumer per subject:

```console runnable
$ nats consumer add TASKS others --pull --ack explicit --deliver all --defaults
nats: error: Consumer creation failed: multiple non-filtered consumers not allowed on workqueue stream (10099)
```

`taskers` has no filter, so it already covers every subject of the stream, and a second consumer with no filter would overlap it entirely; the server refuses with error 10099. The docs: work queues enforce "only allowing one consumer to be created per subject ... (i.e. the consumers' subject filter(s) must not overlap)". Two consumers with `--filter tasks.email` and `--filter tasks.sms` would be allowed; to add *workers*, you add clients to the one consumer, as above.

### Interest: deleted when every consumer has acknowledged

```console runnable
$ nats stream add NEWS --subjects 'news.>' --retention interest --defaults > /dev/null

$ nats consumer add NEWS mobile --pull --ack explicit --deliver all --defaults > /dev/null

$ nats consumer add NEWS email --pull --ack explicit --deliver all --defaults > /dev/null

$ nats pub -J news.sport "match result" 2>/dev/null

$ nats consumer next NEWS mobile --raw
match result

$ nats stream info NEWS --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"]["messages"])'
1

$ nats consumer next NEWS email --raw
match result

$ nats stream info NEWS --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"]["messages"])'
0
```

Kept while one consumer still owes it, removed when the last one acknowledged. It is a fan-out queue: each subscriber system gets its own consumer, as each would get its own queue bound to a fanout exchange in RabbitMQ, but the message is stored once. Kafka has no retention by consumption: a topic keeps the record for its retention whoever has read it, and each group keeps its own offset.

## Where a consumer starts

`--deliver` decides only the first message; after that a consumer always gives "what you have not seen or acknowledged". Six events in two batches, six seconds apart:

```console runnable
$ nats stream add HISTORY --subjects 'history.>' --defaults > /dev/null

$ nats pub -J history.login "event {{Count}}" --count 3 2>/dev/null; sleep 6; nats pub -J history.logout "event 4" 2>/dev/null; nats pub -J history.login "event 5" 2>/dev/null; nats pub -J history.logout "event 6" 2>/dev/null

$ nats consumer add HISTORY recent --pull --deliver 3s --defaults > /dev/null

$ nats consumer next HISTORY recent --count 3 --raw
event 4
event 5
event 6

$ nats consumer add HISTORY from5 --pull --deliver 5 --defaults > /dev/null

$ nats consumer next HISTORY from5 --count 2 --raw
event 5
event 6

$ nats consumer add HISTORY latest --pull --deliver last --defaults > /dev/null

$ nats consumer next HISTORY latest --raw
event 6

$ nats consumer add HISTORY logins --pull --deliver all --filter history.login --defaults > /dev/null

$ nats consumer next HISTORY logins --count 4 --raw
event 1
event 2
event 3
event 5
```

- **`--deliver 3s`**: a duration means **by start time**, "now minus three seconds", counted when the consumer is created. That was right after the second batch, so it starts at `event 4`; the first three were published six seconds earlier. The window is half the gap, so a slow `nats consumer add` still lands between the batches. **`--deliver 5`**: a number means **by start sequence**. **`last`**: the latest message (or the latest matching the filter). `new` waits for the next message, and **`subject`** (last per subject) gives the latest message of every subject, the replay that rebuilds a table.
- **`--filter history.login`**: the server sends only matching messages. Kafka has no server-side filter: a consumer reads the whole partition and drops what it does not want.
- **`--count 4`** on `logins`: four logins exist (1, 2, 3, 5), so the command returns at once.

A consumer is cheap: replay is "make a new consumer", and the old one is untouched.

## The same jobs and replays on Kafka

### Work queue: a share group

Six jobs on a one-partition topic, two members of one share group:

```sh runnable
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 1
for n in 1 2 3 4 5 6; do echo "job $n"; done | kcat -b localhost:9092 -P -t jobs
kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name workers --alter --add-config share.auto.offset.reset=earliest
kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers --timeout-ms 10000 > ~/lab/nats/s1.txt 2>/dev/null &
kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers --timeout-ms 10000 > ~/lab/nats/s2.txt 2>/dev/null &
wait
wc -l ~/lab/nats/s1.txt ~/lab/nats/s2.txt; cat ~/lab/nats/s1.txt ~/lab/nats/s2.txt | sort | uniq -d | wc -l
```

```text
Created topic jobs.
Completed updating config for group workers.
 0 /home/learner/lab/nats/s1.txt
 6 /home/learner/lab/nats/s2.txt
 6 total
0
```

The split changes from run to run, and one member may take all six if it fetches before the other joins; the total is always six, and the duplicate count always 0.

- **`share.auto.offset.reset=earliest`**: a new share group starts at the end by default, unlike a JetStream consumer's `--deliver all`; the group config moves it to the start.
- **The split**: the share coordinator hands out records in batches to whichever member fetches, so two members on one partition can both get work, which a consumer group never allows. One fetch can take several records, so a quick member may take most of them, or all six as `s2.txt` did in this run. The last line counts duplicates: none.
- **What stays**: the six records, in the partition, until retention. Unlike `--retention work`, acknowledging deletes nothing.

### Replay: offsets and timestamps

The same six events in two batches, with the time between them noted for the replay:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic history --partitions 1
Created topic history.

$ printf 'event 1\nevent 2\nevent 3\n' | kcat -b localhost:9092 -P -t history

$ sleep 1; t=$(date -u +%Y-%m-%dT%H:%M:%S.000); echo "$t"
2026-11-16T00:20:16.000

$ printf 'event 4\nevent 5\nevent 6\n' | kcat -b localhost:9092 -P -t history

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic history --partition 0 --offset 4 --max-messages 2 --timeout-ms 8000 2>/dev/null
event 5
event 6

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group recent --topic history --reset-offsets --to-datetime "$t" --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
recent          history         0          3

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic history --group recent --max-messages 3 --timeout-ms 8000 2>/dev/null
event 4
event 5
event 6
```

- **`--offset 4`**: Kafka offsets start at 0, so `event 5` is offset 4. JetStream sequences start at 1: the same message was sequence 5.
- **`t=$(date -u +%Y-%m-%dT%H:%M:%S.000)`**: the time between the batches, in the form `--to-datetime` takes. Kafka reads a time with no zone as UTC, hence `-u`. The format keeps whole seconds, so `t` can be up to a second earlier than the moment it was taken; the `sleep 1` before it keeps it later than every record of the first batch. Your time will differ.
- **`--reset-offsets --to-datetime "$t"`**: set the group `recent` to the first record at or after that time. `--by-duration`, `--to-offset`, `--to-earliest` and `--to-latest` are the other targets; [[consumer-groups]] covered them. The group must have no active members, and the group need not exist yet.
- **`NEW-OFFSET 3`**: `event 4`, the first record of the second batch. The group's read starts there and prints the second batch only, as the NATS consumer created with `--deliver 3s` did.
- **Why a noted time and not a duration**: `--by-duration PT2S` counts back from the moment the reset runs. Each Kafka tool is a JVM that takes a few seconds to start, and the `--offset 4` read runs in between, so by the time the reset looks, even `event 6` is older than two seconds and the tool falls back to the end of the partition. The NATS consumer could use a duration because its client starts in milliseconds. A time you note does not move.
- No equivalent of `--filter`: a Kafka consumer reads everything in its partitions.

| | JetStream consumer | Kafka consumer group | Kafka share group |
| --- | --- | --- | --- |
| State kept | ack floor and every pending message, with delivery counts | one committed offset per partition | start offset and in-flight records per partition |
| Clients sharing it | any number, per message | at most one per partition | any number, per record |
| Order to one client | stream order, while one client pulls | partition order | none guaranteed |
| Start | all, last, new, last per subject, sequence, time | earliest, latest, or a reset to offset or time | earliest or latest (group config) |
| Server-side filter | yes, by subject | no | no |
| Lag | `Unprocessed Messages` (`num_pending`) | `LAG` per partition | share lag metrics |
| A crashed client's work | redelivered after the ack wait | reread after the rebalance, from the last commit | released after the lock duration |
| Deleting on consumption | work-queue and interest streams | never | never |

## Clean up

```console runnable
$ for s in JOBS TASKS NEWS HISTORY; do nats stream rm -f $s; done

$ nats stream ls
No Streams defined

$ for t in jobs history; do kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic $t; done

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group workers
Deletion of requested share groups ('workers') was successful.

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group recent
Deletion of requested consumer groups ('recent') was successful.
```

Removing a stream removes its consumers with it. Kafka's groups outlive their topics until deleted (or until `offsets.retention.minutes` expires them).

```mistakes
- **Running nats consumer next with a --count larger than what is there.** The last pull waits out --timeout and the command ends with an error, "no message received" or the server's 408 Request Timeout status printed as a message, whichever arrives first; ask for what is there.
- **Resetting a Kafka group by a short duration.** --by-duration counts back from when the command runs; a few seconds of tool start-up can put every record outside it, and the group falls back to the end. Note the time and use --to-datetime.
- **Reading cons seq as the stream position.** It counts deliveries, redeliveries included; str seq is the message's place in the stream.
- **Expecting max-deliver to delete the message.** It stays in the stream; the consumer stops delivering it and an advisory is published.
- **Adding a second consumer to a work-queue stream to add workers.** Work queues allow one consumer per subject; add clients to the one consumer.
- **Creating an interest stream's consumers after publishing.** Messages with no interest when they arrive are removed at once.
- **Expecting a Kafka share group to start at the beginning.** share.auto.offset.reset defaults to latest.
- **Mixing up the bases.** JetStream sequences start at 1, Kafka offsets at 0.
```

## Practice

```quiz
id: co-state
question: What does a JetStream consumer track that a Kafka consumer group does not?
options:
  - The stream's last sequence
  - text: Every delivered but unacknowledged message, with its delivery count and ack timer, above an ack floor
    correct: true
  - The partition each client owns
  - Only one number, the ack floor
explain: Kafka's group keeps one committed offset per partition; per-record state is what share groups added.
```

```quiz
id: co-seqs
question: "`nats consumer next` prints `tries: 3 / cons seq: 9 / str seq: 4`. What does it mean?"
options:
  - text: Stream message 4 is being delivered for the third time; it is the consumer's ninth delivery overall
    correct: true
  - The consumer has read 9 messages and 4 are pending
  - Message 9 has been tried 3 times
  - The stream holds 4 messages
explain: Consumer sequences count deliveries, redeliveries included.
```

```quiz
id: co-noack
question: A pull consumer has ack wait 30 s and max-deliver -1. A worker takes a message and crashes. What happens?
options:
  - The message is lost
  - text: After 30 seconds the message is available again and goes to the next pull
    correct: true
  - The consumer is deleted
  - The message goes to a dead-letter stream
explain: Unacknowledged messages are redelivered after the ack wait, without limit by default.
```

```quiz
id: co-term
question: Which answer tells JetStream to stop redelivering a message without counting it as processed?
options:
  - ack
  - nak
  - text: term
    correct: true
  - in progress
explain: nak asks for redelivery, in progress extends the ack wait, term gives up. Kafka's share-group equivalent is REJECT.
```

```quiz
id: co-workq
question: In a work-queue stream, when is a message deleted?
options:
  - When max-age passes, only
  - text: When the one consumer for its subject acknowledges it (or a limit removes it)
    correct: true
  - When every consumer has acknowledged it
  - When it is delivered
explain: Every consumer acknowledging is interest retention; limits still apply as upper bounds in every policy.
```

```quiz
id: co-filter
question: How do you give one consumer only `history.login` messages from a stream on `history.>`, and what is Kafka's nearest equivalent?
options:
  - text: "`--filter history.login` on the consumer; Kafka has no server-side filter, so the client reads everything and drops what it does not want, or the events go to separate topics"
    correct: true
  - "`--deliver history.login`; Kafka uses --include"
  - A queue group; Kafka uses a share group
  - It is not possible in either
explain: Filtering by subject is server-side in JetStream.
```

```quiz
id: co-replay-kafka
question: A JetStream consumer was created with `--deliver 5` and read sequences 5 and 6. Which Kafka command reads the same two records from a one-partition topic filled the same way?
options:
  - text: "`kafka-console-consumer.sh ... --partition 0 --offset 4`"
    correct: true
  - "`kafka-console-consumer.sh ... --partition 0 --offset 5`"
  - "`kafka-console-consumer.sh ... --from-beginning --max-messages 2`"
  - "`kafka-consumer-groups.sh ... --reset-offsets --to-latest`"
explain: Kafka counts from 0, JetStream from 1.
```

```task
id: co-work-queue
title: A work queue with acknowledgements
goal: |
  Create a work-queue stream `TICKETS` on `tickets.>`, and a durable pull consumer `agents` on it with explicit acks, an ack wait of 20 seconds and at most 4 deliveries, starting at the first message. Publish five messages to `tickets.new` with JetStream acknowledgements. Fetch and acknowledge three of them, and fetch a fourth without acknowledging it.
setup: |
  @include shared/nats.sh
  stop_nats_clients
  drop_streams TICKETS
hints:
  - "`nats stream add TICKETS --subjects 'tickets.>' --retention work --defaults`"
  - "`nats consumer add TICKETS agents --pull --ack explicit --deliver all --wait 20s --max-deliver 4 --defaults`"
  - "`nats pub -J tickets.new \"ticket {{Count}}\" --count 5`, then `nats consumer next TICKETS agents --count 3` and `nats consumer next TICKETS agents --no-ack`."
checks:
  - name: TICKETS is a work-queue stream on tickets.>
    run: nats stream info TICKETS --json 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["config"]; print(c["retention"], c["subjects"])'
    expect: "workqueue ['tickets.>']"
  - name: agents is a pull consumer with explicit acks, 20 s ack wait and 4 deliveries
    run: nats consumer info TICKETS agents --json 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["config"]; print("push" if c.get("deliver_subject") else "pull", c["ack_policy"], c["ack_wait"]//1000000000, c["max_deliver"], c["deliver_policy"])'
    expect: "pull explicit 20 4 all"
  - name: Three tickets were acknowledged and deleted, two are left
    run: nats stream info TICKETS --json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
    expect: "2 5"
    within: 20
  - name: Ticket 4 was delivered and is not acknowledged; the floor is ticket 3
    run: nats consumer info TICKETS agents --json 2>/dev/null | python3 -c 'import json,sys; i=json.load(sys.stdin); print(i["ack_floor"]["stream_seq"], i["delivered"]["stream_seq"])'
    expect: "3 4"
solution: |
  nats stream add TICKETS --subjects 'tickets.>' --retention work --defaults
  nats consumer add TICKETS agents --pull --ack explicit --deliver all --wait 20s --max-deliver 4 --defaults
  nats pub -J tickets.new "ticket {{Count}}" --count 5
  nats consumer next TICKETS agents --count 3
  nats consumer next TICKETS agents --no-ack
```
