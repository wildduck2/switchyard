---
id: intervals-and-arithmetic
title: Intervals and arithmetic
summary: "Sixteen bytes holding three independent counts, a comparison that pretends a month is thirty days while addition knows better, the month arithmetic that clamps and cannot be undone, and the day that is twenty-five hours long."
minutes: 35
objectives:
  - Name the three fields an interval holds, and why they are kept apart
  - Write an interval in each of the input forms, and read each output style
  - Explain why one month equals thirty days in a comparison but not in a sum
  - Predict what adding a month to the end of a month does
  - Say when a day is not twenty-four hours, and which operand decides
  - Normalise an interval with the justify functions, and know what that costs
sources:
  - title: "PostgreSQL interval input and output"
    url: https://www.postgresql.org/docs/18/datatype-datetime.html#DATATYPE-INTERVAL-INPUT
  - title: "PostgreSQL date/time operators"
    url: https://www.postgresql.org/docs/18/functions-datetime.html
  - title: "PostgreSQL interval storage"
    url: https://www.postgresql.org/docs/18/datatype-datetime.html#DATATYPE-INTERVAL-OUTPUT
resources:
  - title: "PostgreSQL IntervalStyle"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html#GUC-INTERVALSTYLE
    kind: reference
    note: "The four output styles, including the ISO 8601 form that most other systems expect to be given."
---

## Three counts in sixteen bytes

```console runnable
$ psql -tAc "SELECT pg_column_size('1 day'::interval), pg_column_size('1 year 2 mons 3 days 04:05:06.789'::interval), '1 second'::interval + '1 microsecond'::interval"
16|16|00:00:01.000001
```

Always sixteen bytes, whatever is in it, because an interval is three numbers: a count of months, a count of days, and a count of microseconds. They are stored separately and they stay separate, because none of them can be converted to another without knowing which date you are counting from. A month is 28, 29, 30 or 31 days. A day is 23, 24 or 25 hours in a place that changes its clocks. Only the microseconds are fixed.

```console runnable
$ psql -tAc "SELECT '1 day'::interval, '1 month'::interval, '1-2'::interval, '1 2:03:04'::interval, '90 minutes'::interval"
1 day|1 mon|1 year 2 mons|1 day 02:03:04|01:30:00
```

Five input forms. The words are the usual way; `1-2` is the standard's year-month form; `1 2:03:04` is a day followed by a time; and ninety minutes is folded into the microsecond field as an hour and a half, because minutes and hours are both exact counts of microseconds. What is not folded is anything crossing the three fields:

```console runnable
$ psql -tAc "SELECT '1 day'::interval + '1 month'::interval, extract(days FROM '1 month 35 days'::interval), extract(months FROM '14 months'::interval)"
1 mon 1 day|35|2
```

Thirty-five days stays thirty-five days rather than becoming a month and five days, and fourteen months is stored as a year and two months, so the month field reads 2. The year is not a fourth field; it is twelve months.

## The comparison lies, and the arithmetic does not

```console runnable
$ psql -tAc "SELECT '1 month'::interval = '30 days'::interval, '1 day'::interval = '24 hours'::interval, '1 month'::interval > '29 days'::interval"
t|t|t
```

To compare two intervals the server has to turn them into one number, and to do that it assumes a month is thirty days and a day is twenty-four hours. So one month equals thirty days, exactly, as far as `=` is concerned. That is a convenient fiction and it is only used for comparing, sorting and indexing. Adding the same two values to a date gives two different answers:

```console runnable
$ psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval, '2026-01-31'::date + '30 days'::interval"
2026-02-28 00:00:00|2026-03-02 00:00:00
```

Two equal intervals, two different dates. Hold on to that: `a = b` does not imply `d + a = d + b` for intervals, which breaks an assumption that almost every other type in SQL satisfies.

```console runnable
$ psql -tAc "SELECT extract(epoch FROM '1 month'::interval), extract(epoch FROM '1 day'::interval), extract(epoch FROM '1 year'::interval)"
2592000.000000|86400.000000|31557600.000000
```

The epoch of an interval uses the same fiction, with a year of 365.25 days. It is the right answer for a rough duration in seconds and the wrong one for anything that has to agree with a calendar.

## Adding a month to the end of a month

```console runnable
$ psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval, '2026-02-28'::date + '1 month'::interval, '2026-01-31'::date + '2 months'::interval"
2026-02-28 00:00:00|2026-03-28 00:00:00|2026-03-31 00:00:00
```

Adding a month keeps the day of the month and clamps it to the length of the target month, so the thirty-first of January becomes the twenty-eighth of February. That is the behaviour everyone expects, and it has two consequences nobody expects. The first is that it is not associative:

```console runnable
$ psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval + '1 month'::interval, '2026-01-31'::date + '2 months'::interval"
2026-03-28 00:00:00|2026-03-31 00:00:00
```

A month and then another month is the twenty-eighth of March; two months in one go is the thirty-first. The clamp in February threw away the information that the day had been the last of the month, and the second addition had nothing to restore it from. A monthly billing date computed by repeated addition drifts away from the one computed by multiplication, and the two will disagree in production on the thirty-first of some month.

The second is that it cannot be undone:

```console runnable
$ psql -tAc "SELECT '2026-03-31'::date + '1 month'::interval - '1 month'::interval, '2026-03-31'::date"
2026-03-30 00:00:00|2026-03-31
```

Out by a day, from adding and then subtracting the same interval. If a query needs the same day of the month every month, compute it from the first of the month and the day number, or store the day number, and do not get there by adding.

## Normalising, when you want it

```console runnable
$ psql -tAc "SELECT justify_days('35 days'::interval), justify_hours('36 hours'::interval), justify_interval('25 hours'::interval), justify_interval('1 mon 30 days'::interval)"
1 mon 5 days|1 day 12:00:00|1 day 01:00:00|2 mons
```

`justify_days` promotes every thirty days to a month, `justify_hours` promotes every twenty-four hours to a day, and `justify_interval` does both and also tidies up a mixed sign:

```console runnable
$ psql -tAc "SELECT justify_interval('1 mon -1 hour'::interval), '1 mon'::interval + '-1 day'::interval"
29 days 23:00:00|1 mon -1 days
```

A month minus an hour becomes twenty-nine days and twenty-three hours, which is the thirty-day fiction again, applied on purpose. These functions are for display and for comparing with something that has already been normalised. Running them over data on the way in loses the distinction the three fields exist to keep.

## Multiplying, dividing and negating

```console runnable
$ psql -tAc "SELECT '1 day'::interval * 3, '1 day'::interval / 2, -'1 day'::interval, '1 month'::interval * 1.5"
3 days|12:00:00|-1 days|1 mon 15 days
```

Multiplication and division work on each field and then push any fraction down into the next one, which is why half a day is twelve hours and one and a half months is a month and fifteen days, using the thirty-day month once more. A negative interval is a legitimate value and subtracting is the same as adding its negation.

```console runnable
$ psql -tAc "SELECT make_interval(days => 3), make_interval(months => 1, hours => 2), interval '90' minute, interval '1.5 hours'"
3 days|1 mon 02:00:00|01:30:00|01:30:00
```

`make_interval` takes named arguments and is the way to build one from numbers that came from somewhere else, rather than assembling a string. The last two show the two ways of writing a bare number with a unit.

## age, and plain subtraction

```console runnable
$ psql -tAc "SELECT age('2026-10-25'::date, '2026-01-31'::date), '2026-10-25'::date - '2026-01-31'::date, '2026-10-25'::timestamp - '2026-01-31'::timestamp"
8 mons 25 days|267|267 days
```

Three answers to the same question, in three types. `age` walks the calendar and answers in months and days, which is what a person means by "how long ago"; date subtraction answers in whole days as an integer; timestamp subtraction answers in days and time as an interval, and it never produces a month field, because it does not know which months to use. For a duration, subtract. For a human-readable age, use `age`.

## The day that is not twenty-four hours

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-24 23:00+00'::timestamptz + '1 day'::interval, '2026-10-24 23:00+00'::timestamptz + '24 hours'::interval"
SET
2026-10-26 01:00:00+01|2026-10-26 00:00:00+01
```

The starting instant is one in the morning on the twenty-fifth of October in Paris, and summer time ended at three that morning. Adding one day moved the wall clock forward by a day, to one in the morning on the twenty-sixth, which is twenty-five hours later because an hour was repeated. Adding twenty-four hours moved the instant by exactly twenty-four hours, landing at midnight. The two answers differ by the hour the clocks gave back:

```console runnable
$ psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT ('2026-10-24 23:00+00'::timestamptz + '1 day'::interval) - ('2026-10-24 23:00+00'::timestamptz + '24 hours'::interval)"
SET
01:00:00
```

So the day field and the microsecond field are not interchangeable even for a single day, and which one you wrote decides the answer. The rule is readable once you know it: days and months are calendar units, applied to the wall clock in the session's zone; hours, minutes and seconds are physical units, applied to the instant. For a `timestamp` with no zone there is no difference, because there is no zone to have a rule.

## The output styles

```console runnable
$ psql -tAc "SHOW IntervalStyle; SET IntervalStyle = 'iso_8601'; SELECT '1 year 2 months 3 days 04:05:06'::interval; SET IntervalStyle = 'sql_standard'; SELECT '1 year 2 months 3 days 04:05:06'::interval; SET IntervalStyle = 'postgres_verbose'; SELECT '1 year 2 months 3 days 04:05:06'::interval"
postgres
SET
P1Y2M3DT4H5M6S
SET
+1-2 +3 +4:05:06
SET
@ 1 year 2 mons 3 days 4 hours 5 mins 6 secs
```

Four styles of the same value. `postgres` is the default, `iso_8601` is what other systems and most JSON consumers expect, `sql_standard` is the standard's two-part form, and `postgres_verbose` is what version 6 printed and is still useful for showing somebody what an interval contains. All four read all four back on input, so the setting changes only what you see.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT date('2026-01-31','+1 month'), date('2026-10-25','+1 day','-1 month'), julianday('2026-10-26')-julianday('2026-10-25');"
2026-03-03|2026-09-26|1.0
```

SQLite has no interval type. Durations are modifier strings applied one at a time, and the first answer shows what it does at the end of a month: the thirty-first of January plus a month is the thirty-first of February, which it then rolls over into the third of March. No clamping, no error, a date two days past the end of the month you asked for. Its arithmetic is otherwise julian day numbers, which is why the last column is a float.

MySQL clamps the way Postgres does:

```console runnable
$ mysql learner -N -B -e "SELECT '2026-01-31' + INTERVAL 1 MONTH, DATE_ADD('2026-01-31', INTERVAL 2 MONTH), TIMESTAMPDIFF(DAY,'2026-01-31','2026-10-25'), DATEDIFF('2026-10-25','2026-01-31')"
2026-02-28	2026-03-31	267	267
```

`INTERVAL 1 MONTH` is syntax rather than a value there, so an interval cannot be stored in a column or returned from a query; the duration types that come back from a subtraction are a `TIME`, which can hold more than twenty-four hours:

```console runnable
$ mysql learner -N -B -e "SELECT TIMEDIFF('2026-10-25 14:30:00','2026-10-24 06:00:00'), SEC_TO_TIME(3661)"
32:30:00	01:01:01
```

Thirty-two and a half hours in a `TIME` column, which is a different design from an interval and cannot express a month at all.

```quiz
id: interval-three-fields
question: Why does an interval keep months, days and microseconds in three separate fields?
options:
  - text: Because none of them can be converted to another without knowing the date being counted from
    correct: true
  - To save space, since most intervals use only one field
  - Because the SQL standard requires three fields
  - So that intervals can be compared without a cast
explain: A month is 28 to 31 days and a day can be 23, 24 or 25 hours in a zone that changes its clocks. Only the microsecond field is a fixed quantity.
```

```quiz
id: interval-equal-but-different
question: One month and thirty days compare equal. Why does adding them to the thirty-first of January give two different dates?
options:
  - text: Comparison converts both to a single number using a thirty-day month, while addition applies the month field to the calendar and the day field as days
    correct: true
  - Because the comparison is wrong and should be false
  - Because January has thirty-one days
  - Because one of the two values is normalised on input
explain: It means a = b does not imply d + a = d + b for intervals. The fiction exists so that intervals can be sorted and indexed at all.
```

```quiz
id: interval-not-associative
question: Why is a date plus one month plus one month not always the same as the date plus two months?
options:
  - text: The first addition clamps to the end of the shorter month and loses the original day of the month
    correct: true
  - Because the second month is applied to a different year
  - Because two months is thirty days times two
  - They are always the same; the difference is a display artefact
explain: The thirty-first of January plus a month is the twenty-eighth of February, and a month after that is the twenty-eighth of March. Two months in one step gives the thirty-first.
```

```quiz
id: interval-day-versus-hours
question: In a zone where summer time ends, what is the difference between adding one day and adding twenty-four hours to an instant just before the change?
options:
  - text: One day moves the wall clock by a day, which is twenty-five hours of real time, while twenty-four hours moves the instant by exactly that
    correct: true
  - Nothing; both move the instant by twenty-four hours
  - One day raises an error during the ambiguous hour
  - One day moves by twenty-three hours and twenty-four hours by twenty-four
explain: Days and months are calendar units applied to the wall clock. Hours, minutes and seconds are physical units applied to the instant. For a timestamp with no zone there is no difference.
```

```mistakes
- **Assuming equal intervals behave the same in arithmetic.** One month equals thirty days, and adding them gives different dates.
- **Computing a monthly schedule by repeated addition.** It drifts at the end of a month and never recovers. Compute from the first of the month.
- **Expecting to undo an addition by subtracting the same interval.** The clamp is not reversible.
- **Using extract(epoch) from an interval as an exact duration.** It assumes thirty-day months and 365.25-day years.
- **Running justify_interval over stored data.** It converts the fields into each other, which is the distinction the type exists to keep.
- **Writing 24 hours where a day is meant, or the reverse, in a zone with summer time.** They differ twice a year.
- **Expecting age to return a plain number of days.** It returns months and days; subtract if you want days.
- **Porting a SQLite date modifier.** The end of a month rolls over there rather than clamping.
```

## Practice

```task
id: interval-equal-but-not-the-same
title: Equal intervals, different dates
goal: |
  The button below empties the working folder. No table is needed.

  - `compare.txt`: one line, pipe separated: whether one month equals thirty days, whether one day equals twenty-four hours, and whether one month is greater than twenty-nine days.
  - `added.txt`: one line, pipe separated, the thirty-first of January 2026 plus one month and the same date plus thirty days.
  - `epochs.txt`: one line, pipe separated, the epoch of an interval of one month, of one day and of one year.
  - `fields.txt`: one line, pipe separated: an interval of one day plus an interval of one month, the days field of an interval of one month and thirty-five days, and the months field of an interval of fourteen months.
folder: /home/learner/lab/data-types/interval-compare
setup: |
  mkdir -p /home/learner/lab/data-types/interval-compare
  rm -f /home/learner/lab/data-types/interval-compare/*.txt
hints:
  - 'To compare two intervals the server turns both into one number, using a thirty-day month and a twenty-four hour day.'
  - 'Addition does not use that fiction; the month field goes to the calendar and the day field is counted in days.'
  - 'extract takes a field name and an interval, and the fields are not normalised into each other.'
checks:
  - name: All three comparisons are true
    run: cd /home/learner/lab/data-types/interval-compare && test -s compare.txt && cat compare.txt
    expect: "t|t|t"
  - name: The two equal intervals give two different dates
    run: cd /home/learner/lab/data-types/interval-compare && test -s added.txt && cat added.txt
    expect: "2026-02-28 00:00:00|2026-03-02 00:00:00"
  - name: The epochs use a thirty day month and a year of 365.25 days
    run: cd /home/learner/lab/data-types/interval-compare && test -s epochs.txt && cat epochs.txt
    expect: "2592000.000000|86400.000000|31557600.000000"
  - name: The three fields stay apart
    run: cd /home/learner/lab/data-types/interval-compare && test -s fields.txt && cat fields.txt
    expect: "1 mon 1 day|35|2"
solution: |
  cd ~/lab/data-types/interval-compare
  psql -tAc "SELECT '1 month'::interval = '30 days'::interval, '1 day'::interval = '24 hours'::interval, '1 month'::interval > '29 days'::interval" > compare.txt
  psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval, '2026-01-31'::date + '30 days'::interval" > added.txt
  psql -tAc "SELECT extract(epoch FROM '1 month'::interval), extract(epoch FROM '1 day'::interval), extract(epoch FROM '1 year'::interval)" > epochs.txt
  psql -tAc "SELECT '1 day'::interval + '1 month'::interval, extract(days FROM '1 month 35 days'::interval), extract(months FROM '14 months'::interval)" > fields.txt
  cat compare.txt added.txt epochs.txt fields.txt
```

```task
id: interval-the-month-that-does-not-come-back
title: The month that does not come back
goal: |
  The button below empties a second folder. No table is needed.

  - `clamp.txt`: one line, pipe separated, the thirty-first of January 2026 plus one month, and the twenty-eighth of February 2026 plus one month.
  - `assoc.txt`: one line, pipe separated, the thirty-first of January 2026 plus one month plus one month, and the same date plus two months, which are not the same day.
  - `undo.txt`: one line, the thirty-first of March 2026 plus one month and then minus one month, which is not where it started.
  - `justify.txt`: one line, pipe separated, thirty-five days with its days justified, thirty-six hours with its hours justified, and twenty-five hours fully justified.
folder: /home/learner/lab/data-types/interval-months
setup: |
  mkdir -p /home/learner/lab/data-types/interval-months
  rm -f /home/learner/lab/data-types/interval-months/*.txt
hints:
  - 'Adding a month keeps the day of the month and clamps it to the length of the target month.'
  - 'The clamp throws away the fact that the day had been the last of its month, so the next addition cannot restore it.'
  - 'There are three justify functions, one for days, one for hours, and one that does both.'
checks:
  - name: The addition clamps to the end of February
    run: cd /home/learner/lab/data-types/interval-months && test -s clamp.txt && cat clamp.txt
    expect: "2026-02-28 00:00:00|2026-03-28 00:00:00"
  - name: Two single months are not two months
    run: cd /home/learner/lab/data-types/interval-months && test -s assoc.txt && cat assoc.txt
    expect: "2026-03-28 00:00:00|2026-03-31 00:00:00"
  - name: Adding and subtracting a month loses a day
    run: cd /home/learner/lab/data-types/interval-months && test -s undo.txt && cat undo.txt
    expect: "2026-03-30 00:00:00"
  - name: The justify functions promote one field into the next
    run: cd /home/learner/lab/data-types/interval-months && test -s justify.txt && cat justify.txt
    expect: "1 mon 5 days|1 day 12:00:00|1 day 01:00:00"
solution: |
  cd ~/lab/data-types/interval-months
  psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval, '2026-02-28'::date + '1 month'::interval" > clamp.txt
  psql -tAc "SELECT '2026-01-31'::date + '1 month'::interval + '1 month'::interval, '2026-01-31'::date + '2 months'::interval" > assoc.txt
  psql -tAc "SELECT '2026-03-31'::date + '1 month'::interval - '1 month'::interval" > undo.txt
  psql -tAc "SELECT justify_days('35 days'::interval), justify_hours('36 hours'::interval), justify_interval('25 hours'::interval)" > justify.txt
  cat clamp.txt assoc.txt undo.txt justify.txt
```

```task
id: interval-the-twenty-five-hour-day
title: The day that is twenty-five hours long
goal: |
  The button below empties a third folder. No table is needed. European summer time ended at three in the morning on the twenty-fifth of October 2026.

  - `added.txt`: one line, pipe separated, in a session whose TimeZone is `Europe/Paris`, the instant `2026-10-24 23:00+00` plus one day and the same instant plus twenty-four hours. The file should end with that row.
  - `gap.txt`: one line, the difference between those two results, in the same kind of session. The file should end with that row.
  - `nozone.txt`: one line, pipe separated, the same two additions applied to the wall clock reading `2026-10-25 01:00` as a timestamp with no zone, which gives the same answer twice.
  - `age.txt`: one line, pipe separated: the age of the twenty-fifth of October 2026 against the thirty-first of January 2026, and the plain subtraction of those two dates.
folder: /home/learner/lab/data-types/interval-dst
setup: |
  mkdir -p /home/learner/lab/data-types/interval-dst
  rm -f /home/learner/lab/data-types/interval-dst/*.txt
hints:
  - 'Days and months are applied to the wall clock in the session zone; hours, minutes and seconds are applied to the instant.'
  - 'A timestamp with no zone has no rule to apply, so both additions move it by the same amount.'
  - 'age walks the calendar and answers in months and days; subtracting two dates answers in whole days.'
checks:
  - name: A day and twenty-four hours land an hour apart
    run: cd /home/learner/lab/data-types/interval-dst && test -s added.txt && tail -1 added.txt
    expect: "2026-10-26 01:00:00+01|2026-10-26 00:00:00+01"
  - name: The difference is the hour the clocks gave back
    run: cd /home/learner/lab/data-types/interval-dst && test -s gap.txt && tail -1 gap.txt
    expect: "01:00:00"
  - name: With no zone the two additions agree
    run: cd /home/learner/lab/data-types/interval-dst && test -s nozone.txt && cat nozone.txt
    expect: "2026-10-26 01:00:00|2026-10-26 01:00:00"
  - name: An age and a day count are different answers to the same question
    run: cd /home/learner/lab/data-types/interval-dst && test -s age.txt && cat age.txt
    expect: "8 mons 25 days|267"
solution: |
  cd ~/lab/data-types/interval-dst
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT '2026-10-24 23:00+00'::timestamptz + '1 day'::interval, '2026-10-24 23:00+00'::timestamptz + '24 hours'::interval" > added.txt
  psql -tAc "SET TimeZone = 'Europe/Paris'; SELECT ('2026-10-24 23:00+00'::timestamptz + '1 day'::interval) - ('2026-10-24 23:00+00'::timestamptz + '24 hours'::interval)" > gap.txt
  psql -tAc "SELECT '2026-10-25 01:00'::timestamp + '1 day'::interval, '2026-10-25 01:00'::timestamp + '24 hours'::interval" > nozone.txt
  psql -tAc "SELECT age('2026-10-25'::date, '2026-01-31'::date), '2026-10-25'::date - '2026-01-31'::date" > age.txt
  cat added.txt gap.txt nozone.txt age.txt
```
