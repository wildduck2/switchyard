---
id: mysql-and-innodb
title: "MySQL and InnoDB"
objective: "Create the same schema in MySQL, and read what InnoDB does differently with the primary key and the row layout."
objectives:
  - "Create the authors-and-books schema in MySQL and read back what InnoDB filled in with SHOW CREATE TABLE."
  - "Explain InnoDB's clustered primary key: the table is stored in its primary-key index, and every secondary index carries the primary key."
  - "State what a missing primary key, the row format and foreign-key enforcement do in InnoDB, and read the index layout from the catalog."
---

## InnoDB is MySQL's default engine

MySQL splits the SQL layer from the storage engine that actually keeps the data, and it ships several engines. Since version 5.5 the default has been InnoDB -- transactional, row-locking and crash-safe -- and it is the one you should use. The lab drives the course's MySQL 8.4 server through a driver `mi.py` in `/home/learner/lab/mi`; every subcommand creates its own database `mi_lab`, does its work, and drops it, so the shared server is left exactly as it was found.

```console runnable
$ python3 mi.py innodbdefault
########## innodbdefault
MySQL has several storage engines, and since 5.5 the default is InnoDB -- the
transactional, row-locking, crash-safe engine the rest of this lesson is about. The
lab drives the course MySQL 8.4 server through a driver mi.py that creates its own
database mi_lab, does its work, and drops it, so it leaves the server as it found it.
  @@default_storage_engine: InnoDB
  the engines this server offers:
    ARCHIVE              YES
    BLACKHOLE            YES
    CSV                  YES
    FEDERATED            NO
    InnoDB               DEFAULT  <- the default
    MEMORY               YES
    MRG_MYISAM           YES
    MyISAM               YES
    ndbcluster           NO
    ndbinfo              NO
    PERFORMANCE_SCHEMA   YES
InnoDB is what you get unless you ask for another; MyISAM is still present but not it.
```

InnoDB is what `create table` uses unless you write `ENGINE=` to ask for another. The old default, MyISAM, is still present -- non-transactional and table-locking -- but it is no longer the one you get, and there is rarely a reason to choose it.

## The same schema in MySQL

The authors-and-books schema from the PostgreSQL lessons ports almost verbatim; the main differences are `int unsigned ... auto_increment` where PostgreSQL wrote a serial or an identity column. After `create table`, MySQL will show you the table it actually built, with every default it filled in, via `SHOW CREATE TABLE`.

```console runnable
$ python3 mi.py sameschema
########## sameschema
Build the authors-and-books schema you know from PostgreSQL. The SQL is almost the
same, and MySQL echoes back the table it actually created with SHOW CREATE TABLE:
CREATE TABLE `authors` (
  `id` int unsigned NOT NULL AUTO_INCREMENT,
  `name` varchar(100) NOT NULL,
  `born` int DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci

CREATE TABLE `books` (
  `id` int unsigned NOT NULL AUTO_INCREMENT,
  `author_id` int unsigned NOT NULL,
  `title` varchar(200) NOT NULL,
  `published` date DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_books_author` (`author_id`),
  CONSTRAINT `fk_books_author` FOREIGN KEY (`author_id`) REFERENCES `authors` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
note what MySQL filled in: ENGINE=InnoDB, the utf8mb4 charset, and a KEY for the
foreign key, which InnoDB requires on the referencing column.
```

Read what MySQL added: `ENGINE=InnoDB`, the `utf8mb4` character set and its collation, and -- on `books` -- a `KEY` on the foreign-key column, which InnoDB requires and adds for you. The echoed definition is the source of truth for what the engine is storing.

## The clustered primary key: the table is the index

Here is the structural difference to carry in your head. PostgreSQL keeps table rows in an unordered heap and points at them from separate indexes. InnoDB keeps the rows *inside* the primary-key index, physically sorted by the key -- the table is its clustered index. You can watch it: insert rows out of key order and read them back with no `ORDER BY`.

```console runnable
$ python3 mi.py clustered
########## clustered
InnoDB stores a table's rows inside its primary-key index, in key order -- the table
IS the clustered index, not a separate heap with an index pointing into it. You can
see it: insert rows out of key order and read them back without an ORDER BY.
  inserted in the order 3, 1, 2
  select id from authors (no order by) returns: [1, 2, 3]
the rows come back 1, 2, 3 because that is the order they are physically stored in,
sorted by the primary key. A PostgreSQL heap would return them in insertion order.
```

The rows return in primary-key order, 1, 2, 3, not in the order they were inserted, because that key order is the order they are stored on disk. The same inserts in PostgreSQL's heap would come back in insertion order. A primary-key lookup in InnoDB therefore finds the whole row in one index, with nothing further to fetch.

## Every secondary index carries the primary key

A consequence falls straight out of clustering. Because a row's location is its place in the primary-key index, and that place moves as rows are inserted, a secondary index cannot store a physical row pointer. It stores the *primary-key value* instead, and a lookup through a secondary index takes two steps: find the primary key in the secondary index, then find the row in the clustered index.

```console runnable
$ python3 mi.py secondarypk
########## secondarypk
Because the row lives in the primary-key index, a secondary index cannot point at a
row by position -- there is no fixed position. Instead every secondary index stores
the primary-key value as its row reference, and a lookup by a secondary index is two
steps: find the PK in the secondary index, then find the row in the clustered index.
  the indexes on books, and the column each leads with:
    ix_books_author    author_id
    PRIMARY            id
ix_books_author stores author_id and, underneath, the PK id it resolves to. So a wide
primary key is paid for again in every secondary index: keep the PK narrow.
```

`ix_books_author` indexes `author_id`, and underneath each entry carries the `id` primary key it resolves to. The practical rule follows directly: a wide primary key is copied into every secondary index, so it is paid for many times over. Keep the primary key narrow.

## A table with no primary key still gets one

InnoDB cannot store a table unclustered -- the clustered index is how the rows are kept at all. If you declare no primary key (and have no suitable unique-not-null column it could promote), InnoDB builds a hidden clustered index of its own on an internal row id.

```console runnable
$ python3 mi.py nopk
########## nopk
If you declare no primary key, InnoDB does not leave the table unclustered: it makes a
hidden 6-byte clustered index of its own, called GEN_CLUST_INDEX, on an internal row
id you cannot see or use.
  the indexes InnoDB made for a table with no declared key:
    GEN_CLUST_INDEX      type 1 (clustered)
you get a clustered index either way; declaring the primary key just lets it be one
you chose and can query, instead of a hidden counter.
```

The hidden index is named `GEN_CLUST_INDEX`, on a 6-byte counter you cannot see, query or reference. You get a clustered index either way; declaring a primary key simply means it is one you chose and can use, instead of an invisible one. Always declare a primary key.

## Choosing the primary key

Because the primary key decides where each row physically goes and is copied into every secondary index, its shape has real cost. An `AUTO_INCREMENT` integer is the usual choice: narrow, and monotonic so every new row appends at the end of the clustered index rather than being inserted into the middle.

```console runnable
$ python3 mi.py pkchoice
########## pkchoice
The clustered index decides where a new row is physically placed, so the shape of the
primary key matters. An AUTO_INCREMENT key is narrow and monotonic: every new row
appends at the end of the index, and the value is a small integer.
  three rows inserted with no id given; AUTO_INCREMENT assigned: [1, 2, 3]
  the next value the counter will hand out: 4
a random, wide key such as a UUID string would scatter inserts across the index and
bloat every secondary index with its width -- which is why an integer key is the norm.
```

Inserting with no `id` lets the counter assign 1, 2, 3, and the next value waits at 4. A random, wide key -- a UUID stored as text, say -- would do the opposite: scatter inserts across the index, splitting pages, and bloat every secondary index with its width. A narrow, increasing integer key avoids both.

## The row format and off-page storage

InnoDB stores rows in fixed-size pages (16 KB by default), and the row format decides how a row that does not fit is handled. The default since MySQL 8.0 is `DYNAMIC`: a short row sits inline on the page, while a long variable-length column -- a big `TEXT` or `BLOB` -- is moved to overflow pages, leaving only a 20-byte pointer in the row itself.

```console runnable
$ python3 mi.py rowformat
########## rowformat
InnoDB stores rows in pages of a fixed size, and the default row format since 8.0 is
DYNAMIC: a short row sits inline, while a long variable-length column (a big TEXT or
BLOB) is moved to overflow pages with only a 20-byte pointer kept in the row.
  the row format InnoDB chose for each table:
    authors            Dynamic
    books              Dynamic
DYNAMIC keeps the common short row compact and spills only the large values off-page,
so a wide column you rarely read does not slow a scan of the rest.
```

`DYNAMIC` keeps the common, short row compact so a table scan reads many rows per page, and spills only the large values off-page where they do not slow the scan. This is InnoDB's answer to the same problem PostgreSQL solves with TOAST.

## InnoDB enforces foreign keys

A foreign key in InnoDB is enforced, not decorative. (MyISAM accepts the syntax and silently ignores it -- one more reason InnoDB is the default.) A row that references a parent that does not exist is refused.

```console runnable
$ python3 mi.py foreignkeys
########## foreignkeys
InnoDB enforces foreign keys -- MyISAM, the old default, parses and ignores them. A
row whose author_id has no matching author is refused:
  a book for the existing author 1: inserted
  a book for the missing author 999: 1452 Cannot add or update a child row: a foreign key constraint fails
the constraint needs an index on the referencing column, which is why SHOW CREATE
listed a KEY beside it; InnoDB adds one automatically if you do not.
```

The orphan insert fails with error 1452, a foreign-key constraint violation, exactly as PostgreSQL would reject it. The constraint relies on an index over the referencing column, which is why `SHOW CREATE TABLE` listed a `KEY` next to it -- InnoDB creates that index automatically when you do not.

## Reading the index layout from the catalog

You do not have to take the clustering on faith; it is visible in `information_schema.innodb_indexes`. Each index has a numeric `type` whose low bit is set when the index is clustered, with the unique bit set as well for the primary key.

```console runnable
$ python3 mi.py catalog
########## catalog
You can read the clustered-versus-secondary distinction straight from the catalog.
information_schema.innodb_indexes gives each index a type whose low bit is set when
the index is clustered; the PRIMARY also has the unique bit, a plain secondary has
neither:
  table              index              type  what it is
  books              ix_books_author    0     secondary
  books              PRIMARY            3     clustered + unique
type 3 is the primary key (clustered and unique), type 0 is the secondary index on
author_id; there is one clustered index per table and it is the table itself.
```

Type 3 is the primary key -- clustered and unique -- and type 0 is the plain secondary index on `author_id`. There is exactly one clustered index per table, and it is the table. Reading this catalog is how you confirm, for any InnoDB table, which index holds the rows and which only point into it.

## The rule

InnoDB is PostgreSQL's heap turned inside out: the primary key is not an index beside the table, it is the table.

```console runnable
$ python3 mi.py rule
########## rule
  InnoDB is MySQL's default engine: transactional, row-locking and crash-safe
  the table is stored inside its primary-key index -- the clustered index IS the table
  rows are kept in primary-key order; a no-PK table gets a hidden GEN_CLUST_INDEX
  every secondary index stores the primary key as its row pointer, so keep the PK narrow
  choose a narrow, monotonic key (AUTO_INCREMENT); the default DYNAMIC row format spills long values off-page
```

Use InnoDB (you get it by default); remember the table is stored inside its primary-key index in key order, that a table with no primary key gets a hidden `GEN_CLUST_INDEX`, and that every secondary index carries the primary key as its row pointer -- so a narrow, monotonic `AUTO_INCREMENT` key is the right default and the `DYNAMIC` row format spills long values off-page. The next lesson compares how the three engines isolate transactions and take locks, where their defaults differ more sharply than their syntax does.

```quiz
id: q-mi-default
question: "What storage engine does `create table t (...)` use on MySQL 8.4 if you do not specify one?"
options:
  - text: "InnoDB -- the transactional, row-locking, crash-safe engine, which has been MySQL's default since 5.5."
    correct: true
    explain: "InnoDB is MySQL's default engine; you only get another, like MyISAM, by writing ENGINE= explicitly."
  - text: "MyISAM, the original MySQL engine."
    why: "MyISAM was the old default but was replaced by InnoDB in 5.5; you now get it only by asking for it with ENGINE=MyISAM."
  - text: "MEMORY, because new tables are cached in RAM first."
    why: "New tables are on-disk InnoDB tables by default; MEMORY is a special engine you must request explicitly."
  - text: "It depends on the column types in the table."
    why: "The default engine does not depend on the columns; it is InnoDB unless ENGINE= names another."
```

```quiz
id: q-mi-clustered
question: "You insert rows with ids 3, 1, 2 into an InnoDB table and run `SELECT id FROM t` with no ORDER BY. What order comes back?"
options:
  - text: "1, 2, 3 -- InnoDB stores the rows inside the primary-key index in key order, so that is the physical order."
    correct: true
    explain: "The table is its clustered primary-key index, so rows are kept sorted by the key and return in key order without an ORDER BY."
  - text: "3, 1, 2 -- the insertion order, as in a PostgreSQL heap."
    why: "PostgreSQL's heap would return insertion order, but InnoDB clusters the rows by primary key, so they come back 1, 2, 3."
  - text: "An undefined order that could be anything."
    why: "It is not undefined for InnoDB: the clustered index fixes the physical order as primary-key order, here 1, 2, 3."
  - text: "Reverse key order, 3, 2, 1, because the newest row is first."
    why: "The clustered index is in ascending key order, so the result is 1, 2, 3, not reversed."
```

```quiz
id: q-mi-secondarypk
question: "What does a secondary index in InnoDB store as its reference to a row?"
options:
  - text: "The primary-key value, which a lookup then resolves to the row in the clustered index -- a two-step lookup."
    correct: true
    explain: "Because rows live in the clustered index and have no fixed position, a secondary index stores the primary key and resolves it against the clustered index."
  - text: "A direct physical pointer to the row's location on disk."
    why: "InnoDB rows have no fixed on-disk position (they move within the clustered index), so a secondary index stores the primary key instead of a physical pointer."
  - text: "A copy of the whole row, so no second lookup is needed."
    why: "A secondary index stores only its indexed columns plus the primary key, not the whole row; resolving the primary key against the clustered index is the second step."
  - text: "Nothing extra; the primary key is not involved in secondary indexes."
    why: "The primary key is central: it is the row reference every secondary index stores, which is why a wide primary key inflates every secondary index."
```

```quiz
id: q-mi-nopk
question: "You create an InnoDB table with no primary key and no unique-not-null column. What does InnoDB do?"
options:
  - text: "It builds a hidden clustered index called GEN_CLUST_INDEX on an internal 6-byte row id you cannot query."
    correct: true
    explain: "InnoDB must cluster the rows somewhere, so with no usable key it creates its own hidden GEN_CLUST_INDEX on an internal counter."
  - text: "It stores the table as an unordered heap, like PostgreSQL."
    why: "InnoDB has no heap storage; it always clusters, creating a hidden GEN_CLUST_INDEX when you declare no key."
  - text: "It refuses to create the table without a primary key."
    why: "The table is created; InnoDB silently supplies a hidden clustered index rather than refusing."
  - text: "It promotes the first column to the primary key automatically."
    why: "InnoDB does not promote an arbitrary column; it uses a suitable unique-not-null column if one exists, otherwise a hidden internal row id, not your first column."
```

```quiz
id: q-mi-pkchoice
question: "Why is a narrow, monotonic AUTO_INCREMENT integer the usual choice for an InnoDB primary key?"
options:
  - text: "It appends new rows at the end of the clustered index and is copied cheaply into every secondary index, unlike a wide or random key."
    correct: true
    explain: "A monotonic key avoids inserting into the middle of the clustered index, and a narrow key keeps every secondary index small, since each carries the primary key."
  - text: "Because InnoDB requires the primary key to be an integer."
    why: "InnoDB does not require an integer key; a narrow monotonic integer is chosen for performance, not because other types are forbidden."
  - text: "Because AUTO_INCREMENT keys are stored outside the clustered index."
    why: "The primary key IS the clustered index; it is not stored outside it. The benefit is monotonic appends and a small width in secondary indexes."
  - text: "Because a random UUID key would not be unique."
    why: "A UUID can be unique; the problem is that it is wide and random, scattering inserts and bloating secondary indexes, not a lack of uniqueness."
```

```quiz
id: q-mi-rowformat
question: "In InnoDB's default DYNAMIC row format, what happens to a very long TEXT or BLOB column?"
options:
  - text: "It is moved to overflow pages, with only a 20-byte pointer left inline in the row."
    correct: true
    explain: "DYNAMIC keeps short rows inline and spills long variable-length columns off-page, leaving a small pointer, so scans of the other columns stay fast."
  - text: "It is truncated to fit within the 16 KB page."
    why: "The value is not truncated; DYNAMIC moves it to overflow pages and keeps a pointer, so the full value is stored off-page."
  - text: "The whole row, including short columns, moves to overflow pages."
    why: "Only the long column spills off-page; the rest of the row stays inline, which is the point of DYNAMIC."
  - text: "It is rejected, because rows must fit in one page."
    why: "The row is accepted; overflow pages exist precisely so a long value need not fit in the main page."
```

```quiz
id: q-mi-foreignkeys
question: "You insert a book whose author_id has no matching row in authors, on InnoDB. What happens?"
options:
  - text: "The insert is rejected with error 1452, a foreign-key constraint violation."
    correct: true
    explain: "InnoDB enforces foreign keys, so a child row with no matching parent is refused with error 1452."
  - text: "The insert succeeds; MySQL does not enforce foreign keys."
    why: "MyISAM ignores foreign keys, but InnoDB -- the default -- enforces them, so the orphan insert is rejected."
  - text: "The author row is created automatically to satisfy the key."
    why: "InnoDB does not invent a parent row; it refuses the child insert with a constraint violation."
  - text: "It succeeds but the foreign key is marked invalid."
    why: "There is no 'invalid' state; the insert simply fails with error 1452 because the referenced author does not exist."
```

```quiz
id: q-mi-catalog
question: "In information_schema.innodb_indexes, a PRIMARY index shows type 3 and another index shows type 0. What are they?"
options:
  - text: "Type 3 is the clustered, unique primary key; type 0 is a plain secondary index."
    correct: true
    explain: "The type's low bit marks a clustered index and the next bit marks unique, so 3 is the clustered unique primary key and 0 is a plain secondary index."
  - text: "Type 3 is a secondary index and type 0 is the primary key."
    why: "It is the reverse: the primary key is clustered and unique (type 3), while the plain secondary index is type 0."
  - text: "Both are clustered indexes; a table can have several."
    why: "A table has exactly one clustered index. Type 3 is that clustered primary key; type 0 is a non-clustered secondary index."
  - text: "The numbers are row counts, not index kinds."
    why: "The type column encodes the kind of index as a bitmask, not a row count; 3 means clustered+unique and 0 means secondary."
```

```quiz
id: q-mi-types
question: "You declare a column `flag BOOLEAN` in MySQL. What type does SHOW CREATE TABLE report?"
options:
  - text: "tinyint(1) -- MySQL has no real boolean type; BOOLEAN is an alias for TINYINT(1), stored as 0 or 1."
    correct: true
    explain: "MySQL maps BOOLEAN to TINYINT(1); the column is an integer, which a port from PostgreSQL's real boolean must account for."
  - text: "boolean, stored as a true/false bit."
    why: "MySQL does not keep a boolean type; BOOLEAN becomes TINYINT(1) and stores 0 or 1, as SHOW CREATE TABLE reveals."
  - text: "bit(1), MySQL's dedicated boolean type."
    why: "BOOLEAN is an alias for TINYINT(1), not BIT(1); SHOW CREATE TABLE shows tinyint(1)."
  - text: "enum('true','false'), an enumerated type."
    why: "BOOLEAN is not an enum; it is TINYINT(1), an integer storing 0 or 1."
```

## Practical tasks

```task
id: mi-t1
title: "InnoDB and the same schema"
folder: /home/learner/lab/mi-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mi-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/mi.py $W/mi.py
  echo "setup done"
goal: |
  A folder with `mi.py` is ready; each subcommand builds its own `mi_lab` database and drops it. Record the default engine, the ported schema, the row format and a type difference.
  engine.txt: InnoDB as the default storage engine, and the engines the server offers.
  schema.txt: the authors-and-books schema and what SHOW CREATE TABLE filled in.
  rowformat.txt: the DYNAMIC row format InnoDB chose for the tables.
  types.txt: a boolean column stored as tinyint(1).
hints:
  - 'The subcommands are innodbdefault, sameschema, rowformat and types, one per file.'
  - 'InnoDB has been the default engine since MySQL 5.5.'
  - 'SHOW CREATE TABLE shows ENGINE=InnoDB, the utf8mb4 charset, and the KEY InnoDB adds for a foreign key.'
  - 'MySQL has no real boolean type: BOOLEAN is an alias for TINYINT(1).'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mi-t1
  W=/home/learner/lab/mi-t1
  echo "=== InnoDB is the default engine" > $W/engine.txt
  python3 mi.py innodbdefault >> $W/engine.txt
  echo "=== the same schema and what InnoDB filled in" > $W/schema.txt
  python3 mi.py sameschema >> $W/schema.txt
  echo "=== the DYNAMIC row format" > $W/rowformat.txt
  python3 mi.py rowformat >> $W/rowformat.txt
  echo "=== boolean is stored as tinyint(1)" > $W/types.txt
  python3 mi.py types >> $W/types.txt
  cd $W
  for F in engine.txt schema.txt rowformat.txt types.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' engine.txt schema.txt rowformat.txt types.txt
  ls -1 engine.txt schema.txt rowformat.txt types.txt
checks:
  - name: "InnoDB is the default engine"
    run: cd /home/learner/lab/mi-t1 && test -s engine.txt && cat engine.txt
    expect: |
      === InnoDB is the default engine
      ########## innodbdefault
      MySQL has several storage engines, and since 5.5 the default is InnoDB -- the
      transactional, row-locking, crash-safe engine the rest of this lesson is about. The
      lab drives the course MySQL 8.4 server through a driver mi.py that creates its own
      database mi_lab, does its work, and drops it, so it leaves the server as it found it.
        @@default_storage_engine: InnoDB
        the engines this server offers:
          ARCHIVE              YES
          BLACKHOLE            YES
          CSV                  YES
          FEDERATED            NO
          InnoDB               DEFAULT  <- the default
          MEMORY               YES
          MRG_MYISAM           YES
          MyISAM               YES
          ndbcluster           NO
          ndbinfo              NO
          PERFORMANCE_SCHEMA   YES
      InnoDB is what you get unless you ask for another; MyISAM is still present but not it.
  - name: "the same schema and what InnoDB filled in"
    run: cd /home/learner/lab/mi-t1 && test -s schema.txt && cat schema.txt
    expect: |
      === the same schema and what InnoDB filled in
      ########## sameschema
      Build the authors-and-books schema you know from PostgreSQL. The SQL is almost the
      same, and MySQL echoes back the table it actually created with SHOW CREATE TABLE:
      CREATE TABLE `authors` (
        `id` int unsigned NOT NULL AUTO_INCREMENT,
        `name` varchar(100) NOT NULL,
        `born` int DEFAULT NULL,
        PRIMARY KEY (`id`)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
      
      CREATE TABLE `books` (
        `id` int unsigned NOT NULL AUTO_INCREMENT,
        `author_id` int unsigned NOT NULL,
        `title` varchar(200) NOT NULL,
        `published` date DEFAULT NULL,
        PRIMARY KEY (`id`),
        KEY `ix_books_author` (`author_id`),
        CONSTRAINT `fk_books_author` FOREIGN KEY (`author_id`) REFERENCES `authors` (`id`)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
      note what MySQL filled in: ENGINE=InnoDB, the utf8mb4 charset, and a KEY for the
      foreign key, which InnoDB requires on the referencing column.
  - name: "the DYNAMIC row format"
    run: cd /home/learner/lab/mi-t1 && test -s rowformat.txt && cat rowformat.txt
    expect: |
      === the DYNAMIC row format
      ########## rowformat
      InnoDB stores rows in pages of a fixed size, and the default row format since 8.0 is
      DYNAMIC: a short row sits inline, while a long variable-length column (a big TEXT or
      BLOB) is moved to overflow pages with only a 20-byte pointer kept in the row.
        the row format InnoDB chose for each table:
          authors            Dynamic
          books              Dynamic
      DYNAMIC keeps the common short row compact and spills only the large values off-page,
      so a wide column you rarely read does not slow a scan of the rest.
  - name: "boolean is stored as tinyint(1)"
    run: cd /home/learner/lab/mi-t1 && test -s types.txt && cat types.txt
    expect: |
      === boolean is stored as tinyint(1)
      ########## types
      MySQL has no real boolean type: BOOLEAN is an alias for TINYINT(1), stored as 0 or 1.
      SHOW CREATE TABLE shows the type the engine actually used:
      CREATE TABLE `flags` (
        `ok` tinyint(1) DEFAULT NULL,
        `n` int DEFAULT NULL
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
      so a column you wrote as boolean is an integer; this is one of the differences a port
      from PostgreSQL has to account for, which the portable-SQL lesson takes up in full.
```

```task
id: mi-t2
title: "The clustered primary key"
folder: /home/learner/lab/mi-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mi-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/mi.py $W/mi.py
  echo "setup done"
goal: |
  The same driver is ready here. Record the clustered storage order, the secondary index carrying the primary key, the hidden index when there is no key, and the AUTO_INCREMENT key.
  clustered.txt: rows inserted 3, 1, 2 returning in primary-key order.
  secondary.txt: the indexes on books and the primary key each secondary index carries.
  nopk.txt: the hidden GEN_CLUST_INDEX on a table with no declared key.
  pkchoice.txt: AUTO_INCREMENT assigning 1, 2, 3 and the next counter value.
hints:
  - 'The subcommands are clustered, secondarypk, nopk and pkchoice, one per file.'
  - 'InnoDB stores a table inside its primary-key index, so rows return in key order with no ORDER BY.'
  - 'Every secondary index stores the primary key as its row reference, so a narrow primary key keeps them small.'
  - 'A table with no primary key gets a hidden clustered index named GEN_CLUST_INDEX.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mi-t2
  W=/home/learner/lab/mi-t2
  echo "=== the table is stored in primary-key order" > $W/clustered.txt
  python3 mi.py clustered >> $W/clustered.txt
  echo "=== a secondary index carries the primary key" > $W/secondary.txt
  python3 mi.py secondarypk >> $W/secondary.txt
  echo "=== no primary key means a hidden GEN_CLUST_INDEX" > $W/nopk.txt
  python3 mi.py nopk >> $W/nopk.txt
  echo "=== a narrow, monotonic AUTO_INCREMENT key" > $W/pkchoice.txt
  python3 mi.py pkchoice >> $W/pkchoice.txt
  cd $W
  for F in clustered.txt secondary.txt nopk.txt pkchoice.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' clustered.txt secondary.txt nopk.txt pkchoice.txt
  ls -1 clustered.txt secondary.txt nopk.txt pkchoice.txt
checks:
  - name: "the table is stored in primary-key order"
    run: cd /home/learner/lab/mi-t2 && test -s clustered.txt && cat clustered.txt
    expect: |
      === the table is stored in primary-key order
      ########## clustered
      InnoDB stores a table's rows inside its primary-key index, in key order -- the table
      IS the clustered index, not a separate heap with an index pointing into it. You can
      see it: insert rows out of key order and read them back without an ORDER BY.
        inserted in the order 3, 1, 2
        select id from authors (no order by) returns: [1, 2, 3]
      the rows come back 1, 2, 3 because that is the order they are physically stored in,
      sorted by the primary key. A PostgreSQL heap would return them in insertion order.
  - name: "a secondary index carries the primary key"
    run: cd /home/learner/lab/mi-t2 && test -s secondary.txt && cat secondary.txt
    expect: |
      === a secondary index carries the primary key
      ########## secondarypk
      Because the row lives in the primary-key index, a secondary index cannot point at a
      row by position -- there is no fixed position. Instead every secondary index stores
      the primary-key value as its row reference, and a lookup by a secondary index is two
      steps: find the PK in the secondary index, then find the row in the clustered index.
        the indexes on books, and the column each leads with:
          ix_books_author    author_id
          PRIMARY            id
      ix_books_author stores author_id and, underneath, the PK id it resolves to. So a wide
      primary key is paid for again in every secondary index: keep the PK narrow.
  - name: "no primary key means a hidden GEN_CLUST_INDEX"
    run: cd /home/learner/lab/mi-t2 && test -s nopk.txt && cat nopk.txt
    expect: |
      === no primary key means a hidden GEN_CLUST_INDEX
      ########## nopk
      If you declare no primary key, InnoDB does not leave the table unclustered: it makes a
      hidden 6-byte clustered index of its own, called GEN_CLUST_INDEX, on an internal row
      id you cannot see or use.
        the indexes InnoDB made for a table with no declared key:
          GEN_CLUST_INDEX      type 1 (clustered)
      you get a clustered index either way; declaring the primary key just lets it be one
      you chose and can query, instead of a hidden counter.
  - name: "a narrow, monotonic AUTO_INCREMENT key"
    run: cd /home/learner/lab/mi-t2 && test -s pkchoice.txt && cat pkchoice.txt
    expect: |
      === a narrow, monotonic AUTO_INCREMENT key
      ########## pkchoice
      The clustered index decides where a new row is physically placed, so the shape of the
      primary key matters. An AUTO_INCREMENT key is narrow and monotonic: every new row
      appends at the end of the index, and the value is a small integer.
        three rows inserted with no id given; AUTO_INCREMENT assigned: [1, 2, 3]
        the next value the counter will hand out: 4
      a random, wide key such as a UUID string would scatter inserts across the index and
      bloat every secondary index with its width -- which is why an integer key is the norm.
```

```task
id: mi-t3
title: "Foreign keys, the catalog and the rule"
folder: /home/learner/lab/mi-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mi-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/mi.py $W/mi.py
  echo "setup done"
goal: |
  The driver is ready here too. Record foreign-key enforcement, the index layout from the catalog, the transactional engine, and the rule.
  foreignkeys.txt: an orphan child row refused with error 1452.
  catalog.txt: the clustered and secondary index types from innodb_indexes.
  txnengine.txt: a rolled-back transaction leaving no row.
  rule.txt: the rule for MySQL and InnoDB.
hints:
  - 'The subcommands are foreignkeys, catalog, txnengine and rule, one per file.'
  - 'InnoDB enforces foreign keys; an orphan child row is refused with error 1452.'
  - 'In innodb_indexes the type''s low bit marks a clustered index: 3 is the clustered unique primary key, 0 a secondary index.'
  - 'InnoDB is transactional, so a change inside a transaction can be rolled back.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mi-t3
  W=/home/learner/lab/mi-t3
  echo "=== InnoDB enforces foreign keys" > $W/foreignkeys.txt
  python3 mi.py foreignkeys >> $W/foreignkeys.txt
  echo "=== the index layout from the catalog" > $W/catalog.txt
  python3 mi.py catalog >> $W/catalog.txt
  echo "=== InnoDB is transactional" > $W/txnengine.txt
  python3 mi.py txnengine >> $W/txnengine.txt
  echo "=== the rule for MySQL and InnoDB" > $W/rule.txt
  python3 mi.py rule >> $W/rule.txt
  cd $W
  for F in foreignkeys.txt catalog.txt txnengine.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' foreignkeys.txt catalog.txt txnengine.txt rule.txt
  ls -1 foreignkeys.txt catalog.txt txnengine.txt rule.txt
checks:
  - name: "InnoDB enforces foreign keys"
    run: cd /home/learner/lab/mi-t3 && test -s foreignkeys.txt && cat foreignkeys.txt
    expect: |
      === InnoDB enforces foreign keys
      ########## foreignkeys
      InnoDB enforces foreign keys -- MyISAM, the old default, parses and ignores them. A
      row whose author_id has no matching author is refused:
        a book for the existing author 1: inserted
        a book for the missing author 999: 1452 Cannot add or update a child row: a foreign key constraint fails
      the constraint needs an index on the referencing column, which is why SHOW CREATE
      listed a KEY beside it; InnoDB adds one automatically if you do not.
  - name: "the index layout from the catalog"
    run: cd /home/learner/lab/mi-t3 && test -s catalog.txt && cat catalog.txt
    expect: |
      === the index layout from the catalog
      ########## catalog
      You can read the clustered-versus-secondary distinction straight from the catalog.
      information_schema.innodb_indexes gives each index a type whose low bit is set when
      the index is clustered; the PRIMARY also has the unique bit, a plain secondary has
      neither:
        table              index              type  what it is
        books              ix_books_author    0     secondary
        books              PRIMARY            3     clustered + unique
      type 3 is the primary key (clustered and unique), type 0 is the secondary index on
      author_id; there is one clustered index per table and it is the table itself.
  - name: "InnoDB is transactional"
    run: cd /home/learner/lab/mi-t3 && test -s txnengine.txt && cat txnengine.txt
    expect: |
      === InnoDB is transactional
      ########## txnengine
      InnoDB is transactional: a change inside a transaction can be rolled back, and a crash
      recovers to the last commit. This is the core reason it replaced MyISAM as the default.
        inside the transaction the row is visible: True
        after rollback the row is gone: True
      the same statements on a MyISAM table would not roll back -- MyISAM has no transactions.
  - name: "the rule for MySQL and InnoDB"
    run: cd /home/learner/lab/mi-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for MySQL and InnoDB
      ########## rule
        InnoDB is MySQL's default engine: transactional, row-locking and crash-safe
        the table is stored inside its primary-key index -- the clustered index IS the table
        rows are kept in primary-key order; a no-PK table gets a hidden GEN_CLUST_INDEX
        every secondary index stores the primary key as its row pointer, so keep the PK narrow
        choose a narrow, monotonic key (AUTO_INCREMENT); the default DYNAMIC row format spills long values off-page
```
