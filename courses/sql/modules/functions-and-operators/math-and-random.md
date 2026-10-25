---
id: math-and-random
title: "Math and random"
summary: "The mathematical functions of chapter 9.3: the four ways to drop a fraction and the two different rules round follows depending on whether it was handed a numeric or a float, the scale argument only numeric has, integer division and the sign mod takes from its dividend, the exponent operator that quietly returns a float, the log that is base ten with one argument, width_bucket and the two numbers it reserves for out of range, the drift a thousand floating-point tenths accumulate, division by zero as an error here and as a null in MySQL, and random with setseed for a sample you can run twice."
minutes: 25
objectives:
  - Choose between round, trunc, ceil and floor, and say what each does to a negative number
  - Say why round(2.5) is 3 for a numeric and 2 for a double precision
  - Use the scale argument of round and trunc, including a negative one, and say which type has it
  - Predict the type of a division, an exponentiation and a square root before running it
  - Say which way mod takes its sign, and what div does that integer division does not
  - Put a value in a bucket with width_bucket, and handle the two numbers it reserves
  - Show the drift a float sum accumulates, and say when numeric is the only right choice
  - Draw a random number, bound it to a range, and make a sample repeatable with setseed
  - Say what division by zero does here and in the other two engines
sources:
  - title: "PostgreSQL mathematical functions and operators"
    url: https://www.postgresql.org/docs/18/functions-math.html
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
resources:
  - title: "SQLite built-in math functions"
    url: https://www.sqlite.org/lang_mathfunc.html
    kind: reference
    note: "The math functions, which are a compile-time option, and the random that has no seed."
  - title: "MySQL numeric functions and operators"
    url: https://dev.mysql.com/doc/refman/8.4/en/numeric-functions.html
    kind: reference
    note: "RAND with a seed argument, TRUNCATE, DIV, and the null a division by zero returns."
---

Arithmetic is the part of SQL that looks least likely to surprise anyone, which is why it does. `round(2.5)` has two answers in PostgreSQL depending on the type you hand it, `7 / 2` is 3, `2 ^ 10` is a float even though both operands are integers, and a column of money summed as `double precision` will be wrong by a few pennies in a way no test catches until a reconciliation does. This lesson is the chapter on mathematical functions, read with those traps in front of it. The types underneath are [[data-types]]'s subject; here the question is what the functions do with them.

## Four ways to lose a fraction

```console runnable
$ psql -c "select v, round(v), trunc(v), ceil(v), floor(v) from unnest(array[2.5, 3.5, -2.5, 0.5, 1.4999, -0.5]::numeric[]) as v"
   v    | round | trunc | ceil | floor
--------+-------+-------+------+-------
    2.5 |     3 |     2 |    3 |     2
    3.5 |     4 |     3 |    4 |     3
   -2.5 |    -3 |    -2 |   -2 |    -3
    0.5 |     1 |     0 |    1 |     0
 1.4999 |     1 |     1 |    2 |     1
   -0.5 |    -1 |     0 |    0 |    -1
(6 rows)
```

Four different jobs. `round` goes to the nearest, breaking a tie away from zero. `trunc` goes towards zero, which is why it turns both −2.5 and −0.5 into something nearer zero than `floor` does. `ceil` goes up and `floor` goes down, and on a negative number "up" means towards zero. `ceiling` is a second spelling of `ceil`, present because the standard uses it:

```console runnable
$ psql -tAc "select ceiling(2.1::numeric), ceil(2.1::numeric)"
3|3
```

## The same name, two rounding rules

Everything above was `numeric`. Hand the same values to `round` as `double precision` and the ties go the other way:

```console runnable
$ psql -tAc "select round(2.5::double precision), round(3.5::double precision), round(0.5::double precision), round(-2.5::double precision)"
2|4|0|-2
```

2.5 became 2 and 3.5 became 4. That is round-half-to-even, the rule IEEE 754 specifies and the rule the C library implements, and PostgreSQL's float functions hand the work to the C library. `numeric` is PostgreSQL's own code and rounds half away from zero, which is the rule people expect and the rule most financial conventions use. So:

```console runnable
$ psql -tAc "select pg_typeof(round(2.5::numeric))::text, pg_typeof(round(2.5::double precision))::text, pg_typeof(ceil(2.5::numeric))::text, pg_typeof(ceil(2.5::double precision))::text, pg_typeof(trunc(2.5::numeric))::text"
numeric|double precision|numeric|double precision|numeric
```

Each of these functions has a `numeric` version and a `double precision` version, and which one you get is decided by the argument. `round(2.5)` on a bare literal gives 3, because an unadorned decimal literal is `numeric`.

## The scale argument

`round` and `trunc` take a second argument, the number of decimal places to keep. Only the `numeric` versions have it:

```console runnable
$ psql -tAc "select round(1234.5678::numeric, 2), round(1234.5678::numeric, -2)"
1234.57|1200
```

```console runnable
$ psql -tAc "select trunc(1234.5678::numeric, 2), trunc(-1234.5678::numeric, 2), trunc(1234.5678::numeric, -2)"
1234.56|-1234.56|1200
```

A negative scale rounds to the left of the point — to hundreds, here. And there is no two-argument form for floats at all:

```console runnable
$ psql -tAc "select round(1234.5678::double precision, 2)"
ERROR:  function round(double precision, integer) does not exist
LINE 1: select round(1234.5678::double precision, 2)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The usual response to that error is a cast to `numeric`, which is the right answer — but note what it admits. If rounding a value to two places matters, the value should have been `numeric` all along.

Three small functions report and adjust the scale a `numeric` is carrying, which is a property of the value and not only of its display:

```console runnable
$ psql -tAc "select scale(1.2300::numeric), min_scale(1.2300::numeric), trim_scale(1.2300::numeric)::text"
4|2|1.23
```

`scale` is the number of digits stored after the point, `min_scale` the number needed, and `trim_scale` drops the rest.

## Dividing

Division between two integers is integer division, and it truncates — the fraction is gone before you see it:

```console runnable
$ psql -tAc "select 7 / 2 as int_div, 7 % 2 as modulo, 7.0 / 2 as numeric_div, div(7::numeric, 2::numeric) as div_fn, mod(-7, 2) as neg_mod, mod(7, -2) as neg_divisor"
3|1|3.5000000000000000|3|-1|1
```

Four things in that row. `7 / 2` is 3: this is the most common arithmetic bug in SQL, and the fix is to make one operand non-integer. `7.0 / 2` is 3.5 with a long tail of zeroes, because `numeric` division computes to a scale of its own choosing rather than guessing what you wanted. `div` is integer division as a function, for `numeric` arguments where `/` would give you the fraction. And `mod` takes its sign from the dividend, not the divisor: `mod(-7, 2)` is −1 and `mod(7, -2)` is 1. If you are using `mod` to index into a ring buffer or to pick a shard, a negative input lands you outside the range you expected.

`div` and `mod` keep the scale they were given:

```console runnable
$ psql -tAc "select div(10.5::numeric, 3::numeric), mod(10.5::numeric, 3::numeric)"
3|1.5
```

## Powers, roots and logarithms

```console runnable
$ psql -tAc "select 2 ^ 10, 2 ^ 0.5, pg_typeof(2 ^ 10)::text"
1024|1.4142135623730950|double precision
```

Both operands are integers and the answer is a `double precision`. The `^` operator has only a float form, so every exponentiation goes through floating point unless you call `power` with `numeric` arguments. For a value you are going to compare, store or sum, that matters:

```console runnable
$ psql -tAc "select pg_typeof(power(2,10))::text, pg_typeof(power(2::numeric,10))::text, pg_typeof(2^10)::text, pg_typeof(sqrt(2))::text, pg_typeof(sqrt(2::numeric))::text"
double precision|numeric|double precision|double precision|numeric
```

```console runnable
$ psql -tAc "select power(2, 10), sqrt(2), cbrt(27), exp(1), ln(exp(1)), log(100), log(2, 1024)"
1024|1.4142135623730951|3.0000000000000004|2.718281828459045|1|2|10.0000000000000000
```

`cbrt(27)` is 3.0000000000000004, which is what floating point does to a cube root; `cbrt` has no `numeric` version. `log` with one argument is base ten, not base *e* — `ln` is the natural one, and getting these two the wrong way round is a quiet mistake because both return plausible numbers:

```console runnable
$ psql -tAc "select log(1000::numeric), log10(1000::numeric)"
3.0000000000000000|3.0000000000000000
```

`log10` was added as an unambiguous name for the same thing.

## The rest of the chapter

```console runnable
$ psql -tAc "select abs(-7), sign(-7.5::numeric), gcd(42, 56), lcm(4, 6), factorial(10)"
7|-1|14|12|3628800
```

`abs` also has an operator spelling, `@`, which you will meet in old code:

```console runnable
$ psql -tAc "select @ -7, @ -7.5::numeric"
7|7.5
```

`factorial` returns `numeric`, so it does not overflow where an integer would:

```console runnable
$ psql -tAc "select factorial(30)"
265252859812191058636308480000000
```

The trigonometric functions come in two sets, one taking radians and one — with a `d` on the end — taking degrees, which saves a conversion and a rounding error:

```console runnable
$ psql -tAc "select round(sin(pi()/2)::numeric, 6), round(cos(0)::numeric, 6), sind(90), cosd(0), degrees(pi()), round(radians(180)::numeric, 6)"
1.000000|1.000000|1|1|180|3.141593
```

```console runnable
$ psql -tAc "select round(sinh(1)::numeric,6), round(asinh(1)::numeric,6), round(atan2(1,1)::numeric,6), round(atan2d(1,1)::numeric,6)"
1.175201|0.881374|0.785398|45.000000
```

The bit operators are in the same chapter, and work on the integer types:

```console runnable
$ psql -tAc "select 5 & 3, 5 | 3, 5 # 3, ~5, 1 << 4, 256 >> 4"
1|7|6|-6|16|16
```

`#` is exclusive or — not a comment, as it is in some other databases — and `~` is bitwise negation.

## Buckets

`width_bucket` puts a value into one of *n* equal buckets between two bounds, and it is the function behind every histogram you will write:

```console runnable
$ psql -tAc "select width_bucket(3.14::numeric, 0, 10, 5), width_bucket(-1::numeric, 0, 10, 5), width_bucket(11::numeric, 0, 10, 5)"
2|0|6
```

Five buckets, each two wide. 3.14 is in the second. The two numbers either side are reserved: 0 means below the lower bound and *n*+1 means at or above the upper bound, so a histogram over five buckets has seven possible answers and the two extra ones are how you find out your bounds were wrong.

## Where floating point goes wrong

Add a tenth a thousand times, as a float and as a `numeric`:

```console runnable
$ psql -c "select (select sum(0.1::double precision) from generate_series(1,1000)) as float, (select sum(0.1::numeric) from generate_series(1,1000)) as exact"
      float       | exact
------------------+-------
 99.9999999999986 | 100.0
(1 row)
```

A tenth is not representable in binary, so each addition is a little wrong and the errors accumulate. A thousand rows lost 1.4 × 10⁻¹² of a unit; a million rows lose more, and the amount depends on the order the rows were added, which means two runs of the same query over the same data can disagree if the plan changes. The comparison that follows from that is the one everyone has seen:

```console runnable
$ psql -tAc "select (0.1::double precision + 0.2) = 0.3 as float_eq, (0.1::numeric + 0.2) = 0.3 as numeric_eq"
f|t
```

```console runnable
$ psql -tAc "select 0.1::double precision + 0.2"
0.30000000000000004
```

That last output is PostgreSQL printing the shortest decimal that reads back as the same float, which is the behaviour of `extra_float_digits` at its default:

```console runnable
$ psql -tAc "select current_setting('extra_float_digits'), 1::double precision / 3"
1|0.3333333333333333
```

None of this is a reason to avoid `double precision`. It is fast, it is fixed width, and for a measurement — a temperature, a duration, a coordinate — the last bit is below the noise anyway. It is a reason never to put money, quantities or anything that gets summed and compared for equality into it. `numeric` is exact decimal arithmetic at the cost of being stored as digits and computed in software.

A `numeric` with a declared precision and scale rounds on the way in, by the away-from-zero rule, and refuses a value whose integer part does not fit:

```console runnable
$ psql -tAc "select 1.5::numeric(2,0), 2.5::numeric(2,0), (-2.5)::numeric(2,0)"
2|3|-3
```

```console runnable
$ psql -tAc "select 123.4::numeric(3,1)"
ERROR:  numeric field overflow
DETAIL:  A field with precision 3, scale 1 must round to an absolute value less than 10^2.
```

Two more types to watch. `real` is the four-byte float, and mixing it with an integer promotes the whole expression to the eight-byte one:

```console runnable
$ psql -tAc "select pg_typeof(1::real / 3)::text, (1::real / 3)::text, pg_typeof(1::real / 3::real)::text, (1::real / 3::real)::text"
double precision|0.3333333333333333|real|0.33333334
```

And `avg` over integers gives `numeric`, not a float, so an average is exact even when the inputs were counted:

```console runnable
$ psql -tAc "select pg_typeof(avg(g))::text, avg(g) from generate_series(1,10) g"
numeric|5.5000000000000000
```

## Division by zero, and the special values

PostgreSQL raises an error, for every numeric type:

```console runnable
$ psql -tAc "select 1/0"
ERROR:  division by zero
```

```console runnable
$ psql -tAc "select 1.0::double precision / 0"
ERROR:  division by zero
```

The IEEE special values exist as values, and can be written as strings, but no arithmetic produces them — an overflow is an error too:

```console runnable
$ psql -tAc "select 'NaN'::double precision, 'Infinity'::double precision, '-Infinity'::double precision, 'NaN'::numeric"
NaN|Infinity|-Infinity|NaN
```

```console runnable
$ psql -tAc "select '1e308'::double precision * 10"
ERROR:  value out of range: overflow
```

Where PostgreSQL does differ from IEEE is in comparison. IEEE says NaN is equal to nothing, including itself; SQL needs a total order so that indexes and `GROUP BY` work, so PostgreSQL makes NaN equal to NaN and larger than everything else:

```console runnable
$ psql -tAc "select 'NaN'::numeric = 'NaN'::numeric as eq, 'NaN'::double precision = 'NaN'::double precision as feq"
t|t
```

```console runnable
$ psql -tAc "select string_agg(v::text, ',' order by v) from unnest(array['NaN', '1', '-1', '0']::numeric[]) as v"
-1,0,1,NaN
```

## Random

`random()` returns a `double precision` in the range 0 up to but not including 1:

```console runnable
$ psql -tAc "select pg_typeof(random())::text, random() between 0 and 1"
double precision|t
```

It is volatile, which is the catalogue's way of saying it is evaluated once per call and not folded into a constant. That is why it gives a different value per row:

```console runnable
$ psql -tAc "select provolatile from pg_proc where proname = 'random' and pg_get_function_arguments(oid) = ''"
v
```

```console runnable
$ psql -c "select setseed(0.42); select count(distinct r) from (select random() as r from generate_series(1,5)) s"
 setseed
---------

(1 row)

 count
-------
     5
(1 row)
```

`setseed` makes the sequence that follows repeatable within the session. It takes a number from −1 to 1:

```console runnable
$ psql -c "select setseed(0.42); select round(random()::numeric, 6) as a, round(random()::numeric, 6) as b, round(random()::numeric, 6) as c"
 setseed
---------

(1 row)

    a     |    b     |    c
----------+----------+----------
 0.742945 | 0.362471 | 0.936605
(1 row)
```

```console runnable
$ psql -c "select setseed(0.42); select round(random()::numeric, 6) as a, round(random()::numeric, 6) as b, round(random()::numeric, 6) as c"
 setseed
---------

(1 row)

    a     |    b     |    c
----------+----------+----------
 0.742945 | 0.362471 | 0.936605
(1 row)
```

The same three numbers, which is the point: a seeded run is reproducible, so a test that samples rows can be debugged.

```console runnable
$ psql -tAc "select setseed(1.5)"
ERROR:  setseed parameter 1.5 is out of allowed range [-1,1]
```

Since PostgreSQL 17 `random` also takes bounds, which saves the usual `floor(random() * n) + 1` and its off-by-one:

```console runnable
$ psql -tAc "select proname, pg_get_function_arguments(oid) from pg_proc where proname like 'random%' order by proname, 2"
random|
random|min bigint, max bigint
random|min integer, max integer
random|min numeric, max numeric
random_normal|mean double precision DEFAULT 0, stddev double precision DEFAULT 1
```

Both bounds are inclusive, and the `numeric` form takes its scale from the bounds you give it — so `random(0, 1)` on `numeric` arguments of scale zero returns 0 or 1 and nothing between:

```console runnable
$ psql -c "select setseed(0.42); select random(0::numeric, 1::numeric) as zero_scale, random(0.00::numeric, 1.00::numeric) as two_places, random(1, 6) as die"
 setseed
---------

(1 row)

 zero_scale | two_places | die
------------+------------+-----
          1 |       0.46 |   1
(1 row)
```

`random_normal` draws from a normal distribution instead of a flat one, which is what you want when generating test data that should look like real data.

The pattern for a repeatable sample is `setseed` and then `ORDER BY random() LIMIT n`:

```console runnable
$ psql -c "select setseed(0.5); select string_agg(g::text, ',' order by g) from (select g from generate_series(1,20) g order by random() limit 5) s"
 setseed
---------

(1 row)

 string_agg
------------
 3,4,7,8,16
(1 row)
```

That sorts every row to take five, so on a large table it is a way to read the whole thing. For a quick sample of a big table, `TABLESAMPLE` reads only some of the blocks — which [[large-tables]] takes up.

## The other two engines

SQLite's math functions are a compile-time option, present in the build here. `round` returns a float and breaks ties away from zero, and integer division truncates the same way PostgreSQL's does:

```console runnable
$ sqlite3 ":memory:" "select round(2.5), round(3.5), round(-2.5), round(1234.5678,2), 7/2, 7%2, 7.0/2, abs(-7);"
3.0|4.0|-3.0|1234.57|3|1|3.5|7
```

```console runnable
$ sqlite3 ":memory:" "select sqrt(2), pow(2,10), ln(exp(1)), log10(1000), pi(), abs(random()) % 6;"
1.4142135623731|1024.0|1.0|3.0|3.14159265358979|2
```

SQLite's `random()` is a signed 64-bit integer rather than a fraction, and there is no seed for it — a repeatable sample has to be built another way:

```console runnable
$ sqlite3 ":memory:" "select typeof(random()), random() between -9223372036854775808 and 9223372036854775807;"
integer|1
```

MySQL rounds away from zero like PostgreSQL's `numeric`, spells integer division `DIV` and truncation `TRUNCATE`, and seeds its random by passing the seed to the function itself:

```console runnable
$ mysql learner -N -B -e "select round(2.5) as a, round(3.5) as b, round(-2.5) as c, round(1234.5678,2) as d, 7 div 2 as e, 7 % 2 as f, 7/2 as g, truncate(1234.5678,2) as h"
3	4	-3	1234.57	3	1	3.5000	1234.56
```

```console runnable
$ mysql learner -N -B -e "select rand(42) as a, rand(42) as b, floor(1 + rand(42)*6) as die"
0.6629110161800972	0.6629110161800972	4
```

And the one difference that will bite you when porting: a division by zero is not an error there, it is a null.

```console runnable
$ mysql learner -N -B -e "select 1/0 as a, 1 div 0 as b"
NULL	NULL
```

A query that silently produced nulls on MySQL will stop with an error on PostgreSQL, which is better, but it will stop in production rather than in the test that never had a zero in it. Guard the divisor with `nullif(d, 0)` and you get the null on purpose, in both.

```quiz
id: math-round-two-rules
question: "Why does round(2.5) return 3 but round(2.5::double precision) return 2?"
options:
  - text: "The numeric version rounds half away from zero; the float version uses the C library, which rounds half to even"
    correct: true
  - text: "The float version truncates rather than rounding"
  - text: "2.5 cannot be represented exactly as a double, so the value being rounded is slightly below 2.5"
  - text: "The float version rounds towards zero for positive numbers and away from zero for negative ones"
explain: "There are two round functions. The numeric one is PostgreSQL's own code and breaks ties away from zero, which is what most financial conventions want. The float one hands the work to the C library, which follows IEEE 754's round-half-to-even. 2.5 is in fact exactly representable; the difference is the rule, not the representation."
```

```quiz
id: math-int-div
question: "A report divides a count of pennies by 100 to get an amount and shows whole numbers only. The column is integer. What happened?"
options:
  - text: "Integer division truncated the fraction before anything else saw it; one operand needs to be numeric"
    correct: true
  - text: "The division produced a numeric and the display rounded it"
  - text: "PostgreSQL rounds the result of an integer division to the nearest integer"
  - text: "The result is double precision and lost precision in printing"
explain: "Dividing an integer by an integer gives an integer, truncated towards zero — 7 / 2 is 3. Write 100.0, or cast one side, or divide by numeric '100'. This is the most common arithmetic bug in SQL and it produces plausible-looking numbers."
```

```quiz
id: math-mod-sign
question: "mod(-7, 2) is used to pick one of two shards. What does it return, and why does that matter?"
options:
  - text: "-1: mod takes its sign from the dividend, so a negative input lands outside the range 0 to 1"
    correct: true
  - text: "1: mod always returns a non-negative result, as mathematical modulo does"
  - text: "-1, but shard selection is unaffected because the sign is dropped"
  - text: "An error, because mod requires non-negative arguments"
explain: "PostgreSQL's mod follows the sign of the dividend, so mod(-7, 2) is -1 and mod(7, -2) is 1. For an index into n things, wrap it: mod(mod(x, n) + n, n), or use abs on the input first."
```

```quiz
id: math-float-money
question: "A sum over a double precision amount column is off by a fraction of a penny, and the amount it is off by changes between runs. Why does it change?"
options:
  - text: "Each addition rounds, so the accumulated error depends on the order the rows were added — and the plan can change that order"
    correct: true
  - text: "The column is being re-read from disk with a different precision each time"
  - text: "PostgreSQL rounds the printed result differently depending on the number of rows"
  - text: "Parallel workers use a lower precision than the leader"
explain: "A tenth is not representable in binary, so every addition introduces a small error and the total depends on the sequence of additions. A different plan — a different join order, a parallel scan, an index scan instead of a sequential one — adds in a different order and gives a different answer. numeric is exact and order-independent."
```

```quiz
id: math-width-bucket
question: "width_bucket(v, 0, 10, 5) is used to build a histogram. How many distinct values can it return?"
options:
  - text: "Seven: the five buckets, plus 0 for below the lower bound and 6 for at or above the upper one"
    correct: true
  - text: "Five, because values outside the bounds are clamped to the first and last buckets"
  - text: "Five, because values outside the bounds return null"
  - text: "Six: the five buckets, plus one for everything outside the bounds in either direction"
explain: "The two out-of-range answers are distinct and deliberate: 0 for below and n+1 for at or above the top. A histogram that only draws buckets 1 to n silently hides whatever fell outside, so check for 0 and n+1 before trusting the bounds."
```

```quiz
id: math-setseed
question: "A test needs the same five sampled rows on every run. What makes that work?"
options:
  - text: "Call setseed once in the session before the sampling query, then ORDER BY random() LIMIT 5"
    correct: true
  - text: "Pass the seed to random itself, as random(0.42)"
  - text: "Nothing does; random is volatile and cannot be made repeatable"
  - text: "Set the seed with SET random_seed before the query"
explain: "setseed(x), with x between -1 and 1, resets the generator for the rest of the session, so the sequence of random() values that follows is reproducible. The single-argument random(min, max) forms take bounds, not a seed. Note that ORDER BY random() sorts the whole table, so TABLESAMPLE is the tool for a large one."
```

```quiz
id: math-div-zero
question: "A query ported from MySQL starts failing on PostgreSQL with 'division by zero'. What is the smallest honest fix?"
options:
  - text: "Divide by nullif(d, 0), which gives the null MySQL was returning, on purpose"
    correct: true
  - text: "Cast the divisor to double precision, which returns Infinity instead of raising"
  - text: "Wrap the division in coalesce, which turns the error into a zero"
  - text: "Set a parameter so PostgreSQL returns null for a division by zero, as MySQL does"
explain: "MySQL returns NULL for a division by zero; PostgreSQL raises an error for every numeric type, and float division by zero raises too rather than giving Infinity. nullif(d, 0) makes the divisor null when it is zero, and anything divided by null is null — the same result, but written down where a reader can see it. coalesce cannot help: the error happens before it is reached."
```

```mistakes
- **Dividing two integers and expecting a fraction.** `7 / 2` is 3. Make one side `numeric` or a decimal literal — `7 / 2.0` — and check every `/` in a report that shows suspiciously round numbers.
- **Rounding a `double precision` to two places and believing the result.** `round(x::numeric, 2)` works, but the float that went in was already not the number you meant. Money belongs in `numeric` from the column definition onward.
- **Assuming `round` breaks ties the same way everywhere.** `numeric` goes away from zero, `double precision` goes to even. A test fixture full of halves will pass on one type and fail on the other.
- **Using `mod` for a ring index without guarding the sign.** A negative dividend gives a negative result. `mod(mod(x, n) + n, n)` is the wrapped form.
- **Reading `log(x)` as the natural logarithm.** It is base ten here. `ln(x)` is the natural one, and both return numbers that look reasonable.
- **Drawing a histogram from `width_bucket` without handling 0 and *n*+1.** Those two answers mean your bounds did not cover the data, and ignoring them makes the outliers vanish instead of reporting themselves.
- **Expecting `2 ^ 10` to be an integer.** The operator is float-only. `power(2::numeric, 10)` keeps it exact.
- **Expecting `1.0 / 0` to give Infinity because the type is a float.** PostgreSQL raises for every type, and overflow raises too. The special values can only be written as literals.
- **Porting a MySQL query that relied on `1/0` being null.** PostgreSQL stops instead. Write `nullif(d, 0)` so the intent is visible.
- **Leaving `ORDER BY random()` on a large table.** It sorts everything to take a handful. Seed it for repeatability by all means, but reach for `TABLESAMPLE` when the table is big.
```

## Practice

```task
id: math-rounding-table
title: "Two rounding rules and a scale"
goal: |
  In `/home/learner/lab/functions-and-operators/rounding`, record what the rounding functions do.

  1. Write `halves.txt`: one line per value in 2.5, 3.5, -2.5, 0.5, in that order, as
     `value|numeric|float` — the value, `round` of it as `numeric`, and `round` of it as
     `double precision`. Print the value with no trailing zeroes.
  2. Write `scales.txt`: one line, `a|b|c|d`, holding `round(1234.5678, 2)`,
     `round(1234.5678, -2)`, `trunc(1234.5678, 2)` and `trunc(-1234.5678, 2)`, all on `numeric`.
  3. Write `nofn.txt`: the count of lines reporting that no function matches, from attempting
     `round(1234.5678::double precision, 2)`.
  4. Write `edges.txt`: one line, `ceil|floor|trunc|round`, each applied to `-0.5::numeric`.
folder: /home/learner/lab/functions-and-operators/rounding
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/rounding
hints:
  - "`unnest(array[2.5, 3.5, -2.5, 0.5]::numeric[])` keeps the order of the array, and `v::text` prints the literal as written."
  - "The float column needs `v::double precision` inside the call, not a cast of the result."
  - "`psql -c … 2>&1 | grep -c 'No function matches'` counts the error without stopping the script."
checks:
  - name: "The two rules on four halves"
    run: cat /home/learner/lab/functions-and-operators/rounding/halves.txt
    expect: |
      2.5|3|2
      3.5|4|4
      -2.5|-3|-2
      0.5|1|0
  - name: "Scales, including a negative one"
    run: cat /home/learner/lab/functions-and-operators/rounding/scales.txt
    expect: "1234.57|1200|1234.56|-1234.56"
  - name: "No two-argument round for a float"
    run: cat /home/learner/lab/functions-and-operators/rounding/nofn.txt
    expect: "1"
  - name: "Four functions on minus a half"
    run: cat /home/learner/lab/functions-and-operators/rounding/edges.txt
    expect: "0|-1|0|-1"
solution: |
  cd /home/learner/lab/functions-and-operators/rounding
  psql -tA -F '|' -c "select v::text, round(v), round(v::double precision) from unnest(array[2.5, 3.5, -2.5, 0.5]::numeric[]) as v" > halves.txt
  psql -tA -F '|' -c "select round(1234.5678::numeric, 2), round(1234.5678::numeric, -2), trunc(1234.5678::numeric, 2), trunc(-1234.5678::numeric, 2)" > scales.txt
  psql -c "select round(1234.5678::double precision, 2)" 2>&1 | grep -c 'No function matches' > nofn.txt
  psql -tA -F '|' -c "select ceil(-0.5::numeric), floor(-0.5::numeric), trunc(-0.5::numeric), round(-0.5::numeric)" > edges.txt
```

```task
id: math-exact-or-not
title: "Where the pennies go"
goal: |
  In `/home/learner/lab/functions-and-operators/exact`, show the difference between exact and
  floating-point arithmetic.

  1. Write `drift.txt`: one line, `float|exact`, holding the sum of `0.1` over
     `generate_series(1,1000)` as `double precision` and as `numeric`.
  2. Write `compare.txt`: one line, `float_eq|numeric_eq`, holding whether
     `0.1 + 0.2 = 0.3` is true as `double precision` and as `numeric`.
  3. Write `declared.txt`: one line, `a|b|c`, holding `1.5`, `2.5` and `-2.5` each cast to
     `numeric(2,0)`.
  4. Write `overflow.txt`: the count of lines reporting a numeric field overflow, from attempting
     `123.4::numeric(3,1)`.
folder: /home/learner/lab/functions-and-operators/exact
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/exact
hints:
  - "Two scalar subqueries in one select put the two sums on one line."
  - "A negative literal needs parentheses before a cast: `(-2.5)::numeric(2,0)`."
  - "`psql -c … 2>&1 | grep -c 'numeric field overflow'` counts the error."
checks:
  - name: "A thousand tenths"
    run: cat /home/learner/lab/functions-and-operators/exact/drift.txt
    expect: "99.9999999999986|100.0"
  - name: "One of the two comparisons holds"
    run: cat /home/learner/lab/functions-and-operators/exact/compare.txt
    expect: "f|t"
  - name: "A declared scale rounds away from zero"
    run: cat /home/learner/lab/functions-and-operators/exact/declared.txt
    expect: "2|3|-3"
  - name: "An integer part that does not fit"
    run: cat /home/learner/lab/functions-and-operators/exact/overflow.txt
    expect: "1"
solution: |
  cd /home/learner/lab/functions-and-operators/exact
  psql -tA -F '|' -c "select (select sum(0.1::double precision) from generate_series(1,1000)), (select sum(0.1::numeric) from generate_series(1,1000))" > drift.txt
  psql -tA -F '|' -c "select (0.1::double precision + 0.2) = 0.3, (0.1::numeric + 0.2) = 0.3" > compare.txt
  psql -tA -F '|' -c "select 1.5::numeric(2,0), 2.5::numeric(2,0), (-2.5)::numeric(2,0)" > declared.txt
  psql -c "select 123.4::numeric(3,1)" 2>&1 | grep -c 'numeric field overflow' > overflow.txt
```

```task
id: math-seeded-sample
title: "A sample you can run twice"
goal: |
  In `/home/learner/lab/functions-and-operators/random`, make random repeatable and bounded.

  1. Write `seeded.txt`: one line, `a|b|c`, holding three successive `random()` draws rounded to six
     places, after `setseed(0.42)`. `setseed` returns a row of its own, so keep it out of the file.
  2. Write `again.txt` the same way, from a second run of the same two statements.
  3. Write `sample.txt`: after `setseed(0.5)`, the five values that `generate_series(1,20)` yields
     under `order by random() limit 5`, joined with commas in ascending order.
  4. Write `bounds.txt`: one line, `a|b|c`, each either `t` or `f` — whether five hundred draws of
     `random(1, 6)` all land between 1 and 6, whether a draw of `random(0.00, 1.00)` on `numeric`
     has scale 2, and whether `random_normal(10, 0)` is exactly 10.
folder: /home/learner/lab/functions-and-operators/random
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/random
hints:
  - "Two `-c` arguments share one session, so the seed set by the first applies to the second; `tail -n +2` drops setseed's own empty row."
  - "`bool_and(…)` over `generate_series(1,500)` answers a question about every draw in one value."
  - "`scale(…)` reports the digits a numeric is carrying after the point."
checks:
  - name: "Three seeded draws"
    run: cat /home/learner/lab/functions-and-operators/random/seeded.txt
    expect: "0.742945|0.362471|0.936605"
  - name: "The second run agrees with the first"
    run: cmp -s /home/learner/lab/functions-and-operators/random/seeded.txt /home/learner/lab/functions-and-operators/random/again.txt && echo same
    expect: "same"
  - name: "Five sampled values"
    run: cat /home/learner/lab/functions-and-operators/random/sample.txt
    expect: "3,4,7,8,16"
  - name: "Bounds, scale and a zero spread"
    run: cat /home/learner/lab/functions-and-operators/random/bounds.txt
    expect: "t|t|t"
solution: |
  cd /home/learner/lab/functions-and-operators/random
  psql -q -tA -F '|' -c "select setseed(0.42)" -c "select round(random()::numeric,6), round(random()::numeric,6), round(random()::numeric,6)" | tail -n +2 > seeded.txt
  psql -q -tA -F '|' -c "select setseed(0.42)" -c "select round(random()::numeric,6), round(random()::numeric,6), round(random()::numeric,6)" | tail -n +2 > again.txt
  psql -q -tA -c "select setseed(0.5)" -c "select string_agg(g::text, ',' order by g) from (select g from generate_series(1,20) g order by random() limit 5) s" | tail -n +2 > sample.txt
  psql -tA -F '|' -c "select (select bool_and(random(1,6) between 1 and 6) from generate_series(1,500)), scale(random(0.00::numeric, 1.00::numeric)) = 2, random_normal(10, 0) = 10" > bounds.txt
```
