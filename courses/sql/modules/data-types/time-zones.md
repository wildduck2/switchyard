---
id: time-zones
title: Time zones
summary: "What timestamptz actually stores, which is not a time zone, how the session setting decides both what a literal means and what you read back, the two directions of AT TIME ZONE, and the hour that happens twice."
minutes: 40
objectives:
  - Say what each of the two timestamp types stores, in bytes and in meaning
  - Predict what a literal becomes under a given TimeZone setting
  - Convert in both directions with AT TIME ZONE, and name the resulting type
  - Explain why an abbreviation is not a time zone
  - Read a value in the hour that happens twice, and the hour that does not happen
  - Choose what to store for a past event and for a future appointment
sources:
  - title: "PostgreSQL date/time types, time zones"
    url: https://www.postgresql.org/docs/18/datatype-datetime.html#DATATYPE-TIMEZONES
  - title: "PostgreSQL AT TIME ZONE"
    url: https://www.postgresql.org/docs/18/functions-datetime.html#FUNCTIONS-DATETIME-ZONECONVERT
  - title: "PostgreSQL runtime config, client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html#GUC-TIMEZONE
resources:
  - title: "The tz database"
    url: https://www.iana.org/time-zones
    kind: reference
    note: "The source of every zone name the server knows, updated several times a year as governments change their minds. Postgres ships a copy and can be built against the system one."
  - title: "PostgreSQL wiki, Don't Do This: timestamp without time zone"
    url: https://wiki.postgresql.org/wiki/Don%27t_Do_This#Don.27t_use_timestamp_.28without_time_zone.29
    kind: reference
    note: "The project's own recommendation to default to timestamptz, with the reasoning compressed into a paragraph."
---

## What each type stores

```console runnable
$ psql -tAc "SELECT pg_column_size('2026-10-25 14:30'::timestamptz), pg_column_size('2026-10-25 14:30'::timestamp), pg_column_size('14:30+02'::timetz)"
8|8|12
```

Both timestamps are eight bytes, and neither of them contains a time zone. The name `timestamp with time zone` is one of the worst in SQL: what it means is that the value is an instant, stored as a fixed number of microseconds from an internal epoch in UTC, and that the server will convert on the way in and on the way out. A `timestamp without time zone` is a wall-clock reading with no instant attached: a date and a time of day, which could be any of twenty-odd moments depending on where you are standing.

Put another way: `timestamptz` is a point on the world's timeline, and `timestamp` is what a clock on a wall says. Both are useful. Confusing them is the most expensive mistake in this part of SQL.

The conversion is done with a session setting:

```console runnable
$ psql -tAc "SHOW TimeZone"
Etc/UTC
```

```console runnable
$ psql -tAc "SELECT count(*) > 100 FROM pg_timezone_names"
t
```

```console runnable
$ psql -tAc "SELECT name FROM pg_timezone_names WHERE name IN ('Europe/Paris','America/New_York','Asia/Tokyo','UTC') ORDER BY name"
America/New_York
Asia/Tokyo
Europe/Paris
UTC
```

The names come from the tz database, which is maintained by IANA, shipped with the server, and updated whenever a government changes its rules. A name is a history of offsets, not an offset.

## The same literal in two sessions

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30'::timestamptz, '2026-10-25 14:30+02'::timestamptz, '2026-10-25 14:30'::timestamptz = '2026-10-25 14:30+00'::timestamptz"
2026-10-25 14:30:00+00|2026-10-25 12:30:00+00|t
```

A literal with no offset is read in the session's zone, which is UTC here, and one with an offset is read as written and then displayed in the session's zone. The third column is the important one: two very different-looking strings are the same value, because the type stores the instant and not the spelling.

Change the setting and nothing in the data changes:

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-25 14:30'::timestamptz, '2026-10-25 14:30'::timestamp, now() IS NOT NULL"
SET
2026-10-25 14:30:00+01|2026-10-25 14:30:00|t
```

The `timestamptz` now reads half past two in the afternoon at an offset of one hour, which is a different instant from the one the first query produced, because the literal was interpreted in Paris. The `timestamp` in the middle column is unchanged, because nothing is ever applied to it. That is the asymmetry to hold on to: the same literal means different instants in different sessions when the column is a `timestamptz`, and exactly the same thing in every session when it is a `timestamp`.

The offset is not a property of the zone either:

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-07-01 12:00'::timestamptz, '2026-01-01 12:00'::timestamptz"
SET
2026-07-01 12:00:00+02|2026-01-01 12:00:00+01
```

Midday in Paris is `+02` in July and `+01` in January. Any code that hard-codes an offset for a zone is wrong twice a year.

## AT TIME ZONE, in both directions

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris', pg_typeof('2026-10-25 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris')"
2026-10-25 15:30:00|timestamp without time zone
```

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30'::timestamp AT TIME ZONE 'Europe/Paris', pg_typeof('2026-10-25 14:30'::timestamp AT TIME ZONE 'Europe/Paris')"
2026-10-25 13:30:00+00|timestamp with time zone
```

One operator, two jobs, decided by the type on its left. Applied to an instant, it answers what the clock on the wall said in that zone, and the result has no zone. Applied to a wall-clock reading, it answers which instant that was in that zone, and the result is an instant. Reading it aloud as "as seen in" for the first case and "interpreted in" for the second keeps them apart.

The same conversion has a function spelling, and the zone can be a bare offset:

```console runnable
$ psql -tAc "SELECT timezone('Asia/Tokyo', '2026-10-25 14:30+00'::timestamptz), '2026-10-25 14:30'::timestamp AT TIME ZONE INTERVAL '-05:00'"
2026-10-25 23:30:00|2026-10-25 19:30:00+00
```

Half past two in the afternoon UTC is half past eleven at night in Tokyo. The second column interpreted a wall clock at a fixed five hours behind UTC, which is a legitimate thing to do when the offset really is fixed and a mistake when it stands in for a place.

An offset that follows the seasons is where the two spellings part company:

```console runnable
$ psql -tAc "SELECT '2026-01-15 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris', '2026-07-15 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris'"
2026-01-15 15:30:00|2026-07-15 16:30:00
```

```console runnable
$ psql -tAc "SELECT '2026-01-15 14:30+00'::timestamptz AT TIME ZONE 'EST', '2026-07-15 14:30+00'::timestamptz AT TIME ZONE 'EST', '2026-07-15 14:30+00'::timestamptz AT TIME ZONE 'America/New_York'"
2026-01-15 09:30:00|2026-07-15 09:30:00|2026-07-15 10:30:00
```

`EST` is not a time zone. It is an abbreviation that means exactly five hours behind UTC, in January and in July alike, so a July conversion through it is an hour out from what any clock in New York said. `America/New_York` is the zone, and it knows the rules. Use the `Region/City` names, always, and treat an abbreviation in a data file as a bug report.

An unknown name is an error rather than a guess:

```console runnable
$ psql -c "SELECT '2026-10-25 14:30'::timestamptz AT TIME ZONE 'Mars/Olympus'"
ERROR:  time zone "Mars/Olympus" not recognized
```

## The hour that happens twice

European summer time ended at three in the morning on the twenty-fifth of October 2026, which is the date this lesson uses throughout. The clocks went back an hour, so half past two in the morning happened twice in Paris. Here are the two instants, one hour apart, in a Paris session:

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-25 00:30+00'::timestamptz, '2026-10-25 01:30+00'::timestamptz"
SET
2026-10-25 02:30:00+02|2026-10-25 02:30:00+01
```

Two different values, two different offsets, and the same digits on the wall clock. A `timestamp` column holding `2026-10-25 02:30:00` in Paris cannot say which of those two moments it means, and no amount of care at read time can recover it. A `timestamptz` column has no such problem, because it stored the instant.

Going the other way, the server has to pick one:

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-03-29 02:30'::timestamp AT TIME ZONE 'Europe/Paris', '2026-10-25 02:30'::timestamp AT TIME ZONE 'Europe/Paris'"
SET
2026-03-29 03:30:00+02|2026-10-25 02:30:00+01
```

The first is the hour that does not exist: on the twenty-ninth of March the clocks went from two to three, so there was no half past two, and the conversion took the offset that was in force before the change and landed on half past three. The second is the ambiguous one, and it resolved to the later of the two possibilities, the one after the clocks went back. Both answers are defensible and neither is something to rely on. The lesson is that converting a local time near a transition is a question with no good answer, so do not put yourself in the position of having to ask it.

## Grouping by day needs a zone

```console runnable
$ psql -tAc "SELECT date_trunc('day', '2026-10-25 14:30+00'::timestamptz), date_trunc('day', '2026-10-25 14:30+00'::timestamptz, 'Europe/Paris')"
2026-10-25 00:00:00+00|2026-10-24 22:00:00+00
```

Both of those are midnight. The first is midnight in the session's zone, and the second is midnight in Paris, which is ten in the evening the day before in UTC. A daily report over a `timestamptz` column is meaningless until somebody says whose day it is, and the three-argument `date_trunc` is how to say it in the query rather than in a session setting that a different client will have set differently.

The casts do the same thing quietly:

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30+00'::timestamptz::timestamp, '2026-10-25 14:30+00'::timestamptz::date, extract(epoch FROM '2026-10-25 14:30+00'::timestamptz), extract(epoch FROM '2026-10-25 14:30'::timestamp)"
2026-10-25 14:30:00|2026-10-25|1792938600.000000|1792938600.000000
```

Casting an instant to a `timestamp` or a `date` renders it in the session's zone and throws the zone away, with no warning and no record of which zone was used. In a UTC session that is harmless; in anyone else's session it is a silent data change. The two epochs agree here because the session is UTC, and would not agree anywhere else.

## What to store

For something that has happened, store the instant: a `timestamptz`, written by the server, read back with `AT TIME ZONE` wherever a human has to see it. That covers almost every column in almost every application: created, updated, logged in, paid, shipped.

For something in the future that is tied to a place, the instant is not yet known, because a government can move the offset between now and then. Store what was actually agreed, which is a local time and a zone name:

```console runnable
$ psql -q -c "CREATE TABLE appt (id int, local_at timestamp, zone text)" -c "INSERT INTO appt VALUES (1, '2026-11-20 09:00', 'Europe/Paris')"
```

```console runnable
$ psql -tAc "SELECT local_at, zone, local_at AT TIME ZONE zone FROM appt"
2026-11-20 09:00:00|Europe/Paris|2026-11-20 08:00:00+00
```

Nine in the morning in Paris, which is eight in the morning UTC in November. If the rules change before then, the stored row is still correct and the computed instant moves with the new rules, which is what the person who booked the appointment meant. Storing the instant instead would have frozen a conversion that is no longer true.

And `timetz`, the fourth type from the previous lesson, is worth one sentence: it holds a time and an offset with no date to tell it which offset was in force, so it cannot answer any question correctly. The documentation says as much.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT datetime('2026-10-25 14:30:00'), strftime('%s','2026-10-25 14:30:00'), datetime(1792938600,'unixepoch');"
2026-10-25 14:30:00|1792938600|2026-10-25 14:30:00
```

SQLite has no time zone handling beyond a `localtime` and a `utc` modifier that use the process's own zone. Every string it parses is treated as UTC unless an offset is written in it. In practice that means an application using SQLite does its own zone handling, which is not the worst arrangement as long as everybody agrees.

MySQL has two types that behave like the two here, with the names the other way round from what you would guess:

```console runnable
$ mysql learner -N -B -e "SELECT @@time_zone, @@system_time_zone"
SYSTEM	UTC
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS mz; CREATE TABLE mz (d datetime, t timestamp NULL); INSERT INTO mz VALUES ('2026-10-25 14:30:00','2026-10-25 14:30:00'); SELECT d, t FROM mz; SET time_zone = '+05:00'; SELECT d, t FROM mz"
2026-10-25 14:30:00	2026-10-25 14:30:00
2026-10-25 14:30:00	2026-10-25 19:30:00
```

Its `DATETIME` is a wall clock, like `timestamp` here, and its `TIMESTAMP` is an instant converted on the way in and out, like `timestamptz` here. The second pair of rows shows it: after changing the session's zone, the `DATETIME` reads the same and the `TIMESTAMP` has moved five hours. Its `TIMESTAMP` is also only four bytes, so it runs out in 2038, and its named-zone conversions need a set of tables that an administrator has to load:

```console runnable
$ mysql learner -N -B -e "SELECT CONVERT_TZ('2026-10-25 14:30:00','+00:00','+02:00'), CONVERT_TZ('2026-10-25 14:30:00','UTC','Europe/Paris')"
2026-10-25 16:30:00	NULL
```

Offsets work, and the name returns a null on a server where the zone tables were never loaded, which is most of them. Postgres needs no such step because it ships the tz database.

```quiz
id: tz-what-is-stored
question: What does a timestamptz column store?
options:
  - text: An instant, as microseconds from an epoch in UTC, with no zone recorded anywhere
    correct: true
  - The wall clock time and the name of the zone it was written in
  - The wall clock time and a numeric offset
  - The same thing as a timestamp, with a flag set
explain: The name is misleading. The zone is used on the way in and on the way out, from the session setting or an explicit clause, and is never stored.
```

```quiz
id: tz-at-time-zone-direction
question: What does AT TIME ZONE return for each of its two input types?
options:
  - text: Given an instant it returns a wall clock reading in that zone, and given a wall clock reading it returns the instant it was in that zone
    correct: true
  - It always returns an instant
  - It always returns a wall clock reading
  - It returns the same type it was given, with the zone changed
explain: One operator, two jobs, decided by the type on its left. Read it as "as seen in" for an instant and "interpreted in" for a wall clock.
```

```quiz
id: tz-abbreviation
question: Why is AT TIME ZONE 'EST' an hour out for a date in July?
options:
  - text: EST is a fixed offset of five hours behind UTC, not a zone, so it does not know that New York is on summer time in July
    correct: true
  - Because EST is not recognized at all
  - Because the server's tz database is out of date
  - Because the abbreviation means Eastern Summer Time
explain: Abbreviations are fixed offsets. Region/City names carry the whole history of a place's rules, including the changes a government made last year.
```

```quiz
id: tz-future-appointment
question: What should a column hold for an appointment at nine in the morning in Paris next November?
options:
  - text: The local time in a timestamp and the zone name in a second column, converted when it is needed
    correct: true
  - The instant in a timestamptz, computed now
  - The local time in a timestamp, with the zone assumed
  - The local time in a timetz
explain: The conversion from a future local time to an instant is a prediction. If a government moves the offset, the agreed local time is still right and the frozen instant is wrong.
```

```mistakes
- **Believing a timestamptz stores a zone.** It stores an instant. The zone comes from the session or the clause.
- **Using timestamp for events that happen.** Two instants an hour apart can produce the same wall clock reading, and nothing can separate them afterwards.
- **Hard-coding an offset for a zone.** Paris is +01 and +02 in the same year.
- **Using an abbreviation like EST or CET as a zone.** They are fixed offsets and are wrong for half the year.
- **Casting a timestamptz to a date to group by day.** That uses whatever the session's zone happens to be. Pass the zone to date_trunc instead.
- **Storing a computed instant for a future local appointment.** The rules can change before the date arrives.
- **Reaching for timetz.** An offset with no date cannot be resolved.
- **Expecting MySQL CONVERT_TZ with a named zone to work.** It returns null unless an administrator loaded the zone tables.
```

## Practice

```task
id: tz-the-same-literal-twice
title: One literal, two instants
goal: |
  The button below empties the working folder. No table is needed.

  Every answer concerns the literal `2026-10-25 14:30`.

  - `utc.txt`: one line, pipe separated, that literal cast to a timestamptz and the same literal cast to a timestamp, in a session whose TimeZone is the server default.
  - `paris.txt`: the same two casts in a session whose TimeZone has been set to `Europe/Paris` first, so the file ends with the row.
  - `same.txt`: one line, pipe separated: whether that literal with no offset equals the same literal written with a `+00` offset, in a UTC session, and whether it equals the same literal written with a `+02` offset.
  - `months.txt`: one line, pipe separated, midday on the first of July 2026 and midday on the first of January 2026, both cast to timestamptz in a Paris session, to show that the offset moves.
folder: /home/learner/lab/data-types/tz-literals
setup: |
  mkdir -p /home/learner/lab/data-types/tz-literals
  rm -f /home/learner/lab/data-types/tz-literals/*.txt
hints:
  - 'SET TimeZone takes a zone name as a string, and it lasts for the session, so it has to be in the same psql invocation as the query.'
  - 'A literal with no offset is read in the session zone; one with an offset is read as written.'
  - 'Only one of the two comparisons is true.'
checks:
  - name: The two types read the same literal differently
    run: cd /home/learner/lab/data-types/tz-literals && test -s utc.txt && cat utc.txt
    expect: "2026-10-25 14:30:00+00|2026-10-25 14:30:00"
  - name: In Paris the instant moves and the wall clock does not
    run: cd /home/learner/lab/data-types/tz-literals && test -s paris.txt && tail -1 paris.txt
    expect: "2026-10-25 14:30:00+01|2026-10-25 14:30:00"
  - name: The instant is the spelling-independent one
    run: cd /home/learner/lab/data-types/tz-literals && test -s same.txt && cat same.txt
    expect: "t|f"
  - name: Paris is an hour further from UTC in July than in January
    run: cd /home/learner/lab/data-types/tz-literals && test -s months.txt && tail -1 months.txt
    expect: "2026-07-01 12:00:00+02|2026-01-01 12:00:00+01"
solution: |
  cd ~/lab/data-types/tz-literals
  psql -tAc "SELECT '2026-10-25 14:30'::timestamptz, '2026-10-25 14:30'::timestamp" > utc.txt
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-25 14:30'::timestamptz, '2026-10-25 14:30'::timestamp" > paris.txt
  psql -tAc "SELECT '2026-10-25 14:30'::timestamptz = '2026-10-25 14:30+00'::timestamptz, '2026-10-25 14:30'::timestamptz = '2026-10-25 14:30+02'::timestamptz" > same.txt
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-07-01 12:00'::timestamptz, '2026-01-01 12:00'::timestamptz" > months.txt
  cat utc.txt paris.txt same.txt months.txt
```

```task
id: tz-both-directions
title: As seen in, and interpreted in
goal: |
  The button below empties a second folder. No table is needed.

  - `seen.txt`: one line, pipe separated, the instant `2026-10-25 14:30+00` as a wall clock reading in `Europe/Paris`, and the type of that result.
  - `interpreted.txt`: one line, pipe separated, the wall clock reading `2026-10-25 14:30` interpreted in `Europe/Paris`, and the type of that result.
  - `abbrev.txt`: one line, pipe separated, the instant `2026-07-15 14:30+00` as a wall clock reading in `EST` and the same instant as a wall clock reading in `America/New_York`, to show that one of them is an hour out.
  - `unknown.txt`: the first line of what the server says when a zone name it does not know is used.
folder: /home/learner/lab/data-types/tz-convert
setup: |
  mkdir -p /home/learner/lab/data-types/tz-convert
  rm -f /home/learner/lab/data-types/tz-convert/*.txt
hints:
  - 'AT TIME ZONE decides what it does from the type on its left, and pg_typeof will confirm what came out.'
  - 'An abbreviation is a fixed offset and has no summer time rule.'
  - 'Any name that is not in pg_timezone_names raises; the message quotes the name back.'
checks:
  - name: An instant seen in a zone is a wall clock reading
    run: cd /home/learner/lab/data-types/tz-convert && test -s seen.txt && cat seen.txt
    expect: "2026-10-25 15:30:00|timestamp without time zone"
  - name: A wall clock reading interpreted in a zone is an instant
    run: cd /home/learner/lab/data-types/tz-convert && test -s interpreted.txt && cat interpreted.txt
    expect: "2026-10-25 13:30:00+00|timestamp with time zone"
  - name: The abbreviation is an hour out in July
    run: cd /home/learner/lab/data-types/tz-convert && test -s abbrev.txt && cat abbrev.txt
    expect: "2026-07-15 09:30:00|2026-07-15 10:30:00"
  - name: An unknown zone is an error
    run: cd /home/learner/lab/data-types/tz-convert && test -s unknown.txt && head -1 unknown.txt
    expect: 'ERROR:  time zone "Mars/Olympus" not recognized'
solution: |
  cd ~/lab/data-types/tz-convert
  psql -tAc "SELECT '2026-10-25 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris', pg_typeof('2026-10-25 14:30+00'::timestamptz AT TIME ZONE 'Europe/Paris')" > seen.txt
  psql -tAc "SELECT '2026-10-25 14:30'::timestamp AT TIME ZONE 'Europe/Paris', pg_typeof('2026-10-25 14:30'::timestamp AT TIME ZONE 'Europe/Paris')" > interpreted.txt
  psql -tAc "SELECT '2026-07-15 14:30+00'::timestamptz AT TIME ZONE 'EST', '2026-07-15 14:30+00'::timestamptz AT TIME ZONE 'America/New_York'" > abbrev.txt
  psql -c "SELECT '2026-10-25 14:30'::timestamptz AT TIME ZONE 'Mars/Olympus'" > unknown.txt 2>&1
  cat seen.txt interpreted.txt abbrev.txt unknown.txt
```

```task
id: tz-the-hour-that-happens-twice
title: The hour that happens twice, and the day that starts elsewhere
goal: |
  The button below empties a third folder. No table is needed. European summer time ended at three in the morning on the twenty-fifth of October 2026.

  - `twice.txt`: one line, pipe separated, the two instants `2026-10-25 00:30+00` and `2026-10-25 01:30+00` as they read in a Paris session, which will be the same wall clock at two different offsets. The file should end with that row.
  - `edges.txt`: one line, pipe separated, in a Paris session, the wall clock reading `2026-03-29 02:30` interpreted in Paris and the wall clock reading `2026-10-25 02:30` interpreted in Paris. One of those two local times never happened and the other happened twice.
  - `day.txt`: one line, pipe separated, the instant `2026-10-25 14:30+00` truncated to the day in the session zone and truncated to the day in Paris, in a session left at the server default.
folder: /home/learner/lab/data-types/tz-dst
setup: |
  mkdir -p /home/learner/lab/data-types/tz-dst
  rm -f /home/learner/lab/data-types/tz-dst/*.txt
hints:
  - 'Setting the session zone and running the query in one psql invocation puts the SET output on the first line of the file, so the row is the last line.'
  - 'date_trunc takes an optional third argument naming the zone to truncate in.'
  - 'Midnight in Paris on the twenty-fifth of October 2026 is still on summer time, because the change happens at three in the morning.'
checks:
  - name: Two instants an hour apart share one wall clock reading
    run: cd /home/learner/lab/data-types/tz-dst && test -s twice.txt && tail -1 twice.txt
    expect: "2026-10-25 02:30:00+02|2026-10-25 02:30:00+01"
  - name: The missing hour lands after the change and the doubled hour lands on the later offset
    run: cd /home/learner/lab/data-types/tz-dst && test -s edges.txt && tail -1 edges.txt
    expect: "2026-03-29 03:30:00+02|2026-10-25 02:30:00+01"
  - name: Midnight depends on whose day it is
    run: cd /home/learner/lab/data-types/tz-dst && test -s day.txt && cat day.txt
    expect: "2026-10-25 00:00:00+00|2026-10-24 22:00:00+00"
solution: |
  cd ~/lab/data-types/tz-dst
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-25 00:30+00'::timestamptz, '2026-10-25 01:30+00'::timestamptz" > twice.txt
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-03-29 02:30'::timestamp AT TIME ZONE 'Europe/Paris', '2026-10-25 02:30'::timestamp AT TIME ZONE 'Europe/Paris'" > edges.txt
  psql -tAc "SELECT date_trunc('day', '2026-10-25 14:30+00'::timestamptz), date_trunc('day', '2026-10-25 14:30+00'::timestamptz, 'Europe/Paris')" > day.txt
  cat twice.txt edges.txt day.txt
```
