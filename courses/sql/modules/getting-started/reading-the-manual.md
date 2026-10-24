---
id: reading-the-manual
title: Reading the manual
summary: "A question you have not met before, answered from the help that is already on this machine: psql's \\h and \\?, the synopsis notation the manual is written in, the man pages, the five-character code every error carries, and the equivalents in the sqlite3 and mysql shells."
minutes: 35
objectives:
  - Find a statement's full syntax with psql's \h, and read the synopsis notation
  - Tell an optional clause from a required choice, and a keyword from a name you supply
  - List psql's own commands and its variables with \?
  - Read a program's --help and its man page, and find the manual's reference section
  - Turn an error into a five-character SQLSTATE and say what its class means
  - Use .help in the sqlite3 shell and help in the mysql one
sources:
  - title: "PostgreSQL psql reference"
    url: https://www.postgresql.org/docs/18/app-psql.html
  - title: "PostgreSQL conventions for the synopsis notation"
    url: https://www.postgresql.org/docs/18/notation.html
  - title: "SQLite command-line shell"
    url: https://sqlite.org/cli.html
  - title: "MySQL server-side help"
    url: https://dev.mysql.com/doc/refman/8.4/en/mysql-server-side-help.html
resources:
  - title: "The PostgreSQL 18 manual"
    url: https://www.postgresql.org/docs/18/index.html
    kind: docs
    note: "The whole thing, in eight parts. Worth ten minutes of just reading the table of contents, so that you know which part a future question belongs to."
  - title: "PostgreSQL error codes, as a table"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
    kind: reference
    note: "Every SQLSTATE the server can raise, with its condition name. This is the page to open when a driver hands you a five-character code and nothing else."
  - title: "SQLite keyword and syntax diagrams"
    url: https://sqlite.org/lang.html
    kind: reference
    note: "SQLite documents its grammar as railroad diagrams rather than a text synopsis. The same information, read with your eyes instead of with brackets."
---

## A question the course has not answered

You have a table of visits with `id` as its primary key, and a file of rows to load that may contain ids you already have. You want the new ones inserted and the old ones left alone, and nothing in the first five lessons says how. The manual is on this machine, so ask it:

```console runnable
$ psql -c '\h INSERT'
Command:     INSERT
Description: create new rows in a table
Syntax:
[ WITH [ RECURSIVE ] with_query [, ...] ]
INSERT INTO table_name [ AS alias ] [ ( column_name [, ...] ) ]
    [ OVERRIDING { SYSTEM | USER } VALUE ]
    { DEFAULT VALUES | VALUES ( { expression | DEFAULT } [, ...] ) [, ...] | query }
    [ ON CONFLICT [ conflict_target ] conflict_action ]
    [ RETURNING [ WITH ( { OLD | NEW } AS output_alias [, ...] ) ]
                { * | output_expression [ [ AS ] output_name ] } [, ...] ]

where conflict_target can be one of:

    ( { index_column_name | ( index_expression ) } [ COLLATE collation ] [ opclass ] [, ...] ) [ WHERE index_predicate ]
    ON CONSTRAINT constraint_name

and conflict_action is one of:

    DO NOTHING
    DO UPDATE SET { column_name = { expression | DEFAULT } |
                    ( column_name [, ...] ) = [ ROW ] ( { expression | DEFAULT } [, ...] ) |
                    ( column_name [, ...] ) = ( sub-SELECT )
                  } [, ...]
              [ WHERE condition ]

URL: https://www.postgresql.org/docs/18/sql-insert.html
```

There is the answer, in the clause named `ON CONFLICT` and the action `DO NOTHING`, and the course will use it in [[writing-data]]. **`\h`** is psql's help on SQL: the statement's one-line description, its complete syntax, and a link to the manual page the syntax came from. It is the fastest route from a question to an answer anywhere in this course, and it works with no network, because the text is compiled into psql itself.

## Reading a synopsis

That block looks like punctuation soup until you know the five rules it is written in, which the manual states once, in its conventions section, and then uses everywhere:

| What you see | What it means |
| --- | --- |
| `INSERT INTO`, `ON CONFLICT` | Words in capitals are keywords. Type them as they stand. |
| `table_name`, `expression` | Lower-case words are yours to supply: a name, a value, a whole query. |
| `[ AS alias ]` | Square brackets are optional. Leave the whole bracket out and the statement is still valid. |
| `{ SYSTEM \| USER }` | Braces with bars are a choice, and you must make it. One of the alternatives, not none. |
| `[, ...]` | The thing before it may be repeated, separated by commas. |

Two more conventions are not punctuation. A line reading **`where conflict_target can be one of`** introduces a *sub-production*: the lower-case name used above is defined below, because spelling it out inline would be unreadable. And indentation is only indentation: the synopsis is wrapped to fit a terminal, and the line breaks have no meaning in SQL.

Read the `INSERT` synopsis again with the rules in hand and it says: an optional `WITH` clause; `INSERT INTO` then a table name; optionally an alias; optionally a list of columns; optionally an `OVERRIDING` clause that forces one of two words; then a required choice between `DEFAULT VALUES`, one or more lists of values, and a query; then an optional `ON CONFLICT`, whose target and action are defined below; then an optional `RETURNING`.

A shorter one makes a good second reading:

```console runnable
$ psql -c '\h EXPLAIN'
Command:     EXPLAIN
Description: show the execution plan of a statement
Syntax:
EXPLAIN [ ( option [, ...] ) ] statement

where option can be one of:

    ANALYZE [ boolean ]
    VERBOSE [ boolean ]
    COSTS [ boolean ]
    SETTINGS [ boolean ]
    GENERIC_PLAN [ boolean ]
    BUFFERS [ boolean ]
    SERIALIZE [ { NONE | TEXT | BINARY } ]
    WAL [ boolean ]
    TIMING [ boolean ]
    SUMMARY [ boolean ]
    MEMORY [ boolean ]
    FORMAT { TEXT | XML | JSON | YAML }

URL: https://www.postgresql.org/docs/18/sql-explain.html
```

`EXPLAIN` takes an optional parenthesised list of options, then a statement. Each option is a word optionally followed by a boolean, except `FORMAT`, whose braces say that one of four words is required. You will spend a whole module on this statement in [[explain-and-the-planner]]; the point here is that its shape was readable before you knew anything about it.

```quiz
id: manual-notation
question: "In a synopsis you read `CREATE [ OR REPLACE ] VIEW name [ ( column_name [, ...] ) ] AS query`. Which of these is true?"
options:
  - text: "`OR REPLACE` may be left out, and the column list may hold one name or several"
    correct: true
  - "`OR REPLACE` must be chosen, because it is in brackets"
  - "`column_name` is a keyword to type as it stands"
  - "The statement must be typed on one line, as the synopsis shows it"
explain: "Square brackets mark what is optional, and `[, ...]` marks what may repeat. Lower-case words are yours to supply, and the line breaks in a synopsis are there to fit the page."
```

## What \h knows, and what it does not

With no argument, `\h` is a catalog of every statement it can help with:

```console runnable
$ psql -c '\h' | head -14
Available help:
  ABORT                            CREATE USER MAPPING
  ALTER AGGREGATE                  CREATE VIEW
  ALTER COLLATION                  DEALLOCATE
  ALTER CONVERSION                 DECLARE
  ALTER DATABASE                   DELETE
  ALTER DEFAULT PRIVILEGES         DISCARD
  ALTER DOMAIN                     DO
  ALTER EVENT TRIGGER              DROP ACCESS METHOD
  ALTER EXTENSION                  DROP AGGREGATE
  ALTER FOREIGN DATA WRAPPER       DROP CAST
  ALTER FOREIGN TABLE              DROP COLLATION
  ALTER FUNCTION                   DROP CONVERSION
  ALTER GROUP                      DROP DATABASE

$ psql -c '\h' | tail -n +2 | wc -l
93
```

Ninety-three lines of two columns each, which is most of the SQL this server speaks. `head -14` is there because the list is longer than a screen, and `tail -n +2` drops the heading before the count. In an interactive session the list goes through your pager instead.

The argument is matched loosely, so `\h alter table` and `\h ALTER TABLE` find the same page, but it is matched against that list and nothing else:

```console runnable
$ psql -c '\h SELECTT'
No help available for "SELECTT".
Try \h with no arguments to see available help.
```

Two limits are worth knowing. `\h` gives you *syntax*, not explanation: the `INSERT` page in the manual is several screens of prose about what `ON CONFLICT` actually does with locks and triggers, and `\h` prints its URL rather than its text. And the URL names a major version, `docs/18/`, because the manual is written per version and the one on the website under `docs/current/` is whatever is current today. When you look something up, check that the version in the address bar is the version you are running; `SELECT version()` tells you which that is.

## psql's own commands

`\h` is help on SQL. For help on psql itself, which is a different program with a different manual, use **`\?`**:

```console runnable
$ psql -c '\?' | head -12
General
  \copyright             show PostgreSQL usage and distribution terms
  \crosstabview [COLUMNS] execute query and display result in crosstab
  \errverbose            show most recent error message at maximum verbosity
  \g [(OPTIONS)] [FILE]  execute query (and send result to file or |pipe);
                         \g with no arguments is equivalent to a semicolon
  \gdesc                 describe result of query, without executing it
  \gexec                 execute query, then execute each value in its result
  \gset [PREFIX]         execute query and store result in psql variables
  \gx [(OPTIONS)] [FILE] as \g, but forces expanded output mode
  \q                     quit psql
  \restrict RESTRICT_KEY

$ psql -c '\?' | wc -l
162
```

A hundred and sixty-two lines, grouped: General, Query Buffer, Input/Output, Conditional, Informational (every `\d` command, including the `\dt` and `\l` you have already used), Formatting, Connection, Operating System, Variables, Large Objects. The same notation as a SQL synopsis applies: `\g [(OPTIONS)] [FILE]` takes two optional arguments.

`\?` has two more forms, which the first line of `\? variables` explains:

```console runnable
$ psql -c '\? variables' | head -12
List of specially treated variables

psql variables:
Usage:
  psql --set=NAME=VALUE
  or \set NAME VALUE inside psql

  AUTOCOMMIT
    if set, successful SQL commands are automatically committed
  COMP_KEYWORD_CASE
    determines the case used to complete SQL key words
    [lower, upper, preserve-lower, preserve-upper]
```

`\? variables` lists the settings you can change with `\set`, and `\? options` lists psql's command-line options, which are also what `psql --help` prints:

```console runnable
$ psql --help | head -16
psql is the PostgreSQL interactive terminal.

Usage:
  psql [OPTION]... [DBNAME [USERNAME]]

General options:
  -c, --command=COMMAND    run only single command (SQL or internal) and exit
  -d, --dbname=DBNAME      database name to connect to
  -f, --file=FILENAME      execute commands from file, then exit
  -l, --list               list available databases, then exit
  -v, --set=, --variable=NAME=VALUE
                           set psql variable NAME to VALUE
                           (e.g., -v ON_ERROR_STOP=1)
  -V, --version            output version information, then exit
  -X, --no-psqlrc          do not read startup file (~/.psqlrc)
  -1 ("one"), --single-transaction
```

`[OPTION]...` and `[DBNAME [USERNAME]]` in that usage line are the same notation again, with a nesting worth noticing: a username may be given only if a database name is, because its brackets are inside the other pair.

## The manual is installed, too

Part VI of the PostgreSQL manual is its reference section, and the distribution installs it as man pages. Every client program, every server program and every SQL statement has one:

```console runnable
$ man psql | head -10
PSQL(1)                  PostgreSQL 18.6 Documentation                  PSQL(1)

NAME
       psql - PostgreSQL interactive terminal

SYNOPSIS

       psql [option...] [dbname [username]]

DESCRIPTION

$ man -k postgres | head -6
clusterdb (1)        - cluster a PostgreSQL database
createdb (1)         - create a new PostgreSQL database
createuser (1)       - define a new PostgreSQL user account
dropdb (1)           - remove a PostgreSQL database
dropuser (1)         - remove a PostgreSQL user account
initdb (1)           - create a new PostgreSQL database cluster
```

The header says which version's documentation you are reading, which matters as much here as in the URL. `man -k` searches the page descriptions, and `man 7 insert` would open the statement's own page, in section 7, where the project puts SQL commands. The prose that `\h` leaves out is in there.

The whole manual, in the order the website lists it, is eight parts, and knowing which part a question belongs to saves more time than any search box:

- **I Tutorial** and **II The SQL Language** are the language itself: data types, functions, queries, indexes, transactions, constraints. Most of this course lives here.
- **III Server Administration** is installation, configuration, users, backups, replication, monitoring.
- **IV Client Interfaces** is libpq and the protocol, for the lessons on drivers.
- **V Server Programming** is functions, triggers, extensions and the procedural languages.
- **VI Reference** is one page per statement, per program and per index method: the part `\h` links into.
- **VII Internals** is the planner, the storage format and the system catalogs.
- **VIII Appendixes** holds the error codes, the release notes, the limits and the glossary.

## Every error has a code

An error message is meant for you; the five characters next to it are meant for your program. psql hides them until you ask, by setting the variable `VERBOSITY`:

```console runnable
$ psql -c '\set VERBOSITY verbose' -c 'SELECT 1/0'
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```

**`22012`** is the SQLSTATE: a five-character code from the SQL standard, whose first two characters are its *class* and whose last three narrow it down. Class 22 is data exception, and 22012 within it is division by zero. `LOCATION` is the C function and source line that raised it, which is of no use to you and of great use when reporting a bug.

The same thing without changing a setting, after the fact:

```console runnable
$ psql -c 'SELECT 1/0' -c '\errverbose'
ERROR:  division by zero
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```

`\errverbose` reprints the session's last error at maximum verbosity, which is what you reach for in an interactive session when an error has just gone by. Both forms are in that `\?` output you read above.

Codes are what you write code against. A unique-key collision, for example, always arrives as class 23:

```console runnable
$ psql -q -c 'CREATE TABLE codes (id int PRIMARY KEY)' -c 'INSERT INTO codes VALUES (1)'

$ psql -c '\set VERBOSITY verbose' -c 'INSERT INTO codes VALUES (1)'
ERROR:  23505: duplicate key value violates unique constraint "codes_pkey"
DETAIL:  Key (id)=(1) already exists.
SCHEMA NAME:  public
TABLE NAME:  codes
CONSTRAINT NAME:  codes_pkey
LOCATION:  _bt_check_unique, nbtinsert.c:666
```

Class **23** is integrity constraint violation, and 23505 is `unique_violation` in particular; 23502 is `not_null_violation` and 23503 is `foreign_key_violation`, which you will meet in [[constraints]]. Appendix A of the manual lists all of them with those condition names, and a driver will hand you the code and the name rather than the English sentence, because the sentence is translated and the code never changes. Matching on an error's text is a bug waiting for a locale; matching on 23505 is not.

```quiz
id: manual-sqlstate
question: Your application must retry only when a row it inserted collided with an existing key, and fail otherwise. What do you match on?
options:
  - text: The SQLSTATE the driver reports, 23505
    correct: true
  - The words "duplicate key value" in the message
  - Any error from the INSERT, since only a collision can fail
  - The LOCATION, which names the function that raised it
explain: "The message is for people and is translated; the SQLSTATE is for programs and is stable across versions and languages. The LOCATION is a source file and line in the server, useful only in a bug report."
```

## The other two shells

The sqlite3 shell has the same two kinds of help, split the same way. Its options come from `--help`, and its dot commands from `.help`:

```console runnable
$ sqlite3 --help | head -12
Usage: sqlite3 [OPTIONS] [FILENAME [SQL]]
FILENAME is the name of an SQLite database. A new database is created
if the file does not previously exist. Defaults to :memory:.
OPTIONS include:
   --                   treat no subsequent arguments as options
   -A ARGS...           run ".archive ARGS" and exit
   -append              append the database to the end of the file
   -ascii               set output mode to 'ascii'
   -bail                stop after hitting an error
   -batch               force batch I/O
   -box                 set output mode to 'box'
   -column              set output mode to 'column'
   -cmd COMMAND         run "COMMAND" before reading stdin
   -csv                 set output mode to 'csv'
   -deserialize         open the database using sqlite3_deserialize()
   -echo                print inputs before execution
   -init FILENAME       read/process named file
   -[no]header          turn headers on or off
   -help                show this message
   -html                set output mode to HTML
   -interactive         force interactive I/O
   -json                set output mode to 'json'
   -line                set output mode to 'line'
   -list                set output mode to 'list'
   -lookaside SIZE N    use N entries of SZ bytes for lookaside memory
   -markdown            set output mode to 'markdown'
   -maxsize N           maximum size for a --deserialize database
   -memtrace            trace all memory allocations and deallocations
   -mmap N              default mmap size set to N
   -newline SEP         set output row separator. Default: '\n'
   -nofollow            refuse to open symbolic links to database files
   -nonce STRING        set the safe-mode escape nonce
   -no-rowid-in-view    Disable rowid-in-view using sqlite3_config()
   -nullvalue TEXT      set text string for NULL values. Default ''
   -pagecache SIZE N    use N slots of SZ bytes each for page cache memory
   -pcachetrace         trace all page cache operations
   -quote               set output mode to 'quote'
   -readonly            open the database read-only
   -safe                enable safe-mode
   -separator SEP       set output column separator. Default: '|'
   -stats               print memory stats before each finalize
   -table               set output mode to 'table'
   -tabs                set output mode to 'tabs'
   -unsafe-testing      allow unsafe commands and modes for testing
   -version             show SQLite version
   -vfs NAME            use NAME as the default VFS
   -zip                 open the file as a ZIP Archive

$ sqlite3 :memory: '.help' | wc -l
63

$ sqlite3 :memory: '.help timeout'
.timeout MS              Try opening locked tables for MS milliseconds
```

`.help` takes a pattern, which is how you find a dot command you only know the purpose of: `.help timeout` is how the busy timeout from the last lesson was found in the first place. With a longer explanation available, the pattern gets you that too:

```console runnable
$ sqlite3 :memory: '.help mode'
.mode MODE ?OPTIONS?     Set output mode
   MODE is one of:
     ascii       Columns/rows delimited by 0x1F and 0x1E
     box         Tables using unicode box-drawing characters
     csv         Comma-separated values
     column      Output in columns.  (See .width)
     html        HTML <table> code
     insert      SQL insert statements for TABLE
     json        Results in a JSON array
     line        One value per line
     list        Values delimited by "|"
     markdown    Markdown table format
     qbox        Shorthand for "box --wrap 60 --quote"
     quote       Escape answers as for SQL
     table       ASCII-art table
     tabs        Tab-separated values
     tcl         TCL list elements
   OPTIONS: (for columnar modes or insert mode):
     --wrap N       Wrap output lines to no longer than N characters
     --wordwrap B   Wrap or not at word boundaries per B (on/off)
     --ww           Shorthand for "--wordwrap 1"
     --quote        Quote output text as SQL literals
     --noquote      Do not quote output text
     TABLE          The name of SQL table used for "insert" mode
```

Note the notation change: SQLite writes an optional argument as `?OPTIONS?` rather than `[ OPTIONS ]`, and documents SQL syntax not as a synopsis at all but as railroad diagrams on its website. Same information, different drawing.

MySQL does something neither of the others does: its help lives in tables *inside the server*, so you ask for it in SQL and the answer comes back over the connection.

```console runnable
$ mysql -e "help contents" | head -14
You asked for help about help category: "Contents"
   Account Management
   Administration
   Components
   Compound Statements
   Contents
   Data Definition
   Data Manipulation
   Data Types
   Functions
   Geographic Features
   Help Metadata
   Language Structure
   Loadable Functions

$ mysql -e "help 'select'" | head -12
Name: 'SELECT'
Description:
Syntax:
SELECT
    [ALL | DISTINCT | DISTINCTROW ]
    [HIGH_PRIORITY]
    [STRAIGHT_JOIN]
    [SQL_SMALL_RESULT] [SQL_BIG_RESULT] [SQL_BUFFER_RESULT]
    [SQL_NO_CACHE] [SQL_CALC_FOUND_ROWS]
    select_expr [, select_expr] ...
    [into_option]
    [FROM table_references
```

`help contents` lists the categories, `help '<category>'` lists what is in one, and `help '<statement>'` prints the synopsis, in a notation close enough to PostgreSQL's to read on sight. Because it is a server table, a connection with no documentation on the client machine still has the manual, and an installation whose help tables were never loaded has none at all: the answer is then `Nothing found`, and the fix is to load them, which [[other-engines]] mentions where it compares the three shells.

```mistakes
- **Reading the wrong version's manual.** The website's `docs/current/` is the newest release, not yours. `\h` prints the version it belongs to in the URL, and `SELECT version()` says what you are connected to.
- **Taking a synopsis for a grammar.** The line breaks and indentation are there to fit the page. Brackets, braces and `[, ...]` are the only parts that mean anything.
- **Treating braces as optional.** `{ a | b }` is a choice you must make; `[ a | b ]` is one you may skip.
- **Looking for prose in `\h`.** It prints syntax and a link. The explanation is on the page the link points at, or in `man`.
- **Asking `\h` about a psql command.** `\h \dt` finds nothing: `\h` is help on SQL, `\?` is help on psql.
- **Matching errors on their text.** The message is translated and reworded between releases; the SQLSTATE is not.
- **Forgetting the engines disagree.** `.help` is not `\?`, `?ARG?` is not `[ ARG ]`, and MySQL's help is a table in the server. Ask the shell you are actually in.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: manual-three-answers
title: Three answers from the help
goal: |
  Work in `~/lab/getting-started/reading-the-manual`, and answer all three from the help on this machine rather than from memory.

  1. Write to `conflict.txt` the two words of INSERT's `conflict_action` that leave an existing row untouched, exactly as the synopsis spells them.
  2. Write to `url.txt` the documentation URL that psql prints for `ALTER TABLE`.
  3. Write to `verbose.txt` the psql command that reprints the last error at maximum verbosity, backslash and all.
setup: |
  mkdir -p /home/learner/lab/getting-started/reading-the-manual
hints:
  - 'The first is in the `and conflict_action is one of` block of `\h INSERT`.'
  - 'The URL is the last line of what `\h ALTER TABLE` prints.'
  - 'The third is in `\?`, under General. Search its output for the word verbosity.'
checks:
  - name: The conflict action is the one that does nothing
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat conflict.txt)" = "DO NOTHING" && echo yes
    expect: yes
  - name: The URL is the one psql prints for ALTER TABLE
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat url.txt)" = "$(psql -c '\h ALTER TABLE' | sed -n 's|^URL. *||p')" && echo yes
    expect: yes
  - name: The command is the one whose help line mentions maximum verbosity
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat verbose.txt)" = "$(psql -c '\?' | awk '/maximum verbosity/ {print $1}')" && echo yes
    expect: yes
solution: |
  cd ~/lab/getting-started/reading-the-manual
  psql -c '\h INSERT'
  echo "DO NOTHING" > conflict.txt
  psql -c '\h ALTER TABLE' | tail -2
  psql -c '\h ALTER TABLE' | sed -n 's|^URL. *||p' > url.txt
  psql -c '\?' | grep verbosity
  psql -c '\?' | awk '/maximum verbosity/ {print $1}' > verbose.txt
  cat conflict.txt url.txt verbose.txt
```

```task
id: manual-error-codes
title: Make an error give you its code
goal: |
  Still in `~/lab/getting-started/reading-the-manual`.

  Create a table called `codes` in your `learner` database with one integer column `id` as its primary key, and put the row 1 in it. Then make the collision happen on purpose and record what the server calls it.

  Write the five-character SQLSTATE of the duplicate-key error to `dup-code.txt`, the SQLSTATE of a division by zero to `zero-code.txt`, and the two-character class the first one belongs to in `class.txt`.
setup: |
  mkdir -p /home/learner/lab/getting-started/reading-the-manual
  psql -q -c "DROP TABLE IF EXISTS codes"
hints:
  - 'The codes are hidden until you ask for them. One way is a `\set VERBOSITY verbose` in front of the statement, in the same psql session.'
  - 'A division by zero needs no table at all.'
  - 'The class is the first two characters of the code, not a word.'
checks:
  - name: The table is there, with the row that makes the collision
    run: psql -tAc "SELECT count(*) FROM codes WHERE id = 1" && psql -tAc "SELECT count(*) FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid WHERE c.relname = 'codes' AND i.indisprimary"
    expect: |
      1
      1
  - name: The duplicate-key code matches the one that table's own collision reports
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat dup-code.txt)" = "$(psql -c '\set VERBOSITY verbose' -c 'INSERT INTO codes VALUES (1)' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p')" && echo yes
    expect: yes
  - name: The division code matches what a division by zero reports
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat zero-code.txt)" = "$(psql -c '\set VERBOSITY verbose' -c 'SELECT 1/0' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p')" && echo yes
    expect: yes
  - name: The class is the first two characters of the duplicate-key code
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat class.txt)" = "$(cut -c1-2 dup-code.txt)" && test -s class.txt && echo yes
    expect: yes
solution: |
  cd ~/lab/getting-started/reading-the-manual
  psql -c "CREATE TABLE codes (id int PRIMARY KEY)"
  psql -c "INSERT INTO codes VALUES (1)"
  psql -c '\set VERBOSITY verbose' -c "INSERT INTO codes VALUES (1)"
  psql -c '\set VERBOSITY verbose' -c "INSERT INTO codes VALUES (1)" 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p' > dup-code.txt
  psql -c '\set VERBOSITY verbose' -c "SELECT 1/0" 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p' > zero-code.txt
  cut -c1-2 dup-code.txt > class.txt
  cat dup-code.txt zero-code.txt class.txt
```

```task
id: manual-other-shells
title: Ask the other two shells
goal: |
  Still in `~/lab/getting-started/reading-the-manual`, and this time without a search engine or this page: use each shell's own help.

  1. Write to `dot-wait.txt` the sqlite3 dot command that makes it wait for a locked database.
  2. Write to `dot-out.txt` the sqlite3 dot command that sends output to a file.
  3. Write to `mysql-category.txt` the name of the MySQL help category that contains `CREATE TABLE`, spelled as `help contents` spells it.
hints:
  - '`sqlite3 :memory: ".help"` prints all sixty-three of them, one per line, with the description beside each. A pattern narrows it.'
  - 'Write the dot commands with their leading dot and nothing else, as the help prints them.'
  - 'Start from `mysql -e "help contents"`, then ask for a category by name to see what is in it.'
setup: |
  mkdir -p /home/learner/lab/getting-started/reading-the-manual
checks:
  - name: The waiting dot command is the one SQLite describes that way
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat dot-wait.txt)" = "$(sqlite3 ":memory:" '.help' | awk '/locked/ {print $1}')" && echo yes
    expect: yes
  - name: The output dot command is the one SQLite describes that way
    run: cd /home/learner/lab/getting-started/reading-the-manual && test "$(cat dot-out.txt)" = "$(sqlite3 ":memory:" '.help' | awk '/Send output to/ {print $1}')" && echo yes
    expect: yes
  - name: The category is one MySQL knows, and CREATE TABLE is in it
    run: cd /home/learner/lab/getting-started/reading-the-manual && test -s mysql-category.txt && mysql -e "help '$(cat mysql-category.txt)'" | grep -c '^   CREATE TABLE$'
    expect: "1"
solution: |
  cd ~/lab/getting-started/reading-the-manual
  sqlite3 :memory: '.help' | grep -i locked
  sqlite3 :memory: '.help' | awk '/locked/ {print $1}' > dot-wait.txt
  sqlite3 :memory: '.help output'
  sqlite3 :memory: '.help' | awk '/Send output to/ {print $1}' > dot-out.txt
  mysql -e "help contents"
  mysql -e "help 'data definition'" | head -20
  echo "Data Definition" > mysql-category.txt
  cat dot-wait.txt dot-out.txt mysql-category.txt
```
