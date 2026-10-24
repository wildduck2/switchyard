---
id: text-varchar-and-char
title: Text, varchar and char
summary: "Why text and varchar(n) are the same type with a constraint bolted on, what char(n) pads and then quietly unpads, how a long value leaves the row altogether, and the one measurement that settles which of the three to declare."
minutes: 35
objectives:
  - Name the three character types and the spellings that reach each one
  - Measure what a value costs in memory and what it costs on disk
  - Predict the padding, the length and the comparison of a char(n) value
  - Choose between a declared length and a check constraint
  - Explain where a value larger than a page goes, and what it costs to read
  - Separate the byte count of a string from its character count
sources:
  - title: "PostgreSQL character types"
    url: https://www.postgresql.org/docs/18/datatype-character.html
  - title: "PostgreSQL TOAST"
    url: https://www.postgresql.org/docs/18/storage-toast.html
  - title: "PostgreSQL string functions"
    url: https://www.postgresql.org/docs/18/functions-string.html
resources:
  - title: "PostgreSQL wiki, Don't Do This: char(n)"
    url: https://wiki.postgresql.org/wiki/Don%27t_Do_This#Don.27t_use_char.28n.29
    kind: reference
    note: "The project's own short argument against char(n), with the padding and comparison surprises this lesson demonstrates."
  - title: "Depesz, varchar(n) versus text"
    url: https://www.depesz.com/2010/03/02/charx-vs-varcharx-vs-varchar-vs-text/
    kind: article
    note: "The measurement that settled the question, repeated over the years. Numbers are from an older version, and the conclusion has not changed."
---

## Three types and six spellings

```console runnable
$ psql -tAc "SELECT pg_typeof('a'::text), pg_typeof('a'::varchar), pg_typeof('a'::character varying(3)), pg_typeof('a'::char(3)), pg_typeof('a'::bpchar), pg_typeof('a'::name)"
text|character varying|character varying|character|character|name
```

`varchar` is short for `character varying`, and `char` is short for `character`, whose internal name `bpchar` stands for blank-padded character and tells you what it does. `name` is a fourth type, which the catalogs use for identifiers:

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('text','varchar','bpchar','char','name') ORDER BY typname"
bpchar|-1
char|1
name|64
text|-1
varchar|-1
```

Three of them are variable length, `name` is a fixed 64 bytes, and `char` with no `n` is a one-byte internal type that is not the `char(n)` you declare. Writing `char` in a table means `char(1)`; writing `"char"` with the quotes means that one-byte type, which exists for the catalogs and not for you.

## What a string costs

```console runnable
$ psql -tAc "SELECT pg_column_size('abc'::text), pg_column_size('abc'::varchar), pg_column_size('abc'::varchar(10)), pg_column_size('abc'::char(10)), pg_column_size(''::text)"
7|7|7|14|4
```

Four bytes of header plus the characters. The first three are the same because they are the same value in the same representation; `char(10)` is eleven characters' worth because it has been padded out to ten. On disk it is cheaper:

```console runnable
$ psql -q -c "CREATE TABLE disk (a text, b char(10), c varchar(3))" -c "INSERT INTO disk VALUES ('abc','abc','abc')"
```

```console runnable
$ psql -tAc "SELECT pg_column_size(a), pg_column_size(b), pg_column_size(c), pg_column_size(row(a,b,c)) FROM disk"
4|11|4|43
```

Four bytes for three characters, because a stored value shorter than 127 bytes gets a one-byte header rather than a four-byte one. The `char(10)` column still carries its seven spaces, and it will carry them in every row for ever. That is the only difference in storage between the three types, and it is the one that goes the wrong way for `char(n)`.

## What char(n) pads, and then unpads

```console runnable
$ psql -tAc "SELECT length('abc'::char(10)), octet_length('abc'::char(10)), length('abc   '::text), 'abc'::char(10) = 'abc   '::char(10), 'abc'::text = 'abc   '::text"
3|10|6|t|f
```

Four surprises in one row. `length` says three, because it strips the trailing blanks; `octet_length` says ten, because they are there. Two `char(10)` values that differ only in trailing blanks are equal, which is what the standard requires of a blank-padded type; two `text` values that differ the same way are not. So a column holding `'abc'` and a column holding `'abc   '` compare equal in one type and not in the other, and which one you get depends on a declaration somewhere else.

It gets worse when the value leaves the type:

```console runnable
$ psql -tAc "SELECT '[' || 'abc'::char(10) || ']', length('abc'::char(10) || 'x')"
[abc]|4
```

Concatenation is a `text` operation, so the `char(10)` is converted first, and the conversion drops the padding that the type just insisted on adding. The value is ten characters in the column, three characters when you read it with `length`, and three characters again as soon as it touches any other string. Nothing about that is useful, and it is why `char(n)` is on the project's own list of things not to use. It is not faster than `text`, and it is not smaller.

```console runnable
$ psql -tAc "SELECT 'abc  '::char(5) = 'abc'::varchar, 'abc  '::varchar = 'abc'::varchar, pg_typeof('a'::char(3) || 'b')"
t|f|text
```

The first two comparisons are the same two strings, and they disagree, because the first one is resolved as a blank-padded comparison and the second is not.

## What varchar(n) enforces

```console runnable
$ psql -c "INSERT INTO disk (c) VALUES ('abcd')"
ERROR:  value too long for type character varying(3)
```

The length is a constraint, checked on the way in, with no position and no hint. An explicit cast is a different matter:

```console runnable
$ psql -tAc "SELECT 'abcd'::varchar(3), 'abcd'::char(3), length('abcd'::varchar(3))"
abc|abc|3
```

A cast to a length truncates silently, in both types. That is the standard's rule, and it means `value::varchar(3)` is a way to lose data that looks like a safety measure. The length lives in the catalog beside the type, as the length plus four:

```console runnable
$ psql -tAc "SELECT attname, atttypid::regtype::text, atttypmod FROM pg_attribute WHERE attrelid = 'disk'::regclass AND attnum > 0 ORDER BY attnum"
a|text|-1
b|character|14
c|character varying|7
```

A `atttypmod` of -1 means no length was declared. Ten and four is fourteen, three and four is seven, and the four bytes are the header length the value will need.

## text and varchar are the same type

```console runnable
$ psql -q -c "CREATE TABLE tv (t text, v varchar(50))" -c "INSERT INTO tv SELECT 'name' || g, 'name' || g FROM generate_series(1,50000) g" -c "CREATE INDEX tv_t ON tv (t)" -c "CREATE INDEX tv_v ON tv (v)" -c "ANALYZE tv"
```

Fifty thousand identical strings in two columns, each indexed. The plans are the same statement twice:

```console runnable
$ psql -c "EXPLAIN SELECT t FROM tv WHERE t = 'name42'"
                             QUERY PLAN                             
--------------------------------------------------------------------
 Index Only Scan using tv_t on tv  (cost=0.29..8.31 rows=1 width=9)
   Index Cond: (t = 'name42'::text)
(2 rows)
```

```console runnable
$ psql -c "EXPLAIN SELECT v FROM tv WHERE v = 'name42'"
                             QUERY PLAN                             
--------------------------------------------------------------------
 Index Only Scan using tv_v on tv  (cost=0.29..8.31 rows=1 width=9)
   Index Cond: (v = 'name42'::text)
(2 rows)
```

Same node, same cost to the hundredth, same estimated width, and the same `::text` in the index condition, because the comparison is the `text` comparison in both. The indexes are the same size too:

```console runnable
$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('tv_t')), pg_size_pretty(pg_relation_size('tv_v'))"
1544 kB|1544 kB
```

So the choice between `text` and `varchar(n)` is not a performance choice. It is a question of whether you want a length limit, and of what happens when the limit turns out to be wrong. A `varchar(n)` whose `n` is too small is an `ALTER TABLE` that takes a lock; the same limit written as a check constraint can be added and dropped with `NOT VALID` and a later `VALIDATE`, which [[constraints]] shows, and it can say something about why. The house style for the rest of this course is `text`, with a check constraint where a limit is a real rule and nothing where it is a guess.

## Where a long value goes

```console runnable
$ psql -q -c "CREATE TABLE big (id int, t text)" -c "INSERT INTO big SELECT g, repeat('x', 50000) FROM generate_series(1,20) g"
```

Fifty thousand characters is six times a page, so the value cannot live in the row:

```console runnable
$ psql -tAc "SELECT pg_column_size(t), length(t) FROM big LIMIT 1"
585|50000
```

```console runnable
$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('big')), pg_size_pretty(pg_total_relation_size('big')), (SELECT reltoastrelid <> 0 FROM pg_class WHERE relname = 'big')"
16 kB|48 kB|t
```

This is TOAST, the oversize attribute storage technique, and it runs on every variable length type without being asked. A value too big for the page is compressed, and if it is still too big it is cut into chunks and written to a side table, leaving a pointer in the row. Here fifty thousand repeated characters compress to 585 bytes, which fits, so the row keeps it; the main table is 16 kB and the total is 48 kB because the side table was created either way. Three things follow. A query that does not select the column never reads it, so a wide text column is nearly free to ignore. A query that does select it pays a decompression, and possibly a second read. And `pg_column_size` on a stored value tells you what it costs after compression, which is why it said 585 for a 50000-character string.

## Bytes are not characters

```console runnable
$ psql -tAc "SELECT char_length('héllo'), octet_length('héllo'), length('héllo'), pg_column_size('héllo'::text)"
5|6|5|10
```

Five characters, six bytes, because the e with an acute accent takes two of them in UTF-8. `length` and `char_length` count characters; `octet_length` counts bytes. A `varchar(5)` holds five characters and up to twenty bytes, and the limit is on the characters. When a length limit exists because a downstream system has a fixed-width field, it is the bytes that matter, and `octet_length` in a check constraint is the way to say so.

## The catalog types

```console runnable
$ psql -tAc "SELECT pg_column_size('abc'::name), length('abc'::name), pg_column_size('abc'::\"char\")"
64|3|1
```

`name` is 64 bytes whatever is in it, which is where the 63-character limit on identifiers comes from. The quoted `"char"` is a single byte, which is how the catalogs store the one-letter codes this course keeps reading out of them, like the `a` and `d` of `attidentity`. Neither is for application data.

The limit on the three real types is one gigabyte per value, which is the limit on any variable length value in Postgres and not a property of text. A string that approaches it is a file, and belongs in a file.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a varchar(3), b char(3)); INSERT INTO t VALUES ('abcdefgh','x'); SELECT a, length(a), typeof(a), '[' || b || ']' FROM t;"
abcdefgh|8|text|[x]
```

SQLite accepts the declarations and enforces nothing: `varchar(3)` took eight characters, `char(3)` padded nothing, and the storage class is `text` in both. The length in a SQLite schema is documentation.

MySQL enforces both, and pads like the standard:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS ms; CREATE TABLE ms (a varchar(3), b char(5)); INSERT INTO ms VALUES ('ab','ab'); SELECT CONCAT('[',a,']'), CONCAT('[',b,']'), LENGTH(b), CHAR_LENGTH(b) FROM ms"
[ab]	[ab]	2	2
```

The `char(5)` was stored padded and came back stripped, so the padding is invisible from SQL, which is a different answer from Postgres's and no more useful. Over the limit is an error:

```console runnable
$ mysql learner -N -B -e "INSERT INTO ms VALUES ('abcd','x')"
ERROR 1406 (22001) at line 1: Data too long for column 'a' at row 1
```

Whether trailing blanks matter in a comparison is a property of the collation there rather than of the type:

```console runnable
$ mysql learner -N -B -e "SELECT @@collation_connection, 'abc' = 'abc  ', BINARY 'abc' = BINARY 'abc  '"
latin1_swedish_ci	1	0
```

```console runnable
$ mysql learner -N -B -e "SELECT collation_name, pad_attribute FROM information_schema.collations WHERE collation_name IN ('latin1_swedish_ci','utf8mb4_0900_ai_ci') ORDER BY collation_name"
latin1_swedish_ci	PAD SPACE
utf8mb4_0900_ai_ci	NO PAD
```

This client's connection is using a PAD SPACE collation, so the two strings compare equal; the server's own default, `utf8mb4_0900_ai_ci`, is NO PAD and would answer 0. The same query, the same data, two answers, decided by a session setting. [[filtering-in-depth]] has the Postgres side of that story, where the padding rule belongs to the type and the case rule to the collation.

```quiz
id: text-which-type
question: Which character type should a new column have, absent a reason?
options:
  - text: text, with a check constraint if a length limit is a real rule
    correct: true
  - varchar(255), because it is the conventional default
  - char(n), because a fixed width is faster to scan
  - varchar(n) with n generous, because a limit can always be raised cheaply
explain: text and varchar(n) are the same type with the same plans, the same index sizes and the same storage. A check constraint can be added and validated without a long lock, and it can explain itself.
```

```quiz
id: text-char-padding
question: "A char(10) column holds `abc`. What does length() of it return, and what does concatenating it with another string produce?"
options:
  - text: 3, and a string with no padding, because the conversion to text drops the trailing blanks
    correct: true
  - 10, and a string with seven spaces in the middle
  - 3, and a string with seven spaces in the middle
  - 10, and a string with no padding
explain: The column stores ten octets, length strips the blanks, and the conversion to text strips them too. The padding costs storage in every row and is visible only through octet_length.
```

```quiz
id: text-cast-truncates
question: "What is the difference between inserting `abcd` into a varchar(3) column and writing `'abcd'::varchar(3)`?"
options:
  - text: The insert raises value too long for type character varying(3), and the cast silently truncates to abc
    correct: true
  - Both raise the same error
  - Both truncate silently
  - The insert truncates and the cast raises
explain: That asymmetry is in the standard. It makes an explicit cast to a length a way to lose data that reads like a safety check.
```

```quiz
id: text-toast
question: Why did pg_column_size report 585 for a stored 50000-character string?
options:
  - text: Because TOAST compressed the value, and pg_column_size reports what is stored rather than the length of the string
    correct: true
  - Because the column was truncated to 585 characters
  - Because pg_column_size counts only the first page of a long value
  - Because the value was moved to a side table and only the pointer was measured
explain: A value too large for the page is compressed first, and only moved to the side table if it is still too large. length() still answers 50000.
```

```mistakes
- **Reaching for varchar(255).** The number is a MySQL index-length habit from another decade. Here it buys nothing over text.
- **Using char(n) for a fixed-width code.** It pads on disk, strips on read, compares blind to trailing blanks, and loses the padding on any string operation.
- **Casting to a length to enforce it.** A cast truncates; only an assignment raises.
- **Assuming a length limit is free to change.** ALTER TABLE on a varchar(n) takes a lock on the table; a check constraint can be added NOT VALID and validated afterwards.
- **Counting bytes with length().** That is octet_length. length and char_length count characters, and a multibyte string has more of the former than the latter.
- **Expecting a long text column to slow down every query.** A column not named in the select list is never read out of the side table.
- **Trusting a length in a SQLite schema.** It is not enforced at all.
```

## Practice

```task
id: text-the-padding-and-the-strip
title: What char(n) adds and then takes away
goal: |
  The button below empties the working folder and drops any table called `codes`.

  - Create `codes (t text, v varchar(10), c char(10))` and insert one row in which all three columns hold the three characters `abc`.
  - `sizes.txt`: one line, pipe separated, the stored size in bytes of each of the three columns, in that order.
  - `lengths.txt`: one line, pipe separated, for the `char(10)` column only: its `length`, its `octet_length`, and the result of surrounding it with square brackets by concatenation.
  - `compare.txt`: one line, pipe separated, whether the `char(10)` column equals the string `abc` followed by seven spaces, and whether the `text` column does.
folder: /home/learner/lab/data-types/padding
setup: |
  mkdir -p /home/learner/lab/data-types/padding
  rm -f /home/learner/lab/data-types/padding/*.txt
  psql -q -c "DROP TABLE IF EXISTS codes CASCADE"
hints:
  - 'pg_column_size on a column read from a table reports what is stored, where a short value takes a one-byte header.'
  - 'Concatenation converts its arguments to text first, and that conversion is where the padding goes.'
  - 'A blank-padded comparison ignores trailing blanks; a text comparison does not.'
checks:
  - name: The padded column costs seven more bytes than the other two
    run: cd /home/learner/lab/data-types/padding && test -s sizes.txt && cat sizes.txt
    expect: "4|4|11"
  - name: The length strips what the octet length counts, and the concatenation strips it too
    run: cd /home/learner/lab/data-types/padding && test -s lengths.txt && cat lengths.txt
    expect: "3|10|[abc]"
  - name: The two types disagree about trailing blanks
    run: cd /home/learner/lab/data-types/padding && test -s compare.txt && cat compare.txt
    expect: "t|f"
solution: |
  cd ~/lab/data-types/padding
  psql -q -c "CREATE TABLE codes (t text, v varchar(10), c char(10))" \
    -c "INSERT INTO codes VALUES ('abc','abc','abc')"
  psql -tAc "SELECT pg_column_size(t), pg_column_size(v), pg_column_size(c) FROM codes" > sizes.txt
  psql -tAc "SELECT length(c), octet_length(c), '[' || c || ']' FROM codes" > lengths.txt
  psql -tAc "SELECT c = 'abc       ', t = 'abc       ' FROM codes" > compare.txt
  cat sizes.txt lengths.txt compare.txt
```

```task
id: text-the-limit-and-the-cast
title: The limit that raises and the cast that does not
goal: |
  The button below empties a second folder and creates `short (v varchar(3))` with no rows.

  - `refused.txt`: the first line of what the server says to an insert of the four characters `abcd` into that column.
  - `cast.txt`: one line, pipe separated, the result of casting the string `abcd` to `varchar(3)` and the `length` of that result.
  - `rows.txt`: one line, the number of rows in the table after both attempts, which should be none.
  - `typmod.txt`: one line, the `atttypmod` the catalog records for the column.
folder: /home/learner/lab/data-types/limits
setup: |
  mkdir -p /home/learner/lab/data-types/limits
  rm -f /home/learner/lab/data-types/limits/*.txt
  psql -q -c "DROP TABLE IF EXISTS short CASCADE" -c "CREATE TABLE short (v varchar(3))"
hints:
  - 'The error goes to standard error, so the redirection has to take both streams.'
  - 'A cast to a length truncates rather than raising, which is why the table is still empty.'
  - 'atttypmod is in pg_attribute, and for these types it is the declared length plus four.'
checks:
  - name: The insert was refused by the length
    run: cd /home/learner/lab/data-types/limits && test -s refused.txt && head -1 refused.txt
    expect: "ERROR:  value too long for type character varying(3)"
  - name: The cast truncated without a word
    run: cd /home/learner/lab/data-types/limits && test -s cast.txt && cat cast.txt
    expect: "abc|3"
  - name: Nothing was stored
    run: cd /home/learner/lab/data-types/limits && test -s rows.txt && test "$(cat rows.txt)" = "$(psql -tAc "SELECT count(*) FROM short")" && cat rows.txt
    expect: "0"
  - name: The catalog holds the length plus four
    run: cd /home/learner/lab/data-types/limits && test -s typmod.txt && cat typmod.txt
    expect: "7"
solution: |
  cd ~/lab/data-types/limits
  psql -c "INSERT INTO short VALUES ('abcd')" > refused.txt 2>&1
  psql -tAc "SELECT 'abcd'::varchar(3), length('abcd'::varchar(3))" > cast.txt
  psql -tAc "SELECT count(*) FROM short" > rows.txt
  psql -tAc "SELECT atttypmod FROM pg_attribute WHERE attrelid = 'short'::regclass AND attname = 'v'" > typmod.txt
  cat refused.txt cast.txt rows.txt typmod.txt
```

```task
id: text-where-the-long-value-goes
title: The value that leaves the row
goal: |
  The button below empties a third folder and drops any table called `docs`.

  - Create `docs (id int, body text)` and insert ten rows whose `body` is the letter `y` repeated forty thousand times.
  - `stored.txt`: one line, pipe separated, for any one row: whether the stored size of `body` is smaller than its length, and the length itself.
  - `side.txt`: one line, pipe separated, whether the table has a side table for oversize values, and whether the table's own size is smaller than its total size.
  - `wide.txt`: one line, the number of rows the table holds, read without naming the `body` column anywhere in the query.
folder: /home/learner/lab/data-types/toast
setup: |
  mkdir -p /home/learner/lab/data-types/toast
  rm -f /home/learner/lab/data-types/toast/*.txt
  psql -q -c "DROP TABLE IF EXISTS docs CASCADE"
hints:
  - 'repeat takes a string and a count, and generate_series gives the rows to insert.'
  - 'pg_column_size reports the stored size, after compression; length still reports the string.'
  - 'pg_class.reltoastrelid is zero when a table has no side table, and pg_relation_size counts only the table itself while pg_total_relation_size counts everything attached to it.'
checks:
  - name: The stored value is compressed
    run: cd /home/learner/lab/data-types/toast && test -s stored.txt && cat stored.txt
    expect: "t|40000"
  - name: The side table exists and holds some of it
    run: cd /home/learner/lab/data-types/toast && test -s side.txt && cat side.txt
    expect: "t|t"
  - name: The rows are all there
    run: cd /home/learner/lab/data-types/toast && test -s wide.txt && test "$(cat wide.txt)" = "$(psql -tAc "SELECT count(*) FROM docs")" && cat wide.txt
    expect: "10"
solution: |
  cd ~/lab/data-types/toast
  psql -q -c "CREATE TABLE docs (id int, body text)" \
    -c "INSERT INTO docs SELECT g, repeat('y', 40000) FROM generate_series(1,10) g"
  psql -tAc "SELECT pg_column_size(body) < length(body), length(body) FROM docs LIMIT 1" > stored.txt
  psql -tAc "SELECT reltoastrelid <> 0, pg_relation_size('docs') < pg_total_relation_size('docs') FROM pg_class WHERE relname = 'docs'" > side.txt
  psql -tAc "SELECT count(*) FROM docs" > wide.txt
  cat stored.txt side.txt wide.txt
```
