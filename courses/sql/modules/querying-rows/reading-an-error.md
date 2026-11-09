---
id: reading-an-error
title: Reading an error
summary: "A Postgres error has five parts and a five-character code, and each part answers a different question. Where the caret points, what DETAIL adds that the message cannot, what CONTEXT says about who called what, the SQLSTATE an application should branch on, and the exit status a script should check."
minutes: 30
objectives:
  - Name the parts of a psql error and say which of them your own statement produced
  - Read the LINE number and caret as a position inside the statement you sent
  - Turn on the SQLSTATE and explain what its first two characters mean
  - Use DETAIL and CONTEXT to find the row, the column or the caller at fault
  - Make a script stop at the first error, and check the exit status psql returns
sources:
  - title: "PostgreSQL error codes appendix"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
  - title: "PostgreSQL psql reference"
    url: https://www.postgresql.org/docs/18/app-psql.html
  - title: "PostgreSQL error reporting and logging"
    url: https://www.postgresql.org/docs/18/runtime-config-logging.html
resources:
  - title: "PostgreSQL message style guide"
    url: https://www.postgresql.org/docs/18/error-style-guide.html
    kind: docs
    note: "The rules the server follows for its own messages, which is why the primary message is one line with no full stop and the explanation always lands in DETAIL or HINT."
  - title: "psycopg errors and SQLSTATE classes"
    url: https://www.psycopg.org/psycopg3/docs/api/errors.html
    kind: reference
    note: "How a driver turns the codes in this lesson into exception classes, which is what application code catches instead of matching on message text."
---

## A table to break

```console runnable
$ psql -c "CREATE TABLE parts (id int PRIMARY KEY, code text UNIQUE, qty int CHECK (qty > 0))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO parts VALUES (1, 'aa', 5)"
INSERT 0 1
```

Three constraints on three columns, which is enough to produce most of the errors in this lesson on purpose.

## The parts of an error

The first and smallest error has two parts, a message and a position:

```console runnable
$ psql -c "SELECT * FROM shelves"
ERROR:  relation "shelves" does not exist
LINE 1: SELECT * FROM shelves
                      ^
```

The `ERROR:` line is the primary message. It is one line, it does not end in a full stop, and by the server's own style rules it never explains itself: the explanation, when there is one, arrives in a `DETAIL` or `HINT` line. The `LINE 1:` line is a copy of your statement, and the caret under it is the position the server reached when it gave up.

A typo in a keyword produces the same shape with the caret at the start:

```console runnable
$ psql -c "SELEC 1"
ERROR:  syntax error at or near "SELEC"
LINE 1: SELEC 1
        ^
```

A typo in a column adds a third part, the hint, which is the server guessing what you meant:

```console runnable
$ psql -c "SELECT cod FROM parts"
ERROR:  column "cod" does not exist
LINE 1: SELECT cod FROM parts
               ^
HINT:  Perhaps you meant to reference the column "parts.code".
```

The hint is a suggestion and nothing more. It is computed from the names in scope, it is sometimes wrong, and it is never part of what a program should match on.

## The caret is a position in your statement

The LINE number counts lines of the statement the server received, not lines of a file on your disk, and not anything inside the server. Write the same query across five lines:

```console runnable
$ printf 'SELECT id,\n       code,\n       qty\n  FROM parts\n WHERE cod = $$aa$$;\n' > q.sql
```

```console runnable
$ cat q.sql
SELECT id,
       code,
       qty
  FROM parts
 WHERE cod = $$aa$$;
```

```console runnable
$ psql -f q.sql
psql:q.sql:5: ERROR:  column "cod" does not exist
LINE 5:  WHERE cod = $$aa$$;
               ^
HINT:  Perhaps you meant to reference the column "parts.code".
```

Two different numbers appear here and they agree by luck. The `psql:q.sql:5:` prefix is psql saying which line of the file it was reading, and the `LINE 5:` is the server saying which line of the statement it was parsing. When one statement spans lines 40 to 48 of a file, psql says 40 and the server says 9.

Plenty of errors have no position at all, because nothing went wrong with the text. Division by zero is found while the query runs, long after parsing:

```console runnable
$ psql -c "SELECT 1/0"
ERROR:  division by zero
```

## The five characters that identify the error

Every error carries a SQLSTATE, and psql hides it by default. Ask for it with the `VERBOSITY` setting:

```console runnable
$ psql -v VERBOSITY=verbose -tAc "SELECT 1/0"
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```

`22012` is the code. The `LOCATION` line is the function and source line inside the server that raised it, which is occasionally useful when reading the server's source and is never stable across releases, so nothing should ever match on it.

The shortest form prints the code and nothing else:

```console runnable
$ psql -v VERBOSITY=sqlstate -tAc "SELECT 1/0"
ERROR:  22012
```

Inside an interactive session the same two settings are written `\set VERBOSITY verbose` and `\set VERBOSITY default`.

Collecting a few codes shows the pattern:

```console runnable
$ for q in "SELECT 1/0" "SELECT 'x'::int" "INSERT INTO parts VALUES (1,'zz',1)" "INSERT INTO parts VALUES (3,'cc',0)" "SELEC 1" "SELECT * FROM nope" "SELECT nocol FROM parts"; do printf '%s -> ' "$q"; psql -v VERBOSITY=sqlstate -tAc "$q" 2>&1 | head -1; done
SELECT 1/0 -> ERROR:  22012
SELECT 'x'::int -> ERROR:  22P02
INSERT INTO parts VALUES (1,'zz',1) -> ERROR:  23505
INSERT INTO parts VALUES (3,'cc',0) -> ERROR:  23514
SELEC 1 -> ERROR:  42601
SELECT * FROM nope -> ERROR:  42P01
SELECT nocol FROM parts -> ERROR:  42703
```

The first two characters are the class and the last three are the condition inside it. Both bad arithmetic and a bad cast are class 22, both constraint violations are class 23, and the three mistakes in the text are class 42. The classes worth knowing by sight:

| Class | Meaning | Example |
| --- | --- | --- |
| 00 | successful completion | 00000 |
| 01 | warning | 01000 |
| 02 | no data | 02000, from a cursor or a PL/pgSQL fetch |
| 08 | connection exception | 08006 connection_failure |
| 22 | data exception | 22012 division_by_zero, 22P02 invalid_text_representation |
| 23 | integrity constraint violation | 23505 unique_violation, 23503 foreign_key_violation |
| 25 | invalid transaction state | 25P02 in_failed_sql_transaction |
| 40 | transaction rollback | 40001 serialization_failure, 40P01 deadlock_detected |
| 42 | syntax error or access rule violation | 42601 syntax_error, 42P01 undefined_table |
| 53 | insufficient resources | 53300 too_many_connections |
| 57 | operator intervention | 57014 query_canceled |

A code ending in a letter, such as `22P02`, is one Postgres invented because the standard has no condition for it. The appendix in the sources lists all of them with the condition name beside each code, and that name is what a driver turns into an exception class. This is the part of an error to branch on: messages are translated and get reworded between releases, and the code does not change.

Two classes are worth noticing now and come back later. A 40001 or 40P01 means the statement was fine and lost a race, so the right response is to run the whole transaction again, which [[transactions]] covers. A 23505 on an insert often means somebody else inserted the same key a moment earlier, which is a conflict to handle rather than a bug to fix.

## DETAIL names the row and the key

The four constraints produce four messages, and the useful half of each is in the DETAIL line:

```console runnable
$ psql -c "INSERT INTO parts VALUES (2, 'aa', 5)"
ERROR:  duplicate key value violates unique constraint "parts_code_key"
DETAIL:  Key (code)=(aa) already exists.
```

```console runnable
$ psql -c "INSERT INTO parts VALUES (3, 'bb', 0)"
ERROR:  new row for relation "parts" violates check constraint "parts_qty_check"
DETAIL:  Failing row contains (3, bb, 0).
```

```console runnable
$ psql -c "INSERT INTO parts VALUES (NULL, 'cc', 1)"
ERROR:  null value in column "id" of relation "parts" violates not-null constraint
DETAIL:  Failing row contains (null, cc, 1).
```

```console runnable
$ psql -c "CREATE TABLE uses (id int PRIMARY KEY, part_id int REFERENCES parts (id))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO uses VALUES (1, 99)"
ERROR:  insert or update on table "uses" violates foreign key constraint "uses_part_id_fkey"
DETAIL:  Key (part_id)=(99) is not present in table "parts".
```

Each message names the constraint, and each DETAIL names the data. Notice that the two with `Failing row contains` print the whole row, including columns you did not mention, which is why a server log full of these can leak the contents of a table to anybody who can read the log.

Verbose mode breaks the same error into fields:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO parts VALUES (2, 'aa', 5)"
ERROR:  23505: duplicate key value violates unique constraint "parts_code_key"
DETAIL:  Key (code)=(aa) already exists.
SCHEMA NAME:  public
TABLE NAME:  parts
CONSTRAINT NAME:  parts_code_key
LOCATION:  _bt_check_unique, nbtinsert.c:666
```

The schema, table, column and constraint arrive as separate fields in the protocol, which is how a driver can tell you which constraint failed without parsing English. The code and those fields are the whole stable interface of an error.

## CONTEXT says who was running what

A failure inside a bulk load tells you where in the input it happened:

```console runnable
$ printf '7,gg,5\n8,hh,x\n' > err.csv
```

```console runnable
$ psql -c "\copy parts FROM err.csv WITH (FORMAT csv)"
ERROR:  invalid input syntax for type integer: "x"
CONTEXT:  COPY parts, line 2, column qty: "x"
```

The message is the same one a bad cast gives, and the CONTEXT line turns it into something you can act on, naming the input line, the column and the offending text. The copy is one statement, so nothing at all was loaded:

```console runnable
$ psql -tAc "SELECT count(*) FROM parts"
1
```

CONTEXT also appears when the failing statement is not the one you sent:

```console runnable
$ psql -c "CREATE FUNCTION bad() RETURNS int LANGUAGE sql AS 'SELECT 1/0'"
CREATE FUNCTION
```

```console runnable
$ psql -c "SELECT bad()"
ERROR:  division by zero
CONTEXT:  SQL function "bad" during inlining
```

In a PL/pgSQL function the CONTEXT becomes a stack, one line per frame, with the line number inside each function body. That is the first thing to read when an error arrives from a trigger you forgot existed.

## An error poisons the rest of its transaction

Three statements in a file, with a mistake in the middle, inside an explicit transaction:

```console runnable
$ printf 'BEGIN;\nSELECT 1/0;\nSELECT 1 AS after;\nCOMMIT;\n' > abort.sql
```

```console runnable
$ psql -tA -f abort.sql
BEGIN
psql:abort.sql:2: ERROR:  division by zero
psql:abort.sql:3: ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

The third statement never ran, and the `COMMIT` came back as `ROLLBACK`, because a transaction that has seen an error can do nothing but end. That second message, 25P02, is one of the most misread errors in Postgres: it is not a new problem, it is the echo of the first one, and the only interesting error is the one above it.

## What a script gets back

The error text goes to standard error, not standard output, so a redirection that only catches one of them loses it:

```console runnable
$ psql -c "SELECT 1/0" 2>/dev/null; echo "rc=$?"
rc=1
```

```console runnable
$ psql -c "SELECT 1/0" 2>&1 >/dev/null | head -1
ERROR:  division by zero
```

By default psql runs a whole file whatever happens in it, and reports success at the end:

```console runnable
$ printf "INSERT INTO parts VALUES (10, 'jj', 1);\nINSERT INTO parts VALUES (11, 'aa', 1);\nINSERT INTO parts VALUES (12, 'kk', 1);\n" > work.sql
```

```console runnable
$ psql -q -f work.sql; echo "rc=$?"
psql:work.sql:2: ERROR:  duplicate key value violates unique constraint "parts_code_key"
DETAIL:  Key (code)=(aa) already exists.
rc=0
```

```console runnable
$ psql -tAc "SELECT string_agg(id::text, ',' ORDER BY id) FROM parts WHERE id >= 10"
10,12
```

Two of the three rows are in, the exit status is zero, and a script that checked only the status has just reported success. `ON_ERROR_STOP` is the setting that makes psql behave the way a deployment script needs:

```console runnable
$ psql -c "DELETE FROM parts WHERE id >= 10"
DELETE 2
```

```console runnable
$ psql -q -v ON_ERROR_STOP=1 -f work.sql; echo "rc=$?"
psql:work.sql:2: ERROR:  duplicate key value violates unique constraint "parts_code_key"
DETAIL:  Key (code)=(aa) already exists.
rc=3
```

```console runnable
$ psql -tAc "SELECT string_agg(id::text, ',' ORDER BY id) FROM parts WHERE id >= 10"
10
```

The four statuses psql returns are 0 for success, 1 for a failure in psql itself, 2 for a connection that could not be made or was lost, and 3 for an error in a script when `ON_ERROR_STOP` is set. The second one looks like this:

```console runnable
$ psql -f nosuchfile.sql; echo "rc=$?"
psql: error: nosuchfile.sql: No such file or directory
rc=1
```

And the connection failure, against a port with nothing behind it:

```console runnable
$ psql -h 127.0.0.1 -p 9 -c "SELECT 1"; echo "rc=$?"
psql: error: connection to server at "127.0.0.1", port 9 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
rc=2
```

Note that the file-not-found error has no `ERROR:` prefix and no SQLSTATE. It never reached the server, and `psql: error:` is how you tell the two apart at a glance.

## An error that is nobody's mistake

Not every error is a defect in the statement. This one is the server being told to stop:

```console runnable
$ psql -c "SET statement_timeout = '50ms'" -c "SELECT pg_sleep(1)"
SET
ERROR:  canceling statement due to statement timeout
```

```console runnable
$ psql -v VERBOSITY=sqlstate -c "SET statement_timeout = '50ms'" -c "SELECT pg_sleep(1)"
SET
ERROR:  57014
```

57014 is `query_canceled`, class 57, operator intervention. The same code arrives when somebody runs `pg_cancel_backend` on your session or presses ctrl-c in psql. Nothing about the statement was wrong, which is why a retry is a reasonable response to a 57 and a pointless one to a 42.

## Getting the detail back after the fact

If an error has already gone by in an interactive session, `\errverbose` reprints the last one with everything in it:

```console runnable
$ printf 'SELECT 1/0;\n\\errverbose\n' > ev.sql
```

```console runnable
$ psql -f ev.sql
psql:ev.sql:1: ERROR:  division by zero
psql:ev.sql:2: error: ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```

Which saves setting the verbosity before you knew you would need it.

## The other two engines

MySQL puts its own error number first and the SQLSTATE in brackets after it, and the message for a syntax error points at the text rather than at a position:

```console runnable
$ mysql learner -e "SELEC 1"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'SELEC 1' at line 1
```

```console runnable
$ mysql learner -e "SELECT * FROM nosuch"
ERROR 1146 (42S02) at line 1: Table 'learner.nosuch' doesn't exist
```

Both numbers matter there: 1064 is MySQL's own, and `42000` is the SQLSTATE class 42 you already know. Application code against MySQL usually branches on the number.

SQLite has no SQLSTATE and no detail fields. Its shell prints the offending text with a marker under it:

```console runnable
$ sqlite3 ":memory:" "SELEC 1;"
Error: in prepare, near "SELEC": syntax error
  SELEC 1;
  ^--- error here
```

```console runnable
$ sqlite3 ":memory:" "SELECT * FROM nosuch;"
Error: in prepare, no such table: nosuch
```

The library behind it returns a small integer result code and an extended code, which is the nearest thing it has to the classes above.

```quiz
id: error-what-the-caret-counts
question: "A statement occupying lines 40 to 48 of a script fails, and the server reports `LINE 9:`. What is line 9?"
options:
  - text: The ninth line of the statement the server received, which is line 48 of the file
    correct: true
    why: The server counts lines inside the statement text it was sent and knows nothing about the file.
  - text: Line 9 of the script file
    why: That is what psql's own prefix reports, separately, as psql:file:48.
  - text: Line 9 of the server's source code
    why: That is the LOCATION line in verbose mode.
  - text: The ninth row the statement touched
    why: The caret is a position in text, not in data.
explain: Two line numbers appear in a file-driven error. The psql prefix counts the file, the LINE counts the statement, and they only agree for a statement that starts on line 1.
```

```quiz
id: error-what-to-branch-on
question: Application code needs to tell a duplicate key apart from every other insert failure. What should it look at?
options:
  - text: The SQLSTATE, 23505, and the constraint-name field beside it
    correct: true
    why: Both arrive as separate protocol fields, are stable across releases, and are not translated.
  - text: The text of the ERROR line
    why: Messages are reworded between releases and translated by lc_messages, so matching them is a bug waiting for an upgrade.
  - text: The HINT, which names the column
    why: Hints are guesses, are often absent, and are not part of any contract.
  - text: The LOCATION line, which names the server function
    why: It changes with every release and is only there for reading the server's source.
explain: The code plus the schema, table, column and constraint fields are the stable interface. Everything else in an error is for a person to read.
```

```quiz
id: error-exit-status-three
question: "A deployment script runs `psql -f migrate.sql`, one statement fails, and the script reports success. Why?"
options:
  - text: Without ON_ERROR_STOP, psql runs the rest of the file and exits 0, so the status says nothing about the statements
    correct: true
    why: Each statement in a file without BEGIN is its own transaction, so earlier ones are committed and psql keeps going.
  - text: psql exits 0 only when every statement succeeded, so the script must have failed elsewhere
    why: That is what ON_ERROR_STOP=1 buys, and it is not the default.
  - text: The error went to standard output and was swallowed by a redirection
    why: Errors go to standard error, and the exit status is the separate problem here.
  - text: The failing statement was rolled back along with the rest of the file
    why: Nothing rolls back without an explicit transaction, which is the other half of the danger.
explain: Two settings make a script trustworthy, ON_ERROR_STOP for the exit status and an explicit transaction for the half-applied state.
```

```mistakes
- **Matching on the text of the message.** It is translated and gets reworded. Branch on the SQLSTATE and the constraint-name field.
- **Reading the wrong line number.** The psql prefix counts lines of the file and the LINE counts lines of the statement.
- **Trusting the HINT.** It is computed from the names in scope and it is sometimes confidently wrong.
- **Fixing the second error.** After a failure in a transaction every later statement reports 25P02; only the first error is real.
- **Running a migration without ON_ERROR_STOP.** psql finishes the file and exits 0, and half of it is committed.
- **Checking only the exit status.** Status 0 from a file means psql ran to the end, not that nothing failed.
- **Swallowing standard error.** The whole error, including the DETAIL, goes there and nowhere else.
- **Treating every error as a defect.** Classes 40 and 57 mean your statement lost a race or was cancelled, and the answer is usually to run it again.
```

## Practice

```task
id: error-read-the-caret
title: Read the caret, then fix a copy
goal: |
  The button below empties the working folder, recreates the parts table with one row in it, and writes `broken.sql`, a query spread over five lines with one mistake in it.

  Run it, read the error, and then:

  - `line.txt`: one line, the number the server reported after the word LINE.
  - `fixed.sql`: a corrected copy of the query, which must still read the same three columns for the same row. Leave `broken.sql` exactly as it is.

  Running `psql -tAf fixed.sql` should print the row as `1|aa|5`.
folder: /home/learner/lab/querying-rows/caret
setup: |
  mkdir -p /home/learner/lab/querying-rows/caret
  rm -f /home/learner/lab/querying-rows/caret/*.sql /home/learner/lab/querying-rows/caret/*.txt
  printf 'SELECT id,\n       code,\n       qty\n  FROM parts\n WHERE cod = $$aa$$;\n' > /home/learner/lab/querying-rows/caret/broken.sql
  psql -q -c "DROP TABLE IF EXISTS uses" -c "DROP TABLE IF EXISTS parts CASCADE" -c "CREATE TABLE parts (id int PRIMARY KEY, code text UNIQUE, qty int CHECK (qty > 0))" -c "INSERT INTO parts VALUES (1, 'aa', 5)"
hints:
  - 'The error has two numbers in it. The one to record is the one the server printed, after the word LINE.'
  - 'cp broken.sql fixed.sql is a reasonable first step, since the original has to stay as it is.'
  - 'The hint in the error names the column the server would have accepted.'
checks:
  - name: The recorded line number is the one the server reports
    run: cd /home/learner/lab/querying-rows/caret && test -s line.txt && test "$(cat line.txt)" = "$(psql -f broken.sql 2>&1 | sed -n 's/^LINE \([0-9]*\):.*/\1/p')" && cat line.txt
    expect: "5"
  - name: The corrected copy runs and returns the row, and the original still has the mistake in it
    run: cd /home/learner/lab/querying-rows/caret && test -s fixed.sql && grep -q 'WHERE cod =' broken.sql && psql -tAf fixed.sql
    expect: "1|aa|5"
solution: |
  cd ~/lab/querying-rows/caret
  psql -f broken.sql
  psql -f broken.sql 2>&1 | sed -n 's/^LINE \([0-9]*\):.*/\1/p' > line.txt
  sed 's/WHERE cod =/WHERE code =/' broken.sql > fixed.sql
  psql -tAf fixed.sql
  cat line.txt
```

```task
id: error-the-four-codes
title: Four failures, four codes
goal: |
  The button below empties a second folder and recreates the parts table with the row `(1, 'aa', 5)` in it.

  Ask the server for the SQLSTATE of four statements, each of which fails for a different reason, and write `codes.txt` with one line per statement as `label|code`, in this order:

  - `divide`, for `SELECT 1/0`
  - `cast`, for `SELECT 'x'::int`
  - `duplicate`, for `INSERT INTO parts VALUES (9, 'aa', 1)`
  - `check`, for `INSERT INTO parts VALUES (9, 'zz', 0)`

  None of the four may leave anything behind in the table.
folder: /home/learner/lab/querying-rows/codes
setup: |
  mkdir -p /home/learner/lab/querying-rows/codes
  rm -f /home/learner/lab/querying-rows/codes/*.txt
  psql -q -c "DROP TABLE IF EXISTS uses" -c "DROP TABLE IF EXISTS parts CASCADE" -c "CREATE TABLE parts (id int PRIMARY KEY, code text UNIQUE, qty int CHECK (qty > 0))" -c "INSERT INTO parts VALUES (1, 'aa', 5)"
hints:
  - 'psql -v VERBOSITY=sqlstate makes the error line hold the code and nothing else.'
  - 'The error goes to standard error, so the redirection has to bring it back with 2>&1.'
  - 'sed or cut will take the code off the end of the ERROR line.'
checks:
  - name: The four codes are the four the server gives, and none of the four left a row behind
    run: cd /home/learner/lab/querying-rows/codes && test -s codes.txt && test "$(psql -tAc "SELECT count(*) FROM parts")" = "1" && cat codes.txt
    expect: |
      divide|22012
      cast|22P02
      duplicate|23505
      check|23514
solution: |
  cd ~/lab/querying-rows/codes
  rm -f codes.txt
  for pair in "divide:SELECT 1/0" "cast:SELECT 'x'::int" "duplicate:INSERT INTO parts VALUES (9, 'aa', 1)" "check:INSERT INTO parts VALUES (9, 'zz', 0)"; do
    label=${pair%%:*}
    q=${pair#*:}
    code=$(psql -v VERBOSITY=sqlstate -tAc "$q" 2>&1 | sed -n 's/^ERROR:  //p')
    printf '%s|%s\n' "$label" "$code" >> codes.txt
  done
  cat codes.txt
```

```task
id: error-stop-the-script
title: The script that lied about succeeding
goal: |
  The button below empties a third folder, recreates the parts table with the row `(1, 'aa', 5)`, and writes `work.sql`, three inserts whose middle one duplicates the code `aa`.

  Run that file twice, once as psql runs a file by default and once with the setting that makes psql stop at the first error, and record what each run did:

  - `default.txt`: two lines, psql's exit status, then the ids of 10 and above that ended up in the table, comma separated with no spaces, in ascending order.
  - `stop.txt`: the same two lines for the second run.

  Put the table back to one row before the second run, so that the two runs start from the same place.
folder: /home/learner/lab/querying-rows/stop
setup: |
  mkdir -p /home/learner/lab/querying-rows/stop
  rm -f /home/learner/lab/querying-rows/stop/*.txt /home/learner/lab/querying-rows/stop/*.sql
  printf "INSERT INTO parts VALUES (10, 'jj', 1);\nINSERT INTO parts VALUES (11, 'aa', 1);\nINSERT INTO parts VALUES (12, 'kk', 1);\n" > /home/learner/lab/querying-rows/stop/work.sql
  psql -q -c "DROP TABLE IF EXISTS uses" -c "DROP TABLE IF EXISTS parts CASCADE" -c "CREATE TABLE parts (id int PRIMARY KEY, code text UNIQUE, qty int CHECK (qty > 0))" -c "INSERT INTO parts VALUES (1, 'aa', 5)"
hints:
  - 'The setting is a psql variable, so it goes on the command line as -v ON_ERROR_STOP=1.'
  - 'Each statement in a file is its own transaction unless the file opens one, so the inserts around the failure stay.'
  - 'string_agg(id::text, $$,$$ ORDER BY id) builds the second line in one query.'
checks:
  - name: The default run finished the file and claimed success
    run: cd /home/learner/lab/querying-rows/stop && test -s default.txt && cat default.txt
    expect: |
      0
      10,12
  - name: The second run stopped at the error and said so
    run: cd /home/learner/lab/querying-rows/stop && test -s stop.txt && cat stop.txt
    expect: |
      3
      10
  - name: The table is in the state the second run left it
    run: cd /home/learner/lab/querying-rows/stop && psql -tAc "SELECT string_agg(id::text, ',' ORDER BY id) FROM parts"
    expect: "1,10"
solution: |
  cd ~/lab/querying-rows/stop
  psql -q -f work.sql
  printf '%s\n' "$?" > default.txt
  psql -tAc "SELECT string_agg(id::text, ',' ORDER BY id) FROM parts WHERE id >= 10" >> default.txt
  psql -q -c "DELETE FROM parts WHERE id >= 10"
  psql -q -v ON_ERROR_STOP=1 -f work.sql
  printf '%s\n' "$?" > stop.txt
  psql -tAc "SELECT string_agg(id::text, ',' ORDER BY id) FROM parts WHERE id >= 10" >> stop.txt
  cat default.txt stop.txt
```
