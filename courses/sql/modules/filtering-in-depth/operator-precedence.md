---
id: operator-precedence
title: Operator precedence
summary: "The fourteen levels Postgres groups an expression into, the four that cause almost every real bug, and the two ways to make the server tell you how it read a predicate you are not sure about."
minutes: 30
objectives:
  - Recite the levels that matter, from the cast down to OR
  - Predict how AND and OR group in a WHERE clause with no parentheses
  - Explain why a cast next to a minus sign changes which operator is looked up
  - Use EXPLAIN to read back the grouping the server applied
  - Parenthesize a predicate that reads one way and means another
sources:
  - title: "PostgreSQL operator precedence"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html#SQL-PRECEDENCE
  - title: "PostgreSQL logical operators"
    url: https://www.postgresql.org/docs/18/functions-logical.html
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
resources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: docs
    note: "The command used here as an arbiter rather than a performance tool, because the Filter line prints the grouping the parser chose with every parenthesis in place."
  - title: "MySQL operator precedence"
    url: https://dev.mysql.com/doc/refman/8.4/en/operator-precedence.html
    kind: docs
    note: "The list to compare against the one in this lesson. Two of its entries, the circumflex and the double pipe, mean something entirely different there."
---

## The levels

Fourteen of them, tightest first. This is the whole table, and it is worth reading once properly:

| Level | Operators | Meaning |
| --- | --- | --- |
| 1 | `.` | table and column name separator |
| 2 | `::` | cast |
| 3 | `[` `]` | array element selection |
| 4 | `+` `-` | unary plus and minus |
| 5 | `^` | exponentiation |
| 6 | `*` `/` `%` | multiplication, division, modulo |
| 7 | `+` `-` | addition and subtraction |
| 8 | (anything else) | every other operator, built in or your own |
| 9 | `BETWEEN` `IN` `LIKE` `ILIKE` `SIMILAR` | range and membership |
| 10 | `<` `>` `=` `<=` `>=` `<>` | comparison |
| 11 | `IS` `ISNULL` `NOTNULL` | IS TRUE, IS NULL, IS DISTINCT FROM and the rest |
| 12 | `NOT` | logical negation |
| 13 | `AND` | logical conjunction |
| 14 | `OR` | logical disjunction |

Everything in levels 1 to 8 associates to the left. Level 10 does not associate at all. The rest of this lesson is four places in that table where the answer is not what the eye expects.

## Arithmetic, and the one that is not like mathematics

```console runnable
$ psql -tAc "SELECT 2 + 3 * 4, (2 + 3) * 4, 10 - 5 - 2, 2 ^ 3 ^ 2, (2 ^ 3) ^ 2"
14|20|3|64|64
```

The first three are the school rules. The fourth is not: exponentiation in mathematics associates to the right, so 2 to the power of 3 to the power of 2 is 2 to the power of 9, which is 512. Here it associates to the left like everything else at its level, so it is 8 squared. Postgres documents this and it will not change.

The level above it has the same surprise in it:

```console runnable
$ psql -tAc "SELECT -2 ^ 2, (-2) ^ 2, - 2 ^ 2"
4|4|4
```

Unary minus is level 4 and the exponent is level 5, so the minus binds **tighter**. Mathematics reads the first of those as minus four. Postgres reads all three as the same thing, four. If you want the negative, write `-(2 ^ 2)`.

Integer division truncates toward zero, and the modulo takes the sign of the left operand:

```console runnable
$ psql -tAc "SELECT 7 / 2, (-7) / 2, 7 % 2, (-7) % 2, 7.0 / 2"
3|-3|1|-1|3.5000000000000000
```

The last column is a reminder that the division is only integer division because both sides were integers. One decimal point anywhere changes the operator that gets chosen.

```console runnable
$ psql -tAc "SELECT -7 % 2, -(7 % 2), 2 * -3, 2 - -3"
-1|-1|-6|5
```

## The cast binds tighter than anything

It is level 2, so it happens before the minus sign at level 4:

```console runnable
$ psql -c "SELECT -1::text"
ERROR:  operator does not exist: - text
LINE 1: SELECT -1::text
               ^
HINT:  No operator matches the given name and argument type. You might need to add an explicit type cast.
```

The parser read that as the negation of the string `1`, looked for an operator that negates text, and found none. Write `(-1)::text` for the string holding minus one. The same thing happens one level further out:

```console runnable
$ psql -c "SELECT 1 + 2::text"
ERROR:  operator does not exist: integer + text
LINE 1: SELECT 1 + 2::text
                 ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

Over a column, the cast happening first is usually exactly what you want, and the expression is only surprising when the type cannot take the operator:

```console runnable
$ psql -q -c "CREATE TABLE orders (id int, city text, amount numeric)" -c "INSERT INTO orders VALUES (1,'fes',500),(2,'fes',50),(3,'rabat',500),(4,'rabat',50)"
```

```console runnable
$ psql -tAc "SELECT -amount::int FROM orders WHERE id = 1"
-500
```

## Every other operator outranks every comparison

Level 8 is a single line in the table and it holds everything that is not named anywhere else, from concatenation to the array containment operators to whatever you define yourself. All of it binds tighter than `=`:

```console runnable
$ psql -tAc "SELECT 'a' || 'b' = 'ab', 1 + 2 || '3', pg_typeof(1 + 2 || '3')"
t|33|text
```

```console runnable
$ psql -tAc "SELECT 1 + 2 = 3, '{1,2}'::int[] @> '{1}'::int[] AND true"
t|t
```

That is why a predicate made of operators almost never needs parentheses around its own operands, and the useful consequence is that a custom operator you write will slot in at this level without you having to think about it.

Comparison, at level 10, does not associate at all:

```console runnable
$ psql -c "SELECT 1 < 2 < 3"
ERROR:  syntax error at or near "<"
LINE 1: SELECT 1 < 2 < 3
                     ^
```

Older servers accepted that and read it as `(1 < 2) < 3`, comparing a boolean to a number. Version 9.5 made the comparisons nonassociative so that the chained form is a syntax error instead of a confusing result, and this is one of the few places where Postgres deliberately broke a query that used to run.

## IS binds tighter than NOT

This is the one that reads most wrongly:

```console runnable
$ psql -tAc "SELECT NOT NULL IS NULL, (NOT NULL) IS NULL"
f|t
```

`IS NULL` is level 11 and `NOT` is level 12, so the first expression is `NOT (NULL IS NULL)`, which is the negation of true. The second one negates the null first, which gives a null, and then asks whether that is null, which it is. The same ordering makes the next line read backwards from how it looks:

```console runnable
$ psql -tAc "SELECT NULL IS FALSE, 1 = 2 IS FALSE, NOT 1 = 2 IS FALSE"
f|t|f
```

The second is `(1 = 2) IS FALSE`, which is true because the comparison is false. The third puts the `NOT` outside all of it. Write the parentheses in anything that mixes `NOT` with an `IS`, every time. Nobody reads that correctly on the first pass, including the person who wrote it.

For the record, `IS NOT NULL` is a single operator at level 11 and is not a `NOT` at all, which is why it needs no parentheses:

```console runnable
$ psql -tAc "SELECT 1 IS NOT NULL, NULL IS DISTINCT FROM 1, NOT NULL IS DISTINCT FROM 1"
t|t|f
```

## AND binds tighter than OR

The last two levels, and the only ones that cost real money:

```console runnable
$ psql -tAc "SELECT true OR false AND false, (true OR false) AND false"
t|f
```

Over a table, with four rows and two cities:

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100 ORDER BY id"
1
2
3
```

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE (city = 'fes' OR city = 'rabat') AND amount > 100 ORDER BY id"
1
3
```

The first query means every order from Fes, plus the large ones from Rabat. Almost everybody who writes it means the second. Row 2 is a fifty dirham order from Fes, and it is in the first result because the amount was never consulted for it.

There is nothing clever to say about this. The fix is parentheses, always, whenever `AND` and `OR` appear in the same predicate, even where they are not needed. The grouping is not the problem; reading it off the page six months later is.

## Make the server tell you

When a predicate is long enough that you are not sure, ask the planner. `EXPLAIN` prints the filter with every parenthesis in place:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100"
                                         QUERY PLAN                                         
--------------------------------------------------------------------------------------------
 Seq Scan on orders
   Filter: ((city = 'fes'::text) OR ((city = 'rabat'::text) AND (amount > '100'::numeric)))
(2 rows)
```

That is the answer, in the server's own words, for free, and it needs no sample data to be meaningful. [[explain-and-the-planner]] is about the rest of what this command prints.

A view is less helpful than it looks, because the stored definition is printed back in the same shape it was written:

```console runnable
$ psql -q -c "CREATE VIEW v AS SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100"
```

```console runnable
$ psql -tAc "SELECT pg_get_viewdef('v', true)"
 SELECT id
   FROM orders
  WHERE city = 'fes'::text OR city = 'rabat'::text AND amount > 100::numeric;
```

The casts have been made explicit but the parentheses have not been added, so the ambiguity that was in your query is still in the catalog. Use the plan, not the view definition.

The planner also rewrites a negated group, which is worth seeing once:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM orders WHERE NOT (city = 'fes' OR amount > 100)"
                            QUERY PLAN                            
------------------------------------------------------------------
 Seq Scan on orders
   Filter: ((city <> 'fes'::text) AND (amount <= '100'::numeric))
(2 rows)
```

That is De Morgan's law applied for you, so that each half can be matched against an index. It is a safe rewrite for the planner because it keeps the three-valued logic intact, which is more than most hand rewrites manage.

## BETWEEN eats an AND

`BETWEEN` is at level 9, and the `AND` inside it is part of its own syntax rather than the logical operator:

```console runnable
$ psql -tAc "SELECT 3 BETWEEN 1 AND 5, 3 BETWEEN 1 AND 5 AND true"
t|t
```

The second expression has two `AND` tokens that mean different things, and the parser sorts that out by taking the first one as part of the `BETWEEN`. It only becomes visible when the thing after the second one is not a boolean:

```console runnable
$ psql -c "SELECT 3 BETWEEN 1 AND 5 AND 2"
ERROR:  argument of AND must be type boolean, not type integer
LINE 1: SELECT 3 BETWEEN 1 AND 5 AND 2
                                     ^
```

The caret is under the 2, which is the server saying it had already finished reading the `BETWEEN` and was looking for the right operand of a logical `AND`. Because the upper bound of a `BETWEEN` is parsed at a tighter level than `AND`, a bound that is itself a logical expression has to be parenthesized.

## Where the missing value comes back in

Precedence decides the shape of a predicate, and the shape decides which rows a null falls out of:

```console runnable
$ psql -q -c "UPDATE orders SET city = NULL WHERE id = 4"
```

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE city <> 'fes' ORDER BY id"
3
```

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE city <> 'fes' OR city IS NULL ORDER BY id"
3
4
```

```console runnable
$ psql -tAc "SELECT id FROM orders WHERE NOT (city = 'fes' AND amount > 100) ORDER BY id"
2
3
4
```

Row 4 now has no city. It is missing from the first result, because the comparison is unknown and WHERE keeps only what is true. It comes back in the second, which asks for the missing case directly. And it is in the third because an unknown AND a false is false, whose negation is true. Three predicates that a reader would call equivalent, giving three different answers, and the only difference between them is where the parentheses and the `NOT` went.

## The other two engines

SQLite's table is close enough to be safe:

```console runnable
$ sqlite3 ":memory:" "SELECT 2 + 3 * 4, 7/2, -7/2, 7%2, 'a' || 'b', 1 OR 0 AND 0;"
14|3|-3|1|ab|1
```

MySQL's is not, and the two differences are both in characters this lesson has used:

```console runnable
$ mysql learner -N -B -e "SELECT 2 + 3 * 4, 7 DIV 2, 7/2, 2 ^ 3, 1 || 0, 1 OR 0 AND 0"
14	3	3.5000	1	1	1
```

Its slash is never integer division, so 7 over 2 is 3.5 and the integer form has its own keyword. Its circumflex is a bitwise exclusive or, so 2 raised to 3 is not 8 but 1, which is 2 xor 3. And its double pipe is a logical or rather than concatenation, so the fifth column is 1 and not the string `10`. A query that uses `^` or `||` means something different in each engine, and no amount of parenthesizing will save it.

```quiz
id: precedence-and-or
question: "Which rows does `WHERE city = 'fes' OR city = 'rabat' AND amount > 100` return?"
options:
  - text: Every order from Fes, plus the orders over a hundred from Rabat
    correct: true
    why: AND is level 13 and OR is level 14, so the AND groups first and the amount is only consulted for the Rabat half.
  - text: The orders over a hundred from either city
    why: That is the parenthesized version, and it is what almost everybody means by the unparenthesized one.
  - text: Every order from either city
    why: The amount condition does apply, to one of the two halves.
  - text: It is a syntax error without parentheses
    why: It is perfectly legal, which is the problem.
explain: Parenthesize any predicate that mixes AND with OR, including when the grouping you want is the one you would get anyway.
```

```quiz
id: precedence-not-is
question: "`SELECT NOT NULL IS NULL` returns false. Why?"
options:
  - text: IS NULL is a tighter level than NOT, so the expression is the negation of a true value
    correct: true
    why: Level 11 beats level 12, so the IS NULL applies to the literal and the NOT applies to the result.
  - text: NOT of a null is a null, and a null is null, so it should be true
    why: That is `(NOT NULL) IS NULL`, which does return true. The parentheses are the whole difference.
  - text: NULL IS NULL is false
    why: It is true. IS NULL is the one test that always answers true or false.
  - text: NOT cannot be applied to a null at all
    why: It can, and the result is a null.
explain: Anything mixing NOT with an IS test gets explicit parentheses. There is no reading of that line that is obvious to a reviewer.
```

```quiz
id: precedence-cast-minus
question: "Why does `SELECT -1::text` fail with `operator does not exist: - text`?"
options:
  - text: The cast is level 2 and the unary minus is level 4, so the string is produced first and then negated
    correct: true
    why: The parser looks for an operator that negates text, and there is none.
  - text: Postgres cannot cast a negative number to text
    why: It can. `(-1)::text` is the string holding minus one.
  - text: The minus sign is part of the literal, so the cast sees the string minus one
    why: If that were so the expression would succeed. The error proves the cast bound tighter.
  - text: text has no unary operators at all
    why: True, but the point is which operand the minus was given, not what text supports.
explain: The same rule is usually invisible, because casting a column and then negating it is what you wanted anyway. It only surfaces when the cast target has no such operator.
```

```mistakes
- **Mixing AND and OR without parentheses.** It is legal, it groups the AND first, and it is the most common wrong query in SQL.
- **Reading `-2 ^ 2` as mathematics would.** Unary minus binds tighter here, so the answer is 4.
- **Expecting `^` to associate to the right.** It associates to the left, so 2 to the 3 to the 2 is 64.
- **Writing `NOT x IS NULL` and meaning `(NOT x) IS NULL`.** IS binds tighter. Parenthesize.
- **Chaining comparisons.** `a < b < c` is a syntax error since 9.5, and was a wrong answer before that.
- **Putting a logical expression in the upper bound of a BETWEEN.** The bound is parsed at a tighter level, so it needs its own parentheses.
- **Trusting a view definition to show the grouping.** It prints the shape you wrote. EXPLAIN prints the shape the parser built.
- **Carrying `^` or `||` to MySQL.** There they are exclusive or and logical or.
```

## Practice

```task
id: precedence-arithmetic-levels
title: Five expressions, no parentheses
goal: |
  The button below empties the working folder. No table is needed.

  Write one file, `math.txt`, holding five bare lines, one per expression, each the value the server returns. Write the expressions exactly as given, without adding parentheses:

  - `2 + 3 * 4`
  - `2 ^ 3 ^ 2`
  - `-2 ^ 2`
  - `(-7) / 2`
  - `(-7) % 2`

  Then write a second file, `fixed.txt`, holding one line: the value of the third expression written so that it means what mathematics would mean by it, which is the negative of two squared.
folder: /home/learner/lab/filtering-in-depth/levels
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/levels
  rm -f /home/learner/lab/filtering-in-depth/levels/*.txt
hints:
  - 'Five separate -tAc queries appended to the file is the simplest way, and a single query with five columns is not what the file should hold.'
  - 'Exponentiation associates to the left here, unlike in mathematics.'
  - 'The unary minus is a tighter level than the exponent, so getting the mathematical reading means parenthesizing the power.'
checks:
  - name: The five values are the ones the server gives
    run: cd /home/learner/lab/filtering-in-depth/levels && test -s math.txt && cat math.txt
    expect: |
      14
      64
      4
      -3
      -1
  - name: The negative of two squared needed its own parentheses
    run: cd /home/learner/lab/filtering-in-depth/levels && test -s fixed.txt && test "$(cat fixed.txt)" = "$(psql -tAc "SELECT -(2 ^ 2)")" && cat fixed.txt
    expect: "-4"
solution: |
  cd ~/lab/filtering-in-depth/levels
  psql -tAc "SELECT 2 + 3 * 4" > math.txt
  psql -tAc "SELECT 2 ^ 3 ^ 2" >> math.txt
  psql -tAc "SELECT -2 ^ 2" >> math.txt
  psql -tAc "SELECT (-7) / 2" >> math.txt
  psql -tAc "SELECT (-7) % 2" >> math.txt
  psql -tAc "SELECT -(2 ^ 2)" > fixed.txt
  cat math.txt fixed.txt
```

```task
id: precedence-fix-the-predicate
title: The predicate that means something else
goal: |
  The button below empties a second folder and creates `orders (id, city, amount)` with six rows in two cities.

  A report is supposed to list the orders over a hundred from either city, and it was written as

  `SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100 ORDER BY id`

  Write three files, as bare lines:

  - `wrong.txt`: the ids that query returns.
  - `right.txt`: the ids the report was supposed to list, from the same query with parentheses added and nothing else changed.
  - `filter.txt`: one line, the Filter line of `EXPLAIN (COSTS OFF)` for the original query, with the leading spaces removed, which is the server's own reading of how it grouped.
folder: /home/learner/lab/filtering-in-depth/predicate
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/predicate
  rm -f /home/learner/lab/filtering-in-depth/predicate/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int, city text, amount numeric)" \
    -c "INSERT INTO orders VALUES (1,'fes',500),(2,'fes',50),(3,'rabat',500),(4,'rabat',50),(5,'fes',101),(6,'rabat',100)"
hints:
  - 'AND is a tighter level than OR, so the unparenthesized query groups the city test for Rabat with the amount test.'
  - 'The parentheses go around the two city tests, not around the amount test.'
  - 'A plan taken with -tA has no leading spaces on the first line but does on the second; sed can take them off.'
checks:
  - name: The original query lets the small Fes orders through
    run: cd /home/learner/lab/filtering-in-depth/predicate && test -s wrong.txt && test "$(cat wrong.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100 ORDER BY id")" && cat wrong.txt
    expect: |
      1
      2
      3
      5
  - name: The parenthesized query is the report that was wanted
    run: cd /home/learner/lab/filtering-in-depth/predicate && test -s right.txt && test "$(cat right.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE (city = 'fes' OR city = 'rabat') AND amount > 100 ORDER BY id")" && cat right.txt
    expect: |
      1
      3
      5
  - name: The plan shows where the parentheses went
    run: cd /home/learner/lab/filtering-in-depth/predicate && test -s filter.txt && cat filter.txt
    expect: "Filter: ((city = 'fes'::text) OR ((city = 'rabat'::text) AND (amount > '100'::numeric)))"
solution: |
  cd ~/lab/filtering-in-depth/predicate
  psql -tAc "SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100 ORDER BY id" > wrong.txt
  psql -tAc "SELECT id FROM orders WHERE (city = 'fes' OR city = 'rabat') AND amount > 100 ORDER BY id" > right.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM orders WHERE city = 'fes' OR city = 'rabat' AND amount > 100" | sed -n '2p' | sed 's/^ *//' > filter.txt
  cat wrong.txt right.txt filter.txt
```

```task
id: precedence-not-and-the-missing-value
title: Three readings of one NOT
goal: |
  The button below empties a third folder and creates `orders (id, city, amount)` with six rows, the last of which has no city at all.

  Write four files, each holding the ids the predicate returns, in id order, as bare lines. Use the same `SELECT id FROM orders WHERE ... ORDER BY id` shape for all four:

  - `a.txt`: `NOT city = 'fes' AND amount > 100`
  - `b.txt`: `NOT (city = 'fes' AND amount > 100)`
  - `c.txt`: `NOT (city = 'fes' OR amount > 100)`
  - `d.txt`: `city <> 'fes' OR city IS NULL`

  Write the predicates exactly as given. No two of the four files hold the same set of ids, and working out why before you run them is the point of the task.
folder: /home/learner/lab/filtering-in-depth/negation
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/negation
  rm -f /home/learner/lab/filtering-in-depth/negation/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int, city text, amount numeric)" \
    -c "INSERT INTO orders VALUES (1,'fes',500),(2,'fes',50),(3,'rabat',500),(4,'rabat',50),(5,'rabat',101),(6,NULL,500)"
hints:
  - 'NOT is a looser level than the comparison, so in the first predicate it applies only to the city test.'
  - 'A comparison against a missing value is unknown, and WHERE keeps only what is true, so the row with no city disappears from most of these.'
  - 'An unknown AND a false is false, whose negation is true, which puts one row back in.'
checks:
  - name: NOT binds to the comparison only
    run: cd /home/learner/lab/filtering-in-depth/negation && test -s a.txt && test "$(cat a.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE NOT city = 'fes' AND amount > 100 ORDER BY id")" && cat a.txt
    expect: |
      3
      5
  - name: Negating the group lets the small orders and the missing city through
    run: cd /home/learner/lab/filtering-in-depth/negation && test -s b.txt && test "$(cat b.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE NOT (city = 'fes' AND amount > 100) ORDER BY id")" && cat b.txt
    expect: |
      2
      3
      4
      5
  - name: Negating an OR keeps only the row that fails both halves
    run: cd /home/learner/lab/filtering-in-depth/negation && test -s c.txt && test "$(cat c.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE NOT (city = 'fes' OR amount > 100) ORDER BY id")" && cat c.txt
    expect: "4"
  - name: Asking for the missing value brings its row back
    run: cd /home/learner/lab/filtering-in-depth/negation && test -s d.txt && test "$(cat d.txt)" = "$(psql -tAc "SELECT id FROM orders WHERE city <> 'fes' OR city IS NULL ORDER BY id")" && cat d.txt
    expect: |
      3
      4
      5
      6
solution: |
  cd ~/lab/filtering-in-depth/negation
  psql -tAc "SELECT id FROM orders WHERE NOT city = 'fes' AND amount > 100 ORDER BY id" > a.txt
  psql -tAc "SELECT id FROM orders WHERE NOT (city = 'fes' AND amount > 100) ORDER BY id" > b.txt
  psql -tAc "SELECT id FROM orders WHERE NOT (city = 'fes' OR amount > 100) ORDER BY id" > c.txt
  psql -tAc "SELECT id FROM orders WHERE city <> 'fes' OR city IS NULL ORDER BY id" > d.txt
  cat a.txt b.txt c.txt d.txt
```
