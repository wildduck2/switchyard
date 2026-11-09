---
id: collations-and-case
title: Collations and case
summary: "What decides the order text sorts in, the four providers this server has collations from, the three ways to compare without regard to case and what each one costs an index, and the one setting that makes MySQL answer a comparison differently from the other two engines."
minutes: 35
objectives:
  - Find out which collation a database and a column use
  - Sort the same rows in two collations and explain the difference
  - Write COLLATE in each of the four places it is allowed
  - Compare text without regard to case three ways, and pick between them
  - Say what a nondeterministic collation cannot do, and what an index built in one collation cannot answer
sources:
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
  - title: "PostgreSQL CREATE COLLATION"
    url: https://www.postgresql.org/docs/18/sql-createcollation.html
  - title: "PostgreSQL citext"
    url: https://www.postgresql.org/docs/18/citext.html
resources:
  - title: "PostgreSQL character set support and locale providers"
    url: https://www.postgresql.org/docs/18/charset.html
    kind: docs
    note: "Where the four providers are described, including the builtin one that version 17 added and the reasons to prefer ICU over the operating system's libc for anything that has to be stable across machines."
  - title: "MySQL character sets, collations and the _ci suffix"
    url: https://dev.mysql.com/doc/refman/8.4/en/charset-general.html
    kind: docs
    note: "The default collation there ends in ci for case-insensitive, which is why a query that moves between MySQL and Postgres changes its answer rather than failing."
---

## What this database sorts by

```console runnable
$ psql -tAc "SELECT datcollate, datctype, datlocprovider FROM pg_database WHERE datname = current_database()"
C.UTF-8|C.UTF-8|c
```

Three facts about every database, fixed when it was created. The first says how text compares, the second how character classification works, so what counts as a letter and what `upper` does, and the third which provider supplies them. This one is `C.UTF-8` from libc, which means comparison by byte value.

There used to be server settings with these names, and asking for them now gets you a flat refusal:

```console runnable
$ psql -c "SHOW lc_collate"
ERROR:  unrecognized configuration parameter "lc_collate"
```

They were read-only views of the database's own properties and were removed, so the catalog above is the only place to look. Changing them means creating another database, which [[databases-and-tablespaces]] covers.

## Four providers, nine hundred collations

```console runnable
$ psql -tAc "SELECT collprovider, count(*) FROM pg_collation GROUP BY 1 ORDER BY 1"
b|3
c|3
d|1
i|908
```

`b` is the builtin provider, `c` is the operating system's libc, `d` is the one placeholder that means whatever the database was created with, and `i` is ICU, the Unicode library Postgres is built against. The ICU set is the interesting one, and it is large because it holds a collation per locale:

```console runnable
$ psql -tAc "SELECT collname FROM pg_collation WHERE collprovider = 'i' AND collname LIKE 'en%' ORDER BY 1 LIMIT 6"
en-001-x-icu
en-150-x-icu
en-AE-x-icu
en-AG-x-icu
en-AI-x-icu
en-AS-x-icu
```

What libc offers, by contrast, is whatever locales happen to be generated on the machine:

```console runnable
$ psql -tAc "SELECT collname FROM pg_collation WHERE collprovider = 'c' ORDER BY 1"
C
C.utf8
POSIX
```

Three, on this machine, because it is a small image with no extra locales installed. That is the argument for ICU in one line: a query that sorts with `en-US-x-icu` sorts the same way on every machine this server runs on, and a query that sorts with a libc locale sorts the way that machine was built.

The named collations worth knowing:

```console runnable
$ psql -tAc "SELECT collname, collprovider, collisdeterministic FROM pg_collation WHERE collname IN ('C','POSIX','ucs_basic','unicode','pg_c_utf8','default') ORDER BY 1"
C|c|t
POSIX|c|t
default|d|t
pg_c_utf8|b|t
ucs_basic|b|t
unicode|i|t
```

`C` and `POSIX` are the same thing and mean byte order. `ucs_basic` is the standard's name for sorting by code point, and `unicode` is ICU's root locale, which is the closest thing to a language-neutral human order. The builtin provider also offers `pg_unicode_fast`:

```console runnable
$ psql -tAc "SELECT collname, collprovider FROM pg_collation WHERE collprovider = 'b' ORDER BY 1"
pg_c_utf8|b
pg_unicode_fast|b
ucs_basic|b
```

Those are compiled into the server rather than coming from a library, so they cannot change under you when the operating system is upgraded. That is their whole purpose, and it is a real problem they solve: an index built under one version of libc and read under another can be in the wrong order.

## The same four strings, two orders

```console runnable
$ psql -tAc "SELECT x FROM (VALUES ('a'),('B'),('b'),('A')) v(x) ORDER BY x"
A
B
a
b
```

```console runnable
$ psql -tAc "SELECT x FROM (VALUES ('a'),('B'),('b'),('A')) v(x) ORDER BY x COLLATE unicode"
a
A
b
B
```

The first is byte order, where every capital letter comes before every small one, because in ASCII they do. The second is what a reader expects, where case is a tiebreaker rather than the primary key. Neither is wrong; they answer different questions. The pairwise comparisons say the same thing more sharply:

```console runnable
$ psql -tAc "SELECT 'a' < 'B', 'a' < 'B' COLLATE unicode, 'Z' < 'a', 'Z' < 'a' COLLATE unicode"
f|t|t|f
```

Two of those four flip. Any report that sorts names, any paging query that compares a key to a bookmark, and any test that asserts an order is reading one of these two columns, and nothing in the query says which.

## Where COLLATE can go

Four places. On an expression, which is what every fence above has used. In an ORDER BY, which is the same thing. On a column, where it becomes the column's own default:

```console runnable
$ psql -c "CREATE COLLATION ci (provider = icu, locale = 'und-u-ks-level2', deterministic = false)"
CREATE COLLATION
```

```console runnable
$ psql -q -c "CREATE TABLE names (id int, n text COLLATE ci)" -c "INSERT INTO names SELECT g, 'Name' || g FROM generate_series(1,5000) g" -c "CREATE INDEX names_n_idx ON names (n)" -c "ANALYZE names"
```

```console runnable
$ psql -tAc "SELECT a.attname, c.collname FROM pg_attribute a JOIN pg_collation c ON c.oid = a.attcollation WHERE a.attrelid = 'names'::regclass AND a.attnum > 0"
n|ci
```

And on an index, which is the one most people never think of and which the last section of this lesson is about.

That `CREATE COLLATION` is worth reading closely. The provider is ICU, the locale is ICU's root with one option set, `ks-level2`, meaning compare at the second level and so ignore case, and `deterministic = false` says that two different strings may now compare equal. A collation that declares strings equal when their bytes differ has to be marked that way, because a good deal of the server depends on equal values being interchangeable.

## Case-insensitive, three ways

The collation above is the first way, and it works on the comparison operator itself:

```console runnable
$ psql -tAc "SELECT 'ABC' = 'abc' COLLATE ci, 'ABC' = 'abc'"
t|f
```

```console runnable
$ psql -tAc "SELECT id FROM names WHERE n = 'NAME42'"
42
```

Nothing in that query mentions case, and the index is still used, because the index was built in the column's collation:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM names WHERE n = 'name42'"
              QUERY PLAN               
---------------------------------------
 Index Scan using names_n_idx on names
   Index Cond: (n = 'name42'::text)
(2 rows)
```

The second way is the `citext` type, which is a text type whose comparison operators fold case for you:

```console runnable
$ psql -c "CREATE EXTENSION IF NOT EXISTS citext"
CREATE EXTENSION
```

```console runnable
$ psql -q -c "CREATE TABLE ct (n citext)" -c "INSERT INTO ct VALUES ('Ana'),('BEN')"
```

```console runnable
$ psql -tAc "SELECT n FROM ct WHERE n = 'ana'"
Ana
```

```console runnable
$ psql -tAc "SELECT 'Ana'::citext = 'ana', 'Ana'::citext LIKE 'a%', pg_typeof('a'::citext || 'b')"
t|t|text
```

The last column is the catch: concatenating a `citext` gives plain `text` back, so a case-insensitive value can quietly lose that property in the middle of an expression. The extension's own documentation recommends the nondeterministic collation above for new work, and `citext` remains the answer when a single column has to behave this way in an older database or one where you cannot create a collation.

The third way is to fold the case yourself and index the folded value:

```console runnable
$ psql -q -c "CREATE TABLE lw (n text)" -c "INSERT INTO lw SELECT 'Name' || g FROM generate_series(1,5000) g" -c "CREATE INDEX lw_lower ON lw (lower(n))" -c "ANALYZE lw"
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT n FROM lw WHERE lower(n) = lower('NAME42')"
                QUERY PLAN                 
-------------------------------------------
 Index Scan using lw_lower on lw
   Index Cond: (lower(n) = 'name42'::text)
(2 rows)
```

Both sides are folded, the index holds the folded value, and the comparison is an ordinary deterministic one. Compare that with the lazy version of the same intent:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT n FROM lw WHERE n ILIKE 'name42'"
            QUERY PLAN            
----------------------------------
 Seq Scan on lw
   Filter: (n ~~* 'name42'::text)
(2 rows)
```

`ILIKE` with no wildcards in it is an equality test wearing a disguise, and it reads the whole table. If a column is compared without regard to case in more than one query, give it a collation or an index, not an `ILIKE`.

So: the collation if the whole column should behave that way and the server is new enough, the folded index if only some queries need it, and `citext` for an existing schema that already uses it.

## What a nondeterministic collation cannot do

```console runnable
$ psql -c "CREATE INDEX names_pat ON names (n text_pattern_ops)"
ERROR:  nondeterministic collations are not supported for operator class "text_pattern_ops"
```

That is the operator class from the pattern matching lesson, the one that makes a prefix `LIKE` indexable, and it is unavailable here because it works by comparing bytes, which is exactly what this collation has stopped doing. Pattern matching itself works:

```console runnable
$ psql -tAc "SELECT count(*) FROM names WHERE n LIKE 'NAME42%'"
111
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM names WHERE n LIKE 'name42%'"
            QUERY PLAN            
----------------------------------
 Seq Scan on names
   Filter: (n ~~ 'name42%'::text)
(2 rows)
```

A case-insensitive `LIKE` with no `ILIKE` in it, which is a real convenience and new in version 18, and a sequential scan every time. The trade is clear enough: the collation buys a column that compares the way people expect, and it costs the index on every pattern query over that column.

## An index is built in one collation

Five thousand rows, an ordinary text column, an ordinary index:

```console runnable
$ psql -q -c "CREATE TABLE co (n text)" -c "INSERT INTO co SELECT 'x' || g FROM generate_series(1,5000) g" -c "CREATE INDEX co_n ON co (n)" -c "ANALYZE co"
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n LIMIT 3"
               QUERY PLAN               
----------------------------------------
 Limit
   ->  Index Only Scan using co_n on co
(2 rows)
```

Ask for the same rows in a different order and the index is worthless, because it is stored in the database's collation and nothing in it knows the other one:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n COLLATE unicode LIMIT 3"
             QUERY PLAN              
-------------------------------------
 Limit
   ->  Sort
         Sort Key: n COLLATE unicode
         ->  Seq Scan on co
(4 rows)
```

Five thousand rows sorted to return three. The fix is an index in that collation:

```console runnable
$ psql -c "CREATE INDEX co_uni ON co (n COLLATE unicode)"
CREATE INDEX
```

```console runnable
$ psql -q -c "ANALYZE co"
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n COLLATE unicode LIMIT 3"
                QUERY PLAN                
------------------------------------------
 Limit
   ->  Index Only Scan using co_uni on co
(2 rows)
```

```console runnable
$ psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'co_uni'"
CREATE INDEX co_uni ON public.co USING btree (n COLLATE unicode)
```

The collation is part of the index definition, exactly as an expression would be, and it has to match the query's collation for the index to be chosen. A table whose names are displayed in human order and whose keys are compared in byte order genuinely needs both indexes. [[indexes]] has the rest of what that costs.

## When two collations meet

```console runnable
$ psql -c "SELECT 'a' COLLATE \"C\" < 'b' COLLATE unicode"
ERROR:  collation mismatch between explicit collations "C" and "unicode"
LINE 1: SELECT 'a' COLLATE "C" < 'b' COLLATE unicode
                                     ^
```

There is no rule for which one should win, so the server refuses rather than guessing. When one side is explicit and the other comes from a column, the explicit one wins, and when both come from columns with different collations the same error appears. The fix is to say which one you meant, on both sides.

Note the quoting of `"C"` there. Collation names are identifiers, so an upper-case one has to be quoted or it will be folded to lower case and not found, which is the identifier rule from [[querying-rows]] arriving where you least expect it.

## Case folding is not a collation

```console runnable
$ psql -tAc "SELECT upper('istanbul'), lower('ISTANBUL'), initcap('ana benali')"
ISTANBUL|istanbul|Ana Benali
```

These three use the database's character classification, the `datctype` from the first fence, rather than its collation. It is the same locale here, and in general it need not be. `initcap` capitalises the first letter of every word and lowers the rest, which is almost never what a name needs, and the locales where case folding is genuinely surprising, Turkish most famously, are in [[localization]].

## The other two engines

SQLite has three collations built in, `BINARY`, `NOCASE` and `RTRIM`, and `NOCASE` only folds the twenty-six unaccented letters:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (s text COLLATE NOCASE); INSERT INTO t VALUES ('Ana'),('BEN'); SELECT s FROM t WHERE s = 'ana'; SELECT 'a' = 'A', 'a' = 'A' COLLATE NOCASE;"
Ana
0|1
```

MySQL is the one to watch, because its default collation is case-insensitive and nothing in a query says so:

```console runnable
$ mysql learner --default-character-set=utf8mb4 -N -B -e "SELECT 'a' = 'A', 'a' = 'A' COLLATE utf8mb4_0900_as_cs, BINARY 'a' = 'A', @@collation_connection"
1	0	0	utf8mb4_0900_ai_ci
```

The collation's name ends in `ai_ci`, for accent-insensitive and case-insensitive, and it is the default for `utf8mb4`. So the first column is 1 there and false in Postgres, with the same text and the same operator:

```console runnable
$ mysql learner --default-character-set=utf8mb4 -N -B -e "SELECT 'Z' < 'a', 'a' < 'B'"
0	1
```

Those are the two comparisons that flipped at the top of this lesson, and MySQL gives the human answer to both by default. A query ported from MySQL to Postgres will quietly return fewer rows, and the fix is a collation on the column rather than an `ILIKE` on every query.

```quiz
id: collation-c-order
question: Under the C collation, which of these is true?
options:
  - text: "`'Z' < 'a'` is true and `'a' < 'B'` is false"
    correct: true
    why: Comparison is by byte value, and every capital letter has a lower byte value than every small one.
  - text: Both are true
    why: That would need case to be a tiebreaker rather than the primary key, which is what the ICU root collation does.
  - text: Both are false
    why: Capitals sort first, so Z before a is true.
  - text: It depends on the operating system's locale
    why: The C collation is the one that does not depend on it. That is its purpose.
explain: MySQL's default answers the opposite way on both, which is why a ported query returns a different set of rows rather than an error.
```

```quiz
id: collation-nondeterministic-cost
question: What does a nondeterministic case-insensitive collation on a column cost you?
options:
  - text: The text_pattern_ops operator class, and so an index for prefix matching
    correct: true
    why: That class compares bytes, which is the thing the collation has stopped doing, and the server refuses to build the index.
  - text: Equality comparisons can no longer use an index
    why: They can. The index is built in the column's collation, so equality through it folds case too.
  - text: LIKE stops working on that column
    why: Since version 18 it works and folds case. It just cannot be served by an index.
  - text: The column can no longer be a primary key
    why: It can. What changes is that two rows differing only in case now collide.
explain: The third option was true until recently, which is worth knowing when reading older advice about citext against collations.
```

```quiz
id: collation-index-order-by
question: "An index exists on `n`. Why does `ORDER BY n COLLATE unicode` sort the whole table anyway?"
options:
  - text: The index stores the rows in the database's collation, which answers a different ordering question
    correct: true
    why: A collation is part of an index's definition, so an index in one collation cannot serve an ordering in another.
  - text: ORDER BY can never use an index when a function or an operator is applied
    why: An ordinary ORDER BY on the indexed column does use it, as the plan before it shows.
  - text: The unicode collation is nondeterministic
    why: It is deterministic. The pg_collation listing in this lesson shows that.
  - text: The planner needs statistics on the collation
    why: Statistics would change the cost estimate, not whether the index can answer the question.
explain: The fix is a second index with the collation written into it, and the lesson's last plan shows the planner picking it.
```

```mistakes
- **Assuming the default order is the human one.** On a C.UTF-8 database every capital sorts before every small letter.
- **Using ILIKE as case-insensitive equality.** It reads the whole table. Fold and index, or give the column a collation.
- **Expecting a libc locale to exist.** Only the locales generated on the machine are there, which on a small image is three. ICU collations are always present.
- **Letting a citext value through a concatenation.** The result is plain text and compares case-sensitively again.
- **Writing `COLLATE C` without the quotes.** Collation names are identifiers and fold to lower case, so it has to be `"C"`.
- **Mixing two explicit collations in one comparison.** There is no rule for which wins, so the server raises instead of guessing.
- **Porting a query from MySQL unchanged.** Its default collation ignores case and accents, and Postgres's does not.
```

## Practice

```task
id: collation-the-two-orders
title: One list, two orders
goal: |
  The button below empties the working folder. No table is needed.

  Write three files, as bare lines:

  - `bytes.txt`: the four strings `a`, `B`, `b`, `A` sorted the way this database sorts by default, one per line.
  - `human.txt`: the same four sorted in the ICU root collation, which is called `unicode`.
  - `pairs.txt`: one line, the four comparisons `'a' < 'B'`, the same comparison in the unicode collation, `'Z' < 'a'`, and that one in the unicode collation, pipe separated in that order.
folder: /home/learner/lab/filtering-in-depth/orders
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/orders
  rm -f /home/learner/lab/filtering-in-depth/orders/*.txt
hints:
  - 'A list of values with no table behind it is a VALUES clause given an alias, as in FROM (VALUES (...),(...)) v(x).'
  - 'COLLATE goes after the expression it applies to, in an ORDER BY as well as in a comparison.'
  - 'The collation is named unicode in lower case, so it needs no quoting.'
checks:
  - name: The default order puts the capitals first
    run: cd /home/learner/lab/filtering-in-depth/orders && test -s bytes.txt && cat bytes.txt
    expect: |
      A
      B
      a
      b
  - name: The root collation treats case as a tiebreaker
    run: cd /home/learner/lab/filtering-in-depth/orders && test -s human.txt && test "$(cat human.txt)" = "$(psql -tAc "SELECT x FROM (VALUES ('a'),('B'),('b'),('A')) v(x) ORDER BY x COLLATE unicode")" && cat human.txt
    expect: |
      a
      A
      b
      B
  - name: Two of the four comparisons flip
    run: cd /home/learner/lab/filtering-in-depth/orders && test -s pairs.txt && cat pairs.txt
    expect: "f|t|t|f"
solution: |
  cd ~/lab/filtering-in-depth/orders
  psql -tAc "SELECT x FROM (VALUES ('a'),('B'),('b'),('A')) v(x) ORDER BY x" > bytes.txt
  psql -tAc "SELECT x FROM (VALUES ('a'),('B'),('b'),('A')) v(x) ORDER BY x COLLATE unicode" > human.txt
  psql -tAc "SELECT 'a' < 'B', 'a' < 'B' COLLATE unicode, 'Z' < 'a', 'Z' < 'a' COLLATE unicode" > pairs.txt
  cat bytes.txt human.txt pairs.txt
```

```task
id: collation-fold-and-index
title: Case-insensitive, and still indexed
goal: |
  The button below empties a second folder and creates `lw (n text)` with five thousand rows named `Name1` to `Name5000`, with no index at all.

  The application needs to find a row by name without regard to case, and it needs an index to do it with.

  - Create an index called `lw_lower` that lets a case-insensitive lookup use it, and gather statistics afterwards.
  - `plan.txt`: one line, the first line of the plan for `SELECT n FROM lw WHERE lower(n) = lower('NAME42')`, taken with `EXPLAIN (COSTS OFF)`.
  - `hit.txt`: one line, the name that query returns.
  - `lazy.txt`: one line, the first line of the plan for `SELECT n FROM lw WHERE n ILIKE 'name42'`, which is the same question asked the other way.
folder: /home/learner/lab/filtering-in-depth/fold
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/fold
  rm -f /home/learner/lab/filtering-in-depth/fold/*.txt
  psql -q -c "DROP TABLE IF EXISTS lw CASCADE" \
    -c "CREATE TABLE lw (n text)" \
    -c "INSERT INTO lw SELECT 'Name' || g FROM generate_series(1,5000) g" \
    -c "ANALYZE lw"
hints:
  - 'An index can be built on an expression, and lower(n) is one.'
  - 'Both sides of the comparison have to be folded, or the index expression will not match the query.'
  - 'ILIKE with no wildcard in it is an equality test, and no ordinary index can serve it.'
checks:
  - name: The index is on the folded column
    run: psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'lw_lower'"
    expect: "CREATE INDEX lw_lower ON public.lw USING btree (lower(n))"
  - name: The folded lookup uses it
    run: cd /home/learner/lab/filtering-in-depth/fold && test -s plan.txt && cat plan.txt
    expect: "Index Scan using lw_lower on lw"
  - name: It finds the row whatever case was typed
    run: cd /home/learner/lab/filtering-in-depth/fold && test -s hit.txt && cat hit.txt
    expect: "Name42"
  - name: The lazy version reads the whole table
    run: cd /home/learner/lab/filtering-in-depth/fold && test -s lazy.txt && cat lazy.txt
    expect: "Seq Scan on lw"
solution: |
  cd ~/lab/filtering-in-depth/fold
  psql -c "CREATE INDEX lw_lower ON lw (lower(n))"
  psql -c "ANALYZE lw"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT n FROM lw WHERE lower(n) = lower('NAME42')" | head -1 > plan.txt
  psql -tAc "SELECT n FROM lw WHERE lower(n) = lower('NAME42')" > hit.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT n FROM lw WHERE n ILIKE 'name42'" | head -1 > lazy.txt
  cat plan.txt hit.txt lazy.txt
```

```task
id: collation-index-for-the-other-order
title: The index the other order needs
goal: |
  The button below empties a third folder and creates `co (n text)` with five thousand rows, an index on `n`, and statistics gathered.

  Write four files, each one line:

  - `default.txt`: the top node of the plan for `SELECT n FROM co ORDER BY n LIMIT 3`, taken with `EXPLAIN (COSTS OFF)`, which is the second line of that plan rather than the first.
  - `other.txt`: the same, for `SELECT n FROM co ORDER BY n COLLATE unicode LIMIT 3`, as the table stands.
  - `fixed.txt`: the same again, after you have built an index called `co_uni` that can serve that ordering. Gather statistics after creating it.
  - `def.txt`: the definition of `co_uni`, as the catalog of indexes records it.

  Take the leading spaces off the lines that have them.
folder: /home/learner/lab/filtering-in-depth/order-index
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/order-index
  rm -f /home/learner/lab/filtering-in-depth/order-index/*.txt
  psql -q -c "DROP TABLE IF EXISTS co CASCADE" \
    -c "CREATE TABLE co (n text)" \
    -c "INSERT INTO co SELECT 'x' || g FROM generate_series(1,5000) g" \
    -c "CREATE INDEX co_n ON co (n)" \
    -c "ANALYZE co"
hints:
  - 'A collation can be written into an index definition in the same place it would go in an ORDER BY.'
  - 'The plan for a LIMIT has the Limit node on its first line, so the node that does the work is on the second.'
  - 'sed can take the leading spaces and the arrow off a plan line, and pg_indexes has a column holding each index definition.'
checks:
  - name: The ordinary ordering uses the ordinary index
    run: cd /home/learner/lab/filtering-in-depth/order-index && test -s default.txt && cat default.txt
    expect: "->  Index Only Scan using co_n on co"
  - name: The other collation has to sort
    run: cd /home/learner/lab/filtering-in-depth/order-index && test -s other.txt && cat other.txt
    expect: "->  Sort"
  - name: The second index serves it
    run: cd /home/learner/lab/filtering-in-depth/order-index && test -s fixed.txt && cat fixed.txt
    expect: "->  Index Only Scan using co_uni on co"
  - name: The collation is part of the index definition
    run: cd /home/learner/lab/filtering-in-depth/order-index && test -s def.txt && test "$(cat def.txt)" = "$(psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'co_uni'")" && cat def.txt
    expect: "CREATE INDEX co_uni ON public.co USING btree (n COLLATE unicode)"
solution: |
  cd ~/lab/filtering-in-depth/order-index
  psql -tAc "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n LIMIT 3" | sed -n '2p' | sed 's/^ *//' > default.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n COLLATE unicode LIMIT 3" | sed -n '2p' | sed 's/^ *//' > other.txt
  psql -c "CREATE INDEX co_uni ON co (n COLLATE unicode)"
  psql -c "ANALYZE co"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT n FROM co ORDER BY n COLLATE unicode LIMIT 3" | sed -n '2p' | sed 's/^ *//' > fixed.txt
  psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'co_uni'" > def.txt
  cat default.txt other.txt fixed.txt def.txt
```
