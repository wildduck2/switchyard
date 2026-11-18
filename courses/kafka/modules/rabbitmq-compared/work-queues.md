---
id: work-queues
title: Work queues and acknowledgements
summary: "A work queue hands each job to one of several workers and gives it to another if the first one fails. RabbitMQ was built for this: competing consumers on one queue, a prefetch that says how many jobs a worker holds, and an answer per message (ack, requeue, reject) with a redelivered flag on anything that comes back. Kafka consumer groups do it per partition, so one partition feeds one worker; share groups do it per record. This lesson runs the same jobs through all three and watches what a slow worker, a failing worker and a crashed worker do to each."
minutes: 40
objectives:
  - Share one queue between competing consumers and see round-robin dispatch
  - Size prefetch, and see a large prefetch let one slow consumer hoard the queue
  - Acknowledge, requeue and reject, read the redelivered flag, and see a crashed consumer's messages come back
  - Run the same jobs on a one-partition Kafka topic with a consumer group and with a share group, and explain the difference
  - Map RabbitMQ's per-message answers onto offsets and share-group acknowledgements
sources:
  - title: "RabbitMQ 4.0: consumers"
    url: https://www.rabbitmq.com/docs/4.0/consumers
  - title: "RabbitMQ 4.0: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/4.0/confirms
  - title: "RabbitMQ 4.0: consumer prefetch"
    url: https://www.rabbitmq.com/docs/4.0/consumer-prefetch
  - title: "RabbitMQ 4.0: negative acknowledgements"
    url: https://www.rabbitmq.com/docs/4.0/nack
  - title: "RabbitMQ tutorial: work queues"
    url: https://www.rabbitmq.com/tutorials/tutorial-two-python
  - title: "Kafka design: the consumer and the share consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "KafkaShareConsumer (4.4.0 source and Javadoc)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/KafkaShareConsumer.java
resources:
  - title: "RabbitMQ blog: some queuing theory, throughput, latency and bandwidth"
    url: https://www.rabbitmq.com/blog/2012/05/11/some-queuing-theory-throughput-latency-and-bandwidth
    kind: article
    note: The reasoning behind sizing prefetch from round-trip time and processing time, by the RabbitMQ team.
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
    kind: spec
    note: Why Kafka added per-record work sharing, in its authors' words, with RabbitMQ-style queues as the comparison.
---

## The job

Six jobs, two workers, each job done once, and a job whose worker dies done by the other. In RabbitMQ the pattern is called **competing consumers**: "Normally, active consumers connected to a queue receive messages from it in a round-robin fashion." The broker remembers, per message, whether it is ready, delivered and unacknowledged, or gone.

Build the module's client and make a queue:

```sh runnable
mkdir -p ~/lab/rabbitmq
cat > ~/lab/rabbitmq/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

```console runnable
$ rabbitmqadmin declare queue name=jobs
queue declared
```

## Competing consumers

Start two consumers in the background, `a` and `b`, each taking one job at a time (`--prefetch 1`) and spending a second on it (`--work 1`). Wait until the broker counts both, then publish six jobs through the default exchange:

```console runnable
$ for w in a b; do python3 ~/lab/rabbitmq/amqp.py consume jobs --name $w --prefetch 1 --work 1 --idle 4 > ~/lab/rabbitmq/$w.txt 2>/dev/null & done

$ i=0; until [ "$(sudo rabbitmqctl -q list_queues --no-table-headers name consumers | awk '$1=="jobs" {print $2}')" = 2 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done

$ python3 ~/lab/rabbitmq/amqp.py publish amq.default jobs job-1 job-2 job-3 job-4 job-5 job-6

$ wait

$ cat ~/lab/rabbitmq/a.txt ~/lab/rabbitmq/b.txt
consumer=a delivery=1 redelivered=false body=job-2
consumer=a delivery=2 redelivered=false body=job-3
consumer=a delivery=3 redelivered=false body=job-5
consumer=b delivery=1 redelivered=false body=job-1
consumer=b delivery=2 redelivered=false body=job-4
consumer=b delivery=3 redelivered=false body=job-6
```

- **`--name a`**: the consumer tag the client sends in `basic.consume`, printed as `consumer=a`.
- **`publish amq.default jobs job-1 ...`**: exchange (the client maps `amq.default` to the empty name, as `rabbitmqadmin` does), routing key, then one message per body.
- **The bounded `until`**: `consumers` from `rabbitmqctl` is the queue's live consumer count. Publishing before both are subscribed would hand the first jobs to whichever came first. The loop gives up after 30 tries, so a consumer that never subscribes cannot hang the lab.
- **`wait`**: both consumers stop four seconds after their last job.

Each job went to exactly one consumer, three each. The first two went round-robin, `job-1` to `b` and `job-2` to `a`. After that, with prefetch 1, each next job went to whichever consumer acked first, which is why `a` got `job-2` and `job-3` in a row; which one wins each round varies from run to run. Each consumer's delivery tags count from 1 on its own channel.

## Prefetch: how many jobs a worker holds

With `--prefetch 1` a consumer holds one unacknowledged job, and the next goes to whoever acks first, so a fast worker gets more. With a big prefetch the broker pushes as much as the prefetch allows to whichever consumer is there, and a slow consumer can sit on jobs a fast one could have done. Watch it: a slow consumer `slow` with prefetch 10, started first, and a fast one a moment later:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish amq.default jobs job-1 job-2 job-3 job-4 job-5 job-6

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --name slow --prefetch 10 --work 1 --idle 3 > ~/lab/rabbitmq/slow.txt 2>/dev/null &

$ i=0; until [ "$(sudo rabbitmqctl -q list_queues --no-table-headers name messages_unacknowledged | awk '$1=="jobs" {print $2}')" = 6 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done

$ sudo rabbitmqctl -q list_queues name messages_ready messages_unacknowledged consumers
name	messages_ready	messages_unacknowledged	consumers
jobs	0	6	1

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --name fast --prefetch 10 --idle 3
0 delivered

$ wait; wc -l < ~/lab/rabbitmq/slow.txt
6
```

The broker pushed all six jobs to `slow` at once: **0 ready, 6 unacknowledged**. `fast` found nothing to take and gave up after three idle seconds, while `slow` worked through its six for six seconds. A message delivered to a consumer belongs to it until it answers or its channel closes. The acknowledgements guide: "Values in the 100 through 300 range usually offer optimal throughput", and a "Prefetch value of 1 is the most conservative. It will significantly reduce throughput". High values suit many quick jobs; slow, uneven jobs want a small prefetch so no consumer hoards them.

Kafka's nearest settings are `max.poll.records` and the fetch sizes, but the effect differs: a Kafka consumer group gives a whole partition to one member whatever its speed, so a slow member holds back its partitions entirely, as the next sections show.

## Acknowledge, requeue, reject

A consumer with manual acknowledgements answers every delivery one of three ways:

| Answer | AMQP method | The broker |
| --- | --- | --- |
| done | `basic.ack` (`multiple` acks everything up to a tag) | deletes the message |
| try again | `basic.reject` or `basic.nack` with `requeue=true` | puts it back, "to its original position in its queue, if possible", marked redelivered |
| never | `basic.reject` or `basic.nack` with `requeue=false` | dead-letters it if the queue has a dead-letter exchange, "otherwise it will be discarded" |

`basic.nack` is RabbitMQ's extension: `basic.reject` "doesn't historically have the field" `multiple`, so nack exists to reject many at once. There is also automatic acknowledgement (`noAck: true` in amqplib), where "a message is considered to be successfully delivered immediately after it is sent", which the docs call unsafe: a consumer that dies with messages in its buffer loses them.

Requeue the first job, then read the queue again:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish amq.default jobs job-1 job-2 job-3

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --prefetch 1 --ack requeue --max 1
delivery=1 redelivered=false body=job-1
1 delivered

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --idle 2
delivery=1 redelivered=true body=job-1
delivery=2 redelivered=false body=job-2
delivery=3 redelivered=false body=job-3
3 delivered
```

- **`--ack requeue`**: the client answers `basic.reject` with `requeue=true`.
- **`redelivered=true`**: the flag on `basic.deliver` "set to true if this message was previously delivered and requeued". It says the message may have been processed already; it does not say how many times. Classic queues do not count; quorum queues do, next lesson.
- `job-1` went back to its place at the head.

## A worker that crashes

A consumer that dies without answering is the case acknowledgements exist for. `--crash-after 2` makes the client close its socket as soon as it has printed the second delivery, before answering it and without closing the connection properly. It acknowledges the first delivery as usual:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish amq.default jobs job-1 job-2 job-3 job-4

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --prefetch 3 --crash-after 2
delivery=1 redelivered=false body=job-1
delivery=2 redelivered=false body=job-2

$ python3 ~/lab/rabbitmq/amqp.py consume jobs --idle 2
delivery=1 redelivered=true body=job-2
delivery=2 redelivered=true body=job-3
delivery=3 redelivered=true body=job-4
3 delivered
```

The broker pushed three jobs at once (the prefetch). The consumer printed `job-1` and acked it, which freed a slot, so the broker pushed `job-4` too. Then it printed `job-2` and crashed holding three unacknowledged messages: `job-2`, `job-3` and `job-4`. When its TCP connection dropped, the broker returned all three to the queue, marked redelivered, although no code ever saw `job-3` or `job-4`. `job-1` was acknowledged and is gone. Nothing was lost, and `job-2` may have been half done: a RabbitMQ consumer, like a Kafka one, must be idempotent ([[consumer-patterns]]).

What if a consumer stays connected and never answers? RabbitMQ 4.0 has a **delivery acknowledgement timeout**, `consumer_timeout` in `rabbitmq.conf`: "The default timeout is 30 minutes"; past it the channel is closed with `PRECONDITION_FAILED` and its unacknowledged messages are requeued. It is Kafka's `max.poll.interval.ms` and a share group's acquisition lock, at a much longer default.

## The same jobs on Kafka: a consumer group

Put the six jobs on a topic with one partition and run two console consumers in one group:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 1
Created topic jobs.

$ for w in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers --timeout-ms 15000 > ~/lab/rabbitmq/k$w.txt 2>/dev/null & done

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group workers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ seq 1 6 | sed 's/^/job-/' | kcat -b localhost:9092 -P -t jobs

$ wait

$ wc -l ~/lab/rabbitmq/k1.txt ~/lab/rabbitmq/k2.txt
 0 /home/learner/lab/rabbitmq/k1.txt
 6 /home/learner/lab/rabbitmq/k2.txt
 6 total
```

- **The `until` loop**: wait, at most 60 seconds, until the group is `Stable` with 2 members, so the partition is assigned before the jobs arrive (a new group starts at the end of the partition).
- **`--timeout-ms 15000`**: each consumer stops after 15 idle seconds.

One worker did all six; the other owned no partition and sat idle. Which file gets the six varies from run to run. This is [[consumer-groups]]' rule, and the reason RabbitMQ users find Kafka odd as a job queue: the partition count is the ceiling on workers, and a job that takes a minute holds up every job behind it in its partition. Kafka's per-message answers are also missing: a consumer group commits one offset per partition, "everything before N is done", so "requeue job 3 but keep going" has no direct form. The patterns in [[consumer-patterns]], retry topics and a dead-letter topic, are how Kafka users build it.

## The same jobs on Kafka: a share group

Share groups ([[share-groups]], production-ready since Kafka 4.2) are Kafka's answer to exactly this. Several members read one partition, each record is acquired by one of them and acknowledged on its own. Two share consumers, each taking one record per fetch, as in [[share-groups]]:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name pool --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group pool.

$ for w in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group pool --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/rabbitmq/s$w.txt 2>/dev/null & done

$ wait

$ wc -l ~/lab/rabbitmq/s1.txt ~/lab/rabbitmq/s2.txt
 3 /home/learner/lab/rabbitmq/s1.txt
 3 /home/learner/lab/rabbitmq/s2.txt
 6 total

$ cat ~/lab/rabbitmq/s1.txt ~/lab/rabbitmq/s2.txt | sort -V | uniq | wc -l
6

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group pool

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
pool            jobs            0          5             0
```

- **`share.auto.offset.reset=earliest`**: a group config set before the group first reads, so it starts at offset 0 and reads the jobs already there; a new share group starts at the end otherwise.
- **`share.acquire.mode=record_limit`**, **`max.poll.records=1`**: make each fetch take one record, so the two members split them; the default `batch_optimized` could hand the whole batch to whichever asks first. Here the split came out three and three; it varies, and a member that joins first can take more.
- **`sort -V | uniq | wc -l` is 6**: six distinct jobs between the two files, none read twice.
- **`LAG 0`**: nothing is left; all six records are acknowledged. The describe prints a blank line before its table, as every Kafka `--describe` does.
- **`START-OFFSET 5`**, not 6: the tool shows the share-partition's state as last written to `__share_group_state`, and the broker moves the start offset past finished records only after a write, so the last write here still carried 5 ([[share-groups]]). LAG is the column that says a group is done.

Both members read partition 0, and each job went to one of them: a RabbitMQ work queue, on a Kafka topic. The console share consumer answers ACCEPT for each record; `--release` and `--reject` give the other two answers.

## Side by side

| | RabbitMQ queue | Kafka consumer group | Kafka share group |
| --- | --- | --- | --- |
| Workers per queue or partition | any number | one per partition | any number |
| Unit of progress | each message: ready, unacked, gone | one offset per partition | each record: available, acquired, acknowledged, archived |
| Done | `basic.ack` deletes | commit an offset past it | ACCEPT |
| Try again | `requeue=true`, back to its place | seek back, or a retry topic | RELEASE |
| Never | `requeue=false`, dead-lettered or discarded | skip it, or a dead-letter topic | REJECT, archived or to the group's DLQ (4.4) |
| "Has this been seen before?" | `redelivered` flag; a count on quorum queues | no per-record flag; compare with the committed offset | delivery count, from 1 |
| A worker that crashes | its unacked messages are requeued at once | its partitions move after `session.timeout.ms`; records after the last commit are read again | its records come back when their locks expire |
| A worker that hangs | `consumer_timeout`, 30 minutes | `max.poll.interval.ms`, 5 minutes | `share.record.lock.duration.ms`, 30 seconds, RENEW to extend |
| How much a worker holds | prefetch | `max.poll.records`, fetch sizes | the acquired batch, `max.poll.records` with `record_limit` |
| Order | queue order for one consumer; none across several | per partition | none across batches |
| After the job | gone | still in the log, replayable | still in the log, replayable |

The last row is the one that does not converge: a RabbitMQ queue is a to-do list, and a Kafka topic, even read by a share group, is a record of what happened that other groups can read again.

## Clean up

```console runnable
$ rabbitmqadmin delete queue name=jobs
queue deleted

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group pool
Deletion of requested share groups ('pool') was successful.

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group workers
Deletion of requested consumer groups ('workers') was successful.

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic jobs
```

```mistakes
- **Using automatic acknowledgement for real work.** A message counts as done when it is sent; a crash loses everything in the consumer's buffer.
- **A large prefetch with slow, uneven jobs.** One consumer takes a pile of messages and others sit idle; use a small prefetch when jobs are slow.
- **Reading redelivered=true as "processed before".** It means delivered before; the first attempt may have done nothing, or everything.
- **Requeueing a message that will always fail.** On a classic queue it loops for ever; reject it to a dead-letter exchange, or use a quorum queue's delivery limit (next lesson).
- **Adding consumer-group members to speed up a one-partition topic.** Only one member reads it; add partitions, or use a share group.
- **Expecting a Kafka consumer group to skip one bad record and come back to it.** The offset is one number; build retry and dead-letter topics, or use a share group's RELEASE and REJECT.
```

## Practice

```quiz
id: wq-roundrobin
question: Three consumers with prefetch 1 share a RabbitMQ queue, and nine equal jobs arrive. What happens?
options:
  - One consumer takes all nine
  - text: They take turns; each gets about three
    correct: true
  - Each consumer gets all nine
  - Only the first consumer gets jobs until it disconnects
explain: Competing consumers get messages round-robin. In a Kafka consumer group on one partition, one member would take all nine.
```

```quiz
id: wq-prefetch
question: A slow consumer with prefetch 500 subscribes to a queue with 200 messages, then a fast consumer subscribes. What happens to the 200?
options:
  - They are split evenly
  - text: The slow consumer is pushed all 200 at once, and the fast one gets nothing until some come back
    correct: true
  - The fast consumer takes them from the slow one
  - The broker waits for both before delivering
explain: Delivered messages belong to their consumer until it answers or its channel closes.
```

```quiz
id: wq-crash
question: A consumer with prefetch 5 holds 5 unacknowledged messages and its process is killed. What happens to them?
options:
  - They are lost
  - They are acknowledged automatically
  - text: The broker requeues all 5 when the connection drops, marked redelivered
    correct: true
  - They wait 30 minutes for the consumer to come back
explain: Unacknowledged deliveries return when their channel closes. consumer_timeout is for consumers that stay connected and never answer.
```

```quiz
id: wq-reject
question: A consumer answers basic.reject with requeue=false, and the queue has no dead-letter exchange. What happens to the message?
options:
  - It is requeued at the back
  - text: It is discarded
    correct: true
  - It is sent back to the publisher
  - It stays unacknowledged
explain: With a dead-letter exchange configured, it would be dead-lettered instead.
```

```quiz
id: wq-kafka
question: Two members of one Kafka consumer group read a topic with one partition. Which describes the work split?
options:
  - Round-robin, like RabbitMQ
  - text: One member reads every record; the other is idle
    correct: true
  - Each member reads every record
  - The broker splits records by key between them
explain: A partition goes to one member of a consumer group. A share group would let both read it.
```

```quiz
id: wq-map
question: Which Kafka share-group acknowledgement matches RabbitMQ's basic.reject with requeue=true?
options:
  - ACCEPT
  - text: RELEASE
    correct: true
  - REJECT
  - RENEW
explain: RELEASE makes the record available again with its delivery count raised; REJECT archives it, like requeue=false.
```

```task
id: wq-requeue
title: Every email tried twice
goal: |
  The queue `emails` holds four messages. Using `~/lab/rabbitmq/amqp.py` (already built for you), first run a consumer that answers **requeue** to every message, so that each one goes back; stop it after four deliveries. Then run a second consumer that acknowledges everything, writing its output to `~/lab/rabbitmq/second.txt`. The queue must end empty, and every line of `second.txt` must show a redelivered message.
setup: |
  @include shared/rmq.sh
  stop_consumers
  install_amqp
  rm -f /home/learner/lab/rabbitmq/second.txt
  drop_queues emails
  rabbitmqadmin -q declare queue name=emails
  for m in mail-1 mail-2 mail-3 mail-4; do rabbitmqadmin -q publish routing_key=emails payload=$m; done
  wait_ready emails 4
hints:
  - "`python3 ~/lab/rabbitmq/amqp.py consume emails --prefetch 10 --ack requeue --max 4` rejects with requeue; a prefetch above four makes sure all four are delivered to it."
  - "Anything delivered to a consumer and not acknowledged when it stops is requeued too, with the redelivered flag."
  - "`python3 ~/lab/rabbitmq/amqp.py consume emails --idle 3 > ~/lab/rabbitmq/second.txt`"
checks:
  - name: second.txt has four redelivered emails
    run: grep -c 'redelivered=true body=mail-' /home/learner/lab/rabbitmq/second.txt
    expect: "4"
  - name: second.txt has no first deliveries
    run: grep -c 'redelivered=false' /home/learner/lab/rabbitmq/second.txt
    expect: "0"
  - name: every email appears once in second.txt
    run: grep -o 'body=mail-[0-9]' /home/learner/lab/rabbitmq/second.txt | sort | tr '\n' ' '
    expect: body=mail-1 body=mail-2 body=mail-3 body=mail-4
  - name: emails is empty
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages_ready messages_unacknowledged | awk '$1=="emails" {print $2, $3}'
    expect: "0 0"
    within: 20
solution: |
  python3 ~/lab/rabbitmq/amqp.py consume emails --prefetch 10 --ack requeue --max 4
  python3 ~/lab/rabbitmq/amqp.py consume emails --idle 3 > ~/lab/rabbitmq/second.txt
```

```task
id: wq-share
title: The same work in a share group
goal: |
  The topic `tasks` has one partition with six records, and the share group `crew` is set to start at the earliest offset. Read the topic with **two** console share consumers in the group `crew`, running at the same time in the background, each taking one record per fetch and bounded with `--timeout-ms`, writing to `~/lab/rabbitmq/crew1.txt` and `~/lab/rabbitmq/crew2.txt`. When both have stopped, every record must be acknowledged.
setup: |
  @include shared/rmq.sh
  stop_consumers
  mkdir -p /home/learner/lab/rabbitmq
  rm -f /home/learner/lab/rabbitmq/crew1.txt /home/learner/lab/rabbitmq/crew2.txt
  drop_group crew
  fresh_topic tasks 1
  seq 1 6 | sed 's/^/task-/' | kcat -b localhost:9092 -P -t tasks
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name crew --alter --add-config share.auto.offset.reset=earliest >/dev/null
hints:
  - "`kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group crew --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/rabbitmq/crew1.txt 2>/dev/null &`"
  - "Start the second the same way into crew2.txt, then `wait`."
  - "`kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group crew` shows `LAG 0` once every record is acknowledged; read LAG, not START-OFFSET, which can stay one behind."
checks:
  - name: crew has nothing left to acknowledge on partition 0
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group crew 2>/dev/null | awk '$1=="crew" && $2=="tasks" {print $3, $5}'
    expect: "0 0"
    within: 60
  - name: the two files hold the six tasks between them, each once
    run: cat /home/learner/lab/rabbitmq/crew1.txt /home/learner/lab/rabbitmq/crew2.txt | sort -V | tr '\n' ' '
    expect: task-1 task-2 task-3 task-4 task-5 task-6
    within: 60
solution: |
  for w in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group crew --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/rabbitmq/crew$w.txt 2>/dev/null & done
  wait
```
