---
id: what-a-relational-database-is
title: What a relational database is
summary: "Keep five records in a comma-separated file, then keep the same five in a table, and watch the difference appear the moment a bad row arrives. The file takes everything; the table names the rule it broke. Along the way, the words for the parts of a table, and the list of promises the engine makes that your own code would otherwise have to make."
minutes: 25
objectives:
  - Name the parts of a table and the job each one does
  - Show what a file of records accepts and a table refuses
  - Read a constraint violation and say which rule rejected the row
  - Ask for what you want instead of writing out how to find it
  - Say which guarantees come from the engine rather than from your program
sources:
  - title: "PostgreSQL 2.1. Concepts"
    url: https://www.postgresql.org/docs/current/tutorial-concepts.html
  - title: "PostgreSQL 2.3. Creating a New Table"
    url: https://www.postgresql.org/docs/current/tutorial-table.html
  - title: "SQLite STRICT tables"
    url: https://sqlite.org/stricttables.html
  - title: "SQLite datatypes"
    url: https://sqlite.org/datatype3.html
resources:
  - title: "What is PostgreSQL?"
    url: https://www.postgresql.org/docs/current/intro-whatis.html
    kind: docs
    note: "One page on where this software came from and what it claims to be. Worth the two minutes before the rest of the manual."
  - title: "Appropriate uses for SQLite"
    url: https://sqlite.org/whentouse.html
    kind: docs
    note: "SQLite's own account of the jobs it is right for, and the ones where a server belongs instead. The last lesson of this module argues with it a little."
  - title: "A relational model of data for large shared data banks"
    url: https://dl.acm.org/doi/10.1145/362384.362685
    kind: article
    note: "Codd, 1970: the paper that proposed tables and keys in place of pointers between records. Short, readable, and the source of most words in this lesson."
---

## Records in a file

Start with the thing everyone writes first. A program logged five visits, one per line, with a header naming the fields:

```console runnable
$ mkdir -p ~/lab/getting-started/what-a-relational-database-is

$ cd ~/lab/getting-started/what-a-relational-database-is

$ printf 'id,city,day,minutes\n1,Cairo,2026-03-01,34\n2,Lagos,2026-03-01,12\n3,Cairo,2026-03-02,51\n4,Nairobi,2026-03-02,7\n5,Lagos,2026-03-03,23\n' > visits.csv

$ cat visits.csv
id,city,day,minutes
1,Cairo,2026-03-01,34
2,Lagos,2026-03-01,12
3,Cairo,2026-03-02,51
4,Nairobi,2026-03-02,7
5,Lagos,2026-03-03,23
```

`printf` writes the text as given, `\n` for each line break, and `>` sends it to a new file. `cat` prints the file back. There is nothing wrong with this file. It is readable, every tool on the machine can open it, and two obvious questions are two obvious commands away:

```console runnable
$ grep Cairo visits.csv
1,Cairo,2026-03-01,34
3,Cairo,2026-03-02,51

$ awk -F, 'NR > 1 { total = total + $4 } END { print total }' visits.csv
127
```

`grep Cairo visits.csv` prints the lines containing that text. `awk -F, ...` splits each line on commas, and the program inside the quotes runs for every line: **`NR > 1`** is a condition on the record number, so the header line is skipped, **`total = total + $4`** adds the fourth field to a running total, and **`END { print total }`** prints it once the file is finished. One hundred and twenty-seven minutes.

Now a second program appends a record. It has a bug, and the bug is small: it repeats an id that is already in the file, and it writes the word rather than the number.

```console runnable
$ printf '3,Cairo,2026-03-02,fourteen\n' >> visits.csv

$ wc -l visits.csv
7 visits.csv

$ tail -2 visits.csv
5,Lagos,2026-03-03,23
3,Cairo,2026-03-02,fourteen
```

`>>` appends instead of replacing. `wc -l` counts lines: seven, one header and six records. `tail -2` prints the last two. The file accepted the row without a word, which is exactly what a file is for. Ask it the total again:

```console runnable
$ awk -F, 'NR > 1 { total = total + $4 } END { print total }' visits.csv
127
```

The same 127 as before, and it is now wrong. `awk` converted `fourteen` to a number, got zero, added nothing and reported success. Nobody is at fault here: a file of bytes has no opinion about what a field means, so there is no one to notice. Every rule about this data — ids are unique, minutes are whole numbers, a city is always present — lives in the programs that write the file, and only in the ones that remember to.

```quiz
id: what-is-db-silent-zero
question: Why did the total stay at 127 after a record with `fourteen` minutes was appended?
options:
  - "`awk` skipped the row because it could not parse it"
  - text: "`awk` converted the text to the number zero and added nothing"
    correct: true
  - The append failed and the row was never written
  - "`awk` only reads the first five records of a file"
explain: "`tail` shows the row in the file, and the total is unchanged, so the row was read and contributed zero. Text that does not look like a number converts to zero in `awk`, silently. Nothing in a plain file can refuse a value for having the wrong shape."
```

## The same records in a table

A database engine is a program that keeps your records for you and enforces what you said about them. Declare the shape first:

```console runnable
$ sqlite3 visits.db 'CREATE TABLE visits (id INTEGER PRIMARY KEY, city TEXT NOT NULL, day TEXT NOT NULL, minutes INTEGER NOT NULL) STRICT'
```

Silence means it worked. `sqlite3` is a command-line program for SQLite, an engine that keeps a database in one ordinary file; `visits.db` is that file, created here because it did not exist, and the quoted text is a statement in SQL, the language the rest of this course is about. Reading it left to right:

- **`CREATE TABLE visits`** makes a table named `visits`. A table is a named set of rows that all have the same columns.
- **`id INTEGER PRIMARY KEY`** declares a column named `id` holding integers, and marks it the table's primary key: the column whose value identifies a row, never repeated and never missing.
- **`city TEXT NOT NULL`** declares a column of text that must have a value in every row.
- **`day TEXT NOT NULL`** the same, for the date as text. Real date types arrive in [[data-types]]; keep it simple for one more lesson.
- **`minutes INTEGER NOT NULL`** declares whole numbers, always present.
- **`STRICT`** is SQLite's keyword for *mean what I said about the types*. Without it, SQLite would accept the word `fourteen` in an `INTEGER` column and store it as text, a famous and deliberate quirk of this engine alone. PostgreSQL and MySQL have no such keyword because they behave this way always.

Fill it with the five good records:

```console runnable
$ sqlite3 visits.db "INSERT INTO visits VALUES (1, 'Cairo', '2026-03-01', 34), (2, 'Lagos', '2026-03-01', 12), (3, 'Cairo', '2026-03-02', 51), (4, 'Nairobi', '2026-03-02', 7), (5, 'Lagos', '2026-03-03', 23)"
```

`INSERT INTO visits VALUES (...)` adds rows, one parenthesized list per row, the values in the order the columns were declared. The values in **single quotes** are text literals; `34` and the other bare numbers are numbers. Single quotes are the SQL string, in every engine. Double quotes mean something else — a name — which is why this course never uses them around text.

Now hand the table the two bad rows from the file, one mistake at a time:

```console runnable
$ sqlite3 visits.db "INSERT INTO visits VALUES (3, 'Cairo', '2026-03-02', 14)"
Error: stepping, UNIQUE constraint failed: visits.id (19)

$ sqlite3 visits.db "INSERT INTO visits VALUES (6, 'Cairo', '2026-03-02', 'fourteen')"
Error: stepping, cannot store TEXT value in INTEGER column visits.minutes (19)

$ sqlite3 visits.db "INSERT INTO visits VALUES (7, NULL, '2026-03-02', 14)"
Error: stepping, NOT NULL constraint failed: visits.city (19)
```

Three rows offered, three refusals, and each one names the rule and the column:

- **`UNIQUE constraint failed: visits.id`** — id 3 is already here, and a primary key is unique. The row was not written.
- **`cannot store TEXT value in INTEGER column visits.minutes`** — this is the message `STRICT` exists to produce.
- **`NOT NULL constraint failed: visits.city`** — `NULL` is SQL's marker for *no value at all*, and this column was declared to always have one. `NULL` is a keyword, not the text `'NULL'`, and it gets a lesson of its own in [[filtering-in-depth]].

The word **`stepping`** is `sqlite3` saying the error arrived while executing the statement rather than while parsing it, and **`(19)`** is SQLite's result code for a constraint violation. Other engines word it differently; what matters is that all three rows are gone, named, and not your problem any more. Count what is actually stored:

```console runnable
$ sqlite3 visits.db "SELECT count(*), sum(minutes) FROM visits"
5|127
```

Five rows, 127 minutes, and this 127 is true. `count(*)` counts rows, `sum(minutes)` adds that column, and `|` is how `sqlite3` separates columns when nobody has asked for anything prettier.

```quiz
id: what-is-db-which-rule
question: Which declaration refused the row `(7, NULL, '2026-03-02', 14)`?
options:
  - "`id INTEGER PRIMARY KEY`, because 7 was not in order"
  - text: "`city TEXT NOT NULL`, because the row offered no city"
    correct: true
  - "`STRICT`, because `NULL` is not text"
  - "`minutes INTEGER NOT NULL`, because 14 was ambiguous"
explain: "The message names the constraint and the column: `NOT NULL constraint failed: visits.city`. `NULL` means no value, and that column was declared to require one. `STRICT` is about types, and `NULL` is not a type error."
```

## Rows, columns, types, keys

The table you just made is worth naming part by part, because the rest of this course and the whole PostgreSQL manual use these words precisely. Ask SQLite to print the table's definition back:

```console runnable
$ sqlite3 visits.db ".schema visits"
CREATE TABLE visits (id INTEGER PRIMARY KEY, city TEXT NOT NULL, day TEXT NOT NULL, minutes INTEGER NOT NULL) STRICT;
```

- A **table** holds the records of one kind of thing. Every row in it has the same columns. The formal word, from Codd's paper, is a *relation*, and you will meet it in the manual's older corners and in the name `pg_class`.
- A **row** is one record: one visit here. The formal word is a *tuple*. A table's rows have no order of their own — the order you see is the order the engine happened to produce, and if you want a particular one you must ask, which is what `ORDER BY` is for.
- A **column** is one named field, the same in every row, with one type for all of them. The formal word is an *attribute*.
- A **type** says what values a column may hold — `INTEGER`, `TEXT` here — and, just as usefully, what operations make sense on it. Adding minutes is arithmetic; adding cities is not. [[data-types]] and [[more-data-types]] are two whole modules on Postgres's own set, which is much larger than these two.
- A **constraint** is a rule the engine checks on every write. `NOT NULL` and the uniqueness of a primary key are two; there are more, and [[constraints]] is their module.
- A **primary key** is the column, or group of columns, that identifies a row. `id` here. It is unique and never null, and other tables point at it to say *this visit*, which is how tables are joined together in [[joins]] and designed together in [[modelling]].
- **`NULL`** is the absence of a value, and it is not zero or the empty string. It has its own three-valued logic, which surprises everyone once.

Nothing in this list is SQLite's invention. The same words, with the same meanings, describe a table in PostgreSQL, in MySQL, in SQL Server and in the standard itself; the differences between engines start with the type names and the edges of the syntax, and [[the-standard-and-the-versions]] is where this course sorts out which is which.

## Asking for what you want

Here is the other half of what you bought. Earlier, finding the Cairo visits took a `grep`, and totalling a column took an `awk` program that said how to do the work: read every line, split on commas, keep a variable, print it at the end. In SQL you say what you want:

```console runnable
$ sqlite3 visits.db "SELECT id, minutes FROM visits WHERE city = 'Cairo' ORDER BY minutes DESC"
3|51
1|34
```

**`SELECT id, minutes`** names the columns to return, **`FROM visits`** the table to read, **`WHERE city = 'Cairo'`** the condition a row must satisfy to be included, and **`ORDER BY minutes DESC`** the order to return them in, descending. There is no loop, no accumulator and no file handling, and more importantly there is no instruction about *how*: nothing here says to read the rows in order, or to use an index, or in what order to apply the filter and the sort.

That is left to the engine, deliberately. It is free to scan the table, or to use an index, or to sort as it reads, or to get several processors involved, as long as the answer is the one your statement asked for. The component that chooses is the planner, and it is enough of a subject to have its own module, [[explain-and-the-planner]], and a second one on reading its mind when it chooses badly, [[query-tuning]]. The practical consequence from the first lesson onward: a slow query is usually a planning problem, not a typing problem, and you fix it by changing what the engine knows rather than how you phrased the loop.

```quiz
id: what-is-db-declarative
question: What does `ORDER BY minutes DESC` tell the engine?
options:
  - To sort the table on disk by minutes, descending
  - text: Which order this statement's result rows must come back in
    correct: true
  - To build an index on the minutes column
  - To read the table backwards
explain: "A clause describes the result you want, not the method or the storage. The engine may sort, or walk an index, or arrive in that order by luck; the table on disk is unchanged. Rows in a table have no inherent order, which is exactly why asking for one is necessary."
```

## What else the engine is for

Constraints and a query language are the two you can see in one lesson. The rest of the list is the reason a server-sized program exists for a job a file could almost do, and each item is a module later in this course:

- **Transactions.** A group of statements that takes effect entirely or not at all, even if the power fails in the middle. Writing two files and crashing between them has no equivalent. [[transactions]].
- **Concurrency.** Many readers and writers at once, each seeing a consistent picture, without anyone taking a lock around the whole file by hand. [[isolation-levels]] and [[mvcc-and-vacuum]].
- **Durability.** Once the engine says a change is committed, it survives a crash, because it was written to a log first. [[durability-and-recovery]].
- **Indexes.** Lookups that do not read the whole table, maintained automatically as rows change. [[indexes]].
- **A catalog.** The database describes itself, in tables you can query like any others. [[the-catalogs]].
- **Permissions.** Who may read or write what, enforced by the engine rather than by every program that connects. [[roles-and-security]].
- **One definition of the data.** Every program that connects sees the same tables, types and rules, instead of each carrying its own idea of the format. [[creating-tables]].

Keep the comparison honest, though: a file of records is not a mistake. It is the right answer for a log nobody queries, for data that is written once and read in order, and for interchange between programs that agree on the format. The last lesson of this module, on when not to use SQL, draws that line properly, and [[other-engines]] looks at the systems that answer these questions differently on purpose.

```mistakes
- **Double quotes around text.** `"Cairo"` is a *name* in SQL, not a string, and most engines reject it as an unknown column. SQLite accepts it as a legacy kindness, which is how the habit spreads. Text literals take single quotes.
- **Reading silence as failure.** `CREATE TABLE` and `INSERT` print nothing when they succeed. The command-line client only speaks up for results and errors.
- **Expecting rows to come back in insertion order.** They often do, which is worse than never, because the day they do not is the day it matters. If order matters, write `ORDER BY`.
- **Writing `'NULL'` for a missing value.** That is four characters of text and it satisfies `NOT NULL` happily. The absence of a value is the bare keyword `NULL`.
- **Trusting SQLite's types without `STRICT`.** A plain SQLite table stores `'fourteen'` in an `INTEGER` column and carries on. This course writes `STRICT` on every SQLite table so the rules match what you will meet in PostgreSQL.
- **Treating the primary key as a row number.** It identifies a row; it does not promise order, density, or anything about the rows beside it. Deleted ids are not reused.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: first-table-from-a-file
title: Turn the file into a table
goal: |
  The button below writes `~/lab/getting-started/what-a-relational-database-is/visits.csv` with five records and a header, and removes any `visits.db` from an earlier attempt.

  Create `visits.db` in the same directory with a table named `visits`, declared `STRICT`, whose columns are `id` as an integer primary key, `city` as text that cannot be null, `day` as text that cannot be null, and `minutes` as an integer that cannot be null. Then insert the five records from the file, and nothing else.
setup: |
  @include shared/visits-csv.sh
hints:
  - 'One statement per `sqlite3 FILE "..."` command is fine, and so is a single `INSERT` with five parenthesized rows.'
  - 'Text values take single quotes; the shell is happy with single quotes inside a double-quoted argument.'
  - 'Nothing in the header line belongs in the table.'
checks:
  - name: The database file exists with a visits table
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && sqlite3 visits.db "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'visits'"
    expect: "1"
  - name: The five records are stored, and only those
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && sqlite3 visits.db "SELECT count(*) || ' ' || sum(minutes) FROM visits"
    expect: 5 127
  - name: id is the primary key, and city, day and minutes are declared not null
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && sqlite3 visits.db "SELECT (SELECT count(*) FROM pragma_table_info('visits') WHERE name = 'id' AND pk = 1) || (SELECT count(*) FROM pragma_table_info('visits') WHERE name IN ('city', 'day', 'minutes') AND \"notnull\" = 1)"
    expect: "13"
  - name: The table is STRICT, so a word is not a number
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && sqlite3 visits.db "INSERT INTO visits VALUES (99, 'Tunis', '2026-03-04', 'eleven')" 2>&1 | grep -c "INTEGER column"
    expect: "1"
solution: |
  cd ~/lab/getting-started/what-a-relational-database-is
  sqlite3 visits.db 'CREATE TABLE visits (id INTEGER PRIMARY KEY, city TEXT NOT NULL, day TEXT NOT NULL, minutes INTEGER NOT NULL) STRICT'
  sqlite3 visits.db "INSERT INTO visits VALUES (1, 'Cairo', '2026-03-01', 34), (2, 'Lagos', '2026-03-01', 12), (3, 'Cairo', '2026-03-02', 51), (4, 'Nairobi', '2026-03-02', 7), (5, 'Lagos', '2026-03-03', 23)"
  sqlite3 visits.db 'SELECT count(*), sum(minutes) FROM visits'
```

```task
id: first-table-the-refusals
title: Collect the three refusals
goal: |
  Using the table from the first task, try to insert three rows that each break one rule, and keep what the engine says.

  Write the three error messages, in this order, to `refusals.txt` in the same directory: a row repeating an existing `id`, a row whose `minutes` is the text `'eleven'`, and a row whose `city` is `NULL`. One line per attempt, exactly as `sqlite3` printed it, and the table must still hold its five rows afterwards.
setup: |
  mkdir -p /home/learner/lab/getting-started/what-a-relational-database-is
hints:
  - 'An error goes to the standard error stream; `2>>` appends that stream to a file, and `>>` appends the standard output.'
  - 'Each attempt is a separate `sqlite3` command, so each message lands on its own line.'
  - 'A refused row is not stored, so the count cannot change.'
checks:
  - name: Three messages are recorded, in the order asked for
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && test "$(wc -l < refusals.txt)" = 3 && head -1 refusals.txt | grep -c "UNIQUE constraint failed. visits.id"
    expect: "1"
  - name: The second line is the type refusal and the third is the not-null refusal
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && sed -n 2p refusals.txt | grep -q "INTEGER column visits.minutes" && sed -n 3p refusals.txt | grep -q "NOT NULL constraint failed. visits.city" && echo both
    expect: both
  - name: The attempts stored nothing, and the ids they offered are not there
    run: cd /home/learner/lab/getting-started/what-a-relational-database-is && test -s refusals.txt && sqlite3 visits.db "SELECT count(*) || ' ' || (SELECT count(*) FROM visits WHERE id IN (6, 7)) FROM visits"
    expect: 5 0
solution: |
  cd ~/lab/getting-started/what-a-relational-database-is
  sqlite3 visits.db "INSERT INTO visits VALUES (3, 'Cairo', '2026-03-02', 14)" 2> refusals.txt
  sqlite3 visits.db "INSERT INTO visits VALUES (6, 'Cairo', '2026-03-02', 'eleven')" 2>> refusals.txt
  sqlite3 visits.db "INSERT INTO visits VALUES (7, NULL, '2026-03-02', 14)" 2>> refusals.txt
  cat refusals.txt
  sqlite3 visits.db 'SELECT count(*) FROM visits'
```
