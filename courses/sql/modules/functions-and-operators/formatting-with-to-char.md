---
id: formatting-with-to-char
title: "Formatting with to_char"
summary: "The formatting functions of chapter 9.8: the one to_char that takes four kinds of value and the three functions that read text back, a date and time template read pattern by pattern, the blank padding FM removes, the ISO week that needs the ISO year beside it, the letters a template swallows when the literal text is not quoted, the time zone patterns and the empty string one of them gives a plain timestamp, DateStyle that moves a cast but not a template, numbers with 9 and 0 and the signs, groups and overflow marks, an interval whose fields are each printed on their own, and the loose match to_date makes unless FX tightens it."
minutes: 25
objectives:
  - Name the four kinds of value to_char formats and the three functions that read text back
  - Build a date and time template out of the manual's patterns, and take the blank padding off with FM
  - Put the ISO week next to the ISO year, and say what the Gregorian year does to a week label in January
  - Quote literal text in a template, and recognise the letters a template reads as patterns
  - Format numbers with 9 and 0, the sign patterns, the group and decimal marks, and read the overflow mark
  - Format an interval, knowing each field is printed on its own and nothing carries
  - Read text back with to_date, to_timestamp and to_number, and tighten a loose match with FX
  - Say how SQLite's strftime and MySQL's DATE_FORMAT answer the same question differently
sources:
  - title: "PostgreSQL data type formatting functions"
    url: https://www.postgresql.org/docs/18/functions-formatting.html
  - title: "PostgreSQL date/time types"
    url: https://www.postgresql.org/docs/18/datatype-datetime.html
resources:
  - title: "SQLite date and time functions"
    url: https://www.sqlite.org/lang_datefunc.html
    kind: reference
    note: "strftime and its substitutions, and the date functions that normalise an impossible date."
  - title: "MySQL date and time functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/date-and-time-functions.html
    kind: reference
    note: "DATE_FORMAT and STR_TO_DATE with their own specifiers, and the NULL a failed parse returns."
---

A value and its printed form are two different things. A `timestamptz` is a point in time, and `2026-03-07 14:05:09+00` is one way of writing it; `1234.50` is a number, and `1,234.50` is one way of writing it. The chapter of the manual called data type formatting functions is about the second: one function, `to_char`, that turns a value into text under a template, and three that read text back under the same templates. The templates are their own small language, and nearly everything that surprises people about them is in this lesson.

## One function, and three that read

`to_char` is eight functions with one name, chosen the way [[type-conversion]] describes:

```console runnable
$ psql -c "\df to_char"
                                 List of functions
   Schema   |  Name   | Result data type |        Argument data types        | Type 
------------+---------+------------------+-----------------------------------+------
 pg_catalog | to_char | text             | bigint, text                      | func
 pg_catalog | to_char | text             | double precision, text            | func
 pg_catalog | to_char | text             | integer, text                     | func
 pg_catalog | to_char | text             | interval, text                    | func
 pg_catalog | to_char | text             | numeric, text                     | func
 pg_catalog | to_char | text             | real, text                        | func
 pg_catalog | to_char | text             | timestamp with time zone, text    | func
 pg_catalog | to_char | text             | timestamp without time zone, text | func
(8 rows)

```

Four kinds of value, then: the number types, the two timestamps, and `interval`. There is no `to_char(date, text)`, and none is needed, because a `date` goes to `timestamp` on its own; there is no `to_char(text, text)` either, which is why a formatting call on a bare literal cannot be resolved:

```console runnable
$ psql -tAc "SELECT to_char('2026-03-07', 'YYYY-MM-DD')"
ERROR:  function to_char(unknown, unknown) is not unique
LINE 1: SELECT to_char('2026-03-07', 'YYYY-MM-DD')
               ^
HINT:  Could not choose a best candidate function. You might need to add explicit type casts.
```

Six candidates can take an untyped literal and none is better than the rest, so the call needs a type: `to_char(date '2026-03-07', 'YYYY-MM-DD')`.

Reading text back is three functions, one per result type:

```console runnable
$ psql -c "\df to_date"
                          List of functions
   Schema   |  Name   | Result data type | Argument data types | Type 
------------+---------+------------------+---------------------+------
 pg_catalog | to_date | date             | text, text          | func
(1 row)

```

```console runnable
$ psql -c "\df to_timestamp"
                                 List of functions
   Schema   |     Name     |     Result data type     | Argument data types | Type 
------------+--------------+--------------------------+---------------------+------
 pg_catalog | to_timestamp | timestamp with time zone | double precision    | func
 pg_catalog | to_timestamp | timestamp with time zone | text, text          | func
(2 rows)

```

`to_date` gives a `date`, `to_number` gives a `numeric`, and `to_timestamp` gives a `timestamptz` — never a plain `timestamp`, whichever template it was given. `to_timestamp` has a second form that takes a number and reads it as a Unix epoch, which has nothing to do with templates and is the easiest way into a timestamp from a log file full of seconds.

## A template is read pattern by pattern

```console runnable
$ psql -tAc "SELECT to_char(timestamp '2026-03-07 14:05:09', 'YYYY-MM-DD HH24:MI:SS')"
2026-03-07 14:05:09
```

Every group of letters the manual lists is a pattern, and everything else in the template is copied through. `YYYY` is the year, `MM` the month number, `DD` the day of the month, `HH24` the hour on a 24-hour clock, `MI` the minutes and `SS` the seconds. The one to watch is the hour: `HH` is not the 24-hour clock, it is `HH12`, and the clock half comes from `AM` or `PM`, either of which prints whichever is right:

```console runnable
$ psql -tAc "SELECT to_char(timestamp '2026-03-07 14:05:09', 'HH:MI:SS AM'), to_char(timestamp '2026-03-07 02:05:09', 'HH12:MI am')"
02:05:09 PM|02:05 am
```

`MI` is minutes and `MM` is months, so an afternoon printed with `HH24:MM` says the month twice and the minutes never.

Names come in four spellings, and two of them are padded:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'Mon'), to_char(date '2026-03-07', 'Month'), to_char(date '2026-03-07', 'Dy'), to_char(date '2026-03-07', 'Day')"
Mar|March    |Sat|Saturday 
```

`Mon` and `Dy` are the three-letter abbreviations. `Month` and `Day` are the full names, blank-padded to nine characters, which is the width of `September` and `Wednesday`, so a column of them lines up. The case of the pattern sets the case of the output: `MONTH` shouts, `month` whispers, `Month` is capitalised.

The padding is real, and `FM` — fill mode — is what removes it. It applies to the one pattern that follows it, not to the rest of the template:

```console runnable
$ psql -tAc "SELECT length(to_char(date '2026-03-07', 'Day')), length(to_char(date '2026-03-07', 'FMDay')), to_char(date '2026-03-07', 'FMDay, FMDDth FMMonth YYYY')"
9|8|Saturday, 7th March 2026
```

Three `FM`s for three patterns. Without them the same template gives `Saturday , 07th March     2026`, which is why `FM` appears in nearly every human-readable date template:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'FMMonth FMDD, YYYY'), to_char(date '2026-03-07', 'Mon DD, YYYY')"
March 7, 2026|Mar 07, 2026
```

## Days, weeks, and the year that belongs with a week

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'DDD'), to_char(date '2026-03-07', 'D'), to_char(date '2026-03-07', 'ID'), to_char(date '2026-03-07', 'W'), to_char(date '2026-03-07', 'WW'), to_char(date '2026-03-07', 'IW')"
066|7|6|1|10|10
```

`DDD` is the day of the year, 1 to 366. `D` is the day of the week counted from Sunday as 1, so a Saturday is 7; `ID` is the ISO day of the week counted from Monday as 1, so the same Saturday is 6. `W` is the week of the month, 1 to 5, counted in blocks of seven days from the first of the month and almost never what anyone wants. `WW` is the week of the year counted the same way, in blocks of seven days from the first of January. `IW` is the ISO week, the one a calendar agrees with, where a week runs Monday to Sunday and week 1 is the week holding the first Thursday.

The ISO week has its own year, and it has to be used with it. A week label built from `YYYY` is right for most of the year and wrong at the ends of it:

```console runnable
$ psql -tAc "SELECT to_char(date '2027-01-01', 'YYYY-\"W\"IW'), to_char(date '2027-01-01', 'IYYY-\"W\"IW'), to_char(date '2027-01-01', 'DDD ID D')"
2027-W53|2026-W53|001 5 6
```

The first of January 2027 is a Friday, and the ISO week holding it is the last week of 2026, week 53. `YYYY` says 2027 because the date is in 2027, giving the label `2027-W53` for a week that belongs to 2026 — and 2027 has no week 53 of its own, so the label names a week that does not exist. `IYYY` says 2026, and `IYYY-"W"IW` is the only correct way to write an ISO week label. The same pairing rule holds for `IYY`, `IY` and `I`, the one-, two- and three-digit ISO years, and for `IDDD`, the day of the ISO year.

The rest of the calendar patterns are less used but worth knowing by sight:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'Q'), to_char(date '2026-03-07', 'RM'), to_char(date '2026-03-07', 'J'), to_char(date '2026-03-07', 'CC'), to_char(date '2026-03-07', 'Y,YYY')"
1|III |2461107|21|2,026
```

`Q` is the quarter, `RM` the month in upper-case Roman numerals, blank-padded to four characters, `J` the Julian day, which is a day count that makes date arithmetic in other software easy, `CC` the century, and `Y,YYY` the year with a comma in it, which exists because somebody's report wanted it.

## Literal text, and the letters that are not literal

Text that is not a pattern goes straight through, which tempts people to write a template as a sentence. It does not survive:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'Week WW of YYYY')"
1eek 10 +00 2026
```

The `W` of `Week` was read as the week of the month, which is 1, and `of` was read as `OF`, the time zone offset, which is `+00`. The fix is to quote the literal text with double quotes inside the template:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', '\"Week\" WW \"of\" YYYY')"
Week 10 of 2026
```

The backslashes are the shell's, not SQL's: a template's double quotes have to survive the double-quoted argument they are typed inside, and without the backslashes the shell removes them and the words go back to being patterns. Inside a file, a function or a client that sends SQL itself, the template is written `'"Week" WW "of" YYYY'` with nothing escaped.

Anything between double quotes is copied out as it is, patterns and all, which is also how an ISO 8601 `T` gets into the middle of a timestamp:

```console runnable
$ psql -tAc "SELECT to_char(timestamptz '2026-03-07 14:05:09+00', 'YYYY-MM-DD\"T\"HH24:MI:SSOF')"
2026-03-07T14:05:09+00
```

The suffix patterns are the other thing to have seen once. `TH` and `th` add an English ordinal suffix, in the case of the pattern:

```console runnable
$ psql -tAc "SELECT to_char(date '2026-03-07', 'DDth \"of\" Month'), to_char(date '2026-03-07', 'ddth'), to_char(date '2026-03-07', 'DDTH')"
07th of March    |07th|07TH
```

The suffix follows the number's own value, so a 1 gets `st`, a 2 `nd` and a 3 `rd`.

## Time zones, and fractions of a second

The zone patterns read the session's `TimeZone`, because that is what a `timestamptz` is displayed in:

```console runnable
$ psql -tAc "SELECT to_char(timestamptz '2026-03-07 14:05:09+00', 'YYYY-MM-DD HH24:MI:SS TZ OF')"
2026-03-07 14:05:09 UTC +00
```

```console runnable
$ psql -tAc "SET TIME ZONE 'Europe/Athens'; SELECT to_char(timestamptz '2026-03-07 14:05:09+00', 'HH24:MI TZ OF TZH:TZM')"
SET
16:05 EET +02 +02:00
```

`TZ` is the abbreviation, `OF` the offset from UTC in the shortest form that is exact, and `TZH` and `TZM` its hours and minutes separately. The instant did not move; only the zone the session prints it in did. A plain `timestamp` has no zone to print, and the patterns do not raise an error about it — `TZ` quietly gives an empty string and `OF` gives the offset of UTC:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(timestamp '2026-03-07 14:05:09', 'TZ')), quote_literal(to_char(timestamp '2026-03-07 14:05:09', 'OF'))"
''|'+00'
```

That is a trap for a report that formats whatever column it is handed: the zone in the output is not evidence that the value had one. Which of the two timestamp types a column should be is [[data-types]]'s question.

Fractions of a second have five spellings, and `SSSS` is not one of them:

```console runnable
$ psql -tAc "SELECT to_char(timestamp '2026-03-07 14:05:09.123456', 'MS US FF1 FF3 FF6 SSSS')"
123 123456 1 123 123456 50709
```

`MS` is milliseconds and `US` microseconds, both as whole numbers of their own unit. `FF1` to `FF6` are the fractional seconds to that many digits, which is the spelling the SQL standard uses and the one to prefer. `SSSS` is the seconds past midnight: 14:05:09 is 50709 seconds into the day.

## A cast moves with DateStyle, a template does not

A timestamp cast to text is written the way the session's `DateStyle` says, and that setting can be changed by a client, a database or a role:

```console runnable
$ psql -tAc "SET DateStyle TO 'German'; SELECT date '2026-03-07'::text, to_char(date '2026-03-07', 'YYYY-MM-DD')"
SET
07.03.2026|2026-03-07
```

The cast moved and the template did not. That is the whole argument for `to_char` in anything another program reads: a file, an export, a log line, a key. `DateStyle` and the locale settings around it belong to [[localization]]; what matters here is that a template is the only way to pin a format down.

## Numbers

The number templates are a width as much as a format. `9` is a digit position that is left blank when the number has no digit there, `0` is one that is filled with a zero, and there is always one extra column at the front for the sign:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(1234.567, '9999.99')), quote_literal(to_char(1234.567, '0000.00')), quote_literal(to_char(1234.567, 'FM9999.99'))"
' 1234.57'|' 1234.57'|'1234.57'
```

The value was rounded to the two decimal places the template asked for, and the leading space is the sign column, empty because the number is positive. `FM` removes padding here too. The difference between `9` and `0` only shows when the number is narrower than the template:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(-1234.567, '9999.99')), quote_literal(to_char(7, '9999')), quote_literal(to_char(7, '0999'))"
'-1234.57'|'    7'|' 0007'
```

`0999` is how an identifier gets a fixed width: `to_char(id, 'FM000000')` is a six-digit number with no spaces around it.

The group and decimal marks come in two flavours. A literal `,` and `.` are always a comma and a dot; `G` and `D` are whatever the locale says, and `L` is its currency symbol:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(12345678.9, '999G999G999D99')), quote_literal(to_char(0.25, '90D999')), quote_literal(to_char(1234, 'L9,999'))"
'  12,345,678.90'|'  0.250'|'  1,234'
```

```console runnable
$ psql -tAc "SELECT name, setting FROM pg_settings WHERE name IN ('DateStyle','lc_monetary','lc_numeric','lc_time') ORDER BY name"
DateStyle|ISO, MDY
lc_monetary|C.UTF-8
lc_numeric|C.UTF-8
lc_time|C.UTF-8
```

This machine runs in the C locale, where `G` is a comma and `D` is a dot, so the two flavours look the same here; under a German locale they swap and a template written with `G` and `D` follows, while one written with `,` and `.` does not. `L` printed nothing because the C locale has no currency symbol. Note the `90D999` above: a `0` before the `D` is what gets a leading zero in front of the decimal mark, since `9D999` gives `.250`.

The sign has five spellings of its own:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(-42, '9999MI')), quote_literal(to_char(42, '9999MI')), quote_literal(to_char(-42, '9999PR')), quote_literal(to_char(42, 'S9999')), quote_literal(to_char(-42, 'SG9999'))"
'  42-'|'  42 '|'  <42>'|'  +42'|'-  42'
```

`MI` is a trailing minus, and a space where a positive number would have had one. `PR` wraps a negative number in angle brackets, which is the accounting convention. `S` is a sign glued to the number, `SG` one that keeps its own column, and `PL` is a plus for positives only. Nothing here prints a plus by default: the sign column is blank for a positive number.

Three patterns do something other than place a digit:

```console runnable
$ psql -tAc "SELECT to_char(2026, 'RN'), to_char(1234, '9999V99'), to_char(1234.5678, '9.99EEEE')"
         MMXXVI| 123400| 1.23e+03
```

`RN` is Roman numerals, right-aligned in fifteen characters, and `FMRN` trims that to `MMXXVI`. `V` multiplies by ten to the power of the digits after it, here moving the decimal point two places, so `1234` prints as `123400`; there is no decimal mark in a template with a `V`. `EEEE` is scientific notation, and it has to be the last thing in the template:

```console runnable
$ psql -tAc "SELECT to_char(1234, '9EEEE9')"
ERROR:  "EEEE" must be the last pattern used
```

A number too wide for its template does not grow the output and does not raise an error. It fills the field with hashes, which is also what `RN` does outside the range it can write, 1 to 3999:

```console runnable
$ psql -tAc "SELECT quote_literal(to_char(1234.5, '999')), quote_literal(to_char(1234.5, '9999')), quote_literal(to_char(0.5, '9D9')), to_char(4000, 'RN')"
' ###'|' 1235'|'  .5'|###############
```

Rounding is half away from zero, the way `numeric` rounds, so `2.5` becomes 3 and `3.5` becomes 4. A `###` in a report means the template was too narrow, not that the data was bad.

## An interval prints its fields, one by one

An interval is three independent counts — months, days and microseconds — and `to_char` prints each field as it stands. Nothing is carried from one into another:

```console runnable
$ psql -tAc "SELECT to_char(interval '36:05:09', 'HH24:MI:SS'), to_char(interval '36:05:09', 'SSSS'), to_char(interval '1 year 2 months 3 days', 'YYYY MM DD')"
36:05:09|129909|0001 02 03
```

`HH24` printed 36, an hour of the day no clock has, because the interval holds 36 hours and the pattern asks for its hours. `SSSS` gave the whole thing in seconds. The year-and-month interval printed its own numbers under `YYYY` and `MM`, which read as a date in the year 1 and are nothing of the kind.

To get days and hours out of an interval of hours, normalise it first:

```console runnable
$ psql -tAc "SELECT to_char(justify_hours(interval '36:05:09'), 'DD HH24:MI:SS'), to_char(interval '1 day', 'HH24'), to_char(interval '100 days', 'DDD')"
01 12:05:09|00|100
```

`justify_hours` moves whole 24-hour runs into the day field; without it, `DD` on an interval of 36 hours is 0, because the interval's day field is 0. The last two show the other side of the same rule: an interval of one day has no hours, and an interval of a hundred days prints 100 under `DDD` rather than a day-of-year.

## A report line

Put together, a template is how a query produces something a person reads. Three invoices to format:

```console runnable
$ psql -c "CREATE TABLE invoices (id int PRIMARY KEY, issued timestamptz, amount numeric(10,2))" -c "INSERT INTO invoices VALUES (1, '2026-03-07 14:05:09+00', 1234.5), (2, '2026-03-09 09:00:00+00', 98.4), (3, '2026-12-31 23:59:00+00', 1000000)"
CREATE TABLE
INSERT 0 3
```

```console runnable
$ psql -c "SELECT id, to_char(issued, 'Dy DD Mon YYYY HH24:MI') AS issued, to_char(amount, 'L999G999G999D99') AS amount FROM invoices ORDER BY id"
 id |        issued         |      amount      
----+-----------------------+------------------
  1 | Sat 07 Mar 2026 14:05 |         1,234.50
  2 | Mon 09 Mar 2026 09:00 |            98.40
  3 | Thu 31 Dec 2026 23:59 |     1,000,000.00
(3 rows)

```

And a template is a perfectly good thing to group by, as long as it is one that sorts the way it reads:

```console runnable
$ psql -c "SELECT to_char(issued, 'YYYY-\"W\"IW') AS week, count(*), to_char(sum(amount), 'FM999G999G999D00') AS total FROM invoices GROUP BY 1 ORDER BY 1"
   week   | count |    total     
----------+-------+--------------
 2026-W10 |     1 | 1,234.50
 2026-W11 |     1 | 98.40
 2026-W53 |     1 | 1,000,000.00
(3 rows)

```

`YYYY-MM`, `YYYY-MM-DD` and `IYYY-"W"IW` all sort as text in the order they mean. `FMMonth YYYY` does not, and a report grouped by it comes out in alphabetical order, with April first.

## Reading text back

The same templates, read the other way:

```console runnable
$ psql -tAc "SELECT to_date('07/03/2026', 'DD/MM/YYYY'), to_timestamp('07/03/2026 14:05', 'DD/MM/YYYY HH24:MI'), to_number('1,234.50', '999,999.99')"
2026-03-07|2026-03-07 14:05:00+00|1234.50
```

The match is loose by design. Separators in the template match whatever separators the input has, runs of whitespace are skipped, a field the template mentions and the input does not gets a default, and anything after the last pattern is ignored:

```console runnable
$ psql -tAc "SELECT to_date('7 3 2026', 'DD/MM/YYYY'), to_date('2026-03', 'YYYY-MM-DD'), to_date('2026-03-07 and more', 'YYYY-MM-DD')"
2026-03-07|2026-03-01|2026-03-07
```

That is helpful when a column holds dates written three ways, and dangerous when the loose match hides a column that is not what you think it is. `FX` — fixed format — turns the skipping off, so the input has to line up with the template exactly:

```console runnable
$ psql -tAc "SELECT to_timestamp('2026    MAR', 'YYYY MON')"
2026-03-01 00:00:00+00
```

```console runnable
$ psql -tAc "SELECT to_timestamp('2026    MAR', 'FXYYYY MON')"
ERROR:  invalid value "" for "MON"
DETAIL:  The given value did not match any of the allowed values for this field.
```

With `FX` the single space in the template matched one of the four in the input, and `MON` was then asked to read a space. Use `FX` whenever the input is machine-written and a surprise should be an error.

Two things are errors with or without `FX`. A value outside its field's range:

```console runnable
$ psql -tAc "SELECT to_date('2026-02-30', 'YYYY-MM-DD')"
ERROR:  date/time field value out of range: "2026-02-30"
```

And a template that mixes the ISO week calendar with the Gregorian one:

```console runnable
$ psql -tAc "SELECT to_date('2026 03 07', 'IYYY MM DD')"
ERROR:  invalid combination of date conventions
HINT:  Do not mix Gregorian and ISO week date conventions in a formatting template.
```

A two-digit year is read against the current century, with the usual pivot:

```console runnable
$ psql -tAc "SELECT to_date('26-03-07', 'YY-MM-DD'), to_date('69-03-07', 'YY-MM-DD'), to_date('70-03-07', 'YY-MM-DD')"
2026-03-07|2069-03-07|1970-03-07
```

Values 0 to 69 land in the 2000s and 70 to 99 in the 1900s. A four-digit year in the data is worth the two extra characters.

`to_timestamp` with a number reads a Unix epoch, which is where a log file's seconds come in, and the result is a `timestamptz` either way:

```console runnable
$ psql -tAc "SELECT to_timestamp(1792000000), to_timestamp(0), pg_typeof(to_timestamp('2026-03-07', 'YYYY-MM-DD'))"
2026-10-14 17:46:40+00|1970-01-01 00:00:00+00|timestamp with time zone
```

`to_number` is as forgiving as its siblings, and its sign patterns do not all survive the round trip:

```console runnable
$ psql -tAc "SELECT to_number('1234-', '9999MI'), to_number('(1234.50)', '999999.99PR'), to_number('42%', '99')"
-1234|1234.50|42
```

`MI` read the trailing minus and gave a negative number; `PR` consumed the brackets and gave a positive one, so a column written with `PR` has to be read some other way. The `%` was simply ignored, as anything after the last pattern is. A template narrower than the number it is reading is an error rather than a silent cut:

```console runnable
$ psql -tAc "SELECT to_number('1234,50', '999D99')"
ERROR:  numeric field overflow
DETAIL:  A field with precision 3, scale 0 must round to an absolute value less than 10^3.
```

`D` is a dot in this locale, so `1234,50` was read as 1234 against three digit positions.

## The other two engines

SQLite has `strftime`, which takes C-library substitutions rather than patterns, and `printf` for numbers:

```console runnable
$ sqlite3 ":memory:" "SELECT strftime('%Y-%m-%d %H:%M:%S', '2026-03-07 14:05:09'), strftime('%j %W %w %s', '2026-03-07'), printf('%.2f|%06d', 1234.567, 42)"
2026-03-07 14:05:09|066 09 6 1772841600|1234.57|000042
```

`%j` is the day of the year as `DDD` is. `%W` is 09 where PostgreSQL's `WW` is 10, because SQLite counts weeks from the first Monday; `%w` is the day of the week from Sunday as 0, one less than `D`. `%s` is the epoch. There is no thousands separator in `printf`, and no locale behind it.

SQLite's date functions normalise rather than refuse, and a string that is not a date gives a null:

```console runnable
$ sqlite3 ":memory:" "SELECT strftime('%d/%m/%Y', '2026-02-30'), date('2026-02-30'), strftime('%Y', 'not a date')"
02/03/2026|2026-03-02|
```

The thirtieth of February became the second of March. PostgreSQL raises `date/time field value out of range` for the same input, and which behaviour you want is a decision to make on the way in, not on the way out.

MySQL's formatter is `DATE_FORMAT`, with its own specifiers, and `FORMAT` for numbers:

```console runnable
$ mysql learner -N -B -e "SELECT DATE_FORMAT('2026-03-07 14:05:09', '%Y-%m-%d %H:%i:%s'), DATE_FORMAT('2026-03-07', '%M %b %W %a %j %U %u'), FORMAT(1234567.891, 2)"
2026-03-07 14:05:09	March Mar Saturday Sat 066 09 10	1,234,567.89
```

`%i` is the minutes, where PostgreSQL writes `MI` and SQLite `%M`. `%M` and `%W` are the full month and day names, `%b` and `%a` the abbreviations, `%U` the week counted from Sunday and `%u` from Monday — and `%v` is the ISO week, which is the one to pair with `%x`, MySQL's ISO year. `FORMAT` groups and rounds in one call, with a locale as an optional third argument.

Reading back is `STR_TO_DATE`, and it answers a failure with a null and a warning rather than an error:

```console runnable
$ mysql learner -N -B -e "SELECT STR_TO_DATE('07/03/2026', '%d/%m/%Y'), STR_TO_DATE('2026-02-30', '%Y-%m-%d'), STR_TO_DATE('7 3 2026', '%d/%m/%Y')"
2026-03-07	NULL	NULL
```

The impossible date is a null, and so is the input whose separators do not match — MySQL is stricter about separators than PostgreSQL without `FX`, and looser about nothing. A null from a parse is easy to miss in a load that inserts whatever it gets.

```quiz
id: fn-tochar-hh
question: What does to_char(timestamp '2026-03-07 14:05:09', 'HH:MM') return?
options:
  - text: "02:03, because HH is the 12-hour clock and MM is the month"
    correct: true
  - "14:05, because HH is the 24-hour clock and MM the minutes"
  - "02:05, because HH is the 12-hour clock and MM the minutes"
  - An error, because HH and MM cannot appear in the same template
explain: HH is HH12, so two in the afternoon prints as 02, and MM is the month number, which is 03 in March. The minutes are MI. A template of HH24:MI gives 14:05.
```

```quiz
id: fn-tochar-isoweek
question: Why is to_char(date '2027-01-01', 'YYYY-"W"IW') wrong?
options:
  - text: "IW is the ISO week, which belongs to the ISO year IYYY; the date is in ISO week 53 of 2026 and YYYY says 2027"
    correct: true
  - "IW needs FM, because it is blank-padded"
  - "The double quotes are not allowed in a template"
  - "IW counts from the first of January, so it is 01 here"
explain: The first of January 2027 is a Friday, inside the ISO week that started on Monday 28 December 2026. IYYY gives 2026, so the label reads 2026-W53. A Gregorian year with an ISO week produces labels for weeks that do not exist.
```

```quiz
id: fn-tochar-literal
question: What does to_char(date '2026-03-07', 'Week WW of YYYY') return?
options:
  - text: "1eek 10 +00 2026, because the W and the of are read as patterns"
    correct: true
  - "Week 10 of 2026, because only known patterns are substituted"
  - An error, because Week is not a pattern
  - "Week 10 UTC 2026, because of becomes the time zone name"
explain: W is the week of the month, which is 1, and OF is the time zone offset, which is +00. Literal text goes in double quotes inside the template, so the right template is quoted Week, then WW, then quoted of, then YYYY.
```

```quiz
id: fn-tochar-nines
question: What is to_char(7, '0999')?
options:
  - text: "A space, then 0007, because the leading column is for the sign and 0 fills a position the number does not reach"
    correct: true
  - "0007 with no space, because 0 fills every position"
  - "   7, because 0 and 9 behave the same way"
  - An error, because the number has fewer digits than the template
explain: Every number template has one leading column for the sign, blank for a positive value. A 9 leaves an unreached position blank and a 0 fills it with a zero. FM0999 removes the sign column, giving 0007.
```

```quiz
id: fn-tochar-interval
question: What does to_char(interval '36:05:09', 'DD HH24:MI:SS') return?
options:
  - text: "00 36:05:09, because an interval's fields are printed as they stand and nothing is carried"
    correct: true
  - "01 12:05:09, because 36 hours is a day and a half"
  - "36 00:05:09, because DD takes the hours"
  - An error, because DD is not valid for an interval
explain: The interval holds 36 hours and no days, so DD prints 00 and HH24 prints 36. justify_hours moves whole days out of the hours first, and then the same template gives 01 12:05:09.
```

```quiz
id: fn-tochar-fx
question: to_date('7 3 2026', 'DD/MM/YYYY') returns 2026-03-07. Why?
options:
  - text: "The match is loose: a separator in the template matches whatever separator the input has"
    correct: true
  - "The slashes are optional in every template"
  - "to_date falls back to the DateStyle setting when the template does not match"
  - "It does not; the call is an error without FX"
explain: Without FX, separators match each other, runs of whitespace are skipped, missing fields take a default and trailing text is ignored. FX makes the input line up with the template, and the same call under FXDD/MM/YYYY still succeeds here, while to_timestamp of four spaces under FXYYYY MON does not.
```

```quiz
id: fn-tochar-overflow
question: What does to_char(1234.5, '999') return?
options:
  - text: "A space and three hashes, because the value does not fit the template"
    correct: true
  - "1235, because the template only sets the decimals"
  - "123, because the extra digit is cut"
  - A null, because the value cannot be formatted
explain: A number wider than its template fills the field with hashes rather than growing it or raising an error, and RN does the same outside 1 to 3999. A column of hashes in a report means the template is too narrow.
```

```mistakes
- **Writing HH for the 24-hour clock.** HH is HH12; the pattern is HH24, and the minutes are MI, not MM.
- **Building a week label with YYYY and IW.** The ISO week belongs to IYYY; in January the pair names a week that does not exist.
- **Writing literal words into a template unquoted.** W, D, of and others are patterns; put the words in double quotes.
- **Forgetting FM in front of Month and Day.** Both are blank-padded to nine characters, and so is RM to four.
- **Reading a zone out of a plain timestamp.** TZ gives an empty string and OF gives +00, neither of which means the value had a zone.
- **Expecting an interval's fields to carry.** HH24 on 36 hours is 36 and DD is 00; call justify_hours first.
- **Trusting a loose parse.** to_date skips whitespace, defaults missing fields and ignores trailing text; use FX for machine-written input.
- **Reading a PR-formatted number back with PR.** The brackets are consumed and the value comes back positive; MI round-trips a sign, PR does not.
```

## Practice

```task
id: fn-tochar-report
title: A report line and a week label
goal: |
  The button below empties the working folder and creates the table `dispatch_log (id int, sent timestamptz, grams numeric(10,2))`, dropping the old one, with three rows: id 1 sent `2026-03-07 14:05:09+00` weighing `1234.5`, id 2 sent `2026-12-31 23:59:00+00` weighing `98.4`, and id 3 sent `2027-01-01 00:30:00+00` weighing `1000000`. The server's `TimeZone` is UTC.

  Write four files, as bare lines with no headers:

  - `lines.txt`: one line per row in id order, the `sent` timestamp as the abbreviated day name, the two-digit day, the abbreviated month name, the four-digit year and the 24-hour time to the minute, each separated by a single space.
  - `weeks.txt`: one line per row in id order, the ISO week label of `sent`, written as the ISO year, a hyphen, a capital W and the two-digit ISO week.
  - `grams.txt`: one line per row in id order, the weight with a comma every three digits and exactly two decimal places, with no padding around it.
  - `widths.txt`: one line, pipe separated, the length of the full day name of row 1 as `to_char` pads it, and the length of the same name with the padding removed.
folder: /home/learner/lab/functions-and-operators/report
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/report
  rm -f /home/learner/lab/functions-and-operators/report/*.txt
  psql -q -c "DROP TABLE IF EXISTS dispatch_log" -c "CREATE TABLE dispatch_log (id int PRIMARY KEY, sent timestamptz, grams numeric(10,2))" -c "INSERT INTO dispatch_log VALUES (1, '2026-03-07 14:05:09+00', 1234.5), (2, '2026-12-31 23:59:00+00', 98.4), (3, '2027-01-01 00:30:00+00', 1000000)"
hints:
  - 'Dy, DD, Mon, YYYY and HH24:MI are the five patterns the first file needs.'
  - 'A capital W in the middle of a template has to be in double quotes, and the year beside IW is IYYY.'
  - 'FM takes the padding off the pattern that follows it, and G and D are the locale group and decimal marks.'
checks:
  - name: Three report lines
    run: cd /home/learner/lab/functions-and-operators/report && test -s lines.txt && cat lines.txt
    expect: |
      Sat 07 Mar 2026 14:05
      Thu 31 Dec 2026 23:59
      Fri 01 Jan 2027 00:30
  - name: Three week labels
    run: cd /home/learner/lab/functions-and-operators/report && test -s weeks.txt && cat weeks.txt
    expect: |
      2026-W10
      2026-W53
      2026-W53
  - name: Three weights
    run: cd /home/learner/lab/functions-and-operators/report && test -s grams.txt && cat grams.txt
    expect: |
      1,234.50
      98.40
      1,000,000.00
  - name: The padded width and the trimmed one
    run: cd /home/learner/lab/functions-and-operators/report && test -s widths.txt && cat widths.txt
    expect: "9|8"
solution: |
  cd ~/lab/functions-and-operators/report
  psql -tAc "SELECT to_char(sent, 'Dy DD Mon YYYY HH24:MI') FROM dispatch_log ORDER BY id" > lines.txt
  psql -tAc "SELECT to_char(sent, 'IYYY-\"W\"IW') FROM dispatch_log ORDER BY id" > weeks.txt
  psql -tAc "SELECT to_char(grams, 'FM999G999G999D00') FROM dispatch_log ORDER BY id" > grams.txt
  psql -tAc "SELECT length(to_char(sent, 'Day')), length(to_char(sent, 'FMDay')) FROM dispatch_log WHERE id = 1" > widths.txt
  cat lines.txt weeks.txt grams.txt widths.txt
```

```task
id: fn-tochar-numbers
title: Widths, signs and an overflow
goal: |
  The button below empties the working folder and creates the table `ledger (id int, delta numeric(12,2))`, dropping the old one, with four rows: id 1 with `1234.5`, id 2 with `-98.4`, id 3 with `1000000` and id 4 with `0.5`.

  Write four files, as bare lines with no headers:

  - `ids.txt`: one line per row in id order, the id as a six-digit number padded with zeros and nothing else.
  - `signs.txt`: one line per row in id order, the delta to two decimal places with its sign written after the number rather than in front of it, and no padding around it.
  - `money.txt`: one line per row in id order, the delta with a comma every three digits, exactly two decimal places, a zero before the decimal mark where the value is less than one, and no padding.
  - `narrow.txt`: one line, pipe separated, row 3's delta under the template `999` and under the template `9999999`, each with its padding kept, written as quoted literals.
folder: /home/learner/lab/functions-and-operators/numbers
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/numbers
  rm -f /home/learner/lab/functions-and-operators/numbers/*.txt
  psql -q -c "DROP TABLE IF EXISTS ledger" -c "CREATE TABLE ledger (id int PRIMARY KEY, delta numeric(12,2))" -c "INSERT INTO ledger VALUES (1, 1234.5), (2, -98.4), (3, 1000000), (4, 0.5)"
hints:
  - 'A 0 fills a digit position the number does not reach, and FM removes the sign column with the rest of the padding.'
  - 'MI is the trailing sign, and a 0 in front of the decimal mark is what gives a leading zero.'
  - 'quote_literal shows where the padding is, and a number too wide for its template fills the field.'
checks:
  - name: Four padded ids
    run: cd /home/learner/lab/functions-and-operators/numbers && test -s ids.txt && cat ids.txt
    expect: |
      000001
      000002
      000003
      000004
  - name: Four trailing signs
    run: cd /home/learner/lab/functions-and-operators/numbers && test -s signs.txt && cat signs.txt
    expect: |
      1234.50
      98.40-
      1000000.00
      0.50
  - name: Four grouped amounts
    run: cd /home/learner/lab/functions-and-operators/numbers && test -s money.txt && cat money.txt
    expect: |
      1,234.50
      -98.40
      1,000,000.00
      0.50
  - name: The overflow and the fit
    run: cd /home/learner/lab/functions-and-operators/numbers && test -s narrow.txt && cat narrow.txt
    expect: "' ###'|' 1000000'"
solution: |
  cd ~/lab/functions-and-operators/numbers
  psql -tAc "SELECT to_char(id, 'FM000000') FROM ledger ORDER BY id" > ids.txt
  psql -tAc "SELECT to_char(delta, 'FM9999990D00MI') FROM ledger ORDER BY id" > signs.txt
  psql -tAc "SELECT to_char(delta, 'FM999G999G990D00') FROM ledger ORDER BY id" > money.txt
  psql -tAc "SELECT quote_literal(to_char(delta, '999')), quote_literal(to_char(delta, '9999999')) FROM ledger WHERE id = 3" > narrow.txt
  cat ids.txt signs.txt money.txt narrow.txt
```

```task
id: fn-tochar-parse
title: Read four strings back
goal: |
  The button below empties the working folder. No table is needed.

  Write four files, as bare lines with no headers:

  - `dates.txt`: three lines, the dates read out of `07/03/2026` under the template `DD/MM/YYYY`, out of `7 3 2026` under the same template, and out of `MARCH 7 2026` under a template of a month name, a day and a year, in that order.
  - `bad.txt`: one line, the number of lines PostgreSQL prints containing the words `out of range` when it is asked to read `2026-02-30` under `YYYY-MM-DD`.
  - `fx.txt`: one line, pipe separated, the timestamp read out of the string `2026    MAR` under the template `YYYY MON`, and the number of lines containing the words `did not match` when the same string is read under the same template with `FX` in front of it.
  - `nums.txt`: one line, pipe separated, the number read out of `1,234.50` under `999,999.99`, the number read out of `1234-` under `9999MI`, and the number read out of `(1234.50)` under `999999.99PR`.
folder: /home/learner/lab/functions-and-operators/parse
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/parse
  rm -f /home/learner/lab/functions-and-operators/parse/*.txt
hints:
  - 'Month reads a full month name in any case, and three rows come out of one UNION ALL or three calls.'
  - 'An error goes to standard error, so the count needs the output redirected into grep.'
  - 'FX goes at the front of the template, and the loose form of the same call succeeds.'
checks:
  - name: Three dates
    run: cd /home/learner/lab/functions-and-operators/parse && test -s dates.txt && cat dates.txt
    expect: |
      2026-03-07
      2026-03-07
      2026-03-07
  - name: One out-of-range line
    run: cd /home/learner/lab/functions-and-operators/parse && test -s bad.txt && cat bad.txt
    expect: "1"
  - name: The loose match and the strict one
    run: cd /home/learner/lab/functions-and-operators/parse && test -s fx.txt && cat fx.txt
    expect: "2026-03-01 00:00:00+00|1"
  - name: Three numbers
    run: cd /home/learner/lab/functions-and-operators/parse && test -s nums.txt && cat nums.txt
    expect: "1234.50|-1234|1234.50"
solution: |
  cd ~/lab/functions-and-operators/parse
  psql -tAc "SELECT to_date('07/03/2026', 'DD/MM/YYYY') UNION ALL SELECT to_date('7 3 2026', 'DD/MM/YYYY') UNION ALL SELECT to_date('MARCH 7 2026', 'Month DD YYYY')" > dates.txt
  psql -c "SELECT to_date('2026-02-30', 'YYYY-MM-DD')" 2>&1 | grep -c 'out of range' > bad.txt
  loose=$(psql -tAc "SELECT to_timestamp('2026    MAR', 'YYYY MON')")
  strict=$(psql -c "SELECT to_timestamp('2026    MAR', 'FXYYYY MON')" 2>&1 | grep -c 'did not match')
  printf '%s|%s\n' "$loose" "$strict" > fx.txt
  psql -tAc "SELECT to_number('1,234.50', '999,999.99'), to_number('1234-', '9999MI'), to_number('(1234.50)', '999999.99PR')" > nums.txt
  cat dates.txt bad.txt fx.txt nums.txt
```
