---
id: dates-and-times
title: Dates and times
summary: "Six types for a moment in time, the setting that decides whether 03/04 is March or April, the fields you can pull out of a date and the two different numbers they come back as, and the arithmetic that turns one type into another."
minutes: 40
objectives:
  - Choose between date, time and timestamp for a column
  - Write a literal that cannot be read two ways, and say what DateStyle changes
  - Read the error an impossible date gives, and the hint attached to it
  - Pull fields out of a value with extract, and truncate one with date_trunc
  - Format a value with to_char and parse one with to_date
  - Predict the type of every date and time arithmetic expression
sources:
  - title: "PostgreSQL date/time types"
    url: https://www.postgresql.org/docs/18/datatype-datetime.html
  - title: "PostgreSQL date/time functions and operators"
    url: https://www.postgresql.org/docs/18/functions-datetime.html
  - title: "PostgreSQL data type formatting functions"
    url: https://www.postgresql.org/docs/18/functions-formatting.html
resources:
  - title: "ISO 8601 on Wikipedia"
    url: https://en.wikipedia.org/wiki/ISO_8601
    kind: reference
    note: "The format to write dates in, everywhere, for the reason this lesson's second section demonstrates."
  - title: "PostgreSQL template patterns for date/time formatting"
    url: https://www.postgresql.org/docs/18/functions-formatting.html#FUNCTIONS-FORMATTING-DATETIME-TABLE
    kind: reference
    note: "The full pattern table for to_char and to_date, including the FM prefix and the ISO week fields."
---

## Six types

```console runnable
$ psql -tAc "SELECT pg_column_size('2026-10-25'::date), pg_column_size('14:30'::time), pg_column_size('14:30+02'::timetz), pg_column_size('2026-10-25 14:30'::timestamp), pg_column_size('2026-10-25 14:30'::timestamptz), pg_column_size('1 day'::interval)"
4|8|12|8|8|16
```

A `date` is four bytes, a day count. A `time` is eight, microseconds since midnight. A `timestamp` is eight, microseconds from an internal epoch, and a `timestamptz` is the same eight bytes with a different interpretation, which the next lesson in this module is entirely about. An `interval` is sixteen, and the lesson on intervals takes it apart. The remaining one, `timetz`, is a time with an offset attached and no date to apply it to, which makes it almost useless; it exists because the standard asks for it.

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('date','time','timetz','timestamp','timestamptz','interval') ORDER BY typname"
date|4
interval|16
time|8
timestamp|8
timestamptz|8
timetz|12
```

Those internal names are what you see in error messages and catalogs. In SQL the spellings are `date`, `time`, `time with time zone`, `timestamp`, `timestamp with time zone` and `interval`, and `timestamp without time zone` is the long way of writing the fourth.

## Writing a literal that cannot be read two ways

```console runnable
$ psql -tAc "SELECT '2026-10-25'::date, '2026-10-25 14:30:00'::timestamp, '2026-10-25T14:30:00'::timestamp, '25 Oct 2026'::date, 'Oct 25, 2026'::date"
2026-10-25|2026-10-25 14:30:00|2026-10-25 14:30:00|2026-10-25|2026-10-25
```

Four spellings, one date. The input parser is generous, and the generosity is the problem:

```console runnable
$ psql -tAc "SELECT '03/04/2026'::date"
2026-03-04
```

That is the fourth of March, because a setting somewhere says the month comes first:

```console runnable
$ psql -tAc "SHOW DateStyle; SHOW TimeZone; SHOW IntervalStyle"
ISO, MDY
Etc/UTC
postgres
```

```console runnable
$ psql -tAc "SET DateStyle = 'ISO, DMY'; SELECT '03/04/2026'::date; SHOW DateStyle"
SET
2026-04-03
ISO, DMY
```

The same nine characters are now the third of April. Nothing in the data changed; a session setting did. The first half of `DateStyle` controls output instead:

```console runnable
$ psql -tAc "SET DateStyle = 'SQL, MDY'; SELECT '2026-10-25'::date, '2026-10-25 14:30'::timestamp"
SET
10/25/2026|10/25/2026 14:30:00
```

```console runnable
$ psql -tAc "SET DateStyle = 'German, DMY'; SELECT '2026-10-25'::date"
SET
25.10.2026
```

```console runnable
$ psql -tAc "SET DateStyle = 'Postgres, MDY'; SELECT '2026-10-25'::date, '2026-10-25 14:30'::timestamp"
SET
10-25-2026|Sun Oct 25 14:30:00 2026
```

Four output styles, all of the same stored value. The rule that follows is short: write `YYYY-MM-DD` in every literal, in every file, in every API, and never ship code whose meaning depends on `DateStyle`. If a date has to be read in another format, say so explicitly with `to_date`, which is further down this lesson.

## Impossible dates

```console runnable
$ psql -c "SELECT '2026-02-30'::date"
ERROR:  date/time field value out of range: "2026-02-30"
LINE 1: SELECT '2026-02-30'::date
               ^
```

```console runnable
$ psql -c "SELECT '2026-13-01'::date"
ERROR:  date/time field value out of range: "2026-13-01"
LINE 1: SELECT '2026-13-01'::date
               ^
HINT:  Perhaps you need a different "DateStyle" setting.
```

The second one has a hint the first does not, and it is a good hint: a thirteenth month is exactly what you get when a day-first date meets a month-first setting. There is no silent rollover to the first of March anywhere in this type system, which is more than can be said for the two engines at the end of this lesson.

The ends of the range are errors too:

```console runnable
$ psql -c "SELECT '5874898-01-01'::date"
ERROR:  date out of range: "5874898-01-01"
LINE 1: SELECT '5874898-01-01'::date
               ^
```

A `date` runs from 4713 BC to 5874897 AD, and a `timestamp` from 4713 BC to 294276 AD. Neither is a limit anyone meets, and both are worth knowing because they are what the infinities below sit outside.

## The special values

```console runnable
$ psql -tAc "SELECT 'infinity'::date, '-infinity'::date, 'infinity'::timestamp, 'epoch'::timestamp, 'allballs'::time"
infinity|-infinity|infinity|1970-01-01 00:00:00|00:00:00
```

`infinity` and `-infinity` are real stored values that compare greater and less than everything, which makes them the right way to say that a row has no end date rather than leaving a null that every query has to special-case. `epoch` is the Unix epoch, and `allballs` is midnight, from the radio convention of reading `00:00:00` aloud. Two more, `today` and `tomorrow`, are resolved when they are read:

```console runnable
$ psql -tAc "SELECT 'tomorrow'::date - 'today'::date, 'today'::date = current_date"
1|t
```

The infinities are not numbers, so they do not do arithmetic:

```console runnable
$ psql -tAc "SELECT isfinite('infinity'::date), isfinite('2026-10-25'::date), isfinite('infinity'::timestamp)"
f|t|f
```

```console runnable
$ psql -c "SELECT 'infinity'::date - 'infinity'::date"
ERROR:  cannot subtract infinite dates
```

## Precision

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30:45.123456'::timestamp, '2026-10-25 14:30:45.1234567'::timestamp, pg_column_size('2026-10-25 14:30:45.123456'::timestamp)"
2026-10-25 14:30:45.123456|2026-10-25 14:30:45.123457|8
```

Microseconds, and a seventh digit is rounded rather than refused. The precision can be declared, and then it rounds there instead:

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30:45.123456'::timestamp(3), '2026-10-25 14:30:45.9'::timestamp(0)"
2026-10-25 14:30:45.123|2026-10-25 14:30:46
```

Note the second one: `timestamp(0)` rounded 45.9 seconds up to 46, it did not truncate. Asking for more than six digits is a warning rather than an error:

```console runnable
$ psql -c "SELECT '2026-10-25'::timestamp(7)"
WARNING:  TIMESTAMP(7) precision reduced to maximum allowed, 6
LINE 1: SELECT '2026-10-25'::timestamp(7)
                             ^
      timestamp      
---------------------
 2026-10-25 00:00:00
(1 row)
```

A declared precision on a column saves nothing in storage, because the eight bytes are there either way. It is a rounding rule, and the useful case for it is a column that must agree with another system that keeps whole seconds.

## Pulling fields out

```console runnable
$ psql -tAc "SELECT extract(year FROM '2026-10-25'::date), extract(month FROM '2026-10-25'::date), extract(day FROM '2026-10-25'::date), extract(dow FROM '2026-10-25'::date), extract(isodow FROM '2026-10-25'::date), extract(doy FROM '2026-10-25'::date)"
2026|10|25|0|7|298
```

The twenty-fifth of October 2026 is a Sunday, and the two week-day fields say so differently: `dow` counts from Sunday as 0, and `isodow` counts from Monday as 1, so Sunday is 7. Mixing them up is a one-day error that survives testing on a Wednesday.

```console runnable
$ psql -tAc "SELECT extract(quarter FROM '2026-10-25'::date), extract(week FROM '2026-10-25'::date), extract(epoch FROM '2026-10-25'::date), extract(century FROM '2026-10-25'::date), pg_typeof(extract(year FROM '2026-10-25'::date))"
4|43|1792886400|21|numeric
```

`week` is the ISO week number, `epoch` is seconds since 1970, and the result type is `numeric`, which is exact and is what you want for a field that can have a fractional part like `seconds`. The older spelling returns a float:

```console runnable
$ psql -tAc "SELECT date_part('year', '2026-10-25'::date), pg_typeof(date_part('year', '2026-10-25'::date))"
2026|double precision
```

`date_part` is the function `extract` used to compile into, and it still returns `double precision`. Prefer `extract`, and expect to see `date_part` in code written before version 14.

The ISO week has a trap worth seeing once:

```console runnable
$ psql -tAc "SELECT to_char('2027-01-01'::date, 'YYYY-MM-DD'), to_char('2027-01-01'::date, 'IYYY-IW-ID'), extract(isoyear FROM '2027-01-01'::date), extract(week FROM '2027-01-01'::date)"
2027-01-01|2026-53-5|2026|53
```

The first of January 2027 is in ISO week 53 of ISO year 2026, because the ISO week year follows whole weeks rather than the calendar. A report grouped by `extract(year ...)` and a report grouped by `extract(isoyear ...)` will disagree about the first days of January, and both are right about the question they answer.

## Truncating and binning

```console runnable
$ psql -tAc "SELECT date_trunc('month', '2026-10-25 14:30:45'::timestamp), date_trunc('day', '2026-10-25 14:30:45'::timestamp), date_trunc('hour', '2026-10-25 14:30:45'::timestamp), date_trunc('week', '2026-10-25'::timestamp)"
2026-10-01 00:00:00|2026-10-25 00:00:00|2026-10-25 14:00:00|2026-10-19 00:00:00
```

`date_trunc` keeps the type and zeroes everything below the field named. The week truncates to Monday, which is the ISO rule again. Anything coarser works too:

```console runnable
$ psql -tAc "SELECT date_trunc('quarter', '2026-10-25'::timestamp), date_trunc('year', '2026-10-25'::timestamp), date_trunc('decade', '2026-10-25'::timestamp)"
2026-10-01 00:00:00|2026-01-01 00:00:00|2020-01-01 00:00:00
```

For a bucket that is not one of the named fields there is `date_bin`, which takes a width and a point to count from:

```console runnable
$ psql -tAc "SELECT date_bin('15 minutes', '2026-10-25 14:37:00'::timestamp, '2026-10-25 00:00:00'::timestamp), date_bin('1 hour', '2026-10-25 14:37:00'::timestamp, '2026-10-25 00:30:00'::timestamp)"
2026-10-25 14:30:00|2026-10-25 14:30:00
```

Fifteen-minute buckets from midnight put 14:37 in the 14:30 bucket; hour buckets counted from half past also put it at 14:30. That origin argument is the whole reason `date_bin` exists.

## Formatting, and parsing

```console runnable
$ psql -tAc "SELECT to_char('2026-10-25 14:30:45'::timestamp, 'YYYY-MM-DD HH24:MI:SS'), to_char('2026-10-25'::date, 'Day, DD Month YYYY'), to_char('2026-10-25'::date, 'FMDay, FMDD FMMonth YYYY')"
2026-10-25 14:30:45|Sunday   , 25 October   2026|Sunday, 25 October 2026
```

`HH24` is the twenty-four hour clock and `HH` or `HH12` is the twelve-hour one, which needs `AM` to be readable. The second column shows the default padding: `Day` and `Month` are blank padded to the width of the longest name, which is `Wednesday` and `September`. The `FM` prefix, for fill mode, turns the padding off for the field that follows it, and it has to be repeated on each one.

```console runnable
$ psql -tAc "SELECT to_char('2026-10-25 14:30'::timestamp, 'HH12:MI AM'), to_char('2026-10-25 14:30:45'::timestamp, 'IYYY-IW-ID'), to_char(25, '999')"
02:30 PM|2026-43-7|  25
```

Parsing is the other direction, and it is how to read a date whose format is not ISO without touching `DateStyle`:

```console runnable
$ psql -tAc "SELECT to_date('25/10/2026', 'DD/MM/YYYY'), to_timestamp('25-10-2026 14:30', 'DD-MM-YYYY HH24:MI'), pg_typeof(to_timestamp('25-10-2026', 'DD-MM-YYYY'))"
2026-10-25|2026-10-25 14:30:00+00|timestamp with time zone
```

Two things to notice. The format string says which field is which, so the result does not depend on any setting. And `to_timestamp` returns a `timestamptz`, not a `timestamp`, which surprises people who use it to load a column of local times; the next lesson explains what that costs. An impossible date is still an error:

```console runnable
$ psql -c "SELECT to_date('2026-02-31', 'YYYY-MM-DD')"
ERROR:  date/time field value out of range: "2026-02-31"
```

## The arithmetic, and what it returns

```console runnable
$ psql -tAc "SELECT '2026-10-25'::date = '2026-10-25 00:00:00'::timestamp, '2026-10-25'::date < '2026-10-25 00:00:01'::timestamp, pg_typeof('2026-10-25'::date + '1 day'::interval)"
t|t|timestamp without time zone
```

A `date` compared with a `timestamp` is promoted to midnight on that date, so a `WHERE created >= '2026-10-25'` over a timestamp column means from midnight, and `<= '2026-10-25'` means up to midnight and excludes the whole day. That is the single most common date bug in SQL, and [[filtering-in-depth]] met it from the other side. The fix is to write a half-open range: `>= '2026-10-25' AND < '2026-10-26'`.

The arithmetic changes type under you:

```console runnable
$ psql -tAc "SELECT '2026-10-26'::date - '2026-10-25'::date, pg_typeof('2026-10-26'::date - '2026-10-25'::date), '2026-10-26 12:00'::timestamp - '2026-10-25 06:00'::timestamp, pg_typeof('2026-10-26 12:00'::timestamp - '2026-10-25 06:00'::timestamp)"
1|integer|1 day 06:00:00|interval
```

Date minus date is a plain integer count of days. Timestamp minus timestamp is an `interval`. Adding a number to a date stays a date, and adding an interval makes it a timestamp:

```console runnable
$ psql -tAc "SELECT '2026-10-25'::date + 7, pg_typeof('2026-10-25'::date + 7), '2026-10-25'::date + '1 day'::interval, pg_typeof('2026-10-25'::date + '1 day'::interval)"
2026-11-01|date|2026-10-26 00:00:00|timestamp without time zone
```

Those last two are the same instant written in two types, and the difference matters when the result goes into a column or a comparison.

## Time on its own

```console runnable
$ psql -tAc "SELECT '14:30'::time, '14:30:45.5'::time, '14:30'::time + '2 hours'::interval, '23:30'::time + '2 hours'::interval, pg_typeof('23:30'::time + '2 hours'::interval)"
14:30:00|14:30:45.5|16:30:00|01:30:00|time without time zone
```

A `time` has no date, so adding two hours to half past eleven at night wraps round to half past one in the morning and loses the day. A `time` column is right for an opening hour or a scheduled daily job, and wrong for anything that happens on a particular day.

```console runnable
$ psql -tAc "SELECT '2026-10-25 14:30:45'::timestamp::date, '2026-10-25 14:30:45'::timestamp::time, '2026-10-25'::date::timestamp"
2026-10-25|14:30:45|2026-10-25 00:00:00
```

Casting a timestamp to either half keeps that half, and casting a date back up gives midnight.

## Two ranges, and whether they meet

```console runnable
$ psql -tAc "SELECT ('2026-10-25'::date, '2026-10-27'::date) OVERLAPS ('2026-10-26'::date, '2026-10-28'::date), ('2026-10-25'::date, '2026-10-26'::date) OVERLAPS ('2026-10-26'::date, '2026-10-28'::date)"
t|f
```

`OVERLAPS` takes two pairs and answers whether the periods they bound share any time. The second answer is the useful one: a period that ends where the next begins does not overlap it, because the periods are half open. That is the same rule as the half-open range above, and the lesson on arrays and ranges has a range type that enforces it in a column.

## Building a value from numbers

```console runnable
$ psql -tAc "SELECT make_date(2026,10,25), make_time(14,30,45.5), make_timestamp(2026,10,25,14,30,45)"
2026-10-25|14:30:45.5|2026-10-25 14:30:45
```

These are the way to build a value out of integers that came from somewhere else, instead of pasting a string together and hoping the parser agrees. The seconds argument is a `double precision`, which is why the fraction works.

## The clocks

```console runnable
$ psql -tAc "SELECT now() = transaction_timestamp(), clock_timestamp() >= transaction_timestamp(), pg_typeof(now()), pg_typeof(current_date), pg_typeof(current_time), pg_typeof(localtimestamp)"
t|t|timestamp with time zone|date|time with time zone|timestamp without time zone
```

`now()` is the time the transaction started, and it does not move while the transaction runs, which is what makes it the right clock for stamping rows: every row written by one transaction gets the same value. `transaction_timestamp()` is the same function under a clearer name, `statement_timestamp()` moves with each statement, and `clock_timestamp()` reads the real clock every time it is called. `current_timestamp` is `now()` in the standard's spelling; `localtimestamp` is the same instant as a `timestamp` with no zone, and `current_time` is a `timetz`, which is as useless here as everywhere else.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (d date); INSERT INTO t VALUES ('2026-10-25'); SELECT d, typeof(d) FROM t; SELECT date('2026-10-25','+7 days'), julianday('2026-10-25'), strftime('%Y-%W','2026-10-25'), date('2026-02-30');"
2026-10-25|text
2026-11-01|2461338.5|2026-42|2026-03-02
```

SQLite has no date or time type at all. The column holds the text it was given, and the date functions parse that text on every call, which is why they are built around ISO strings and a stack of modifiers like `+7 days`. Two things in that last line deserve attention: `julianday` returns a float, which is how SQLite does date arithmetic, and `date('2026-02-30')` silently returns the second of March. An impossible date is not an error there; it rolls over.

MySQL has the types and a stricter parser than it used to:

```console runnable
$ mysql learner -N -B -e "SELECT CAST('2026-10-25' AS date), CAST('2026-10-25 14:30:45' AS datetime), DATE_FORMAT('2026-10-25','%d/%m/%Y'), STR_TO_DATE('25/10/2026','%d/%m/%Y'), DAYOFWEEK('2026-10-25'), WEEKDAY('2026-10-25')"
2026-10-25	2026-10-25 14:30:45	25/10/2026	2026-10-25	1	6
```

`DATE_FORMAT` and `STR_TO_DATE` are `to_char` and `to_date` with a different pattern language, and the two weekday functions are the `dow` and `isodow` problem again: `DAYOFWEEK` counts from Sunday as 1 and `WEEKDAY` counts from Monday as 0. An impossible date is a null rather than an error:

```console runnable
$ mysql learner -N -B -e "SELECT CAST('2026-02-30' AS date), @@sql_mode LIKE '%NO_ZERO_DATE%'"
NULL	1
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS md; CREATE TABLE md (a date); INSERT INTO md VALUES ('0000-00-00')"
ERROR 1292 (22007) at line 1: Incorrect date value: '0000-00-00' for column 'a' at row 1
```

A cast gives null, and an insert into a column raises, because `sql_mode` includes `NO_ZERO_DATE` and `STRICT_TRANS_TABLES` by default now. On an older server, or one whose `sql_mode` has been loosened, that insert stores a date of all zeros, which is a value no other engine has and no client library knows what to do with.

```quiz
id: dates-which-datestyle
question: What does the session setting DateStyle decide?
options:
  - text: Both how an ambiguous input like 03/04/2026 is read and how a value is printed
    correct: true
  - Only how a value is printed
  - Only how an ambiguous input is read
  - How a value is stored on disk
explain: Which is why code whose meaning depends on it is broken code. Write ISO literals, and parse other formats explicitly with to_date.
```

```quiz
id: dates-half-open
question: Why is created_at <= '2026-10-25' the wrong way to include the whole of the twenty-fifth?
options:
  - text: The date is promoted to midnight, so the comparison includes only the first instant of the day
    correct: true
  - Because the comparison is on the date part only
  - Because a timestamp cannot be compared with a date
  - Because midnight belongs to the previous day
explain: The half-open form, >= the day and < the next day, is correct for every precision and needs no knowledge of how many microseconds a day has.
```

```quiz
id: dates-dow
question: "extract(dow FROM d) returns 0 and extract(isodow FROM d) returns 7. What day is it?"
options:
  - text: Sunday, counted from Sunday as 0 by the first and from Monday as 1 by the second
    correct: true
  - Monday
  - Saturday
  - The two fields contradict each other, so the value is invalid
explain: The same confusion exists in MySQL between DAYOFWEEK and WEEKDAY. It is a one-day error that passes every test that does not run on a weekend.
```

```quiz
id: dates-arithmetic-types
question: What are the types of date minus date, timestamp minus timestamp, and date plus interval?
options:
  - text: integer, interval and timestamp
    correct: true
  - interval, interval and date
  - integer, integer and date
  - interval, timestamp and timestamp
explain: Date minus date is a count of days as a plain integer. Adding a plain number to a date keeps it a date; adding an interval promotes it to a timestamp.
```

```mistakes
- **Writing 03/04/2026 anywhere.** It means two different days under two DateStyle settings. Write 2026-03-04.
- **Closing a date range with <=.** The date promotes to midnight. Use >= start AND < the day after the end.
- **Mixing dow and isodow.** One counts Sunday as 0, the other counts Sunday as 7.
- **Using date_part in new code.** It returns double precision; extract returns numeric and is the standard spelling.
- **Expecting to_timestamp to return a timestamp.** It returns a timestamptz, which is a different type with a different meaning.
- **Reading Day or Month from to_char without FM.** Both are blank padded to the longest name in the language.
- **Grouping a report by isoyear when the business means the calendar year, or the reverse.** They disagree about the first days of January.
- **Using a null for no end date.** The infinities are real values that compare correctly and need no special case.
```

## Practice

```task
id: dates-the-ambiguous-literal
title: The same nine characters, two days
goal: |
  The button below empties the working folder. No table is needed.

  Write three files, as bare lines:

  - `mdy.txt`: one line, the date that the string `03/04/2026` becomes under the server's default DateStyle.
  - `dmy.txt`: one line, the date the same string becomes after setting DateStyle to ISO with the day first, in the same psql session as the cast.
  - `thirteen.txt`: the first three lines of what the server says when the string `2026-13-01` is cast to a date, which includes the hint it offers.
folder: /home/learner/lab/data-types/datestyle
setup: |
  mkdir -p /home/learner/lab/data-types/datestyle
  rm -f /home/learner/lab/data-types/datestyle/*.txt
hints:
  - 'SET DateStyle takes a string with an output style and an input order, such as ISO, DMY, and it lasts for the session.'
  - 'Several statements can be given to one psql with several -c options, or in one -c separated by semicolons.'
  - 'The hint is on the fourth line of the error, and the first three are the message, the LINE and the caret.'
checks:
  - name: Month first makes it the fourth of March
    run: cd /home/learner/lab/data-types/datestyle && test -s mdy.txt && cat mdy.txt
    expect: "2026-03-04"
  - name: Day first makes it the third of April
    run: cd /home/learner/lab/data-types/datestyle && test -s dmy.txt && tail -1 dmy.txt
    expect: "2026-04-03"
  - name: A thirteenth month is out of range
    run: cd /home/learner/lab/data-types/datestyle && test -s thirteen.txt && head -1 thirteen.txt
    expect: 'ERROR:  date/time field value out of range: "2026-13-01"'
  - name: The error offers the setting as the likely cause
    run: cd /home/learner/lab/data-types/datestyle && grep -c 'Perhaps you need a different' thirteen.txt
    expect: "1"
solution: |
  cd ~/lab/data-types/datestyle
  psql -tAc "SELECT '03/04/2026'::date" > mdy.txt
  psql -tAc "SET DateStyle = 'ISO, DMY'; SELECT '03/04/2026'::date" > dmy.txt
  psql -c "SELECT '2026-13-01'::date" > thirteen.txt 2>&1
  cat mdy.txt dmy.txt thirteen.txt
```

```task
id: dates-the-fields-and-the-buckets
title: Fields out, buckets down
goal: |
  The button below empties a second folder. No table is needed. Every answer is about the single value `2026-10-25 14:37:45`, read as a timestamp.

  - `fields.txt`: one line, pipe separated: its year, its month, its day of the week counted from Sunday as zero, its day of the week counted from Monday as one, its ISO week number and its quarter, in that order.
  - `trunc.txt`: one line, pipe separated, the value truncated to the month, to the day and to the hour, in that order.
  - `bin.txt`: one line, the value put into fifteen minute buckets counted from midnight on the same day.
  - `iso.txt`: one line, pipe separated, the ISO year and the calendar year of the first of January 2027, in that order, to show that they differ.
folder: /home/learner/lab/data-types/fields
setup: |
  mkdir -p /home/learner/lab/data-types/fields
  rm -f /home/learner/lab/data-types/fields/*.txt
hints:
  - 'extract takes a field name and a FROM, and the week field is the ISO week.'
  - 'date_trunc takes the field name as a string and the value after it.'
  - 'date_bin takes a width, the value, and the point to count the buckets from.'
checks:
  - name: The six fields are the ones the calendar gives
    run: cd /home/learner/lab/data-types/fields && test -s fields.txt && cat fields.txt
    expect: "2026|10|0|7|43|4"
  - name: The three truncations zero everything below their field
    run: cd /home/learner/lab/data-types/fields && test -s trunc.txt && cat trunc.txt
    expect: "2026-10-01 00:00:00|2026-10-25 00:00:00|2026-10-25 14:00:00"
  - name: The quarter hour bucket is half past two
    run: cd /home/learner/lab/data-types/fields && test -s bin.txt && cat bin.txt
    expect: "2026-10-25 14:30:00"
  - name: The ISO year of the first of January 2027 is 2026
    run: cd /home/learner/lab/data-types/fields && test -s iso.txt && cat iso.txt
    expect: "2026|2027"
solution: |
  cd ~/lab/data-types/fields
  psql -tAc "SELECT extract(year FROM '2026-10-25 14:37:45'::timestamp), extract(month FROM '2026-10-25 14:37:45'::timestamp), extract(dow FROM '2026-10-25 14:37:45'::timestamp), extract(isodow FROM '2026-10-25 14:37:45'::timestamp), extract(week FROM '2026-10-25 14:37:45'::timestamp), extract(quarter FROM '2026-10-25 14:37:45'::timestamp)" > fields.txt
  psql -tAc "SELECT date_trunc('month', '2026-10-25 14:37:45'::timestamp), date_trunc('day', '2026-10-25 14:37:45'::timestamp), date_trunc('hour', '2026-10-25 14:37:45'::timestamp)" > trunc.txt
  psql -tAc "SELECT date_bin('15 minutes', '2026-10-25 14:37:45'::timestamp, '2026-10-25 00:00:00'::timestamp)" > bin.txt
  psql -tAc "SELECT extract(isoyear FROM '2027-01-01'::date), extract(year FROM '2027-01-01'::date)" > iso.txt
  cat fields.txt trunc.txt bin.txt iso.txt
```

```task
id: dates-the-range-that-misses-a-day
title: The range that drops a day, and the one that does not
goal: |
  The button below empties a third folder and creates `events (id int, at timestamp)` with four rows on the twenty-fifth of October 2026: one at midnight exactly, one at midday, one at one second before midnight, and one at midnight on the twenty-sixth.

  - `closed.txt`: one line, the number of rows matched by `at >= '2026-10-25' AND at <= '2026-10-25'`.
  - `wrong.txt`: one line, the number of rows matched by `at >= '2026-10-25' AND at <= '2026-10-26'`, which is one too many for a report about the twenty-fifth.
  - `halfopen.txt`: one line, the number of rows matched by the half-open range over the twenty-fifth.
  - `types.txt`: one line, pipe separated: the type of the twenty-sixth minus the twenty-fifth as dates, the type of the same subtraction as timestamps, and the type of a date plus an interval of one day.
folder: /home/learner/lab/data-types/ranges
setup: |
  mkdir -p /home/learner/lab/data-types/ranges
  rm -f /home/learner/lab/data-types/ranges/*.txt
  psql -q -c "DROP TABLE IF EXISTS events CASCADE" \
    -c "CREATE TABLE events (id int, at timestamp)" \
    -c "INSERT INTO events VALUES (1,'2026-10-25 00:00:00'),(2,'2026-10-25 12:00:00'),(3,'2026-10-25 23:59:59'),(4,'2026-10-26 00:00:00')"
hints:
  - 'A date compared with a timestamp is promoted to midnight on that date.'
  - 'The half-open form is greater than or equal to the start and strictly less than the day after.'
  - 'pg_typeof answers the type of any expression.'
checks:
  - name: A closed range on one date matches only midnight
    run: cd /home/learner/lab/data-types/ranges && test -s closed.txt && cat closed.txt
    expect: "1"
  - name: Closing on the next date takes a row that is not in the day
    run: cd /home/learner/lab/data-types/ranges && test -s wrong.txt && cat wrong.txt
    expect: "4"
  - name: The half-open range matches the three rows in the day
    run: cd /home/learner/lab/data-types/ranges && test -s halfopen.txt && cat halfopen.txt
    expect: "3"
  - name: The three arithmetic results have three different types
    run: cd /home/learner/lab/data-types/ranges && test -s types.txt && cat types.txt
    expect: "integer|interval|timestamp without time zone"
solution: |
  cd ~/lab/data-types/ranges
  psql -tAc "SELECT count(*) FROM events WHERE at >= '2026-10-25' AND at <= '2026-10-25'" > closed.txt
  psql -tAc "SELECT count(*) FROM events WHERE at >= '2026-10-25' AND at <= '2026-10-26'" > wrong.txt
  psql -tAc "SELECT count(*) FROM events WHERE at >= '2026-10-25' AND at < '2026-10-26'" > halfopen.txt
  psql -tAc "SELECT pg_typeof('2026-10-26'::date - '2026-10-25'::date), pg_typeof('2026-10-26'::timestamp - '2026-10-25'::timestamp), pg_typeof('2026-10-25'::date + '1 day'::interval)" > types.txt
  cat closed.txt wrong.txt halfopen.txt types.txt
```
