---
id: disks-and-log-directories
title: Disks and log directories
summary: "Disks fill up and fail, and Kafka's answer depends on which directory it was. Give the node a second log directory, find the partitions that use the space with kafka-log-dirs.sh, see how retention treats the active segment (an idle topic is emptied, a busy one keeps its active segment until it rolls), then make the second directory unwritable as a failing disk would and watch the broker take it offline: the error in kafka-log-dirs.sh, the offline partition, the lines in server.log. Bring it back, and learn what a full disk does, what never to do about it, and what to do instead."
minutes: 45
objectives:
  - Find which partitions use a broker's disk with `kafka-log-dirs.sh` and `du`, and rank them
  - Explain why retention cannot delete an active segment that still receives records, and make such a topic's data expire with `segment.ms`
  - Say what a broker does when a log directory fails, and when it shuts down instead (`log.dir.failure.timeout.ms`, the metadata directory)
  - Read an offline directory in `kafka-log-dirs.sh`, `--unavailable-partitions` and `server.log`, and bring it back
  - "Handle a full disk safely: retention, `kafka-delete-records.sh`, moving replicas, cordoning with `cordoned.log.dirs`, and never deleting segment files by hand"
sources:
  - title: "Broker configs: log.dirs, metadata.log.dir, log.dir.failure.timeout.ms, cordoned.log.dirs, log.retention.check.interval.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs: retention.ms, segment.ms, segment.bytes, cleanup.policy"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Basic Kafka operations: decommissioning log directories"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "KIP-858: Handle JBOD broker disk failure in KRaft"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-858%3A+Handle+JBOD+broker+disk+failure+in+KRaft
  - title: "LogDirsCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/LogDirsCommand.java
  - title: "Monitoring: OfflineLogDirectoryCount"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "KIP-1066: Mechanism to cordon brokers and log directories"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1066%3A+Mechanism+to+cordon+brokers+and+log+directories
---

## A second directory

A broker can keep its partitions in several directories, `log.dirs`, usually one per disk (JBOD, "just a bunch of disks"). [[reassignment-and-scaling]] moved replicas between them. Here the second directory is the one that fails. Real disks cannot be made to fail on purpose, and a non-root learner cannot fill one safely, so the drill uses a directory under `~/lab` and takes away its write permission: to the broker, a directory it can no longer write to is a failed disk, the same as one that ran out of space or was remounted read-only after errors. Everything is undone by putting the permission back.

`log.dirs` is read only at startup, so the node has to be stopped, its config changed, the new directory formatted for this cluster, and the node started again. The same restart also sets `log.retention.check.interval.ms` to 5 seconds instead of 5 minutes, as [[the-log-on-disk]] did, for the retention drill below:

```console runnable
$ kafka-server-stop.sh --node-id=1

$ i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done

$ mkdir -p ~/lab/disk/data2

$ sed -i 's|^log.dirs=.*|log.dirs=/var/lib/kafka/data,/home/learner/lab/disk/data2|' /etc/kafka/server.properties

$ echo 'log.retention.check.interval.ms=5000' >> /etc/kafka/server.properties

$ grep -E '^log\.' /etc/kafka/server.properties
log.dirs=/var/lib/kafka/data,/home/learner/lab/disk/data2
log.retention.check.interval.ms=5000

$ kafka-storage.sh format --cluster-id "$(sed -n 's/^cluster.id=//p' /var/lib/kafka/data/meta.properties)" --config /etc/kafka/server.properties --ignore-formatted --no-initial-controllers | grep -v '^Bootstrap metadata'
Formatting data directory /home/learner/lab/disk/data2 with metadata.version 4.4-IV2.

$ /usr/local/lib/sandbox/start.d/kafka
```

`kafka-server-stop.sh --node-id=1` stops the Kafka process whose config has `node.id=1`, the course's node, cleanly; the loop waits until it is gone, and gives up after 60 tries so a missing state cannot hang the lab. The cluster ID comes from the first directory's `meta.properties`, so the new directory belongs to the same cluster, and `--ignore-formatted` skips the first directory, which is formatted already.

`--no-initial-controllers` is there because of a 4.4 rule: on a node of a cluster with a dynamic quorum, one that finds its controllers through `controller.quorum.bootstrap.servers` and has no fixed `controller.quorum.voters`, as this node does, `format` refuses to run until it is given one of `--standalone`, `--initial-controllers` or `--no-initial-controllers`, which say how the quorum starts. `--standalone` makes this node the only voter of a new quorum and `--initial-controllers` lists the voters of a new quorum; both are for the first format of a cluster. This quorum exists already, since the node was formatted with `--standalone` when the lab was built, so `--no-initial-controllers` says to write no voters at all, the flag for adding a directory or a node to a running cluster. The tool then prints one line for the one directory it formatted, a `data directory`, which holds no metadata log; `grep -v` drops the long `Bootstrap metadata` line it prints as well. `/usr/local/lib/sandbox/start.d/kafka` is the lab's own start script, the one the machine runs at boot: it starts the node and returns once it answers. The sandbox reset puts the original config back before the next lesson.

The first directory in `log.dirs` also holds the **metadata log**, `__cluster_metadata`, unless `metadata.log.dir` says otherwise ("If it is not set, the metadata log is placed in the first log directory from log.dirs"). That will matter.

## Where the space goes

Two topics of different sizes, one with two partitions. The broker puts each new partition in the directory that holds the fewest at that moment ([KIP-1066](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1066%3A+Mechanism+to+cordon+brokers+and+log+directories) describes the rule), so the directories fill about evenly:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --partitions 1
Created topic clicks.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic photos --partitions 2
Created topic photos.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic clicks --num-records 20000 --record-size 200 --throughput -1 | tail -n 1 | cut -d, -f1
20000 records sent

$ for p in 0 1; do seq 1 10 | sed "s/^/photo-$p-/" | kcat -b localhost:9092 -P -t photos -p $p; done

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list clicks,photos
Querying brokers for log directories information
Received log directory information from brokers 1
{"brokers":[{"broker":1,"logDirs":[{"partitions":[{"partition":"clicks-0","size":4199261,"offsetLag":0,"isFuture":false},{"partition":"photos-0","size":222,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/kafka/data"},{"partitions":[{"partition":"photos-1","size":222,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/home/learner/lab/disk/data2"}]}],"version":1}
```

`kafka-log-dirs.sh` asks each broker, with the DescribeLogDirs request, what is in each of its directories. It prints two lines of progress, then one line of JSON: for each broker, for each `logDir`, its `partitions` with their **`size`** in bytes, **`isFuture`** (true for a copy being built by a move between directories), **`offsetLag`**, which means something only for such a future copy, how far it is behind the current one, and is 0 for every ordinary replica, and an **`error`**, `null` while the directory is healthy. Here `clicks-0` and `photos-0` landed in `data`, `photos-1` in `data2`. `--topic-list` limits it to some topics; without it, every topic is listed, including `__consumer_offsets` once a group has used the broker.

`photos-1` is the one in `data2`. To rank the partitions by size on a broker with hundreds, cut the JSON into one partition per line and sort:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe | grep '^{' | grep -o '"partition":"[^"]*","size":[0-9]*' | sed 's/"partition":"\([^"]*\)","size":\([0-9]*\)/\2 \1/' | sort -rn | head -n 3
4199261 clicks-0
222 photos-1
222 photos-0

$ du -sh /var/lib/kafka/data/clicks-0 ~/lab/disk/data2
4.1M	/var/lib/kafka/data/clicks-0
28K	/home/learner/lab/disk/data2
```

`grep '^{'` keeps the JSON line; `grep -o` prints each `"partition":"...","size":N` pair on its own line; `sed` turns each into `size name`; `sort -rn` sorts numerically, largest first. `du -sh` is the disk's own view. The two differ: `size` counts the segments' data, `du` the blocks the files take, index files included. For `clicks-0` that is 4.1M against 4,199,261 bytes; `data2` takes 28K for a 222-byte partition, since every small file there, the checkpoints and `meta.properties` too, takes at least one 4 KB block. When a disk is filling, this ranking says which topics to look at.

## Retention and the active segment

The most common "the disk is filling though we set retention" is the active segment. First, what retention does with it on a topic that receives nothing. Give `clicks` a 15-second retention and wait well past it; then keep it busy, one record a second for 25 seconds, and look again:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name clicks --add-config retention.ms=15000
Completed updating config for topic clicks.

$ sleep 25; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks --time -2
clicks:0:20000

$ ls /var/lib/kafka/data/clicks-0/*.log
/var/lib/kafka/data/clicks-0/00000000000000020000.log

$ for i in $(seq 1 25); do echo "c$i"; sleep 1; done | kcat -b localhost:9092 -P -t clicks; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks --time -2
clicks:0:20000
```

`--time -2` asks for the earliest offset still held. After the idle wait it is 20000, the log end offset: every record is gone, though all 20,000 were in one segment, the active one. `ls` shows how: the only `.log` file left is `00000000000000020000.log`, a new, empty segment named after the log end offset. Retention judges a segment by its newest record, and when every segment of a partition has expired, the active one included, the broker first rolls a new empty active segment and then deletes the old ones ([[the-log-on-disk]] showed it). `clicks` received nothing for 25 seconds, so its one segment was entirely older than 15 seconds, and the next check, 5 seconds at most later, took it.

The busy case comes out the other way. The loop wrote `c1` to `c25`, one a second, at offsets 20000 to 20024, all into the new active segment. By the end, `c1` to `c10` were more than 15 seconds old, and the earliest offset is still 20000: not one record was deleted. The segment's newest record was never more than a second old, so by the newest-record rule the whole segment, its oldest records included, was too young for retention.

That is the disk that fills: a topic that keeps receiving records. Its active segment always holds a record newer than the retention, so **none of the active segment can go while records keep arriving**: it closes only when it reaches `segment.bytes` (1 GiB by default) or when it is older than `segment.ms` (7 days) at the time of the next append. A topic that receives 100 MB a day keeps a whole week in its active segment whatever its retention says.

The fix for that is a smaller `segment.ms` (or `segment.bytes`), so segments close sooner and retention can take the closed ones. Rolling happens on an append:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name clicks --add-config segment.ms=10000
Completed updating config for topic clicks.

$ echo late | kcat -b localhost:9092 -P -t clicks

$ i=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks --time -2 | awk -F: '$3 > 20000 {f=1} END {exit !f}' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks --time -2
clicks:0:20026
```

`late` goes to offset 20025, after `c25`. The active segment's first record, `c1`, is more than 10 seconds old by then, so that append rolls it: `c1` to `c25` are now a closed segment, and `late` starts a new active one. The closed segment goes at the first retention check after its newest record, `c25`, is 15 seconds old. The loop asks for the earliest offset once a second until `awk` sees it above 20000, which is the moment that segment has gone, and gives up after 60 tries so a missing state cannot hang the lab; `c25` was already a few seconds old when it started, so it waits 10 to 20 seconds.

The look after the loop says 20026, one past `late`. That is the log end offset, so `late` has gone too, and the partition is empty again, as after the idle wait. Nothing was written after `late`, so its segment, now the active one, expired 15 seconds after it, and the broker rolled a new empty segment at 20026 and deleted the old one, as in the idle case. `late` was written only a few seconds after `c25`, so the two segments expire a few seconds apart, in the same check or the next one; a look that falls between those two checks says 20025, with `late` still there. On a topic that keeps receiving records the active segment always holds a young record and stays, while the same setting closes a segment every 10 seconds, and each closed segment goes once its newest record is 15 seconds old. Other reasons retention does not free space, in the order to check them:

- **`cleanup.policy=compact`**: a compacted topic never deletes by time or size; only `compact,delete` does both ([[compaction-and-tables]]).
- **Timestamps in the future.** Time retention uses each segment's largest record timestamp; a producer with a wrong clock can make a segment look new for years. `kafka-dump-log.sh` shows the timestamps.
- **`retention.ms=-1`** or a huge `retention.bytes` set on the topic, overriding the broker default: `kafka-configs.sh --describe --all` shows which source wins.
- **Remote storage.** With tiered storage, `local.retention.ms` decides local deletion ([[retention-and-tiered-storage]]).

## Drill: a log directory fails

Now the second directory goes bad. **Note the time**, then take away the write permission:

```console runnable
$ date -u +%T; chmod 555 ~/lab/disk/data2
18:05:56
```

`chmod 555` leaves read and execute and removes write, for everyone including the broker's user. The broker notices the next time it writes in that directory. It rewrites checkpoint files there on timers: the high watermarks in `replication-offset-checkpoint` every 5 seconds (`replica.high.watermark.checkpoint.interval.ms`), the recovery points and the log start offsets once a minute; and a produce that needs a new segment writes at once. **Symptoms** first: a consumer of `photos`, and a producer to its partition 1, the one in `data2`:

```console runnable
$ i=0; until kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list photos | grep '^{' | grep -q 'KafkaStorage' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; echo "noticed after about $i s"
noticed after about 0 s

$ timeout 15 kcat -b localhost:9092 -C -t photos -e -q > ~/lab/disk/read.txt; wc -l < ~/lab/disk/read.txt
10

$ echo more | kcat -b localhost:9092 -P -t photos -p 1 -X message.timeout.ms=5000
% Delivery failed for message: Local: Message timed out

$ grep -hE 'ERROR|Stopping serving|offline' /var/log/kafka/server.log* | grep -v 'Unable to describe' | grep data2 | head -n 4 | cut -c1-200
[2026-11-15 18:05:57,628] ERROR Error while writing to checkpoint file /home/learner/lab/disk/data2/replication-offset-checkpoint (org.apache.kafka.storage.internals.log.LogDirFailureChannel)
[2026-11-15 18:05:57,641] WARN [ReplicaManager broker=1] Stopping serving replicas in dir /home/learner/lab/disk/data2 with uuid Optional[6Q0rxY64Z4M0QkR7_3Bd4g] because the log directory has failed. 
[2026-11-15 18:05:57,642] ERROR [ReplicaManager broker=1] Error while writing to highwatermark file in directory /home/learner/lab/disk/data2 (kafka.server.ReplicaManager)
[2026-11-15 18:05:57,687] WARN Stopping serving logs in dir /home/learner/lab/disk/data2 (org.apache.kafka.storage.internals.log.LogManager)
```

- **The wait loop** asks `kafka-log-dirs.sh` once a second until its output names a `KafkaStorageException`, the error a failed directory reports, and gives up after 60 tries so a missing state cannot hang the lab; the count is of its sleeps, each run of the tool taking a second or two besides. It is 0 here: the first look, a second or two after the `chmod`, already found the error.
- **The read** never finishes on its own: kcat's `-e` waits for the end of every partition, and `photos-1`, with no leader, never reports one. `timeout 15` ends it after 15 seconds. The records go to a file first, so that `wc -l` counts what arrived even though kcat was killed: 10, all of them `photos-0`'s. Half the topic can still be read.
- **The producer** to `photos-1` waited for a leader that never came, and after its 5 seconds (`message.timeout.ms=5000`) reported `Delivery failed for message: Local: Message timed out`. The record is in no log.
- **The broker's own lines about `data2`**: `grep -h` reads `server.log` and the files it has rolled into, keeps errors and the words that come with a directory going offline, drops the broker's answers to `kafka-log-dirs.sh` (`Unable to describe`, read below), keeps the lines that name `data2`, and `head -n 4` the first four. They are the moment of failure, 18:05:57, about a second after the `chmod`. `LogDirFailureChannel`, through which the broker reports a failed directory so that it can be taken offline, logs `Error while writing to checkpoint file` for `replication-offset-checkpoint`, the high watermarks it rewrites every 5 seconds. `ReplicaManager` then logs `Stopping serving replicas in dir ... because the log directory has failed`, naming the directory by its uuid, the directory ID that KIP-858 reports to the controller, and `Error while writing to highwatermark file`; and `LogManager` logs `Stopping serving logs in dir`. The first write to fail here was that checkpoint, not a produce. Each line is cut at 200 characters; the stack traces after them, which the grep leaves out, carry the operating system's reason.

**Evidence**:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list photos | grep '^{'
{"brokers":[{"broker":1,"logDirs":[{"partitions":[{"partition":"photos-0","size":222,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/kafka/data"},{"partitions":[],"error":"org.apache.kafka.common.errors.KafkaStorageException","logDir":"/home/learner/lab/disk/data2"}]}],"version":1}

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --unavailable-partitions
	Topic: photos	Partition: 1	Leader: none	Replicas: 1	Isr: 	Elr: 1	LastKnownElr: 1

$ grep -E 'data2' /var/log/kafka/server.log | grep -E 'ERROR|WARN|offline|Stopping' | tail -n 4 | cut -c1-200
[2026-11-15 18:05:58,222] WARN [ReplicaManager broker=1] Unable to describe replica dirs for /home/learner/lab/disk/data2 (kafka.server.ReplicaManager)
org.apache.kafka.common.errors.KafkaStorageException: Log directory /home/learner/lab/disk/data2 is offline
[2026-11-15 18:06:20,610] WARN [ReplicaManager broker=1] Unable to describe replica dirs for /home/learner/lab/disk/data2 (kafka.server.ReplicaManager)
org.apache.kafka.common.errors.KafkaStorageException: Log directory /home/learner/lab/disk/data2 is offline
```

- **`kafka-log-dirs.sh`**: the `data2` entry has an `error`, the class name of the exception (`KafkaStorageException`), and lists no partitions: the broker no longer reads anything there. `data` is fine, and `photos-0` still holds its 222 bytes.
- **`--unavailable-partitions`**: `photos-1`, the partition in `data2`, has no leader. On this one-node cluster it had no other copy. Its ISR is empty and `Elr: 1` and `LastKnownElr: 1` keep node 1's copy as the one to elect, as with the crashed node in the first lesson of this module. On a cluster, the controller would elect a leader for it on another broker, and the partition would be under-replicated instead.
- **`server.log`**: the last lines that mention `data2` are the broker answering our own `kafka-log-dirs.sh` requests: each describe of an offline directory logs a WARN, `Unable to describe replica dirs`, with `KafkaStorageException: Log directory ... is offline`. The moment of failure is earlier in the log, the lines the symptoms showed; on a real disk the reason in their stack traces would be `No space left on device` or `Input/output error`. From then on the broker serves no replica in that directory, and tells the controller in its next heartbeat that the directory is offline (KIP-858's `OfflineLogDirs`), so the controller can move leadership.

The broker itself kept running: **one failed directory takes only its own partitions offline.** Three cases stop the whole broker, from KIP-858 and the broker configs:

| Which directory failed | What the broker does |
| --- | --- |
| a data directory, others still fine | keeps running; its partitions there go offline on this broker and lead elsewhere |
| every data directory | shuts down: nothing left to serve |
| the metadata log's directory (`metadata.log.dir`, by default the first of `log.dirs`) | shuts down: "the broker cannot continue to run" |
| any, when the broker cannot report it to the controller within `log.dir.failure.timeout.ms` (30 s) | shuts down, so the controller elects new leaders anyway |

That is why `data2` was the second directory here, and why production brokers often keep the metadata log on the system disk, apart from the data disks.

**Cause**: the directory `/home/learner/lab/disk/data2` is no longer writable. **Fix**: on a real broker, replace or repair the disk (or free space on it); here, give the permission back. A failed directory is not retried by a running broker: it stays offline until the broker restarts and loads it again:

```console runnable
$ chmod 755 ~/lab/disk/data2

$ kafka-server-stop.sh --node-id=1; i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done

$ /usr/local/lib/sandbox/start.d/kafka
```

The stop and the wait are the ones from the start of the lesson, the wait again giving up after 60 tries. **Verify**:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list photos | grep '^{' | grep -o '"error":[^,]*' | sort | uniq -c
      2 "error":null

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --unavailable-partitions | grep -c Partition
0

$ timeout 15 kcat -b localhost:9092 -C -t photos -e -q > ~/lab/disk/read.txt; wc -l < ~/lab/disk/read.txt
20
```

Both directories healthy, nothing unavailable, and 20 records, ten from each partition: `photos-1` can be read again. The producer's `more` is not among them; it timed out while the partition had no leader, and a producer that gets that error has to send the record again. The data in `data2` was never damaged, only unreachable. With a real replaced disk it would be empty, and on a cluster the broker would copy its replicas back from the other brokers.

## A full disk

A disk that fills is the same failure, reached slowly, and it is the one you can see coming. What happens when it fills:

1. The broker's next write in that directory fails with `No space left on device`, and the directory goes offline as above. If it was the only directory or the metadata one, the broker shuts down.
2. On a cluster, its partitions lead elsewhere, and the other brokers take more data. If they share the cause (the same topic outgrowing every disk), they fill next, one after another.
3. A restart does not help while the disk is full: the broker has to write to start.

So watch it: alert on free space per log directory well before it is full, say at 70 and 85 percent, on the host's disk metrics, and on `kafka.log:type=LogManager,name=OfflineLogDirectoryCount` above 0 ([monitoring](https://kafka.apache.org/44/operations/monitoring/)).

When a disk is filling, in order of preference:

- **Find the topics** with the ranking above, and lower their `retention.ms` or `retention.bytes` with `kafka-configs.sh`. Space comes back within `log.retention.check.interval.ms`, plus a minute for the files to go (`file.delete.delay.ms`), and only from segments whose newest record has passed the new retention.
- **Cut a partition at an offset** with `kafka-delete-records.sh`, which moves the log start offset, so whole segments before it are deleted ([[retention-and-tiered-storage]]).
- **Move replicas** to another directory of the broker or to another broker with `kafka-reassign-partitions.sh` ([[reassignment-and-scaling]]); and **cordon** the directory, `cordoned.log.dirs` (Kafka 4.3), so that no new replicas land on it while you work:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 1 --add-config cordoned.log.dirs=/home/learner/lab/disk/data2
Completed updating config for broker 1.

$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 1 --delete-config cordoned.log.dirs
Completed updating config for broker 1.
```

A cordoned directory "still fully functions but no new partitions can be allocated on it" (KIP-1066); deleting the config uncordons it.

- **Never delete `.log`, `.index` or checkpoint files by hand** on a running broker. The broker holds the files open, so the space does not even come back, and its view of the log no longer matches the disk: offsets disappear under consumers, indexes point at nothing, and the next start may have to recover the whole directory. Every option above changes the log through the broker, which keeps it consistent.

```mistakes
- **Expecting time retention to trim a busy topic's active segment.** A segment goes only when its newest record has passed `retention.ms`, and an active segment that still receives records always has a young one; lower `segment.ms` so segments close.
- **Putting the metadata log on the disk most likely to fill.** A failed metadata directory stops the broker; a failed data directory only takes its partitions offline.
- **Fixing the disk and waiting for the broker to notice.** A failed directory stays offline until the broker restarts.
- **Deleting segment files to free space.** Use retention, `kafka-delete-records.sh` or a reassignment; the broker must make the change.
- **Reading `size` in kafka-log-dirs.sh as disk usage.** It is the segments' data; `du` counts the blocks, with the index files.
```

## Practice

```quiz
id: dk-active
question: A topic with retention.ms of one hour has received a steady 50 MB over the past week, and nothing has ever been deleted. Why?
options:
  - The retention check runs once a week
  - text: All its data is still in the active segment, which keeps receiving records, so its newest record is never an hour old; it rolls only at segment.bytes (1 GiB) or segment.ms (7 days)
    correct: true
  - retention.ms is ignored for topics under 1 GB
  - The topic is compacted
explain: A segment is deleted only when its newest record has passed retention.ms. Lower segment.ms or segment.bytes so segments close, and retention can delete the closed ones.
```

```quiz
id: dk-which-dir
question: A broker has log.dirs=/data1,/data2,/data3 and no metadata.log.dir. /data3 fails. What does the broker do?
options:
  - text: Keeps running; the partitions in /data3 go offline on it and lead on other brokers
    correct: true
  - Shuts down at once
  - Moves the partitions in /data3 to /data1
  - Nothing until restarted
explain: Only the metadata directory, /data1 here, or every directory failing, stops the broker.
```

```quiz
id: dk-error-field
question: In kafka-log-dirs.sh output, a directory shows "error":"org.apache.kafka.common.errors.KafkaStorageException" and no partitions. What does it mean?
options:
  - The directory is being moved
  - text: The broker has taken the directory offline after an I/O failure and serves nothing from it
    correct: true
  - The directory is cordoned
  - The directory is empty
explain: A healthy directory shows "error":null; the cause is in server.log.
```

```quiz
id: dk-full
question: A broker's only data disk is 98% full. Which is the safe first step?
options:
  - Delete the oldest .log files of the biggest partition
  - Restart the broker
  - text: Lower retention on the biggest topics, or delete records up to an offset with kafka-delete-records.sh
    correct: true
  - Raise log.retention.check.interval.ms
explain: Deleting files by hand leaves the broker's view of the log inconsistent and frees nothing while the files are open.
```

```task
id: dk-offline-task
title: Bring the failed directory back
goal: |
  The node's log directories are `/var/lib/kafka/data` and `/var/lib/klab/disk/data2`, and some partitions of the topic `scans` have gone offline. Find which log directory failed and write its path to `~/lab/disk/failed.txt`. Then repair it and bring it back into service, so that both directories are healthy, no partition is unavailable, and all 20 records of `scans` can be read.
setup: |
  @include shared/node.sh
  @include shared/disk.sh
  default_node
  two_dirs
  labdir disk
  rm -f /home/learner/lab/disk/failed.txt
  fresh_topic scans 2
  for p in 0 1; do seq 1 10 | kcat -b localhost:9092 -P -t scans -p $p; done
  chmod 555 "$D2"
  i=0
  until kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe 2>/dev/null | grep '^{' | grep -q 'KafkaStorage' || [ "$i" -ge 60 ]; do i=$((i + 1)); sleep 1; done
folder: /home/learner/lab/disk
hints:
  - "`kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe` shows an `error` for the failed directory; `server.log` says why."
  - "`ls -ld` the directory. Give the write permission back with `chmod 755`, then restart the node: `kafka-server-stop.sh --node-id=1`, wait until it is gone, `/usr/local/lib/sandbox/start.d/kafka`."
checks:
  - name: failed.txt names data2
    run: cat /home/learner/lab/disk/failed.txt
    expect: /var/lib/klab/disk/data2
  - name: both log directories are healthy
    run: kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe 2>/dev/null | grep '^{' | grep -o '"error":[^,]*' | sort | uniq -c | awk '{print $1, $2}'
    expect: '2 "error":null'
    within: 60
  - name: no partition is unavailable
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --unavailable-partitions 2>/dev/null | grep -c Partition
    expect: "0"
    within: 30
  - name: all 20 records of scans can be read
    run: timeout 20 kcat -b localhost:9092 -C -t scans -e -q | wc -l
    expect: "20"
solution: |
  kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe
  echo /var/lib/klab/disk/data2 > ~/lab/disk/failed.txt
  chmod 755 /var/lib/klab/disk/data2
  kafka-server-stop.sh --node-id=1
  i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  /usr/local/lib/sandbox/start.d/kafka
```

```task
id: dk-retention-task
title: Make the old views expire
goal: |
  The topic `views` has `retention.ms=10000`, and a writer adds a record to it every second. Yet its earliest offset stays at 0, long after its first records are older than 10 seconds. Without `kafka-delete-records.sh`, without touching its files and without stopping the writer, make Kafka delete the old records itself, so that the earliest offset of `views` is above 0. (The node checks retention every 5 seconds.)
setup: |
  @include shared/node.sh
  @include shared/disk.sh
  w=$DK/views.pgid
  p=$(cat "$w" 2>/dev/null); [ -n "$p" ] && pkill -g "$p" 2>/dev/null; true
  default_node
  two_dirs
  fresh_topic views 1 --config retention.ms=10000
  setsid sh -c 'for i in $(seq 1 1200); do echo "view-$i"; sleep 1; done | kcat -b localhost:9092 -P -t views' >/dev/null 2>&1 </dev/null &
  echo $! > "$w"
hints:
  - "A segment is deleted only once its newest record has passed `retention.ms`, and the writer keeps the active segment's newest record young. Which topic setting closes a segment by age?"
  - "`--add-config segment.ms=5000`: the writer's next record after 5 seconds rolls the segment, and each closed segment goes once its newest record is 10 seconds old."
checks:
  - name: views has a segment.ms of its own
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name views | grep -c 'segment.ms='
    expect: "1"
  - name: the earliest offset of views is above 0
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic views --time -2 | awk -F: '{print ($3 > 0)}'"
    expect: "1"
    within: 60
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name views --add-config segment.ms=5000
  i=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic views --time -2 | grep -qv ':0$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```
