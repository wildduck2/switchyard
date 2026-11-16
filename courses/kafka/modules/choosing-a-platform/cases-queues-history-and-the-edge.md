---
id: cases-queues-history-and-the-edge
title: "Cases: a job queue, a seven-year audit log, telemetry at the edge"
summary: "Three workloads, each reasoned through the nine questions and the flow to one product: a render-job queue with per-message retries, routing and priorities, an audit log that regulators want kept for seven years, and telemetry from wind turbines on small boxes with unreliable links. For each, the runners-up and what rules them out. Then build two of the answers on the node: the job queue as a RabbitMQ quorum queue with a delivery limit and a dead-letter exchange, and the audit log as a Kafka topic with seven years of retention."
minutes: 40
objectives:
  - Reason a job queue with per-message retries, routing and priorities to RabbitMQ, and say why share groups and SQS lose here
  - Reason a seven-year audit log to Kafka with tiered storage, and rule out the cloud logs, the queues and Redpanda's Community Edition
  - Reason edge telemetry with commands to devices to NATS JetStream with leaf nodes, bridged to a central log
  - Build a quorum queue with a delivery limit and a dead-letter exchange, and see a poison job dead-lettered
  - Set a topic's retention to seven years in milliseconds and read it back
sources:
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "Apache Kafka 4.4: Tiered storage"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "Apache Kafka 4.4: Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "NATS: leaf nodes"
    url: https://docs.nats.io/running-a-nats-service/configuration/leafnodes
resources:
  - title: "NATS: JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
    kind: docs
    note: Streams, consumers and the replication behind the edge answer, in the project's own docs.
---

## How the cases work

Each case gives a workload, written the way a team would describe it. You answer the nine questions, follow the flow, and name **one** product. A case is built so that one answer is defensible and the others lose on a stated requirement, not on taste: where two products could do the job, the scenario contains the fact that breaks the tie. The reasoning below each case shows the path; try the case yourself before reading it.

The graded answer file for this lesson takes the names of the last lesson's vocabulary. Make the lab folder and the AMQP client again (the reset emptied `~/lab`):

```sh runnable
mkdir -p ~/lab/choosing
cat > ~/lab/choosing/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

## Case 1: render jobs

> A print-shop service turns uploaded designs into print-ready PDFs. About 50 jobs a second at peak. Each job is done once by one of a pool of workers; nobody needs a job after it is done. Jobs are routed by type to separate worker pools (`render.pdf.eu`, `render.png.us`), and a new pool must be able to take a slice (`render.*.eu`) without the uploader changing. Rush orders jump the queue. A failed render is retried after a 10-minute pause, at most 5 times, and then parked for a human. The service runs in the company's own data centre, and its Python services already use an AMQP library.

The sheet: `replay=no`, `order=none`, `fanout=one`, `routing=broker`, `volume=low`, `retention=none`, `latency=seconds`, `eos=no`, `ops=self`, `licence=any`.

Through the flow: replay is no, so the queue branch. Q1 (share groups) would need jobs already in Kafka, and fails on two stated needs: share groups have no delayed retries and no priorities ([[share-groups]]), and the routing by pattern would be consumer code. Q2 (SQS) fails on `ops=self`, the data centre. Q3 fits every line: topic exchanges route by pattern at runtime ([[rabbitmq-compared]]), quorum queues have priorities (two levels on 4.0, "strict priority support with 32 priority levels" from 4.3, by the quorum queues page), a delivery limit, and dead-letter exchanges for the parked jobs, and the services already speak AMQP.

**Answer: RabbitMQ.** The 10-minute pause is the one part RabbitMQ does not do in one setting: the usual way is a retry queue with a message TTL whose dead-letter exchange leads back to the work queue, so a failed job waits out the TTL and returns. NATS JetStream (Q4) could do the pause with nak and a delay, and loses on the routing patterns being already AMQP and on priorities.

The limit and the parking lot are two queue arguments. Build them, with a job that always fails:

```console runnable
$ rabbitmqadmin declare exchange name=jobs-dlx type=fanout
exchange declared

$ rabbitmqadmin declare queue name=render-parked
queue declared

$ rabbitmqadmin declare binding source=jobs-dlx destination=render-parked
binding declared

$ rabbitmqadmin declare queue name=render queue_type=quorum arguments='{"x-delivery-limit": 5, "x-dead-letter-exchange": "jobs-dlx"}'
queue declared

$ python3 ~/lab/choosing/amqp.py publish amq.default render corrupt-pdf --confirm
ack 1 corrupt-pdf

$ python3 ~/lab/choosing/amqp.py consume render --prefetch 1 --ack requeue --idle 3 2>/dev/null | tail -n 1
delivery=6 redelivered=true x-delivery-count=5 body=corrupt-pdf

$ sudo rabbitmqctl -q list_queues name type messages | grep render
render	quorum	0
render-parked	classic	1
```

- **`declare exchange name=jobs-dlx type=fanout`** and the classic queue **`render-parked`** bound to it: the parking lot. A dead-letter exchange is an ordinary exchange.
- **`queue_type=quorum`**: the replicated queue type for queues that "typically exist for a long time, need high availability and are critical", in the quorum queues page's words, such as incoming orders.
- **`x-delivery-limit 5`**: the message may be redelivered 5 times; when the sixth delivery is returned too, it leaves the queue. **`x-dead-letter-exchange jobs-dlx`**: and goes there instead of being dropped.
- **`publish amq.default render corrupt-pdf --confirm`**: through the default exchange to the queue `render`; `--confirm` waits for the broker's ack, `ack 1`, which a quorum queue sends once the message is on disk on a majority (here the one node).
- **`consume ... --prefetch 1 --ack requeue`**: a worker that fails every time, one message at a time; `tail -n 1` keeps the last delivery. **`delivery=6`** is the first delivery plus five redeliveries, and **`x-delivery-count=5`** counts the five deliveries before it, the same pattern [[rabbitmq-compared]] saw with a limit of 3 (four deliveries, the last with count 3). After that sixth requeue the queue dead-letters the job, and the worker sees nothing more until its 3 idle seconds run out.
- **`list_queues name type messages`**: `grep render` keeps both queues and drops the header line. `render` is empty, and the job is parked in `render-parked`, waiting for a human.

[[rabbitmq-compared]] read the `x-death` header that tells the human why. In 4.0 to 4.2 the limit counts every delivery; 4.3 counts only failed ones, so check the version you run ([[rabbitmq-compared]]).

Clean up:

```console runnable
$ for q in render render-parked; do rabbitmqadmin -q delete queue name=$q; done

$ rabbitmqadmin -q delete exchange name=jobs-dlx
```

`-q` drops `rabbitmqadmin`'s confirmation lines.

## Case 2: an audit log for seven years

> A payments company must keep every account event for seven years, readable in order per account, for auditors and for rebuilding any account's history. Today 2,000 events a second. The risk, fraud and reporting teams read the same events now; new teams will read the history later. The company runs its own data centres and already runs Kafka and Kafka Connect for its data warehouse. Policy allows only OSI-approved open-source infrastructure.

The sheet: `replay=yes`, `order=key`, `fanout=many`, `routing=producer`, `volume=high`, `retention=years`, `latency=seconds`, `eos=no`, `ops=self`, `licence=open`.

Through the flow: replay yes, the log branch. L1 (edge) does not apply; L2 fails on `ops=self`, and the cloud logs fail on retention anyway: Kinesis keeps 365 days at most, Event Hubs 90, Pub/Sub 31 ([[cloud-services-compared]]). No exactly-once need (L3), no latency pressure that would push to diskless for cost (L4; diskless products are cloud object-storage designs, and this company runs its own data centres). L5, Pulsar, could keep seven years with its offloaders and is Apache-licensed; it loses on the stated fact that the company already runs Kafka and Connect, and would add three kinds of server ([[pulsar-and-the-rest]]). L6, Redpanda, fails on the licence, and its Tiered Storage needs its enterprise licence too ([[retention-and-tiered-storage]]). RabbitMQ streams and JetStream keep history only on the brokers' own disks ([[retention-and-tiered-storage]]).

**Answer: Kafka**, with tiered storage. Seven years at 2,000 events a second is tens of terabytes; tiered storage keeps the recent segments on broker disks and moves "completed log segments" to "external storage systems, such as HDFS or S3", behind the same offsets ([Tiered storage](https://kafka.apache.org/44/operations/tiered-storage/)). Its rules matter here: the broker needs `remote.log.storage.system.enable=true` and a RemoteStorageManager plugin, which Kafka does not ship; the topic needs `remote.storage.enable=true`, and `local.retention.ms` says how long segments stay on local disk; compacted topics are not supported, so the audit log uses `cleanup.policy=delete`.

Seven years in milliseconds, taking a year as 365 days:

```console runnable
$ echo $((7 * 365 * 24 * 3600 * 1000))
220752000000

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-audit --partitions 3 --config retention.ms=220752000000 --config cleanup.policy=delete
Created topic account-audit.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name account-audit --describe
Dynamic configs for topic account-audit are:
  cleanup.policy=delete sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:cleanup.policy=delete, DEFAULT_CONFIG:log.cleanup.policy=delete}
  retention.ms=220752000000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=220752000000}
```

- **`$((7 * 365 * 24 * 3600 * 1000))`**: shell arithmetic: days, hours, seconds, milliseconds. A legal "seven years" may mean calendar years, with leap days; a regulator's rule decides the exact number, and rounding up costs a few days of disk.
- **`--config retention.ms=220752000000`**: `retention.ms` is "the maximum time we will retain a log before we will discard old log segments" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)); the broker default is 7 days (`log.retention.hours=168`).
- **`--config cleanup.policy=delete`**: the default, stated so that nobody turns on compaction, which tiered storage does not support and which would remove old values of a key.
- **`Dynamic configs for topic account-audit are:`**: without `--all`, `--describe` lists only what is set on the topic itself, here the two `--config` values, in name order. The topic's other settings, and their defaults, appear only with `--all` ([[retention-and-tiered-storage]]).
- **`synonyms={...}`**: where each value can come from, the one that wins first. `cleanup.policy` shows its topic setting, `DYNAMIC_TOPIC_CONFIG`, ahead of the broker's built-in `DEFAULT_CONFIG:log.cleanup.policy=delete`. `retention.ms` shows only its topic setting: the 7-day default lives under another name, `log.retention.hours`, and the tool lists the broker chain only from `log.retention.ms` on, which nothing sets here, as [[retention-and-tiered-storage]] found in the source.

The node has no remote storage plugin configured, so this topic keeps everything on local disk; [[retention-and-tiered-storage]] ran tiered storage with the local-filesystem plugin Kafka's tests use. Retention is not immutability: an administrator can still shorten it or delete the topic, so where regulators require write-once storage, the archive's last copy belongs in an object store with its own retention lock, written by a sink connector ([[kafka-connect]]).

Clean up:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic account-audit
```

## Case 3: wind turbines

> An energy company runs 300 wind turbines. Each has a small box with 256 MB of memory and a mobile link that drops for hours at a time. The box collects 50 readings a second from the turbine's sensors and must keep them while the link is down, then forward them. The control room sends commands to one turbine (`turbine.117.pitch`) and expects a reply within a second when the link is up. Central analytics reads every reading. Only outbound connections are allowed from the sites.

The sheet for the edge: `replay=yes` (readings kept while offline, then forwarded), `order=key`, `fanout=many` (centrally), `routing=broker` (commands to one turbine, readings by subject), `volume=low` per site, `retention=days`, `latency=ms` for commands, `eos=no`, `ops=self`, `licence=any`.

Through the flow: replay yes, the log branch, and L1 fits before anything else: the edge, small boxes, flaky links, store and forward, commands to devices. A Kafka broker with its controller does not belong on a 256 MB box: the course's own measurement was 423 MB RSS for one combined node with a 256 MB heap (the spec's spike). Redpanda is lighter, but asks 512 MB in the lab's dev mode and has no request-reply. RabbitMQ could do MQTT and federation, but its commands to one device would be routing keys and reply queues on an Erlang node at every site. NATS JetStream is one static binary; a **leaf node** is "a NATS server that opens an outbound connection to a remote NATS system", needs "no inbound firewall rule, no public address" at the site, and local clients see "a regular NATS server" ([leaf nodes](https://docs.nats.io/running-a-nats-service/configuration/leafnodes)). A JetStream stream on the box keeps the readings while offline, and core NATS request-reply carries the commands on subjects per turbine ([[nats-jetstream-compared]]).

**Answer: NATS JetStream** at the edge. Central analytics may still read from Kafka: [[nats-jetstream-compared]] closed with "NATS between services and at the edge, Kafka as the durable event backbone, and a bridge between them", and [[kafka-connect]] named the NATS-Kafka bridge. The answer file asks for the edge product.

```mistakes
- **Putting delayed retries on a share group.** It redelivers at once; a pause needs a retry topic or a queue with TTL.
- **Sending a seven-year log to a cloud log.** Kinesis stops at 365 days, Event Hubs at 90, Pub/Sub at 31.
- **Compacting an audit log.** Compaction removes old values of a key, and tiered storage does not support compacted topics.
- **Treating retention as immutability.** An administrator can change retention.ms; a legal archive needs a locked copy.
- **Running a Kafka broker on a 256 MB edge box.** One combined node measured 423 MB here; edge sites want a small server that forwards.
```

## Practice

```quiz
id: cq-jobs-not-share
question: In case 1, which stated needs rule out Kafka share groups?
options:
  - text: A 10-minute pause before a retry
    correct: true
  - text: Priorities for rush orders
    correct: true
  - Each job done once by one worker
  - A pool of workers
explain: Share groups redeliver at once and have no priorities; one worker per job is exactly what they do.
```

```quiz
id: cq-delivery-limit
question: A quorum queue on RabbitMQ 4.0.5 has x-delivery-limit 5 and a dead-letter exchange. A consumer requeues every delivery of one message. What happens?
options:
  - It loops for ever
  - text: After the first delivery and 5 redeliveries, the message is dead-lettered to the exchange
    correct: true
  - It is dropped after 5 deliveries, even with a DLX
  - The queue is deleted
explain: Without a DLX it would be dropped; 4.0 to 4.2 count every delivery, 4.3 only failed ones.
```

```quiz
id: cq-audit-out
question: Why is Kinesis ruled out for case 2?
options:
  - It has no order
  - text: Its longest retention is 365 days, and the audit log needs seven years
    correct: true
  - It cannot be read by several applications
  - It needs the Kafka API
explain: Event Hubs stops at 90 days and Pub/Sub at 31.
```

```quiz
id: cq-audit-tiered
question: Which settings does seven years of audit history on Kafka with tiered storage need?
options:
  - text: remote.log.storage.system.enable=true and a RemoteStorageManager plugin on the brokers
    correct: true
  - text: remote.storage.enable=true and a long retention.ms on the topic
    correct: true
  - cleanup.policy=compact
  - min.insync.replicas=7
explain: Compacted topics are not supported by tiered storage; local.retention.ms sets how long segments stay on broker disk.
```

```quiz
id: cq-edge
question: What decides NATS JetStream for the turbines over Redpanda, which also runs as one binary?
options:
  - Redpanda cannot store data
  - text: Commands to one turbine with a reply within a second (request-reply on subjects), on a 256 MB box with outbound-only links, which leaf nodes are made for
    correct: true
  - NATS has higher throughput
  - Redpanda needs ZooKeeper
explain: Redpanda asks more memory and has no request-reply; the case says so on purpose.
```

```task
id: cq-answers
title: Three cases, three answers
goal: |
  Write this lesson's three answers to `~/lab/choosing/cases-a.txt`, one per line, in this order: `jobs=<product>`, `audit=<product>`, `edge=<product>`, with names from the last lesson's list (`kafka`, `share-groups`, `redpanda`, `diskless`, `rabbitmq`, `nats`, `pulsar`, `redis-streams`, `sqs`, `servicebus`, `pubsub`, `kinesis`, `eventhubs`, `managed-kafka`). For the turbines, name the product on the boxes.
folder: /home/learner/lab/choosing
setup: |
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/cases-a.txt
hints:
  - "Routing by pattern, priorities and a pause before retries, self-hosted, AMQP already in use: the queue branch's Q3."
  - "Seven years, an open-source licence, and Kafka and Connect already running."
  - "Outbound-only links, 256 MB boxes and commands to one device: branch L1."
checks:
  - name: the job queue
    run: sed -n 1p /home/learner/lab/choosing/cases-a.txt
    expect: jobs=rabbitmq
  - name: the audit log
    run: sed -n 2p /home/learner/lab/choosing/cases-a.txt
    expect: audit=kafka
  - name: the edge
    run: sed -n 3p /home/learner/lab/choosing/cases-a.txt
    expect: edge=nats
  - name: three lines
    run: wc -l < /home/learner/lab/choosing/cases-a.txt | tr -d ' '
    expect: "3"
solution: |
  printf 'jobs=rabbitmq\naudit=kafka\nedge=nats\n' > ~/lab/choosing/cases-a.txt
```

```task
id: cq-render-queue
title: The render queue, with a parking lot
goal: |
  Build case 1's queue in RabbitMQ: a fanout exchange `jobs-dlx` bound to a classic queue `render-parked`, and a quorum queue `render` with a delivery limit of 5 and `jobs-dlx` as its dead-letter exchange. Publish one job `corrupt-pdf` to `render`, then run a worker that requeues every delivery, with `~/lab/choosing/amqp.py`, until the job is parked.
folder: /home/learner/lab/choosing
setup: |
  @include shared/choose.sh
  stop_clients
  install_amqp
  drop_queues render render-parked
  drop_exchanges jobs-dlx
hints:
  - "`rabbitmqadmin declare queue name=render queue_type=quorum arguments='{\"x-delivery-limit\": 5, \"x-dead-letter-exchange\": \"jobs-dlx\"}'`"
  - "`python3 ~/lab/choosing/amqp.py publish amq.default render corrupt-pdf --confirm`, then `python3 ~/lab/choosing/amqp.py consume render --prefetch 1 --ack requeue --idle 3`"
checks:
  - name: render is a quorum queue with limit 5 and the DLX jobs-dlx
    run: curl -s http://guest:guest@localhost:15672/api/queues/%2F/render | python3 -c 'import json,sys; q=json.load(sys.stdin); a=q["arguments"]; print(q["type"], a.get("x-delivery-limit"), a.get("x-dead-letter-exchange"))'
    expect: quorum 5 jobs-dlx
  - name: the job is parked in render-parked
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages | awk '$1=="render-parked" {print $2}'
    expect: "1"
    within: 20
  - name: render is empty
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages | awk '$1=="render" {print $2}'
    expect: "0"
    within: 20
solution: |
  rabbitmqadmin declare exchange name=jobs-dlx type=fanout
  rabbitmqadmin declare queue name=render-parked
  rabbitmqadmin declare binding source=jobs-dlx destination=render-parked
  rabbitmqadmin declare queue name=render queue_type=quorum arguments='{"x-delivery-limit": 5, "x-dead-letter-exchange": "jobs-dlx"}'
  python3 ~/lab/choosing/amqp.py publish amq.default render corrupt-pdf --confirm
  python3 ~/lab/choosing/amqp.py consume render --prefetch 1 --ack requeue --idle 3
```

```task
id: cq-audit-topic
title: Seven years of retention
goal: |
  Create case 2's topic `account-audit` with 3 partitions, `cleanup.policy=delete` and a retention of seven years of 365 days, in milliseconds.
setup: |
  @include shared/choose.sh
  drop_topic account-audit
hints:
  - "`echo $((7 * 365 * 24 * 3600 * 1000))`"
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-audit --partitions 3 --config retention.ms=... --config cleanup.policy=delete`"
checks:
  - name: three partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic account-audit 2>/dev/null | grep -c '^account-audit:'
    expect: "3"
    within: 20
  - name: seven years of retention
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name account-audit --describe 2>/dev/null | grep -o 'retention.ms=[0-9]*' | head -n 1
    expect: retention.ms=220752000000
  - name: delete, not compact
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name account-audit --describe 2>/dev/null | grep -o 'cleanup.policy=[a-z,]*' | head -n 1
    expect: cleanup.policy=delete
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic account-audit --partitions 3 --config retention.ms=$((7 * 365 * 24 * 3600 * 1000)) --config cleanup.policy=delete
```
