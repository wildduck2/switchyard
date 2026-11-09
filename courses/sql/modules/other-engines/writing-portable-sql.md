---
id: writing-portable-sql
title: "Writing portable SQL"
objective: "Write upserts, returning clauses, limits and booleans across the three engines, and list what cannot be shared."
objectives:
  - "Write the shared core -- SELECT, joins, LIMIT n OFFSET m, COALESCE -- that runs unchanged on PostgreSQL, MySQL and SQLite."
  - "Spell an upsert, a returning clause, a boolean and a string concatenation for each engine, and know where MySQL diverges."
  - "List what cannot be shared, and choose the portable form: CONCAT over ||, LIMIT/OFFSET over FETCH FIRST, an explicit 0/1 integer."
---

## The portable core

The last lesson showed that behaviour differs across engines even when syntax does not. This lesson is the syntax itself: what you can write once and run everywhere, and where you must branch. Start with the large shared core. The lab drives all three engines from a driver `wp.py` in `/home/learner/lab/wp` -- the course PostgreSQL cluster through `psycopg`, the course MySQL server through `pymysql`, and a throwaway SQLite file -- and every subcommand builds its own fixtures and removes them, so the shared servers are left exactly as they were found.

```console runnable
$ python3 wp.py portable
The core of SQL is the same on every engine.
query: SELECT n FROM nums ORDER BY n LIMIT 2 OFFSET 1  (nums = 1..5)
postgresql : [2, 3]
mysql      : [2, 3]
sqlite     : [2, 3]
SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT ... OFFSET
behave the same everywhere; the differences live at the edges.
```

`SELECT`, `WHERE`, `JOIN`, `GROUP BY`, `ORDER BY` and `LIMIT n OFFSET m` are identical on all three; the same query returns the same two rows. Most SQL you write is this core. The differences are at the edges -- how you insert-or-update, read a key back, write a boolean, concatenate strings -- and the rest of the lesson is a tour of those edges.

## Upserts: three spellings

Insert-or-update is the first edge. All three engines can do it in one statement, but PostgreSQL and SQLite share one clause and MySQL has another.

```console runnable
$ python3 wp.py upsert
Insert-or-update, spelled differently on each engine.
postgresql : INSERT ... ON CONFLICT(id) DO UPDATE SET n=EXCLUDED.n
mysql      : INSERT ... AS new ON DUPLICATE KEY UPDATE n=new.n
sqlite     : INSERT ... ON CONFLICT(id) DO UPDATE SET n=excluded.n
Each turns a duplicate id=1 from 'a' into 'b':
postgresql : b
mysql      : b
sqlite     : b
PostgreSQL and SQLite share the ON CONFLICT clause; MySQL uses
its own ON DUPLICATE KEY UPDATE. All three reach the same row.
```

PostgreSQL and SQLite write `INSERT ... ON CONFLICT(id) DO UPDATE SET n = EXCLUDED.n` (SQLite spells the pseudo-table `excluded` in lower case). MySQL writes `INSERT ... AS new ON DUPLICATE KEY UPDATE n = new.n`. All three turn a duplicate `id = 1` from `'a'` into `'b'`; only the clause changes. If you support MySQL, the upsert is one of the statements you cannot write just once.

## RETURNING: two out of three

After an insert you often want the key the engine generated. PostgreSQL and SQLite hand it back from the insert itself with `RETURNING`; MySQL has no such clause.

```console runnable
$ python3 wp.py returning
Reading back a generated id: two engines return it, one cannot.
postgresql : INSERT ... RETURNING id -> 1
sqlite     : INSERT ... RETURNING id -> 1
mysql      : RETURNING unsupported (error 1064); LAST_INSERT_ID() -> 1
PostgreSQL and SQLite support RETURNING; MySQL has none and reads
the key back with LAST_INSERT_ID() in a second statement.
```

`INSERT ... RETURNING id` returns 1 on PostgreSQL and SQLite. On MySQL the same statement is a syntax error (1064); you insert, then read `LAST_INSERT_ID()` in a second statement. The values agree, but MySQL takes two round trips and a different spelling where the other two take one.

## Limits: the portable form and the standard one

Paging through results is common, and here the *portable* spelling and the *standard* spelling are not the same one. `LIMIT n OFFSET m` is understood by all three, while the SQL-standard `OFFSET ... FETCH FIRST` is not.

```console runnable
$ python3 wp.py limits
LIMIT n OFFSET m is portable; the standard spelling is not.
postgresql LIMIT 2 OFFSET 1          : [2, 3]
mysql      LIMIT 2 OFFSET 1          : [2, 3]
sqlite     LIMIT 2 OFFSET 1          : [2, 3]
The SQL-standard OFFSET ... FETCH FIRST runs on PostgreSQL only:
postgresql OFFSET 1 FETCH FIRST 2    : [2, 3]
mysql      OFFSET 1 FETCH FIRST 2    : error 1064 (unsupported)
Write LIMIT n OFFSET m on every engine and avoid FETCH FIRST.
```

`LIMIT 2 OFFSET 1` returns the same two rows everywhere. The standard `OFFSET 1 ROWS FETCH FIRST 2 ROWS ONLY` runs on PostgreSQL but is a syntax error on MySQL. This is the lesson's recurring irony: the most portable form is often not the one the standard blesses. Write `LIMIT n OFFSET m`.

## Booleans: one real type, two integers

A truth value is where the type systems diverge. PostgreSQL has a real `boolean`; MySQL and SQLite do not.

```console runnable
$ python3 wp.py booleans
A boolean is a real type on one engine and an integer on two.
postgresql : true,false -> (True, False)   type boolean
mysql      : true,false -> (1, 0)       type tinyint(1)
sqlite     : true,false -> (1, 0)       no boolean type
PostgreSQL stores a real boolean; MySQL keeps BOOLEAN as tinyint(1)
and SQLite as a plain 0 or 1 integer. A value written as true reads
back as 1 on two of the three, so compare against 0/1 to be safe.
```

On PostgreSQL `true` and `false` are a `boolean` and come back as true and false. On MySQL `BOOLEAN` is an alias for `tinyint(1)`, so they are 1 and 0; on SQLite there is no boolean type and they are the integers 1 and 0 as well. A value written as `true` reads back as `1` on two of the three engines, so compare against `0` and `1`, not against a portable boolean that does not exist.

## Concatenation: the trap in ||

Most portability problems are syntax errors you notice immediately. This one is worse: a statement that runs everywhere and returns the wrong answer on MySQL.

```console runnable
$ python3 wp.py concat
The || operator concatenates on two engines and means OR on MySQL.
postgresql : 'a' || 'b' -> 'ab'
sqlite     : 'a' || 'b' -> 'ab'
mysql      : 'a' || 'b' -> 0          (|| is logical OR here)
The one portable spelling is the CONCAT() function:
postgresql : concat('a','b') -> 'ab'
mysql      : concat('a','b') -> 'ab'
sqlite     : concat('a','b') -> 'ab'
|| looks portable but returns a silently wrong 0 on MySQL; CONCAT()
is the spelling that means the same thing on all three.
```

`'a' || 'b'` concatenates to `'ab'` on PostgreSQL and SQLite. On MySQL, `||` is the logical OR operator by default, so `'a' || 'b'` evaluates both strings as the number 0 and returns `0` -- no error, just a silently wrong result. The `CONCAT()` function means string concatenation on all three. Prefer `CONCAT()` to `||`, because `||` is the kind of bug that passes every test on the engine you developed against.

## Quoting an identifier

When a column name collides with a reserved word, you must quote it -- and the quote character differs.

```console runnable
$ python3 wp.py quoting
A reserved word used as a column is quoted differently.
The column is named `order`; each engine must quote it to read it.
postgresql : SELECT "order"  -> 7
sqlite     : SELECT "order"  -> 7
mysql      : SELECT `order`  -> 7
mysql      : SELECT "order"  -> order   (a string literal, not the column)
PostgreSQL and SQLite quote an identifier with "double quotes";
MySQL uses `backticks`, and reads "order" as the string 'order'.
```

PostgreSQL and SQLite quote an identifier with `"double quotes"`; MySQL uses `` `backticks` ``. Worse, the characters are not interchangeable: on MySQL `"order"` is a *string literal*, so `SELECT "order" FROM t` returns the text `order` for every row instead of the column. A double-quoted name is an identifier on two engines and a constant on the third -- another silent wrong answer. Keep reserved words out of identifiers, and quote per engine when you cannot.

## Auto-generated keys

A surrogate primary key that counts up is universal, but its declaration is written three different ways.

```console runnable
$ python3 wp.py autoincrement
Auto-generated keys: three declarations, the same 1, 2, 3.
postgresql : id int GENERATED ALWAYS AS IDENTITY -> [1, 2, 3]
mysql      : id int AUTO_INCREMENT               -> [1, 2, 3]
sqlite     : id INTEGER PRIMARY KEY (rowid)       -> [1, 2, 3]
The behaviour ports; the declaration does not. The key column must
be rewritten for each engine even though the result is identical.
```

PostgreSQL declares `id int GENERATED ALWAYS AS IDENTITY` (or the older `serial`), MySQL `id int AUTO_INCREMENT`, and SQLite makes an `INTEGER PRIMARY KEY` an alias for the rowid. All three assign 1, 2, 3 to three inserts. The behaviour ports perfectly; the declaration must be rewritten for each engine. This is the shape of most porting work: the same intent, a different spelling of the schema.

## What cannot be shared

Pull the edges together into one table. These are the points where a single statement will not serve all three engines.

```console runnable
$ python3 wp.py cannotshare
What cannot be shared, at a glance:
feature           postgresql        mysql             sqlite
upsert clause     ON CONFLICT       ON DUPLICATE KEY  ON CONFLICT
returning         yes               no (error 1064)   yes
|| operator       concatenate       logical OR        concatenate
boolean           real boolean      tinyint(1)        integer 0/1
identifier quote  "double"          `backtick`        "double"
auto key          IDENTITY/serial   AUTO_INCREMENT    INTEGER PK
The portable choices: CONCAT() over ||, LIMIT/OFFSET over FETCH
FIRST, an explicit 0/1 integer for truth, and a key column you
rewrite per engine. Write the shared core and localise the rest.
```

The upsert clause, `RETURNING`, the meaning of `||`, the boolean type, the identifier quote and the auto-key declaration all differ. The portable choices are the discipline: `CONCAT()` over `||`, `LIMIT/OFFSET` over `FETCH FIRST`, an explicit 0/1 integer for truth, and a key column you rewrite per engine. Write the large shared core once, and wrap the few divergent statements behind whatever picks the engine.

## The rule

Portable SQL is not a dialect you write in; it is a discipline of staying inside the shared core and localising the edges.

```console runnable
$ python3 wp.py rule
The rule: write the shared core, and localise the edges.
1. SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT n OFFSET m
   are the same on all three; build on them.
2. Upserts differ: ON CONFLICT on PostgreSQL and SQLite, ON
   DUPLICATE KEY UPDATE on MySQL.
3. RETURNING works on PostgreSQL and SQLite; MySQL uses
   LAST_INSERT_ID() instead.
4. Use CONCAT() not ||, which is logical OR on MySQL, and avoid
   the standard FETCH FIRST that MySQL rejects.
5. A boolean is real on PostgreSQL and an integer 0/1 elsewhere;
   quote identifiers with "double quotes" or `backticks` per engine.
6. Auto keys are IDENTITY, AUTO_INCREMENT or an INTEGER rowid: the
   behaviour ports, the declaration is rewritten each time.
```

Build on `SELECT`, `WHERE`, `JOIN`, `GROUP BY`, `ORDER BY`, `LIMIT n OFFSET m`, `COALESCE` and `CASE`, which are the same everywhere. Branch for the upsert, `RETURNING` versus `LAST_INSERT_ID()`, `CONCAT()` instead of `||`, the boolean read as 0/1, the identifier quote, and the auto-key declaration. The next lesson is the whole job end to end: moving a schema and its data from one engine to another, and reporting everything the port changed or lost.

```quiz
id: q-wp-portable
question: "Which of these runs unchanged on PostgreSQL, MySQL and SQLite?"
options:
  - text: "SELECT ... ORDER BY ... LIMIT n OFFSET m -- the shared core of SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT/OFFSET."
    correct: true
    explain: "The large core of SQL -- selection, joins, grouping, ordering and LIMIT n OFFSET m -- behaves identically on all three engines."
  - text: "An upsert written with ON CONFLICT ... DO UPDATE."
    why: "ON CONFLICT is PostgreSQL and SQLite syntax; MySQL uses ON DUPLICATE KEY UPDATE, so the upsert does not port unchanged."
  - text: "String concatenation written with the || operator."
    why: "On MySQL || is logical OR, not concatenation, so 'a' || 'b' returns a wrong answer; this does not port."
  - text: "A column read back with RETURNING after an INSERT."
    why: "RETURNING works on PostgreSQL and SQLite but is a syntax error on MySQL, so it is not part of the portable core."
```

```quiz
id: q-wp-upsert
question: "How do you write an insert-or-update on each of the three engines?"
options:
  - text: "ON CONFLICT ... DO UPDATE on PostgreSQL and SQLite; ON DUPLICATE KEY UPDATE on MySQL."
    correct: true
    explain: "PostgreSQL and SQLite share the ON CONFLICT clause, while MySQL has its own ON DUPLICATE KEY UPDATE; all three reach the same row."
  - text: "ON CONFLICT ... DO UPDATE on all three engines."
    why: "MySQL does not support ON CONFLICT; it uses ON DUPLICATE KEY UPDATE, so the upsert cannot be written just once."
  - text: "MERGE on all three, as the SQL standard defines it."
    why: "None of these three engines is driven by MERGE here; PostgreSQL and SQLite use ON CONFLICT and MySQL uses ON DUPLICATE KEY UPDATE."
  - text: "REPLACE INTO on all three engines."
    why: "REPLACE INTO is MySQL/SQLite-specific and deletes-then-inserts rather than updating; PostgreSQL uses ON CONFLICT, so this is not the portable upsert."
```

```quiz
id: q-wp-returning
question: "You want the generated id straight back from an INSERT. What works on each engine?"
options:
  - text: "RETURNING on PostgreSQL and SQLite; MySQL has no RETURNING and reads LAST_INSERT_ID() in a second statement."
    correct: true
    explain: "PostgreSQL and SQLite support INSERT ... RETURNING; on MySQL that is a syntax error (1064), so you insert and then call LAST_INSERT_ID()."
  - text: "RETURNING works on all three engines."
    why: "RETURNING is a syntax error on MySQL (1064); only PostgreSQL and SQLite support it."
  - text: "None of the three support RETURNING; all use LAST_INSERT_ID()."
    why: "PostgreSQL and SQLite do support RETURNING; LAST_INSERT_ID() is the MySQL-only fallback."
  - text: "RETURNING works only on PostgreSQL; SQLite and MySQL both use LAST_INSERT_ID()."
    why: "SQLite supports RETURNING too (since 3.35); only MySQL needs LAST_INSERT_ID()."
```

```quiz
id: q-wp-limits
question: "Which paging clause is portable across all three engines, and which is not?"
options:
  - text: "LIMIT n OFFSET m is portable; the SQL-standard OFFSET ... FETCH FIRST is a syntax error on MySQL."
    correct: true
    explain: "All three accept LIMIT n OFFSET m, but the standard FETCH FIRST runs on PostgreSQL and is rejected by MySQL, so the portable form is not the standard one."
  - text: "FETCH FIRST is portable because it is the SQL standard."
    why: "Being standard does not make it portable here: MySQL rejects FETCH FIRST with a syntax error. LIMIT/OFFSET is the portable form."
  - text: "Neither is portable; each engine needs its own paging syntax."
    why: "LIMIT n OFFSET m works on all three; it is the portable choice."
  - text: "LIMIT n OFFSET m works only on MySQL and SQLite, not PostgreSQL."
    why: "PostgreSQL accepts LIMIT n OFFSET m as well; it is understood by all three engines."
```

```quiz
id: q-wp-booleans
question: "You declare a BOOLEAN column and store true. What type and value do you read back on MySQL and SQLite?"
options:
  - text: "An integer: tinyint(1) storing 1 on MySQL, and a plain 0/1 integer on SQLite -- neither has a real boolean type."
    correct: true
    explain: "Only PostgreSQL has a real boolean; MySQL maps BOOLEAN to tinyint(1) and SQLite stores 0/1 integers, so true reads back as 1."
  - text: "A real boolean true on both, as on PostgreSQL."
    why: "Only PostgreSQL has a boolean type; MySQL stores tinyint(1) and SQLite an integer, both reading back as 1."
  - text: "A single bit on MySQL and a boolean on SQLite."
    why: "MySQL's BOOLEAN is tinyint(1), not bit; SQLite has no boolean and stores a 0/1 integer."
  - text: "The string 'true' on both engines."
    why: "Neither stores the text 'true'; both store the integer 1, which is why you compare against 0/1."
```

```quiz
id: q-wp-concat
question: "What does 'a' || 'b' evaluate to on MySQL with default settings, and why is that a portability trap?"
options:
  - text: "0 -- on MySQL || is logical OR, so it is a silently wrong result rather than an error; use CONCAT() instead."
    correct: true
    explain: "MySQL reads || as logical OR, casting both strings to 0, so 'a' || 'b' is 0 with no error; CONCAT() concatenates on all three."
  - text: "'ab' -- || concatenates on MySQL as it does elsewhere."
    why: "By default MySQL's || is logical OR, not concatenation, so the result is 0, not 'ab'."
  - text: "A syntax error, which is easy to catch in testing."
    why: "It is not an error; || runs and returns 0 silently, which is exactly why it is a dangerous trap. CONCAT() is the portable fix."
  - text: "NULL, because the strings are not numbers."
    why: "MySQL casts the strings to 0 for the OR, giving 0, not NULL; the portable spelling is CONCAT()."
```

```quiz
id: q-wp-quoting
question: "On MySQL, a column is named order; you select it with order wrapped in double quotes. What comes back?"
options:
  - text: "The string 'order' for every row -- on MySQL a double-quoted name is a string literal, not an identifier; you must use `order` in backticks."
    correct: true
    explain: "MySQL treats a double-quoted order as a string constant, so the query returns the literal text; the identifier quote on MySQL is the backtick."
  - text: "The values of the order column, as on PostgreSQL."
    why: "On MySQL double quotes make a string literal, not an identifier, so you get the text 'order', not the column. Use backticks."
  - text: "A syntax error, because order is a reserved word."
    why: "It is not an error: a double-quoted order parses as a string constant and the query succeeds, returning the wrong data. Backticks read the column."
  - text: "NULL, because the column cannot be resolved."
    why: "The query does not resolve the column at all; it returns the string 'order'. The fix is `order` in backticks."
```

```quiz
id: q-wp-autoincrement
question: "How is an auto-incrementing primary key declared on PostgreSQL, MySQL and SQLite?"
options:
  - text: "GENERATED ALWAYS AS IDENTITY (or serial) on PostgreSQL, AUTO_INCREMENT on MySQL, and INTEGER PRIMARY KEY (the rowid alias) on SQLite."
    correct: true
    explain: "The behaviour -- assigning 1, 2, 3 -- is identical, but each engine spells the key column differently, so the declaration is rewritten per engine."
  - text: "AUTO_INCREMENT on all three engines."
    why: "AUTO_INCREMENT is MySQL-specific; PostgreSQL uses IDENTITY/serial and SQLite uses an INTEGER PRIMARY KEY rowid alias."
  - text: "All three use the SERIAL keyword."
    why: "SERIAL is PostgreSQL shorthand; MySQL uses AUTO_INCREMENT and SQLite an INTEGER PRIMARY KEY, so SERIAL is not portable."
  - text: "None need a declaration; every table has an implicit auto key."
    why: "You must declare the key column on each engine; the three spellings differ even though the resulting 1, 2, 3 is the same."
```

```quiz
id: q-wp-cannotshare
question: "Which set of choices keeps the most SQL portable across the three engines?"
options:
  - text: "CONCAT() over ||, LIMIT/OFFSET over FETCH FIRST, an explicit 0/1 integer for truth, and a key column rewritten per engine."
    correct: true
    explain: "These are the portable forms at each edge; writing them keeps the shared core large and the engine-specific branches few."
  - text: "|| for concatenation, FETCH FIRST for paging, and a boolean type everywhere."
    why: "Each of these fails on MySQL: || is OR, FETCH FIRST is rejected, and there is no boolean type. They are the non-portable choices."
  - text: "Always use each engine's native syntax and never share any statement."
    why: "Most SQL -- the SELECT/JOIN/LIMIT core -- does port; abandoning it entirely throws away the shared core the lesson is built on."
  - text: "Write only MySQL syntax, since the others are supersets of it."
    why: "The others are not supersets of MySQL: ON DUPLICATE KEY UPDATE, backticks and || as OR are MySQL-specific and fail elsewhere."
```

## Practical tasks

```task
id: wp-t1
title: "The portable core"
folder: /home/learner/lab/wp-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/wp-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/wp.py $W/wp.py
  echo "setup done"
goal: |
  A folder with `wp.py` is ready; each subcommand builds and drops its own fixtures across the three engines. Record what runs unchanged everywhere.
  portable.txt: the shared SELECT with LIMIT n OFFSET m on all three engines.
  limits.txt: the portable LIMIT/OFFSET and the standard FETCH FIRST MySQL rejects.
  coalesce.txt: COALESCE returning the same value on all three.
  datatypes.txt: integer, varchar and timestamp and how each engine reports them.
hints:
  - 'The subcommands are portable, limits, coalesce and datatypes, one per file.'
  - 'SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT n OFFSET m are the same on all three.'
  - 'LIMIT n OFFSET m is portable; the standard OFFSET ... FETCH FIRST is a syntax error on MySQL.'
  - 'COALESCE and CASE are part of the shared core and need no branching.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/wp-t1
  W=/home/learner/lab/wp-t1
  echo "=== the portable core" > $W/portable.txt
  python3 wp.py portable >> $W/portable.txt
  echo "=== limits that port and the standard that does not" > $W/limits.txt
  python3 wp.py limits >> $W/limits.txt
  echo "=== coalesce is part of the shared core" > $W/coalesce.txt
  python3 wp.py coalesce >> $W/coalesce.txt
  echo "=== the common types and their reported names" > $W/datatypes.txt
  python3 wp.py datatypes >> $W/datatypes.txt
  cd $W
  for F in portable.txt limits.txt coalesce.txt datatypes.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' portable.txt limits.txt coalesce.txt datatypes.txt
  ls -1 portable.txt limits.txt coalesce.txt datatypes.txt
checks:
  - name: "the portable core"
    run: cd /home/learner/lab/wp-t1 && test -s portable.txt && cat portable.txt
    expect: |
      === the portable core
      The core of SQL is the same on every engine.
      query: SELECT n FROM nums ORDER BY n LIMIT 2 OFFSET 1  (nums = 1..5)
      postgresql : [2, 3]
      mysql      : [2, 3]
      sqlite     : [2, 3]
      SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT ... OFFSET
      behave the same everywhere; the differences live at the edges.
  - name: "limits that port and the standard that does not"
    run: cd /home/learner/lab/wp-t1 && test -s limits.txt && cat limits.txt
    expect: |
      === limits that port and the standard that does not
      LIMIT n OFFSET m is portable; the standard spelling is not.
      postgresql LIMIT 2 OFFSET 1          : [2, 3]
      mysql      LIMIT 2 OFFSET 1          : [2, 3]
      sqlite     LIMIT 2 OFFSET 1          : [2, 3]
      The SQL-standard OFFSET ... FETCH FIRST runs on PostgreSQL only:
      postgresql OFFSET 1 FETCH FIRST 2    : [2, 3]
      mysql      OFFSET 1 FETCH FIRST 2    : error 1064 (unsupported)
      Write LIMIT n OFFSET m on every engine and avoid FETCH FIRST.
  - name: "coalesce is part of the shared core"
    run: cd /home/learner/lab/wp-t1 && test -s coalesce.txt && cat coalesce.txt
    expect: |
      === coalesce is part of the shared core
      COALESCE and CASE are standard and run unchanged on all three.
      postgresql : coalesce(NULL,NULL,'x') -> 'x'
      mysql      : coalesce(NULL,NULL,'x') -> 'x'
      sqlite     : coalesce(NULL,NULL,'x') -> 'x'
      NULL handling, three-valued logic, COALESCE and CASE are part of
      the shared core: lean on them instead of engine-specific functions.
  - name: "the common types and their reported names"
    run: cd /home/learner/lab/wp-t1 && test -s datatypes.txt && cat datatypes.txt
    expect: |
      === the common types and their reported names
      The common types port; their reported names do not.
      postgresql : integer, character varying, timestamp without time zone
      mysql      : int, varchar, timestamp
      sqlite     : INTEGER, varchar(10), timestamp
      integer, varchar and timestamp exist everywhere, but PostgreSQL
      reports character varying, MySQL trims to varchar, and SQLite keeps
      the text you declared as the column's affinity. The type ports; the
      catalog name you read back does not.
```

```task
id: wp-t2
title: "Insert, update and read back"
folder: /home/learner/lab/wp-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/wp-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/wp.py $W/wp.py
  echo "setup done"
goal: |
  The same driver is ready here. Record the write-side differences: the upsert, the returning clause, the auto key and the boolean.
  upsert.txt: insert-or-update spelled for each engine, all reaching the same row.
  returning.txt: RETURNING on PostgreSQL and SQLite, LAST_INSERT_ID() on MySQL.
  autoincrement.txt: the three auto-key declarations all assigning 1, 2, 3.
  booleans.txt: a real boolean on PostgreSQL and integer 0/1 on the others.
hints:
  - 'The subcommands are upsert, returning, autoincrement and booleans, one per file.'
  - 'PostgreSQL and SQLite use ON CONFLICT; MySQL uses ON DUPLICATE KEY UPDATE.'
  - 'RETURNING works on PostgreSQL and SQLite; MySQL reads the key with LAST_INSERT_ID().'
  - 'BOOLEAN is a real type on PostgreSQL, tinyint(1) on MySQL and a 0/1 integer on SQLite.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/wp-t2
  W=/home/learner/lab/wp-t2
  echo "=== the three upsert spellings" > $W/upsert.txt
  python3 wp.py upsert >> $W/upsert.txt
  echo "=== returning on two engines and last_insert_id on the third" > $W/returning.txt
  python3 wp.py returning >> $W/returning.txt
  echo "=== the three auto-key declarations" > $W/autoincrement.txt
  python3 wp.py autoincrement >> $W/autoincrement.txt
  echo "=== one real boolean and two integers" > $W/booleans.txt
  python3 wp.py booleans >> $W/booleans.txt
  cd $W
  for F in upsert.txt returning.txt autoincrement.txt booleans.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' upsert.txt returning.txt autoincrement.txt booleans.txt
  ls -1 upsert.txt returning.txt autoincrement.txt booleans.txt
checks:
  - name: "the three upsert spellings"
    run: cd /home/learner/lab/wp-t2 && test -s upsert.txt && cat upsert.txt
    expect: |
      === the three upsert spellings
      Insert-or-update, spelled differently on each engine.
      postgresql : INSERT ... ON CONFLICT(id) DO UPDATE SET n=EXCLUDED.n
      mysql      : INSERT ... AS new ON DUPLICATE KEY UPDATE n=new.n
      sqlite     : INSERT ... ON CONFLICT(id) DO UPDATE SET n=excluded.n
      Each turns a duplicate id=1 from 'a' into 'b':
      postgresql : b
      mysql      : b
      sqlite     : b
      PostgreSQL and SQLite share the ON CONFLICT clause; MySQL uses
      its own ON DUPLICATE KEY UPDATE. All three reach the same row.
  - name: "returning on two engines and last_insert_id on the third"
    run: cd /home/learner/lab/wp-t2 && test -s returning.txt && cat returning.txt
    expect: |
      === returning on two engines and last_insert_id on the third
      Reading back a generated id: two engines return it, one cannot.
      postgresql : INSERT ... RETURNING id -> 1
      sqlite     : INSERT ... RETURNING id -> 1
      mysql      : RETURNING unsupported (error 1064); LAST_INSERT_ID() -> 1
      PostgreSQL and SQLite support RETURNING; MySQL has none and reads
      the key back with LAST_INSERT_ID() in a second statement.
  - name: "the three auto-key declarations"
    run: cd /home/learner/lab/wp-t2 && test -s autoincrement.txt && cat autoincrement.txt
    expect: |
      === the three auto-key declarations
      Auto-generated keys: three declarations, the same 1, 2, 3.
      postgresql : id int GENERATED ALWAYS AS IDENTITY -> [1, 2, 3]
      mysql      : id int AUTO_INCREMENT               -> [1, 2, 3]
      sqlite     : id INTEGER PRIMARY KEY (rowid)       -> [1, 2, 3]
      The behaviour ports; the declaration does not. The key column must
      be rewritten for each engine even though the result is identical.
  - name: "one real boolean and two integers"
    run: cd /home/learner/lab/wp-t2 && test -s booleans.txt && cat booleans.txt
    expect: |
      === one real boolean and two integers
      A boolean is a real type on one engine and an integer on two.
      postgresql : true,false -> (True, False)   type boolean
      mysql      : true,false -> (1, 0)       type tinyint(1)
      sqlite     : true,false -> (1, 0)       no boolean type
      PostgreSQL stores a real boolean; MySQL keeps BOOLEAN as tinyint(1)
      and SQLite as a plain 0 or 1 integer. A value written as true reads
      back as 1 on two of the three, so compare against 0/1 to be safe.
```

```task
id: wp-t3
title: "What cannot be shared"
folder: /home/learner/lab/wp-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/wp-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/wp.py $W/wp.py
  echo "setup done"
goal: |
  The driver is ready here too. Record the two silent traps, the summary and the rule.
  concat.txt: || concatenating on two engines and meaning OR on MySQL, and CONCAT().
  quoting.txt: double quotes versus backticks, and "order" as a string on MySQL.
  cannotshare.txt: the table of what cannot be shared and the portable choices.
  rule.txt: the rule for writing portable SQL.
hints:
  - 'The subcommands are concat, quoting, cannotshare and rule, one per file.'
  - 'On MySQL || is logical OR, so ''a'' || ''b'' is a silently wrong 0; CONCAT() is portable.'
  - 'PostgreSQL and SQLite quote identifiers with double quotes; MySQL uses backticks.'
  - 'The portable choices are CONCAT() over ||, LIMIT/OFFSET over FETCH FIRST, and a 0/1 integer for truth.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/wp-t3
  W=/home/learner/lab/wp-t3
  echo "=== the trap in the || operator" > $W/concat.txt
  python3 wp.py concat >> $W/concat.txt
  echo "=== quoting an identifier per engine" > $W/quoting.txt
  python3 wp.py quoting >> $W/quoting.txt
  echo "=== what cannot be shared" > $W/cannotshare.txt
  python3 wp.py cannotshare >> $W/cannotshare.txt
  echo "=== the rule for portable sql" > $W/rule.txt
  python3 wp.py rule >> $W/rule.txt
  cd $W
  for F in concat.txt quoting.txt cannotshare.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' concat.txt quoting.txt cannotshare.txt rule.txt
  ls -1 concat.txt quoting.txt cannotshare.txt rule.txt
checks:
  - name: "the trap in the || operator"
    run: cd /home/learner/lab/wp-t3 && test -s concat.txt && cat concat.txt
    expect: |
      === the trap in the || operator
      The || operator concatenates on two engines and means OR on MySQL.
      postgresql : 'a' || 'b' -> 'ab'
      sqlite     : 'a' || 'b' -> 'ab'
      mysql      : 'a' || 'b' -> 0          (|| is logical OR here)
      The one portable spelling is the CONCAT() function:
      postgresql : concat('a','b') -> 'ab'
      mysql      : concat('a','b') -> 'ab'
      sqlite     : concat('a','b') -> 'ab'
      || looks portable but returns a silently wrong 0 on MySQL; CONCAT()
      is the spelling that means the same thing on all three.
  - name: "quoting an identifier per engine"
    run: cd /home/learner/lab/wp-t3 && test -s quoting.txt && cat quoting.txt
    expect: |
      === quoting an identifier per engine
      A reserved word used as a column is quoted differently.
      The column is named `order`; each engine must quote it to read it.
      postgresql : SELECT "order"  -> 7
      sqlite     : SELECT "order"  -> 7
      mysql      : SELECT `order`  -> 7
      mysql      : SELECT "order"  -> order   (a string literal, not the column)
      PostgreSQL and SQLite quote an identifier with "double quotes";
      MySQL uses `backticks`, and reads "order" as the string 'order'.
  - name: "what cannot be shared"
    run: cd /home/learner/lab/wp-t3 && test -s cannotshare.txt && cat cannotshare.txt
    expect: |
      === what cannot be shared
      What cannot be shared, at a glance:
      feature           postgresql        mysql             sqlite
      upsert clause     ON CONFLICT       ON DUPLICATE KEY  ON CONFLICT
      returning         yes               no (error 1064)   yes
      || operator       concatenate       logical OR        concatenate
      boolean           real boolean      tinyint(1)        integer 0/1
      identifier quote  "double"          `backtick`        "double"
      auto key          IDENTITY/serial   AUTO_INCREMENT    INTEGER PK
      The portable choices: CONCAT() over ||, LIMIT/OFFSET over FETCH
      FIRST, an explicit 0/1 integer for truth, and a key column you
      rewrite per engine. Write the shared core and localise the rest.
  - name: "the rule for portable sql"
    run: cd /home/learner/lab/wp-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for portable sql
      The rule: write the shared core, and localise the edges.
      1. SELECT, WHERE, JOIN, GROUP BY, ORDER BY and LIMIT n OFFSET m
         are the same on all three; build on them.
      2. Upserts differ: ON CONFLICT on PostgreSQL and SQLite, ON
         DUPLICATE KEY UPDATE on MySQL.
      3. RETURNING works on PostgreSQL and SQLite; MySQL uses
         LAST_INSERT_ID() instead.
      4. Use CONCAT() not ||, which is logical OR on MySQL, and avoid
         the standard FETCH FIRST that MySQL rejects.
      5. A boolean is real on PostgreSQL and an integer 0/1 elsewhere;
         quote identifiers with "double quotes" or `backticks` per engine.
      6. Auto keys are IDENTITY, AUTO_INCREMENT or an INTEGER rowid: the
         behaviour ports, the declaration is rewritten each time.
```
