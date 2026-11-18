---
id: producer-errors
title: Producer errors
summary: "When writes fail, the producer's error names the cause, if you can read it. Four drills: a min.insync.replicas above the replication factor, which the 4.4 leader caps so writes still go through, and what NOT_ENOUGH_REPLICAS means when it does come; RecordTooLargeException from the broker's and the client's size limits; a wrong bootstrap address that never connects; and a scratch node whose advertised.listeners names a host clients cannot reach, so the first connection works and every later one fails. Read each error, find its cause with kcat -L and kafka-configs.sh, fix it and prove the write goes through."
minutes: 45
objectives:
  - Read the Java producer's error lines, the retry warnings and the final exception, and tell a retriable error from a fatal one
  - Find a `min.insync.replicas` the ISR cannot meet with `kafka-configs.sh --describe --all`, say why Kafka 4.4 still accepts `acks=all` writes then, and fix it
  - Name the three size limits, `max.request.size`, `message.max.bytes` and the topic's `max.message.bytes`, and which side refuses a record that is too large
  - Make a client fail fast with `delivery.timeout.ms`, `request.timeout.ms` and `default.api.timeout.ms` while diagnosing
  - Tell a bootstrap problem from an advertised-listener problem with `kcat -L`, and fix `advertised.listeners` on a scratch node
sources:
  - title: "Producer configs: acks, delivery.timeout.ms, request.timeout.ms, max.request.size, retries"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Topic configs: min.insync.replicas, max.message.bytes"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs: listeners, advertised.listeners, message.max.bytes"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Partition.scala in Kafka 4.4 (the effective min ISR)"
    url: https://github.com/apache/kafka/blob/4.4/core/src/main/scala/kafka/cluster/Partition.scala
  - title: "Sender.java in Kafka 4.4 (the producer's retry warning)"
    url: https://github.com/apache/kafka/blob/4.4/clients/src/main/java/org/apache/kafka/clients/producer/internals/Sender.java
resources:
  - title: "RFC 2606: Reserved top level DNS names"
    url: https://www.rfc-editor.org/rfc/rfc2606
    kind: spec
    note: Why a host name ending in .invalid can never resolve, which makes it a safe wrong address for a drill.
---

## How a producer reports an error

The console producer is the Java producer with a small front end, so its errors look like any Java application's. Two kinds of line matter:

- **WARN lines while it retries.** A **retriable** error, one that may go away by itself (a leader moving, replicas catching up, a timeout), makes the producer try again, each time logging the error code it got back. It keeps trying until `delivery.timeout.ms` (2 minutes by default) has passed since the record was handed to `send()`.
- **One ERROR line when it gives up**, with the exception the application's callback gets. For a fatal, non-retriable error it comes at once.

In an application the same exception reaches the callback of `send()` or the future it returns, and only shows up if the code logs it. A producer that "just stops" is often one whose errors nobody prints.

Two minutes of retrying is right for production and too long for diagnosing. This lesson passes the client shorter timeouts with `--command-property`:

- **`delivery.timeout.ms=6000`**: give up on a record after 6 seconds in all.
- **`request.timeout.ms=3000`**: wait at most 3 seconds for each answer. The producer insists that `delivery.timeout.ms` be at least `linger.ms` plus `request.timeout.ms`, which 6000 is.

```console runnable
$ mkdir -p ~/lab/producer
```

## Drill 1: a minimum the topic cannot meet

A topic on the single node, created with `min.insync.replicas=2`, as might be copied from a three-broker production config into a test cluster:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1 --config min.insync.replicas=2
Created topic payments.
```

The create succeeds: nothing checks `min.insync.replicas` against the replication factor. **Symptom**, expected: a producer with `acks=all`, the default since Kafka 3.0, should be refused:

```console runnable
$ echo p1 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments --command-property acks=all --command-property delivery.timeout.ms=6000 --command-property request.timeout.ms=3000 2> ~/lab/producer/payments.log

$ grep -c 'NOT_ENOUGH_REPLICAS' ~/lab/producer/payments.log
0

$ grep -m 1 'NOT_ENOUGH_REPLICAS' ~/lab/producer/payments.log | cut -c1-220

$ grep -A1 'ERROR' ~/lab/producer/payments.log | cut -c1-200
```

Nothing: no `NOT_ENOUGH_REPLICAS`, no `ERROR`, and the producer exited without a word. The write went through, as the verification below shows. The 4.4 leader does not hold a partition to a minimum it can never meet: for `acks=all` it uses the smaller of `min.insync.replicas` and the replication factor, which the source calls the effective min ISR ("In case there are such setting, the effective min ISR of min(replication factor, min ISR) is returned here", `Partition.scala`). One replica, so a minimum of one.

**Evidence** that the setting is still wrong: compare the two numbers:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments | grep Partition:
	Topic: payments	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --all --entity-type topics --entity-name payments | grep min.insync
  min.insync.replicas=2 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:min.insync.replicas=2, DYNAMIC_DEFAULT_BROKER_CONFIG:min.insync.replicas=1, DEFAULT_CONFIG:min.insync.replicas=1}
```

`--all` lists every setting with its source ([[configuration-and-tuning]] read the synonyms chain): the topic's own value, 2, overrides the cluster default of 1. The ISR has one member and can never have two, since the topic has one replica. **Cause**: a minimum the topic cannot meet. It costs no writes here, but the tools disagree about it: `kafka-topics.sh --under-min-isr-partitions` compares the ISR with the configured value and lists `payments-0`, an alarm with no outage behind it, while the broker's `UnderMinIsrPartitionCount` metric uses the effective minimum and does not count it. The broker logged no refusal either, since there was none:

```console runnable
$ grep -c 'NotEnoughReplicas' /var/log/kafka/server.log
0
```

**Where `NOT_ENOUGH_REPLICAS` does come from** is an ISR that shrinks below a minimum the topic can meet: replication factor 3, `min.insync.replicas=2`, and two of the replicas out of the ISR, as the first lesson's `orders` would be after a second broker loss (`--under-min-isr-partitions` lists it). The leader refuses each `acks=all` write, and the Java producer logs a WARN line for every attempt, `Got error produce response with correlation id N on topic-partition orders-0, retrying (2147483646 attempts left). Error: NOT_ENOUGH_REPLICAS` (`retries` is effectively unlimited), until `delivery.timeout.ms` runs out. The final ERROR then carries a `TimeoutException` (`Expiring 1 record(s) for orders-0:... ms has passed since batch creation`), which alone would send you looking for a network problem, or the `NotEnoughReplicasException` itself, depending on where the record was when the time ran out. Always read the first WARN, not only the last ERROR. The fix there is to bring the missing replicas back into the ISR.

`acks=1` would get past that error: the leader alone acknowledges, and the minimum is only checked for `acks=all`. That is a way to lose data quietly, not a fix. Here, **fix** the minimum to one the topic can meet, and **verify**:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name payments --add-config min.insync.replicas=1
Completed updating config for topic payments.

$ echo p1 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments --command-property acks=all --command-property delivery.timeout.ms=6000 --command-property request.timeout.ms=3000 && kcat -b localhost:9092 -C -t payments -e -q
p1
p1
```

Two `p1` records: the one written before the fix and the one after.

## Drill 2: RecordTooLargeException

Three limits decide how big a record may be, one in the client and two on the server:

| Setting | Where | Default | Refused by |
| --- | --- | --- | --- |
| `max.request.size` | producer | 1048576 (1 MiB) | the producer itself, before sending |
| `message.max.bytes` | broker | 1048588 | the broker, for every topic without its own value |
| `max.message.bytes` | topic | the broker's `message.max.bytes` | the broker, for that topic |

The server-side limits apply to a whole **record batch** after compression, so a single record must fit with the batch's few dozen bytes of overhead. A topic with a 1 KB limit:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic uploads --partitions 1 --config max.message.bytes=1024
Created topic uploads.

$ head -c 3000 /dev/zero | tr '\0' x > ~/lab/producer/upload.txt; wc -c < ~/lab/producer/upload.txt
3000

$ kafka-console-producer.sh --bootstrap-server localhost:9092 --topic uploads < ~/lab/producer/upload.txt 2>&1 | grep -A1 ERROR | cut -c1-200
[2026-11-15 03:11:27,185] ERROR Error when sending message to topic uploads with key: null, value: 3000 bytes with error: (org.apache.kafka.clients.producer.internals.ErrorLoggingCallback)
org.apache.kafka.common.errors.RecordTooLargeException: The request included a message larger than the max message size the server will accept.
```

`head -c 3000 /dev/zero | tr '\0' x` makes 3,000 `x` characters with no newline, one record. The ERROR line is the console producer's callback, `ErrorLoggingCallback`, and the next line the exception it got. This error came back from the broker, at once, with no retries: `MESSAGE_TOO_LARGE` is not retriable, since sending the same bytes again cannot help. Now a record over the client's own limit, 2 MB:

```console runnable
$ head -c 2000000 /dev/zero | tr '\0' x | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic uploads 2>&1 | grep -A1 ERROR | tail -n 1 | cut -c1-200
org.apache.kafka.common.errors.RecordTooLargeException: The message is 2000088 bytes when serialized which is larger than 1048576, which is the value of the max.request.size configuration.
```

This one never left the client, and its message names the setting: 2,000,000 bytes of value came to 2,000,088 bytes once serialized as a record in a batch. Two different texts for one exception class: "the server will accept" means the broker or topic limit, "max.request.size" the producer's. **Fix** the one that refused, or make the record smaller (compression, or storing big payloads elsewhere and sending a reference, the usual answer for anything in megabytes):

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name uploads --add-config max.message.bytes=8192
Completed updating config for topic uploads.

$ kafka-console-producer.sh --bootstrap-server localhost:9092 --topic uploads < ~/lab/producer/upload.txt && kcat -b localhost:9092 -C -t uploads -e -q | wc -c
3001
```

3,000 bytes and the newline kcat prints after the value. Consumers and followers need no change: their fetch limits (`max.partition.fetch.bytes`, `fetch.max.bytes`, `replica.fetch.max.bytes`) are soft, and a batch bigger than them is still returned whole when it is the first one in the fetch.

## Drill 3: the wrong bootstrap address

A client's `bootstrap.servers` is only where it makes **first contact**. A wrong one never connects at all. kcat says so plainly, here with a 5-second limit:

```console runnable
$ kcat -b localhost:9999 -L -m 5
%3|1794712292.088|FAIL|rdkafka#producer-1| [thrd:localhost:9999/bootstrap]: localhost:9999/bootstrap: Connect to ipv4#127.0.0.1:9999 failed: Connection refused (after 0ms in state CONNECT)
%3|1794712292.140|FAIL|rdkafka#producer-1| [thrd:localhost:9999/bootstrap]: localhost:9999/bootstrap: Connect to ipv4#127.0.0.1:9999 failed: Connection refused (after 0ms in state CONNECT, 1 identical error(s) suppressed)
% ERROR: Failed to acquire metadata: Local: Broker transport failure (Are the brokers reachable? Also try increasing the metadata timeout with -m <timeout>?)
```

The two `FAIL` lines are librdkafka's log of the refused connections to `localhost:9999/bootstrap`, the second counting a repeat it suppressed, and the `% ERROR:` line is kcat giving up on the metadata it asked for. The Java tools keep retrying for a minute (`default.api.timeout.ms`, 60 seconds) before they give up. A small properties file shortens that, and is worth keeping for diagnosing:

```console runnable
$ printf 'request.timeout.ms=3000\ndefault.api.timeout.ms=5000\n' > ~/lab/producer/fast.properties

$ kafka-topics.sh --bootstrap-server localhost:9999 --command-config ~/lab/producer/fast.properties --list 2>&1 | grep -E 'WARN|Error' | sort -u | cut -c1-160
Error while executing topic command : Timed out waiting for a node assignment. Call: listTopics
[2026-11-15 03:11:37,813] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:37,915] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:38,121] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:38,324] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:38,831] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:39,542] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:40,553] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:41,576] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
[2026-11-15 03:11:42,503] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9999) could not be established. Node may not be a
```

`--command-config` hands the file's settings to the tool's admin client, and it gave up after 5 seconds: `Timed out waiting for a node assignment` means it never found a broker to send `listTopics` to. `sort -u` merges nothing here, since each WARN line starts with its own timestamp; their spacing shows the reconnect backoff growing from `reconnect.backoff.ms` (50 ms) toward `reconnect.backoff.max.ms` (1 second). **Node -1** is the giveaway: a negative id is a bootstrap address, a broker the client has not learned anything about yet. "Connection refused" or "could not be established" to node -1 means wrong host, wrong port, a broker that is down, or a firewall: check `bootstrap.servers` and the broker's `listeners`.

## Drill 4: the wrong advertised listener

The harder case connects fine at first. After the first contact, a client asks the cluster for its metadata, and from then on it talks to each broker at the address the broker **advertises** in `advertised.listeners`, not at the bootstrap address. A broker advertising a name the clients cannot resolve or reach works for that first request and fails for every one after it. Docker and Kubernetes setups hit this all the time: the broker advertises its container's name, which only resolves inside the container network.

Build a scratch node to see it, node 8, a single-node cluster of its own on port 9492 (controller 9493), advertising `broker.invalid`, a name that can never resolve (RFC 2606 reserves `.invalid`). Its config goes in `~/lab/producer/n8` and its data and logs in `/var/lib/klab/n8`, which the sandbox reset clears:

```sh runnable
mkdir -p ~/lab/producer/n8 /var/lib/klab/n8/logs
cat > ~/lab/producer/n8/server.properties <<'PROPS'
process.roles=broker,controller
node.id=8
controller.quorum.bootstrap.servers=localhost:9493
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://broker.invalid:9492
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/var/lib/klab/n8/data
num.partitions=1
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
PROPS
```

It is the course node's config with other ports, another node id, and the one mistake on the `advertised.listeners` line. Format it as a new cluster and start it with a small heap, as [[installing-kafka]] did:

```console runnable
$ kafka-storage.sh format --standalone -t "$(kafka-storage.sh random-uuid)" -c ~/lab/producer/n8/server.properties | grep -v '^Bootstrap metadata'
Formatting dynamic metadata voter directory /var/lib/klab/n8/data with metadata.version 4.4-IV2.

$ LOG_DIR=/var/lib/klab/n8/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon ~/lab/producer/n8/server.properties

$ i=0; until grep -q 'Kafka Server started' /var/lib/klab/n8/logs/server.log 2>/dev/null || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; echo "started after $i s"
started after 2 s
```

`--standalone` makes node 8 the one voter of its own new quorum, as the course's node was made, which is why the line says `dynamic metadata voter directory`. The node started: nothing checks at startup that the advertised name resolves. **Symptom**: a producer cannot write, though the port answers:

```console runnable
$ echo hello | kcat -b localhost:9492 -P -t greetings -X message.timeout.ms=5000 2>&1 | cut -c1-160
%3|1794712307.945|FAIL|rdkafka#producer-1| [thrd:broker.invalid:9492/8]: broker.invalid:9492/8: Failed to resolve 'broker.invalid:9492': Name or service not kno
% ERROR: Local: Host resolution failure: broker.invalid:9492/8: Failed to resolve 'broker.invalid:9492': Name or service not known (after 36ms in state CONNECT)
% ERROR: Local: All broker connections are down: 1/1 brokers are down: terminating
```

The failing connection is not to `localhost:9492`, the address we gave, but to **`broker.invalid:9492/8`**: broker 8, at an address kcat learned from somewhere. The last line says kcat counts one broker, broker 8, and it is down, so kcat stops at once instead of waiting out the 5 seconds: after the first answer it uses the brokers that answer named, not the bootstrap address. **Evidence**: ask what the cluster tells its clients:

```console runnable
$ kcat -b localhost:9492 -L -m 5
%3|1794712308.007|FAIL|rdkafka#producer-1| [thrd:broker.invalid:9492/8]: broker.invalid:9492/8: Failed to resolve 'broker.invalid:9492': Name or service not known (after 2ms in state CONNECT)
%3|1794712309.015|FAIL|rdkafka#producer-1| [thrd:broker.invalid:9492/8]: broker.invalid:9492/8: Failed to resolve 'broker.invalid:9492': Name or service not known (after 5ms in state CONNECT, 1 identical error(s) suppressed)
% ERROR: Failed to acquire metadata: Local: Timed out
```

`kcat -L` cannot even print the metadata. Its first contact, `localhost:9492`, answered, and the answer named broker 8 at **`broker.invalid:9492`**, the address in `advertised.listeners`. From then on kcat sends its requests to that address, which does not resolve, so its own metadata request times out; the `FAIL` lines say where it tried. That is the signature: the bootstrap port answers, and every connection after it goes to a name from `advertised.listeners`. The Java tools fail the same way, since an admin client also talks to brokers at their advertised addresses:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9492 --command-config ~/lab/producer/fast.properties --list 2>&1 | grep -E 'Error|resolve|UnknownHost' | sort -u | cut -c1-160
	at org.apache.kafka.clients.ClientUtils.resolve(ClientUtils.java:203)
	at org.apache.kafka.clients.ClusterConnectionStates$NodeConnectionState.resolveAddresses(ClusterConnectionStates.java:536)
	at org.apache.kafka.clients.DefaultHostResolver.resolve(DefaultHostResolver.java:27)
Error while executing topic command : Timed out waiting for a node assignment. Call: listTopics
[2026-11-15 03:11:54,156] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:54,208] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:54,305] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:54,517] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:54,900] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:55,826] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:56,829] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:57,723] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
[2026-11-15 03:11:58,566] WARN [AdminClient clientId=adminclient-1] Error connecting to node broker.invalid:9492 (id: 8 rack: null isFenced: false) (org.apache.
java.net.UnknownHostException: broker.invalid
java.net.UnknownHostException: broker.invalid: Name or service not known
```

The admin client got the same answer from the bootstrap address and then tried node 8 at its advertised name: one WARN line per attempt, `Error connecting to node broker.invalid:9492 (id: 8 ...)`, and under them the exception, `java.net.UnknownHostException: broker.invalid`, with a few lines of its stack trace that the grep also matched. **Cause**: `advertised.listeners` names a host the clients cannot resolve. The rule for it: every client must be able to reach every broker at every advertised address of the listener it uses. When clients sit on different networks, inside and outside a container platform, a broker gets one listener per network, each advertised with the name that works there.

**Fix**: set the address clients can use, and restart the node, since `advertised.listeners` is read at startup:

```console runnable
$ sed -i 's|^advertised.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9492|' ~/lab/producer/n8/server.properties

$ kafka-server-stop.sh --node-id=8

$ i=0; while pgrep -f 'lab/producer/[n]8/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done

$ LOG_DIR=/var/lib/klab/n8/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon ~/lab/producer/n8/server.properties

$ i=0; until kcat -b localhost:9492 -L -m 2 2>/dev/null | grep -q 'broker 8 at localhost:9492' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; echo "advertised after $i s"
advertised after 0 s
```

`sed -i` rewrites the line in place. `kafka-server-stop.sh --node-id=8` sends SIGTERM to the Kafka process whose config has `node.id=8`, prints nothing, and leaves the course's node alone. The first loop waits until that process has gone; the `[n]` keeps `pgrep` from matching its own shell. The last loop waits until the metadata names the new address, which it did at the first try. Each gives up after 60 tries so a missing state cannot hang the lab. **Verify**:

```console runnable
$ echo hello | kcat -b localhost:9492 -P -t greetings && kcat -b localhost:9492 -C -t greetings -e -q
hello
```

Stop node 8 now; it uses memory the next drills need:

```console runnable
$ kafka-server-stop.sh --node-id=8
```

## Which error, which cause

| The producer says | Retriable | Usually means | Look at |
| --- | --- | --- | --- |
| `NOT_ENOUGH_REPLICAS` | yes | ISR below `min.insync.replicas` (capped at the replication factor) | `--under-min-isr-partitions`, the topic's `min.insync.replicas` |
| `NOT_ENOUGH_REPLICAS_AFTER_APPEND` | yes | the ISR shrank while the write waited for it | the same, and the replicas' health |
| `NOT_LEADER_OR_FOLLOWER`, `LEADER_NOT_AVAILABLE` | yes | a leader is moving; brief during elections | lasting: `--unavailable-partitions` |
| `RecordTooLargeException` | no | a record over one of the three size limits | the message names the side |
| `TimeoutException: Expiring N record(s)` | (the final error) | retries ran out; the WARN lines say why | the first WARN line |
| `TimeoutException: Topic X not present in metadata` | (the final error) | the topic does not exist and auto-creation is off, or no broker reachable | `kafka-topics.sh --list`, `kcat -L` |
| connection to node -1 fails | | wrong `bootstrap.servers`, broker down, firewall | the address and port |
| connection to node N fails, N not negative | | the advertised address is wrong or unreachable | `kcat -L`, `advertised.listeners` |
| `TopicAuthorizationException`, `SaslAuthenticationException` | no | ACLs or credentials | [[security]] |

```mistakes
- **Reading only the last line.** The final `TimeoutException` hides the cause; the WARN lines before it carry the broker's error code.
- **Switching to acks=1 to get past NOT_ENOUGH_REPLICAS.** Writes succeed and the durability you configured is gone. Bring the replicas back into the ISR.
- **Trusting a topic's min.insync.replicas without its replication factor.** A minimum above the replication factor protects nothing: the leader caps it, and `--under-min-isr-partitions` lists the partition for ever.
- **Raising only max.request.size.** The broker or the topic refuses the record next; the error text says which limit refused it.
- **Debugging bootstrap.servers when the advertised address is wrong.** If the first contact works and later connections fail, it is advertised.listeners. `kcat -L` shows both.
- **Advertising 0.0.0.0 or a container name.** Advertise a name every client can resolve and reach; use one listener per network if clients sit on several.
- **Leaving diagnostic timeouts in production.** The short `delivery.timeout.ms` here makes errors quick to see and would make a production producer drop records during a normal leader election.
```

## Practice

```quiz
id: pe-timeout
question: 'A producer''s log ends with "TimeoutException: Expiring 1 record(s) for orders-0", and the lines before it are WARN lines with "Error: NOT_ENOUGH_REPLICAS". What is the cause?'
options:
  - The network to the broker is slow
  - text: The partition's ISR is below min.insync.replicas, and the producer retried until delivery.timeout.ms ran out
    correct: true
  - The record is too large
  - The producer's linger.ms is too long
explain: The final error says retries ran out; the WARN lines say why each attempt failed.
```

```quiz
id: pe-too-large
question: 'RecordTooLargeException says: "The request included a message larger than the max message size the server will accept." Which setting do you check first?'
options:
  - The producer's max.request.size
  - text: The topic's max.message.bytes, then the broker's message.max.bytes
    correct: true
  - The consumer's max.partition.fetch.bytes
  - The broker's socket.request.max.bytes
explain: That wording is the broker's refusal; the client's own limit names max.request.size.
```

```quiz
id: pe-advertised
question: "On a laptop, `kcat -b kafka-1:9092 -L` fails, and its FAIL lines say `kafka-1.internal:9092/1: Failed to resolve 'kafka-1.internal:9092'`. Producers on the laptop time out. Where is the problem?"
options:
  - text: The broker advertises kafka-1.internal, a name the laptop cannot resolve or reach
    correct: true
  - bootstrap.servers is wrong
  - The topic has too few partitions
  - The laptop's kcat is too old
explain: kcat could only have learned kafka-1.internal from the broker's first answer, so the first contact worked; everything after it uses the advertised address.
```

```quiz
id: pe-node-minus
question: A client logs "Connection to node -1 (localhost/127.0.0.1:9999) could not be established". What does node -1 tell you?
options:
  - The broker with id -1 is fenced
  - text: It is a bootstrap address the client has not learned anything about yet, so first contact is failing
    correct: true
  - The controller is down
  - The partition has no leader
explain: Real brokers have non-negative ids, learned from metadata after first contact.
```

```task
id: pe-advertised-task
title: Fix the advertised listener
goal: |
  The scratch node 8 (config `~/lab/producer/n8/server.properties`, logs in `/var/lib/klab/n8/logs`) is running, and no client can produce to it on `localhost:9492`. Find out why, fix its configuration so that clients on this machine can use it, restart it, and produce the record `hello` to the topic `greetings` on it.
setup: |
  @include shared/n8.sh
  n8_build broker.invalid
folder: /home/learner/lab/producer
hints:
  - "`kcat -b localhost:9492 -L -m 5` shows the address node 8 gives clients."
  - "Change the `advertised.listeners` line to `PLAINTEXT://localhost:9492`, then `kafka-server-stop.sh --node-id=8`, wait for the process to go, and start it again with `LOG_DIR=/var/lib/klab/n8/logs KAFKA_HEAP_OPTS=\"-Xmx192m -Xms192m\" kafka-server-start.sh -daemon ~/lab/producer/n8/server.properties`."
checks:
  - name: node 8 advertises localhost:9492
    run: kcat -b localhost:9492 -L -m 5 2>/dev/null | grep -c 'broker 8 at localhost:9492'
    expect: "1"
    within: 60
  - name: greetings on node 8 holds hello
    run: timeout 20 kcat -b localhost:9492 -C -t greetings -e -q 2>/dev/null | grep -cx hello
    match: '[1-9][0-9]*'
solution: |
  kcat -b localhost:9492 -L -m 5
  sed -i 's|^advertised.listeners=.*|advertised.listeners=PLAINTEXT://localhost:9492|' ~/lab/producer/n8/server.properties
  kafka-server-stop.sh --node-id=8
  i=0; while pgrep -f 'lab/producer/[n]8/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  LOG_DIR=/var/lib/klab/n8/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon ~/lab/producer/n8/server.properties
  i=0; until kcat -b localhost:9492 -L -m 2 2>/dev/null | grep -q 'broker 8 at localhost:9492' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  echo hello | kcat -b localhost:9492 -P -t greetings
```

```task
id: pe-too-large-task
title: Get the scan in
goal: |
  `~/lab/producer/scan.txt` holds one line of 3,000 characters, and producing it to the topic `scans` on localhost:9092 fails. Find which limit refuses it and raise that limit, without changing the record, so that `scans` holds the line as one record.
setup: |
  @include shared/node.sh
  default_node
  labdir producer
  head -c 3000 /dev/zero | tr '\0' s > /home/learner/lab/producer/scan.txt
  fresh_topic scans 1 --config max.message.bytes=1024
hints:
  - "Produce it once with `kafka-console-producer.sh --bootstrap-server localhost:9092 --topic scans < ~/lab/producer/scan.txt` and read the exception's wording."
  - "\"the server will accept\" is the topic's `max.message.bytes`: `kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name scans --add-config max.message.bytes=8192`"
checks:
  - name: scans holds one record of 3,000 characters
    run: timeout 20 kcat -b localhost:9092 -C -t scans -e -q | awk '{print length($0)}' | sort -u
    expect: "3000"
  - name: the topic's limit was raised above 3,000 bytes
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name scans | grep -o 'max.message.bytes=[0-9]*' | head -n 1 | cut -d= -f2 | awk '{print ($1 > 3000)}'
    expect: "1"
solution: |
  kafka-console-producer.sh --bootstrap-server localhost:9092 --topic scans < ~/lab/producer/scan.txt
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name scans --add-config max.message.bytes=8192
  kafka-console-producer.sh --bootstrap-server localhost:9092 --topic scans < ~/lab/producer/scan.txt
```
