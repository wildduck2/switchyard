---
id: retrying-in-the-consumer
title: Retrying in the consumer
summary: "When processing a record fails, the simplest answer is to try it again where it is, with a growing pause between tries. That keeps order, and it stops the partition: every record behind the failing one waits, which is head-of-line blocking, and a consumer that waits too long inside poll() is thrown out of its group after max.poll.interval.ms. This lesson builds a bounded blocking retry with exponential backoff, tells transient failures from permanent ones by exit code, watches lag pile up behind a stuck record, and shows how a Java consumer pauses a partition instead of blocking the loop."
minutes: 35
objectives:
  - Sort failures into transient and permanent, and say which ones a retry can fix
  - Retry a record in place with a bounded number of attempts and exponential backoff, and add jitter
  - Show head-of-line blocking as lag on one partition behind a record that keeps failing
  - Explain why long retries inside the poll loop break max.poll.interval.ms, and how pause(), resume() and seek() avoid it
  - Choose blocking retry when order matters or the whole dependency is down, and non-blocking retry when one record is the problem
sources:
  - title: "Consumer configs (max.poll.interval.ms, retry.backoff.ms, retry.backoff.max.ms)"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "KafkaConsumer (Javadoc): detecting consumer failures, consumption flow control"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "RetriableException (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/common/errors/RetriableException.html
  - title: "Uber Engineering: Building Reliable Reprocessing and Dead Letter Queues with Apache Kafka"
    url: https://www.uber.com/blog/reliable-reprocessing/
resources:
  - title: "Enterprise Integration Patterns: Dead Letter Channel"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/DeadLetterChannel.html
    kind: book
    note: Where a record goes when retrying in place has given up; the next lesson builds it.
---

## Two kinds of failure

A consumer's processing fails for one of two kinds of reason, and they need opposite answers:

| Kind | Examples | Will a retry help? |
| --- | --- | --- |
| **Transient** | a timeout, a database that is restarting, HTTP 503, a lock held by someone else, a rate limit | yes, later: the same record will succeed when the outside world recovers |
| **Permanent** | a value that does not parse, a field that fails validation, an order for a product that does not exist, a bug that the value triggers | no: the same record fails the same way every time |

Retrying a transient failure is the whole fix. Retrying a permanent one wastes time and, as this lesson shows, holds up everything behind it. So the first job of a retry policy is to tell them apart. Most client libraries do part of it with exception types: the Kafka client's own `RetriableException` is, in its Javadoc's words, "a transient exception that if retried may succeed", and a service's HTTP status says 4xx (your request is wrong, permanent) or 5xx (the service is in trouble, often transient).

## The lab's business logic

The rest of this module needs a piece of "business logic" that fails on cue. It is a short shell script, `handle`, that takes a record's value and exits with a code that says what happened, the way Unix programs report results:

```sh runnable
mkdir -p ~/lab/patterns && cd ~/lab/patterns
cat > handle <<'EOF'
#!/bin/sh
# handle VALUE: the lab's business logic.
# Exit 0: done. Exit 1: this value can never succeed. Exit 75: try again later.
d="$HOME/lab/patterns"
tries=$(grep -cx -- "$1" "$d/attempts.log" 2>/dev/null)
echo "$1" >> "$d/attempts.log"
case "$1" in
  BAD*) echo "permanent: cannot parse $1" >&2; exit 1 ;;
  TEMP*) [ "${tries:-0}" -ge 1 ] || { echo "transient: timeout on $1" >&2; exit 75; } ;;
esac
if [ -e "$d/down" ]; then echo "transient: stock service down" >&2; exit 75; fi
echo "$1" >> "$d/handled.txt"
EOF
chmod +x handle
rm -f handled.txt attempts.log down
```

What it does, line by line:

- **`tries=$(grep -cx -- "$1" "$d/attempts.log" 2>/dev/null)`**: how many times this exact value was tried before (`-c` counts, `-x` matches whole lines, `--` ends the options in case a value starts with `-`).
- **`echo "$1" >> "$d/attempts.log"`**: log this attempt, so you can count tries later.
- **`BAD*`**: a value starting with `BAD` is a permanent failure: an error on stderr and exit 1.
- **`TEMP*`**: a value starting with `TEMP` fails the first time with exit 75 and succeeds after, like a request that timed out once.
- **`down`**: while a file named `down` exists, every value fails with exit 75: the stock service is down. Creating and removing the file is how you break and mend the dependency.
- **Otherwise** the value is handled: appended to `handled.txt`, exit 0.

Exit 75 is `EX_TEMPFAIL` from the BSD `sysexits.h` list, which mail servers use to mean "try again later". Any convention would do; this one gives the retry loops below a way to ask "transient or permanent?"

```console runnable
$ ./handle s1; echo "exit $?"
exit 0

$ ./handle BAD-x; echo "exit $?"
permanent: cannot parse BAD-x
exit 1

$ touch down; ./handle s2; echo "exit $?"; rm down
transient: stock service down
exit 75
```

## Retry in place, with backoff

The simplest retry: call it again until it works. Without limits that is a busy loop that hammers a service already in trouble, so two things go around it, a **bound** on attempts and a **backoff**, a pause that doubles each time.

Break the service, and arrange for it to come back after five seconds with a background job:

```console runnable
$ rm -f handled.txt attempts.log; touch down; (sleep 5; rm -f down) &

$ a=1; d=1; until ./handle s1 2> err.txt; do echo "attempt $a failed ($(cat err.txt)), next try in ${d}s"; [ $a -ge 5 ] && break; sleep $d; a=$((a+1)); d=$((d*2)); done; cat handled.txt
attempt 1 failed (transient: stock service down), next try in 1s
attempt 2 failed (transient: stock service down), next try in 2s
attempt 3 failed (transient: stock service down), next try in 4s
s1

$ grep -cx s1 attempts.log
4
```

- **`(sleep 5; rm -f down) &`**: a subshell in the background that mends the service after five seconds. In your terminal bash also prints a job line such as `[1] 4242` when it starts, and `[1]+  Done ...` at a later prompt when it ends; those are the shell's notices, not output of the commands, and the output above leaves them out.
- **`until ./handle s1 2> err.txt; do ... done`**: run the body while `handle` fails; the error message goes to `err.txt`.
- **`[ $a -ge 5 ] && break`**: the bound. After five failed attempts the loop gives up instead of trying for ever.
- **`sleep $d; d=$((d*2))`**: wait 1, 2, 4, 8 seconds between attempts: exponential backoff.

Attempts at 0, 1, 3 and 7 seconds; the service came back at 5, so the fourth worked. With a fixed one-second pause it would have taken about six attempts to get there; against a service that is overloaded rather than down, the doubling is what gives it room to recover.

Two refinements every real retry policy adds:

- **A cap on the delay.** Doubling without limit reaches minutes after a dozen attempts. Cap it, for example `d = min(d * 2, 30)`.
- **Jitter.** If a hundred consumers all failed at the same moment, plain doubling makes them all retry at the same moments too. Randomise each delay, for example a random value between 0 and `d` ("full jitter"), and the retries spread out.

Do not confuse this with the client's own settings. `retry.backoff.ms` (100) is "The amount of time to wait before attempting to retry a failed request to a given topic partition", and `retry.backoff.max.ms` (1000) caps it: they govern the consumer's fetches and other requests to the brokers. Nothing in the client retries your processing; that loop is yours.

## Head-of-line blocking

Retrying in place keeps order: the record after a failing one waits until it succeeds. That is the point when order matters, and it is also the cost. Everything behind the stuck record waits, records that would have succeeded included. It is called **head-of-line blocking**, after the packet at the front of a queue that holds up the rest.

See it on two partitions, one of which has a record that can never succeed:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stock --partitions 2
Created topic stock.

$ printf 's1\nBAD-s2\ns3\ns4\n' | kcat -b localhost:9092 -P -t stock -p 0

$ printf 's5\ns6\ns7\ns8\n' | kcat -b localhost:9092 -P -t stock -p 1

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group stocker --topic stock --to-offset 0 --execute > /dev/null

$ rm -f handled.txt attempts.log
```

A consumer for the group `stocker` that retries each record up to three times and, when a record still fails, stops that partition and commits only what it finished. It is several lines, so it is a script block; each partition is one pass of the loop:

```sh runnable
cd ~/lab/patterns
for p in 0 1; do
  next=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stocker 2>/dev/null | awk -v p=$p '$1=="stocker" && $3==p {print $4}')
  kcat -b localhost:9092 -C -t stock -p $p -o "$next" -e -q -f '%o %s\n' > batch-$p.txt
  while read -r o v; do
    a=1; d=1
    until ./handle "$v" 2> err.txt; do
      echo "p$p offset $o attempt $a failed: $(cat err.txt)"
      [ $a -ge 3 ] && break 2
      sleep $d; a=$((a+1)); d=$((d*2))
    done
    next=$((o+1))
  done < batch-$p.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group stocker --topic stock:$p --to-offset $next --execute > /dev/null
done
```

```text
p0 offset 1 attempt 1 failed: permanent: cannot parse BAD-s2
p0 offset 1 attempt 2 failed: permanent: cannot parse BAD-s2
p0 offset 1 attempt 3 failed: permanent: cannot parse BAD-s2
```
The script prints only its failures: three for `BAD-s2` at partition 0, offset 1, one per attempt, a second and then two seconds apart. After the third it breaks out of both loops at once (`break 2`), so `s3` and `s4` are never tried, and partition 0 is committed at 1, just past `s1`.

- **`next=$(... awk ...)`**: the group's committed offset for this partition, as in the first lesson.
- **`kcat ... -o "$next" -e ... > batch-$p.txt`**: the batch: everything from the commit to the end of the partition.
- **`until ./handle ...; do ... done`**: the bounded retry with backoff from above, three attempts.
- **`break 2`**: leave both the retry loop and the record loop: this partition stops at the failing record.
- **`next=$((o+1))`**: after each success, the offset to commit moves past it.
- **`--to-offset $next --execute`**: commit what was finished, and nothing after the stuck record.

And the group shows the result:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stocker 2>/dev/null | awk '$1=="stocker" {print $3, $4, $5, $6}' | sort
0 1 4 3
1 4 4 0

$ cat handled.txt
s1
s5
s6
s7
s8
```

Partition 1 is done. Partition 0 is committed at 1 with a lag of 3: `BAD-s2` is stuck, and `s3` and `s4`, which were fine, wait behind it. Run the consumer again and it starts at offset 1 and fails the same way, every time. On a real topic, new records keep arriving on partition 0 and its lag grows without limit, while the dashboard shows partition 1 healthy. That shape, one partition's lag climbing while the others stay flat, is the signature of a stuck record ([[monitoring]]).

Notice also what partition 1 paid. This consumer handles its partitions one after the other, as a real consumer does inside one poll loop, so partition 1 waited three seconds for partition 0's retries before it started. Retrying in the poll thread stalls every partition the consumer owns, not just the one with the problem.

And the three retries of `BAD-s2` were wasted: `handle` said exit 1, permanent, the first time. A better loop asks: retry on 75, stop at once on anything else. The task at the end builds that.

## Retries and max.poll.interval.ms

A Java consumer has one more reason not to retry for long inside its loop. `max.poll.interval.ms`, 5 minutes by default, is "The maximum delay between invocations of poll() when using consumer group management." The config page goes on: "If poll() is not called before expiration of this timeout, then the consumer is considered failed", and the group rebalances its partitions to other members.

Picture a consumer whose database is down, retrying each record with backoff inside the loop. After five minutes without `poll()`, it is thrown out of the group. Its partitions go to another member, which starts at the last commit, meets the same down database, retries, and is thrown out in turn. A stall becomes a rebalance storm ([[rebalancing]]), and the records from the last batch are processed again by each new owner.

The Javadoc's advice for slow processing is to keep calling `poll()` and stop fetching from the partition that is stuck: "The recommended way to handle these cases is to move message processing to another thread", and "you will need to pause the partition so that no new records are received from poll". The two calls are:

- **`pause(Collection)`**: "Suspend fetching from the requested partitions." Later `poll()` calls return nothing for them, but the consumer stays in the group.
- **`resume(Collection)`**: "Resume specified partitions which have been paused with pause(Collection)."

With **`seek(TopicPartition, long)`**, which "Overrides the fetch offsets that the consumer will use on the next poll(timeout)", a consumer can retry a record later without blocking anything else:

```java
Map<TopicPartition, Long> retryAt = new HashMap<>();
while (running) {
    long now = System.currentTimeMillis();
    retryAt.entrySet().removeIf(e -> {
        if (e.getValue() > now) return false;
        consumer.resume(Set.of(e.getKey()));
        return true;
    });
    for (ConsumerRecord<String, String> record : consumer.poll(Duration.ofMillis(100))) {
        TopicPartition tp = new TopicPartition(record.topic(), record.partition());
        if (retryAt.containsKey(tp)) continue;          // paused after an earlier failure in this batch
        try {
            handle(record);
            consumer.commitSync(Map.of(tp, new OffsetAndMetadata(record.offset() + 1)));
        } catch (TransientException e) {
            consumer.pause(Set.of(tp));
            consumer.seek(tp, record.offset());             // read this record again after the pause
            retryAt.put(tp, now + backoff(tp));             // exponential, capped, with jitter
        }
    }
}
```

- **On a transient failure**, the partition is paused and its fetch position is moved back to the failing record. The rest of this batch's records for that partition are skipped, since they will be fetched again.
- **The loop keeps calling `poll()`**, so the consumer is never "considered failed", and other partitions keep flowing.
- **When the time comes**, the partition is resumed, and the next `poll()` fetches the failing record again.
- **A permanent failure** is not caught here; it needs a different exit, which the next two lessons build.

The order within the partition is kept, and the partition is still blocked, but the consumer and its other partitions are not. That is the most a blocking retry can offer.

## When to block, and when not to

Uber's engineering write-up on retries at scale states the trouble with retrying in place: "repeatedly failed messages can clog batch processing", and newer records wait behind them. Its answer, and the next lesson's, is to move failing records aside to retry topics. But blocking is not always wrong:

- **Block when order matters per key.** An account's debit must not overtake the credit before it. Moving one record aside lets the next ones pass it.
- **Block, and pause everything, when the dependency is down.** If the database is down, every record fails. Moving them aside just copies the whole topic into a retry topic, with order lost and nothing gained. Pausing all partitions until a health check passes, a circuit breaker, is cheaper.
- **Move aside when one record is the problem.** A failure specific to a record (bad data, a missing reference, a bug that the value triggers) will not get better by waiting, and should not hold up the records behind it.

And whatever the choice, a bound: an attempt count or a time limit, after which the record goes somewhere a person will look at it.

```mistakes
- **Retrying without a bound.** One permanent failure blocks the partition for ever; every retry policy needs a limit.
- **Retrying permanent failures.** A value that cannot parse fails the same way every time; classify, and send it on at once.
- **A fixed delay, or none.** A busy loop hammers a service already in trouble; back off exponentially, cap the delay and add jitter.
- **Sleeping inside the poll loop for longer than max.poll.interval.ms.** The consumer is thrown out, and its replacement retries the same records; pause the partition and keep polling.
- **Reading retry.backoff.ms as a processing retry.** It is the client's backoff for broker requests; your processing retries are your code.
- **Moving every record to a retry topic when the database is down.** Pause until the dependency recovers; retry topics are for records that fail on their own.
```

## Practice

```quiz
id: rc-kinds
question: Which failure is a retry likely to fix?
options:
  - A JSON value that is missing a required field
  - An order that refers to a product id that does not exist
  - text: A call to the payment service that timed out
    correct: true
  - A NullPointerException that the value triggers in the handler
explain: Timeouts and unavailable services are transient; bad data and bugs fail the same way every time.
```

```quiz
id: rc-hol
question: A consumer retries a failing record on partition 3 in place, without a limit. What do the lag numbers show?
options:
  - Lag growing evenly on every partition
  - text: Lag growing on partition 3 while the other partitions stay near zero, if they have their own consumers
    correct: true
  - No lag, because the record was fetched
  - Negative lag on partition 3
explain: The commit on partition 3 stops at the failing record; everything after it waits. Partitions handled by the same consumer thread stall too.
```

```quiz
id: rc-backoff
question: Why add jitter to exponential backoff?
options:
  - To make each delay shorter
  - text: So that many consumers that failed together do not all retry at the same moments
    correct: true
  - Because Kafka rejects requests at regular intervals
  - To keep the order of records
explain: Randomising each delay spreads the retries out, instead of hitting the recovering service in waves.
```

```quiz
id: rc-poll-interval
question: A consumer's database is down, and it retries each record with backoff inside its poll loop for minutes. What happens with the defaults?
options:
  - Nothing; heartbeats keep it in the group
  - text: After max.poll.interval.ms (5 minutes) without poll(), it is considered failed and its partitions move to another member, which meets the same problem
    correct: true
  - The broker deletes the records it could not process
  - The consumer's offsets are committed automatically
explain: Pause the partitions and keep calling poll(), or the stall becomes a rebalance storm.
```

```quiz
id: rc-pause
question: What does consumer.pause(partitions) do?
options:
  - Leaves the group until resume()
  - text: Stops fetching from those partitions; poll() returns nothing for them, and the consumer stays in the group
    correct: true
  - Commits the current offsets and stops
  - Deletes the partitions' fetched records and seeks to the end
explain: Paired with seek() and resume(), it lets a consumer retry later without blocking its poll loop.
```

```quiz
id: rc-when-block
question: Every record fails because the database the consumer writes to is down. Which answer is best?
options:
  - Send each failing record to a retry topic
  - Skip the records and alert
  - text: Pause consumption (all partitions) and resume when the database is healthy
    correct: true
  - Raise max.poll.records
explain: Retry topics are for records that fail on their own; here every record would be copied aside for nothing.
```

```task
id: rc-classify
title: Retry what can succeed, stop at what cannot
goal: |
  The topic `tickets` has two partitions, and the group `helpdesk` has committed 0 on both. `~/lab/patterns/handle` is installed. Act as `helpdesk`'s consumer: for each partition, read from the committed offset to the end with kcat (bounded with `-e`), and give each value to `~/lab/patterns/handle`. When it exits 75, retry the same record (at most 3 attempts, with a pause between them). When it exits with anything else, stop that partition at once, without retrying. Then commit, for each partition, the offset after the last record that succeeded. One record in partition 0 needs a second attempt, and one can never succeed.
setup: |
  @include shared/reset.sh
  @include shared/programs.sh
  install_programs
  clean_lab batch-0.txt batch-1.txt err.txt
  drop_group helpdesk
  fresh_topic tickets 2
  printf 't1\nTEMP-t2\nBAD-t3\nt4\n' | kcat -b localhost:9092 -P -t tickets -p 0
  printf 't5\nt6\nt7\nt8\n' | kcat -b localhost:9092 -P -t tickets -p 1
  set_offset helpdesk tickets 0
hints:
  - "Inside the retry loop, `rc=$?` right after the failed `handle` gives its exit code; stop when it is not 75 or after the third attempt."
  - "One partition at a time: `kcat -b localhost:9092 -C -t tickets -p 0 -o 0 -e -q -f '%o %s\\n' > ~/lab/patterns/batch-0.txt`, then a `while read -r o v` loop over the file, then `--reset-offsets --group helpdesk --topic tickets:0 --to-offset N --execute`."
  - "Partition 0 should end committed at 2: `t1` and `TEMP-t2` succeed, `BAD-t3` stops it."
checks:
  - name: The handled records are t1, TEMP-t2 and t5 to t8
    run: LC_ALL=C sort /home/learner/lab/patterns/handled.txt | tr '\n' ' '
    expect: "TEMP-t2 t1 t5 t6 t7 t8"
  - name: TEMP-t2 was tried twice and BAD-t3 once
    run: echo "$(grep -cx TEMP-t2 /home/learner/lab/patterns/attempts.log) $(grep -cx BAD-t3 /home/learner/lab/patterns/attempts.log)"
    expect: "2 1"
  - name: t4 was never tried
    run: grep -cx t4 /home/learner/lab/patterns/attempts.log
    expect: "0"
  - name: helpdesk is committed at 2 on partition 0 and 4 on partition 1
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group helpdesk 2>/dev/null | awk '$1=="helpdesk" {print $3, $4, $6}' | sort
    expect: |
      0 2 2
      1 4 0
    within: 30
solution: |
  for p in 0 1; do kcat -b localhost:9092 -C -t tickets -p $p -o 0 -e -q -f '%o %s\n' > ~/lab/patterns/batch-$p.txt; done
  for p in 0 1; do next=0; while read -r o v; do a=1; until ~/lab/patterns/handle "$v" 2>/dev/null; do rc=$?; { [ $rc -ne 75 ] || [ $a -ge 3 ]; } && break 2; sleep $a; a=$((a+1)); done; next=$((o+1)); done < ~/lab/patterns/batch-$p.txt; kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group helpdesk --topic tickets:$p --to-offset $next --execute; done
```
