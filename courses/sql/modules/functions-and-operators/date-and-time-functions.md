---
id: date-and-time-functions
title: "Date and time functions"
summary: "The date and time functions of chapter 9.9: the five current values and what each of now, transaction_timestamp, statement_timestamp and clock_timestamp promises about when it is read, date_trunc down to a field and date_bin into a bucket of your own width, extract and date_part over every field a timestamp and an interval have, the age that counts in months and the subtraction that counts in days, generate_series walking a calendar, the arithmetic that clamps a month end and the day that is not twenty-four hours across a daylight change, AT TIME ZONE in both directions, and the volatility that decides which of these may appear in an index."
minutes: 25
objectives:
  - Name the five current date and time values and the types they return
  - Say what now, transaction_timestamp, statement_timestamp and clock_timestamp each promise
  - Truncate a timestamp to a field with date_trunc, and into a bucket of any width with date_bin
  - Read one field out with extract or date_part, and say which of the two takes a field name as a value
  - Choose between age and subtraction, knowing one counts in months and the other in days
  - Walk a calendar with generate_series, and say what type it hands back
  - Predict what interval arithmetic does to a month end and to a day that crosses a daylight change
  - Move between timestamp and timestamptz with AT TIME ZONE in both directions
  - Say why now may be a column default but not part of an index
sources:
  - title: "PostgreSQL date/time functions and operators"
    url: https://www.postgresql.org/docs/18/functions-datetime.html
  - title: "PostgreSQL function volatility categories"
    url: https://www.postgresql.org/docs/18/xfunc-volatility.html
resources:
  - title: "SQLite date and time functions"
    url: https://www.sqlite.org/lang_datefunc.html
    kind: reference
    note: "The five functions and the modifier strings that stand in for an interval type."
  - title: "MySQL date and time functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/date-and-time-functions.html
    kind: reference
    note: "DATE_ADD with its unit keywords, and the NOW and SYSDATE pair that answer the clock question."
---

The last lesson turned a timestamp into text. This one does arithmetic on it: cut it down to the hour, count the months between two of them, walk a month a day at a time, and ask what time it is — a question with four different answers in PostgreSQL, each promising something different about when the clock was read. The chapter in the manual is called date/time functions and operators, and it is the one most people reach for daily. The types these functions work on are the ones [[data-types]] laid out.

Everything here is measured in a session whose `TimeZone` is `Etc/UTC` and whose `DateStyle` is `ISO, MDY`, which is how this machine is set up. Where the session's zone changes an answer, the lesson changes it and shows both.

## What time is it

Five values read the current date and time, and they are spelled the way the SQL standard spells them — no parentheses, because they are not function calls in the grammar:

```console runnable
$ psql -tAc "select current_date::text, current_time::text, current_timestamp::text, localtime::text, localtimestamp::text"
2026-10-25|09:56:59.707202+00|2026-10-25 09:56:59.707202+00|09:56:59.707202|2026-10-25 09:56:59.707202
```

The pair with `local` in the name gives up the zone, and the pair without it keeps it:

```console runnable
$ psql -tAc "select pg_typeof(now())::text, pg_typeof(current_date)::text, pg_typeof(current_time)::text, pg_typeof(localtimestamp)::text, pg_typeof(timeofday())::text"
timestamp with time zone|date|time with time zone|timestamp without time zone|text
```

`timeofday()` is the odd one: it returns text, in a format of its own, and exists for compatibility rather than for use.

```console runnable
$ psql -tAc "select timeofday()"
Sun Oct 25 09:57:01.505322 2026 UTC
```

Each of the four with a time in it takes an optional precision, and rounds rather than truncates — note the seconds in the first column, which came from a clock reading of `09:57:01.594`:

```console runnable
$ psql -tAc "select current_time(0)::text, current_timestamp(3)::text, localtimestamp(0)::text"
09:57:02+00|2026-10-25 09:57:01.594+00|2026-10-25 09:57:02
```

## Four clocks, four promises

PostgreSQL has four function spellings of "now", and the difference between them is *when* the clock is read, not how it is formatted:

```console runnable
$ psql -tAc "select now() = transaction_timestamp() as same, now() = statement_timestamp() as stmt, now() = clock_timestamp() as clk"
t|t|f
```

`now()` and `transaction_timestamp()` are the same function under two names: the time the transaction started. `statement_timestamp()` is the time the current statement arrived. `clock_timestamp()` reads the clock each time it is called. In a single-statement transaction the first three are all equal, which is why the difference is invisible until a transaction holds several statements:

```console runnable
$ psql -c "begin; select now() as a, clock_timestamp() as b; select pg_sleep(1); select now() as a, clock_timestamp() as b; commit"
BEGIN
               a               |               b
-------------------------------+-------------------------------
 2026-10-25 09:57:00.460356+00 | 2026-10-25 09:57:00.462907+00
(1 row)

 pg_sleep
----------

(1 row)

               a               |              b
-------------------------------+------------------------------
 2026-10-25 09:57:00.460356+00 | 2026-10-25 09:57:01.46784+00
(1 row)

COMMIT
```

`a` is identical in both rows, a second apart. That is the promise: inside one transaction, `now()` does not move. Every row you insert in a transaction that stamps itself with `now()` carries the same stamp, and rows from the same transaction are therefore recognisable as such. `clock_timestamp()` moved by the second the sleep took, because it reads the clock.

The catalogue says the same thing in one letter. `provolatile` is `s` for stable — the same answer for the whole statement — and `v` for volatile:

```console runnable
$ psql -tAc "select proname, provolatile from pg_proc where proname in ('now','statement_timestamp','clock_timestamp','transaction_timestamp') order by proname"
clock_timestamp|v
now|s
statement_timestamp|s
transaction_timestamp|s
```

Choose by what you want to measure. A created-at column wants `now()`, so that all the rows of one transaction agree. A piece of timing instrumentation wants `clock_timestamp()`, because the whole point is that it moves.

The difference shows up in a default too. Three rows inserted by one statement:

```console runnable
$ psql -c "create table arrivals (id int, seen timestamptz default now(), noted timestamptz default clock_timestamp()); insert into arrivals (id) select g from generate_series(1,3) g; select id, seen = (select min(seen) from arrivals) as seen_same, noted = (select min(noted) from arrivals) as noted_same from arrivals order by id"
CREATE TABLE
INSERT 0 3
 id | seen_same | noted_same
----+-----------+------------
  1 | t         | t
  2 | t         | f
  3 | t         | f
(3 rows)
```

Every `seen` is the same value; every `noted` is different.

## Truncating to a field

`date_trunc` throws away everything smaller than the field you name. The field is a string, so it can come from a column or a parameter:

```console runnable
$ psql -c "select f, date_trunc(f, timestamp '2026-03-07 14:05:09.123456') from unnest(array['microseconds','milliseconds','second','minute','hour','day','week','month','quarter','year','decade','century','millennium']) as f"
      f       |         date_trunc
--------------+----------------------------
 microseconds | 2026-03-07 14:05:09.123456
 milliseconds | 2026-03-07 14:05:09.123
 second       | 2026-03-07 14:05:09
 minute       | 2026-03-07 14:05:00
 hour         | 2026-03-07 14:00:00
 day          | 2026-03-07 00:00:00
 week         | 2026-03-02 00:00:00
 month        | 2026-03-01 00:00:00
 quarter      | 2026-01-01 00:00:00
 year         | 2026-01-01 00:00:00
 decade       | 2020-01-01 00:00:00
 century      | 2001-01-01 00:00:00
 millennium   | 2001-01-01 00:00:00
(13 rows)
```

Two of those rows are worth staring at. `week` lands on a Monday, because PostgreSQL's weeks are ISO weeks and an ISO week starts on Monday — there is no option to change it:

```console runnable
$ psql -tAc "select date_trunc('week', timestamp '2026-03-07 14:05:09')::text, to_char(date_trunc('week', timestamp '2026-03-07'), 'Day')"
2026-03-02 00:00:00|Monday
```

And `century` gives 2001, not 2000: the twenty-first century began in 2001. `decade` does divide by ten, giving 2020, because a decade in this function is just the year with its last digit cleared.

On a `timestamptz`, "the start of the day" is a question about a zone, and `date_trunc` takes a third argument for it. Without one it uses the session's zone:

```console runnable
$ psql -tAc "select date_trunc('day', timestamptz '2026-03-07 14:05:09+00', 'Europe/Athens')::text, date_trunc('day', timestamptz '2026-03-07 14:05:09+00')::text"
2026-03-06 22:00:00+00|2026-03-07 00:00:00+00
```

Midnight in Athens on the 7th of March is 22:00 UTC on the 6th, and that is the instant the first column names. A daily report for a business in Athens wants the first form; the second answers for a business keeping UTC hours.

## Buckets of any width

`date_trunc` can only cut at a field boundary. `date_bin` cuts at a multiple of any interval you give it, counting from an origin you give it:

```console runnable
$ psql -c "select date_bin(interval '15 minutes', timestamp '2026-03-07 14:22:09', timestamp '2026-03-07 14:00') as bin, date_bin(interval '2 hours', timestamp '2026-03-07 14:22:09', timestamp '2026-03-07 00:00') as two_hour"
         bin         |      two_hour
---------------------+---------------------
 2026-03-07 14:15:00 | 2026-03-07 14:00:00
(1 row)
```

The stride has to be a fixed length, so months and years are refused — a month is not a number of seconds, and the function has no way to count in multiples of something that changes length:

```console runnable
$ psql -tAc "select date_bin(interval '1 month', timestamp '2026-03-07', timestamp '2026-01-01')"
ERROR:  timestamps cannot be binned into intervals containing months or years
```

For months, use `date_trunc('month', …)`.

## Reading one field out

`extract` is the standard spelling, and its field is part of the grammar — a keyword, not a value:

```console runnable
$ psql -tAc "select extract(isoyear from date '2027-01-01'), extract(year from date '2027-01-01'), extract(week from date '2027-01-01')"
2026|2027|53
```

That is the same January overlap the last lesson met in a template: the 1st of January 2027 falls in ISO week 53 of ISO year 2026.

Because the field is a keyword, `extract` cannot take it from a column. `date_part` is the older PostgreSQL spelling of the same thing with the field as an ordinary string argument, and that is the one to reach for when the field is data:

```console runnable
$ psql -tAc "select date_part('doy', date '2026-03-07'), extract(doy from date '2026-03-07')"
66|66
```

```console runnable
$ psql -tAc "select extract(f from timestamptz '2026-03-07 14:05:09+00') from unnest(array['hour','minute']) as f"
ERROR:  unit "f" not recognized for type timestamp with time zone
```

The error is the giveaway: `extract` took the name `f` literally as a field name. The two functions also differ in return type, which matters when you are counting money or comparing for equality:

```console runnable
$ psql -tAc "select pg_typeof(extract(hour from now()))::text, pg_typeof(date_part('hour', now()))::text"
numeric|double precision
```

`extract` gives `numeric`, exact. `date_part` gives `double precision`, which is why a sum of `date_part('epoch', …)` can drift in the last digits. Prefer `extract` unless you need the field to be a value.

Here is every field a `timestamptz` has, read with `date_part` so the list can be a loop:

```console runnable
$ psql -c "select f, date_part(f, timestamptz '2026-03-07 14:05:09.123456+00') from unnest(array['century','day','decade','dow','doy','epoch','hour','isodow','isoyear','julian','microseconds','millennium','milliseconds','minute','month','quarter','second','timezone','timezone_hour','timezone_minute','week','year']) as f"
        f        |     date_part
-----------------+-------------------
 century         |                21
 day             |                 7
 decade          |               202
 dow             |                 6
 doy             |                66
 epoch           | 1772892309.123456
 hour            |                14
 isodow          |                 6
 isoyear         |              2026
 julian          | 2461107.586911151
 microseconds    |           9123456
 millennium      |                 3
 milliseconds    |          9123.456
 minute          |                 5
 month           |                 3
 quarter         |                 1
 second          |          9.123456
 timezone        |                 0
 timezone_hour   |                 0
 timezone_minute |                 0
 week            |                10
 year            |              2026
(22 rows)
```

Three of those need a note. `microseconds` and `milliseconds` include the seconds — 9123456 microseconds is nine and a bit seconds, not the fractional part alone. `second` likewise carries the fraction. And `dow` and `isodow` disagree about Sunday, the one difference that causes real bugs:

```console runnable
$ psql -tAc "select extract(dow from date '2026-03-08'), extract(isodow from date '2026-03-08')"
0|7
```

`dow` runs 0 to 6 with Sunday 0; `isodow` runs 1 to 7 with Monday 1 and Sunday 7. Since `date_trunc('week', …)` is ISO, `isodow` is the one that agrees with it.

An interval has fields too, but not the same ones — it has no day of the week, because it is a length rather than a point:

```console runnable
$ psql -c "select f, date_part(f, interval '2 years 3 mons 4 days 5 hours 6 mins 7.5 secs') from unnest(array['year','month','day','hour','minute','second','epoch','decade','quarter','millennium']) as f"
     f      | date_part
------------+------------
 year       |          2
 month      |          3
 day        |          4
 hour       |          5
 minute     |          6
 second     |        7.5
 epoch      | 71255167.5
 decade     |          0
 quarter    |          2
 millennium |          0
(10 rows)
```

```console runnable
$ psql -tAc "select extract(dow from interval '3 days')"
ERROR:  unit "dow" not supported for type interval
```

The `epoch` field is the one that turns an interval into a number of seconds, and it is the standard way to get a duration you can average or compare:

```console runnable
$ psql -tAc "select extract(epoch from timestamptz '2026-03-07 14:05:09+00'), extract(epoch from interval '1 day 2 hours')"
1772892309.000000|93600.000000
```

A `timestamptz` gives seconds since 1970-01-01 UTC. A plain `timestamp` gives the nominal count — it is treated as if it were UTC, whatever the session's zone, which is worth knowing before you use it to compare against a `timestamptz`:

```console runnable
$ psql -c "set time zone 'Europe/Athens'; select extract(epoch from timestamp '2026-03-07 14:05:09') as plain, extract(epoch from timestamptz '2026-03-07 14:05:09+00') as absolute"
SET
       plain       |     absolute
-------------------+-------------------
 1772892309.000000 | 1772892309.000000
(1 row)
```

Both columns are the same number, in a session two hours ahead of UTC. The plain timestamp's epoch did not move with the session.

Going the other way, `to_timestamp` with a number reads an epoch back:

```console runnable
$ psql -tAc "select to_timestamp(1772892309)::text"
2026-03-07 14:05:09+00
```

## Months or days: age and subtraction

Subtracting two dates gives an integer number of days. Subtracting two timestamps gives an interval counted in days and time. `age` gives an interval counted in years, months and days:

```console runnable
$ psql -tAc "select (date '2026-03-07' - date '2024-12-31') as days, (timestamp '2026-03-07' - timestamp '2024-12-31')::text as subtract, age(timestamp '2026-03-07', timestamp '2024-12-31')::text as age"
431|431 days|1 year 2 mons 7 days
```

Three answers to one question, and all three are right. 431 days is a count you can do arithmetic on. "1 year 2 mons 7 days" is what a person would say, and it is what `age` is for — it walks the calendar, so the months it reports are real months of different lengths:

```console runnable
$ psql -tAc "select age(date '2026-03-01', date '2026-01-31')::text, age(date '2026-03-31', date '2026-02-28')::text"
1 mon 1 day|1 mon 3 days
```

The first pair is 29 days apart and the second is 31, and `age` calls both of them a month and a bit, because it counts February as a month regardless of its length. That is a feature when you are reporting a tenure and a trap when you are sorting by duration: two "1 mon" intervals are not the same length, and `interval '1 mon' = interval '30 days'` is how PostgreSQL compares them.

`age` with one argument subtracts from the start of today:

```console runnable
$ psql -tAc "select pg_typeof(age(timestamp '2026-03-07'))::text"
interval
```

The `justify` family tidies an interval up, carrying days into months and hours into days by the same 30-day and 24-hour conventions:

```console runnable
$ psql -tAc "select justify_days(interval '35 days')::text, justify_hours(interval '27 hours')::text, justify_interval(interval '1 mon 33 days 27 hours')::text"
1 mon 5 days|1 day 03:00:00|2 mons 4 days 03:00:00
```

## Two ranges and whether they meet

`OVERLAPS` is an operator for the common question, and it takes either two endpoints or a start and a length:

```console runnable
$ psql -tAc "select (date '2026-03-01', date '2026-03-10') overlaps (date '2026-03-09', date '2026-03-20') as a, (date '2026-03-01', date '2026-03-10') overlaps (date '2026-03-10', date '2026-03-20') as b"
t|f
```

The second is false: the periods are treated as half open, so a period ending on the 10th and one starting on the 10th do not overlap. That is almost always what you want for bookings, and it is the same convention the range types use.

```console runnable
$ psql -tAc "select (date '2026-03-01', interval '10 days') overlaps (date '2026-03-09', interval '3 days')"
t
```

## Walking a calendar

`generate_series` takes timestamps and a step, and is how you get a row per day, per hour or per quarter hour without a calendar table:

```console runnable
$ psql -c "select g::text from generate_series(timestamp '2026-03-07 00:00', timestamp '2026-03-09 00:00', interval '12 hours') as g"
          g
---------------------
 2026-03-07 00:00:00
 2026-03-07 12:00:00
 2026-03-08 00:00:00
 2026-03-08 12:00:00
 2026-03-09 00:00:00
(5 rows)
```

Both ends are included when the step lands on them. A month of days is 31 rows, not 30:

```console runnable
$ psql -tAc "select count(*) from generate_series(date '2026-03-01', date '2026-03-31', interval '1 day')"
31
```

Watch the type. Given dates, the series comes back as `timestamptz`, because a `date` promotes to `timestamptz` before an `interval` is added to it:

```console runnable
$ psql -tAc "select pg_typeof(g)::text from generate_series(date '2026-03-01', date '2026-03-02', interval '1 day') as g limit 1"
timestamp with time zone
```

Join that against a `date` column and you get a cast on every row, so cast the series yourself: `g::date`.

A step that goes the wrong way gives no rows rather than an error, which is how an empty report happens quietly. A step of zero is an error, because it would never finish:

```console runnable
$ psql -tAc "select count(*) from generate_series(timestamp '2026-03-09', timestamp '2026-03-07', interval '1 day')"
0
```

```console runnable
$ psql -tAc "select count(*) from generate_series(timestamp '2026-03-07', timestamp '2026-03-09', interval '0')"
ERROR:  step size cannot equal zero
```

## Arithmetic that is not arithmetic

Adding a month to the end of a month does not land on the 31st of the next one, because there is no 31st of February. PostgreSQL clamps:

```console runnable
$ psql -tAc "select (date '2026-01-31' + interval '1 month')::text, (date '2026-03-31' - interval '1 month')::text"
2026-02-28 00:00:00|2026-02-28 00:00:00
```

Both directions arrive at the 28th of February, which means the operation does not round-trip: add a month to the 31st of January and subtract it again and you are on the 28th. Monthly billing dates are built on this behaviour, and so are the bug reports about it.

A bare integer added to a `date` means days, and nothing else:

```console runnable
$ psql -tAc "select (date '2026-03-07' + 7)::text, (date '2026-03-07' - 7)::text"
2026-03-14|2026-02-28
```

A `time` wraps around rather than carrying into a day, because it has no day to carry into:

```console runnable
$ psql -tAc "select (time '23:30' + interval '1 hour')::text"
00:30:00
```

An interval can be scaled:

```console runnable
$ psql -tAc "select (interval '1 hour' * 2.5)::text, (interval '1 day' / 3)::text"
02:30:00|08:00:00
```

Note what the second one did: a third of a day became eight hours, not "0.333 days". The division spread the day over the smaller fields, which is right here and surprising when the interval holds months.

The sharpest case is a day that is not twenty-four hours. On the 29th of March 2026, Athens moves its clocks forward an hour. In a UTC session there is nothing to see, because UTC has no such day:

```console runnable
$ psql -tAc "select (timestamptz '2026-03-29 00:00+02' + interval '1 day')::text as plus_day, (timestamptz '2026-03-29 00:00+02' + interval '24 hours')::text as plus_hours"
2026-03-29 22:00:00+00|2026-03-29 22:00:00+00
```

Read in Athens, where the change happens, the two answers differ by an hour:

```console runnable
$ psql -c "set time zone 'Europe/Athens'; select (timestamptz '2026-03-29 00:00' + interval '1 day') as plus_day, (timestamptz '2026-03-29 00:00' + interval '24 hours') as plus_hours"
SET
        plus_day        |       plus_hours
------------------------+------------------------
 2026-03-30 00:00:00+03 | 2026-03-30 01:00:00+03
(1 row)
```

`interval '1 day'` means "the same wall-clock time tomorrow", and tomorrow's midnight is 23 hours away. `interval '24 hours'` means 24 hours, which lands at one in the morning. That is the whole of the difference between the day field and the hour field of an interval, and it is why `interval '1 day' = interval '24 hours'` is false for a `timestamptz` in a zone with daylight saving even though the two compare equal as values. Pick the one that matches the promise you are making: a daily job that should run at nine every morning adds days; a timeout that should expire after a day adds hours.

## Between the two timestamp types

`AT TIME ZONE` converts in both directions, and which direction depends on the type it is given:

```console runnable
$ psql -tAc "select (timestamptz '2026-03-07 14:05:09+00' at time zone 'Europe/Athens')::text as to_local, (timestamp '2026-03-07 14:05:09' at time zone 'Europe/Athens')::text as to_absolute"
2026-03-07 16:05:09|2026-03-07 12:05:09+00
```

Given an instant, it answers "what did the clock say there" and hands back a plain timestamp. Given a wall-clock reading, it answers "which instant was that there" and hands back an absolute one. The type flips every time:

```console runnable
$ psql -tAc "select pg_typeof(timestamptz '2026-03-07 14:05+00' at time zone 'UTC')::text, pg_typeof(timestamp '2026-03-07 14:05' at time zone 'UTC')::text"
timestamp without time zone|timestamp with time zone
```

Two `AT TIME ZONE` in a row therefore get you from one wall clock to another. Zones, and what the server keeps about them, are [[localization]]'s subject; this lesson needs only the conversion. The operator has a function spelling, which is the one to use when the zone is in a column:

```console runnable
$ psql -tAc "select timezone('Europe/Athens', timestamptz '2026-03-07 14:05:09+00')::text"
2026-03-07 16:05:09
```

The zone can be a name from the tzdata database, which knows about daylight saving, or a fixed offset, which does not. The server lists what it knows:

```console runnable
$ psql -c "select name, abbrev, utc_offset, is_dst from pg_timezone_names where name = 'Europe/Athens'"
     name      | abbrev | utc_offset | is_dst
---------------+--------+------------+--------
 Europe/Athens | EET    | 02:00:00   | f
(1 row)
```

```console runnable
$ psql -c "select * from pg_timezone_abbrevs where abbrev in ('EET','EEST','UTC') order by abbrev"
 abbrev | utc_offset | is_dst
--------+------------+--------
 EEST   | 03:00:00   | t
 EET    | 02:00:00   | f
 UTC    | 00:00:00   | f
(3 rows)
```

Prefer the name. `EET` is a fixed two hours and will be wrong for half the year; `Europe/Athens` is the rule, and the rule is what you mean.

## Which of these may go in an index

The volatility letters from earlier are not trivia: they decide where a function is allowed to appear. An index entry has to stay correct for as long as the row is there — [[indexes]] has the rest of the story — so an index expression must be immutable — the same input must always give the same output:

```console runnable
$ psql -c "create table seen9 (t timestamptz); create index on seen9 ((t - now()))"
CREATE TABLE
ERROR:  functions in index expression must be marked IMMUTABLE
```

The surprise is that this is not only about `now()`. Casting a `timestamptz` to a `date` depends on the session's zone, which makes it stable rather than immutable, and that is enough to be refused:

```console runnable
$ psql -c "create table seen8 (t timestamptz); create index on seen8 ((t::date))"
CREATE TABLE
ERROR:  functions in index expression must be marked IMMUTABLE
```

Name the zone and the same conversion becomes immutable, because nothing about the session can change the answer:

```console runnable
$ psql -c "select oid::regprocedure::text as function, provolatile from pg_proc where proname in ('date','timezone') and pg_get_function_arguments(oid) in ('timestamp with time zone', 'text, timestamp with time zone') order by 1"
                function                 | provolatile
-----------------------------------------+-------------
 date(timestamp with time zone)          | s
 timezone(text,timestamp with time zone) | i
 timezone(timestamp with time zone)      | s
(3 rows)
```

So an index for a daily report on a `timestamptz` column is indexed on `(t at time zone 'Europe/Athens')`, with the zone written out, and the query has to say the same thing for the index to be used. A generated column has the same rule:

```console runnable
$ psql -tAc "create table seen3 (t timestamptz, day date generated always as (date_trunc('day', now())) stored)"
ERROR:  generation expression is not immutable
```

```console runnable
$ psql -tAc "create table seen4 (t timestamptz, day date generated always as (t::date) stored)"
ERROR:  generation expression is not immutable
```

```console runnable
$ psql -c "create table seen5 (t timestamp, day date generated always as (date_trunc('day', t)::date) stored); insert into seen5 values ('2026-03-07 14:05'); select day::text from seen5"
CREATE TABLE
INSERT 0 1
    day
------------
 2026-03-07
(1 row)
```

A check constraint, oddly, is allowed to use `current_date`, and the manual notes that it is a bad idea rather than refusing it. The constraint is checked when the row is written and not again, so it means "was not in the past *when inserted*":

```console runnable
$ psql -c "create table late2 (due date check (due > current_date)); insert into late2 values (current_date + 1); insert into late2 values (current_date - 1)"
CREATE TABLE
INSERT 0 1
ERROR:  new row for relation "late2" violates check constraint "late2_due_check"
DETAIL:  Failing row contains (2026-10-24).
```

## Sleeping

Four functions wait, and they exist for testing and for demonstrations like the one at the top of this lesson:

```console runnable
$ psql -tAc "select proname, pg_get_function_arguments(oid) from pg_proc where proname like 'pg_sleep%' order by proname"
pg_sleep|double precision
pg_sleep_for|interval
pg_sleep_until|timestamp with time zone
```

```console runnable
$ psql -tAc "select clock_timestamp() - s as elapsed from (select clock_timestamp() as s) t, pg_sleep_for('250 milliseconds')"
00:00:00.251151
```

`pg_sleep` counts seconds as a number, `pg_sleep_for` takes an interval, and `pg_sleep_until` waits for a moment. A sleeping backend holds its locks and its snapshot, so none of these belong in anything a user waits on.

## The other two engines

SQLite has no date or time types and no interval type. It has five functions over text and numbers, and a list of modifier strings that do the work an interval would:

```console runnable
$ sqlite3 ":memory:" "select datetime('2026-03-07 14:05:09','start of day'), datetime('2026-03-07 14:05:09','start of year'), date('2026-03-07','weekday 1');"
2026-03-07 00:00:00|2026-01-01 00:00:00|2026-03-09
```

`start of day` is `date_trunc`, and `weekday 1` moves forward to the next Monday — something PostgreSQL needs arithmetic for. The modifiers also normalise rather than clamp, which is the opposite of what PostgreSQL does to a month end:

```console runnable
$ sqlite3 ":memory:" "select date('2026-01-31','+1 month'), julianday('2026-03-07 14:05:09'), unixepoch('2026-03-07 14:05:09');"
2026-03-03|2461107.08690972|1772892309
```

The 31st of January plus a month is the 3rd of March: SQLite made the 31st of February and then rolled it over. MySQL clamps the way PostgreSQL does, and spells its arithmetic with unit keywords rather than interval literals:

```console runnable
$ mysql learner -N -B -e "select date_add('2026-01-31', interval 1 month) as a, date_sub('2026-03-31', interval 1 month) as b, timestampdiff(day,'2024-12-31','2026-03-07') as c, last_day('2026-02-07') as d"
2026-02-28	2026-02-28	431	2026-02-28
```

`last_day` has no PostgreSQL equivalent — there you write `date_trunc('month', d) + interval '1 month' - interval '1 day'`. MySQL also has the four-clocks distinction, under two names rather than four:

```console runnable
$ mysql learner -N -B -e "select now(6) = (select now(6) from (select sleep(0.5)) z) as now_same, sysdate(6) = (select sysdate(6) from (select sleep(0.5)) z) as sysdate_same"
1	0
```

`NOW()` holds still for the statement, like `statement_timestamp()`. `SYSDATE()` reads the clock, like `clock_timestamp()`. The names are no help in remembering which is which, so this is a fact to look up each time.

```quiz
id: dt-clocks
question: "Two rows are inserted by two statements inside one transaction, each stamping a column with now(). What do the two stamps show?"
options:
  - text: "The same value, because now() is the transaction's start time"
    correct: true
  - text: "Different values, a moment apart, because each statement reads the clock"
  - text: "Different values only if the statements are more than a second apart"
  - text: "The same value, because PostgreSQL caches the clock for a second at a time"
explain: "now() and transaction_timestamp() are the same function: the time the transaction began. It does not move until the transaction ends, so every row stamped with it inside one transaction carries the same value. statement_timestamp() moves per statement and clock_timestamp() moves per call."
```

```quiz
id: dt-extract-field
question: "A report has a column holding a field name, such as 'hour' or 'month', and should read that field out of a timestamp. Which function can do it?"
options:
  - text: "date_part, because its field is an ordinary string argument"
    correct: true
  - text: "extract, because the field name can be quoted"
  - text: "Either one; they are the same function under two names"
  - text: "Neither; the field has to be written into the query text"
explain: "extract's field is part of the grammar, so a column name there is read as a literal field name and the call fails with 'unit not recognized'. date_part takes the field as a value. The trade-off is the return type: extract gives numeric, date_part gives double precision."
```

```quiz
id: dt-dow
question: "date_trunc('week', t) is used to group rows by week, and extract(dow from t) to label the day. Why do the two disagree?"
options:
  - text: "date_trunc uses ISO weeks starting on Monday, while dow numbers Sunday as 0; isodow is the field that matches"
    correct: true
  - text: "date_trunc uses the session's locale for the first day of the week, and dow does not"
  - text: "They do not disagree; dow numbers Monday as 0"
  - text: "date_trunc rounds to the nearest week, while dow reports the day it started from"
explain: "PostgreSQL's week is always the ISO week, Monday to Sunday, with no setting to change it. dow runs 0 to 6 with Sunday 0, which puts Sunday at the start; isodow runs 1 to 7 with Monday 1 and Sunday 7, which agrees with date_trunc."
```

```quiz
id: dt-month-end
question: "What does date '2026-01-31' + interval '1 month' give, and what happens if you then subtract the same interval?"
options:
  - text: "2026-02-28, and subtracting gives 2026-01-28, because the clamp does not round-trip"
    correct: true
  - text: "2026-03-03, because the extra days roll over into March"
  - text: "An error, because there is no 31st of February"
  - text: "2026-02-28, and subtracting gives 2026-01-31, because PostgreSQL remembers the original day"
explain: "PostgreSQL clamps to the last day of the target month, so January 31st plus a month is February 28th. Nothing is remembered about where it came from, so subtracting a month lands on January 28th. SQLite rolls over instead and gives March 3rd."
```

```quiz
id: dt-day-vs-hours
question: "In a session set to Europe/Athens, adding interval '1 day' and interval '24 hours' to a timestamptz just before the spring clock change give different answers. Why?"
options:
  - text: "A day means the same wall-clock time on the next day, which is 23 hours away when an hour is skipped; 24 hours means 24 hours"
    correct: true
  - text: "interval '1 day' is rounded to the start of the next day, losing the time of day"
  - text: "interval '24 hours' is converted to a day first, and the conversion is lossy"
  - text: "The session's zone affects only how the result is printed, so the two values are the same instant"
explain: "The day and hour fields of an interval mean different things when added to a timestamptz: the day field keeps the wall clock and the hour field counts elapsed time. On a day that loses an hour they differ by that hour. A daily schedule wants days; a timeout wants hours."
```

```quiz
id: dt-at-time-zone
question: "What does timestamp '2026-03-07 14:05:09' AT TIME ZONE 'Europe/Athens' return?"
options:
  - text: "A timestamptz: the instant at which an Athens clock read 14:05:09, which is 12:05:09 UTC"
    correct: true
  - text: "A timestamp of 16:05:09, the Athens reading of that instant"
  - text: "A timestamptz of 2026-03-07 14:05:09+02, the same wall clock with the offset attached and nothing converted"
  - text: "An error, because AT TIME ZONE needs a timestamptz on the left"
explain: "AT TIME ZONE converts in whichever direction the left-hand type implies. Given a plain timestamp it reads it as a wall-clock time in the named zone and returns the instant, as timestamptz. Given a timestamptz it returns the wall-clock reading in that zone, as a plain timestamp."
```

```quiz
id: dt-index-immutable
question: "An index on (t::date), where t is timestamptz, is refused with 'functions in index expression must be marked IMMUTABLE'. What makes the expression non-immutable?"
options:
  - text: "The cast depends on the session's TimeZone, so the same t could index under two different dates"
    correct: true
  - text: "The cast is volatile because dates and timestamps have different precision"
  - text: "Casts are never allowed in index expressions, whatever the types"
  - text: "The column would have to be timestamp without time zone for any index to work"
explain: "Which date an instant falls on is a question about a zone, so date(timestamptz) is stable rather than immutable: it is constant within a statement but not across sessions. Writing the zone out, as (t at time zone 'Europe/Athens'), uses the immutable two-argument timezone function and is accepted."
```

```mistakes
- **Stamping rows with `clock_timestamp()` when you wanted `now()`.** Rows written by one transaction then carry different times, and you can no longer tell which rows arrived together. Use `now()` for a created-at column and keep `clock_timestamp()` for measuring.
- **Labelling weeks with `dow` and grouping them with `date_trunc('week', …)`.** The group starts on Monday and the label numbers Sunday as 0, so every label is off by one against its group. Use `isodow` next to `date_trunc`.
- **Expecting `+ interval '1 month'` to round-trip.** The clamp to the end of a short month is one-way: the 31st of January plus a month minus a month is the 28th. Store the intended day of month separately if billing depends on it.
- **Adding `interval '24 hours'` for a daily schedule.** In any zone with daylight saving, twice a year the job moves an hour. Add `interval '1 day'` when you mean the same time tomorrow.
- **Indexing `(t::date)` and wondering why the index is refused, or why a query does not use one that was accepted.** The cast depends on the session's zone. Write the zone out — `(t at time zone 'Europe/Athens')` — in the index and in the query, identically.
- **Using `date_part('epoch', …)` for money or for equality.** It returns `double precision`, so sums drift in the last digits. `extract(epoch from …)` returns `numeric`.
- **Reading `extract(microseconds from t)` as the fractional part.** It includes the whole seconds: nine and a bit seconds is 9123456 microseconds, not 123456.
- **Joining `generate_series(date …, date …, interval '1 day')` against a `date` column.** The series is `timestamptz`, so every row is cast. Add `::date` to the series.
- **Putting `pg_sleep` anywhere a user waits.** The backend keeps its locks and its snapshot while it sleeps. It is a tool for tests.
```

## Practice

```task
id: dt-report-grid
title: "A day's grid and a week's groups"
goal: |
  In `/home/learner/lab/functions-and-operators/grid`, build a table of events and report over it
  with the functions from this lesson.

  1. Create a table `events (id serial primary key, at timestamptz, grams int)` and insert five rows,
     with `at` values `2026-03-07 09:14:00+00`, `2026-03-07 09:47:00+00`, `2026-03-07 14:22:09+00`,
     `2026-03-09 03:05:00+00` and `2026-03-13 23:59:00+00`, and `grams` values 120, 80, 310, 45 and 900
     in that order.
  2. Write `quarters.txt`: one line per row, `id|bucket`, where `bucket` is the start of the quarter
     hour the row falls in, printed as `HH24:MI`, ordered by id. Use `date_bin` with an origin of
     `2026-03-07 00:00:00+00`.
  3. Write `weeks.txt`: one line per ISO week that has rows, `week|rows|grams`, where `week` is the
     Monday the week starts on as a date, `rows` is the count and `grams` the sum, ordered by week.
  4. Write `days.txt`: one line per row, `id|isodow|dow`, ordered by id, so the two numberings can be
     compared side by side.
folder: /home/learner/lab/functions-and-operators/grid
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/grid
hints:
  - "`date_bin(interval '15 minutes', at, timestamptz '2026-03-07 00:00:00+00')` gives the bucket; `to_char(…, 'HH24:MI')` prints it."
  - "`date_trunc('week', at)::date` is the Monday the ISO week starts on."
  - "`psql -tA -F '|'` with the query and a redirect writes the unaligned, pipe-separated form straight into a file."
checks:
  - name: "Five quarter-hour buckets"
    run: cat /home/learner/lab/functions-and-operators/grid/quarters.txt
    expect: |
      1|09:00
      2|09:45
      3|14:15
      4|03:00
      5|23:45
  - name: "Two weeks grouped"
    run: cat /home/learner/lab/functions-and-operators/grid/weeks.txt
    expect: |
      2026-03-02|3|510
      2026-03-09|2|945
  - name: "The two day numberings"
    run: cat /home/learner/lab/functions-and-operators/grid/days.txt
    expect: |
      1|6|6
      2|6|6
      3|6|6
      4|1|1
      5|5|5
solution: |
  cd /home/learner/lab/functions-and-operators/grid
  psql -q -c "drop table if exists events" -c "create table events (id serial primary key, at timestamptz, grams int)" -c "insert into events (at, grams) values ('2026-03-07 09:14:00+00',120),('2026-03-07 09:47:00+00',80),('2026-03-07 14:22:09+00',310),('2026-03-09 03:05:00+00',45),('2026-03-13 23:59:00+00',900)"
  psql -tA -F '|' -c "select id, to_char(date_bin(interval '15 minutes', at, timestamptz '2026-03-07 00:00:00+00'), 'HH24:MI') from events order by id" > quarters.txt
  psql -tA -F '|' -c "select date_trunc('week', at)::date, count(*), sum(grams) from events group by 1 order by 1" > weeks.txt
  psql -tA -F '|' -c "select id, extract(isodow from at), extract(dow from at) from events order by id" > days.txt
```

```task
id: dt-ages-and-spans
title: "Counting the same gap three ways"
goal: |
  In `/home/learner/lab/functions-and-operators/spans`, measure gaps between dates.

  1. Write `three.txt`: one line, `days|subtract|age`, for the pair `2024-12-31` and `2026-03-07` —
     the integer day count from subtracting the two dates, the interval from subtracting the two as
     timestamps, and the interval `age` reports, in that order.
  2. Write `clamp.txt`: one line, `plus|back`, where `plus` is `2026-01-31` plus one month as a date
     and `back` is that result minus one month, so the one-way clamp is visible.
  3. Write `tidy.txt`: one line, `days|hours|both`, giving `justify_days(interval '35 days')`,
     `justify_hours(interval '27 hours')` and `justify_interval(interval '1 mon 33 days 27 hours')`.
  4. Write `meet.txt`: one line, `a|b`, where `a` is whether 1 March to 10 March overlaps 9 March to
     20 March, and `b` is whether it overlaps 10 March to 20 March.
folder: /home/learner/lab/functions-and-operators/spans
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/spans
hints:
  - "Subtracting two `date` values gives an integer; cast the operands to `timestamp` to get an interval instead."
  - "`OVERLAPS` takes two parenthesised pairs: `(a, b) overlaps (c, d)`."
  - "An interval prints as text on its own in the unaligned form; no cast is needed."
checks:
  - name: "The same gap, three answers"
    run: cat /home/learner/lab/functions-and-operators/spans/three.txt
    expect: "431|431 days|1 year 2 mons 7 days"
  - name: "The clamp does not round-trip"
    run: cat /home/learner/lab/functions-and-operators/spans/clamp.txt
    expect: "2026-02-28|2026-01-28"
  - name: "Three tidied intervals"
    run: cat /home/learner/lab/functions-and-operators/spans/tidy.txt
    expect: "1 mon 5 days|1 day 03:00:00|2 mons 4 days 03:00:00"
  - name: "Half-open periods"
    run: cat /home/learner/lab/functions-and-operators/spans/meet.txt
    expect: "t|f"
solution: |
  cd /home/learner/lab/functions-and-operators/spans
  psql -tA -F '|' -c "select date '2026-03-07' - date '2024-12-31', timestamp '2026-03-07' - timestamp '2024-12-31', age(timestamp '2026-03-07', timestamp '2024-12-31')" > three.txt
  psql -tA -F '|' -c "select (date '2026-01-31' + interval '1 month')::date, (date '2026-01-31' + interval '1 month' - interval '1 month')::date" > clamp.txt
  psql -tA -F '|' -c "select justify_days(interval '35 days'), justify_hours(interval '27 hours'), justify_interval(interval '1 mon 33 days 27 hours')" > tidy.txt
  psql -tA -F '|' -c "select (date '2026-03-01', date '2026-03-10') overlaps (date '2026-03-09', date '2026-03-20'), (date '2026-03-01', date '2026-03-10') overlaps (date '2026-03-10', date '2026-03-20')" > meet.txt
```

```task
id: dt-zones-and-indexes
title: "A zone, a daylight change, and what an index will take"
goal: |
  In `/home/learner/lab/functions-and-operators/zones`, show what a zone does to the same instant and
  what the server will let you index.

  1. Write `both.txt`: one line, `local|absolute`, where `local` is `timestamptz
     '2026-03-07 14:05:09+00'` read in `Europe/Athens` and `absolute` is `timestamp
     '2026-03-07 14:05:09'` read as an Athens wall clock, both as text.
  2. Write `dst.txt`: one line, `day|hours`, the results of adding `interval '1 day'` and
     `interval '24 hours'` to `timestamptz '2026-03-29 00:00+02'`, both printed in `Europe/Athens`
     as `YYYY-MM-DD HH24:MI`.
  3. Write `refused.txt`: the count of index creations the server refuses out of two attempts — one
     on `(t::date)` and one on `(t - now())`, over a table `probe (t timestamptz)`.
  4. Write `taken.txt`: the one word `CREATE INDEX`, from creating an index on the same table over
     `(t at time zone 'Europe/Athens')`.
folder: /home/learner/lab/functions-and-operators/zones
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/zones
hints:
  - "`set time zone 'Europe/Athens';` before a select in the same `-c` argument changes how the result prints; `-q` keeps the `SET` tag out of the file."
  - "`psql -c … 2>&1 | grep -c 'must be marked IMMUTABLE'` counts the refusals without stopping on them."
  - "Each `-c` argument is its own transaction, so a failed index creation does not take the table with it."
checks:
  - name: "An instant and a wall clock"
    run: cat /home/learner/lab/functions-and-operators/zones/both.txt
    expect: "2026-03-07 16:05:09|2026-03-07 12:05:09+00"
  - name: "The day that is twenty-three hours"
    run: cat /home/learner/lab/functions-and-operators/zones/dst.txt
    expect: "2026-03-30 00:00|2026-03-30 01:00"
  - name: "Two refusals"
    run: cat /home/learner/lab/functions-and-operators/zones/refused.txt
    expect: "2"
  - name: "The immutable one is taken"
    run: cat /home/learner/lab/functions-and-operators/zones/taken.txt
    expect: "CREATE INDEX"
solution: |
  cd /home/learner/lab/functions-and-operators/zones
  psql -tA -F '|' -c "select (timestamptz '2026-03-07 14:05:09+00' at time zone 'Europe/Athens')::text, (timestamp '2026-03-07 14:05:09' at time zone 'Europe/Athens')::text" > both.txt
  psql -q -tA -F '|' -c "set time zone 'Europe/Athens'; select to_char(timestamptz '2026-03-29 00:00+02' + interval '1 day', 'YYYY-MM-DD HH24:MI'), to_char(timestamptz '2026-03-29 00:00+02' + interval '24 hours', 'YYYY-MM-DD HH24:MI')" > dst.txt
  psql -q -c "drop table if exists probe" -c "create table probe (t timestamptz)"
  psql -c "create index on probe ((t::date))" -c "create index on probe ((t - now()))" 2>&1 | grep -c 'must be marked IMMUTABLE' > refused.txt
  psql -tAc "create index on probe ((t at time zone 'Europe/Athens'))" > taken.txt
```
