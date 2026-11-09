---
id: sqlite-in-one-file
title: SQLite in one file
summary: "Open a database that is one file and no server, type a table definition across several lines, and watch the prompt change while the statement is unfinished. Then the three ways to run SQL without sitting in the shell, the difference between a dot command and a statement, and what the file on disk turns out to be."
minutes: 30
objectives:
  - Open and leave the sqlite3 shell, and know when the file is created
  - Enter a statement across several lines and finish it with a semicolon
  - List tables and read a table's definition with .tables and .schema
  - Separate the shell's dot commands from the SQL the engine runs
  - Run a file of statements, and a single statement, without the shell
sources:
  - title: "SQLite command-line shell"
    url: https://sqlite.org/cli.html
  - title: "SQLite CREATE TABLE"
    url: https://sqlite.org/lang_createtable.html
  - title: "SQLite STRICT tables"
    url: https://sqlite.org/stricttables.html
  - title: "SQLite file format"
    url: https://sqlite.org/fileformat2.html
resources:
  - title: "SQLite in 5 minutes or less"
    url: https://sqlite.org/quickstart.html
    kind: guide
    note: "The same ground as this lesson in a quarter of the words, from the authors. A good second pass."
  - title: "Distinctive features of SQLite"
    url: https://sqlite.org/different.html
    kind: docs
    note: "Why this engine makes the choices it does: no server, flexible typing, one file. Read it before deciding SQLite is a small Postgres."
  - title: "How SQLite is tested"
    url: https://sqlite.org/testing.html
    kind: article
    note: "Hundreds of millions of test cases and 100% branch coverage. The reason an engine with no company behind it is in every phone you own."
---

## One file and no server

SQLite is a database engine that is a library, not a service. There is no process to start, no port, no user accounts, and no connection string: the database is a file, and the program that uses it opens that file. The `sqlite3` command is a shell around the same library, and naming a file is how you say which database:

```console runnable
$ mkdir -p ~/lab/getting-started/sqlite-in-one-file

$ cd ~/lab/getting-started/sqlite-in-one-file

$ ls

$ sqlite3 --version
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```

`ls` prints nothing, because the directory is empty. `sqlite3 --version` prints the library's version, its release date, a source identifier for the build, and the build's pointer size. Upstream puts the full hash of the source tree in that third field, so that a build can be identified exactly; this Ubuntu package ends it with its own patch marker instead, which is why the string will not match sqlite.org's byte for byte.

Open a database that does not exist yet, then leave it again:

```console runnable
$ sqlite3 notes.db
SQLite version 3.46.1 2024-08-13 09:16:08
Enter ".help" for usage hints.
sqlite> .quit

$ ls
```

The shell greeted you, took one command and left, and `ls` still prints nothing. **The file is not created until something is written to it.** An empty database is indistinguishable from no database, so SQLite does not bother making one. `.quit` is how you leave; `Ctrl-D` at the prompt does the same thing.

## A table, typed in

Open it again and do some work. This is the shell being interactive, so the fence below is a transcript to read rather than a block to run — the next section shows the forms you can paste:

```console runnable
$ sqlite3 notes.db
SQLite version 3.46.1 2024-08-13 09:16:08
Enter ".help" for usage hints.
sqlite> .tables
sqlite> CREATE TABLE notes (
(x1...>   id      INTEGER PRIMARY KEY,
(x1...>   title   TEXT NOT NULL,
(x1...>   body    TEXT,
(x1...>   created TEXT NOT NULL DEFAULT (datetime('now'))
(x1...> ) STRICT;
sqlite> .tables
notes
sqlite> .schema notes
CREATE TABLE notes (
  id      INTEGER PRIMARY KEY,
  title   TEXT NOT NULL,
  body    TEXT,
  created TEXT NOT NULL DEFAULT (datetime('now'))
) STRICT;
sqlite> INSERT INTO notes (title, body) VALUES ('Shopping', 'bread, salt');
sqlite> INSERT INTO notes (title) VALUES ('Call the bank');
sqlite> SELECT * FROM notes;
1|Shopping|bread, salt|2026-10-24 18:25:21
2|Call the bank||2026-10-24 18:25:21
sqlite> .mode box
sqlite> .headers on
sqlite> SELECT id, title, body FROM notes;
┌────┬───────────────┬─────────────┐
│ id │     title     │    body     │
├────┼───────────────┼─────────────┤
│ 1  │ Shopping      │ bread, salt │
│ 2  │ Call the bank │             │
└────┴───────────────┴─────────────┘
sqlite> .quit
```

Nine things happened there, and all nine are worth naming.

**`.tables` printed nothing** the first time, because the database has no tables yet. It is a dot command: a request to the shell, not SQL.

**The prompt changed to `(x1...>`** as soon as the first line of `CREATE TABLE` was accepted without a semicolon. SQLite's shell keeps reading until the statement ends, and the continuation prompt tells you two things: that the statement is unfinished, and that one parenthesis is still open — `x1` is the nesting depth. A statement ends at a **semicolon**, so a forgotten one leaves you at a prompt that seems to ignore you. Nothing was sent to the engine until the `;` after `) STRICT`.

**The definition itself** is the one from the last lesson plus a new column. `created TEXT NOT NULL DEFAULT (datetime('now'))` gives the column a default: when an `INSERT` does not mention `created`, the engine evaluates `datetime('now')` and stores the result, so a row cannot exist without a timestamp. The parentheses are required around an expression default. `DEFAULT` is the subject of a section in [[creating-tables]], and `datetime` of a whole module in [[functions-and-operators]].

**`.schema notes`** printed the table's definition back, formatted exactly as it was typed — SQLite stores the original text of your statement, which is why the indentation survived. Run `.schema` with no argument to get every table in the database.

**The two inserts name their columns.** `INSERT INTO notes (title, body) VALUES (...)` lists the columns it supplies, so the ones it leaves out — `id` and `created` — take their defaults. The second insert supplies only a title. This column-listing form is the one to prefer in anything you keep: it survives a later column being added, and it does not depend on declaration order.

**`SELECT * FROM notes`** returned every column of every row, `*` meaning *all columns*. The output is one line per row with `|` between values, which is `list` mode, the default. `Call the bank` has nothing between the two `|` near its end: that is the `NULL` body, printed as nothing at all.

**`id` filled itself in.** Nobody supplied 1 or 2. In SQLite a column declared exactly `INTEGER PRIMARY KEY` is an alias for the table's internal row id, so an insert that omits it gets the next number. Postgres does the same job with identity columns, which are different in interesting ways; [[creating-tables]] covers both.

**`.mode box` and `.headers on`** changed how the shell prints results, not what the query returned. The box drawing is the client's; the engine sent the same values either way.

**`.quit`** ended the session, and everything above it was already saved — each statement committed as it ran, because nothing asked for a transaction. [[transactions]] is where that stops being automatic.

```quiz
id: sqlite-file-continuation
question: You type `SELECT count(*) FROM notes` and press Enter. The prompt becomes `...>` and nothing is printed. What happened?
options:
  - The query is running and will print when it finishes
  - text: The statement has no semicolon yet, so the shell is still reading it
    correct: true
  - The shell is waiting for a dot command
  - The table is locked by another writer
explain: "A SQL statement ends at a semicolon. Until one arrives, the shell shows a continuation prompt and sends nothing to the engine. Type `;` and press Enter to finish the statement. Dot commands are the exception: they are one line each and take no semicolon."
```

## Dot commands are the client, not the language

Every line starting with a dot is a command to the `sqlite3` program. The engine never sees it, no other SQLite client has to offer it, and nothing you learn here transfers to another engine's shell — `psql` has its own set, spelled with backslashes, and the next lesson meets them. There are 63 of them in this version:

```console runnable
$ sqlite3 notes.db ".help" | grep -c "^\."
63

$ sqlite3 notes.db ".help" | head -14
.archive ...             Manage SQL archives
.auth ON|OFF             Show authorizer callbacks
.backup ?DB? FILE        Backup DB (default "main") to FILE
.bail on|off             Stop after hitting an error.  Default OFF
.cd DIRECTORY            Change the working directory to DIRECTORY
.changes on|off          Show number of rows changed by SQL
.check GLOB              Fail if output since .testcase does not match
.clone NEWDB             Clone data into NEWDB from the existing database
.connection [close] [#]  Open or close an auxiliary database connection
.databases               List names and files of attached databases
.dbconfig ?op? ?val?     List or change sqlite3_db_config() options
.dbinfo ?DB?             Show status information about the database
.dump ?OBJECTS?          Render database content as SQL
.echo on|off             Turn command echo on or off
```

`.help` prints the list; `grep -c "^\."` counts the lines that start with a dot, which is one per command. In the synopsis notation, **`?DB?`** marks an optional argument and **`ON|OFF`** a choice between words. `.help` with a word after it, as in `.help dump`, prints just the matching entries, which is faster than reading all 63.

The settings those commands change have current values, and `.show` prints them:

```console runnable
$ sqlite3 notes.db ".show"
        echo: off
         eqp: off
     explain: auto
     headers: off
        mode: list
   nullvalue: ""
      output: stdout
colseparator: "|"
rowseparator: "\n"
       stats: off
       width: 
    filename: notes.db
```

Field by field: **`echo`** prints each statement before running it; **`eqp`** runs the query plan explainer alongside every query; **`explain`** controls the formatting of `EXPLAIN` output, `auto` meaning *decide per statement*; **`headers`** prints column names; **`mode`** is the output format, `list` here, with `box`, `table`, `csv`, `json`, `line` and others available; **`nullvalue`** is the text printed for `NULL`, empty by default, which is why a null body looked like nothing; **`output`** is where results go, the terminal here, changed by `.output FILE`; **`colseparator`** and **`rowseparator`** are what `list` mode puts between values and rows; **`stats`** adds timing and memory statistics after each statement; **`width`** fixes column widths in `column` mode; **`filename`** is the database this session has open.

Notice that `headers` is `off` and `mode` is `list` again. The `.mode box` from the interactive session did not persist: these are settings of one run of the client, kept in memory and gone when it exits. `~/.sqliterc` is where you put the ones you want every time, and this course's sandbox deliberately leaves that file empty so every lesson starts from these defaults.

## Running SQL without sitting in the shell

Three forms, all equivalent to typing at the prompt, and all usable in a script:

```console runnable
$ sqlite3 notes.db "SELECT count(*) FROM notes"
2

$ sqlite3 -box notes.db "SELECT id, title FROM notes ORDER BY id"
┌────┬───────────────┐
│ id │     title     │
├────┼───────────────┤
│ 1  │ Shopping      │
│ 2  │ Call the bank │
└────┴───────────────┘

$ sqlite3 notes.db ".tables" ".schema notes"
notes
CREATE TABLE notes (
  id      INTEGER PRIMARY KEY,
  title   TEXT NOT NULL,
  body    TEXT,
  created TEXT NOT NULL DEFAULT (datetime('now'))
) STRICT;
```

An argument after the filename is run and the shell exits. Several arguments run in order. Dot commands work there too, and `-box`, `-header`, `-column`, `-csv`, `-json` and `-line` are command-line forms of the matching `.mode`, for when you want a format but not a dot command.

For a group of statements, keep them in a file. This is how a schema is kept in a repository and how every migration tool works underneath:

```console runnable
$ printf 'CREATE TABLE tags (note INTEGER NOT NULL, tag TEXT NOT NULL) STRICT;\n' > tags.sql

$ printf "INSERT INTO tags VALUES (1, 'errands'), (2, 'money');\n" >> tags.sql

$ cat tags.sql
CREATE TABLE tags (note INTEGER NOT NULL, tag TEXT NOT NULL) STRICT;
INSERT INTO tags VALUES (1, 'errands'), (2, 'money');

$ sqlite3 notes.db ".read tags.sql"

$ sqlite3 notes.db ".tables"
notes  tags 

$ sqlite3 -box notes.db "SELECT notes.title, tags.tag FROM notes JOIN tags ON tags.note = notes.id ORDER BY notes.id"
┌───────────────┬─────────┐
│     title     │   tag   │
├───────────────┼─────────┤
│ Shopping      │ errands │
│ Call the bank │ money   │
└───────────────┴─────────┘
```

`.read FILE` runs every statement in the file. `sqlite3 notes.db < tags.sql` does the same thing through the shell's redirection, with one difference worth knowing: `.read` is a dot command, so it works from inside an interactive session too. The query at the end is a join, the subject of [[joins]]; it is here only to show that the two tables made in two different ways are in one database and know nothing about how they arrived.

Run that file a second time and the engine refuses, which is the right behaviour and a useful habit to see early:

```console runnable
$ sqlite3 notes.db < tags.sql
Parse error near line 1: table tags already exists
  CREATE TABLE tags (note INTEGER NOT NULL, tag TEXT NOT NULL) STRICT;
               ^--- error here
```

The message names the line in the file, quotes it, and points at the token where the engine gave up. A schema file is therefore not something to run twice; making one that can be is the business of [[migrations]].

Two more forms for scripts. A database named `:memory:` exists only while the process runs, which is how test suites get a clean database in a millisecond:

```console runnable
$ sqlite3 :memory: "CREATE TABLE t (n int) STRICT; INSERT INTO t VALUES (1); SELECT count(*) FROM t"
1

$ ls
notes.db
tags.sql
```

Nothing was written to disk. And a failed statement sets a failed exit status, so a script can stop when something goes wrong:

```console runnable
$ sqlite3 notes.db "SELECT * FROM nope"; echo "exit status $?"
Error: in prepare, no such table: nope
exit status 1

$ sqlite3 notes.db "SELECT count(*) FROM notes"; echo "exit status $?"
2
exit status 0
```

**`Error: in prepare, no such table: nope`** says the statement failed while being prepared — parsed and checked against the schema — rather than while running, which is the engine's way of saying your SQL never got as far as touching data. `$?` is the shell's variable for the last command's exit status, and `1` against `0` is what `set -e` and every CI runner looks at.

```quiz
id: sqlite-file-dot-vs-sql
question: Which of these is sent to the database engine?
options:
  - "`.tables`"
  - "`.schema notes`"
  - text: "`SELECT name FROM sqlite_master WHERE type = 'table'`"
    correct: true
  - "`.mode box`"
explain: "Dot commands are features of the sqlite3 program: it answers them itself, often by querying the catalog on your behalf. Only SQL reaches the engine. The statement shown is roughly what `.tables` runs internally, against `sqlite_master`, the catalog table."
```

## The file, looked at from outside

The database is one ordinary file, and the tools on the machine can say so:

```console runnable
$ ls -l
total 16
-rw-r--r-- 1 learner learner 12288 Oct 24 18:29 notes.db
-rw-r--r-- 1 learner learner   123 Oct 24 18:29 tags.sql

$ file notes.db
notes.db: SQLite 3.x database, last written using SQLite version 3046001, file counter 6, database pages 3, cookie 0x2, schema 4, UTF-8, version-valid-for 6
```

`ls -l` shows 12288 bytes, three pages of 4096. A fresh database with one small table was 8192, and `tags` pushed it to 12288: SQLite grows the file a page at a time and never shrinks it on its own. `file` reads the 100-byte header and reports what it found there: the format, the version of the library that last wrote, the **file counter**, which is incremented on every change, the number of **database pages**, three of 4096 bytes, the **cookie** and **schema** counters, which track changes to the file and to the schema, and the text encoding, **UTF-8**. Your counters will be larger or smaller than these, because they count the writes you happened to make; the page count and the encoding will be the same. [[physical-storage]] takes that header apart properly.

From inside, the same database is called `main`:

```console runnable
$ sqlite3 notes.db ".databases"
main: /home/learner/lab/getting-started/sqlite-in-one-file/notes.db r/w

$ sqlite3 notes.db "PRAGMA journal_mode"
delete
```

**`main`** is the name of the database you opened; a session can attach others under names of their own with `ATTACH`. **`r/w`** says this one is open for reading and writing, which depends on the file's permissions. The `PRAGMA` is SQLite's way of asking about engine settings — the dialect equivalent in Postgres is `SHOW` — and **`delete`** names the default journal mode: during a write, SQLite copies the pages it is about to change into a `notes.db-journal` file beside the database, and deletes that file when the change is committed. You never saw it because no write was in progress when you ran `ls`. The alternative, `wal`, leaves two companion files in place and is the subject of a section in [[durability-and-recovery]].

One consequence is worth saying out loud now: because this database is a file and nothing is holding it open, copying it with `cp` while nothing is writing is a valid backup. That is false for every server-based engine, where the data directory is being written to constantly and `cp` gives you a corrupt copy. [[backup-and-restore]] is about doing it properly there, and the difference starts here.

```quiz
id: sqlite-file-grows
question: The database file is 12288 bytes after two small tables. You delete every row from both tables. What does the file size do?
options:
  - It shrinks to the 100-byte header
  - text: It stays 12288, because SQLite does not shrink the file on its own
    correct: true
  - It doubles, because deletions are recorded
  - It becomes zero until the next write
explain: "Deleted space is marked free and reused by later writes. The file shrinks only when you ask, with `VACUUM` or by setting `PRAGMA auto_vacuum` before the data exists. Postgres behaves the same way with its tables, for the same reason, which is why [[mvcc-and-vacuum]] exists."
```

```mistakes
- **Waiting at a prompt that will never answer.** `(x1...>` or `...>` means the statement is unfinished. A semicolon finishes it; `Ctrl-C` abandons it.
- **Expecting `.mode` or `.headers` to persist.** They last for one run of the client. Put the ones you want in `~/.sqliterc`.
- **Believing an empty database was created.** `sqlite3 new.db` followed by `.quit` writes no file at all. Create something, or the file is not there.
- **Running a schema file twice.** The second `CREATE TABLE` fails and, without `.bail on`, the statements after it keep going. A file meant to be re-run needs `IF NOT EXISTS` or a migration tool.
- **Taking a dot command for SQL.** `.tables` in a program, a migration, or another engine's client is a syntax error. The SQL equivalent is a query against `sqlite_master`.
- **Copying a database file while something is writing to it.** The copy can land mid-transaction and be corrupt. Stop the writers, or use `.backup`, which takes the right locks.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: sqlite-file-schema-file
title: Keep the schema in a file
goal: |
  Work in `~/lab/getting-started/sqlite-in-one-file`.

  Write `books.sql` containing one `CREATE TABLE books` statement and one `INSERT`. The table is `STRICT`, with `id` as an integer primary key, `title` and `author` as text that cannot be null, and `year` as an integer that cannot be null. The insert adds three books: *Dune* by Herbert in 1965, *Solaris* by Lem in 1961, and *Kindred* by Butler in 1979, with ids 1, 2 and 3.

  Then create `library.db` by running that file, without opening an interactive session.
setup: |
  mkdir -p /home/learner/lab/getting-started/sqlite-in-one-file
hints:
  - 'A heredoc or two `printf` commands both write the file; `cat books.sql` to check it before running it.'
  - '`sqlite3 library.db ".read books.sql"` runs the file. So does a redirection with `<`.'
  - 'The insert can supply all four columns in one statement with three parenthesized rows.'
checks:
  - name: The SQL file defines a STRICT books table and inserts into it
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && grep -qi "create table books" books.sql && grep -qi strict books.sql && grep -qi "insert into books" books.sql && echo written
    expect: written
  - name: The database has the three books, with their years
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && sqlite3 library.db "SELECT title || ' ' || author || ' ' || year FROM books ORDER BY year"
    expect: |
      Solaris Lem 1961
      Dune Herbert 1965
      Kindred Butler 1979
  - name: The columns are declared as asked
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && sqlite3 library.db "SELECT (SELECT count(*) FROM pragma_table_info('books') WHERE name = 'id' AND pk = 1) || (SELECT count(*) FROM pragma_table_info('books') WHERE name IN ('title', 'author') AND type = 'TEXT' AND \"notnull\" = 1) || (SELECT count(*) FROM pragma_table_info('books') WHERE name = 'year' AND type = 'INTEGER' AND \"notnull\" = 1)"
    expect: "121"
  - name: The table refuses a year that is not a number
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && sqlite3 library.db "INSERT INTO books VALUES (9, 'Ice', 'Kavan', 'nineteen sixty seven')" 2>&1 | grep -c "INTEGER column"
    expect: "1"
solution: |
  cd ~/lab/getting-started/sqlite-in-one-file
  cat > books.sql <<'SQL'
  CREATE TABLE books (
    id     INTEGER PRIMARY KEY,
    title  TEXT NOT NULL,
    author TEXT NOT NULL,
    year   INTEGER NOT NULL
  ) STRICT;
  INSERT INTO books VALUES (1, 'Dune', 'Herbert', 1965), (2, 'Solaris', 'Lem', 1961), (3, 'Kindred', 'Butler', 1979);
  SQL
  cat books.sql
  sqlite3 library.db ".read books.sql"
  sqlite3 -box library.db 'SELECT * FROM books ORDER BY year'
```

```task
id: sqlite-file-find-the-dot-command
title: Find the dot command yourself
goal: |
  Using `library.db` from the first task, find the dot command that writes a database out as the SQL statements needed to rebuild it, and use it to produce `library-dump.sql` in the same directory.

  Then prove the dump works: build `copy.db` from it, and leave both files in place. Do not write the statements by hand.
setup: |
  mkdir -p /home/learner/lab/getting-started/sqlite-in-one-file
hints:
  - '`sqlite3 library.db ".help"` lists all 63 commands with one line each; the word you are looking for is in the first fourteen.'
  - '`.help dump` prints just that entry, including whether it takes arguments.'
  - 'Redirect the output of the dot command to a file, or set `.output` before running it.'
checks:
  - name: The dump contains the schema and the data as SQL
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && grep -qi "create table" library-dump.sql && grep -c -i "insert into books" library-dump.sql
    match: '^[1-3]$'
  - name: The dump was produced by the engine, not typed
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && grep -qi "^begin transaction" library-dump.sql && grep -qi "^commit" library-dump.sql && echo generated
    expect: generated
  - name: A database built from the dump holds the same three books
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && test "$(sqlite3 copy.db 'SELECT count(*) FROM books')" = "$(sqlite3 library.db 'SELECT count(*) FROM books')" && sqlite3 copy.db "SELECT group_concat(title, ' ') FROM (SELECT title FROM books ORDER BY year)"
    expect: Solaris Dune Kindred
solution: |
  cd ~/lab/getting-started/sqlite-in-one-file
  sqlite3 library.db ".help dump"
  sqlite3 library.db ".dump" > library-dump.sql
  cat library-dump.sql
  sqlite3 copy.db ".read library-dump.sql"
  sqlite3 copy.db 'SELECT count(*) FROM books'
```

```task
id: sqlite-file-csv-out
title: Print a result as CSV, into a file
goal: |
  Still in `~/lab/getting-started/sqlite-in-one-file`, write the three books from `library.db` to `books.csv` as comma-separated values with a header row, ordered by year, oldest first, with the columns `title`, `author` and `year` in that order.

  Use the shell's own formatting rather than building the lines yourself.
setup: |
  mkdir -p /home/learner/lab/getting-started/sqlite-in-one-file
hints:
  - '`.mode csv` and `.headers on` are the two settings; `-csv` and `-header` are their command-line forms.'
  - '`.once FILE` sends the next result to a file, and `.output FILE` sends everything after it.'
  - 'A shell redirection with `>` works too, as long as the header is turned on.'
checks:
  - name: The file has a header and three rows, comma separated
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && test "$(wc -l < books.csv)" = 4 && head -1 books.csv
    expect: title,author,year
  - name: The rows are the books, oldest first
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && tail -3 books.csv
    expect: |
      Solaris,Lem,1961
      Dune,Herbert,1965
      Kindred,Butler,1979
  - name: The file matches what the shell produces for that query now
    run: cd /home/learner/lab/getting-started/sqlite-in-one-file && test "$(cat books.csv)" = "$(sqlite3 -csv -header library.db 'SELECT title, author, year FROM books ORDER BY year')" && echo same
    expect: same
solution: |
  cd ~/lab/getting-started/sqlite-in-one-file
  sqlite3 -csv -header library.db 'SELECT title, author, year FROM books ORDER BY year' > books.csv
  cat books.csv
```
