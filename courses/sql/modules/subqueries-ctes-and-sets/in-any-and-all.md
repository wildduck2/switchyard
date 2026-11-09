---
id: in-any-and-all
title: "IN, ANY and ALL"
summary: "Comparing one value against a whole set: IN and the = ANY it is defined as, the ALL that requires every member to satisfy the comparison, the NOT IN that returns nothing at all when the set contains a single null, the three-valued logic that explains why, the two rewrites that fix it, what each of the four forms answers over an empty set, and the semi join and anti join the planner builds out of them."
minutes: 20
objectives:
  - Test membership with IN against a list and against a subquery
  - Rewrite IN as = ANY, and say which one accepts an array
  - Use ANY and ALL with comparison operators other than equals
  - Explain why NOT IN over a set containing a null returns no rows at all
  - Fix that with a null filter or with NOT EXISTS
  - State what IN, NOT IN, ANY and ALL return over an empty set
  - Recognise a semi join and an anti join in a plan, and say why NOT IN gets neither
sources:
  - title: "PostgreSQL subquery expressions"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-comparisons.html
resources:
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
    kind: reference
---

`IN` is the first thing most people learn after `=`, and it is also the source of the most
expensive null bug in SQL. This lesson covers the whole family — `IN`, `NOT IN`, `ANY`, `ALL` and
their synonym `SOME` — what each one means, what each returns when the set is empty, what happens
when the set contains a null, and what the planner turns each of them into.

The short version, which the rest of the lesson earns: use `IN` freely, never use `NOT IN` against a
subquery unless you are certain the column cannot be null, and reach for `NOT EXISTS` instead.

## Two tables

Five parts and a list of recalled codes, one of which was never filled in.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS item CASCADE" -c "DROP TABLE IF EXISTS flagged CASCADE" \
  -c "CREATE TABLE item (id int PRIMARY KEY, sku text, qty int)" \
  -c "INSERT INTO item VALUES (1,'aa',5),(2,'bb',12),(3,'cc',7),(4,'dd',3),(5,'ee',20)" \
  -c "CREATE TABLE flagged (sku text)" \
  -c "INSERT INTO flagged VALUES ('bb'),('dd'),(NULL)"
$ psql -q -c "ANALYZE item" -c "ANALYZE flagged"
$ psql -c "select * from item order by id"
 id | sku | qty 
----+-----+-----
  1 | aa  |   5
  2 | bb  |  12
  3 | cc  |   7
  4 | dd  |   3
  5 | ee  |  20
(5 rows)
$ psql -c "select * from flagged"
 sku 
-----
 bb
 dd
 
(3 rows)
```

That blank third row is the null. Remember it.

## IN, and the operator it stands for

With a parenthesised list:

```console runnable
$ psql -tA -F '|' -c "select id, sku from item where sku in ('bb','dd') order by id"
2|bb
4|dd
```

`IN` is defined as `= ANY`. The two are the same operation, and `ANY` additionally accepts an array
where `IN` takes a comma-separated list:

```console runnable
$ psql -tA -F '|' -c "select id, sku from item where sku = any (array['bb','dd']) order by id"
2|bb
4|dd
```

That distinction is worth knowing because the two syntaxes are not interchangeable. Handing `IN` an
array compares a text against a text array and there is no such operator:

```console runnable
$ psql -c "select 1 from item where sku in (array['bb'])"
ERROR:  operator does not exist: text = text[]
LINE 1: select 1 from item where sku in (array['bb'])
                                     ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

When a parameter arrives from application code as one array value, `= ANY` is the form that takes
it, and it is also the form that survives having a single placeholder instead of a list whose
length changes with the input.

Against a subquery, `IN` reads the same way:

```console runnable
$ psql -tA -F '|' -c "select id, sku from item where sku in (select sku from flagged) order by id"
2|bb
4|dd
```

Two rows, which is correct — `bb` and `dd` are flagged. The null in `flagged` did nothing here. Now
negate it.

## NOT IN, and the row that disappears

```console runnable
$ psql -tA -F '|' -c "select id, sku from item where sku not in (select sku from flagged) order by id"
```

Nothing. Not an error, not a warning, just an empty result where `aa`, `cc` and `ee` should be:

```console runnable
$ psql -tA -c "select count(*) from item where sku not in (select sku from flagged)"
0
```

The same happens with a literal list:

```console runnable
$ psql -tA -c "select count(*) from item where sku not in ('bb', null)"
0
```

This is the single most common way to lose rows in SQL, and it is doing exactly what the standard
says it should.

## Why

`x NOT IN (a, b, c)` expands to `x <> a AND x <> b AND x <> c`. Work it out for `aa` against the set
containing `bb`, `dd` and a null:

- `'aa' <> 'bb'` is true.
- `'aa' <> 'dd'` is true.
- `'aa' <> null` is **unknown**, because no comparison with null is ever true or false.

True AND true AND unknown is unknown, and `WHERE` keeps only rows where the condition is true. The
row is discarded. Every row is discarded the same way, except one that actually matches a non-null
member, and that one is discarded because the condition is false.

The positive form survives because `OR` behaves differently. `x IN (a, b, c)` is
`x = a OR x = b OR x = c`, and true OR unknown is true — a real match wins over an unknown:

```console runnable
$ psql -tA -F '|' -c "select 'aa' in ('bb', null), ('aa' in ('bb', null)) is null, 'bb' in ('bb', null), 'aa' not in ('bb', null) is null"
|t|t|t
```

The first column prints as nothing because it is null. Reading across: `aa` in that set is unknown,
which `is null` confirms; `bb` in that set is true despite the null; and `aa NOT IN` that set is
unknown. So `IN` can still answer true, and `NOT IN` can only answer false or unknown. It can never
answer true once a null is in the set.

## The two fixes

Exclude the nulls from the subquery, if that is what you mean:

```console runnable
$ psql -tA -F '|' -c "select id, sku from item where sku not in (select sku from flagged where sku is not null) order by id"
1|aa
3|cc
5|ee
```

Or use `NOT EXISTS`, which asks a different question and is not affected:

```console runnable
$ psql -tA -F '|' -c "select id, sku from item i where not exists (select 1 from flagged f where f.sku = i.sku) order by id"
1|aa
3|cc
5|ee
```

`NOT EXISTS` asks whether any row satisfied the correlated condition. A null in `flagged.sku` makes
the inner comparison unknown, so that inner row does not match, so it contributes nothing — and
contributing nothing is precisely what you want from a row with no code. The condition is about the
existence of rows rather than about a chain of ANDed comparisons, so three-valued logic never gets
the chance to poison the result.

Prefer `NOT EXISTS`. It is correct whether or not the column is nullable, it stays correct when
someone later drops the `NOT NULL`, and as the plans below show it is usually the faster of the
two.

`<> ALL` is the same thing as `NOT IN`, written out, with the same problem:

```console runnable
$ psql -tA -c "select count(*) from item where sku <> all (select sku from flagged)"
0
```

## ANY and ALL with other operators

Both keywords attach to any comparison operator, not just equality. `> ANY` is true when the value
beats at least one member of the set; `> ALL` is true when it beats every one.

```console runnable
$ psql -tA -F '|' -c "select id, sku, qty from item where qty > any (select qty from item where qty < 10) order by id"
1|aa|5
2|bb|12
3|cc|7
5|ee|20
```

The set here is the quantities below ten, which are 5, 7 and 3. Everything above 3 qualifies, so
only `dd` with 3 is left out.

```console runnable
$ psql -tA -F '|' -c "select id, sku, qty from item where qty > all (select qty from item where qty < 10) order by id"
2|bb|12
5|ee|20
```

Same set, and now the value has to beat the largest member, 7. `> ALL` of a set is a way of saying
*greater than the maximum of*, and `> ANY` is *greater than the minimum of*, which is worth
recognising because the aggregate form is often clearer and usually plans better.

`SOME` is an exact synonym for `ANY`. It exists because the standard thought `ANY` read ambiguously
in English:

```console runnable
$ psql -tA -F '|' -c "select 5 = some (array[1,5,9]), 5 = any (array[1,5,9]), 5 <> all (array[1,2,3])"
t|t|t
```

Nulls affect `ANY` and `ALL` the same way they affect `IN` and `NOT IN`, for the same reason. A null
in the set makes one of the ORed or ANDed comparisons unknown, and the whole expression can come
back unknown when nothing else decided it.

## The empty set

All four forms have a defined answer when the set has no members, and two of them surprise people:

```console runnable
$ psql -tA -F '|' -c "select 1 in (select 1 where false), 1 not in (select 1 where false), 1 > all (select 1 where false), 1 > any (select 1 where false)"
f|t|t|f
```

Reading across: `IN` an empty set is false, `NOT IN` an empty set is true, `> ALL` an empty set is
**true**, and `> ANY` an empty set is false.

The `ALL` result is vacuous truth — every member of an empty set satisfies any condition you like,
because there is no member to violate it. The same holds for the other operators:

```console runnable
$ psql -tA -F '|' -c "select 1 = all (select 2 where false), 1 <> all (select 2 where false), 1 < all (select 2 where false)"
t|t|t
```

A value is simultaneously equal to all of nothing and not equal to all of nothing. This matters in
practice when a `> ALL` subquery's `WHERE` happens to match no rows and a filter that was supposed
to be restrictive quietly lets everything through.

## IN does not multiply rows

A join against a table with duplicate keys repeats the left row once per match. `IN` does not, and
that difference is the main reason to reach for it when you only want a membership test.

Add a second `bb` to the flagged list:

```console runnable
$ psql -q -c "INSERT INTO flagged VALUES ('bb')"
$ psql -tA -F '|' -c "select i.id, i.sku from item i join flagged f on f.sku = i.sku order by i.id"
2|bb
2|bb
4|dd
$ psql -tA -F '|' -c "select i.id, i.sku from item i where i.sku in (select sku from flagged) order by i.id"
2|bb
4|dd
```

Three rows against two. The join is not wrong — it is answering a different question, namely which
pairs exist — but if the goal was to filter `item`, the duplicate is a bug that `SELECT DISTINCT`
would then have to paper over. `IN` and `EXISTS` stop at the first match by construction.

## What the planner builds

The names in the plan say which question is being answered. `IN` against a subquery becomes a
**semi join**, which is a join that stops looking after the first match and emits each left row at
most once:

```console runnable
$ psql -tAq -c "explain (costs off) select i.id from item i where i.sku in (select sku from flagged)"
Hash Semi Join
  Hash Cond: (i.sku = flagged.sku)
  ->  Seq Scan on item i
  ->  Hash
        ->  Seq Scan on flagged
```

`EXISTS` with the same correlated condition produces exactly the same node, which is the clearest
possible evidence that the two are the same question written twice:

```console runnable
$ psql -tAq -c "explain (costs off) select i.id from item i where exists (select 1 from flagged f where f.sku = i.sku)"
Hash Semi Join
  Hash Cond: (i.sku = f.sku)
  ->  Seq Scan on item i
  ->  Hash
        ->  Seq Scan on flagged f
```

`NOT EXISTS` becomes an **anti join**, the mirror image, emitting a left row exactly when the right
side had no match:

```console runnable
$ psql -tAq -c "explain (costs off) select i.id from item i where not exists (select 1 from flagged f where f.sku = i.sku)"
Hash Anti Join
  Hash Cond: (i.sku = f.sku)
  ->  Seq Scan on item i
  ->  Hash
        ->  Seq Scan on flagged f
```

And `NOT IN` gets neither:

```console runnable
$ psql -tAq -c "explain (costs off) select i.id from item i where i.sku not in (select sku from flagged)"
Seq Scan on item i
  Filter: (NOT (ANY (sku = (hashed SubPlan 1).col1)))
  SubPlan 1
    ->  Seq Scan on flagged
```

A scan with a filter and a hashed subplan. The planner cannot use an anti join here precisely
because of the null semantics — an anti join would emit the rows that found no match, and `NOT IN`
has to emit nothing at all if a null is present, which is not what an anti join does. The
correctness requirement that makes `NOT IN` surprising is the same one that makes it slow. More on
reading these nodes in [[explain-and-the-planner]], and on the joins themselves in [[joins]].

```quiz
id: ia-in-is-any
question: "What is `x IN (a, b, c)` defined as?"
options:
  - text: "x = ANY of the set, which expands to x = a OR x = b OR x = c"
    correct: true
  - text: "x = ALL of the set, which expands to x = a AND x = b AND x = c"
  - text: "A membership test that is not expressible with comparison operators"
  - text: "A join against a one-column table built from the list"
explain: "IN and = ANY are the same operation. The ORed expansion is what makes IN survive a null in the set while NOT IN does not."
```

```quiz
id: ia-not-in-null
question: "A subquery returns the values bb, dd and one null. What does `sku NOT IN (that subquery)` return for a row whose sku is aa?"
options:
  - text: "Unknown, so the row is discarded"
    correct: true
  - text: "True, since aa is not among the values"
  - text: "False, since the null matches anything"
  - text: "An error about comparing with null"
explain: "NOT IN expands to a chain of ANDed inequalities, and the comparison against the null is unknown. True AND true AND unknown is unknown, and WHERE keeps only rows that are true."
```

```quiz
id: ia-not-in-count
question: "That same query over a five-row table returns how many rows?"
options:
  - text: "Zero, because every row evaluates to unknown or false"
    correct: true
  - text: "Three, the rows that do not match a non-null value"
  - text: "Five, because the null is ignored"
  - text: "It fails with an error"
explain: "No row can ever be true once a null is in the set, so the result is empty. There is no error and no warning, which is what makes this bug expensive."
```

```quiz
id: ia-why-not-exists
question: "Why is NOT EXISTS unaffected by a null in the other table's column?"
options:
  - text: "It asks whether any row matched, and a row whose comparison is unknown simply does not match"
    correct: true
  - text: "Because EXISTS ignores nulls in its subquery by definition"
  - text: "Because the subquery's select list is discarded"
  - text: "Because the planner adds an IS NOT NULL filter automatically"
explain: "The question is about the existence of a matching row rather than about a chain of comparisons that have to all be true. An unknown comparison contributes no match, which is the right answer for a row with no value."
```

```quiz
id: ia-all-empty
question: "What does `x > ALL (an empty set)` return?"
options:
  - text: "True, because no member exists to violate the condition"
    correct: true
  - text: "False, because nothing was greater"
  - text: "Null, because the set had nothing to compare"
  - text: "An error, because ALL requires at least one row"
explain: "This is vacuous truth, and it means a restrictive-looking ALL filter lets everything through when its subquery happens to match nothing. x > ANY of an empty set is false, which is the opposite trap."
```

```quiz
id: ia-any-all-aggregate
question: "What is `qty > ALL (SELECT qty FROM t WHERE ...)` equivalent to?"
options:
  - text: "qty greater than the maximum of that set, except that an empty set makes the ALL form true"
    correct: true
  - text: "qty greater than the minimum of that set"
  - text: "qty greater than the average of that set"
  - text: "qty greater than the count of that set"
explain: "ALL needs the value to beat every member, so the largest one decides. ANY needs it to beat one, so the smallest decides. The aggregate rewrite is often clearer, and its empty-set behaviour is null rather than true."
```

```quiz
id: ia-semi-join
question: "What is a semi join?"
options:
  - text: "A join that emits each left row at most once, as soon as a match is found"
    correct: true
  - text: "A join that keeps unmatched left rows padded with nulls"
  - text: "A join on half of the available keys"
  - text: "A join whose right side is a subquery rather than a table"
explain: "It is what the planner builds from IN and from EXISTS, which is why neither multiplies rows when the right side has duplicates. The mirror image is the anti join, which NOT EXISTS produces."
```

```quiz
id: ia-not-in-plan
question: "Why does the planner not turn NOT IN against a subquery into an anti join?"
options:
  - text: "An anti join emits the rows that found no match, and NOT IN must emit nothing when the set contains a null"
    correct: true
  - text: "Because anti joins only work on indexed columns"
  - text: "Because NOT IN subqueries may return several columns"
  - text: "It does; the plan node is called a Hash Anti Join"
explain: "The two are not equivalent in the presence of nulls, so the planner falls back to a filter over a hashed subplan. The same semantics that make NOT IN surprising also make it the slow option."
```

```mistakes
- mistake: "Writing NOT IN against a subquery on a nullable column"
  fix: "Use NOT EXISTS. It is correct whether or not the column is nullable, it does not break when a NOT NULL constraint is later dropped, and it plans as an anti join rather than a filtered subplan."
- mistake: "Testing NOT IN only against data that happens to have no nulls"
  fix: "The failure arrives with the first null row, and it is silent. Add a null to the fixture in a test, or assert the row count rather than only the shape."
- mistake: "Assuming a null in the set breaks IN as well as NOT IN"
  fix: "It does not. IN expands with OR, so a genuine match still answers true. Only a non-matching value comes back unknown, which is the same as false for a WHERE clause."
- mistake: "Joining to a lookup table purely to filter by membership"
  fix: "A join multiplies the left row once per matching right row. IN and EXISTS are semi joins and emit each left row once, with no DISTINCT needed afterwards."
- mistake: "Forgetting that ALL over an empty set is true"
  fix: "A filter written as greater than ALL of a subquery stops filtering entirely when the subquery matches nothing. Decide what the empty case should mean and test it, or use the aggregate form, which gives null instead."
- mistake: "Passing an array to IN"
  fix: "IN takes a comma-separated list and = ANY takes an array. An array handed to IN raises an error about no operator between the element type and the array type."
- mistake: "Reading = ANY and = ALL as interchangeable emphasis"
  fix: "= ANY is membership. = ALL is true only when every member equals the value, which for a set with two different members is impossible. They are opposite questions, not two spellings of one."
```

## Practice

```task
id: ia-membership
title: "Membership, and the negation that loses every row"
goal: |
  In `/home/learner/lab/subqueries/in`, the setup has created `part (id, code, stock)` with five
  rows and `recall (code)` with four, one of which is null and one of which is a duplicate.

  1. Write `in.txt`: `id|code` for the parts whose code appears in the recall list, in id order.
  2. Write `notin.txt`: one line, the number of parts whose code is not in the recall list, asked
     with NOT IN directly against the subquery. The answer is not three.
  3. Write `fixed.txt`: `id|code` for the parts that really are not recalled, in id order, still
     using NOT IN but with the nulls kept out of the subquery.
  4. Write `exists.txt`: the same three lines, obtained with NOT EXISTS and a correlated condition
     instead.
folder: /home/learner/lab/subqueries/in
setup: |
  mkdir -p /home/learner/lab/subqueries/in
  rm -f /home/learner/lab/subqueries/in/*.txt
  psql -q -c "DROP TABLE IF EXISTS part CASCADE" -c "DROP TABLE IF EXISTS recall CASCADE" \
    -c "CREATE TABLE part (id int PRIMARY KEY, code text, stock int)" \
    -c "INSERT INTO part VALUES (1,'ax',4),(2,'bx',11),(3,'cx',6),(4,'dx',2),(5,'ex',18)" \
    -c "CREATE TABLE recall (code text)" \
    -c "INSERT INTO recall VALUES ('bx'),('dx'),(NULL),('bx')"
  psql -q -c "ANALYZE part" -c "ANALYZE recall"
hints:
  - "IN expands with OR and NOT IN expands with AND, which is the whole difference between them when a null is present."
  - "A subquery can carry its own WHERE clause."
  - "NOT EXISTS takes a correlated subquery whose select list does not matter."
checks:
  - name: "The recalled parts, each once"
    run: cat /home/learner/lab/subqueries/in/in.txt
    expect: |
      2|bx
      4|dx
  - name: "Every row evaluated to unknown"
    run: cat /home/learner/lab/subqueries/in/notin.txt
    expect: "0"
  - name: "The nulls kept out of the set"
    run: cat /home/learner/lab/subqueries/in/fixed.txt
    expect: |
      1|ax
      3|cx
      5|ex
  - name: "The same answer, asked a different way"
    run: cat /home/learner/lab/subqueries/in/exists.txt
    expect: |
      1|ax
      3|cx
      5|ex
solution: |
  cd /home/learner/lab/subqueries/in
  psql -tA -F '|' -c "select id, code from part where code in (select code from recall) order by id" > in.txt
  psql -tA -c "select count(*) from part where code not in (select code from recall)" > notin.txt
  psql -tA -F '|' -c "select id, code from part where code not in (select code from recall where code is not null) order by id" > fixed.txt
  psql -tA -F '|' -c "select id, code from part p where not exists (select 1 from recall r where r.code = p.code) order by id" > exists.txt
  cat in.txt notin.txt fixed.txt exists.txt
```

```task
id: ia-any-and-all
title: "One member, every member, and no members at all"
goal: |
  In `/home/learner/lab/subqueries/anyall`, the setup has created the same two tables.

  1. Write `any.txt`: `id|code|stock` for the parts whose stock beats at least one of the stocks
     below seven, in id order.
  2. Write `all.txt`: `id|code|stock` for the parts whose stock beats every one of those same
     stocks, in id order.
  3. Write `empty.txt`: one line, `a|b|c|d`, the results of asking whether one is in an empty set,
     not in an empty set, greater than all of an empty set, and greater than any of an empty set.
     Build the empty set with a subquery whose WHERE is false.
  4. Write `truth.txt`: one line, `a|b|c|d` — whether the text ax being in the list of bx and null
     is unknown, whether bx being in that same list is true, whether ax not being in it is unknown,
     and whether the same question asked with equals ANY over an array is unknown.
folder: /home/learner/lab/subqueries/anyall
setup: |
  mkdir -p /home/learner/lab/subqueries/anyall
  rm -f /home/learner/lab/subqueries/anyall/*.txt
  psql -q -c "DROP TABLE IF EXISTS part CASCADE" -c "DROP TABLE IF EXISTS recall CASCADE" \
    -c "CREATE TABLE part (id int PRIMARY KEY, code text, stock int)" \
    -c "INSERT INTO part VALUES (1,'ax',4),(2,'bx',11),(3,'cx',6),(4,'dx',2),(5,'ex',18)" \
    -c "CREATE TABLE recall (code text)" \
    -c "INSERT INTO recall VALUES ('bx'),('dx'),(NULL),('bx')"
  psql -q -c "ANALYZE part" -c "ANALYZE recall"
hints:
  - "Greater than ALL of a set is decided by its largest member, and greater than ANY by its smallest."
  - "A subquery with a false WHERE clause returns no rows, which is how you build an empty set inline."
  - "An expression that is unknown is null, so IS NULL is the way to report it as a boolean."
checks:
  - name: "Beating at least one"
    run: cat /home/learner/lab/subqueries/anyall/any.txt
    expect: |
      1|ax|4
      2|bx|11
      3|cx|6
      5|ex|18
  - name: "Beating every one"
    run: cat /home/learner/lab/subqueries/anyall/all.txt
    expect: |
      2|bx|11
      5|ex|18
  - name: "Four answers about nothing"
    run: cat /home/learner/lab/subqueries/anyall/empty.txt
    expect: "f|t|t|f"
  - name: "Three-valued logic, four ways"
    run: cat /home/learner/lab/subqueries/anyall/truth.txt
    expect: "t|t|t|t"
solution: |
  cd /home/learner/lab/subqueries/anyall
  psql -tA -F '|' -c "select id, code, stock from part where stock > any (select stock from part where stock < 7) order by id" > any.txt
  psql -tA -F '|' -c "select id, code, stock from part where stock > all (select stock from part where stock < 7) order by id" > all.txt
  psql -tA -F '|' -c "select 1 in (select 1 where false), 1 not in (select 1 where false), 1 > all (select 1 where false), 1 > any (select 1 where false)" > empty.txt
  psql -tA -F '|' -c "select ('ax' in ('bx', null)) is null, 'bx' in ('bx', null), ('ax' not in ('bx', null)) is null, 'ax' = any (array['bx', null]) is null" > truth.txt
  cat any.txt all.txt empty.txt truth.txt
```

```task
id: ia-plans
title: "Semi, anti, and the one that gets neither"
goal: |
  In `/home/learner/lab/subqueries/plans`, the setup has created the same two tables. The recall
  list contains the code bx twice.

  1. Write `semi.txt`: the number of lines naming a semi join in the plan of a query selecting the
     part ids whose code is in the recall list. Use `explain (costs off)`.
  2. Write `anti.txt`: the number of lines naming an anti join in the plan of the same question
     asked with NOT EXISTS.
  3. Write `filt.txt`: the number of subplan node lines in the plan of the same question asked with
     NOT IN. Count lines that begin with exactly two spaces and the node name.
  4. Write `dup.txt`: one line, `a|b`, the number of rows a join between the two tables on the code
     returns, and the number a membership test with IN returns.
folder: /home/learner/lab/subqueries/plans
setup: |
  mkdir -p /home/learner/lab/subqueries/plans
  rm -f /home/learner/lab/subqueries/plans/*.txt
  psql -q -c "DROP TABLE IF EXISTS part CASCADE" -c "DROP TABLE IF EXISTS recall CASCADE" \
    -c "CREATE TABLE part (id int PRIMARY KEY, code text, stock int)" \
    -c "INSERT INTO part VALUES (1,'ax',4),(2,'bx',11),(3,'cx',6),(4,'dx',2),(5,'ex',18)" \
    -c "CREATE TABLE recall (code text)" \
    -c "INSERT INTO recall VALUES ('bx'),('dx'),(NULL),('bx')"
  psql -q -c "ANALYZE part" -c "ANALYZE recall"
hints:
  - "The node names are written with a space, as two words, at the start of the plan line."
  - "A subplan node line is indented two spaces, below the scan that carries the filter."
  - "A join emits one row per matching pair, and a semi join emits one row per left row at most."
checks:
  - name: "IN plans as a semi join"
    run: cat /home/learner/lab/subqueries/plans/semi.txt
    expect: "1"
  - name: "NOT EXISTS plans as an anti join"
    run: cat /home/learner/lab/subqueries/plans/anti.txt
    expect: "1"
  - name: "NOT IN plans as a filter over a subplan"
    run: cat /home/learner/lab/subqueries/plans/filt.txt
    expect: "1"
  - name: "The join multiplies and the membership test does not"
    run: cat /home/learner/lab/subqueries/plans/dup.txt
    expect: "3|2"
solution: |
  cd /home/learner/lab/subqueries/plans
  psql -tAq -c "explain (costs off) select p.id from part p where p.code in (select code from recall)" | grep -c 'Semi Join' > semi.txt
  psql -tAq -c "explain (costs off) select p.id from part p where not exists (select 1 from recall r where r.code = p.code)" | grep -c 'Anti Join' > anti.txt
  psql -tAq -c "explain (costs off) select p.id from part p where p.code not in (select code from recall)" | grep -c '^  SubPlan' > filt.txt
  psql -tA -F '|' -c "select (select count(*) from part p join recall r on r.code = p.code), (select count(*) from part p where p.code in (select code from recall))" > dup.txt
  cat semi.txt anti.txt filt.txt dup.txt
```
