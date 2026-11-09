---
id: the-documented-limits
title: "The documented limits"
objective: "State the limits on databases, tables, columns, identifiers and field sizes, and what to do when one is near."
objectives:
  - "Name the documented caps on identifiers, columns, index columns, function arguments and field size, and read the ones the standard exposes from information_schema.sql_sizing."
  - "Recognize a limit reached as a class-54 error, program_limit_exceeded, and tell it apart from the one limit that fails silently."
  - "Choose the response when a cap is near -- almost always a change to the design, not a larger limit."
---

## What PostgreSQL documents

PostgreSQL has hard limits -- the most columns a table can have, the longest a name can be, the biggest a single value can grow -- and it documents them. Many are also queryable at runtime, in the standard view `information_schema.sql_sizing`, a row per limit with the server's own value filled in. The lab is a single cluster in `/home/learner/dl` on port 6530 with a database `app`, and a driver `dl.py` that reads the port from `DLPORT` and probes each limit below.

```console runnable
$ DLPORT=6530 python3 dl.py documented
########## documented
PostgreSQL documents its hard limits, and exposes many as a queryable view,
information_schema.sql_sizing. A few of the ones you meet most:
  MAXIMUM COLUMNS IN SELECT    1664
  MAXIMUM COLUMNS IN TABLE     1600
  MAXIMUM IDENTIFIER LENGTH    63
  block size (bytes)           8192
the server enforces these; the rest of the lesson hits each one and shows what it does at the edge
```

Those are the caps you meet most: the width of a `SELECT`, the width of a table, the length of a name, and the page size that underlies the storage limits. The rest of the lesson walks each one and shows what the server does when you cross it.

## The identifier limit

A name -- of a table, a column, an index, anything -- is capped at 63 bytes. The number to remember is 63, and the behaviour to remember is what happens when you go over it: the name is not rejected, it is **truncated**. The statement succeeds with a shortened name, no error raised.

```console runnable
$ DLPORT=6530 python3 dl.py identifier
########## identifier
an identifier is capped at 63 bytes, and an over-long name is truncated, not rejected:
  max_identifier_length: 63
  typed  (78 bytes): a_name_that_is_far_too_long_to_fit_in_the_sixty_three_character_limit_here_xyz
  stored (63 bytes): a_name_that_is_far_too_long_to_fit_in_the_sixty_three_character
the name is silently shortened to 63 bytes and the statement succeeds, which is exactly the danger
```

A 78-byte name is stored as its first 63 bytes and the `CREATE` succeeds. That silent shortening is the one dangerous limit in this lesson, because nothing tells you it happened -- and two long names that agree in their first 63 bytes become the same name. The last task returns to that collision; for now, note only that this cap fails quietly where every other one in the lesson fails loudly.

## Columns in a table

A table can have at most 1600 columns. It is a hard cap, and reaching it is almost always a sign the table is modelling something that should be rows, not columns -- but the number is fixed, and the server enforces it exactly.

```console runnable
$ DLPORT=6530 python3 dl.py columns
########## columns
a table can have at most 1600 columns:
  a table of 1600 int columns  -> OK
  a table of 1601 int columns  -> 54011 tables can have at most 1600 columns
1600 is the hard cap; wide column types lower the effective limit, since a row must still fit a page
```

A table of 1600 `int` columns is created; 1601 is refused with `54011` and the message *tables can have at most 1600 columns*. The 1600 is an upper bound, not a guarantee: wide column types lower the effective limit, because a row must still fit the storage it is given, so a table of 1600 `text` columns can fail well before the count does.

## Columns in an index

An index can use at most 32 columns. You will meet this one far sooner than the table limit, because an index on more than a handful of columns is usually the wrong design long before it is illegal.

```console runnable
$ DLPORT=6530 python3 dl.py index
########## index
an index can use at most 32 columns:
  an index on 32 columns  -> OK
  an index on 33 columns  -> 54011 cannot use more than 32 columns in an index
an index that wide rarely helps a query; if you want it, the design is usually the thing to fix
```

Thirty-two columns build an index; thirty-three are refused with `54011`, *cannot use more than 32 columns in an index*. An index that wide rarely helps a query -- the planner uses the leading columns and the rest only bloat it -- so when you are near this cap the fix is the index design, not the limit.

## Arguments to a function

A function can take at most 100 arguments. Like the index cap, it is a number you would reach only by writing something you should not: a hundred positional parameters is unreadable at the call site.

```console runnable
$ DLPORT=6530 python3 dl.py funcargs
########## funcargs
a function can take at most 100 arguments:
  a function of 100 arguments  -> OK
  a function of 101 arguments  -> 54023 functions cannot have more than 100 arguments
past a handful of arguments, a composite type or a row argument is the better design
```

A function of 100 arguments is created; 101 is refused with `54023`, *functions cannot have more than 100 arguments*. Past a handful of arguments the better design is a composite type or a single row argument, which also survives adding a field later without changing every caller.

## The field size and TOAST

A single field value is capped at 1 GB. The 8 KB page is a common source of confusion here: it is *not* the field limit. A value too big for a page is stored out of line, a mechanism called TOAST, so a field can be far larger than a page and still be perfectly ordinary.

```console runnable
$ DLPORT=6530 python3 dl.py field
########## field
a single field value is capped at 1 GB, and the 8 KB page is not that limit: a large value is
stored out of line (TOAST), so a field far bigger than a page is fine:
  block size (bytes): 8192
  a 100000-character text (far larger than one page) -> stored, length 100000
the documented maximum field size is 1 GB; TOAST is what lets a value exceed the page to reach it
```

A 100000-character text -- more than ten pages -- is stored without complaint, because TOAST moved it out of line. The documented ceiling is 1 GB; TOAST is what lets a value climb past the 8 KB page to reach it. So the page size bounds neither your rows nor your values; the 1 GB field limit does.

## The limit errors share a class

Every limit in this lesson that fails loudly fails the same way: with a SQLSTATE in class `54`, `program_limit_exceeded`. That is the class from the error-codes lesson that means a hard, documented limit was reached -- not bad data, not a bug in the statement.

```console runnable
$ DLPORT=6530 python3 dl.py class54
########## class54
the limit errors share one class: 54, program_limit_exceeded. Crossing a documented cap says so:
  a table of 1601 columns  -> 54011 (class 54)
  an index on 33 columns   -> 54011 (class 54)
  a function of 101 args   -> 54023 (class 54)
a class-54 error is not bad data or an ordinary bug; it is a hard, documented limit reached
```

The table, the index and the function caps all raise class `54`; only the subclass differs. Seeing class `54` in a log is a specific signal: you did not mistype anything and the data is not malformed -- you asked the server for more than it is built to give, and the answer is to ask for less.

## The limits the standard exposes

Not every cap is queryable, but the ones the SQL standard defines are, through `information_schema.sql_sizing`. Each is a row: the maximum length of a name, the maximum columns in a table, the maximum columns in a `SELECT`, each with the server's value.

```console runnable
$ DLPORT=6530 python3 dl.py sizing
########## sizing
the standard exposes the server's limits as a view, information_schema.sql_sizing, a row per limit:
  MAXIMUM COLUMN NAME LENGTH   63
  MAXIMUM SCHEMA NAME LENGTH   63
  MAXIMUM TABLE NAME LENGTH    63
  MAXIMUM COLUMNS IN SELECT    1664
  MAXIMUM COLUMNS IN TABLE     1600
a value of 0 means no fixed limit is reported, not that the limit is zero
```

The name-length rows all report 63, the table width 1600, the `SELECT` width 1664 -- the same numbers the earlier sections provoked, now read straight from the catalog instead. One caution: a reported value of `0` means *no fixed limit is published* for that sizing item, not that the limit is zero.

## What to do when a limit is near

The limits are generous, so being near one is itself information: usually the data is shaped wrong. Each cap has a response, and only one of them is subtle.

```console runnable
$ DLPORT=6530 python3 dl.py whatnear
########## whatnear
what to do when a limit is near. Each cap has a response, and the identifier cap is the sneaky one:
  identifier near 63: truncation is silent, so two long names can collide -- shorten them
  columns near 1600:  the table is modelling the wrong thing -- use rows, or a jsonb column
  field near 1 GB:    store the blob outside the row, as a large object or a file reference
  index cols near 32: the index is too wide to help -- index the few columns a query filters on
the only limit that fails quietly is the identifier one; the rest raise a class-54 error you cannot miss
```

The identifier cap is the one to watch, because it truncates in silence and two long names can quietly collide -- so keep names short rather than discover the collision later. For the rest: a table nearing 1600 columns wants rows or a `jsonb` column; a field nearing 1 GB wants the blob stored outside the row; an index nearing 32 columns wants fewer columns. The loud limits announce themselves; the quiet one you have to remember.

## The rule

The limits are documented, most of them are queryable, and nearly all of them tell you loudly when you cross them.

```console runnable
$ DLPORT=6530 python3 dl.py rule
########## rule
the documented limits, in one rule:
  PostgreSQL documents its limits and exposes many through information_schema.sql_sizing
  an identifier over 63 bytes is truncated silently; everything else raises class 54, program_limit_exceeded
  the structural caps are 1600 columns a table, 32 columns an index, 100 arguments a function
  a single field is capped at 1 GB, stored out of line past the 8 KB page
  when you are near a cap, the fix is almost always the design, not a bigger limit
the limits are generous; reaching one is usually a sign the shape of the data is wrong
```

Read the queryable caps from `information_schema.sql_sizing` and the rest from Appendix K of the manual; expect class `54`, `program_limit_exceeded`, when you cross one, and remember the single exception -- an over-long identifier is truncated in silence. When you are near any of them, the fix is almost always the shape of the data, not a larger limit. The next lesson stays in this corner of the manual, turning from the limits the server documents to the features it has left behind -- the `serial` and `money` and `WITH OIDS` you still meet in old code.

```quiz
id: q-dl-documented
question: "Where can you read many of PostgreSQL's documented limits at runtime?"
options:
  - text: "From the standard view information_schema.sql_sizing, one row per limit with the server's value."
    correct: true
    explain: "The SQL standard defines sql_sizing for exactly this; the server fills each row with its own value, so you query the limit instead of guessing it."
  - text: "From a pg_limits system table you query like any other catalog."
    why: "There is no pg_limits; the queryable limits live in information_schema.sql_sizing, and the rest are in Appendix K of the manual."
  - text: "They are not exposed anywhere; you have to test them by trial and error."
    why: "Many are exposed in sql_sizing, and all are documented in the manual's appendix; trial and error is never necessary."
  - text: "From the server log, which prints every limit at startup."
    why: "The log does not enumerate limits; the queryable ones are in sql_sizing and the rest in the manual."
```

```quiz
id: q-dl-identifier
question: "You create a table whose name is 78 bytes long. What happens?"
options:
  - text: "The name is silently truncated to its first 63 bytes and the statement succeeds."
    correct: true
    explain: "The identifier limit is 63 bytes, and an over-long name is truncated rather than rejected -- the CREATE succeeds with the shortened name and no error."
  - text: "The statement fails with an error about the name being too long."
    why: "An over-long identifier is not rejected; it is truncated to 63 bytes and the statement succeeds, which is exactly what makes it dangerous."
  - text: "The full 78-byte name is stored; PostgreSQL has no identifier limit."
    why: "There is a limit -- 63 bytes -- and the name is shortened to it; the full name is not kept."
  - text: "The name is truncated, and a warning stops the transaction."
    why: "The statement succeeds silently; nothing stops the transaction, which is why a long-name collision can go unnoticed."
```

```quiz
id: q-dl-columns
question: "What is the maximum number of columns a table can have, and is it a guarantee?"
options:
  - text: "1600, and it is an upper bound: wide column types can lower the effective limit, since a row must still fit its storage."
    correct: true
    explain: "1600 is the hard cap, but a table of wide types can fail before reaching it because the row has to fit; the count is a ceiling, not a promise."
  - text: "1600, and every table can always reach it regardless of column types."
    why: "1600 is the ceiling, but wide types lower the effective limit because a row must still fit; you cannot count on reaching 1600 with any types."
  - text: "There is no fixed limit on columns in a table."
    why: "The limit is 1600, raised as 54011 when you cross it."
  - text: "255, as in many other databases."
    why: "PostgreSQL's table column limit is 1600, not 255."
```

```quiz
id: q-dl-index
question: "How many columns can a single index use, and what does crossing that tell you?"
options:
  - text: "At most 32; an index that wide rarely helps a query, so being near the cap usually means the index design is wrong."
    correct: true
    explain: "33 columns is refused with 54011; the planner uses the leading columns and the rest only bloat the index, so the fix is the design, not the limit."
  - text: "At most 32, and an index with 32 columns is a normal, efficient design."
    why: "32 is the cap, but an index that wide is almost never useful; nearing it is a design smell, not a goal."
  - text: "The same 1600 as a table."
    why: "An index is capped at 32 columns, far below a table's 1600."
  - text: "Unlimited; you can index as many columns as you like."
    why: "The index column limit is 32, raised as 54011 at 33."
```

```quiz
id: q-dl-field
question: "A column holds a 100000-character text value, far bigger than the 8 KB page. Why does that work?"
options:
  - text: "A large value is stored out of line by TOAST, so a field can be far bigger than a page; the real field limit is 1 GB."
    correct: true
    explain: "The 8 KB page is not the field limit; TOAST moves oversized values out of line, letting a single field grow to the documented 1 GB ceiling."
  - text: "The 8 KB page is the field limit, so a 100000-character value cannot actually be stored."
    why: "The page is not the field limit; TOAST stores the value out of line, and it is kept in full -- the field limit is 1 GB."
  - text: "PostgreSQL silently truncates the value to fit the 8 KB page."
    why: "Nothing is truncated; TOAST stores the whole value out of line, and length() returns the full 100000."
  - text: "The value is split across many rows automatically."
    why: "It stays one field; TOAST stores it out of line as a single value, not spread across rows."
```

```quiz
id: q-dl-class54
question: "You cross a documented limit -- too many columns, too many index columns, too many function arguments. What SQLSTATE class do you get?"
options:
  - text: "Class 54, program_limit_exceeded -- the class that means a hard, documented limit was reached."
    correct: true
    explain: "All three caps raise a code in class 54; seeing it means you asked for more than the server is built to give, not that the data is bad or the statement mistyped."
  - text: "Class 23, integrity constraint violation."
    why: "Class 23 is a broken constraint on the data; a limit reached is class 54, program_limit_exceeded."
  - text: "Class 42, syntax error or access rule violation."
    why: "Class 42 is a statement the server cannot parse; a documented limit reached is class 54."
  - text: "Class 22, data exception."
    why: "Class 22 is bad data like a bad cast; exceeding a structural limit is class 54."
```

```quiz
id: q-dl-sizing
question: "You read information_schema.sql_sizing and a limit's reported value is 0. What does that mean?"
options:
  - text: "No fixed limit is published for that sizing item -- not that the limit is actually zero."
    correct: true
    explain: "A 0 in sql_sizing means the server reports no fixed value for that row; reading it as a real limit of zero would be a mistake."
  - text: "The limit really is zero, so that feature is disabled."
    why: "A 0 means no fixed limit is reported for that item, not that the capability is turned off."
  - text: "The row is corrupt and should be ignored entirely."
    why: "The row is fine; 0 is a defined value meaning no fixed limit is published."
  - text: "The limit is unlimited and may be exceeded freely."
    why: "It means no fixed value is reported, not that there is no underlying limit; do not read it as permission to exceed anything."
```

```quiz
id: q-dl-quiet
question: "Of the limits in this lesson, which one is dangerous because it does not raise an error?"
options:
  - text: "The 63-byte identifier limit -- an over-long name is truncated silently, so two long names can collide unnoticed."
    correct: true
    explain: "Every structural cap raises class 54, but the identifier limit truncates without an error, so a long-name collision only surfaces later."
  - text: "The 1600-column table limit, which truncates the extra columns silently."
    why: "The table limit raises 54011; it does not silently drop columns. The quiet one is the identifier limit."
  - text: "The 1 GB field limit, which wraps a too-big value silently."
    why: "The field limit does not wrap values; the quiet limit is the 63-byte identifier, which truncates names without an error."
  - text: "The 32-column index limit, which ignores the extra columns silently."
    why: "The index limit raises 54011 at 33 columns; it does not silently ignore any. The silent one is the identifier limit."
```

```quiz
id: q-dl-rule
question: "You are approaching one of these documented limits. What is the right response?"
options:
  - text: "Change the shape of the data -- rows instead of columns, a value stored outside the row, fewer index columns -- because the limits are generous and nearing one usually means the design is wrong."
    correct: true
    explain: "The caps are high enough that reaching one is a signal the model is off; the fix is almost always the design, not a request for a larger limit."
  - text: "Recompile PostgreSQL with the limit raised."
    why: "These are documented limits you design around, not knobs to raise; nearing one is a sign to change the data's shape."
  - text: "Ignore it until the statement actually fails, then retry."
    why: "A class-54 limit is deterministic -- retrying never helps -- and the identifier limit fails silently; the response is to fix the design, not to wait and retry."
  - text: "Split the data across several databases to multiply the limit."
    why: "That multiplies complexity, not the limit for a single object; the right move is to model the data so no single object is near a cap."
```

PostgreSQL documents its hard limits, and exposes many of them at runtime through the standard view `information_schema.sql_sizing` -- one row per limit, with the server's own value. The caps worth carrying in your head: a name is at most 63 bytes, a table at most 1600 columns, an index at most 32 columns, a function at most 100 arguments, and a single field at most 1 GB. The 8 KB page is not the field limit: TOAST stores a large value out of line, which is how a field grows far past a page to reach the 1 GB ceiling. The queryable caps are in `sql_sizing`; the rest are in Appendix K of the manual. A `0` reported in `sql_sizing` means no fixed limit is published for that item, not a limit of zero.

Nearly every one of these fails loudly when you cross it, with a SQLSTATE in class `54`, `program_limit_exceeded` -- the signal that you reached a hard, documented limit, not that the data is bad or the statement mistyped. The one exception is the identifier limit: an over-long name is **truncated** to 63 bytes in silence, the statement succeeds, and two long names that agree in their first 63 bytes collide without a word. That silent truncation is the only one of these limits you have to guard against yourself.

The limits are generous, so being near one is itself a signal that the data is shaped wrong: a table nearing 1600 columns wants rows or a `jsonb` column, a field nearing 1 GB wants the blob stored outside the row, an index nearing 32 columns wants fewer columns, and names stay short so they never collide. When you are near a cap, the fix is almost always the design, not a larger limit.

## Practical tasks

```task
id: dl-t1
title: "The documented limits and the names"
folder: /home/learner/lab/dl-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/dl-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6531
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/dl-t1'
  fsync = off
  cluster_name = 'dll-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6531 -U learner app
  cp /var/tmp/dl.py $W/dl.py
  echo "setup done"
goal: |
  A cluster is running on port 6531 with a database `app`, and `dl.py` is already written and reads the port from `DLPORT`. Show the limits PostgreSQL documents, the identifier cap and its silent truncation, the limits the standard exposes as a view, and how to look a limit up.
  documented.txt: the caps you meet most, read from information_schema.sql_sizing.
  identifier.txt: a name capped at 63 bytes, and an over-long name truncated, not rejected.
  sizing.txt: the name, table and SELECT width limits the standard exposes as a view.
  lookup.txt: each cap and where it is published -- sql_sizing or Appendix K.
hints:
  - 'Set DLPORT to 6531 so dl.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are documented for documented.txt, identifier for identifier.txt, sizing for sizing.txt, lookup for lookup.txt.'
  - 'The identifier limit is 63 bytes, and an over-long name is truncated to it silently, not rejected.'
  - 'information_schema.sql_sizing holds the queryable limits; Appendix K of the manual holds the rest.'
  - 'A value of 0 in sql_sizing means no fixed limit is published for that item, not a limit of zero.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/dl-t1
  W=/home/learner/lab/dl-t1
  export DLPORT=6531
  echo "=== what PostgreSQL documents" > $W/documented.txt
  python3 dl.py documented >> $W/documented.txt
  echo "=== the identifier limit" > $W/identifier.txt
  python3 dl.py identifier >> $W/identifier.txt
  echo "=== the limits the standard exposes" > $W/sizing.txt
  python3 dl.py sizing >> $W/sizing.txt
  echo "=== looking a limit up" > $W/lookup.txt
  python3 dl.py lookup >> $W/lookup.txt
  cd $W
  for F in documented.txt identifier.txt sizing.txt lookup.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' documented.txt identifier.txt sizing.txt lookup.txt
  ls -1 documented.txt identifier.txt sizing.txt lookup.txt
checks:
  - name: "what PostgreSQL documents"
    run: cd /home/learner/lab/dl-t1 && test -s documented.txt && cat documented.txt
    expect: |
      === what PostgreSQL documents
      ########## documented
      PostgreSQL documents its hard limits, and exposes many as a queryable view,
      information_schema.sql_sizing. A few of the ones you meet most:
        MAXIMUM COLUMNS IN SELECT    1664
        MAXIMUM COLUMNS IN TABLE     1600
        MAXIMUM IDENTIFIER LENGTH    63
        block size (bytes)           8192
      the server enforces these; the rest of the lesson hits each one and shows what it does at the edge
  - name: "the identifier limit"
    run: cd /home/learner/lab/dl-t1 && test -s identifier.txt && cat identifier.txt
    expect: |
      === the identifier limit
      ########## identifier
      an identifier is capped at 63 bytes, and an over-long name is truncated, not rejected:
        max_identifier_length: 63
        typed  (78 bytes): a_name_that_is_far_too_long_to_fit_in_the_sixty_three_character_limit_here_xyz
        stored (63 bytes): a_name_that_is_far_too_long_to_fit_in_the_sixty_three_character
      the name is silently shortened to 63 bytes and the statement succeeds, which is exactly the danger
  - name: "the limits the standard exposes"
    run: cd /home/learner/lab/dl-t1 && test -s sizing.txt && cat sizing.txt
    expect: |
      === the limits the standard exposes
      ########## sizing
      the standard exposes the server's limits as a view, information_schema.sql_sizing, a row per limit:
        MAXIMUM COLUMN NAME LENGTH   63
        MAXIMUM SCHEMA NAME LENGTH   63
        MAXIMUM TABLE NAME LENGTH    63
        MAXIMUM COLUMNS IN SELECT    1664
        MAXIMUM COLUMNS IN TABLE     1600
      a value of 0 means no fixed limit is reported, not that the limit is zero
  - name: "looking a limit up"
    run: cd /home/learner/lab/dl-t1 && test -s lookup.txt && cat lookup.txt
    expect: |
      === looking a limit up
      ########## lookup
      look a limit up before you rely on it. The queryable ones are in sql_sizing, the rest in Appendix K:
        identifier length        63     bytes  (sql_sizing)
        columns in a table       1600         (sql_sizing)
        columns in a SELECT      1664         (sql_sizing)
        columns in an index      32           (Appendix K)
        arguments to a function  100          (Appendix K)
        field size               1 GB         (Appendix K)
      one lookup replaces a guess; the caps are fixed for a server version, so check them for the one you run
```

```task
id: dl-t2
title: "The structural caps"
folder: /home/learner/lab/dl-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/dl-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6532
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/dl-t2'
  fsync = off
  cluster_name = 'dll-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6532 -U learner app
  cp /var/tmp/dl.py $W/dl.py
  echo "setup done"
goal: |
  A cluster is running on port 6532 with a database `app`, and `dl.py` reads the port from `DLPORT`. Provoke the three structural caps -- columns in a table, columns in an index, arguments to a function -- and show that each one, when crossed, raises the same class.
  columns.txt: a table at 1600 columns and refused at 1601.
  index.txt: an index at 32 columns and refused at 33.
  funcargs.txt: a function at 100 arguments and refused at 101.
  class54.txt: all three refusals sharing class 54, program_limit_exceeded.
hints:
  - 'Set DLPORT to 6532 so dl.py reaches this task cluster.'
  - 'The subcommands are columns for columns.txt, index for index.txt, funcargs for funcargs.txt, class54 for class54.txt.'
  - 'A table is capped at 1600 columns, an index at 32 columns, a function at 100 arguments.'
  - 'Each cap, when crossed, raises a SQLSTATE in class 54, program_limit_exceeded -- only the subclass differs.'
  - 'Class 54 means a hard, documented limit was reached, not bad data or a mistyped statement.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/dl-t2
  W=/home/learner/lab/dl-t2
  export DLPORT=6532
  echo "=== columns in a table" > $W/columns.txt
  python3 dl.py columns >> $W/columns.txt
  echo "=== columns in an index" > $W/index.txt
  python3 dl.py index >> $W/index.txt
  echo "=== arguments to a function" > $W/funcargs.txt
  python3 dl.py funcargs >> $W/funcargs.txt
  echo "=== the limit errors share a class" > $W/class54.txt
  python3 dl.py class54 >> $W/class54.txt
  cd $W
  for F in columns.txt index.txt funcargs.txt class54.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' columns.txt index.txt funcargs.txt class54.txt
  ls -1 columns.txt index.txt funcargs.txt class54.txt
checks:
  - name: "columns in a table"
    run: cd /home/learner/lab/dl-t2 && test -s columns.txt && cat columns.txt
    expect: |
      === columns in a table
      ########## columns
      a table can have at most 1600 columns:
        a table of 1600 int columns  -> OK
        a table of 1601 int columns  -> 54011 tables can have at most 1600 columns
      1600 is the hard cap; wide column types lower the effective limit, since a row must still fit a page
  - name: "columns in an index"
    run: cd /home/learner/lab/dl-t2 && test -s index.txt && cat index.txt
    expect: |
      === columns in an index
      ########## index
      an index can use at most 32 columns:
        an index on 32 columns  -> OK
        an index on 33 columns  -> 54011 cannot use more than 32 columns in an index
      an index that wide rarely helps a query; if you want it, the design is usually the thing to fix
  - name: "arguments to a function"
    run: cd /home/learner/lab/dl-t2 && test -s funcargs.txt && cat funcargs.txt
    expect: |
      === arguments to a function
      ########## funcargs
      a function can take at most 100 arguments:
        a function of 100 arguments  -> OK
        a function of 101 arguments  -> 54023 functions cannot have more than 100 arguments
      past a handful of arguments, a composite type or a row argument is the better design
  - name: "the limit errors share a class"
    run: cd /home/learner/lab/dl-t2 && test -s class54.txt && cat class54.txt
    expect: |
      === the limit errors share a class
      ########## class54
      the limit errors share one class: 54, program_limit_exceeded. Crossing a documented cap says so:
        a table of 1601 columns  -> 54011 (class 54)
        an index on 33 columns   -> 54011 (class 54)
        a function of 101 args   -> 54023 (class 54)
      a class-54 error is not bad data or an ordinary bug; it is a hard, documented limit reached
```

```task
id: dl-t3
title: "The field, what to do, and the rule"
folder: /home/learner/lab/dl-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/dl-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6533
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/dl-t3'
  fsync = off
  cluster_name = 'dll-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6533 -U learner app
  cp /var/tmp/dl.py $W/dl.py
  echo "setup done"
goal: |
  A cluster is running on port 6533 with a database `app`, and `dl.py` reads the port from `DLPORT`. Show that a field can far exceed a page, what to do as each limit nears, the truncation collision in full, and the rule.
  field.txt: a value far bigger than a page stored out of line by TOAST, toward the 1 GB cap.
  whatnear.txt: the response for each cap, and the silent one to watch.
  collide.txt: two long names that differ only after 63 bytes becoming one name.
  rule.txt: the rule, the documented limits in practice.
hints:
  - 'Set DLPORT to 6533 so dl.py reaches this task cluster.'
  - 'The subcommands are field for field.txt, whatnear for whatnear.txt, collide for collide.txt, rule for rule.txt.'
  - 'The 8 KB page is not the field limit; TOAST stores a large value out of line, toward the 1 GB field cap.'
  - 'The identifier limit is the one that fails silently, so two long names can collide -- keep names short.'
  - 'When a limit is near, the fix is almost always the shape of the data, not a larger limit.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/dl-t3
  W=/home/learner/lab/dl-t3
  export DLPORT=6533
  echo "=== the field size and TOAST" > $W/field.txt
  python3 dl.py field >> $W/field.txt
  echo "=== what to do when a limit is near" > $W/whatnear.txt
  python3 dl.py whatnear >> $W/whatnear.txt
  echo "=== the truncation collision" > $W/collide.txt
  python3 dl.py collide >> $W/collide.txt
  echo "=== the rule" > $W/rule.txt
  python3 dl.py rule >> $W/rule.txt
  cd $W
  for F in field.txt whatnear.txt collide.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' field.txt whatnear.txt collide.txt rule.txt
  ls -1 field.txt whatnear.txt collide.txt rule.txt
checks:
  - name: "the field size and TOAST"
    run: cd /home/learner/lab/dl-t3 && test -s field.txt && cat field.txt
    expect: |
      === the field size and TOAST
      ########## field
      a single field value is capped at 1 GB, and the 8 KB page is not that limit: a large value is
      stored out of line (TOAST), so a field far bigger than a page is fine:
        block size (bytes): 8192
        a 100000-character text (far larger than one page) -> stored, length 100000
      the documented maximum field size is 1 GB; TOAST is what lets a value exceed the page to reach it
  - name: "what to do when a limit is near"
    run: cd /home/learner/lab/dl-t3 && test -s whatnear.txt && cat whatnear.txt
    expect: |
      === what to do when a limit is near
      ########## whatnear
      what to do when a limit is near. Each cap has a response, and the identifier cap is the sneaky one:
        identifier near 63: truncation is silent, so two long names can collide -- shorten them
        columns near 1600:  the table is modelling the wrong thing -- use rows, or a jsonb column
        field near 1 GB:    store the blob outside the row, as a large object or a file reference
        index cols near 32: the index is too wide to help -- index the few columns a query filters on
      the only limit that fails quietly is the identifier one; the rest raise a class-54 error you cannot miss
  - name: "the truncation collision"
    run: cd /home/learner/lab/dl-t3 && test -s collide.txt && cat collide.txt
    expect: |
      === the truncation collision
      ########## collide
      the truncation collision in full: two names that differ only after 63 bytes become one name.
        the 63-byte prefix both share: orders_archive_for_the_fiscal_year_two_thousand_twenty_six_rows
        create "..._v1" (66 bytes) -> OK
        create "..._v2" (66 bytes) -> 42P07 (the truncated name already exists)
        relations created: 1 (orders_archive_for_the_fiscal_year_two_thousand_twenty_six_rows)
      the second table was never created; the names collided at 63 bytes -- keep distinct names short
  - name: "the rule"
    run: cd /home/learner/lab/dl-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      the documented limits, in one rule:
        PostgreSQL documents its limits and exposes many through information_schema.sql_sizing
        an identifier over 63 bytes is truncated silently; everything else raises class 54, program_limit_exceeded
        the structural caps are 1600 columns a table, 32 columns an index, 100 arguments a function
        a single field is capped at 1 GB, stored out of line past the 8 KB page
        when you are near a cap, the fix is almost always the design, not a bigger limit
      the limits are generous; reaching one is usually a sign the shape of the data is wrong
```
