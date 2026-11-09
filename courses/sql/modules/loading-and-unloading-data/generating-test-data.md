---
id: generating-test-data
title: "Generating test data"
summary: "A test needs rows, and typing them is not an option past about ten. This lesson builds them with one function that counts, one that rolls dice, and one that makes the dice come up the same way twice, puts a million rows in a table in a single statement, gives those rows weights and dates and foreign keys that actually point at something, takes a sample back out of them, and ends on the two engines that have no counter at all and the one that cannot be seeded."
minutes: 50
objectives:
  - Count rows with generate_series over integers, numerics, dates and timestamps
  - Read what a zero step, a backwards range and an empty range each do
  - Put two series side by side in the FROM clause and in the select list
  - Name the four random functions and the type each one returns
  - Turn a uniform double into a bounded integer without an off-by-one or a biased end
  - Make a sequence of random values repeat with setseed, and say how far the seed reaches
  - Generate data that repeats with no seed at all, from a hash of the row number
  - Build a million-row table in one statement and check what it cost
  - Give a generated child table a foreign key that every row satisfies
  - Take a repeatable sample of a large table with TABLESAMPLE
sources:
  - title: "PostgreSQL set returning functions"
    url: https://www.postgresql.org/docs/18/functions-srf.html
  - title: "PostgreSQL mathematical functions"
    url: https://www.postgresql.org/docs/18/functions-math.html
resources:
  - kind: reference
    title: "PostgreSQL SELECT - TABLESAMPLE"
    url: https://www.postgresql.org/docs/18/sql-select.html
  - kind: reference
    title: "MySQL recursive common table expressions"
    url: https://dev.mysql.com/doc/refman/8.4/en/with.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A table with four rows in it tells you whether a query runs. It tells you nothing about whether the
query is fast, whether the index is used, whether the plan changes when the data gets lopsided, or
whether the report still adds up when a customer has two thousand orders instead of two. For that
you need rows, and you need a lot of them, and you are not going to type them.

PostgreSQL generates them with a function that counts. Everything else in this lesson is built on
top of that one function: a counter in the FROM clause, which turns into as many rows as you asked
for, each one carrying the number it was counted with. Give each of those numbers to a hash or a
die roll and you have a table full of data.

The second half of the lesson is about the part that bites: making the data the same twice. A test
that fails once a month because the dice came up differently is worse than no test at all. There
are two ways to pin it down, a seed and a hash, and they fail in different places.

## Where the rows come from

Start from a clean slate. The lesson works in one schema and drops its tables first, so running it
twice gives the same thing both times.
```console runnable
$ mkdir -p /home/learner/lab/gd ; psql -q -c "DROP TABLE IF EXISTS gd_t, gd_c, gd_p"
```

Here is the counter. It takes a first and a last value and returns one row per step, inclusive at
both ends. In the FROM clause it behaves like a one-column table whose column is named after the
function.
```console runnable
$ psql -c "select * from generate_series(1, 5)"
 generate_series
-----------------
               1
               2
               3
               4
               5
(5 rows)
```

Aliasing it gives the column a name worth typing. The same function can also be called in the
select list, where its rows multiply the row it was called on - here there is one row to start
with, so five rows come out.
```console runnable
$ psql -tA -c "select generate_series(1, 5)"
1
2
3
4
5
$ psql -tA -F '|' -c "select count(*), min(i), max(i), sum(i) from generate_series(1, 10) i"
10|1|10|55
```

A third argument is the step. The step may be negative, in which case the first value is the high
one and the series counts down. If the range cannot be walked in the direction the step points -
a positive step from 5 to 1 - the result is not an error, it is nothing: zero rows, which a count
reports as a plain zero.
```console runnable
$ psql -tA -c "select generate_series(0, 20, 5)"
0
5
10
15
20
$ psql -tA -c "select generate_series(5, 1, -2)"
5
3
1
$ psql -tA -c "select count(*) from generate_series(5, 1)"
0
```

A zero step is the one combination that is refused, because it would never arrive.
```console runnable
$ psql -c "select generate_series(1, 5, 0)" 2>&1 | head -2
ERROR:  step size cannot equal zero
```

The step does not have to be an integer. With numeric arguments the series is numeric, and the
trailing zero on the last value is the scale arithmetic gave it rather than a rounding mistake.
```console runnable
$ psql -tA -c "select generate_series(1, 2, 0.5)"
1
1.5
2.0
```

## Dates and times

There is a second family of the same function for timestamps and dates, where the step is an
interval. This is how you fill a calendar table, or spread a year of orders over the right number
of days.
```console runnable
$ psql -tA -c "select generate_series(timestamp '2026-01-01', timestamp '2026-01-03', interval '12 hours')"
2026-01-01 00:00:00
2026-01-01 12:00:00
2026-01-02 00:00:00
2026-01-02 12:00:00
2026-01-03 00:00:00
```

Dates come out as timestamps, because the interval could have been smaller than a day, so a cast
back to date is usually what you want. Counting the days in a month is the same call with a count
around it.
```console runnable
$ psql -tA -c "select (generate_series(date '2026-01-01', date '2026-01-05', interval '1 day'))::date"
2026-01-01
2026-01-02
2026-01-03
2026-01-04
2026-01-05
$ psql -tA -c "select count(*) from generate_series(date '2026-02-01', date '2026-02-28', interval '1 day')"
28
```

## A million rows without a table

The counter does not need a table to live in, and it does not write anything. A million rows is
one function call, and the count comes back in well under a second because nothing is stored.
```console runnable
$ psql -tA -c "select count(*) from generate_series(1, 1000000)"
1000000
```

## Two series at once

Two series in the FROM clause are a cross join, which is how you get every combination of two
dimensions - three sizes times four colours is twelve rows.
```console runnable
$ psql -tA -c "select count(*) from generate_series(1, 3) a, generate_series(1, 4) b"
12
$ psql -tA -F '|' -c "select a, b from generate_series(1, 3) a, lateral generate_series(1, a) b"
1|1
2|1
2|2
3|1
3|2
3|3
```

The second one above is a lateral join: the inner series refers to the outer one, so the number of
rows it produces depends on the row it is joined to. One, then two, then three, which is six rows
for a three-row outer side.

Two series in the select list are a different thing again. Since version 10 they are expanded in
lockstep, as if they were a ROWS FROM list, and the shorter one is padded with nulls - which is why
the third row below has an empty second column. The explicit form says the same thing out loud.
```console runnable
$ psql -tA -F '|' -c "select generate_series(1, 3), generate_series(1, 2)"
1|1
2|2
3|
$ psql -tA -F '|' -c "select * from rows from (generate_series(1, 3), generate_series(1, 2))"
1|1
2|2
3|
```

When the values are a fixed list rather than a range, unnest is the counter: it turns an array into
rows, and WITH ORDINALITY adds the position of each one, numbered from one.
```console runnable
$ psql -tA -F '|' -c "select * from unnest(array['web', 'app', 'cli']) with ordinality as u(name, n)"
web|1
app|2
cli|3
```

## The random family

There are four functions to know, and they return four different types. The bare one returns a
double precision value in the half-open range from zero up to but not including one. The
two-argument forms return an integer or a numeric drawn from an inclusive range, and the normal one
returns a double drawn from a bell curve.
```console runnable
$ psql -tA -F '|' -c "select pg_typeof(random()), pg_typeof(random(1, 6)), pg_typeof(random(1.0, 2.0)), pg_typeof(random_normal())"
double precision|integer|numeric|double precision
```

A thousand draws is enough to show the bounds. The minimum of a thousand uniform doubles is not
zero and the maximum is not one, so the two comparisons are the honest way to assert the range.
With the integer form, a thousand rolls of a six-sided die do hit both ends.
```console runnable
$ psql -tA -F '|' -c "select min(r) >= 0, max(r) < 1 from (select random() r from generate_series(1, 1000)) s"
t|t
$ psql -tA -F '|' -c "select min(r), max(r) from (select random(1, 6) r from generate_series(1, 1000)) s"
1|6
```

Before the two-argument form existed, a bounded integer was built out of the double, and the
building is where the off-by-one lives. Multiplying by six and taking the floor gives zero through
five, because the double never reaches one. Adding one to that gives one through six.
```console runnable
$ psql -tA -F '|' -c "select min(d), max(d) from (select floor(random() * 6)::int d from generate_series(1, 1000)) s"
0|5
$ psql -tA -F '|' -c "select min(d), max(d) from (select 1 + floor(random() * 6)::int d from generate_series(1, 1000)) s"
1|6
```

Rounding instead of flooring looks like the same thing and is not. Rounding a double from zero to
five maps the first half of the first bucket and the last half of the last one onto the ends, so
zero and five each come up about half as often as the four values in the middle. A million draws
make the ratio obvious: the count in bucket one divided by the count in bucket zero is two.
```console runnable
$ psql -tA -F '|' -c "select round(count(*) filter (where b = 1)::numeric / count(*) filter (where b = 0), 1) from (select round(random() * 5)::int b from generate_series(1, 1000000)) s"
2.0
```

The normal one takes a mean and a standard deviation, and ten thousand draws land close enough to
both to check with a range rather than an equality. Values from it are not bounded at all, which is
the point of a bell curve and sometimes a surprise - it can return a negative amount.
```console runnable
$ psql -tA -F '|' -c "select avg(r) between 95 and 105, stddev(r) between 13 and 17 from (select random_normal(100, 15) r from generate_series(1, 10000)) s"
t|t
```

## Making it reproducible

Every value above was different each time the lesson ran, which is why none of the blocks printed
one. A seed fixes them. The setseed function takes a value between minus one and one and sets the
state of the generator for the session, and from then on the sequence of draws is decided.

Two separate psql runs, each with the same seed, produce the same two numbers in the same order.
The blank first line is setseed itself, which returns void and prints as nothing.
```console runnable
$ psql -q -tA -c "select setseed(0.42)" -c "select random()" -c "select random()"

0.742944875302392
0.3624706633115564
$ psql -q -tA -c "select setseed(0.42)" -c "select random()" -c "select random()"

0.742944875302392
0.3624706633115564
```

Note what the second draw tells you: the seed sets the start of a sequence, not the value of every
call. Seeding again in the middle restarts it, which is how you get the same number twice.
```console runnable
$ psql -q -tA -c "select setseed(0.42)" -c "select random()" -c "select setseed(0.42)" -c "select random()"

0.742944875302392

0.742944875302392
```

A seed outside the allowed range is refused, and the message quotes the range.
```console runnable
$ psql -tA -c "select setseed(2)" 2>&1 | head -2
ERROR:  setseed parameter 2 is out of allowed range [-1,1]
```

Five draws collected into an array make the sequence easy to look at. Rounding them to four decimal
places is only for reading; the underlying values are the full doubles from above.
```console runnable
$ psql -q -tA -c "select setseed(0.42)" -c "select array_agg(round(random()::numeric, 4)) from generate_series(1, 5)"

{0.7429,0.3625,0.9366,0.0643,0.0943}
```

The useful case is not a list of numbers but a shuffle. Ordering by random and taking the first
three is a random sample of ten rows, and with a seed in front of it the same three rows come back
every time. The array is sorted on the way out so that the comparison is about which rows were
chosen rather than the order they arrived in.
```console runnable
$ psql -q -tA -c "select setseed(0.42)" -c "select array_agg(i order by i) from (select i from generate_series(1, 10) i order by random() limit 3) s"

{4,5,6}
$ psql -q -tA -c "select setseed(0.42)" -c "select array_agg(i order by i) from (select i from generate_series(1, 10) i order by random() limit 3) s"

{4,5,6}
```

A different seed chooses a different three.
```console runnable
$ psql -q -tA -c "select setseed(-0.9)" -c "select array_agg(i order by i) from (select i from generate_series(1, 10) i order by random() limit 3) s"

{2,5,9}
```

Two things to know about how far the seed reaches. It is session state, so a new connection starts
from a seed nobody chose, and every statement after the seed consumes draws from the same sequence -
run one extra query in between and the rows move. And a parallel plan has one generator per worker,
so a seeded ORDER BY random over a table large enough to go parallel is not reproducible at all.

## Reproducible without a seed

The other way round the problem is to stop drawing random numbers and compute something that looks
random from the row number itself. A hash of the counter is the usual choice: md5 of the number
gives thirty-two hex characters, and hashtext gives a signed integer which a modulo can bound.
Neither one changes between runs, between sessions, or between a parallel plan and a serial one.
```console runnable
$ psql -tA -F '|' -c "select i, md5(i::text), abs(hashtext(i::text)) % 100 from generate_series(1, 3) i"
1|c4ca4238a0b923820dcc509a6f75849b|47
2|c81e728d9d4c2f636f067f89cc14862c|26
3|eccbc87e4b5ce2fe28308fd9f2a7baf3|4
```

The hex digest can also be turned into an integer directly: the first eight characters are a
32-bit hex number, the leading x makes a bit-string literal out of them, and the cast to bit(32)
and then to int gives a signed integer. It is negative about half the time, which abs fixes.
```console runnable
$ psql -tA -F '|' -c "select i, ('x' || substr(md5(i::text), 1, 8))::bit(32)::int from generate_series(1, 3) i"
1|-993377736
2|-937528691
3|-322189186
```

For a key, the digest is already the right shape for a uuid - thirty-two hex characters cast
straight to the type. The built-in generator is the opposite choice: a fresh random uuid every
call, never equal to the next one, and a thousand of them are a thousand distinct values.
```console runnable
$ psql -tA -F '|' -c "select md5('1')::uuid, pg_typeof(gen_random_uuid()), gen_random_uuid() = gen_random_uuid()"
c4ca4238-a0b9-2382-0dcc-509a6f75849b|uuid|f
$ psql -tA -c "select count(distinct u) from (select gen_random_uuid() u from generate_series(1, 1000)) s"
1000
```

Timestamps work the same way. A random interval subtracted from now spreads rows backwards over a
year, and the two comparisons show the spread stayed inside it. Arithmetic on the counter spreads
them deterministically instead - here one minute per row.
```console runnable
$ psql -tA -F '|' -c "select count(*), min(t) >= now() - interval '365 days', max(t) <= now() from (select now() - random() * interval '365 days' as t from generate_series(1, 1000)) s"
1000|t|t
$ psql -tA -c "select timestamp '2026-01-01' + (i % 1440) * interval '1 minute' from generate_series(1, 3) i"
2026-01-01 00:01:00
2026-01-01 00:02:00
2026-01-01 00:03:00
```

## A million rows in a table

Now put it together. One statement, four columns: the counter as the key, a hash for a label, a
bounded random amount divided down into money, and a date that walks through a year by row number.
CREATE TABLE AS prints the number of rows it wrote.
```console runnable
$ psql -c "CREATE TABLE gd_t AS select i as id, substr(md5(i::text), 1, 8) as label, (random(1, 10000) / 100.0)::numeric(10,2) as amount, date '2026-01-01' + (i % 365) as day from generate_series(1, 1000000) i"
SELECT 1000000
```

The key runs from one to a million with no gaps. The label is not quite unique - eight hex
characters out of a million draws collide a few hundred times, which is worth knowing before you
put a unique constraint on a generated column. The date has three hundred and sixty-five distinct
values, and the amount stayed inside the range the division implies.
```console runnable
$ psql -tA -F '|' -c "select count(*), min(id), max(id) from gd_t"
1000000|1|1000000
$ psql -tA -F '|' -c "select count(distinct label), count(distinct day), min(amount) >= 0.01, max(amount) <= 100 from gd_t"
999859|365|t|t
```

Fifty megabytes for a million rows of four narrow columns. That number is the one to keep in mind
before generating a hundred million of them on a laptop.
```console runnable
$ psql -tA -c "select pg_size_pretty(pg_total_relation_size('gd_t'))"
50 MB
```

An index and a fresh set of statistics are what make the table useful as a test subject. ANALYZE is
not optional here: the planner has no statistics for a table that has just been created, and a plan
chosen without them is not the plan production would choose.
```console runnable
$ psql -c "CREATE INDEX gd_t_day_idx ON gd_t (day)"
CREATE INDEX
$ psql -c "ANALYZE gd_t"
ANALYZE
$ psql -tA -F '|' -c "select relname, relpages > 100, reltuples > 990000 from pg_class where relname like 'gd_t%' order by 1"
gd_t|t|t
gd_t_day_idx|t|t
```

The catalog now describes a table of more than a hundred pages whose estimated row count is within
a percent of the truth. With statistics in place the planner picks the index for a single day out
of a year, which is the plan a test of that query should be measuring.
```console runnable
$ psql -c "explain (costs off) select count(*) from gd_t where day = date '2026-03-01'"
                      QUERY PLAN
------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on gd_t
         Recheck Cond: (day = '2026-03-01'::date)
         ->  Bitmap Index Scan on gd_t_day_idx
               Index Cond: (day = '2026-03-01'::date)
(5 rows)
```

## Weights

Real data is not uniform. Most of the time what you want is a column where one value appears
seventy percent of the time, another twenty, another ten - and the obvious way to write it is
wrong. Each call to random is an independent draw, so a CASE with two of them does not split the
remaining thirty percent the way it looks like it does.
```console runnable
$ psql -tA -F '|' -c "select channel, round(count(*) * 100.0 / sum(count(*)) over ()) from (select case when random() < 0.7 then 'web' when random() < 0.9 then 'app' else 'cli' end as channel from generate_series(1, 1000000)) s group by channel order by 1"
app|27
cli|3
web|70
```

Seventy, twenty-seven and three, not seventy, twenty and ten. The second branch is reached only
when the first draw was above 0.7, and then its own draw is below 0.9 nine times out of ten: 0.3
times 0.9 is 0.27.

Draw once per row and compare that one value against the cumulative boundaries, and the shares come
out as asked.
```console runnable
$ psql -tA -F '|' -c "select channel, round(count(*) * 100.0 / sum(count(*)) over ()) from (select case when r < 0.7 then 'web' when r < 0.9 then 'app' else 'cli' end as channel from (select random() r from generate_series(1, 1000000)) t) s group by channel order by 1"
app|20
cli|10
web|70
```

## Rows that reference other rows

A child table whose foreign key points at nothing is not test data, it is a test of the error
message. The arithmetic approach is the reliable one: take the counter modulo the number of
parents, add one, and every value is a key that exists. Here are a hundred customers and ten
thousand orders spread over them.
```console runnable
$ psql -q -c "CREATE TABLE gd_p (id int primary key, name text)" -c "INSERT INTO gd_p select i, 'customer ' || i from generate_series(1, 100) i"
$ psql -c "CREATE TABLE gd_c AS select i as id, 1 + (i % 100) as customer_id, random(1, 500) as cents from generate_series(1, 10000) i"
SELECT 10000
$ psql -c "ALTER TABLE gd_c ADD PRIMARY KEY (id), ADD FOREIGN KEY (customer_id) REFERENCES gd_p (id)"
ALTER TABLE
```

The constraints were added after the rows went in, which is both faster and a check: if any
generated key had been outside the parent range the ALTER would have failed instead of the insert.
Every order has a customer, every customer has orders, and the join finds all ten thousand.
```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct customer_id), min(customer_id), max(customer_id) from gd_c"
10000|100|1|100
$ psql -tA -c "select count(*) from gd_c c join gd_p p on p.id = c.customer_id"
10000
```

Picking a random parent per row is the version that goes wrong, and it goes wrong quietly. A
scalar subquery that mentions no column of the outer query is not correlated, so the planner hoists
it into an InitPlan and runs it once for the whole statement.
```console runnable
$ psql -c "explain (costs off) select (select id from gd_p order by random() limit 1) from generate_series(1, 5)"
              QUERY PLAN
--------------------------------------
 Function Scan on generate_series
   InitPlan 1
     ->  Limit
           ->  Sort
                 Sort Key: (random())
                 ->  Seq Scan on gd_p
(6 rows)
```

One distinct value over a thousand rows. Every order got the same customer. A lateral join without
a reference to the outer side is the same trap wearing a different hat.
```console runnable
$ psql -tA -c "select count(distinct p) from (select (select id from gd_p order by random() limit 1) p from generate_series(1, 1000)) s"
1
$ psql -tA -c "select count(distinct p.id) from generate_series(1, 1000) i cross join lateral (select id from gd_p order by random() limit 1) p"
1
```

Make the subquery mention the outer row - even in a condition that changes nothing, like an id at
or above the counter times zero - and it has to be re-run per row, which gives all hundred parents.
The arithmetic form gets there without the per-row subquery at all, and that is the one to use.
```console runnable
$ psql -tA -c "select count(distinct p.id) from generate_series(1, 1000) i cross join lateral (select id from gd_p where id >= i * 0 order by random() limit 1) p"
100
$ psql -tA -c "select count(distinct customer_id) from (select 1 + random(0, 99) as customer_id from generate_series(1, 1000)) s"
100
```

## Taking a sample

Once the table is big, reading all of it to look at a few rows is a waste. TABLESAMPLE asks the
scan itself for a percentage. The system method picks whole pages at random and returns every row
on them; REPEATABLE fixes the choice, so the same seed gives the same count twice.
```console runnable
$ psql -tA -c "select (select count(*) from gd_t tablesample system (1) repeatable (42)) = (select count(*) from gd_t tablesample system (1) repeatable (42))"
t
$ psql -tA -c "select count(*) between 5000 and 15000 from gd_t tablesample system (1) repeatable (42)"
t
```

The percentage is of pages, not of rows, so the row count that comes back is approximate - one
percent of this table is somewhere in the thousands rather than exactly ten thousand. The bernoulli
method decides row by row instead, which costs a full scan but lands much closer to the percentage
asked for.
```console runnable
$ psql -tA -c "select count(*) between 9000 and 11000 from gd_t tablesample bernoulli (1) repeatable (42)"
t
```

Without REPEATABLE the sample is different every time, and only its size is predictable.
```console runnable
$ psql -tA -c "select count(*) between 5000 and 15000 from gd_t tablesample system (1)"
t
```

The plan says Sample Scan and prints the method and the seed. Compare it with the plan for the
obvious way of taking five random rows: that one sorts a million rows to find five, which is the
difference between a sample and a shuffle.
```console runnable
$ psql -c "explain (costs off) select * from gd_t tablesample system (1) repeatable (42)"
                             QUERY PLAN
--------------------------------------------------------------------
 Sample Scan on gd_t
   Sampling: system ('1'::real) REPEATABLE ('42'::double precision)
(2 rows)
$ psql -c "explain (costs off) select * from gd_t order by random() limit 5"
          QUERY PLAN
------------------------------
 Limit
   ->  Sort
         Sort Key: (random())
         ->  Seq Scan on gd_t
(4 rows)
```

On a small table the shuffle is fine, and with a seed it is repeatable - four of the hundred
customers, the same four every run.
```console runnable
$ psql -q -tA -c "select setseed(0.42)" -c "select array_agg(id order by id) from (select id from gd_p order by random() limit 4) s"

{42,46,63,65}
```

A week of the generated year holds exactly seven days of rows, which is the kind of invariant a
test can assert without caring what the random amounts were.
```console runnable
$ psql -tA -F '|' -c "select count(*), round(avg(amount), 2) between 0 and 100 from gd_t where day between date '2026-03-01' and date '2026-03-07'"
19180|t
```

Clean up. Fifty megabytes is not much, but a generated table left behind in a database that gets
dumped and restored is fifty megabytes of nothing in every backup.
```console runnable
$ psql -q -c "DROP TABLE gd_t, gd_c, gd_p"
$ psql -tA -c "select count(*) from pg_class where relname like 'gd_%'"
0
```

## Other engines

MySQL has no counter function. It has a seeded random, though, and it works differently from
PostgreSQL's: the seed is an argument to the function rather than session state, so two calls with
the same constant seed in one statement return the same value - which is a comparison that answers
true where PostgreSQL would answer false.
```console runnable
$ mysql -B -N -e "select rand(42) = rand(42)"
1
```

Across two separate runs it is the same value again, and the unseeded form is not.
```console runnable
$ mysql -B -N -e "select rand(42)"
0.6629110161800972
$ mysql -B -N -e "select rand(42)"
0.6629110161800972
$ mysql -B -N -e "select rand() = rand()"
0
```

A series has to be written out as a recursive common table expression, the portable form that works
anywhere the standard is implemented, including PostgreSQL.
```console runnable
$ mysql -B -N -e "with recursive seq as (select 1 as n union all select n + 1 from seq where n < 10) select count(*), min(n), max(n) from seq"
10	1	10
```

It has a limit built in: a thousand iterations by default, after which the query is aborted with an
error that names the variable to raise. The variable is a session setting, so raising it in the same
command gets the two thousand rows.
```console runnable
$ mysql -B -N -e "with recursive seq as (select 1 as n union all select n + 1 from seq where n < 2000) select count(*) from seq" 2>&1 | head -2
ERROR 3636 (HY000) at line 1: Recursive query aborted after 1001 iterations. Try increasing @@cte_max_recursion_depth to a larger value.
$ mysql -B -N -e "select @@session.cte_max_recursion_depth"
1000
$ mysql -B -N -e "set session cte_max_recursion_depth = 5000; with recursive seq as (select 1 as n union all select n + 1 from seq where n < 2000) select count(*) from seq"
2000
```

The uuid function is per call, like PostgreSQL's.
```console runnable
$ mysql -B -N -e "select uuid() = uuid()"
0
```

Putting it together, a thousand-row table with a per-row seed: giving the seeded random the row
number as its seed makes each row's value a function of the row, which is the same trick as hashing
the counter and gives the same reproducibility. The sum over the table is the same number every
time, and the three single rows show where the values came from.
```console runnable
$ mysql learner -e "drop table if exists gd_m" ; mysql learner -e "create table gd_m as with recursive seq as (select 1 as n union all select n + 1 from seq where n < 1000) select n as id, md5(n) as label, floor(rand(n) * 100) as amount from seq"
$ mysql -B -N learner -e "select count(*), sum(amount) from gd_m"
1000	49583
$ mysql -B -N learner -e "select n, floor(rand(n) * 100) from (select 1 n union select 2 union select 3) s"
1	40
2	65
3	90
```

```console runnable
$ mysql learner -e "drop table gd_m"
```

SQLite's random returns a signed 64-bit integer rather than a fraction, so the modulo-and-abs
pattern is not an alternative there, it is the only way to get a bounded number.
```console runnable
$ sqlite3 :memory: "select typeof(random()), abs(random()) > 0, abs(random() % 6) + 1 between 1 and 6"
integer|1|1
```

Its shell does carry a series function - an eponymous virtual table whose column is named value -
and the recursive form works as well, so a counter is available either way.
```console runnable
$ sqlite3 :memory: "select count(*), min(value), max(value) from generate_series(1, 10)"
10|1|10
$ sqlite3 :memory: "with recursive seq(n) as (select 1 union all select n + 1 from seq where n < 10) select count(*), min(n), max(n) from seq"
10|1|10
```

A thousand draws are a thousand distinct values, and four random bytes rendered as hex are eight
characters, which is the cheapest random label SQLite offers.
```console runnable
$ sqlite3 :memory: "select count(distinct r) from (select random() r from generate_series(1, 1000))"
1000
$ sqlite3 :memory: "select length(hex(randomblob(4)))"
8
```

What it does not have is a seed. There is no setseed, no pragma, no argument to random, and so no
way to make the dice come up the same way twice.
```console runnable
$ sqlite3 :memory: "select setseed(0.5)" 2>&1 | head -2
Error: in prepare, no such function: setseed
  select setseed(0.5)
```

Which leaves the two patterns that need no seed: bound the draw and assert the bounds, or compute
the value from the row number and assert the value.
```console runnable
$ sqlite3 :memory: "select min(v) >= 0, max(v) < 100 from (select abs(random()) % 100 as v from generate_series(1, 1000))"
1|1
$ sqlite3 :memory: "select value, (value * 37) % 100 from generate_series(1, 4)"
1|37
2|74
3|11
4|48
```
## Check yourself

```quiz
id: gd-backwards
question: "What does generate_series(5, 1) return, with no third argument?"
options:
  - text: Zero rows
    correct: true
  - text: An error about the range
    correct: false
  - text: One row holding 5
    correct: false
  - text: Five rows counting down
    correct: false
explain: "The default step is one, and one cannot walk from five to one, so the series is empty. Counting down needs a negative step, and an empty result is not an error - a count over it answers zero."
```

```quiz
id: gd-zero-step
question: "Which argument to generate_series is refused outright?"
options:
  - text: A step of zero
    correct: true
  - text: A negative step
    correct: false
  - text: A first value larger than the last
    correct: false
  - text: A fractional step
    correct: false
explain: "A zero step would never arrive, so it is the one combination the function rejects rather than returning nothing. Negative steps, backwards ranges and fractional steps are all fine."
```

```quiz
id: gd-two-in-select
question: "Two set returning functions of different lengths in the same select list - what comes back?"
options:
  - text: Rows in lockstep, as many as the longer one, with the shorter padded with nulls
    correct: true
  - text: The cross product of the two
    correct: false
  - text: As many rows as the shorter one
    correct: false
  - text: An error
    correct: false
explain: "Since version 10 they are expanded as if they were a ROWS FROM list. Before that the result was the least common multiple of the two lengths, which surprised everybody who met it."
```

```quiz
id: gd-bounded-int
question: "You want an integer from 1 to 6 out of the plain random function. Which expression is right?"
options:
  - text: 1 + floor(random() * 6)
    correct: true
  - text: floor(random() * 6)
    correct: false
  - text: round(random() * 6)
    correct: false
  - text: ceil(random() * 7)
    correct: false
explain: "The draw is in the half-open range up to but not including one, so multiplying by six and flooring gives zero through five. Adding one shifts it. In version 17 and later the two-argument form does it for you, inclusive at both ends."
```

```quiz
id: gd-round-bias
question: "Why is round(random() * 5) a poor way to pick an integer from 0 to 5?"
options:
  - text: The two end values come up about half as often as the middle ones
    correct: true
  - text: It can return 6
    correct: false
  - text: It never returns 0
    correct: false
  - text: It returns a numeric rather than an integer
    correct: false
explain: "Rounding maps half a unit onto zero and half a unit onto five, and a whole unit onto each value in between. Over a million draws the middles come up twice as often as the ends."
```

```quiz
id: gd-setseed-reach
question: "After setseed, you run two queries that each call random once. What do they return?"
options:
  - text: Two different values - the first and second of a sequence the seed decided
    correct: true
  - text: The same value, because the seed fixes what random returns
    correct: false
  - text: Two different values that the seed has no influence on
    correct: false
  - text: The same value in the first session and different values after that
    correct: false
explain: "The seed sets the state of the generator, not the result of each call. Everything after it consumes draws from one sequence, so an extra query in between moves every later value along. Seeding again restarts the sequence."
```

```quiz
id: gd-initplan
question: "Each generated row selects a random parent with a scalar subquery that mentions no outer column. What happens?"
options:
  - text: The subquery is hoisted into an InitPlan, run once, and every row gets the same parent
    correct: true
  - text: It is run once per row, which is slow but correct
    correct: false
  - text: The planner refuses it because random is volatile
    correct: false
  - text: It is run once per row only when the parent table has an index
    correct: false
explain: "Nothing in the subquery depends on the outer row, so there is no reason for the planner to run it more than once - and a volatile function inside does not change that. Reference the outer row, or generate the key arithmetically."
```

```quiz
id: gd-tablesample
question: "What is the difference between the system and bernoulli sampling methods?"
options:
  - text: System picks whole pages and returns all their rows; bernoulli decides row by row
    correct: true
  - text: System samples rows and bernoulli samples pages
    correct: false
  - text: System is repeatable and bernoulli is not
    correct: false
  - text: System samples the index and bernoulli samples the table
    correct: false
explain: "Picking pages is much cheaper and much less accurate, because the percentage applies to pages rather than rows. Either method takes REPEATABLE with a seed, which fixes the choice."
```

```quiz
id: gd-no-seed
question: "Which generation method survives a parallel plan, a new session and a different machine unchanged?"
options:
  - text: A value computed from the row number, such as a hash of the counter
    correct: true
  - text: A seeded call to random
    correct: false
  - text: A seeded ORDER BY random
    correct: false
  - text: TABLESAMPLE with REPEATABLE
    correct: false
explain: "A seed is session state and a parallel plan has one generator per worker, so neither of the seeded forms is safe across all three. A hash of the counter has no state at all - the same row number gives the same value anywhere."
```

```mistakes
- mistake: Seeding the generator and then trusting ORDER BY random on a large table
  fix: Keep the seeded shuffle for small tables. A parallel plan has one generator per worker, so the rows that come back are not the rows the seed chose.
- mistake: Expecting a seed to survive into the next connection
  fix: Seed in the same session that does the work. The seed is session state, and a new connection starts from a seed nobody chose.
- mistake: Picking an integer with round rather than floor
  fix: Use the two-argument random, or multiply, floor and add one. Rounding gives the two end values half the weight of the ones in the middle.
- mistake: Flooring the draw and forgetting that it starts at zero
  fix: Add one, or use the inclusive two-argument form. Taking the ceiling instead looks right and can still return zero, on the one draw in a very large number that comes back as exactly zero.
- mistake: Writing weights as a CASE with one random call per branch
  fix: Draw once per row into a subquery or a lateral, then compare that one value against the cumulative boundaries. Independent draws per branch give the later branches shares nobody asked for.
- mistake: Giving each generated child a random parent with an uncorrelated scalar subquery
  fix: Generate the key from the counter with a modulo. The subquery becomes an InitPlan and every child ends up pointing at the same parent.
- mistake: Putting a unique constraint on a hashed label
  fix: Count the distinct values first. Eight hex characters collide a few hundred times in a million rows, and the constraint fails halfway through the load.
- mistake: Measuring a query against a freshly generated table
  fix: Run ANALYZE first. A table with no statistics gets a plan production would never choose, and the measurement is about that plan rather than the query.
- mistake: Generating a hundred million rows to see what happens
  fix: Generate a million, look at the size, and multiply. Four narrow columns cost fifty megabytes per million rows before any index.
- mistake: Assuming every engine seeds the way PostgreSQL does
  fix: Check. MySQL takes the seed as an argument, so two calls with the same constant in one statement return the same value, and SQLite cannot be seeded at all.
```

## Practice

```task
id: xg-series
title: "The edges of the counter"
goal: |
  Work in `/home/learner/lab/gd-lab/series`. Nothing is set up for you; everything here is one
  function and a count.

  Write four files:

  1. `edges.txt`: one line, pipe separated - the number of rows in `generate_series(1, 10)`, in `generate_series(10, 1)`, and in `generate_series(0, 20, 5)`.
  2. `step.txt`: one line, the error a step of zero gives.
  3. `days.txt`: one line, pipe separated - the number of days in April 2026, the first of them and the last, both as dates rather than timestamps.
  4. `grid.txt`: one line, the number of rows a lateral join of `generate_series(1, 4)` with a series from one to each of its values produces.
folder: /home/learner/lab/gd-lab/series
setup: |
  mkdir -p /home/learner/lab/gd-lab/series
  rm -f /home/learner/lab/gd-lab/series/*.txt
hints:
  - 'A count over an empty series is zero, so the second number needs no special handling.'
  - 'The date form of the function returns timestamps, so cast the first and last values to date.'
  - 'In the lateral form the inner series counts from one to the outer value, which makes 1 + 2 + 3 + 4 rows.'
checks:
  - name: Forwards, backwards and stepped
    run: cd /home/learner/lab/gd-lab/series && test -s edges.txt && cat edges.txt
    expect: "10|0|5"
  - name: The step that is refused
    run: cd /home/learner/lab/gd-lab/series && test -s step.txt && cat step.txt
    expect: "ERROR:  step size cannot equal zero"
  - name: A month of days
    run: cd /home/learner/lab/gd-lab/series && test -s days.txt && cat days.txt
    expect: "30|2026-04-01|2026-04-30"
  - name: The lateral triangle
    run: cd /home/learner/lab/gd-lab/series && test -s grid.txt && cat grid.txt
    expect: "10"
solution: |
  cd ~/lab/gd-lab/series
  psql -tA -F '|' -c "select (select count(*) from generate_series(1, 10)), (select count(*) from generate_series(10, 1)), (select count(*) from generate_series(0, 20, 5))" > edges.txt
  psql -c "select generate_series(1, 5, 0)" 2>&1 | head -1 > step.txt
  psql -tA -F '|' -c "select count(*), min(d)::date, max(d)::date from generate_series(date '2026-04-01', date '2026-04-30', interval '1 day') d" > days.txt
  psql -tA -c "select count(*) from generate_series(1, 4) a, lateral generate_series(1, a) b" > grid.txt
  cat edges.txt step.txt days.txt grid.txt
```

```task
id: xg-seeded
title: "The same dice twice"
goal: |
  Work in `/home/learner/lab/gd-lab/seeded`. Take a random sample of three rows out of a series of
  ten, seeded so that it can be taken again, and collect the sorted result twice into two files.
  Then take the same sample with a different seed, collect the refusal a seed outside the allowed
  range gives, and generate three deterministic values from the row number instead of a seed.

  Write five files:

  1. `seed1.txt`: one line, the sorted array of the three ids chosen after seeding with 0.42.
  2. `seed2.txt`: the same thing again, from a second psql run with the same seed.
  3. `other.txt`: one line, the same sample after seeding with -0.9.
  4. `range.txt`: one line, the error a seed of 2 gives.
  5. `hash.txt`: three lines, pipe separated - the numbers one to three and, for each, the absolute value of hashtext over its text form, modulo one hundred.
folder: /home/learner/lab/gd-lab/seeded
setup: |
  mkdir -p /home/learner/lab/gd-lab/seeded
  rm -f /home/learner/lab/gd-lab/seeded/*.txt
hints:
  - 'setseed returns void, which psql prints as a blank line - pipe the output through tail -1 to keep only the array.'
  - 'Sort the chosen ids inside the aggregate with array_agg(i order by i) so the file is about which rows were picked.'
  - 'hashtext takes text, so cast the counter with i::text before hashing it.'
checks:
  - name: The seeded sample
    run: cd /home/learner/lab/gd-lab/seeded && test -s seed1.txt && cat seed1.txt
    expect: "{4,5,6}"
  - name: The second run chose the same three
    run: cd /home/learner/lab/gd-lab/seeded && test -s seed2.txt && cmp -s seed1.txt seed2.txt && echo same
    expect: "same"
  - name: A different seed, a different three
    run: cd /home/learner/lab/gd-lab/seeded && test -s other.txt && cat other.txt
    expect: "{2,5,9}"
  - name: The refusal and the hashed values
    run: cd /home/learner/lab/gd-lab/seeded && test -s range.txt && test -s hash.txt && cat range.txt hash.txt
    expect: |
      ERROR:  setseed parameter 2 is out of allowed range [-1,1]
      1|47
      2|26
      3|4
solution: |
  cd ~/lab/gd-lab/seeded
  Q="select array_agg(i order by i) from (select i from generate_series(1, 10) i order by random() limit 3) s"
  psql -q -tA -c "select setseed(0.42)" -c "$Q" | tail -1 > seed1.txt
  psql -q -tA -c "select setseed(0.42)" -c "$Q" | tail -1 > seed2.txt
  psql -q -tA -c "select setseed(-0.9)" -c "$Q" | tail -1 > other.txt
  psql -tA -c "select setseed(2)" 2>&1 | head -1 > range.txt
  psql -tA -F '|' -c "select i, abs(hashtext(i::text)) % 100 from generate_series(1, 3) i" > hash.txt
  cat seed1.txt seed2.txt other.txt range.txt hash.txt
```

```task
id: xg-table
title: "Five thousand orders that point at something"
goal: |
  Work in `/home/learner/lab/gd-lab/table`. Build two tables in one statement each - `xg_p` with
  fifty customers, and `xg_c` with five thousand orders whose customer is the counter modulo fifty
  plus one - then add the primary keys and the foreign key afterwards and check that every order
  found a customer.

  Then show both halves of the random-parent trap: count the distinct parents a hundred rows get
  from a scalar subquery that orders fifty customers by random and takes one, and count the
  distinct parents a thousand rows get from arithmetic on a bounded random instead.

  Write four files:

  1. `rows.txt`: one line, pipe separated - the number of orders, the number of distinct customers among them, the lowest and the highest.
  2. `join.txt`: one line, the number of orders that match a customer through the foreign key column.
  3. `trap.txt`: one line, the number of distinct parents the subquery form produced over a hundred rows.
  4. `fixed.txt`: one line, the number of distinct parents a thousand bounded random draws produced.
folder: /home/learner/lab/gd-lab/table
setup: |
  mkdir -p /home/learner/lab/gd-lab/table
  rm -f /home/learner/lab/gd-lab/table/*.txt
  psql -q -c "DROP TABLE IF EXISTS xg_c, xg_p" 2>/dev/null
hints:
  - 'Generate the customer with 1 + (i % 50) so that every value is a key the parent table holds.'
  - 'Add the keys after the rows are in - one ALTER TABLE can add the primary key and the foreign key together.'
  - 'The bounded random form is 1 + random(0, 49), which needs no subquery at all.'
checks:
  - name: Five thousand orders over fifty customers
    run: cd /home/learner/lab/gd-lab/table && test -s rows.txt && cat rows.txt
    expect: "5000|50|1|50"
  - name: Every order matched
    run: cd /home/learner/lab/gd-lab/table && test -s join.txt && cat join.txt
    expect: "5000"
  - name: The subquery gave them all the same parent
    run: cd /home/learner/lab/gd-lab/table && test -s trap.txt && cat trap.txt
    expect: "1"
  - name: Arithmetic spread them over all fifty
    run: cd /home/learner/lab/gd-lab/table && test -s fixed.txt && cat fixed.txt
    expect: "50"
solution: |
  cd ~/lab/gd-lab/table
  psql -q -c "CREATE TABLE xg_p AS select i as id, 'customer ' || i as name from generate_series(1, 50) i"
  psql -q -c "CREATE TABLE xg_c AS select i as id, 1 + (i % 50) as customer_id, random(1, 500) as cents from generate_series(1, 5000) i"
  psql -q -c "ALTER TABLE xg_p ADD PRIMARY KEY (id)"
  psql -q -c "ALTER TABLE xg_c ADD PRIMARY KEY (id), ADD FOREIGN KEY (customer_id) REFERENCES xg_p (id)"
  psql -tA -F '|' -c "select count(*), count(distinct customer_id), min(customer_id), max(customer_id) from xg_c" > rows.txt
  psql -tA -c "select count(*) from xg_c c join xg_p p on p.id = c.customer_id" > join.txt
  psql -tA -c "select count(distinct p) from (select (select id from xg_p order by random() limit 1) p from generate_series(1, 100)) s" > trap.txt
  psql -tA -c "select count(distinct c) from (select 1 + random(0, 49) as c from generate_series(1, 1000)) s" > fixed.txt
  psql -q -c "DROP TABLE xg_c, xg_p"
  cat rows.txt join.txt trap.txt fixed.txt
```
