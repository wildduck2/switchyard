---
id: large-objects
title: Large objects
summary: "A value of up to 4 TB kept outside its row in 2 kB pages, read and changed in place by offset, opened with a descriptor that lasts one transaction, moved in and out of files by psql or by the server under different permissions, orphaned the moment the row that knew its number is deleted, and set beside bytea, which is the better choice most of the time."
minutes: 30
objectives:
  - Say where a large object is stored, in pieces of what size, and how large it can grow
  - Create, read and change a large object with lo_from_bytea, lo_get and lo_put
  - Use the descriptor functions inside a transaction, opened in the right mode
  - Move a file in and out with psql's import and export commands, and say how the server-side lo_import and lo_export differ
  - Explain how a large object is orphaned, and remove orphans with lo_unlink, vacuumlo or the lo module's trigger
  - Say what pg_dump does with large objects, with and without a table filter
  - Choose between bytea and a large object
sources:
  - title: "PostgreSQL large objects"
    url: https://www.postgresql.org/docs/18/largeobjects.html
  - title: "PostgreSQL server-side large object functions"
    url: https://www.postgresql.org/docs/18/lo-funcs.html
  - title: "PostgreSQL large object client interfaces"
    url: https://www.postgresql.org/docs/18/lo-interfaces.html
resources:
  - title: "The lo module"
    url: https://www.postgresql.org/docs/18/lo.html
    kind: reference
    note: "The lo type and the lo_manage trigger, which unlink a large object when the row that refers to it changes or goes."
  - title: "vacuumlo"
    url: https://www.postgresql.org/docs/18/vacuumlo.html
    kind: reference
    note: "The program that removes every large object no oid or lo column refers to, with its dry run and verbose options."
---

## A value kept outside the row

```console runnable
$ psql -tAc "SELECT lo_from_bytea(500001, 'hello, large object')"
500001

$ psql -tAc "SELECT oid, lomowner::regrole, lomacl FROM pg_largeobject_metadata"
500001|learner|

$ psql -tAc "SELECT loid, pageno, length(data) FROM pg_largeobject"
500001|0|19

$ psql -tAc "SELECT lo_get(500001), convert_from(lo_get(500001), 'UTF8')"
\x68656c6c6f2c206c61726765206f626a656374|hello, large object
```

A large object is a value that lives on its own rather than in a column, known by an `oid`. `lo_from_bytea` creates one from the bytes it is given and returns its number, here the number asked for; given 0 instead, it takes the next free one. Each large object has a row in `pg_largeobject_metadata` with its owner and its access privileges, empty here, which means the owner's defaults. The bytes are in `pg_largeobject`, one row per page, keyed by the object's number and the page number. `lo_get` reads the whole object back as `bytea`, printed in hex, and `convert_from` reads those bytes as UTF-8 text.

```console runnable
$ psql -tAc "SELECT lo_from_bytea(500002, decode(repeat('ab', 5000), 'hex'))"
500002

$ psql -tAc "SELECT pageno, length(data) FROM pg_largeobject WHERE loid = 500002 ORDER BY pageno"
0|2048
1|2048
2|904
```

`decode` turns 10,000 hex digits into 5,000 bytes, each `ab`. A page holds at most 2048 bytes, a quarter of the 8 kB block, so 5,000 bytes take two full pages and 904 bytes of a third. One large object can grow to 4 TB, where a `bytea` column stops at 1 GB. Reading `pg_largeobject` directly needs a superuser, which the learner role is in this sandbox; `pg_largeobject_metadata` can be read by everyone.

```console runnable
$ psql -tAc "SELECT lo_from_bytea(500001, 'again')"
ERROR:  duplicate key value violates unique constraint "pg_largeobject_metadata_oid_index"
DETAIL:  Key (oid)=(500001) already exists.

$ psql -tAc "SELECT lo_get(999999)"
ERROR:  large object 999999 does not exist
```

A number can belong to one large object only, and reading a number with no object behind it is an error. `lo_create(0)` makes an empty one with a fresh number, for code that writes the contents afterwards.

## Reading and writing in place

```console runnable
$ psql -tAc "SELECT length(lo_get(500002)), length(lo_get(500002, 4990, 100)), encode(lo_get(500002, 0, 4), 'hex')"
5000|10|abababab

$ psql -tAc "SELECT lo_put(500001, 7, 'LARGE')"

$ psql -tAc "SELECT convert_from(lo_get(500001), 'UTF8')"
hello, LARGE object
```

`lo_get` with an offset and a length reads part of the object, counting from 0; asking for 100 bytes 10 from the end gives the 10 that are there. `lo_put` writes bytes at an offset, over whatever was there, and returns `void`, which psql prints as an empty line. Only the pages that hold those bytes are rewritten, which is what a large object offers that a `bytea` value does not.

```console runnable
$ psql -tAc "SELECT lo_from_bytea(500004, 'start')"
500004

$ psql -tAc "SELECT lo_put(500004, 10000, 'end')"

$ psql -tAc "SELECT pageno, length(data) FROM pg_largeobject WHERE loid = 500004 ORDER BY pageno"
0|5
4|1811

$ psql -tAc "SELECT length(lo_get(500004)), encode(lo_get(500004, 3, 6), 'hex'), convert_from(lo_get(500004, 10000, 3), 'UTF8')"
10003|727400000000|end
```

A write past the end makes the object longer, and the pages in between are never stored. Offset 10000 is on page 4, 1808 bytes in, so page 4 holds 1808 zero bytes and then `end`, and pages 1 to 3 do not exist. Reading the gap gives zeros: from offset 3 come `r` and `t`, the last two letters of `start`, and then four zero bytes.

## Open, read, seek, close

```console runnable
$ psql -tAc "SELECT lo_open(500001, 262144)"
0

$ psql -tAc "SELECT loread(0, 5)"
ERROR:  invalid large-object descriptor: 0
```

The older interface works like a file: open the object to get a descriptor, read and write at a current position, close it. A descriptor lasts until the end of the transaction it was opened in, and each `psql -c` runs in a transaction of its own, so descriptor 0 was already gone when the second command asked for it.

```console runnable
$ psql -tAc "BEGIN; SELECT lo_open(500001, 262144); SELECT convert_from(loread(0, 5), 'UTF8'); SELECT lo_tell64(0); SELECT lo_lseek64(0, 0, 2); SELECT lo_close(0); COMMIT"
BEGIN
0
hello
5
19
0
COMMIT
```

Inside one transaction the calls work. The second argument of `lo_open` is the mode: 262144, which is hexadecimal 40000, is the read flag, 131072 is the write flag, and 393216 is both. `loread` reads 5 bytes and moves the position to 5, which `lo_tell64` reports. `lo_lseek64` moves the position, here to 0 bytes from the end, its third argument being 0 for the start, 1 for the current position and 2 for the end, and returns where it ended up, the size. `lo_close` returns 0.

```console runnable
$ psql -tAc "BEGIN; SELECT lo_open(500001, 393216); SELECT lowrite(0, 'HELLO'); SELECT lo_truncate64(0, 12); COMMIT"
BEGIN
0
5
0
COMMIT

$ psql -tAc "SELECT convert_from(lo_get(500001), 'UTF8'), length(lo_get(500001))"
HELLO, LARGE|12

$ psql -tAc "BEGIN; SELECT lo_open(500001, 262144); SELECT lowrite(0, 'x'); COMMIT"
BEGIN
0
ERROR:  large object descriptor 0 was not opened for writing
```

`lowrite` writes at the position and returns the number of bytes written, and `lo_truncate64` cuts the object to a length. Writing needs the write flag. These are the functions libpq gives client programs under the same names, which is how an application streams a large object in pieces without holding it all in memory, as [[from-application-code]] shows.

## Listing and describing

```console runnable
$ psql -A -c "\lo_list"
Large objects
ID|Owner|Description
500001|learner|
500002|learner|
500004|learner|
(3 rows)

$ psql -c "COMMENT ON LARGE OBJECT 500002 IS 'five thousand bytes'"
COMMENT

$ psql -tAc "SELECT oid, obj_description(oid, 'pg_largeobject') FROM pg_largeobject_metadata ORDER BY oid"
500001|
500002|five thousand bytes
500004|
```

psql's `\lo_list` reads `pg_largeobject_metadata`: the number, the owner and a description, which `COMMENT ON LARGE OBJECT` sets. `\lo_list+` adds the access privileges, which `GRANT SELECT` and `GRANT UPDATE ON LARGE OBJECT` change, since each large object has an owner and privileges of its own.

## Files in and out

```console runnable
$ mkdir -p ~/lab/more-data-types/lo && cd ~/lab/more-data-types/lo

$ psql -c "\lo_export 500001 out.txt"
lo_export

$ cat out.txt; echo
HELLO, LARGE
```

psql's `\lo_export` reads a large object and writes it to a file on the machine psql runs on. The object has no newline at its end, so `echo` supplies one for the terminal.

```console runnable
$ printf 'line one\nline two\n' > notes.txt

$ psql -q -c "\lo_import notes.txt" -c "\lo_export :LASTOID copy.txt" -c "\lo_unlink :LASTOID"

$ cmp notes.txt copy.txt && echo same
same
```

`\lo_import` reads a file and stores it as a new large object. It prints the new number unless `-q` keeps it quiet, and it also puts the number in the psql variable `LASTOID`, which the next `-c` of the same run reads as `:LASTOID`. This run imports the file, exports it back under another name and deletes the object with `\lo_unlink`, and `cmp` finds the two files the same.

```console runnable
$ psql -tAc "SELECT lo_import('/home/learner/lab/more-data-types/lo/notes.txt', 500003)"
ERROR:  could not open server file "/home/learner/lab/more-data-types/lo/notes.txt": Permission denied

$ stat -c '%a %U' /home/learner
750 learner
```

There are also SQL functions called `lo_import` and `lo_export`, and they are not the same thing. They run inside the server, so they read and write files on the server's machine as the server's operating system user, `postgres`, which cannot enter a home directory with mode 750. For that reason only a superuser may call them by default.

```console runnable
$ cp notes.txt /tmp/lo-notes.txt

$ psql -tAc "SELECT lo_import('/tmp/lo-notes.txt', 500003)"
500003

$ psql -tAc "SELECT lo_export(500003, '/tmp/lo-out.txt')"
1

$ stat -c '%U %a %s' /tmp/lo-out.txt
postgres 644 18

$ psql -tAc "SELECT lo_export(500003, '/home/learner/lab/more-data-types/lo/server-out.txt')"
ERROR:  could not create server file "/home/learner/lab/more-data-types/lo/server-out.txt": Permission denied
```

From `/tmp`, which every user can read, the import works, with the number given as the second argument. The exported file belongs to `postgres`, with mode 644, and the server cannot write into the learner's folder at all. psql's commands need no such privilege, only the right to read or write the large object, and they work wherever psql is, which is usually not where the server is.

## Deleting one

```console runnable
$ psql -tAc "SELECT lo_unlink(500003)"
1

$ psql -tAc "SELECT lo_unlink(500003)"
ERROR:  large object 500003 does not exist
```

`lo_unlink` deletes a large object, its pages and its row in `pg_largeobject_metadata`, and returns 1. psql's `\lo_unlink` does the same from the client.

## A reference the database does not follow

```console runnable
$ psql -q -c "CREATE TABLE images (id int, name text, data oid)"

$ psql -c "INSERT INTO images VALUES (1, 'a.png', lo_from_bytea(500011, 'png one')), (2, 'b.png', lo_from_bytea(500012, 'png two'))"
INSERT 0 2

$ psql -c "DELETE FROM images WHERE id = 1"
DELETE 1

$ psql -tAc "SELECT oid FROM pg_largeobject_metadata m WHERE NOT EXISTS (SELECT 1 FROM images WHERE data = m.oid) ORDER BY oid"
500001
500002
500004
500011
```

The usual way to use a large object is a table with an `oid` column holding its number. To the database that column is only a number, with no foreign key behind it, so deleting the row leaves the large object where it was, and nothing refers to 500011 any more. It is an orphan, taking space until someone unlinks it. The query lists every large object no row of `images` refers to, and the three created earlier in the lesson are among them.

```console runnable
$ vacuumlo -n -v learner | tr '\r' '\n' | tail -n 1
Would remove 4 large objects from database "learner".

$ vacuumlo learner

$ psql -tAc "SELECT oid FROM pg_largeobject_metadata ORDER BY oid"
500012
```

`vacuumlo` does the same search over every column of type `oid` or `lo` in every table of a database, and unlinks what nothing refers to. `-n` only reports, and `-v` prints a line per object, each written over the last with a carriage return, which is why `tr` and `tail` are there to keep the summary. It counted the three objects that were never in any table as garbage too, and the run without `-n` removed all four: it can only be used on a database where every large object worth keeping is referred to from a column. [[the-command-line-programs]] covers it with the other programs.

## The lo module

```console runnable
$ psql -c "CREATE EXTENSION lo"
CREATE EXTENSION

$ psql -c "CREATE TRIGGER images_lo BEFORE UPDATE OR DELETE ON images FOR EACH ROW EXECUTE FUNCTION lo_manage(data)"
CREATE TRIGGER

$ psql -c "INSERT INTO images VALUES (3, 'c.png', lo_from_bytea(500013, 'png three'))"
INSERT 0 1

$ psql -c "UPDATE images SET data = lo_from_bytea(500014, 'png four') WHERE id = 3"
UPDATE 1

$ psql -tAc "SELECT oid FROM pg_largeobject_metadata ORDER BY oid"
500012
500014

$ psql -c "DELETE FROM images WHERE id = 3"
DELETE 1

$ psql -tAc "SELECT oid FROM pg_largeobject_metadata ORDER BY oid"
500012
```

The `lo` module, one of [[the-supplied-modules]], provides `lo_manage`, a trigger function that unlinks the large object a row referred to when an update changes the number or a delete removes the row: 500013 went when row 3 was pointed at 500014, and 500014 went with the row. It fires only for updates and deletes of single rows, so `TRUNCATE` and `DROP TABLE` still leave orphans, and `vacuumlo` stays useful. How triggers work is the subject of [[triggers]].

```console runnable
$ psql -tAc "SELECT typname, typtype, typbasetype::regtype FROM pg_type WHERE typname = 'lo'"
lo|d|oid
```

The module also adds a type `lo`, a domain over `oid`, so that a column can say it holds a large object; `vacuumlo` treats it like an `oid` column.

## What a dump holds

```console runnable
$ pg_dump learner | grep -E 'BLOB|lo_create|lo_open|lowrite|lo_close'
-- Name: 500012; Type: BLOB METADATA; Schema: -; Owner: learner
SELECT pg_catalog.lo_create('500012');
-- Data for Name: 500012; Type: BLOBS; Schema: -; Owner: learner
SELECT pg_catalog.lo_open('500012', 131072);
SELECT pg_catalog.lowrite(0, '\x706e672074776f');
SELECT pg_catalog.lo_close(0);
```

A dump of a whole database recreates each large object with its own number, then opens it for writing and writes its bytes, so the numbers stored in tables still find their objects after a restore.

```console runnable
$ pg_dump -t images learner | grep -A3 '^COPY'
COPY public.images (id, name, data) FROM stdin;
2	b.png	500012
\.

$ pg_dump -t images learner | grep -c 'lo_create'
0

$ pg_dump --large-objects -t images learner | grep -c 'lo_create'
1

$ pg_dump --no-large-objects learner | grep -c 'lo_create'
0
```

A dump of one table holds the number in the `data` column and not the object it names, so restoring it elsewhere gives a row pointing at nothing. `--large-objects` adds every large object of the database to such a dump, and `--no-large-objects` leaves them out of a whole one. Dumps and restores are the subject of [[backup-and-restore]].

## bytea or a large object

```console runnable
$ psql -q -c "CREATE TABLE files (id int, body bytea)" -c "INSERT INTO files VALUES (1, decode(repeat('ab', 5000), 'hex'))"

$ psql -tAc "SELECT lo_from_bytea(500021, body) FROM files"
500021

$ psql -tAc "SELECT length(body), pg_column_size(body) FROM files"
5000|69

$ psql -tAc "SELECT pageno, length(data), pg_column_size(data) FROM pg_largeobject WHERE loid = 500021 ORDER BY pageno"
0|2048|35
1|2048|35
2|904|908

$ psql -tAc "SELECT lo_get(500021) = body, substring(body FROM 4991 FOR 10) = lo_get(500021, 4990, 10) FROM files"
t|t
```

The same 5,000 bytes as a `bytea` take 69 bytes on disk, compressed as one value. In `pg_largeobject` each full page was compressed by itself, and the short last page not at all. The contents are equal, and a piece read with `substring`, which counts from 1, equals the same piece read with `lo_get`, which counts from 0.

A `bytea` column is part of its row. It is stored out of line and compressed once it is large, as [[physical-storage]] explains, deleted with the row, dumped with the table, and read and written as one value of at most 1 GB. A large object is separate: up to 4 TB, read and written in pieces, with an owner and privileges of its own, but it has to be unlinked by hand or by a trigger, is left out of a dump of one table, and needs the descriptor functions or `lo_get` and `lo_put` instead of ordinary SQL. For most files a `bytea` column is the simpler choice, or a path to a file kept outside the database; a large object is for values too big for `bytea`, or ones an application changes in pieces.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT length(zeroblob(5000)), typeof(zeroblob(5)), hex(x'414243')"
5000|blob|414243

$ sqlite3 ":memory:" "SELECT length(readfile('notes.txt')), writefile('copy2.txt', readfile('notes.txt'))"
18|18

$ cmp notes.txt copy2.txt && echo same
same
```

SQLite has no large objects. A `BLOB` value can be up to a billion bytes by default, and its C interface can read and write part of a blob in place without changing its size, which is what `zeroblob`, a blob of zeros of a given length, is for: it reserves the space to write into. `readfile` and `writefile` are functions of the `sqlite3` shell, not of SQLite itself, and work on the client's files.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS blobs; CREATE TABLE blobs (a tinyblob, b blob, c mediumblob, d longblob); SELECT COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = 'learner' AND TABLE_NAME = 'blobs' ORDER BY ORDINAL_POSITION; DROP TABLE blobs"
a	tinyblob	255
b	blob	65535
c	mediumblob	16777215
d	longblob	4294967295

$ mysql learner -N -B -e "DROP TABLE IF EXISTS tb; CREATE TABLE tb (a tinyblob); INSERT INTO tb VALUES (REPEAT('x', 300)); DROP TABLE tb"
ERROR 1406 (22001) at line 1: Data too long for column 'a' at row 1

$ mysql learner -N -B -e "SELECT @@max_allowed_packet, @@secure_file_priv"
67108864	/var/lib/mysql-files/
```

MySQL has no large objects either, but four binary types with a fixed limit each, from 255 bytes to 4 GB, and a value that does not fit is refused. A value also has to fit in `max_allowed_packet`, 64 MB here, to be sent in a statement. `LOAD_FILE` and `SELECT ... INTO DUMPFILE` are its server-side file functions, and like PostgreSQL's they act on the server's files, limited to the directory in `secure_file_priv`.

```quiz
id: lo-orphan
question: A row whose oid column holds the number of a large object is deleted. What happens to the large object?
options:
  - text: It stays, as an orphan, until lo_unlink, vacuumlo or a lo_manage trigger removes it
    correct: true
  - It is deleted with the row, like a bytea value
  - The delete is refused while the large object exists
  - It is deleted by the next VACUUM of the table
explain: An oid column is only a number to the database, so nothing ties the large object to the row. The lo module's trigger unlinks it on update and delete, though not on TRUNCATE or DROP TABLE.
```

```quiz
id: lo-descriptor
question: SELECT lo_open(500001, 262144) returns 0, and the next command, SELECT loread(0, 5), fails. Why?
options:
  - text: A descriptor lasts until the end of its transaction, and each command ran in a transaction of its own
    correct: true
  - Because 262144 opens the object for writing only
  - Because loread needs the number of the object, not a descriptor
  - Because descriptor 0 is reserved for the server
explain: Between BEGIN and COMMIT the same calls work. lo_get and lo_put need no descriptor at all.
```

```quiz
id: lo-server-side
question: The SQL function lo_import fails on a file in /home/learner with Permission denied, while psql imports the same file. Why?
options:
  - text: The SQL function opens the file inside the server, as the server's operating system user, and psql opens it as the user running psql
    correct: true
  - Because the SQL function needs a number for the new object
  - Because the SQL function can only read files in the data directory
  - Because the file is too large for one page
explain: The same reason makes the server-side lo_import and lo_export superuser-only by default. The psql commands need no privilege beyond the large object itself.
```

```quiz
id: lo-or-bytea
question: When is a large object the better choice than a bytea column?
options:
  - text: When a value can exceed 1 GB, or has to be written in pieces without rewriting all of it
    correct: true
  - Whenever a value is larger than one 8 kB page
  - When the value should be deleted along with its row
  - When the value should be dumped with its table by pg_dump -t
explain: A bytea value is compressed, deleted with its row and dumped with its table. A large object gives those up for its size and for changes in place.
```

```mistakes
- **Deleting the row and expecting the large object to go with it.** Unlink it, or install the lo module's trigger.
- **Running vacuumlo where some large objects are known only by number.** It removes every large object no oid or lo column refers to.
- **Calling loread in a command of its own after lo_open.** Descriptors close at the end of the transaction; put the calls between BEGIN and COMMIT.
- **Writing through a descriptor opened only for reading.** 262144 reads, 131072 writes, 393216 does both.
- **Using the SQL lo_import or lo_export for a file on the client.** They work on the server's files with the server's permissions; use psql's commands.
- **Dumping one table and expecting its large objects in the dump.** pg_dump -t leaves them out unless --large-objects is given.
- **Expecting TRUNCATE to fire the lo_manage trigger.** Only updates and deletes of rows do.
- **Reaching for a large object for an ordinary file.** Below 1 GB, a bytea column is simpler and goes wherever its row goes.
```

## Practice

```task
id: lo-pages-and-pieces
title: Pages and pieces
goal: |
  The button below empties the working folder and unlinks large objects 600001 and 600002 if they are there.

  Write four files, as bare lines with no headers:

  - `pages.txt`: after creating large object 600001 holding 5000 bytes, each the byte `ab`, one line per stored page, pipe separated, its page number and its length.
  - `piece.txt`: after writing the two bytes `01` and `02` at offset 4998 of 600001, one line, pipe separated, the length of the object and its last four bytes in hex.
  - `hole.txt`: after creating large object 600002 holding `start` and writing `end` at offset 10000, one line, pipe separated, the length of the object and the number of pages stored.
  - `zeros.txt`: one line, the six bytes of 600002 from offset 3, in hex.
folder: /home/learner/lab/more-data-types/lo-pages
setup: |
  mkdir -p /home/learner/lab/more-data-types/lo-pages
  rm -f /home/learner/lab/more-data-types/lo-pages/*.txt
  psql -tAc "SELECT lo_unlink(oid) FROM pg_largeobject_metadata WHERE oid IN (600001, 600002)" > /dev/null
hints:
  - 'lo_from_bytea takes the number to use and the bytes, and decode with hex turns hex digits into bytes.'
  - 'lo_put takes the number, an offset and the bytes; a bytea literal in hex starts with a backslash and an x.'
  - 'lo_get with an offset and a length reads a piece, encode with hex prints it, and pg_largeobject has a row per stored page.'
checks:
  - name: Two full pages and part of a third
    run: cd /home/learner/lab/more-data-types/lo-pages && test -s pages.txt && cat pages.txt
    expect: |
      0|2048
      1|2048
      2|904
  - name: Two bytes written in place
    run: cd /home/learner/lab/more-data-types/lo-pages && test -s piece.txt && cat piece.txt
    expect: "5000|abab0102"
  - name: A long object with two pages
    run: cd /home/learner/lab/more-data-types/lo-pages && test -s hole.txt && cat hole.txt
    expect: "10003|2"
  - name: The gap reads as zeros
    run: cd /home/learner/lab/more-data-types/lo-pages && test -s zeros.txt && cat zeros.txt
    expect: "727400000000"
solution: |
  cd ~/lab/more-data-types/lo-pages
  psql -tAc "SELECT lo_from_bytea(600001, decode(repeat('ab', 5000), 'hex'))"
  psql -tAc "SELECT pageno, length(data) FROM pg_largeobject WHERE loid = 600001 ORDER BY pageno" > pages.txt
  psql -tAc "SELECT lo_put(600001, 4998, '\x0102')"
  psql -tAc "SELECT length(lo_get(600001)), encode(lo_get(600001, 4996, 4), 'hex')" > piece.txt
  psql -tAc "SELECT lo_from_bytea(600002, 'start')"
  psql -tAc "SELECT lo_put(600002, 10000, 'end')"
  psql -tAc "SELECT length(lo_get(600002)), count(*) FROM pg_largeobject WHERE loid = 600002" > hole.txt
  psql -tAc "SELECT encode(lo_get(600002, 3, 6), 'hex')" > zeros.txt
  cat pages.txt piece.txt hole.txt zeros.txt
```

```task
id: lo-files-in-and-out
title: Files in and out
goal: |
  The button below empties the working folder, writes `report.txt` into it, unlinks any large object holding the same bytes, and creates large object 600011 holding the line `quarter three`.

  Then, in the working folder:

  - In one run of psql, import `report.txt` as a new large object, export that object to `copy.txt`, and unlink it.
  - `left.txt`: one line, the count of large objects whose bytes equal the contents of `report.txt`, the two lines `quarter one` and `quarter two`.
  - `denied.txt`: one line, the count of lines saying permission was denied, from the SQL function `lo_import` called on `report.txt` by its full path.
  - `three.txt`: large object 600011, exported with psql.
folder: /home/learner/lab/more-data-types/lo-files
setup: |
  mkdir -p /home/learner/lab/more-data-types/lo-files
  rm -f /home/learner/lab/more-data-types/lo-files/*.txt
  printf 'quarter one\nquarter two\n' > /home/learner/lab/more-data-types/lo-files/report.txt
  psql -tAc "SELECT lo_unlink(oid) FROM pg_largeobject_metadata WHERE oid = 600011 OR lo_get(oid) = convert_to(E'quarter one\nquarter two\n', 'UTF8')" > /dev/null
  psql -tAc "SELECT lo_from_bytea(600011, convert_to(E'quarter three\n', 'UTF8'))" > /dev/null
hints:
  - 'psql puts the number \lo_import created in the variable LASTOID, and a later -c of the same run can use :LASTOID.'
  - 'lo_get returns the bytes, and convert_to turns a text such as an E string into bytes to compare them with.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
checks:
  - name: The file came back unchanged
    run: cd /home/learner/lab/more-data-types/lo-files && test -s copy.txt && cmp report.txt copy.txt && echo same
    expect: "same"
  - name: Nothing left behind
    run: cd /home/learner/lab/more-data-types/lo-files && test -s left.txt && cat left.txt
    expect: "0"
  - name: The server cannot read your home
    run: cd /home/learner/lab/more-data-types/lo-files && test -s denied.txt && cat denied.txt
    expect: "1"
  - name: An object written to a file
    run: cd /home/learner/lab/more-data-types/lo-files && test -s three.txt && cat three.txt
    expect: "quarter three"
solution: |
  cd ~/lab/more-data-types/lo-files
  psql -q -c "\lo_import report.txt" -c "\lo_export :LASTOID copy.txt" -c "\lo_unlink :LASTOID"
  psql -tAc "SELECT count(*) FROM pg_largeobject_metadata WHERE lo_get(oid) = convert_to(E'quarter one\nquarter two\n', 'UTF8')" > left.txt
  psql -tAc "SELECT lo_import('/home/learner/lab/more-data-types/lo-files/report.txt')" 2>&1 | grep -c 'Permission denied' > denied.txt
  psql -c "\lo_export 600011 three.txt"
  cat left.txt denied.txt three.txt
```

```task
id: lo-orphans-and-the-trigger
title: Orphans and the trigger
goal: |
  The button below empties the working folder, drops the table if it is there, unlinks large objects 600021 to 600029, and creates `photos (id int, data oid)` with rows 1 and 2 pointing at new large objects 600021 and 600022.

  Write four files, as bare lines with no headers:

  - `orphan.txt`: after deleting the photo with id 1, the numbers between 600021 and 600029 of large objects no row of `photos` refers to, one per line.
  - `unlinked.txt`: one line, what unlinking that large object returns.
  - `trigger.txt`: after creating the `lo` extension if it is not there, a trigger running `lo_manage` on `data` before an update or a delete of each row, and pointing photo 2 at a new large object 600023 holding `three`, the numbers of large objects between 600021 and 600029, one per line.
  - `deleted.txt`: after deleting photo 2, one line, the count of large objects between 600021 and 600029.
folder: /home/learner/lab/more-data-types/lo-orphans
setup: |
  mkdir -p /home/learner/lab/more-data-types/lo-orphans
  rm -f /home/learner/lab/more-data-types/lo-orphans/*.txt
  psql -q -c "DROP TABLE IF EXISTS photos CASCADE"
  psql -tAc "SELECT lo_unlink(oid) FROM pg_largeobject_metadata WHERE oid BETWEEN 600021 AND 600029" > /dev/null
  psql -q -c "CREATE TABLE photos (id int, data oid)" \
    -c "INSERT INTO photos VALUES (1, lo_from_bytea(600021, 'one')), (2, lo_from_bytea(600022, 'two'))"
hints:
  - 'NOT EXISTS with a subquery on photos finds the numbers no row holds.'
  - 'CREATE EXTENSION IF NOT EXISTS lo does nothing when it is already there.'
  - 'The trigger takes the name of the column as its argument, as lo_manage(data).'
checks:
  - name: One object nobody refers to
    run: cd /home/learner/lab/more-data-types/lo-orphans && test -s orphan.txt && cat orphan.txt
    expect: "600021"
  - name: Unlinked by hand
    run: cd /home/learner/lab/more-data-types/lo-orphans && test -s unlinked.txt && cat unlinked.txt
    expect: "1"
  - name: The trigger unlinked the old object
    run: cd /home/learner/lab/more-data-types/lo-orphans && test -s trigger.txt && cat trigger.txt
    expect: "600023"
  - name: And the last one with its row
    run: cd /home/learner/lab/more-data-types/lo-orphans && test -s deleted.txt && cat deleted.txt
    expect: "0"
solution: |
  cd ~/lab/more-data-types/lo-orphans
  psql -c "DELETE FROM photos WHERE id = 1"
  psql -tAc "SELECT oid FROM pg_largeobject_metadata m WHERE oid BETWEEN 600021 AND 600029 AND NOT EXISTS (SELECT 1 FROM photos WHERE data = m.oid) ORDER BY oid" > orphan.txt
  psql -tAc "SELECT lo_unlink(600021)" > unlinked.txt
  psql -c "CREATE EXTENSION IF NOT EXISTS lo"
  psql -c "CREATE TRIGGER photos_lo BEFORE UPDATE OR DELETE ON photos FOR EACH ROW EXECUTE FUNCTION lo_manage(data)"
  psql -c "UPDATE photos SET data = lo_from_bytea(600023, 'three') WHERE id = 2"
  psql -tAc "SELECT oid FROM pg_largeobject_metadata WHERE oid BETWEEN 600021 AND 600029 ORDER BY oid" > trigger.txt
  psql -c "DELETE FROM photos WHERE id = 2"
  psql -tAc "SELECT count(*) FROM pg_largeobject_metadata WHERE oid BETWEEN 600021 AND 600029" > deleted.txt
  cat orphan.txt unlinked.txt trigger.txt deleted.txt
```
