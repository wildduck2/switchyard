---
id: identifiers-and-quoting
title: Identifiers and quoting
summary: "An unquoted name is folded to lower case before anything looks at it, and a double-quoted name is taken exactly as written. What that means for a table called Shelf, what a quoted name costs for the rest of its life, the 63-byte limit, the reserved words that need quoting, and the three engines' three different answers to double quotes."
minutes: 30
objectives:
  - Explain how Postgres folds an unquoted identifier, and how that differs from the standard
  - Say what a double-quoted identifier commits every later statement to
  - Quote a name with a space, a capital or a double quote in it, and generate one safely with quote_ident
  - Find out whether a word is reserved, and name a column that is a keyword
  - Predict what a double-quoted string does in Postgres, SQLite and MySQL
sources:
  - title: "PostgreSQL lexical structure: identifiers and key words"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html
  - title: "PostgreSQL SQL key words"
    url: https://www.postgresql.org/docs/18/sql-keywords-appendix.html
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
resources:
  - title: "PostgreSQL system information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
    note: "Where quote_ident, quote_literal and pg_get_keywords live, which is everything you need to build a statement's text safely."
  - title: "SQLite keywords and quoted identifiers"
    url: https://www.sqlite.org/lang_keywords.html
    kind: docs
    note: "Including the misfeature at the end of this lesson, where a double-quoted name that matches nothing is reinterpreted as a string, and the pragma that turns it off."
---

## The rule, in one sentence

An identifier written without quotes is folded to lower case before anything else happens. An identifier in double quotes is taken exactly as typed. Everything in this lesson follows from that.

```console runnable
$ psql -c "CREATE TABLE Shelf (Id int, Label text)"
CREATE TABLE
```

The table is not called `Shelf`:

```console runnable
$ psql -c "\d shelf"
               Table "public.shelf"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           |          | 
 label  | text    |           |          | 

```

The columns are not called `Id` and `Label` either. All three names were folded on the way in, which is why any spelling finds them again:

```console runnable
$ psql -c "SELECT count(*) FROM SHELF"
 count 
-------
     0
(1 row)
```

```console runnable
$ psql -c "SELECT ID FROM shelf"
 id 
----
(0 rows)
```

That is the normal case, and it is why SQL feels case-insensitive. It is not: it is case-folding, and the fold happens once, at the point the name is parsed.

## A quoted name is a promise you keep for ever

```console runnable
$ psql -c 'CREATE TABLE "Shelf2" (id int)'
CREATE TABLE
```

This table really is called `Shelf2`, with the capital. An unquoted reference folds to `shelf2`, which does not exist:

```console runnable
$ psql -c "SELECT count(*) FROM Shelf2"
ERROR:  relation "shelf2" does not exist
LINE 1: SELECT count(*) FROM Shelf2
                             ^
```

```console runnable
$ psql -c 'SELECT count(*) FROM "Shelf2"'
 count 
-------
     0
(1 row)
```

The catalog shows the two names side by side, and `C.UTF-8` collation puts the capital first:

```console runnable
$ psql -c "SELECT relname FROM pg_class WHERE relname IN ('shelf', 'Shelf2') ORDER BY relname"
 relname 
---------
 Shelf2
 shelf
(2 rows)
```

Every statement, view, function, migration, dump and ORM mapping that touches `Shelf2` now has to quote it, for as long as the table exists. The cost is paid by everybody who comes after, which is why the convention in Postgres is lower-case names with underscores and no quotes anywhere.

It is worth knowing which way the fold goes, because the standard folds the other way: an unquoted name is upper case there, and `"SHELF"` is the quoted form that matches it. Postgres folds down instead, which is a documented deviation. The practical consequence is that a quoted identifier is not portable even when the name is: `"shelf"` is a different table from `"SHELF"` in a conforming engine, and the same one in neither.

## Spaces, and the characters you then cannot type

Quoting lets a name hold anything, including a space:

```console runnable
$ psql -c 'CREATE TABLE "my shelf" ("Book Id" int)'
CREATE TABLE
```

```console runnable
$ psql -c 'INSERT INTO "my shelf" VALUES (7)'
INSERT 0 1
```

```console runnable
$ psql -c 'SELECT "Book Id" FROM "my shelf"'
 Book Id 
---------
       7
(1 row)
```

Unquoted, the space makes the parser read two tokens, and the second becomes an alias:

```console runnable
$ psql -c 'SELECT Book Id FROM "my shelf"'
ERROR:  column "book" does not exist
LINE 1: SELECT Book Id FROM "my shelf"
               ^
```

Quoted with the wrong case, the name simply does not match, and the hint names the column it thinks you wanted:

```console runnable
$ psql -c 'SELECT "book id" FROM "my shelf"'
ERROR:  column "book id" does not exist
LINE 1: SELECT "book id" FROM "my shelf"
               ^
HINT:  Perhaps you meant to reference the column "my shelf.Book Id".
```

A double quote inside a quoted name is written twice, the same doubling rule single quotes use inside a string:

```console runnable
$ psql -c 'CREATE TABLE "say ""hi""" (a int)'
CREATE TABLE
```

```console runnable
$ psql -tAc "SELECT relname FROM pg_class WHERE relname LIKE 'say%'"
say "hi"
```

## Generating a name you did not choose

Any program that builds SQL text from a name it was given has to quote that name correctly, and the rules above are not something to reimplement. `quote_ident` adds quotes only where they are needed, and `format` with `%I` does the same inside a template:

```console runnable
$ psql -c "SELECT quote_ident('shelf') AS plain, quote_ident('Shelf') AS capital, quote_ident('my shelf') AS spaced, format('%I', 'select') AS reserved"
 plain | capital |   spaced   | reserved 
-------+---------+------------+----------
 shelf | "Shelf" | "my shelf" | "select"
(1 row)
```

Note what each one did: the plain lower-case name came back bare, and the three that needed protection came back quoted. These are the functions every dynamic statement should go through; [[functions-and-procedures]] uses them again where a function builds SQL at run time.

## Sixty-three bytes

An identifier is cut to 63 bytes, and Postgres says so rather than failing:

```console runnable
$ psql -c "CREATE TABLE aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffgggggggggg (a int)"
NOTICE:  identifier "aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffgggggggggg" will be truncated to "aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffggg"
CREATE TABLE
```

```console runnable
$ psql -tAc "SELECT relname, length(relname) FROM pg_class WHERE relname LIKE 'aaaa%'"
aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffggg|63
```

Bytes, not characters, so a name in a non-Latin script runs out sooner. The limit matters most for generated names: a constraint called `<table>_<column>_<something>_key` on long names can collide with another one after truncation, and then two objects really do have the same name.

## Reserved words

A reserved word cannot be an identifier without quotes. The parser reports it where the word is, and the message says nothing about reservation:

```console runnable
$ psql -c "CREATE TABLE select (a int)"
ERROR:  syntax error at or near "select"
LINE 1: CREATE TABLE select (a int)
                     ^
```

Quoted, it is a perfectly ordinary name, and every reference to it needs the quotes:

```console runnable
$ psql -c 'CREATE TABLE "select" (a int)'
CREATE TABLE
```

```console runnable
$ psql -c 'INSERT INTO "select" VALUES (1)'
INSERT 0 1
```

```console runnable
$ psql -c 'SELECT a FROM "select"'
 a 
---
 1
(1 row)
```

The server knows its own keyword list and will tell you which words are a problem:

```console runnable
$ psql -c "SELECT count(*) AS keywords, count(*) FILTER (WHERE catcode = 'R') AS reserved FROM pg_get_keywords()"
 keywords | reserved 
----------+----------
      494 |       78
(1 row)
```

494 keywords, of which only 78 are fully reserved. The category is what decides whether quoting is needed:

```console runnable
$ psql -c "SELECT word, catcode, catdesc FROM pg_get_keywords() WHERE word IN ('select', 'year', 'name', 'between') ORDER BY word"
  word   | catcode |                   catdesc                    
---------+---------+----------------------------------------------
 between | C       | unreserved (cannot be function or type name)
 name    | U       | unreserved
 select  | R       | reserved
 year    | U       | unreserved
(4 rows)
```

So `year` and `name` are keywords and still legal as names, which is why this works:

```console runnable
$ psql -c "CREATE TABLE year (name text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO year VALUES ('x')"
INSERT 0 1
```

```console runnable
$ psql -c "SELECT name FROM year"
 name 
------
 x
(1 row)
```

A table called `year` is legal and still a bad idea, because the next engine, or the next major version, may reserve it. The rule that costs nothing is to avoid keywords of any category.

An identifier also cannot start with a digit unless it is quoted:

```console runnable
$ psql -c 'CREATE TABLE "2024" (a int)'
CREATE TABLE
```

```console runnable
$ psql -c "CREATE TABLE 2024 (a int)"
ERROR:  syntax error at or near "2024"
LINE 1: CREATE TABLE 2024 (a int)
                     ^
```

## Output names fold too

An alias is an identifier, so it folds like any other, and quoting is what keeps a capital in a report heading:

```console runnable
$ psql -c "SELECT 1 AS \"Mixed Case\""
 Mixed Case 
------------
          1
(1 row)
```

```console runnable
$ psql -c "SELECT 1 AS Mixed_Case"
 mixed_case 
------------
          1
(1 row)
```

A heading is the one place a quoted identifier costs nothing, because nothing else ever refers to it.

## Double quotes are never a string

In Postgres this is not a value. It is a column reference, and there is no such column:

```console runnable
$ psql -c 'SELECT "hello"'
ERROR:  column "hello" does not exist
LINE 1: SELECT "hello"
               ^
```

Which is the behaviour the standard asks for, and neither of the other two engines does it.

## The other two engines

SQLite accepts a double-quoted name and, if it matches nothing, reinterprets it as a string literal. The result is that a typo in a column name becomes a constant:

```console runnable
$ sqlite3 ":memory:" 'SELECT "hello";'
hello
```

It also keeps the case a name was created with and then matches it without regard to case, so quoting changes what is stored in the catalog and nothing about which table you reach:

```console runnable
$ sqlite3 ":memory:" 'CREATE TABLE "Shelf" (a int); SELECT name FROM sqlite_master; SELECT count(*) FROM shelf;'
Shelf
0
```

MySQL quotes identifiers with backticks, and treats double quotes as a string by default, since `ANSI_QUOTES` is off:

```console runnable
$ mysql learner -N -B -e 'SELECT "hello"'
hello
```

```console runnable
$ mysql learner -N -B -e "SELECT @@sql_mode LIKE '%ANSI_QUOTES%' AS ansi_quotes, @@lower_case_table_names AS folding"
0	0
```

With `lower_case_table_names` at 0, which is the default on Linux, MySQL does not fold table names at all. They are case sensitive, because they are file names:

```console runnable
$ mysql learner -N -B -e 'DROP TABLE IF EXISTS `Shelf`; CREATE TABLE `Shelf` (a int); SELECT count(*) FROM shelf'
ERROR 1146 (42S02) at line 1: Table 'learner.shelf' doesn't exist
```

```console runnable
$ mysql learner -N -B -e 'SELECT count(*) FROM `Shelf`'
0
```

Three engines, three answers, and one habit that is right in all of them: lower-case names, underscores between words, no keywords, no quotes.

```quiz
id: identifiers-fold-direction
question: "`CREATE TABLE Shelf (Id int)` in Postgres creates a table called what?"
options:
  - text: "`shelf`, with a column `id`, because an unquoted identifier is folded to lower case"
    correct: true
    why: The fold happens at parse time, so the capitals never reach the catalog.
  - text: "`Shelf`, with a column `Id`, because the capitals were written"
    why: Only a quoted identifier keeps its case.
  - text: "`SHELF`, since the standard folds to upper case"
    why: That is the standard's rule, and Postgres documents folding the other way.
  - text: Either, depending on the client
    why: The server parses the statement; the client does not fold anything.
explain: Both folds are case-insensitive in effect. The direction only matters when somebody quotes a name, which is when the two stop agreeing.
```

```quiz
id: identifiers-quoted-cost
question: What does creating a table as `"Shelf2"` commit you to?
options:
  - text: Quoting the name in every statement that refers to it, for as long as it exists
    correct: true
    why: An unquoted reference folds to shelf2, which is a different name and does not exist.
  - text: Nothing; the quotes are only needed at creation time
    why: The stored name has a capital, and only a quoted reference matches it.
  - text: Quoting it only in DDL, since queries fold both sides
    why: Folding happens to the reference, not to the stored name.
  - text: Using the same case, but quotes are optional
    why: An unquoted reference is folded whatever case it is written in.
explain: The cost is paid by every later statement, migration and dump, which is why the convention is unquoted lower-case names.
```

```quiz
id: identifiers-double-quoted-string
question: "What does `SELECT \"hello\"` do in each of the three engines?"
options:
  - text: Postgres raises an undefined-column error, SQLite and MySQL both return the string hello
    correct: true
    why: Postgres reads it as an identifier, SQLite falls back to a string when nothing matches, and MySQL treats double quotes as string quotes unless ANSI_QUOTES is set.
  - text: All three return the string hello
    why: Postgres never reads a double-quoted token as a value.
  - text: All three raise an error about a missing column
    why: Only Postgres does.
  - text: Postgres returns hello, the other two raise an error
    why: It is the other way round.
explain: This is the one quoting difference that turns a typo into a silently wrong result rather than an error, which is why SQLite has a pragma to disable the fallback.
```

```mistakes
- **Creating a table or column with a capital in it.** Everything afterwards has to quote it. Lower case with underscores costs nothing.
- **Expecting SQL to be case-insensitive rather than case-folding.** The fold is applied to the reference; the stored name is whatever creation put there.
- **Assuming a quoted name is more portable.** The standard folds up, Postgres folds down, so a quoted name agrees with one of them and not the other.
- **Using double quotes for a string.** In Postgres that is a column reference. Single quotes are the only string quotes.
- **Naming a column after a keyword.** `year` works today. Quote-free is a property you want to keep.
- **Building a statement by pasting a name into it.** Use quote_ident or format with %I, which quote only what needs quoting.
- **Letting a generated constraint name run past 63 bytes.** It is truncated with a notice, and two of them can truncate to the same name.
```

## Practice

```task
id: identifiers-fold-and-quote
title: One name folded, one name kept
goal: |
  The button below empties the working folder and drops the two tables this task creates.

  Create a table `Shelf` with no quotes, and a table `"Shelf2"` with quotes, each with one integer column `id`.

  Write three files:

  - `names.txt`: the two names as the catalog holds them, from `pg_class`, one per line, ordered by name.
  - `works.txt`: one line, the number of rows `SELECT count(*) FROM SHELF` returns, which is 1 because a count always returns a row.
  - `error.txt`: the first line of what the server says to `SELECT count(*) FROM Shelf2`, without the quotes around the table name being changed in any way.
folder: /home/learner/lab/querying-rows/identifiers
setup: |
  mkdir -p /home/learner/lab/querying-rows/identifiers
  rm -f /home/learner/lab/querying-rows/identifiers/*.txt
  psql -q -c 'DROP TABLE IF EXISTS shelf' -c 'DROP TABLE IF EXISTS "Shelf2"'
hints:
  - 'The unquoted name is folded on the way in, so the catalog never sees the capital.'
  - 'psql writes an error to standard error, so the redirection has to catch both streams.'
  - 'The error message names the folded spelling, not the one you typed.'
checks:
  - name: The catalog holds one folded name and one as typed
    run: cd /home/learner/lab/querying-rows/identifiers && test -s names.txt && test "$(cat names.txt)" = "$(psql -tAc "SELECT relname FROM pg_class WHERE relname IN ('shelf', 'Shelf2') ORDER BY relname")" && cat names.txt
    expect: |
      Shelf2
      shelf
  - name: Any case reaches the unquoted table
    run: cd /home/learner/lab/querying-rows/identifiers && test -s works.txt && psql -tAc "SELECT count(*) FROM SHELF" >/dev/null && cat works.txt
    expect: "1"
  - name: The error names the folded spelling
    run: cd /home/learner/lab/querying-rows/identifiers && test -s error.txt && head -1 error.txt
    expect: 'ERROR:  relation "shelf2" does not exist'
solution: |
  cd ~/lab/querying-rows/identifiers
  psql -q -c "CREATE TABLE Shelf (id int)" -c 'CREATE TABLE "Shelf2" (id int)'
  psql -tAc "SELECT relname FROM pg_class WHERE relname IN ('shelf', 'Shelf2') ORDER BY relname" > names.txt
  psql -tAc "SELECT count(*) FROM (SELECT count(*) FROM SHELF) AS s" > works.txt
  psql -c "SELECT count(*) FROM Shelf2" > error.txt 2>&1
  cat names.txt works.txt error.txt
```

```task
id: identifiers-the-column-with-a-space
title: The column you cannot type without quotes
goal: |
  The button below empties a second folder and drops the table this task creates.

  Create a table named `"my shelf"` with one integer column named `"Book Id"`, insert the value 7, and then:

  - `value.txt`: one line, the value read back with the column quoted correctly.
  - `wrong.txt`: the first line of what the server says to `SELECT "book id" FROM "my shelf"`.
  - `hint.txt`: one line, the HINT the server adds to that error, starting with the word HINT.
folder: /home/learner/lab/querying-rows/spaced
setup: |
  mkdir -p /home/learner/lab/querying-rows/spaced
  rm -f /home/learner/lab/querying-rows/spaced/*.txt
  psql -q -c 'DROP TABLE IF EXISTS "my shelf"'
hints:
  - 'Use single quotes around the whole statement in the shell, so the double quotes reach the server untouched.'
  - 'The hint is the second line of the error output, and psql writes it to standard error with the rest.'
  - 'The hint names the column with its real spelling, which is the one you created.'
checks:
  - name: The value comes back when the column is quoted as created
    run: cd /home/learner/lab/querying-rows/spaced && test -s value.txt && test "$(cat value.txt)" = "$(psql -tAc 'SELECT "Book Id" FROM "my shelf"')" && cat value.txt
    expect: "7"
  - name: The lower-case spelling is a different column
    run: cd /home/learner/lab/querying-rows/spaced && test -s wrong.txt && head -1 wrong.txt
    expect: 'ERROR:  column "book id" does not exist'
  - name: The hint names the real column
    run: cd /home/learner/lab/querying-rows/spaced && test -s hint.txt && cat hint.txt
    expect: 'HINT:  Perhaps you meant to reference the column "my shelf.Book Id".'
solution: |
  cd ~/lab/querying-rows/spaced
  psql -q -c 'CREATE TABLE "my shelf" ("Book Id" int)' -c 'INSERT INTO "my shelf" VALUES (7)'
  psql -tAc 'SELECT "Book Id" FROM "my shelf"' > value.txt
  psql -c 'SELECT "book id" FROM "my shelf"' > wrong.txt 2>&1
  grep '^HINT' wrong.txt > hint.txt
  cat value.txt wrong.txt hint.txt
```

```task
id: identifiers-reserved-and-long
title: A reserved word, and a name too long to keep
goal: |
  The button below empties a third folder and drops the tables this task creates.

  Do three things and record what the server says about each:

  - Create a table whose name is the reserved word `select`, with one integer column `a`, insert the value 1, and write the value you read back to `reserved.txt`.
  - Create a table whose name is 70 letters long, then write to `truncated.txt` one line holding the name the catalog ended up with and its length, separated by a pipe.
  - Write to `keywords.txt` one line per word, as `word|catcode`, for `between`, `select` and `year`, in that order, taken from `pg_get_keywords()`.
folder: /home/learner/lab/querying-rows/reserved
setup: |
  mkdir -p /home/learner/lab/querying-rows/reserved
  rm -f /home/learner/lab/querying-rows/reserved/*.txt
  psql -q -c 'DROP TABLE IF EXISTS "select"' -c 'DROP TABLE IF EXISTS aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffgggggggggg'
hints:
  - 'A reserved word needs double quotes everywhere it appears, including in the INSERT and the SELECT.'
  - 'Seven groups of ten letters is seventy. The server keeps the first 63 bytes and says so in a notice.'
  - 'pg_get_keywords returns word, catcode and catdesc, one row per keyword. The catcode column is the internal char type, so joining it to text needs an explicit cast, or the server says the || operator is not unique.'
checks:
  - name: The reserved word works as a quoted table name
    run: cd /home/learner/lab/querying-rows/reserved && test -s reserved.txt && test "$(cat reserved.txt)" = "$(psql -tAc 'SELECT a FROM "select"')" && cat reserved.txt
    expect: "1"
  - name: The long name was cut to 63 bytes
    run: cd /home/learner/lab/querying-rows/reserved && test -s truncated.txt && test "$(cat truncated.txt)" = "$(psql -tAc "SELECT relname || '|' || length(relname) FROM pg_class WHERE relname LIKE 'aaaa%'")" && cut -d'|' -f2 truncated.txt
    expect: "63"
  - name: The three words are in three categories
    run: cd /home/learner/lab/querying-rows/reserved && test -s keywords.txt && cat keywords.txt
    expect: |
      between|C
      select|R
      year|U
solution: |
  cd ~/lab/querying-rows/reserved
  psql -q -c 'CREATE TABLE "select" (a int)' -c 'INSERT INTO "select" VALUES (1)'
  psql -tAc 'SELECT a FROM "select"' > reserved.txt
  psql -q -c "CREATE TABLE aaaaaaaaaabbbbbbbbbbccccccccccddddddddddeeeeeeeeeeffffffffffgggggggggg (a int)"
  psql -tAc "SELECT relname || '|' || length(relname) FROM pg_class WHERE relname LIKE 'aaaa%'" > truncated.txt
  psql -tAc "SELECT word || '|' || catcode::text FROM pg_get_keywords() WHERE word IN ('between', 'select', 'year') ORDER BY word" > keywords.txt
  cat reserved.txt truncated.txt keywords.txt
```
