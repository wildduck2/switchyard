---
id: windows-and-time
title: Windows and time
summary: "A windowed aggregation groups records by key and by time. Take the time from the event itself with a TimestampExtractor, count clicks in tumbling, hopping, sliding and session windows and read every update, then send records out of order: see a grace period accept a late record and a window without one drop it, and suppress the updates so each window comes out once, when it closes."
minutes: 45
objectives:
  - Tell event time, ingestion time, processing time and stream time apart, and take event time from a record's value with a TimestampExtractor
  - Count per key in tumbling and hopping windows with TimeWindows, sliding windows with SlidingWindows and session windows with SessionWindows, and read each one's output
  - Turn a Windowed key into readable text, and know what a windowed key looks like in bytes
  - Explain how a grace period decides which out-of-order records a window accepts, and see late records dropped
  - Emit only each window's final result with suppress(Suppressed.untilWindowCloses(...)), and know emitStrategy(EmitStrategy.onWindowClose())
sources:
  - title: "Streams DSL: windowing"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Kafka Streams: core concepts (time, windowing, out-of-order handling)"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Configuring a Streams application: default.timestamp.extractor"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
resources:
  - title: "TimeWindows Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/TimeWindows.html
    kind: reference
    note: ofSizeWithNoGrace, ofSizeAndGrace and advanceBy, the factory methods this lesson uses.
  - title: "Suppressed Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/Suppressed.html
    kind: reference
    note: untilWindowCloses and untilTimeLimit, and the buffer configs that bound the memory they use.
  - title: "KIP-328: Ability to suppress updates for KTables"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-328%3A+Ability+to+suppress+updates+for+KTables
    kind: spec
    note: Why suppress exists and how its buffer works.
  - title: "KIP-450: Sliding window aggregations in the DSL"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-450%3A+Sliding+Window+Aggregations+in+the+DSL
    kind: spec
    note: How sliding windows are created from the records themselves, with diagrams.
---

## Four clocks

A window is a range of time, so the first question is whose time. The core concepts page names three ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)):

- **Event time**: "The point in time when an event or data record occurred, i.e. was originally created 'at the source'." A click at 10:00:05 on a phone.
- **Ingestion time**: "The point in time when an event or data record is stored in a topic partition by a Kafka broker." That is a topic with `message.timestamp.type=LogAppendTime`, where the broker overwrites each record's timestamp.
- **Processing time**: "The point in time when the event or data record happens to be processed by the stream processing application." The click is processed at 10:00:07, or at 14:30 after an outage.

Kafka Streams works in the first two. "Kafka Streams assigns a timestamp to every data record via the TimestampExtractor interface", and the default extractor, `FailOnInvalidTimestamp`, reads the record's own Kafka timestamp, the `CreateTime` the producer set or the broker's `LogAppendTime`, and fails on a negative one. Processing time is possible with `WallclockTimestampExtractor`, which "returns the current time in milliseconds from the system clock" ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/)), and then a replay after an outage puts every old record in the window of the replay.

The fourth clock drives everything that follows: **stream time**, "data-driven time". Each task keeps its stream time as the largest timestamp it has seen so far. It moves only when records arrive, never with the wall clock. A window closes when stream time reaches its end plus its grace period, and a task that receives nothing keeps its windows open for ever.

Records are not always in order: "Within a topic-partition, a record's timestamp may not be monotonically increasing along with their offsets." A phone that was offline sends its clicks late. A record whose timestamp is below stream time is **out of order**, and windows are where that matters.

## The lab: clicks with their event time

The clicks carry their event time in the value, as producers often do: an ISO-8601 time, a space, and the page. The console producer sets each record's Kafka timestamp to now, which is not the click's time, so the program reads the time from the value.

```console runnable
$ mkdir -p ~/lab/streams

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --partitions 1
Created topic clicks.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic late-clicks --partitions 1
Created topic late-clicks.

$ for m in tumbling hopping sliding session late grace final; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic counts-$m --partitions 1 --config retention.ms=-1; done
Created topic counts-tumbling.
Created topic counts-hopping.
Created topic counts-sliding.
Created topic counts-session.
Created topic counts-late.
Created topic counts-grace.
Created topic counts-final.

$ printf 'alice,2026-01-01T10:00:05Z home\nalice,2026-01-01T10:00:40Z cart\nbob,2026-01-01T10:00:50Z home\nalice,2026-01-01T10:01:10Z pay\nbob,2026-01-01T10:03:00Z home\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic clicks --reader-property parse.key=true --reader-property key.separator=,
```

- **`clicks`** holds five clicks in time order; **`late-clicks`**, filled later, holds clicks out of order.
- **One output topic per kind of window**, so each run can be read alone.
- **`retention.ms=-1`** on the outputs: a windowed result carries the timestamp of its window's records, here 1 January 2026, and time-based retention deletes segments whose records are older than `retention.ms` by the wall clock. With the default seven days these results could be deleted minutes after they are written. Real event times are recent and do not have this problem.
- **`key.separator=,`**, because the value has `:` in it. The key is the user.

| Click | User | Event time |
| --- | --- | --- |
| 1 | alice | 10:00:05 |
| 2 | alice | 10:00:40 |
| 3 | bob | 10:00:50 |
| 4 | alice | 10:01:10 |
| 5 | bob | 10:03:00 |

## The program

One program, one kind of window per run, chosen by its argument:

```sh runnable
cat > ~/lab/streams/ClickWindows.java <<'EOF'
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Consumed;
import org.apache.kafka.streams.kstream.KGroupedStream;
import org.apache.kafka.streams.kstream.KTable;
import org.apache.kafka.streams.kstream.SessionWindows;
import org.apache.kafka.streams.kstream.SlidingWindows;
import org.apache.kafka.streams.kstream.Suppressed;
import org.apache.kafka.streams.kstream.TimeWindows;
import org.apache.kafka.streams.kstream.Windowed;
import org.apache.kafka.streams.processor.TimestampExtractor;

import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.Properties;

public class ClickWindows {
    static final DateTimeFormatter TIME = DateTimeFormatter.ISO_LOCAL_TIME.withZone(ZoneOffset.UTC);

    public static class EventTime implements TimestampExtractor {
        @Override
        public long extract(ConsumerRecord<Object, Object> record, long partitionTime) {
            String value = (String) record.value();
            return Instant.parse(value.split(" ")[0]).toEpochMilli();
        }
    }

    static String label(Windowed<String> w) {
        return w.key() + " " + TIME.format(w.window().startTime()) + "-" + TIME.format(w.window().endTime());
    }

    public static void main(String[] args) {
        String mode = args[0];
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-win-" + mode);
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

        String input = switch (mode) {
            case "late", "grace", "final" -> "late-clicks";
            default -> "clicks";
        };
        StreamsBuilder builder = new StreamsBuilder();
        KGroupedStream<String, String> byUser = builder
            .stream(input, Consumed.with(Serdes.String(), Serdes.String()).withTimestampExtractor(new EventTime()))
            .groupByKey();

        Duration minute = Duration.ofMinutes(1);
        KTable<Windowed<String>, Long> counts = switch (mode) {
            case "tumbling", "late" -> byUser.windowedBy(TimeWindows.ofSizeWithNoGrace(minute)).count();
            case "hopping" -> byUser.windowedBy(TimeWindows.ofSizeWithNoGrace(minute).advanceBy(Duration.ofSeconds(30))).count();
            case "sliding" -> byUser.windowedBy(SlidingWindows.ofTimeDifferenceWithNoGrace(Duration.ofSeconds(30))).count();
            case "session" -> byUser.windowedBy(SessionWindows.ofInactivityGapWithNoGrace(Duration.ofSeconds(30))).count();
            case "grace" -> byUser.windowedBy(TimeWindows.ofSizeAndGrace(minute, Duration.ofSeconds(20))).count();
            case "final" -> byUser.windowedBy(TimeWindows.ofSizeAndGrace(minute, Duration.ofSeconds(20))).count()
                .suppress(Suppressed.untilWindowCloses(Suppressed.BufferConfig.unbounded()));
            default -> throw new IllegalArgumentException("unknown mode " + mode);
        };

        counts.toStream((window, count) -> label(window))
            .mapValues(count -> count == null ? null : count.toString())
            .to("counts-" + mode);

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

What is new since [[kafka-streams-basics]]:

- **`EventTime implements TimestampExtractor`**: `extract` gets each record, already deserialized, and the partition's current time, and returns the timestamp Streams uses for it. Here: the value up to the first space, parsed by `Instant.parse` and returned in milliseconds since the epoch. An extractor that throws stops the application; one that wants to skip a bad record returns a negative timestamp, and Streams drops it.
- **`Consumed.with(...).withTimestampExtractor(new EventTime())`** sets the extractor for this one source. `default.timestamp.extractor` would set it for every source of the application.
- **`groupByKey()`** groups by the user. Windowing comes after grouping: **`windowedBy(...)`** turns the `KGroupedStream` into a windowed one, and **`count()`** then returns a **`KTable<Windowed<String>, Long>`**: the key is the user *and* the window.
- **`switch (mode)`** picks the windows, one line per kind, described below with their output. `ofSizeWithNoGrace` and `ofSizeAndGrace` are the factory methods since Kafka 3.0; the older `TimeWindows.of(...)` is gone in 4.0.
- **`label`** turns a `Windowed<String>` into text: `w.key()` is the user, `w.window().startTime()` and `endTime()` are `Instant`s, formatted as UTC times of day. `ISO_LOCAL_TIME` prints milliseconds only when they are not zero.
- **`toStream((window, count) -> label(window))`** turns the table into a stream and gives each record a new key, the label, in one step.
- **`count == null ? null : ...`**: a table can delete a key, and session windows do, so a value can be `null`. The `null` stays a `null` value, a tombstone.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/ClickWindows.java
```

To run a mode, read its output and stop it, the lesson uses the same three steps each time. Here they are for tumbling windows.

## Tumbling windows

`TimeWindows.ofSizeWithNoGrace(Duration.ofMinutes(1))`: windows of one minute, back to back, with no overlap, aligned to the epoch: `[10:00:00, 10:01:00)`, `[10:01:00, 10:02:00)`, and so on, "with the lower interval bound being inclusive and the upper bound being exclusive", so a click at exactly 10:01:00 is in the second ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)).

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows tumbling > ~/lab/streams/tumbling.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-tumbling --from-beginning --max-messages 5 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice 10:00:00-10:01:00	1
alice 10:00:00-10:01:00	2
bob 10:00:00-10:01:00	1
alice 10:01:00-10:02:00	1
bob 10:03:00-10:04:00	1

$ pkill -f 'streams/out ClickWindows tumbling'
```

- **Key, tab, value**: the key is the label, the value the count so far.
- **One update per click**, because the cache is off. Alice's first two clicks are in the same window, so its count goes to 1, then 2.
- **Alice's 10:01:10 click opens a new window** with its own count, 1. Bob has two windows, 10:00 and 10:03, and nothing for 10:01 and 10:02: a window exists only once a record falls in it.

Read as a table, the last line per key is the answer: alice had 2 clicks in the minute from 10:00 and 1 from 10:01, bob 1 and 1.

## Hopping windows

`TimeWindows.ofSizeWithNoGrace(minute).advanceBy(Duration.ofSeconds(30))`: windows of one minute that start every 30 seconds, so they overlap and each click is in two of them. A tumbling window is a hopping window whose advance equals its size. (Kafka Streams keeps the academic meaning of "sliding window", so what some systems call a sliding window of size and slide is a hopping window here ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)).)

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows hopping > ~/lab/streams/hopping.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-hopping --from-beginning --max-messages 10 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice 09:59:30-10:00:30	1
alice 10:00:00-10:01:00	1
alice 10:00:00-10:01:00	2
alice 10:00:30-10:01:30	1
bob 10:00:00-10:01:00	1
bob 10:00:30-10:01:30	1
alice 10:00:30-10:01:30	2
alice 10:01:00-10:02:00	1
bob 10:02:30-10:03:30	1
bob 10:03:00-10:04:00	1

$ pkill -f 'streams/out ClickWindows hopping'
```

Five clicks, ten updates, two per click, the earlier window first. Alice's 10:00:05 click falls in `[09:59:30, 10:00:30)` and `[10:00:00, 10:01:00)`; the windows start at multiples of 30 seconds since the epoch, so one of them starts before the first click. Hopping windows answer "how many clicks in the last minute, every 30 seconds", and cost one store entry per window a record is in: size divided by advance.

## Sliding windows

`SlidingWindows.ofTimeDifferenceWithNoGrace(Duration.ofSeconds(30))`: two records are in the same window if their timestamps differ by at most 30 seconds. The windows are not aligned to the epoch but to the records: each record creates a window that ends at its timestamp, `[t - 30s, t]`, and both bounds are inclusive ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). A window also starts just after a record, `[t + 1 ms, t + 30 s + 1 ms]`, when a later record falls in it, so every distinct set of records within 30 seconds of each other gets exactly one window ([KIP-450](https://cwiki.apache.org/confluence/display/KAFKA/KIP-450%3A+Sliding+Window+Aggregations+in+the+DSL)).

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows sliding > ~/lab/streams/sliding.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-sliding --from-beginning --max-messages 6 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice 09:59:35-10:00:05	1
alice 10:00:10-10:00:40	1
bob 10:00:20-10:00:50	1
alice 10:00:40.001-10:01:10.001	1
alice 10:00:40-10:01:10	2
bob 10:02:30-10:03:00	1

$ pkill -f 'streams/out ClickWindows sliding'
```

- Alice's clicks at 10:00:05 and 10:00:40 are 35 seconds apart, more than 30, so no window holds both: each has a window of its own with count 1.
- Her 10:01:10 click updated two windows, in this order. First the window starting just after 10:00:40, at 10:00:40.001, which holds only the 10:01:10 click: **1**. Then the window ending at 10:01:10, which holds both, since 10:01:10 is exactly 30 seconds after 10:00:40 and both bounds are inclusive: **2**.
- Sliding windows answer "has any 30-second span had more than N clicks", the question a fraud or rate check asks, with fewer windows than hopping windows of a fine advance.

## Session windows

`SessionWindows.ofInactivityGapWithNoGrace(Duration.ofSeconds(30))`: a session is "a period of activity separated by a defined gap of inactivity". Clicks at most 30 seconds apart belong to one session; a longer gap starts a new one. Sessions are per key and have no fixed size ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)).

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows session > ~/lab/streams/session.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-session --from-beginning --max-messages 6 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice 10:00:05-10:00:05	1
alice 10:00:40-10:00:40	1
bob 10:00:50-10:00:50	1
alice 10:00:40-10:00:40	null
alice 10:00:40-10:01:10	2
bob 10:03:00-10:03:00	1

$ pkill -f 'streams/out ClickWindows session'
```

- **A session starts and ends at its first and last record**, so a single click is a session of zero length, `10:00:05-10:00:05`.
- **10:00:40 is 35 seconds after 10:00:05**: a new session.
- **10:01:10 is exactly 30 seconds after 10:00:40**, within the gap: the two merge into one session, `10:00:40-10:01:10`, count 2. Merging deletes the old session, so the table first sends a **tombstone** for `alice 10:00:40-10:00:40` (a `null` value, which the console consumer prints as `null`) and then the merged session. A consumer of session results has to handle those deletes.
- Sessions answer "how long did each visit last, and what happened in it". An out-of-order record can also join two sessions into one, which is why the DSL's `aggregate` on session windows takes a third function, the **session merger**, "called whenever two sessions are being merged".

Every windowed store keeps windows for a **retention period** of stream time, by default "the window length (from window-start through window-end) plus the grace period" ([Materialized](https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/Materialized.html)): the size plus grace for time windows, twice the time difference plus grace for sliding windows, the gap plus grace for sessions. `Materialized.as(...).withRetention(...)` makes it longer, for example so that interactive queries can read older windows, and the changelog keeps the windows one day longer still (`windowstore.changelog.additional.retention.ms`).

## Out of order: grace periods

Now the out-of-order clicks. The same five, plus a late click from bob at 10:00:55 sent after alice's 10:01:10, and one from alice at 10:00:30 sent after everything:

```console runnable
$ printf 'alice,2026-01-01T10:00:05Z home\nalice,2026-01-01T10:00:40Z cart\nbob,2026-01-01T10:00:50Z home\nalice,2026-01-01T10:01:10Z pay\nbob,2026-01-01T10:00:55Z back\nbob,2026-01-01T10:03:00Z home\nalice,2026-01-01T10:00:30Z old\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic late-clicks --reader-property parse.key=true --reader-property key.separator=,
```

| Offset | Click | Stream time before it | Late by |
| --- | --- | --- | --- |
| 4 | bob 10:00:55 | 10:01:10 | 15 s |
| 6 | alice 10:00:30 | 10:03:00 | 2 min 30 s |

A window **closes** when stream time reaches its end plus its **grace period**: "This grace period controls how long Kafka Streams will wait for out-of-order data records for a given window." A record for a closed window "is discarded and will not be processed in that window" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). With `ofSizeAndGrace(Duration.ofHours(1), Duration.ofMinutes(10))`, the 09:00 to 10:00 window "will accept out-of-order records until 10:10, at which point, the window is closed" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)).

Mode `late` is the tumbling count with no grace; mode `grace` gives the same windows 20 seconds:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows late > ~/lab/streams/late.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-late --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null
alice 10:00:00-10:01:00	1
alice 10:00:00-10:01:00	2
bob 10:00:00-10:01:00	1
alice 10:01:00-10:02:00	1
bob 10:03:00-10:04:00	1

$ pkill -f 'streams/out ClickWindows late'

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows grace > ~/lab/streams/grace.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-grace --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null
alice 10:00:00-10:01:00	1
alice 10:00:00-10:01:00	2
bob 10:00:00-10:01:00	1
alice 10:01:00-10:02:00	1
bob 10:00:00-10:01:00	2
bob 10:03:00-10:04:00	1

$ pkill -f 'streams/out ClickWindows grace'
```

These reads have no `--max-messages`: they print everything and stop 20 seconds after the last record, because the point is what is *not* there.

- **No grace**: bob's 10:00:55 click arrives when stream time is 10:01:10. The window `[10:00:00, 10:01:00)` closed at 10:01:00, so the click is dropped, and bob's count for 10:00 stays 1.
- **Grace 20 s**: that window stays open until 10:01:20, so bob's click is counted, `bob 10:00:00-10:01:00 2`, after alice's 10:01 window had already started.
- **Alice's 10:00:30 click is dropped in both.** Stream time is 10:03:00; even with grace the 10:00 window closed at 10:01:20.

Dropped records are silent in the output. Streams logs each one at WARN level, `Skipping record for expired window`, easy to miss in a busy log, and counts them in the task metric **`dropped-records-total`**, which is the one to alert on ([[monitoring]] reads Streams metrics). The grace period is a trade: longer means more late records counted and more windows held open in the store.

`ofSizeWithNoGrace` means a grace of zero. Before Kafka 3.0 the default grace was 24 hours, a surprise for anyone who expected windows to close; the factory methods now make you choose.

## Final results only: suppress

Every update so far left the moment its record was processed: alice's 10:00 window came out as 1, then 2. An alert that fires when a count is below 3 would fire on the first update. **`suppress(Suppressed.untilWindowCloses(...))`** holds the updates in a buffer and emits each window once, its final result, when the window closes ([DSL, window final results](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)):

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ClickWindows final > ~/lab/streams/final.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-final --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null
alice 10:00:00-10:01:00	2
bob 10:00:00-10:01:00	2
alice 10:01:00-10:02:00	1
```

- The windows and grace are `grace`'s, so bob's late click is in: bob's 10:00 window is **2**.
- **One record per window**, the final count, no intermediate updates. All three came out when bob's 10:03:00 click moved stream time past their close, in the order of their window's end, then by key.
- **`bob 10:03:00-10:04:00` is missing.** It closes at 10:04:20 of stream time, and stream time stopped at 10:03:00, the last record. Suppression waits for time to pass, and only records move it.

Send one more click, at 10:05, from anyone:

```console runnable
$ printf 'carol,2026-01-01T10:05:00Z home\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic late-clicks --reader-property parse.key=true --reader-property key.separator=,

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts-final --from-beginning --max-messages 4 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null | tail -1
bob 10:03:00-10:04:00	1

$ pkill -f 'streams/out ClickWindows final'

$ i=0; while pgrep -f 'streams/out ClickWindows' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out ClickWindows'
0
```

Carol's click moved stream time to 10:05:00, past bob's window's close at 10:04:20, and it came out. Stream time is per task: with several partitions, a quiet partition holds back its own windows however busy the others are. Producers that may go quiet sometimes send heartbeat records for exactly this.

About the buffer:

- **`BufferConfig.unbounded()`** keeps every window until it closes, in memory, backed by a changelog of its own. "Production code is able to put a cap on the amount of memory to use for the buffer": `BufferConfig.maxBytes(...)` or `maxRecords(...)` with `.shutDownWhenFull()`, since `untilWindowCloses` must not emit early. (`untilTimeLimit(...)` is the other suppression, which waits a fixed time per key and may emit early when full, `.emitEarlyWhenFull()`.)
- **`emitStrategy(EmitStrategy.onWindowClose())`** on `windowedBy(...)` (KIP-825) gets the same final results without a separate buffer: the window store itself emits a window when it closes. It is set on the windowed stream, before `count()`.
- Suppression is an operator like any other, so one topology can send unsuppressed updates to a dashboard and final results to an alerting topic.
- Suppression is not allowed on a versioned table, "as this would collapse the version history and lead to undefined behavior".

## Reading windowed keys

The program wrote the key as text. A topology that writes the `Windowed` key as it is needs a windowed serde, `WindowedSerdes.timeWindowedSerdeFrom(String.class, windowSizeMs)` for time windows or `WindowedSerdes.sessionWindowedSerdeFrom(String.class)` for sessions. A time-windowed key is the key's own bytes followed by the window's start as an eight-byte number; the end is not written, which is why the serde needs the window size to read it back. A session key carries both, its end and then its start. The console consumer prints those as the user's name followed by unreadable bytes. A consumer in another language has to decode the layout by hand, so writing a readable key (or the window start and end in the value) is the friendlier contract for an output topic.

`Windowed.toString()` prints `[alice@1767261600000/1767261660000]`: the key, `@`, and the start and end in epoch milliseconds, which is what you see in a log or a debugger.

## The internal topics

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep '^lab-win-'
lab-win-final-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-final-KTABLE-SUPPRESS-STATE-STORE-0000000004-changelog
lab-win-grace-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-hopping-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-late-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-session-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-sliding-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
lab-win-tumbling-KSTREAM-AGGREGATE-STATE-STORE-0000000001-changelog
```

The program did not name its stores, so Streams named them after the operator and its position: `KSTREAM-AGGREGATE-STATE-STORE-0000000001`. The `final` run has a second store, the suppression buffer's, with its own changelog. The window changelogs use `cleanup.policy=compact,delete`, compacted per window and deleted after the retention, so old windows leave the topic too. In a real application, `Materialized.as("clicks-per-minute")` and `Suppressed.untilWindowCloses(...).withName("final-clicks")` give stable names.

```mistakes
- **Windowing on the producer's send time when the event time is in the value.** A replay or a batch upload then puts every record in the window of the upload. Use a `TimestampExtractor`.
- **Expecting windows to close on the wall clock.** Only records move stream time; a quiet partition keeps its windows, and its suppressed results, open.
- **Choosing a grace of zero for data that arrives out of order.** Late records are dropped with nothing in the output and only a WARN in the log; watch `dropped-records-total`.
- **Alerting on unsuppressed window updates.** Each record emits an intermediate count; use `untilWindowCloses` or `EmitStrategy.onWindowClose()` for final results.
- **Ignoring tombstones from session windows.** A merge deletes the old sessions; a consumer that ignores `null` values keeps sessions that no longer exist.
- **Short output retention for old event times.** Results carry the event time; time-based retention measures it against the wall clock.
- **Calling hopping windows sliding windows.** In Kafka Streams they are different: hopping windows are epoch-aligned with a fixed advance, sliding windows follow the records.
```

## Practice

```quiz
id: wt-stream-time
question: A task's last record had the timestamp 10:03:00, and no record has arrived for an hour. What is its stream time?
options:
  - The wall clock, an hour later
  - text: 10:03:00
    correct: true
  - 10:03:00 plus the commit interval
  - It is reset to the earliest open window
explain: Stream time is the largest timestamp the task has seen; only records move it.
```

```quiz
id: wt-hopping-count
question: A count uses `TimeWindows.ofSizeWithNoGrace(Duration.ofMinutes(10)).advanceBy(Duration.ofMinutes(2))`. In how many windows is each record counted?
options:
  - 1
  - 2
  - text: 5
    correct: true
  - 10
explain: Size divided by advance.
```

```quiz
id: wt-boundary
question: A tumbling window of one minute and a record at exactly 10:01:00.000. Which window is it in?
options:
  - "[10:00:00, 10:01:00)"
  - text: "[10:01:00, 10:02:00)"
    correct: true
  - Both
  - Neither; it is dropped
explain: Time windows include their start and exclude their end.
```

```quiz
id: wt-grace
question: Windows of one minute with a 20-second grace. Stream time is 10:01:15 and a record for 10:00:50 arrives. Then stream time reaches 10:01:30 and a record for 10:00:58 arrives. What happens to each?
options:
  - Both are counted
  - Both are dropped
  - text: The first is counted in the 10:00 window; the second is dropped, because that window closed at 10:01:20
    correct: true
  - The first is dropped; the second is counted
explain: A window closes when stream time reaches its end plus grace.
```

```quiz
id: wt-session-tombstone
question: Why did the session count write `alice 10:00:40-10:00:40` with the value `null`?
options:
  - The click had no value
  - The session timed out
  - text: The session was merged into a longer one, so the old session's result was deleted
    correct: true
  - The record cache was off
explain: The merged session, 10:00:40 to 10:01:10, came right after it.
```

```quiz
id: wt-suppress-missing
question: With `suppress(Suppressed.untilWindowCloses(unbounded()))`, the last window never comes out. Why?
options:
  - The buffer is full
  - text: No later record has moved stream time past the window's end plus grace
    correct: true
  - Suppression emits only on commit
  - The window has fewer than two records
explain: Send a record with a later timestamp to the same partition and it comes out.
```

```quiz
id: wt-extractor
question: How does a Streams program window on a time carried in the record's value?
options:
  - Set message.timestamp.type=LogAppendTime on the topic
  - text: Give the source a TimestampExtractor that reads the time from the value, with Consumed.withTimestampExtractor or default.timestamp.extractor
    correct: true
  - Use WallclockTimestampExtractor
  - Pass the time to windowedBy
explain: LogAppendTime is ingestion time, and the wall clock is processing time.
```

```task
id: wt-page-final
title: Final page views per minute
goal: |
  The topic `views` holds page views keyed by page, each value an ISO-8601 event time such as `2026-01-01T09:00:10Z`, some of them out of order. Write `~/lab/streams/ViewWindows.java` with `application.id` `lab-views`, state under `~/lab/streams/state`, that counts views per page in tumbling windows of one minute with a grace period of 10 seconds, using the event time in the value, and writes only each window's final count to the topic `views-final`. The key of each output record is `<page> <start>-<end>` with the times as `HH:MM:SS` in UTC (as `ClickWindows` writes them), the value the count as text. Leave it running.

  The setup creates `views` with its records and an empty `views-final` with `retention.ms=-1`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app ViewWindows
  drop_app lab-views
  fresh_topic views 1
  fresh_topic views-final 1 --config retention.ms=-1
  printf 'home,2026-01-01T09:00:10Z\ncart,2026-01-01T09:00:20Z\nhome,2026-01-01T09:00:50Z\nhome,2026-01-01T09:01:05Z\ncart,2026-01-01T09:00:58Z\nhome,2026-01-01T09:03:00Z\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic views --reader-property parse.key=true --reader-property key.separator=, >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "The extractor can parse the whole value: `Instant.parse((String) record.value()).toEpochMilli()`."
  - "`windowedBy(TimeWindows.ofSizeAndGrace(Duration.ofMinutes(1), Duration.ofSeconds(10))).count().suppress(Suppressed.untilWindowCloses(Suppressed.BufferConfig.unbounded()))`"
  - "The late `cart` view at 09:00:58 arrives when stream time is 09:01:05, inside the grace period. The 09:03 window has not closed when the input ends, so it does not come out."
checks:
  - name: views-final holds exactly the three closed windows, each once, with their final counts
    run: |
      kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic views-final --from-beginning --timeout-ms 8000 --formatter-property print.key=true 2>/dev/null | sort
    expect: |
      cart 09:00:00-09:01:00	2
      home 09:00:00-09:01:00	2
      home 09:01:00-09:02:00	1
    within: 90
  - name: the application has a suppression buffer
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^lab-views-.*SUPPRESS.*-changelog$'
    expect: "1"
solution: |
  cat > ~/lab/streams/ViewWindows.java <<'EOF'
  import org.apache.kafka.clients.consumer.ConsumerRecord;
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Consumed;
  import org.apache.kafka.streams.kstream.Suppressed;
  import org.apache.kafka.streams.kstream.TimeWindows;
  import org.apache.kafka.streams.kstream.Windowed;
  import org.apache.kafka.streams.processor.TimestampExtractor;

  import java.time.Duration;
  import java.time.Instant;
  import java.time.ZoneOffset;
  import java.time.format.DateTimeFormatter;
  import java.util.Properties;

  public class ViewWindows {
      static final DateTimeFormatter TIME = DateTimeFormatter.ISO_LOCAL_TIME.withZone(ZoneOffset.UTC);

      public static class EventTime implements TimestampExtractor {
          @Override
          public long extract(ConsumerRecord<Object, Object> record, long partitionTime) {
              return Instant.parse((String) record.value()).toEpochMilli();
          }
      }

      static String label(Windowed<String> w) {
          return w.key() + " " + TIME.format(w.window().startTime()) + "-" + TIME.format(w.window().endTime());
      }

      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-views");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          builder.stream("views", Consumed.with(Serdes.String(), Serdes.String()).withTimestampExtractor(new EventTime()))
              .groupByKey()
              .windowedBy(TimeWindows.ofSizeAndGrace(Duration.ofMinutes(1), Duration.ofSeconds(10)))
              .count()
              .suppress(Suppressed.untilWindowCloses(Suppressed.BufferConfig.unbounded()))
              .toStream((window, count) -> label(window))
              .mapValues(count -> count.toString())
              .to("views-final");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/ViewWindows.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ViewWindows > ~/lab/streams/views.log 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic views-final --from-beginning --max-messages 3 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
```
