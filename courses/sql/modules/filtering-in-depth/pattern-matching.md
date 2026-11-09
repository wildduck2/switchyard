---
id: pattern-matching
title: Pattern matching
summary: "LIKE has two wildcards and one escape, ILIKE is the same operator with the case folded, and SIMILAR TO is a regular expression wearing LIKE's clothes. What each one compiles to, how to match a literal percent sign, and which of these patterns an index can still help with."
minutes: 30
objectives:
  - Match text with LIKE and ILIKE, and name the operator each one becomes
  - Match a literal percent sign or underscore, with the default escape and with your own
  - Explain why neither LIKE nor NOT LIKE returns a row whose value is missing
  - Say what SIMILAR TO adds to LIKE and what it is rewritten into
  - Predict which of a prefix match, a suffix match and an infix match an index can serve
sources:
  - title: "PostgreSQL pattern matching"
    url: https://www.postgresql.org/docs/18/functions-matching.html
  - title: "PostgreSQL operator classes and operator families"
    url: https://www.postgresql.org/docs/18/indexes-opclass.html
  - title: "PostgreSQL pg_trgm"
    url: https://www.postgresql.org/docs/18/pgtrgm.html
resources:
  - title: "Use the index, Luke: LIKE filters"
    url: https://use-the-index-luke.com/sql/where-clause/searching-for-ranges/like-performance-tuning
    kind: article
    note: "Why a prefix is the only part of a LIKE pattern a B-tree can use, with the same conclusion this lesson reaches from the plans."
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
    kind: reference
    note: "starts_with, left, position and the rest, which are clearer than a LIKE pattern whenever the question is really about a fixed prefix or a substring."
---

## A table with awkward text in it

```console runnable
$ psql -c "CREATE TABLE titles (id int PRIMARY KEY, name text NOT NULL, note text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO titles VALUES (1,'Dune','100% cotton'),(2,'Solaris','a_b'),(3,'The Left Hand of Darkness','dune, the book'),(4,'Anthology',NULL),(5,'Roadside Picnic','50%_off'),(6,'DUNE II','mixed Case')"
INSERT 0 6
```

Two of the notes hold a percent sign, two hold an underscore, and one row has no note at all. Those are the three cases that make pattern matching interesting.

## Two wildcards

`%` matches any run of characters, including none, and `_` matches exactly one:

```console runnable
$ psql -c "SELECT id, name FROM titles WHERE name LIKE 'D%'"
 id |  name   
----+---------
  1 | Dune
  6 | DUNE II
(2 rows)
```

```console runnable
$ psql -tAc "SELECT id FROM titles WHERE note LIKE 'a_b' ORDER BY id"
2
```

A pattern with no wildcard in it is just an equality test, and the whole pattern always has to match the whole value. There is no implicit anchoring to undo and no implicit wildcard at either end.

LIKE is case sensitive, with no setting to change that:

```console runnable
$ psql -c "SELECT id FROM titles WHERE name LIKE 'd%'"
 id 
----
(0 rows)
```

`ILIKE` is the same operator with both sides case-folded, and it is a PostgreSQL extension rather than standard SQL:

```console runnable
$ psql -tAc "SELECT id FROM titles WHERE name ILIKE 'd%' ORDER BY id"
1
6
```

## Both of them are operators

Every one of these spellings is an ordinary operator underneath, which is why they turn up in a plan looking like punctuation:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT 1 FROM titles WHERE name LIKE 'D%'"
           QUERY PLAN           
--------------------------------
 Seq Scan on titles
   Filter: (name ~~ 'D%'::text)
(2 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT 1 FROM titles WHERE name ILIKE 'D%'"
           QUERY PLAN            
---------------------------------
 Seq Scan on titles
   Filter: (name ~~* 'D%'::text)
(2 rows)
```

They can be written that way directly, and the four spellings are `~~` for LIKE, `~~*` for ILIKE, `!~~` for NOT LIKE and `!~~*` for NOT ILIKE:

```console runnable
$ psql -tAc "SELECT 'Dune' ~~ 'D%' AS like_op, 'Dune' ~~* 'd%' AS ilike_op, 'Dune' !~~ 'x%' AS not_like"
t|t|t
```

Nobody writes the operator form on purpose. Recognising it in a plan or an error message is the point.

## A missing value matches nothing, including NOT LIKE

```console runnable
$ psql -tAc "SELECT count(*) AS total, count(*) FILTER (WHERE note LIKE '%e%') AS yes, count(*) FILTER (WHERE note NOT LIKE '%e%') AS no FROM titles"
6|2|3
```

Two and three make five, not six. The row with no note is in neither half, because a pattern match against a missing value is unknown, and the negation of unknown is still unknown. If the rows without a value belong in the answer, say so with `OR note IS NULL` or wrap the column in `coalesce`, which this module returns to under COALESCE.

## Matching a literal percent sign

The wildcards have to be escaped to be matched, and the default escape character is a backslash:

```console runnable
$ psql -tAc "SELECT id FROM titles WHERE note LIKE '100\%%' ORDER BY id"
1
```

That pattern reads as the characters `100`, then a literal percent sign, then anything. The backslash reaches LIKE as a backslash because `standard_conforming_strings` is on, which it has been by default since 9.1, so a single-quoted constant passes backslashes through untouched.

When the text itself is full of backslashes, choose another escape character with the ESCAPE clause:

```console runnable
$ psql -tAc "SELECT id FROM titles WHERE note LIKE '%!_%' ESCAPE '!' ORDER BY id"
2
5
```

Two rows really contain an underscore. Without the escape, the same pattern asks for any value with at least one character in it, which is almost everything:

```console runnable
$ psql -tAc "SELECT id FROM titles WHERE note LIKE '%_%' ORDER BY id"
1
2
3
5
6
```

Five of the six rows, and the one that is missing is the one with no note. This is the most common pattern-matching bug there is, and it hides because the result looks plausible.

## SIMILAR TO is a regular expression in disguise

`SIMILAR TO` is the standard's pattern operator. It keeps LIKE's two wildcards and adds the regular-expression ones, so it is neither one thing nor the other:

```console runnable
$ psql -tAc "SELECT 'abc' SIMILAR TO 'a%' AS pct, 'abc' SIMILAR TO '(a|b)bc' AS alt, 'abc' SIMILAR TO 'a_c' AS us, 'abc' SIMILAR TO 'a.c' AS dot"
t|t|t|f
```

Alternation works, the two LIKE wildcards work, and the dot is a literal dot rather than any character. Quantifiers work too:

```console runnable
$ psql -tAc "SELECT 'aaa' SIMILAR TO 'a{3}' AS rep, 'ab' SIMILAR TO 'a+b' AS plus, 'b' SIMILAR TO 'a*b' AS star"
t|t|t
```

The plan shows what it really is:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT 1 FROM titles WHERE name SIMILAR TO 'D%'"
              QUERY PLAN              
--------------------------------------
 Seq Scan on titles
   Filter: (name ~ '^(?:D.*)$'::text)
(2 rows)
```

The server translated the pattern into a POSIX regular expression, anchored at both ends, and ran the regex operator. Since you can write that operator yourself, with a syntax that millions of people already know, `SIMILAR TO` has little to recommend it. The next lesson is about `~`.

The one place the standard's syntax earns its keep is extraction, where the part to return is marked with a pair of escaped double quotes:

```console runnable
$ psql -tAc "SELECT substring('abc-123' similar '%#\"[0-9]+#\"%' escape '#')"
123
```

## What an index can do with a pattern

Pattern matching looks cheap on six rows. On a real table the question is whether an index can be used at all, and the answer depends on where the wildcards are. Here are five thousand rows and an ordinary index:

```console runnable
$ psql -c "CREATE TABLE words (id serial PRIMARY KEY, w text NOT NULL)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO words (w) SELECT 'word' || g FROM generate_series(1, 5000) AS g"
INSERT 0 5000
```

```console runnable
$ psql -c "CREATE INDEX words_w_idx ON words (w)"
CREATE INDEX
```

```console runnable
$ psql -c "ANALYZE words"
ANALYZE
```

That index serves equality perfectly well:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w = 'word123'"
                 QUERY PLAN                 
--------------------------------------------
 Index Only Scan using words_w_idx on words
   Index Cond: (w = 'word123'::text)
(2 rows)
```

And it is no use at all for a prefix:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w LIKE 'word123%'"
            QUERY PLAN             
-----------------------------------
 Seq Scan on words
   Filter: (w ~~ 'word123%'::text)
(2 rows)
```

The reason is the collation. A B-tree is ordered by the collation's rules, and a prefix search only works when the order agrees with character-by-character comparison, which is true for the `C` locale and not promised for any other. This database is not in `C`:

```console runnable
$ psql -tAc "SELECT datcollate FROM pg_database WHERE datname = current_database()"
C.UTF-8
```

The fix is an index built with a different operator class, one that compares character by character whatever the collation says:

```console runnable
$ psql -c "CREATE INDEX words_w_pat ON words (w text_pattern_ops)"
CREATE INDEX
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w LIKE 'word123%'"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Index Only Scan using words_w_pat on words
   Index Cond: ((w ~>=~ 'word123'::text) AND (w ~<~ 'word124'::text))
   Filter: (w ~~ 'word123%'::text)
(3 rows)
```

Read that index condition closely, because it is the whole idea. The server turned the prefix into a range, from `word123` up to but not including `word124`, using two comparison operators of its own that ignore collation. The LIKE is still in a Filter, to re-check the rows the range brought back, and the range is what avoided the scan. Eleven rows match that prefix:

```console runnable
$ psql -tAc "SELECT count(*) FROM words WHERE w LIKE 'word123%'"
11
```

Move the wildcard to the front and no range exists any more, so no index can help:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w LIKE '%123'"
          QUERY PLAN           
-------------------------------
 Seq Scan on words
   Filter: (w ~~ '%123'::text)
(2 rows)
```

An operator class is not the only kind of index. `pg_trgm` indexes the three-character sequences of a value, which gives it something to look up for a pattern with wildcards at both ends:

```console runnable
$ psql -c "CREATE EXTENSION pg_trgm"
CREATE EXTENSION
```

```console runnable
$ psql -c "CREATE INDEX words_w_trgm ON words USING gin (w gin_trgm_ops)"
CREATE INDEX
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w LIKE '%123%'"
                QUERY PLAN                
------------------------------------------
 Bitmap Heap Scan on words
   Recheck Cond: (w ~~ '%123%'::text)
   ->  Bitmap Index Scan on words_w_trgm
         Index Cond: (w ~~ '%123%'::text)
(4 rows)
```

And, unlike every B-tree answer, it serves the case-insensitive operator too:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w ILIKE '%WORD123%'"
                  QUERY PLAN                   
-----------------------------------------------
 Bitmap Heap Scan on words
   Recheck Cond: (w ~~* '%WORD123%'::text)
   ->  Bitmap Index Scan on words_w_trgm
         Index Cond: (w ~~* '%WORD123%'::text)
(4 rows)
```

The same extension brings a similarity measure and an operator for it, which is how a search box tolerates a typo:

```console runnable
$ psql -tAc "SELECT similarity('word123', 'word124'), 'word123' % 'word124'"
0.6|t
```

Which index to reach for, how much a GIN index costs to maintain and what it does to writes belong to [[the-other-index-types]]. The rule to carry away from here is that a prefix is the only part of a LIKE pattern an ordinary index can use, and that anything else needs either a different index or a different question.

## The other two engines

SQLite's LIKE ignores case for ASCII characters, which is the opposite default to Postgres, and its `GLOB` operator is the case-sensitive one with shell-style wildcards:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (w text); INSERT INTO t VALUES ('Dune'),('dune'); SELECT count(*) FROM t WHERE w LIKE 'd%'; SELECT count(*) FROM t WHERE w GLOB 'd*';"
2
1
```

MySQL decides from the collation of the column or the connection, and most of its defaults end in `_ci`, for case insensitive. `LIKE BINARY` forces a byte comparison:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS t; CREATE TABLE t (w varchar(20)); INSERT INTO t VALUES ('Dune'),('dune'); SELECT count(*) FROM t WHERE w LIKE 'd%'; SELECT count(*) FROM t WHERE w LIKE BINARY 'd%'; SELECT @@collation_connection"
2
1
latin1_swedish_ci
```

Three engines and three defaults, so a query that moved between them keeps running and quietly changes its answer. The portable habit is to be explicit about case on both sides, which [[localization]] covers with collations and the `citext` type.

```quiz
id: pattern-whole-value
question: "Does `WHERE name LIKE 'Dune'` behave differently from `WHERE name = 'Dune'`?"
options:
  - text: "No: a pattern with no wildcard in it has to match the whole value, so the two are the same test"
    correct: true
    why: LIKE is anchored at both ends. Without a wildcard there is nothing for it to stretch over.
  - text: "Yes: LIKE matches anywhere in the value, so it also finds Dune II"
    why: That would need a wildcard at each end of the pattern.
  - text: "Yes: LIKE ignores case while equality does not"
    why: ILIKE is the case-insensitive one, and it is a PostgreSQL extension.
  - text: "Yes: LIKE cannot use an index while equality can"
    why: A pattern with no wildcard is a range of one value, and an index serves it.
explain: The anchoring is the thing people get wrong in both directions, by expecting a substring search and by expecting an exact match from a pattern that has a stray wildcard in it.
```

```quiz
id: pattern-not-like-null
question: "Over six rows, one of which has no note, `note LIKE '%e%'` is true for two. How many does `note NOT LIKE '%e%'` return?"
options:
  - text: Three, because the row with no note is in neither half
    correct: true
    why: A comparison against a missing value is unknown, and NOT unknown is unknown, which WHERE drops.
  - text: Four, since every row that is not in the first half is in the second
    why: That is two-valued thinking. Three values means two halves and a remainder.
  - text: Three, because NOT LIKE also excludes the empty string
    why: There is no empty string here, and an empty string would be matched or not on its own merits.
  - text: Six, since NOT LIKE matches everything the pattern does not
    why: It matches every row for which the pattern is false, which is not the same as every row it does not match.
explain: Any time a filter and its negation do not add up to the row count, a column in it has a missing value.
```

```quiz
id: pattern-index-prefix
question: Which of these can an ordinary B-tree index on a text column help with?
options:
  - text: A prefix, and only when the index was built with text_pattern_ops or the database is in the C locale
    correct: true
    why: The prefix is turned into a range of values, which needs the index order to agree with character-by-character comparison.
  - text: Any LIKE pattern, since the index holds the whole value
    why: An index is ordered, and an order is only useful for a range. A pattern starting with a wildcard describes no range.
  - text: A suffix, by reading the index backwards
    why: Reading backwards reverses the order of whole values, not of their characters.
  - text: None, because LIKE is a function call rather than a comparison
    why: It is an operator, and the planner knows how to turn its prefix into a range.
explain: The practical answers for the other shapes are a trigram index, a functional index on a reversed or lower-cased value, or full text search.
```

```mistakes
- **Forgetting that LIKE is anchored.** A pattern has to match the whole value, so a substring search needs a wildcard at both ends.
- **Writing `LIKE '%_%'` and meaning a literal underscore.** That pattern matches every value with at least one character. Escape it.
- **Expecting NOT LIKE to return the rows with no value.** It returns the rows where the pattern is false, and a missing value makes it unknown.
- **Using SIMILAR TO because it looks like the standard thing to do.** It is compiled into a regular expression anyway, and the regex operator is clearer.
- **Assuming a column index makes a LIKE fast.** Only a prefix can use one, and only with the right operator class.
- **Using ILIKE on a large table without a trigram index.** It cannot use a B-tree at all, whatever the operator class.
- **Carrying a LIKE between engines.** Case sensitivity is the Postgres default, the SQLite default is the opposite, and MySQL decides by collation.
```

## Practice

```task
id: pattern-the-literal-wildcard
title: The two characters you have to escape
goal: |
  The button below empties the working folder and recreates a table `notes (id, body)` with six rows in it, some of which contain a percent sign or an underscore as ordinary text.

  Write three files, as bare lines with no headers:

  - `pct.txt`: the ids of the rows whose body contains a literal percent sign, one per line, in id order.
  - `under.txt`: the ids of the rows whose body contains a literal underscore, one per line, in id order.
  - `loose.txt`: one line, the number of rows the pattern `%_%` matches when the underscore is left unescaped.
folder: /home/learner/lab/filtering-in-depth/wildcards
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/wildcards
  rm -f /home/learner/lab/filtering-in-depth/wildcards/*.txt
  psql -q -c "DROP TABLE IF EXISTS notes CASCADE" \
    -c "CREATE TABLE notes (id int PRIMARY KEY, body text)" \
    -c "INSERT INTO notes VALUES (1,'100% cotton'),(2,'a_b'),(3,'plain text'),(4,NULL),(5,'50%_off'),(6,'nothing special')"
hints:
  - 'The default escape character is a backslash, and a single-quoted constant passes it through to the operator untouched.'
  - 'The ESCAPE clause names a character of your own, which is easier to read than a backslash inside a shell command.'
  - 'The row with no body is matched by neither the pattern nor its negation, so it is in none of the three answers.'
checks:
  - name: Only the rows with a real percent sign are listed
    run: cd /home/learner/lab/filtering-in-depth/wildcards && test -s pct.txt && test "$(cat pct.txt)" = "$(psql -tAc "SELECT id FROM notes WHERE body LIKE '%!%%' ESCAPE '!' ORDER BY id")" && cat pct.txt
    expect: |
      1
      5
  - name: Only the rows with a real underscore are listed
    run: cd /home/learner/lab/filtering-in-depth/wildcards && test -s under.txt && test "$(cat under.txt)" = "$(psql -tAc "SELECT id FROM notes WHERE body LIKE '%!_%' ESCAPE '!' ORDER BY id")" && cat under.txt
    expect: |
      2
      5
  - name: The unescaped pattern matches almost everything
    run: cd /home/learner/lab/filtering-in-depth/wildcards && test -s loose.txt && cat loose.txt
    expect: "5"
solution: |
  cd ~/lab/filtering-in-depth/wildcards
  psql -tAc "SELECT id FROM notes WHERE body LIKE '%!%%' ESCAPE '!' ORDER BY id" > pct.txt
  psql -tAc "SELECT id FROM notes WHERE body LIKE '%!_%' ESCAPE '!' ORDER BY id" > under.txt
  psql -tAc "SELECT count(*) FROM notes WHERE body LIKE '%_%'" > loose.txt
  cat pct.txt under.txt loose.txt
```

```task
id: pattern-case-two-ways
title: Case insensitivity, twice
goal: |
  The button below empties a second folder and recreates a table `names (id, label)` holding five labels in mixed case.

  Match the labels that begin with the letter d without regard to case, twice over, and show that the two ways agree:

  - `ilike.txt`: the ids, one per line in id order, found with the operator that folds case for you.
  - `lower.txt`: the same ids, found instead by lower-casing the column and comparing against a lower-case pattern.
  - `ops.txt`: two lines, the operator each of those two queries shows in its plan, as the plan prints it. The first line is the one from the ILIKE query.
folder: /home/learner/lab/filtering-in-depth/case
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/case
  rm -f /home/learner/lab/filtering-in-depth/case/*.txt
  psql -q -c "DROP TABLE IF EXISTS names CASCADE" \
    -c "CREATE TABLE names (id int PRIMARY KEY, label text NOT NULL)" \
    -c "INSERT INTO names VALUES (1,'Dune'),(2,'DUNE II'),(3,'dunes'),(4,'Solaris'),(5,'Darkness')"
hints:
  - 'EXPLAIN (COSTS OFF) prints the Filter line, and grep with -o will pull one token out of it.'
  - 'The two operators are the ones this lesson showed in its plans, two characters and three characters long.'
  - 'lower() on the column means the index on the plain column cannot be used, which is what a functional index is for.'
checks:
  - name: The folding operator finds all four
    run: cd /home/learner/lab/filtering-in-depth/case && test -s ilike.txt && test "$(cat ilike.txt)" = "$(psql -tAc "SELECT id FROM names WHERE label ILIKE 'd%' ORDER BY id")" && cat ilike.txt
    expect: |
      1
      2
      3
      5
  - name: Lower-casing the column agrees with it
    run: cd /home/learner/lab/filtering-in-depth/case && test -s lower.txt && test "$(cat lower.txt)" = "$(cat ilike.txt)" && cat lower.txt
    expect: |
      1
      2
      3
      5
  - name: The two plans name two different operators
    run: cd /home/learner/lab/filtering-in-depth/case && test -s ops.txt && cat ops.txt
    expect: |
      ~~*
      ~~
solution: |
  cd ~/lab/filtering-in-depth/case
  psql -tAc "SELECT id FROM names WHERE label ILIKE 'd%' ORDER BY id" > ilike.txt
  psql -tAc "SELECT id FROM names WHERE lower(label) LIKE 'd%' ORDER BY id" > lower.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM names WHERE label ILIKE 'd%'" | grep -o '~~\*' > ops.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM names WHERE lower(label) LIKE 'd%'" | grep -o '~~' >> ops.txt
  cat ilike.txt lower.txt ops.txt
```

```task
id: pattern-index-the-prefix
title: Make the prefix use an index
goal: |
  The button below empties a third folder and creates a table `codes (id, sku)` holding five thousand rows, with an ordinary index on `sku` and the statistics already gathered.

  A prefix search on that table does not use the index. Find out what the plan says, make the same search use an index, and record both:

  - `before.txt`: one line, the first line of the plan for `SELECT sku FROM codes WHERE sku LIKE 'sku123%'` as it stands.
  - `after.txt`: one line, the first line of the plan for the same query once an index that can serve it exists.
  - `cond.txt`: one line, the index condition from that second plan, with the surrounding spaces removed.

  Call the new index `codes_sku_pat`.
folder: /home/learner/lab/filtering-in-depth/prefix
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/prefix
  rm -f /home/learner/lab/filtering-in-depth/prefix/*.txt
  psql -q -c "DROP TABLE IF EXISTS codes CASCADE" \
    -c "CREATE TABLE codes (id serial PRIMARY KEY, sku text NOT NULL)" \
    -c "INSERT INTO codes (sku) SELECT 'sku' || g FROM generate_series(1, 5000) AS g" \
    -c "CREATE INDEX codes_sku_idx ON codes (sku)" \
    -c "ANALYZE codes"
hints:
  - 'The operator class that compares character by character is named in this lesson, and it goes in the index definition after the column.'
  - 'EXPLAIN (COSTS OFF) with -tA prints the plan as bare lines, so head -1 takes the top node.'
  - 'The condition line can be cut down with sed, or read with grep -o, as long as what is left starts with the words Index Cond.'
checks:
  - name: The plan before the new index was a scan of the whole table
    run: cd /home/learner/lab/filtering-in-depth/prefix && test -s before.txt && cat before.txt
    expect: "Seq Scan on codes"
  - name: The new index exists and uses the pattern operator class
    run: psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'codes_sku_pat'"
    expect: "CREATE INDEX codes_sku_pat ON public.codes USING btree (sku text_pattern_ops)"
  - name: The plan after it uses that index
    run: cd /home/learner/lab/filtering-in-depth/prefix && test -s after.txt && cat after.txt
    expect: "Index Only Scan using codes_sku_pat on codes"
  - name: The condition is the range the prefix became
    run: cd /home/learner/lab/filtering-in-depth/prefix && test -s cond.txt && cat cond.txt
    expect: "Index Cond: ((sku ~>=~ 'sku123'::text) AND (sku ~<~ 'sku124'::text))"
solution: |
  cd ~/lab/filtering-in-depth/prefix
  psql -tAc "EXPLAIN (COSTS OFF) SELECT sku FROM codes WHERE sku LIKE 'sku123%'" | head -1 > before.txt
  psql -c "CREATE INDEX codes_sku_pat ON codes (sku text_pattern_ops)"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT sku FROM codes WHERE sku LIKE 'sku123%'" > plan.txt
  head -1 plan.txt > after.txt
  sed -n 's/^ *\(Index Cond.*\)$/\1/p' plan.txt > cond.txt
  cat before.txt after.txt cond.txt
```
