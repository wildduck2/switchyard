---
id: porting-a-schema
title: "Porting a schema"
objective: "Move a schema and its data between two of the engines, and report everything the port changed or lost."
objectives:
  - "Translate a PostgreSQL schema to SQLite column by column, mapping each type to the affinity SQLite gives it."
  - "Move the data across and confirm it by matching row counts and reading the rows back."
  - "Report what the port changed, what it lost, what survived, and what needs attention, and re-add the constraints that dissolved."
---

## The source schema

The module ends with the whole job: moving a schema and its data from one engine to another, and writing down everything the move changed. The port here is PostgreSQL to SQLite, the sharpest contrast of the three, because SQLite's type affinity makes the losses plain. The lab drives the course PostgreSQL cluster through `psycopg` and a throwaway SQLite file from a driver `ps.py` in `/home/learner/lab/ps`; every subcommand builds the source schema `po` and the SQLite file it needs and removes them, so the course server is left exactly as it was found. Start by reading the source.

```console runnable
$ python3 ps.py source
The source is a PostgreSQL schema with a range of real types.
CREATE TABLE author(id serial PK, name varchar(50) NOT NULL,
                    verified boolean NOT NULL DEFAULT false);
CREATE TABLE book(id serial PK, author_id int NOT NULL REFERENCES
                  author(id), title text NOT NULL,
                  price numeric(10,2) NOT NULL CHECK (price>=0),
                  published timestamptz NOT NULL);
What the catalog records (name, type, length/precision):
  author:
    id         integer
    name       character varying(50)
    verified   boolean
  book:
    id         integer
    author_id  integer
    title      text
    price      numeric(10,2)
    published  timestamp with time zone
Six columns, six type decisions to make when the target is SQLite.
```

The source has six columns across two tables, chosen to exercise the type system: a `serial` key, a `varchar(50)`, a `boolean`, a `text`, a `numeric(10,2)` with a `CHECK`, and a `timestamptz`, with a foreign key from `book` to `author`. Each of those six is a decision when the target is SQLite, which has none of them by that name.

## The ported schema

SQLite has five storage classes and assigns each column an affinity from its declared type, as the typing lesson showed. Porting the schema means choosing a declared type for each column that lands on the right affinity.

```console runnable
$ python3 ps.py target
SQLite has one of everything, so each type collapses to an affinity.
CREATE TABLE author(id INTEGER PRIMARY KEY, name TEXT NOT NULL,
                    verified INTEGER NOT NULL DEFAULT 0);
CREATE TABLE book(id INTEGER PRIMARY KEY, author_id INTEGER NOT NULL
                  REFERENCES author(id), title TEXT NOT NULL,
                  price NUMERIC NOT NULL CHECK (price>=0),
                  published TEXT NOT NULL);
The affinity SQLite assigns each column:
  author: id=INTEGER, name=TEXT, verified=INTEGER
  book: id=INTEGER, author_id=INTEGER, title=TEXT, price=NUMERIC, published=TEXT
serial became an INTEGER rowid, varchar and text both TEXT, boolean
an INTEGER, numeric a NUMERIC affinity, and timestamptz plain TEXT.
```

`serial` becomes an `INTEGER PRIMARY KEY`, which SQLite makes an alias for the rowid; `varchar(50)` and `text` both become `TEXT`; `boolean` becomes `INTEGER`; `numeric(10,2)` becomes a `NUMERIC` affinity; and `timestamptz` becomes `TEXT`. The structure is recognisable, but six specific PostgreSQL types have collapsed into four affinities.

## The type map

Lay the translation out as a table, because the table is the first half of the port report. Each row is a PostgreSQL type, the SQLite column it became, and what the change gave up.

```console runnable
$ python3 ps.py typemap
The type translation, column by column:
postgresql type     sqlite column    what the port loses
serial / int        INTEGER (rowid)  the sequence object
varchar(50)         TEXT             the 50-character limit
text                TEXT             nothing
boolean             INTEGER          the true/false type -> 0/1
numeric(10,2)       NUMERIC          the fixed scale and exactness
timestamptz         TEXT             the type and the time zone
A port is a column-by-column decision, and most decisions here
trade a specific PostgreSQL type for a looser SQLite affinity.
```

Only `text` ports with nothing lost. `serial` loses its sequence object, `varchar(50)` its length limit, `boolean` its two-valued type, `numeric(10,2)` its fixed scale, and `timestamptz` both its type and its time zone. A port is a column-by-column decision, and most of these decisions trade a specific type for a looser affinity you will have to shore up by hand.

## Moving the data

With the target schema built, move the rows: read every row from PostgreSQL and insert it into SQLite, converting each value as its column demands. The first check that a move worked is that the counts match.

```console runnable
$ python3 ps.py movedata
Moving the data: read every row from PostgreSQL, insert into SQLite.
row counts: author 2 -> 2, book 2 -> 2
the rows that landed in SQLite:
  author (1, 'Ada', 1)
  author (2, 'Bro', 0)
  book   (1, 1, 'Analytics', 39.99, '2024-01-15T10:30:00+00:00')
  book   (2, 2, 'Basics', 12.5, '2024-03-01T06:00:00+00:00')
Every row moved, but the values already show the port: verified is
0/1, and published is a text string, not a timestamp.
```

Two authors and two books in, two and two out. But look at the values that landed: `verified` is `1` and `0`, not `true` and `false`, and `published` is a text string, not a timestamp. The data all moved, and the move itself already shows the port at work -- a row in SQLite does not look quite like the row it came from.

## Lost: the length limit

Now walk the losses one at a time, because each is a guarantee the source enforced that the target silently will not. The first is the `varchar(50)` length limit.

```console runnable
$ python3 ps.py lengthlost
Lost: the varchar(50) length limit is gone.
PostgreSQL rejects a name longer than 50 characters:
  error: value too long for type character varying(50)
SQLite TEXT accepts the same 100-character name: length 100
TEXT has no length, so a constraint the source enforced is silently
dropped. Re-add it as a CHECK (length(name) <= 50) if it matters.
```

PostgreSQL rejects a 51st character; SQLite's `TEXT` accepts a 100-character name without complaint, because `TEXT` has no length. The constraint did not error on the port -- it simply stopped existing. If the length mattered, you re-add it in SQLite as a `CHECK (length(name) <= 50)`.

## Lost: the fixed scale

The second loss is the `numeric(10,2)` scale. An exact decimal with a fixed scale becomes a `NUMERIC` affinity that keeps whatever number it is handed.

```console runnable
$ python3 ps.py numericlost
Lost: numeric(10,2)'s fixed scale and exact rounding.
PostgreSQL numeric(10,2) rounds 9.999 to 10.00 on the way in.
SQLite NUMERIC stores 9.999 as 9.999 -- the scale is not enforced.
numeric(10,2) is exact decimal with a fixed scale; NUMERIC affinity
keeps whatever you give it, as an integer or a float. For money,
store integer cents in SQLite rather than trust the affinity.
```

PostgreSQL rounds `9.999` to `10.00` as it stores it, honouring the two-digit scale. SQLite's `NUMERIC` affinity stores `9.999` unchanged, as a float. For money, that is a real bug waiting to happen; the usual fix is to store integer cents in SQLite rather than trust an affinity that does not enforce a scale.

## Lost: the time zone

The third loss is the timestamp itself. `timestamptz` is a real type that understands time zones; SQLite has no timestamp type at all and stores the value as text.

```console runnable
$ python3 ps.py tzlost
Lost: the timestamp type and its time zone.
  PostgreSQL book 1 published: 2024-01-15 10:30:00+00:00
  PostgreSQL book 2 published: 2024-03-01 06:00:00+00:00
Both are moved to SQLite as text, normalised to UTC:
  SQLite    book 1 published: 2024-01-15T10:30:00+00:00
  SQLite    book 2 published: 2024-03-01T06:00:00+00:00
The +02:00 input became 06:00 UTC before it was stored as a string.
SQLite has no timestamp type; it stores and compares the text, so
pick one format (ISO 8601, UTC) and keep every value in it.
```

Book 2's `08:00:00+02` was normalised to `06:00:00` UTC before it was written, and both rows land in SQLite as ISO 8601 strings. SQLite stores and compares that text, so the only discipline that keeps date math correct is to pick one format -- ISO 8601, in UTC -- and store every value in it. The type that enforced this for you is gone.

## What survived

Not everything dissolves. The constraints that are not tied to a type SQLite lacks carry straight over.

```console runnable
$ python3 ps.py survived
Survived: the primary key, NOT NULL and CHECK all carried over.
CHECK still rejects a negative price: CHECK constraint failed: price >= 0
NOT NULL still rejects a missing name: NOT NULL constraint failed: author.name
PRIMARY KEY still rejects a duplicate id: UNIQUE constraint failed: author.id
Column-level constraints port; only the ones tied to a type SQLite
lacks (length, scale, boolean) are lost.
```

The `CHECK (price >= 0)` still rejects a negative price, `NOT NULL` still rejects a missing name, and the `PRIMARY KEY` still rejects a duplicate id -- SQLite enforces all three. Column-level constraints port cleanly; only the guarantees that lived inside a lost type (the length, the scale, the boolean's two values) go with it.

## The report

A port is not finished when the data has moved; it is finished when you have written down what the move did. Pull the changes, the losses, what survived, and what still needs attention into one report.

```console runnable
$ python3 ps.py report
The full port report, from PostgreSQL to SQLite:
changed:
  serial id        -> INTEGER PRIMARY KEY (the rowid)
  boolean verified -> INTEGER 0/1
  numeric price    -> NUMERIC affinity
  timestamptz      -> TEXT (UTC ISO 8601)
lost:
  the varchar(50) length limit (TEXT has no length)
  numeric(10,2)'s fixed scale and exact rounding
  the boolean 0/1 guarantee (any integer is accepted)
  the time zone type (stored as a string)
survived:
  the primary key, NOT NULL, CHECK and every data value
needs attention:
  foreign keys are OFF until PRAGMA foreign_keys=ON
A port is never just a schema dump: it is this report, written down.
```

The one item under *needs attention* is the foreign key: SQLite ports the `REFERENCES` clause but leaves foreign keys **off** by default, so the key is inert until the connection runs `PRAGMA foreign_keys = ON`. That is the trap that makes a port look complete while silently accepting orphan rows. A port is never just a schema dump -- it is this report, written down.

## The rule

Porting is translation, and the deliverable is the translation plus an honest account of its cost.

```console runnable
$ python3 ps.py rule
The rule: a port is a translation, and you record what it costs.
1. Map every column: a specific PostgreSQL type becomes a looser
   SQLite affinity, and the mapping is a decision, not a copy.
2. Move the data, then confirm the counts match and read the rows
   back -- the values reveal the port as much as the schema does.
3. Know what is lost: varchar length, numeric scale, the boolean
   type and the time zone all dissolve into affinity.
4. Re-add what mattered as a CHECK: length(name)<=50, verified IN
   (0,1), a chosen timestamp format.
5. Turn foreign keys on with PRAGMA foreign_keys=ON, which SQLite
   leaves off by default.
6. Write the change-and-loss report; the port is not done until
   everything it altered is on the page.
```

Map every column from a specific type to an affinity; move the data and confirm it by counts and a read-back; name what was lost -- length, scale, boolean, time zone; re-add what mattered as a `CHECK`; turn foreign keys on with `PRAGMA foreign_keys = ON`; and write the change-and-loss report, because the port is not done until everything it altered is on the page. That closes the module: you have carried what you know from PostgreSQL to SQLite and MySQL, and named, at every step, what does not carry.

```quiz
id: q-ps-source
question: "Why does the source schema use a serial, a varchar(50), a boolean, a numeric(10,2) and a timestamptz?"
options:
  - text: "To exercise the type system -- each is a distinct PostgreSQL type that forces a separate decision when the target is SQLite."
    correct: true
    explain: "The port is a column-by-column translation, so the schema deliberately spans types that map differently onto SQLite's affinities."
  - text: "Because SQLite requires each of those exact types."
    why: "SQLite has none of those types by name; the variety is chosen to show how each one maps, not because SQLite needs them."
  - text: "Because they are the only types PostgreSQL supports."
    why: "PostgreSQL supports many more types; these few were picked to cover the interesting mapping cases for the port."
  - text: "Because every table must contain a boolean and a timestamp."
    why: "There is no such requirement; the columns are chosen to make the port's changes and losses visible."
```

```quiz
id: q-ps-target
question: "Porting the schema to SQLite, what does a serial PRIMARY KEY column become?"
options:
  - text: "An INTEGER PRIMARY KEY, which SQLite makes an alias for the hidden rowid."
    correct: true
    explain: "SQLite has no serial; an INTEGER PRIMARY KEY becomes the rowid alias and auto-assigns ids, which is the closest equivalent."
  - text: "A SERIAL column, since SQLite supports the same keyword."
    why: "SQLite has no SERIAL keyword; the port uses INTEGER PRIMARY KEY, which aliases the rowid."
  - text: "An AUTOINCREMENT column, which is required for the key to work."
    why: "AUTOINCREMENT is optional and changes rowid reuse; a plain INTEGER PRIMARY KEY already auto-assigns ids."
  - text: "A TEXT column holding the sequence name."
    why: "The key becomes an INTEGER rowid alias, not text; the PostgreSQL sequence object simply has no equivalent."
```

```quiz
id: q-ps-typemap
question: "In the port from PostgreSQL to SQLite, which source type is carried over with nothing lost?"
options:
  - text: "text -- it becomes TEXT with no guarantee given up."
    correct: true
    explain: "Only text maps cleanly to TEXT; serial, varchar(50), boolean, numeric(10,2) and timestamptz each lose something."
  - text: "varchar(50) -- it becomes TEXT and keeps its length limit."
    why: "TEXT has no length, so varchar(50) loses its 50-character limit; it is not a lossless port."
  - text: "numeric(10,2) -- NUMERIC affinity preserves the scale."
    why: "NUMERIC affinity does not enforce the scale, so numeric(10,2) loses its fixed two digits; text is the lossless one."
  - text: "boolean -- INTEGER stores exactly true and false."
    why: "INTEGER accepts any integer, not just 0 and 1, so boolean loses its two-valued guarantee; text is the clean port."
```

```quiz
id: q-ps-movedata
question: "After moving the rows to SQLite, what is the first and simplest confirmation that the move worked?"
options:
  - text: "The row counts match on both sides -- two authors and two books in, two and two out."
    correct: true
    explain: "Matching counts is the quickest integrity check; reading the rows back then confirms the values converted as expected."
  - text: "That the SQLite values look byte-for-byte identical to PostgreSQL's."
    why: "They will not be identical -- booleans become 0/1 and timestamps become text; matching counts is the first check, not identical bytes."
  - text: "That SQLite reports the same storage size as PostgreSQL."
    why: "Storage size is unrelated and differs between engines; matching row counts is the confirmation that the data moved."
  - text: "That no CHECK constraint fired during the load."
    why: "A silent load does not prove completeness; the row counts matching on both sides is the direct confirmation."
```

```quiz
id: q-ps-lengthlost
question: "A name column was varchar(50) in PostgreSQL. After the port to SQLite's TEXT, what happens to a 100-character name?"
options:
  - text: "SQLite accepts it -- TEXT has no length, so the 50-character limit was silently dropped by the port."
    correct: true
    explain: "The length limit lived in the varchar type; TEXT has none, so the constraint simply stops existing unless re-added as a CHECK."
  - text: "SQLite truncates it to 50 characters to match the source."
    why: "SQLite does not truncate; TEXT stores the full 100 characters because it has no length limit."
  - text: "SQLite rejects it, preserving the varchar(50) limit."
    why: "The limit is gone after the port; SQLite accepts the 100-character value. Re-add CHECK (length(name) <= 50) to restore it."
  - text: "The insert succeeds but SQLite logs a length warning."
    why: "There is no warning; the value is stored silently, which is exactly why the lost limit is easy to miss."
```

```quiz
id: q-ps-numericlost
question: "numeric(10,2) stored 9.999 as 10.00 in PostgreSQL. What does the ported SQLite NUMERIC column store for the same 9.999?"
options:
  - text: "9.999 unchanged -- NUMERIC affinity does not enforce the scale, so the value keeps all three decimals."
    correct: true
    explain: "PostgreSQL rounds to the fixed two-digit scale; SQLite's NUMERIC affinity keeps whatever it is given, losing the scale guarantee."
  - text: "10.00, the same rounded value PostgreSQL stored."
    why: "SQLite does not apply the scale; it stores 9.999 as given. For exact money, store integer cents instead."
  - text: "An error, because 9.999 has too many decimals."
    why: "SQLite raises no error; it stores 9.999 as a float, which is the loss -- the scale is not enforced."
  - text: "9.99, truncated to two decimals."
    why: "SQLite neither rounds nor truncates to the scale; it keeps 9.999 unchanged."
```

```quiz
id: q-ps-tzlost
question: "A timestamptz value 08:00:00+02 is ported to SQLite. How is it stored?"
options:
  - text: "As the text 06:00:00 in UTC -- SQLite has no timestamp type, so the value is normalised to UTC and stored as an ISO 8601 string."
    correct: true
    explain: "SQLite stores and compares the value as text, so the port normalises to one zone (UTC) and one format and keeps every value in it."
  - text: "As a native timestamptz, since SQLite understands time zones."
    why: "SQLite has no timestamp or time-zone type; the value is stored as a text string, not a native timestamp."
  - text: "As 08:00:00 text, keeping the original local time and offset."
    why: "The value is normalised to UTC (06:00:00) before storage; keeping mixed offsets as text is exactly what you must avoid."
  - text: "As an integer count of seconds, SQLite's default date format."
    why: "SQLite has no default date type; this port stores ISO 8601 text, and you choose and enforce that format yourself."
```

```quiz
id: q-ps-survived
question: "Which constraints survive the port from PostgreSQL to SQLite unchanged?"
options:
  - text: "CHECK, NOT NULL and the PRIMARY KEY -- the column-level constraints not tied to a type SQLite lacks."
    correct: true
    explain: "SQLite enforces CHECK, NOT NULL and PRIMARY KEY; only guarantees that lived inside a lost type (length, scale, boolean) go with it."
  - text: "None of them; SQLite enforces no constraints from a ported schema."
    why: "SQLite does enforce CHECK, NOT NULL and PRIMARY KEY; it is the type-bound guarantees like varchar length that are lost."
  - text: "Only the PRIMARY KEY; CHECK and NOT NULL are advisory in SQLite."
    why: "CHECK and NOT NULL are enforced in SQLite, not advisory; all three survive the port."
  - text: "The varchar length and numeric scale, but not CHECK."
    why: "It is the reverse: varchar length and numeric scale are lost, while CHECK, NOT NULL and the primary key survive."
```

```quiz
id: q-ps-fkpragma
question: "The ported schema keeps its REFERENCES clause. Why can an orphan row still be inserted in SQLite?"
options:
  - text: "SQLite leaves foreign keys OFF by default; the key is inert until the connection runs PRAGMA foreign_keys = ON."
    correct: true
    explain: "SQLite ports the foreign key but does not enforce it unless foreign_keys is turned on per connection, so the port must set it."
  - text: "SQLite dropped the REFERENCES clause during the port."
    why: "The clause is kept; it is simply not enforced until PRAGMA foreign_keys = ON is set on the connection."
  - text: "Foreign keys only work on INTEGER PRIMARY KEY columns in SQLite."
    why: "The column type is not the issue; foreign keys are off by default and must be enabled with the pragma."
  - text: "The orphan row matches because SQLite auto-creates the parent."
    why: "SQLite does not invent a parent row; it accepts the orphan because foreign-key enforcement is off until you enable it."
```

## Practical tasks

```task
id: ps-t1
title: "The source and the ported schema"
folder: /home/learner/lab/ps-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ps-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ps.py $W/ps.py
  echo "setup done"
goal: |
  A folder with `ps.py` is ready; each subcommand builds the PostgreSQL source schema and a SQLite file and drops them. Record the source, the target, the type map and the data move.
  source.txt: the PostgreSQL source schema and the types it uses.
  target.txt: the ported SQLite schema and the affinity of each column.
  typemap.txt: the column-by-column type translation and what each loses.
  movedata.txt: the rows moved to SQLite and the matching row counts.
hints:
  - 'The subcommands are source, target, typemap and movedata, one per file.'
  - 'serial becomes INTEGER PRIMARY KEY (the rowid), varchar and text both become TEXT.'
  - 'boolean becomes INTEGER, numeric(10,2) a NUMERIC affinity, timestamptz plain TEXT.'
  - 'The first check that a move worked is that the row counts match on both sides.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ps-t1
  W=/home/learner/lab/ps-t1
  echo "=== the source schema" > $W/source.txt
  python3 ps.py source >> $W/source.txt
  echo "=== the ported schema" > $W/target.txt
  python3 ps.py target >> $W/target.txt
  echo "=== the type map" > $W/typemap.txt
  python3 ps.py typemap >> $W/typemap.txt
  echo "=== moving the data" > $W/movedata.txt
  python3 ps.py movedata >> $W/movedata.txt
  cd $W
  for F in source.txt target.txt typemap.txt movedata.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' source.txt target.txt typemap.txt movedata.txt
  ls -1 source.txt target.txt typemap.txt movedata.txt
checks:
  - name: "the source schema"
    run: cd /home/learner/lab/ps-t1 && test -s source.txt && cat source.txt
    expect: |
      === the source schema
      The source is a PostgreSQL schema with a range of real types.
      CREATE TABLE author(id serial PK, name varchar(50) NOT NULL,
                          verified boolean NOT NULL DEFAULT false);
      CREATE TABLE book(id serial PK, author_id int NOT NULL REFERENCES
                        author(id), title text NOT NULL,
                        price numeric(10,2) NOT NULL CHECK (price>=0),
                        published timestamptz NOT NULL);
      What the catalog records (name, type, length/precision):
        author:
          id         integer
          name       character varying(50)
          verified   boolean
        book:
          id         integer
          author_id  integer
          title      text
          price      numeric(10,2)
          published  timestamp with time zone
      Six columns, six type decisions to make when the target is SQLite.
  - name: "the ported schema"
    run: cd /home/learner/lab/ps-t1 && test -s target.txt && cat target.txt
    expect: |
      === the ported schema
      SQLite has one of everything, so each type collapses to an affinity.
      CREATE TABLE author(id INTEGER PRIMARY KEY, name TEXT NOT NULL,
                          verified INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE book(id INTEGER PRIMARY KEY, author_id INTEGER NOT NULL
                        REFERENCES author(id), title TEXT NOT NULL,
                        price NUMERIC NOT NULL CHECK (price>=0),
                        published TEXT NOT NULL);
      The affinity SQLite assigns each column:
        author: id=INTEGER, name=TEXT, verified=INTEGER
        book: id=INTEGER, author_id=INTEGER, title=TEXT, price=NUMERIC, published=TEXT
      serial became an INTEGER rowid, varchar and text both TEXT, boolean
      an INTEGER, numeric a NUMERIC affinity, and timestamptz plain TEXT.
  - name: "the type map"
    run: cd /home/learner/lab/ps-t1 && test -s typemap.txt && cat typemap.txt
    expect: |
      === the type map
      The type translation, column by column:
      postgresql type     sqlite column    what the port loses
      serial / int        INTEGER (rowid)  the sequence object
      varchar(50)         TEXT             the 50-character limit
      text                TEXT             nothing
      boolean             INTEGER          the true/false type -> 0/1
      numeric(10,2)       NUMERIC          the fixed scale and exactness
      timestamptz         TEXT             the type and the time zone
      A port is a column-by-column decision, and most decisions here
      trade a specific PostgreSQL type for a looser SQLite affinity.
  - name: "moving the data"
    run: cd /home/learner/lab/ps-t1 && test -s movedata.txt && cat movedata.txt
    expect: |
      === moving the data
      Moving the data: read every row from PostgreSQL, insert into SQLite.
      row counts: author 2 -> 2, book 2 -> 2
      the rows that landed in SQLite:
        author (1, 'Ada', 1)
        author (2, 'Bro', 0)
        book   (1, 1, 'Analytics', 39.99, '2024-01-15T10:30:00+00:00')
        book   (2, 2, 'Basics', 12.5, '2024-03-01T06:00:00+00:00')
      Every row moved, but the values already show the port: verified is
      0/1, and published is a text string, not a timestamp.
```

```task
id: ps-t2
title: "What the port lost"
folder: /home/learner/lab/ps-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ps-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ps.py $W/ps.py
  echo "setup done"
goal: |
  The same driver is ready here. Record the four things the port lost: the length limit, the scale, the time zone, and the boolean's guarantee.
  length.txt: SQLite's TEXT accepting a 100-character name varchar(50) rejected.
  numeric.txt: PostgreSQL rounding 9.999 to 10.00 while SQLite keeps 9.999.
  tz.txt: a timestamptz stored as UTC text with no time-zone type.
  bool.txt: a boolean ported to an INTEGER that accepts 5.
hints:
  - 'The subcommands are lengthlost, numericlost, tzlost and boolport, one per file.'
  - 'TEXT has no length, so the varchar(50) limit is silently dropped.'
  - 'NUMERIC affinity does not enforce the scale; PostgreSQL rounds 9.999 to 10.00, SQLite keeps 9.999.'
  - 'SQLite has no timestamp type; the value is normalised to UTC and stored as an ISO 8601 string.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ps-t2
  W=/home/learner/lab/ps-t2
  echo "=== the varchar length is lost" > $W/length.txt
  python3 ps.py lengthlost >> $W/length.txt
  echo "=== the numeric scale is lost" > $W/numeric.txt
  python3 ps.py numericlost >> $W/numeric.txt
  echo "=== the time zone is lost" > $W/tz.txt
  python3 ps.py tzlost >> $W/tz.txt
  echo "=== boolean becomes an unguarded integer" > $W/bool.txt
  python3 ps.py boolport >> $W/bool.txt
  cd $W
  for F in length.txt numeric.txt tz.txt bool.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' length.txt numeric.txt tz.txt bool.txt
  ls -1 length.txt numeric.txt tz.txt bool.txt
checks:
  - name: "the varchar length is lost"
    run: cd /home/learner/lab/ps-t2 && test -s length.txt && cat length.txt
    expect: |
      === the varchar length is lost
      Lost: the varchar(50) length limit is gone.
      PostgreSQL rejects a name longer than 50 characters:
        error: value too long for type character varying(50)
      SQLite TEXT accepts the same 100-character name: length 100
      TEXT has no length, so a constraint the source enforced is silently
      dropped. Re-add it as a CHECK (length(name) <= 50) if it matters.
  - name: "the numeric scale is lost"
    run: cd /home/learner/lab/ps-t2 && test -s numeric.txt && cat numeric.txt
    expect: |
      === the numeric scale is lost
      Lost: numeric(10,2)'s fixed scale and exact rounding.
      PostgreSQL numeric(10,2) rounds 9.999 to 10.00 on the way in.
      SQLite NUMERIC stores 9.999 as 9.999 -- the scale is not enforced.
      numeric(10,2) is exact decimal with a fixed scale; NUMERIC affinity
      keeps whatever you give it, as an integer or a float. For money,
      store integer cents in SQLite rather than trust the affinity.
  - name: "the time zone is lost"
    run: cd /home/learner/lab/ps-t2 && test -s tz.txt && cat tz.txt
    expect: |
      === the time zone is lost
      Lost: the timestamp type and its time zone.
        PostgreSQL book 1 published: 2024-01-15 10:30:00+00:00
        PostgreSQL book 2 published: 2024-03-01 06:00:00+00:00
      Both are moved to SQLite as text, normalised to UTC:
        SQLite    book 1 published: 2024-01-15T10:30:00+00:00
        SQLite    book 2 published: 2024-03-01T06:00:00+00:00
      The +02:00 input became 06:00 UTC before it was stored as a string.
      SQLite has no timestamp type; it stores and compares the text, so
      pick one format (ISO 8601, UTC) and keep every value in it.
  - name: "boolean becomes an unguarded integer"
    run: cd /home/learner/lab/ps-t2 && test -s bool.txt && cat bool.txt
    expect: |
      === boolean becomes an unguarded integer
      Changed: boolean becomes an integer with no 0/1 guard.
      PostgreSQL stores true/false; the move wrote them as 1/0:
        author 1 Ada  verified=1
        author 2 Bro  verified=0
      But the INTEGER column accepts 5, which no boolean would:
        author 97 Cy   verified=5
      The data ports, but the type's guarantee does not. Add a CHECK
      (verified IN (0,1)) to get back what boolean gave you for free.
```

```task
id: ps-t3
title: "What survived, the report and the rule"
folder: /home/learner/lab/ps-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ps-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ps.py $W/ps.py
  echo "setup done"
goal: |
  The driver is ready here too. Record what survived, the foreign-key gotcha, the full report and the rule.
  survived.txt: CHECK, NOT NULL and the primary key still enforced in SQLite.
  fk.txt: the foreign key off by default and rejected once PRAGMA foreign_keys=ON.
  report.txt: the full change, loss, survived and needs-attention report.
  rule.txt: the rule for porting a schema between engines.
hints:
  - 'The subcommands are survived, fkpragma, report and rule, one per file.'
  - 'CHECK, NOT NULL and PRIMARY KEY survive; only type-bound guarantees are lost.'
  - 'SQLite leaves foreign keys off by default; set PRAGMA foreign_keys=ON per connection.'
  - 'A port is finished only when the change-and-loss report is written down.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ps-t3
  W=/home/learner/lab/ps-t3
  echo "=== what survived the port" > $W/survived.txt
  python3 ps.py survived >> $W/survived.txt
  echo "=== the foreign key is off by default" > $W/fk.txt
  python3 ps.py fkpragma >> $W/fk.txt
  echo "=== the full port report" > $W/report.txt
  python3 ps.py report >> $W/report.txt
  echo "=== the rule for porting a schema" > $W/rule.txt
  python3 ps.py rule >> $W/rule.txt
  cd $W
  for F in survived.txt fk.txt report.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' survived.txt fk.txt report.txt rule.txt
  ls -1 survived.txt fk.txt report.txt rule.txt
checks:
  - name: "what survived the port"
    run: cd /home/learner/lab/ps-t3 && test -s survived.txt && cat survived.txt
    expect: |
      === what survived the port
      Survived: the primary key, NOT NULL and CHECK all carried over.
      CHECK still rejects a negative price: CHECK constraint failed: price >= 0
      NOT NULL still rejects a missing name: NOT NULL constraint failed: author.name
      PRIMARY KEY still rejects a duplicate id: UNIQUE constraint failed: author.id
      Column-level constraints port; only the ones tied to a type SQLite
      lacks (length, scale, boolean) are lost.
  - name: "the foreign key is off by default"
    run: cd /home/learner/lab/ps-t3 && test -s fk.txt && cat fk.txt
    expect: |
      === the foreign key is off by default
      Caught: the foreign key ports but is off until you turn it on.
      foreign_keys defaults to OFF, so an orphan book inserts cleanly:
        inserted book with author_id 999 and no such author
      With PRAGMA foreign_keys=ON, the same insert is rejected:
        error: FOREIGN KEY constraint failed
      SQLite keeps foreign keys off for backward compatibility; a port
      must set PRAGMA foreign_keys=ON per connection or the key is inert.
  - name: "the full port report"
    run: cd /home/learner/lab/ps-t3 && test -s report.txt && cat report.txt
    expect: |
      === the full port report
      The full port report, from PostgreSQL to SQLite:
      changed:
        serial id        -> INTEGER PRIMARY KEY (the rowid)
        boolean verified -> INTEGER 0/1
        numeric price    -> NUMERIC affinity
        timestamptz      -> TEXT (UTC ISO 8601)
      lost:
        the varchar(50) length limit (TEXT has no length)
        numeric(10,2)'s fixed scale and exact rounding
        the boolean 0/1 guarantee (any integer is accepted)
        the time zone type (stored as a string)
      survived:
        the primary key, NOT NULL, CHECK and every data value
      needs attention:
        foreign keys are OFF until PRAGMA foreign_keys=ON
      A port is never just a schema dump: it is this report, written down.
  - name: "the rule for porting a schema"
    run: cd /home/learner/lab/ps-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for porting a schema
      The rule: a port is a translation, and you record what it costs.
      1. Map every column: a specific PostgreSQL type becomes a looser
         SQLite affinity, and the mapping is a decision, not a copy.
      2. Move the data, then confirm the counts match and read the rows
         back -- the values reveal the port as much as the schema does.
      3. Know what is lost: varchar length, numeric scale, the boolean
         type and the time zone all dissolve into affinity.
      4. Re-add what mattered as a CHECK: length(name)<=50, verified IN
         (0,1), a chosen timestamp format.
      5. Turn foreign keys on with PRAGMA foreign_keys=ON, which SQLite
         leaves off by default.
      6. Write the change-and-loss report; the port is not done until
         everything it altered is on the page.
```
