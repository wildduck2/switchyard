---
id: object-identifier-types
title: Object identifier types
summary: "The four-byte number every catalog row is known by, the alias types that print it as a name and read a name back into it, the overloaded names they refuse, a default that survives a rename because it stores a number, a stored value that turns back into a number when its table is dropped, and the hidden columns every row carries."
minutes: 30
objectives:
  - Say what an oid is, how large it is, and why it is not a key for your own tables
  - Cast between an oid and a name with regclass, regtype, regnamespace, regrole and the function and operator types
  - Read a catalog through the alias types instead of joins, and name an object a message gives by number
  - Tell regproc from regprocedure, and regoper from regoperator, when a name is overloaded
  - Explain why a reg constant in a default survives a rename, and how a text cast binds late instead
  - Predict what a stored regclass shows after its table is dropped
  - Name the system columns and their types, and say why ctid is not an identifier to keep
sources:
  - title: "PostgreSQL object identifier types"
    url: https://www.postgresql.org/docs/18/datatype-oid.html
  - title: "PostgreSQL system columns"
    url: https://www.postgresql.org/docs/18/ddl-system-columns.html
  - title: "PostgreSQL system information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
resources:
  - title: "PostgreSQL system catalogs"
    url: https://www.postgresql.org/docs/18/catalogs.html
    kind: reference
    note: "Every catalog, with the columns that hold an oid and the catalog each of them points into."
  - title: "pg_upgrade"
    url: https://www.postgresql.org/docs/18/pgupgrade.html
    kind: reference
    note: "Which reg types a table column may use and still be upgraded in place: regclass, regrole and regtype."
---

## A number for every catalog row

```console runnable
$ psql -tAc "SELECT 'pg_class'::regclass, 'pg_class'::regclass::oid, 1259::regclass, pg_typeof('pg_class'::regclass)"
pg_class|1259|pg_class|regclass
```

Every row in the system catalogs, whether it describes a table, a type, a function, a schema or a role, is identified by an object identifier, an `oid`, and the catalogs refer to each other by these numbers. `pg_class`, the catalog of tables, is itself table 1259. `regclass` is an alias type for `oid`: the same four bytes, but it reads a table's name on the way in and prints one on the way out.

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname = 'oid' OR typname LIKE 'reg%' ORDER BY typname"
oid|4
regclass|4
regcollation|4
regconfig|4
regdictionary|4
regnamespace|4
regoper|4
regoperator|4
regproc|4
regprocedure|4
regrole|4
regtype|4
```

There is an alias type for each catalog worth naming. `regclass` looks names up in `pg_class`, which holds tables, indexes, sequences and views. `regtype` uses `pg_type`, `regproc` and `regprocedure` use `pg_proc`, `regoper` and `regoperator` use `pg_operator`, `regnamespace` uses the schemas and `regrole` the roles. `regcollation`, `regconfig` and `regdictionary` cover collations and the configurations and dictionaries of full text search.

```console runnable
$ psql -tAc "SELECT 4294967295::oid, '-1'::oid, pg_column_size(1::oid), 4294967295::oid::bigint, 4294967295::oid::int"
4294967295|4294967295|4|4294967295|-1

$ psql -tAc "SELECT '4294967296'::oid"
ERROR:  value "4294967296" is out of range for type oid
LINE 1: SELECT '4294967296'::oid
               ^

$ psql -tAc "SELECT 1::oid + 1"
ERROR:  operator does not exist: oid + integer
LINE 1: SELECT 1::oid + 1
                      ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

An `oid` is an unsigned 32-bit integer. Input of -1 wraps around to the largest value, a cast to `bigint` keeps the number, and a cast to `integer` reads the same four bytes as signed. There is no arithmetic, since it is an identifier, not a quantity. The numbers come from one counter for the whole cluster, which wraps around after four billion, and that is why they are not unique enough to identify your own rows.

```console runnable
$ psql -c "CREATE TABLE old (a int) WITH OIDS"
ERROR:  syntax error at or near "OIDS"
LINE 1: CREATE TABLE old (a int) WITH OIDS
                                      ^
```

Tables could once ask for a hidden `oid` column on every row. PostgreSQL 12 removed the feature, and the clause is now a syntax error. A key of your own is an identity column, as [[data-types]] showed.

## From a name to a number and back

```console runnable
$ psql -q -c "CREATE TABLE gadgets (id int, name varchar(40))"

$ psql -tAc "SELECT 'gadgets'::regclass, 'gadgets'::regclass::oid >= 16384, 'public.gadgets'::regclass, 'GADGETS'::regclass, 'gadgets'::regclass = 'public.gadgets'::regclass"
gadgets|t|gadgets|gadgets|t
```

The objects initdb creates have numbers below 16384, fixed by the version, so `pg_class` is 1259 on every PostgreSQL 18 server. Everything created afterwards takes the next number from the counter, 16384 or above, and that number differs from one server to the next, which is why the query compares it rather than printing it. The name is read by SQL's rules: unquoted it is folded to lower case, a schema may be given, and the output leaves the schema off when the search path would find the table without it.

```console runnable
$ psql -tAc "SET search_path = pg_catalog; SELECT 'public.gadgets'::regclass"
SET
public.gadgets
```

With `public` off the search path, the same table prints with its schema. The output is always a name that finds the table again from where it is printed, which makes it safe to paste into a query.

```console runnable
$ psql -q -c "CREATE TABLE \"Mixed Case\" (a int)"

$ psql -tAc "SELECT '\"Mixed Case\"'::regclass, relname FROM pg_class WHERE oid = '\"Mixed Case\"'::regclass"
"Mixed Case"|Mixed Case

$ psql -tAc "SELECT 'Mixed Case'::regclass"
ERROR:  invalid name syntax
LINE 1: SELECT 'Mixed Case'::regclass
               ^
```

A name that needs quoting is printed with its quotes, while `relname` in the catalog is the bare name. Without the quotes, a name with a space in it is not a name at all.

```console runnable
$ psql -tAc "SELECT 'nosuch'::regclass"
ERROR:  relation "nosuch" does not exist
LINE 1: SELECT 'nosuch'::regclass
               ^

$ psql -tAc "SELECT to_regclass('nosuch') IS NULL, to_regclass('gadgets')"
t|gadgets

$ psql -tAc "SELECT 999999::regclass, 999999::regtype"
999999|999999
```

A cast raises an error for a name that does not exist. `to_regclass`, `to_regtype` and the other `to_reg` functions return null instead, which is the way to ask whether something exists. In the other direction, a number with no object behind it prints as the number, without an error.

```console runnable
$ psql -tAc "SELECT 'pg_type'::regclass < 'pg_class'::regclass, 'pg_type'::text < 'pg_class'::text"
t|f
```

The alias types compare as numbers: `pg_type` is 1247 and sorts before `pg_class`, although as text it sorts after. An `ORDER BY` on a `regclass` column orders by oid, not by name.

## Reading the catalogs

```console runnable
$ psql -tAc "SELECT attname, atttypid::regtype, format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'gadgets'::regclass AND attnum > 0 ORDER BY attnum"
id|integer|integer
name|character varying|character varying(40)
```

`pg_attribute` has a row for each column, keyed by the oid of its table. Without the alias types, finding the columns of `gadgets` would be a join through `pg_class` and `pg_namespace` to find that oid, and another through `pg_type` to name each column's type. Two casts do both lookups. `regtype` names the type alone, and `format_type` adds the modifier stored beside it, the 40 of `varchar(40)`.

```console runnable
$ psql -tAc "SELECT relnamespace::regnamespace, relowner::regrole, reltype::regtype, relkind FROM pg_class WHERE oid = 'gadgets'::regclass"
public|learner|gadgets|r
```

Every oid column in a catalog points into another catalog, and casting it to the matching alias type names what it points at: the schema, the owner, and the row type that every table has, the composite type of the same name. A `relkind` of `r` is an ordinary table.

```console runnable
$ psql -tAc "SELECT 1259::regclass, 23::regtype, 11::regnamespace, 1397::regprocedure, 10::regrole"
pg_class|integer|pg_catalog|abs(integer)|postgres

$ psql -tAc "BEGIN; LOCK gadgets; SELECT relation::regclass, mode FROM pg_locks WHERE relation = 'gadgets'::regclass; COMMIT"
BEGIN
LOCK TABLE
gadgets|AccessExclusiveLock
COMMIT
```

The cast also works from a number, which is how to read anything that reports objects by oid. Role 10 is the superuser initdb created, called `postgres` here. `pg_locks` lists the locks held at the moment, with the locked table as a bare oid in its `relation` column, and the cast turns it into the name. Error messages in the server log name objects by oid as well, and the same cast reads them.

## Overloaded names

```console runnable
$ psql -tAc "SELECT 'now'::regproc, 'now'::regproc::oid"
now|1299

$ psql -tAc "SELECT 'abs'::regproc"
ERROR:  more than one function named "abs"
LINE 1: SELECT 'abs'::regproc
               ^

$ psql -tAc "SELECT oid, oid::regprocedure FROM pg_proc WHERE proname = 'abs' ORDER BY 1"
1394|abs(real)
1395|abs(double precision)
1396|abs(bigint)
1397|abs(integer)
1398|abs(smallint)
1705|abs(numeric)

$ psql -tAc "SELECT 'abs(integer)'::regprocedure, 'abs(integer)'::regprocedure::oid"
abs(integer)|1397
```

`regproc` takes a bare function name, which is enough for `now`, and fails when the name belongs to several functions. There are six called `abs`, one for each numeric type. `regprocedure` includes the argument types, so it always names exactly one function, and it prints them too.

```console runnable
$ psql -tAc "SELECT '+'::regoper"
ERROR:  more than one operator named +
LINE 1: SELECT '+'::regoper
               ^

$ psql -tAc "SELECT '+(integer,integer)'::regoperator, '+(integer,integer)'::regoperator::oid, '-(NONE,integer)'::regoperator"
+(integer,integer)|551|-(NONE,integer)
```

Operators have the same pair. `regoper` is the bare symbol and `regoperator` adds the operand types, with `NONE` for the missing left operand of a prefix operator such as unary minus.

## A default that survives a rename

```console runnable
$ psql -q -c "CREATE TABLE tickets (id serial, title text)"

$ psql -tAc "SELECT pg_get_expr(adbin, adrelid) FROM pg_attrdef WHERE adrelid = 'tickets'::regclass"
nextval('tickets_id_seq'::regclass)

$ psql -c "ALTER SEQUENCE tickets_id_seq RENAME TO ticket_numbers"
ALTER SEQUENCE

$ psql -tAc "SELECT pg_get_expr(adbin, adrelid) FROM pg_attrdef WHERE adrelid = 'tickets'::regclass"
nextval('ticket_numbers'::regclass)

$ psql -tAc "INSERT INTO tickets (title) VALUES ('a') RETURNING id"
1
INSERT 0 1
```

A `serial` column's default calls `nextval` with a `regclass` constant. The stored expression holds the sequence's oid, not its name, and `pg_get_expr` turns it back into a name each time the expression is shown. Renaming the sequence changes what is shown and nothing else, and the next insert still finds it.

```console runnable
$ psql -c "DROP SEQUENCE ticket_numbers"
ERROR:  cannot drop sequence ticket_numbers because other objects depend on it
DETAIL:  default value for column id of table tickets depends on sequence ticket_numbers
HINT:  Use DROP ... CASCADE to drop the dependent objects too.

$ psql -tAc "SELECT pg_describe_object(classid, objid, objsubid), deptype FROM pg_depend WHERE refobjid = 'ticket_numbers'::regclass"
default value for column id of table tickets|n
```

The constant also records a dependency in `pg_depend`, of type `n` for normal, so the sequence cannot be dropped from under the default that uses it.

```console runnable
$ psql -q -c "CREATE TABLE tickets2 (id int DEFAULT nextval('ticket_numbers'::text))"

$ psql -tAc "SELECT pg_get_expr(adbin, adrelid) FROM pg_attrdef WHERE adrelid = 'tickets2'::regclass"
nextval(('ticket_numbers'::text)::regclass)

$ psql -tAc "SELECT count(*) FROM pg_depend WHERE refobjid = 'ticket_numbers'::regclass"
1
```

Written as `text`, the name is stored as text and cast at every call. The lookup happens late, along whatever search path is in force at the time, and no dependency is recorded, so the count is still the one row from before. The first form is early binding, which follows a rename and blocks a drop, and the second is late binding, which finds whatever the name means when the default runs.

## A stored value is only a number

```console runnable
$ psql -q -c "CREATE TABLE notes (rel regclass)" -c "INSERT INTO notes VALUES ('gadgets'), ('tickets')"

$ psql -c "COPY notes TO STDOUT"
gadgets
tickets

$ psql -c "DROP TABLE gadgets"
DROP TABLE

$ psql -tAc "SELECT CASE WHEN rel::text ~ '^[0-9]+\$' THEN 'a bare number' ELSE rel::text END FROM notes ORDER BY rel::oid"
a bare number
tickets
```

A `regclass` stored in a column records no dependency, unlike a constant in an expression. The table it names can be dropped, after which the value prints as the number it always held. A dump writes the name, and loading it looks the name up again on the new server, where the number will be different. `pg_upgrade` keeps the stored bytes instead, and since it preserves the oids of tables, types and roles but not of the other objects, a table column of any other reg type stops it from upgrading in place.

## The columns every row has

```console runnable
$ psql -tAc "SELECT attname, atttypid::regtype, attnum FROM pg_attribute WHERE attrelid = 'tickets'::regclass ORDER BY attnum"
tableoid|oid|-6
cmax|cid|-5
xmax|xid|-4
cmin|cid|-3
xmin|xid|-2
ctid|tid|-1
id|integer|1
title|text|2
```

Every table has six system columns, numbered below zero and left out of `SELECT *`. `tableoid` is the oid of the table the row is in, which tells rows apart when a query reads several tables through partitions. `xmin` and `xmax` are the transactions that created and deleted this version of the row, of type `xid`, and `cmin` and `cmax` are command numbers within a transaction, of type `cid`. `ctid` is the version's physical address, a `tid`.

```console runnable
$ psql -q -c "CREATE TABLE cells (id int, v text)" -c "INSERT INTO cells VALUES (1, 'a'), (2, 'b')"

$ psql -tAc "SELECT ctid, tableoid::regclass, id, v FROM cells ORDER BY id"
(0,1)|cells|1|a
(0,2)|cells|2|b

$ psql -q -c "UPDATE cells SET v = 'aa' WHERE id = 1"

$ psql -tAc "SELECT ctid, id, v FROM cells ORDER BY id"
(0,3)|1|aa
(0,2)|2|b
```

A `ctid` is a page number and a slot within the page. An update writes a new version of the row, here into the third slot of page 0, so the row's address changes, and a `VACUUM FULL` or any other rewrite moves every row. A ctid finds a row within one statement and is useless as an identifier to keep.

```console runnable
$ psql -tAc "SELECT pg_typeof(pg_current_xact_id()), pg_typeof(xmin), pg_typeof(cmin) FROM cells LIMIT 1"
xid8|xid|cid
```

Transaction ids in rows are 32 bits and wrap around, while functions such as `pg_current_xact_id` return the 64-bit `xid8`, which counts the wraparounds as well. What the server does to keep the 32-bit ones safe is in [[mvcc-and-vacuum]], and the catalogs these types point into are the subject of [[the-catalogs]].

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a text); INSERT INTO t VALUES ('x'), ('y'); SELECT rowid, a FROM t; SELECT type, name, rootpage FROM sqlite_schema;"
1|x
2|y
table|t|2
```

SQLite has no identifier types. Every ordinary table has a `rowid`, a 64-bit integer key, and `sqlite_schema` is its whole catalog: a row for each table, index, view and trigger, with its SQL and the page its b-tree starts on.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS oidt; CREATE TABLE oidt (a int); SELECT TABLE_NAME, ENGINE, TABLE_TYPE FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'learner' AND TABLE_NAME = 'oidt'; DROP TABLE oidt"
oidt	InnoDB	BASE TABLE
```

MySQL's catalog is read by name through `information_schema`, the standard set of views that PostgreSQL also provides, and no type turns a name into an internal number.

```quiz
id: oid-regproc-overloaded
question: Why does 'abs'::regproc fail when 'now'::regproc works?
options:
  - text: Six functions are named abs, regproc takes a bare name, and only regprocedure can say which one
    correct: true
  - Because abs is a built-in function and regproc only finds functions you create
  - Because regproc needs the schema, as in pg_catalog.abs
  - Because abs is an operator, not a function
explain: Written with its argument types, as abs(integer) cast to regprocedure, the name picks one function. The same split exists for operators, between regoper and regoperator.
```

```quiz
id: oid-default-survives-rename
question: The sequence behind a serial column is renamed. Why do inserts keep working?
options:
  - text: The default stores the sequence's oid as a regclass constant, and the oid did not change
    correct: true
  - Because the rename also rewrites the default's text
  - Because nextval searches for any sequence owned by the column
  - Because a serial column does not use a sequence after the first insert
explain: pg_get_expr prints the current name each time. A default written as nextval('name'::text) would look the name up at every call and fail after the rename.
```

```quiz
id: oid-stored-regclass
question: A column of type regclass holds gadgets, and the table gadgets is dropped. What does the value show?
options:
  - text: A bare number, because a stored regclass is only an oid and records no dependency
    correct: true
  - Null, because the referenced row was deleted
  - The name gadgets, because the name was stored beside the number
  - Nothing, because the drop is refused while the value exists
explain: Constants in stored expressions record dependencies, but values in a column do not. The number prints because no object has it any more.
```

```quiz
id: oid-ctid
question: Why is ctid a poor identifier to store for later?
options:
  - text: It is the physical address of one version of the row, and an update or a table rewrite moves the row
    correct: true
  - Because it is not unique within a table
  - Because it is hidden from SELECT *
  - Because it is a 32-bit number that wraps around
explain: In the lesson an update moved row 1 from (0,1) to (0,3). Keep a key column for identity, and use ctid only within a single statement.
```

```mistakes
- **Using an oid as a key for your own rows.** It is 32 bits from a counter the whole cluster shares; use an identity column.
- **Expecting regproc to choose among overloads.** Name the argument types with regprocedure, or use regoperator for operators.
- **Casting a name that may not exist.** The cast raises an error; to_regclass and the other to_reg functions return null.
- **Hard-coding the oid of your own table.** It differs on every server and after every restore; look it up by name.
- **Writing a regclass constant when the name should be looked up at run time.** 'name'::regclass binds once, 'name'::text binds at every call.
- **Treating a stored regclass as a reference that keeps its table.** It records no dependency, and becomes a bare number when the table is dropped.
- **Sorting reg values and expecting alphabetical order.** They compare as numbers.
- **Storing a ctid.** An update or a rewrite moves the row.
- **Joining through pg_namespace to find a table's columns.** attrelid = 'name'::regclass does the lookup, search path included.
```

## Practice

```task
id: oid-names-and-numbers
title: Names and numbers
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `numbers.txt`: one line, pipe separated, the oids of the catalogs `pg_class`, `pg_type`, `pg_proc` and `pg_namespace`.
  - `names.txt`: one line, pipe separated, 1259 as a table, 23 as a type, 11 as a schema and 1397 as a function with its argument types.
  - `missing.txt`: one line, pipe separated, whether looking up a table called `nosuch` without an error gives null, and 999999 as a table.
  - `overloaded.txt`: one line, the count of lines saying there is more than one function named `abs`, from casting the bare name to `regproc`.
folder: /home/learner/lab/more-data-types/oid-names
setup: |
  mkdir -p /home/learner/lab/more-data-types/oid-names
  rm -f /home/learner/lab/more-data-types/oid-names/*.txt
hints:
  - 'Cast a name to regclass and then to oid to see its number.'
  - 'regprocedure prints a function with its argument types; regnamespace names a schema.'
  - 'to_regclass returns null where the cast would raise an error.'
checks:
  - name: Four catalogs by number
    run: cd /home/learner/lab/more-data-types/oid-names && test -s numbers.txt && cat numbers.txt
    expect: "1259|1247|1255|2615"
  - name: Four numbers by name
    run: cd /home/learner/lab/more-data-types/oid-names && test -s names.txt && cat names.txt
    expect: "pg_class|integer|pg_catalog|abs(integer)"
  - name: Nothing found, no error
    run: cd /home/learner/lab/more-data-types/oid-names && test -s missing.txt && cat missing.txt
    expect: "t|999999"
  - name: A bare name with six functions
    run: cd /home/learner/lab/more-data-types/oid-names && test -s overloaded.txt && cat overloaded.txt
    expect: "1"
solution: |
  cd ~/lab/more-data-types/oid-names
  psql -tAc "SELECT 'pg_class'::regclass::oid, 'pg_type'::regclass::oid, 'pg_proc'::regclass::oid, 'pg_namespace'::regclass::oid" > numbers.txt
  psql -tAc "SELECT 1259::regclass, 23::regtype, 11::regnamespace, 1397::regprocedure" > names.txt
  psql -tAc "SELECT to_regclass('nosuch') IS NULL, 999999::regclass" > missing.txt
  psql -tAc "SELECT 'abs'::regproc" 2>&1 | grep -c 'more than one function' > overloaded.txt
  cat numbers.txt names.txt missing.txt overloaded.txt
```

```task
id: oid-reading-the-catalog
title: Reading the catalog
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `gadgets (id int, name varchar(40), price numeric(8,2))`.

  Write three files, as bare lines with no headers:

  - `columns.txt`: one line per user column of `gadgets` in order, pipe separated, its name, its type as `regtype` names it, and its full type with the modifier.
  - `system.txt`: the names of the system columns of `gadgets`, one per line, in the order of their column numbers.
  - `table.txt`: one line, pipe separated, the schema, the owner and the kind of `gadgets`, from `pg_class`.
folder: /home/learner/lab/more-data-types/oid-catalog
setup: |
  mkdir -p /home/learner/lab/more-data-types/oid-catalog
  rm -f /home/learner/lab/more-data-types/oid-catalog/*.txt
  psql -q -c "DROP TABLE IF EXISTS gadgets CASCADE" \
    -c "CREATE TABLE gadgets (id int, name varchar(40), price numeric(8,2))"
hints:
  - 'pg_attribute has a row per column, with attrelid the oid of its table; user columns have attnum above zero.'
  - 'format_type(atttypid, atttypmod) includes the length or precision that regtype leaves out.'
  - 'In pg_class, cast relnamespace to regnamespace and relowner to regrole.'
checks:
  - name: Three columns, with and without modifiers
    run: cd /home/learner/lab/more-data-types/oid-catalog && test -s columns.txt && cat columns.txt
    expect: |
      id|integer|integer
      name|character varying|character varying(40)
      price|numeric|numeric(8,2)
  - name: Six hidden columns
    run: cd /home/learner/lab/more-data-types/oid-catalog && test -s system.txt && cat system.txt
    expect: |
      tableoid
      cmax
      xmax
      cmin
      xmin
      ctid
  - name: Where the table lives and who owns it
    run: cd /home/learner/lab/more-data-types/oid-catalog && test -s table.txt && cat table.txt
    expect: "public|learner|r"
solution: |
  cd ~/lab/more-data-types/oid-catalog
  psql -tAc "SELECT attname, atttypid::regtype, format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'gadgets'::regclass AND attnum > 0 ORDER BY attnum" > columns.txt
  psql -tAc "SELECT attname FROM pg_attribute WHERE attrelid = 'gadgets'::regclass AND attnum < 0 ORDER BY attnum" > system.txt
  psql -tAc "SELECT relnamespace::regnamespace, relowner::regrole, relkind FROM pg_class WHERE oid = 'gadgets'::regclass" > table.txt
  cat columns.txt system.txt table.txt
```

```task
id: oid-binding-early-and-late
title: Binding early and late
goal: |
  The button below empties the working folder, drops the tables if they are there, and creates `tickets (id serial, title text)`.

  Write four files, as bare lines with no headers:

  - `renamed.txt`: after renaming the sequence `tickets_id_seq` to `ticket_numbers`, the default expression of `tickets.id` as `pg_get_expr` prints it.
  - `refused.txt`: one line, the count of lines saying something depends on the sequence, from trying to drop `ticket_numbers`.
  - `late.txt`: after creating `tickets2 (id int)` with a default of `nextval` on the name `ticket_numbers` cast to `text`, the default expression of `tickets2.id`.
  - `dropped.txt`: one line, after storing `tickets2` in a `regclass` column of a new table `notes (rel regclass)` and dropping `tickets2`, whether the stored value now prints as nothing but digits.
folder: /home/learner/lab/more-data-types/oid-binding
setup: |
  mkdir -p /home/learner/lab/more-data-types/oid-binding
  rm -f /home/learner/lab/more-data-types/oid-binding/*.txt
  psql -q -c "DROP TABLE IF EXISTS tickets, tickets2, notes CASCADE" \
    -c "DROP SEQUENCE IF EXISTS ticket_numbers, tickets_id_seq" \
    -c "CREATE TABLE tickets (id serial, title text)"
hints:
  - 'pg_attrdef holds the defaults; pg_get_expr(adbin, adrelid) prints one.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'A regular expression such as ^[0-9]+$ matches text made only of digits; inside double quotes, write the dollar as \$.'
checks:
  - name: The default follows the rename
    run: cd /home/learner/lab/more-data-types/oid-binding && test -s renamed.txt && cat renamed.txt
    expect: "nextval('ticket_numbers'::regclass)"
  - name: The default keeps the sequence
    run: cd /home/learner/lab/more-data-types/oid-binding && test -s refused.txt && cat refused.txt
    expect: "1"
  - name: A name looked up at every call
    run: cd /home/learner/lab/more-data-types/oid-binding && test -s late.txt && cat late.txt
    expect: "nextval(('ticket_numbers'::text)::regclass)"
  - name: Only a number is left
    run: cd /home/learner/lab/more-data-types/oid-binding && test -s dropped.txt && cat dropped.txt
    expect: "t"
solution: |
  cd ~/lab/more-data-types/oid-binding
  psql -c "ALTER SEQUENCE tickets_id_seq RENAME TO ticket_numbers"
  psql -tAc "SELECT pg_get_expr(adbin, adrelid) FROM pg_attrdef WHERE adrelid = 'tickets'::regclass" > renamed.txt
  psql -c "DROP SEQUENCE ticket_numbers" 2>&1 | grep -c 'depends on' > refused.txt
  psql -c "CREATE TABLE tickets2 (id int DEFAULT nextval('ticket_numbers'::text))"
  psql -tAc "SELECT pg_get_expr(adbin, adrelid) FROM pg_attrdef WHERE adrelid = 'tickets2'::regclass" > late.txt
  psql -q -c "CREATE TABLE notes (rel regclass)" -c "INSERT INTO notes VALUES ('tickets2')" -c "DROP TABLE tickets2"
  psql -tAc "SELECT rel::text ~ '^[0-9]+\$' FROM notes" > dropped.txt
  cat renamed.txt refused.txt late.txt dropped.txt
```
