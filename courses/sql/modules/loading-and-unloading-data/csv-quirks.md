---
id: csv-quirks
title: "CSV quirks"
summary: "CSV looks like the simplest format in the world until a value contains a comma, or a quote, or a newline, or nothing at all. This lesson writes a table whose five rows contain every one of those and reads the file back byte by byte, works through the difference between an empty field and a quoted empty field and the two options that override each reading, validates a header, finds out what a stray carriage return and a byte order mark do, and ends on the two engines whose idea of a null in a CSV file is not PostgreSQL's."
minutes: 50
objectives:
  - Say which three things force a field to be quoted, and how a quote inside a value is written
  - Read the one asymmetry that matters - an empty field is null, a quoted empty field is an empty string
  - Override both readings with FORCE_NOT_NULL and FORCE_NULL, and know which direction each works in
  - Quote every field on the way out with FORCE_QUOTE, and say why the nulls stay unquoted
  - Validate a header with HEADER MATCH and read the two errors it can give
  - Recognise what a CRLF file and a stray carriage return each do to a load
  - Decide what to do about a byte order mark, and why a header line hides it
  - Explain why a backslash is literal in CSV and not in the text format
  - Name the two restrictions on the delimiter and the quote character
  - Read a file written by a tool that escapes quotes with a backslash
sources:
  - title: "PostgreSQL COPY"
    url: https://www.postgresql.org/docs/18/sql-copy.html
  - title: "MySQL LOAD DATA"
    url: https://dev.mysql.com/doc/refman/8.4/en/load-data.html
resources:
  - kind: reference
    title: "RFC 4180 - common format for CSV files"
    url: https://www.rfc-editor.org/rfc/rfc4180
  - kind: reference
    title: "SQLite command line shell"
    url: https://www.sqlite.org/cli.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

CSV has no owner and no real standard. There is an informational RFC that describes what most
programs do, and every program also does something of its own at the edges. PostgreSQL's CSV
reader and writer are good, consistent, and documented - and they still disagree with the
spreadsheet that produced your file about the single most common case in data, which is a value
that is not there.

This lesson is the edges. One table with five rows, every one of them awkward.

## Five awkward rows

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cv_t, cv_c CASCADE"
$ mkdir -p /home/learner/lab/cv ; rm -f /home/learner/lab/cv/*
$ psql -q -c "CREATE TABLE cv_t (id int, name text, note text)" -c "CREATE TABLE cv_c (LIKE cv_t)"
$ psql -q -c "INSERT INTO cv_t VALUES (1, 'alpha', 'plain'), (2, 'be,ta', 'has a comma'), (3, 'gam' || chr(34) || 'ma', 'has a quote'), (4, NULL, ''), (5, 'two' || chr(10) || 'lines', 'has a newline')"
```


Row 2 has a comma in the name, row 3 has a double quote in it, row 4 has a null name and an empty
string for a note, and row 5 has a newline in the middle of the name.

```console runnable
$ psql -tA -F '|' -c "select id, name, length(name) from cv_t order by id"
1|alpha|5
2|be,ta|5
3|gam"ma|6
4||
5|two
lines|9
```


Read that last one carefully: the value is nine characters, `two` and `lines` with a newline between
them, and psql prints it over two lines because that is what it is. Nothing is wrong yet.

## What the two formats do with them

Write the table as CSV.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/t.csv' WITH (FORMAT csv)"
COPY 5
$ cat /home/learner/lab/cv/t.csv
1,alpha,plain
2,"be,ta",has a comma
3,"gam""ma",has a quote
4,,""
5,"two
lines",has a newline
```


Five rows, six lines, and three different pieces of quoting. The comma in row 2 forced quotes around
the whole field. The quote in row 3 forced quotes too, and the quote inside it was doubled - that is
how CSV escapes its own quote character, by writing it twice. Row 4 shows the asymmetry this lesson
turns on: the null name is nothing at all between two commas, and the empty note is two quote
characters. Row 5 ran over two physical lines, because the newline in the value is kept as a
newline and the quotes are what tell a reader the row has not ended.

With the invisible characters shown.

```console runnable
$ cat -A /home/learner/lab/cv/t.csv
1,alpha,plain$
2,"be,ta",has a comma$
3,"gam""ma",has a quote$
4,,""$
5,"two$
lines",has a newline$
```


`$` at the end of every physical line, and the one in the middle of row 5 is inside the quoted
field. A reader that splits the file on newlines before parsing quotes gets five rows wrong out of
five.

The same table in the default text format.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/t.txt'"
COPY 5
$ cat -A /home/learner/lab/cv/t.txt
1^Ialpha^Iplain$
2^Ibe,ta^Ihas a comma$
3^Igam"ma^Ihas a quote$
4^I\N^I$
5^Itwo\nlines^Ihas a newline$
```


Tabs instead of commas, nothing quoted, `\N` for the null, nothing at all for the empty string, and
the newline written as the two characters `\n` so the row stays on one line. Three quoting problems
solved by escaping rather than quoting. That is why the text format counts its lines and its rows
the same way and CSV does not.

```console runnable
$ wc -l /home/learner/lab/cv/t.csv /home/learner/lab/cv/t.txt
  6 /home/learner/lab/cv/t.csv
  5 /home/learner/lab/cv/t.txt
 11 total
```


Six lines against five, from the same five rows.

## It does come back

Both formats round-trip their own output, which is worth proving once.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/t.csv' WITH (FORMAT csv)"
COPY 5
$ psql -tA -F '|' -c "select count(*), count(name), count(*) filter (where name like '%' || chr(10) || '%') from cv_c"
5|4|1
$ psql -tAc "select count(*) from (select * from cv_t except select * from cv_c) d"
0
```


Five rows, four of them with a name, one of them containing a newline, and nothing in the original
that is missing from the copy. CSV is only dangerous when somebody else wrote the file.

## The empty field

Here is a two-line file that contains the whole problem.

```console runnable
$ printf '6,,x\n7,"",y\n' > /home/learner/lab/cv/e.csv
$ cat /home/learner/lab/cv/e.csv
6,,x
7,"",y
```


Row 6 has nothing between the commas. Row 7 has two quote characters. Load it as CSV.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/e.csv' WITH (FORMAT csv)"
COPY 2
$ psql -tA -F '|' -c "select id, name is null, name = '', note from cv_c order by id"
6|t||x
7|f|t|y
```


Row 6 came in as a null and row 7 as an empty string. The second column of the result asks
whether the name is null, the third whether it equals the empty string, and the two are true on
different rows. That is the rule: in CSV,
an unquoted empty field is a null, and a quoted empty field is an empty string. Only CSV can make
that distinction at all, which is the one thing it does better than the text format.

Where it goes wrong is that most programs that write CSV do not make the distinction. A spreadsheet
exporting an empty cell writes nothing, so every empty string in it arrives as a null. A tool that
quotes every field writes two quotes, so every null in it arrives as an empty string. Either way the
file is lying, and the two options below are how you tell PostgreSQL which lie it is.

First, the same file in the text format, for completeness.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/e.csv'" 2>&1 | head -3
ERROR:  invalid input syntax for type integer: "6,,x"
CONTEXT:  COPY cv_c, line 1, column id: "6,,x"
```


One field instead of three, because the text format splits on tabs and the file has none, so the
whole line went to the first column and failed to be an integer. CSV is not the default, and a file
with commas needs saying so.

Now the first dial. `FORCE_NOT_NULL` names columns where an unquoted empty field means the empty
string instead of a null.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/e.csv' WITH (FORMAT csv, FORCE_NOT_NULL (name))"
COPY 2
$ psql -tA -F '|' -c "select id, name is null, name = '' from cv_c order by id"
6|f|t
7|f|t
```


Both rows now hold the empty string, and `name is null` is false on both. That is the option for the
spreadsheet export.

The other dial goes the other way. `FORCE_NULL` names columns where a quoted empty field means null.

```console runnable
$ printf '8,"",z\n' > /home/learner/lab/cv/fn.csv
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/fn.csv' WITH (FORMAT csv, FORCE_NULL (name))"
COPY 1
$ psql -tA -F '|' -c "select id, name is null from cv_c order by id"
8|t
```


The file said `""` and the table holds a null. That is the option for the tool that quotes
everything. The two can be used together on different columns, and on the same column they combine
to mean that both spellings are null.

Both are read-side options, and asking for one on the way out is an error that says so.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/x.csv' WITH (FORMAT csv, FORCE_NOT_NULL (name))" 2>&1 | head -2
ERROR:  COPY FORCE_NOT_NULL cannot be used with COPY TO
```


## Quoting on the way out

`FORCE_QUOTE` is the write-side option, and it takes a column list or a star.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/fq.csv' WITH (FORMAT csv, FORCE_QUOTE *)"
COPY 5
$ cat /home/learner/lab/cv/fq.csv
"1","alpha","plain"
"2","be,ta","has a comma"
"3","gam""ma","has a quote"
"4",,""
"5","two
lines","has a newline"
```


Every field quoted - except the null in row 4, which is still nothing at all between two commas.
That is deliberate and it is the reason the option is safe: if nulls were quoted too, the file could
no longer distinguish them from empty strings, and a round trip would lose the difference. The empty
note in the same row is `""`, so the two are still told apart.

A column list quotes only what you name.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/fq1.csv' WITH (FORMAT csv, FORCE_QUOTE (name))"
COPY 5
$ cat /home/learner/lab/cv/fq1.csv
1,"alpha",plain
2,"be,ta",has a comma
3,"gam""ma",has a quote
4,,""
5,"two
lines",has a newline
```


Only the second field is quoted now, and only where a value exists. Use the star when the program
reading the file is fussy about bare values, and a column list when you have one column that needs
it.

Like the read-side options, it needs CSV.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/x.csv' WITH (FORMAT text, FORCE_QUOTE *)" 2>&1 | head -2
ERROR:  COPY FORCE_QUOTE requires CSV mode
```


## The header line

`HEADER` writes the column names on the way out and skips a line on the way in.

```console runnable
$ psql -c "\copy cv_t TO '/home/learner/lab/cv/h.csv' WITH (FORMAT csv, HEADER)"
COPY 5
$ head -1 /home/learner/lab/cv/h.csv
id,name,note
```


The names come from the table, in the order the file has its columns.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/h.csv' WITH (FORMAT csv, HEADER)"
COPY 5
```


Five rows, and the header line was skipped rather than loaded. Forget the option and the header
becomes data.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/h.csv' WITH (FORMAT csv)" 2>&1 | head -2
ERROR:  invalid input syntax for type integer: "id"
CONTEXT:  COPY cv_c, line 1, column id: "id"
```


`invalid input syntax for type integer` with the value `id`, at line 1. Any time an error quotes a
column name as a value, that is the diagnosis.

Since version 15 there is a stronger spelling. `HEADER MATCH` skips the line and checks it first.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/h.csv' WITH (FORMAT csv, HEADER MATCH)"
COPY 5
```


Same five rows, with the file's header verified against the table's columns. Give it a file whose
columns are in a different order and it refuses rather than load them into the wrong columns.

```console runnable
$ printf 'name,id,note\nalpha,1,plain\n' > /home/learner/lab/cv/r.csv
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/r.csv' WITH (FORMAT csv, HEADER MATCH)" 2>&1 | head -2
ERROR:  column name mismatch in header line field 1: got "name", expected "id"
CONTEXT:  COPY cv_c, line 1: "name,id,note"
```


Field 1, got `name`, expected `id` - and no rows loaded. That is the option to use for every file
you did not write yourself. It also counts the fields.

```console runnable
$ psql -c "\copy cv_c (id, name) FROM '/home/learner/lab/cv/h.csv' WITH (FORMAT csv, HEADER MATCH)" 2>&1 | head -2
ERROR:  wrong number of fields in header line: got 3, expected 2
CONTEXT:  COPY cv_c, line 1: "id,name,note"
```


Three fields in the file, two columns in the copy, and the mismatch is reported before anything is
read. Note what it does not do: it never reorders anything for you. Matching means matching.

## Line endings

A file from a Windows tool ends its lines with two characters.

```console runnable
$ printf '9,alpha,x\r\n' > /home/learner/lab/cv/crlf.csv
$ od -c /home/learner/lab/cv/crlf.csv | head -2
0000000   9   ,   a   l   p   h   a   ,   x  \r  \n
0000013
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/crlf.csv' WITH (FORMAT csv)"
COPY 1
$ psql -tA -F '|' -c "select id, note, length(note) from cv_c"
9|x|1
```


`\r` then `\n` in the file, and the note came back as one character with no carriage return in it.
The CSV reader handles the pair, which is what you would hope for. So does the text format.

```console runnable
$ printf '9\talpha\tx\r\n' > /home/learner/lab/cv/crlf.txt
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/crlf.txt'" 2>&1 | head -3
COPY 1
$ psql -tA -F '|' -c "select id, note, length(note) from cv_c"
9|x|1
```


Same result from a tab separated file with the same line endings. Carriage returns at the ends of
lines are not the problem.

A carriage return in the middle of a line is a different story.

```console runnable
$ printf '9\tal\rpha\tx\n' > /home/learner/lab/cv/cr.txt
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/cr.txt'" 2>&1 | head -3
ERROR:  missing data for column "note"
CONTEXT:  COPY cv_c, line 1: "9	al"
```


The reader took the bare carriage return as the end of the line, so the row ended after two fields
and the complaint is about the missing third one - with the context line showing exactly how much of
the line it thought it had. CSV reads it the same way.

```console runnable
$ printf '9,al\rpha,x\n' > /home/learner/lab/cv/cr.csv
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/cr.csv' WITH (FORMAT csv)" 2>&1 | head -3
ERROR:  missing data for column "note"
CONTEXT:  COPY cv_c, line 1: "9,al"
$ psql -tA -F '|' -c "select id, length(name) from cv_c"
```


Same error, same truncation, nothing loaded. A stray carriage return inside a value is one of those
problems that looks like a corrupt file until you look at the bytes, and `od -c` is how you look.

## The byte order mark

Some editors and some exporters put three bytes at the front of a UTF-8 file to say that it is
UTF-8. Nothing in the SQL standard or in PostgreSQL knows about them.

```console runnable
$ printf '\357\273\277id,name,note\n10,beta,y\n' > /home/learner/lab/cv/bom.csv
$ od -c /home/learner/lab/cv/bom.csv | head -2
0000000 357 273 277   i   d   ,   n   a   m   e   ,   n   o   t   e  \n
0000020   1   0   ,   b   e   t   a   ,   y  \n
```


Octal `357 273 277`, then `id`, so the first column name in the header is not `id` - it is those
three bytes followed by `id`. With a header line, that turns out not to matter.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/bom.csv' WITH (FORMAT csv, HEADER)"
COPY 1
$ psql -tA -F '|' -c "select * from cv_c"
10|beta|y
```


One row, loaded correctly, because the header line was skipped without being read. The mark went
with it.

Take the header option away and the mark is in the first value instead.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/bom.csv' WITH (FORMAT csv)" 2>&1 | head -2 | cat -v
ERROR:  invalid input syntax for type integer: "M-oM-;M-?id"
CONTEXT:  COPY cv_c, line 1, column id: "M-oM-;M-?id"
```


The output of that command was passed through `cat -v`, which renders each of the three bytes as
`M-` and a letter, because this book is written in ASCII and those bytes are not. In your terminal
you would see nothing at all before `id`, or a little box, which is what makes this failure
memorable: the error quotes a value that looks identical to a value that would have worked.

The checking form of the header option tells you the same thing more clearly.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/bom.csv' WITH (FORMAT csv, HEADER MATCH)" 2>&1 | head -2 | cat -v
ERROR:  column name mismatch in header line field 1: got "M-oM-;M-?id", expected "id"
CONTEXT:  COPY cv_c, line 1: "M-oM-;M-?id,name,note"
```


Got something that is not `id`, expected `id`. If a file will not load and the first field is the
one complaining, run `od -c` on the first line before you do anything else.

## Backslashes

In the text format a backslash is the escape character. In CSV it is an ordinary character, and that
difference bites in both directions.

```console runnable
$ printf '11,z\\w,n\n' > /home/learner/lab/cv/bs.csv
$ cat /home/learner/lab/cv/bs.csv
11,z\w,n
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/bs.csv' WITH (FORMAT csv)"
COPY 1
$ psql -tA -F '|' -c "select id, name, length(name) from cv_c"
11|z\w|3
```


Three characters, `z` then a backslash then `w`, exactly as the file had them. The same file read as
text loses the backslash.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/bs.csv'"
ERROR:  invalid input syntax for type integer: "11,zw,n"
CONTEXT:  COPY cv_c, line 1, column id: "11,zw,n"
$ psql -tA -F '|' -c "select id, name, length(name) from cv_c"
```


Look at the value in the error message: `11,zw,n`. The backslash is gone before the line was even
split into fields, because the text reader consumed it as an escape for `w`, which is not a
recognised escape, so it kept the `w` and dropped the backslash. Nothing was loaded, and in a file
with tabs in the right places the row would have loaded quietly with the backslash missing.

## The end-of-data marker

The text format has a marker that means the data is over - a line containing a backslash and a full
stop. It matters for the connection forms, where there is no end of file to rely on. In CSV, that
line is data.

```console runnable
$ printf '12,a,b\n\\.\n13,c,d\n' > /home/learner/lab/cv/dot.csv
$ cat /home/learner/lab/cv/dot.csv
12,a,b
\.
13,c,d
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/dot.csv' WITH (FORMAT csv)" 2>&1 | head -3
ERROR:  invalid input syntax for type integer: "\."
CONTEXT:  COPY cv_c, line 2, column id: "\."
$ psql -tAc "select count(*) from cv_c"
0
```


The CSV reader tried to make an integer out of the two characters and reported line 2. The text
reader stops there instead.

```console runnable
$ printf '12\ta\tb\n\\.\n13\tc\td\n' > /home/learner/lab/cv/dot.txt
$ cat -A /home/learner/lab/cv/dot.txt
12^Ia^Ib$
\.$
13^Ic^Id$
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/dot.txt'" 2>&1 | head -3
COPY 1
$ psql -tA -F '|' -c "select id, name from cv_c order by id"
12|a
```


One row loaded and the third line of the file silently ignored, because the marker said the data
had ended. That is a quiet way to lose rows, and it is a good reason to prefer CSV for files
anybody else might have touched.

## The delimiter and the quote

The delimiter is an option, which is how you read the European convention.

```console runnable
$ printf '14;eps;q\n' > /home/learner/lab/cv/semi.csv
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/semi.csv' WITH (FORMAT csv, DELIMITER ';')"
COPY 1
```


One row, three fields, semicolons. Two restrictions come with it. The delimiter is one byte.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/semi.csv' WITH (FORMAT csv, DELIMITER ';;')" 2>&1 | head -2
ERROR:  COPY delimiter must be a single one-byte character
```


And it cannot be the quote character.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/semi.csv' WITH (FORMAT csv, DELIMITER ',', QUOTE ',')" 2>&1 | head -2
ERROR:  COPY delimiter and quote must be different
```


The quote option itself needs CSV, like the rest of them.

```console runnable
$ psql -c "\copy cv_c FROM '/home/learner/lab/cv/semi.csv' WITH (QUOTE '\"')" 2>&1 | head -2
ERROR:  COPY QUOTE requires CSV mode
```


## The other escape convention

Some tools escape an embedded quote with a backslash instead of doubling it - that is the MySQL
convention, and a file written that way is not CSV by the RFC. PostgreSQL will read it anyway if you
say which character does the escaping.

```console runnable
$ printf '15,"a%s%sb",r\n' '\' '"' > /home/learner/lab/cv/esc.csv
$ cat /home/learner/lab/cv/esc.csv
15,"a\"b",r
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/esc.csv' WITH (FORMAT csv, ESCAPE '\\')"
COPY 1
$ psql -tA -F '|' -c "select id, name, length(name) from cv_c"
15|a"b|3
```


Three characters, `a` then a quote then `b`, from a field that was written with a backslash in front
of the quote. Without the option, the reader doubles down on the quote convention and runs off the
end of the file.

```console runnable
$ psql -q -c "TRUNCATE cv_c" ; psql -c "\copy cv_c FROM '/home/learner/lab/cv/esc.csv' WITH (FORMAT csv)" 2>&1 | head -3
ERROR:  unterminated CSV quoted field
CONTEXT:  COPY cv_c, line 1: "15,"a\"b",r
"
$ psql -tAc "select count(*) from cv_c"
0
```


`unterminated CSV quoted field`, with the context showing the line and the newline it swallowed
looking for a closing quote. That error almost always means the file uses a different escape
convention, or that somebody edited one row by hand.

```console runnable
$ ls -1 /home/learner/lab/cv | wc -l
19
```


Nineteen files, one lesson.

## Other engines

MySQL reads CSV with a clause for every part of the format and it has its own idea of a null. Here
is a file with all three spellings in it.

```console runnable
$ printf '1,alpha,plain\n2,,empty\n3,\\N,null marker\n' > /home/learner/lab/cv/m.csv
$ cat /home/learner/lab/cv/m.csv
1,alpha,plain
2,,empty
3,\N,null marker
$ mysql -e "drop table if exists learner.cv_m" ; mysql learner -e "create table cv_m (id int, name varchar(20), note varchar(40))"
$ mysql -e "set global local_infile = on"
$ mysql --local-infile=1 learner -e "load data local infile '/home/learner/lab/cv/m.csv' into table cv_m fields terminated by ',' optionally enclosed by '\"' lines terminated by '\\n'"
$ mysql -B -N learner -e "select id, name is null, ifnull(name, '(null)'), char_length(ifnull(name, '')) from cv_m order by id"
1	0	alpha	5
2	0		0
3	1	(null)	0
```


Row 1 has a value, row 2 has an empty field, row 3 has a backslash and a capital N. The result is
the thing to remember: the empty field became an empty string, not a null, and the backslash N
became the null. MySQL uses the text format's null marker inside its CSV-shaped files, and it has
no equivalent of the two force options - an empty field is an empty string and that is that.

For a column that cannot hold an empty string, it does not fail either.

```console runnable
$ printf '1,\n2,abc\n' > /home/learner/lab/cv/w.csv
$ mysql learner -e "create table cv_w (id int, n int)"
$ mysql --local-infile=1 learner -e "load data local infile '/home/learner/lab/cv/w.csv' into table cv_w fields terminated by ','; show warnings; select * from cv_w"
Level	Code	Message
Warning	1366	Incorrect integer value: '' for column 'n' at row 1
Warning	1366	Incorrect integer value: 'abc' for column 'n' at row 2
id	n
1	0
2	0
```


Two warnings, two zeroes, and a load that reported success. `Incorrect integer value` for the empty
field and for the word, both turned into `0`, both only visible if you ask for the warnings. The
strict modes change this for some cases, and the lesson stands: check the warning count on every
MySQL load.

Writing out puts the same markers back.

```console runnable
$ sudo rm -f /var/lib/mysql-files/cv.csv ; mysql learner -e "select * from cv_m into outfile '/var/lib/mysql-files/cv.csv' fields terminated by ',' optionally enclosed by '\"'"
$ sudo cat /var/lib/mysql-files/cv.csv
1,"alpha","plain"
2,"","empty"
3,\N,"null marker"
```


`OPTIONALLY ENCLOSED BY` quoted the strings and left the number bare, and the null in row 3 is
written as the unquoted backslash N - so MySQL round-trips its own files and disagrees with everyone
else about that row. Put the setting back.

```console runnable
$ mysql -e "set global local_infile = off" ; mysql -e "drop table learner.cv_m, learner.cv_w" ; sudo rm -f /var/lib/mysql-files/cv.csv
```


SQLite's shell has a CSV importer with two behaviours worth knowing, and the first one depends on
whether the table exists.

```console runnable
$ rm -f /home/learner/lab/cv/cv.db
$ sqlite3 /home/learner/lab/cv/cv.db ".import --csv /home/learner/lab/cv/e.csv t" "select count(*) from t;"
1
$ sqlite3 /home/learner/lab/cv/cv.db ".schema t" "select * from t;"
CREATE TABLE IF NOT EXISTS "t"(
"6" TEXT, "?" TEXT, "x" TEXT);
7||y
```


One row. The table did not exist, so the importer invented it from the first line of the file - and
the first line of this file is data, so the column names are `6`, the empty string rendered as a
question mark, and `x`, and only the second line of the file was loaded as a row. That is the trap:
the importer treats the first line as a header exactly when the table is missing.

With the table already there, every line is data.

```console runnable
$ sqlite3 /home/learner/lab/cv/cv.db "create table u (id int, name text, note text);" ".import --csv /home/learner/lab/cv/e.csv u" "select count(*) from u;"
2
$ sqlite3 /home/learner/lab/cv/cv.db "select id, name is null as name_is_null, name = '' as name_is_empty from u;"
6|0|1
7|0|1
```


Two rows, and neither name is null - both are the empty string. SQLite has no null marker in CSV at
all, and the setting that controls how nulls print on the way out does not change what comes in.

```console runnable
$ sqlite3 /home/learner/lab/cv/cv.db ".nullvalue (null)" ".import --csv /home/learner/lab/cv/e.csv v" "select * from v;" 2>&1 | head -4
7||y
$ rm -f /home/learner/lab/cv/cv.db
```


One row again, from a third import into a table that did not exist, with the null display set to a
word that never appears. The empty field printed as nothing between two pipes because it is an
empty string.

```console runnable
$ psql -q -c "DROP TABLE cv_t, cv_c"
$ rm -rf /home/learner/lab/cv
```


Three engines, three readings of an empty field. If you move data between them, that is the first
thing to check and the last thing anybody thinks of.
## Check yourself

```quiz
id: cq-when-quoted
question: "Which contents force PostgreSQL to quote a field when it writes CSV?"
options:
  - text: The delimiter, the quote character, a newline or a carriage return
    correct: true
  - text: Any character that is not a letter or a digit
    correct: false
  - text: Only the delimiter
    correct: false
  - text: Nothing; every field is always quoted
    correct: false
explain: "Everything else is written bare, which is why the output is readable. The write-side option can force quotes on columns you name, or on all of them, when the program reading the file wants them."
```

```quiz
id: cq-doubled-quote
question: "How does a CSV field containing a double quote character write it?"
options:
  - text: Doubled, inside a quoted field
    correct: true
  - text: With a backslash in front of it
    correct: false
  - text: As an escape sequence naming its code point
    correct: false
  - text: It cannot; the value has to be changed first
    correct: false
explain: "Doubling is the RFC convention and it is what PostgreSQL writes and expects. Tools that put a backslash in front of it instead are writing a different format, which the escape option exists to read."
```

```quiz
id: cq-empty-field
question: "In PostgreSQL's CSV, what is the difference between an empty field and a field of two quote characters?"
options:
  - text: The first is a null and the second is an empty string
    correct: true
  - text: The first is an empty string and the second is a null
    correct: false
  - text: Nothing; both are nulls
    correct: false
  - text: Nothing; both are empty strings
    correct: false
explain: "It is the one thing CSV can express that the text format cannot, and the one thing most programs writing CSV get wrong in one direction or the other. Which is why there is an option for each direction."
```

```quiz
id: cq-force-not-null
question: "A spreadsheet export writes nothing for an empty cell, and you want empty strings rather than nulls. Which option, and in which direction does it work?"
options:
  - text: FORCE_NOT_NULL on the columns, on the way in only
    correct: true
  - text: FORCE_NULL on the columns, on the way in only
    correct: false
  - text: FORCE_NOT_NULL on the columns, in both directions
    correct: false
  - text: FORCE_QUOTE on the columns, on the way out only
    correct: false
explain: "Its mirror image handles the opposite problem - a tool that quotes every field, so that nulls arrive as empty strings. Asking for either of them on the way out is an error that names the option."
```

```quiz
id: cq-force-quote
question: "With FORCE_QUOTE for all columns, which fields come out unquoted, and why does it matter?"
options:
  - text: The nulls, so that they can still be told apart from empty strings
    correct: true
  - text: The numbers, because they need no quoting
    correct: false
  - text: None; every field is quoted
    correct: false
  - text: The empty strings, because there is nothing to quote
    correct: false
explain: "If nulls were quoted too, the file would write a null and an empty string identically and the round trip would lose the difference. The empty string in the same row is written as two quotes, so the pair stays distinguishable."
```

```quiz
id: cq-header-match
question: "A file's header has the right column names in the wrong order and you load it with HEADER MATCH. What happens?"
options:
  - text: It refuses on the first field that does not match and loads nothing
    correct: true
  - text: It reorders the fields to match the table
    correct: false
  - text: It loads the rows in file order, into the wrong columns
    correct: false
  - text: It warns and then loads them in file order
    correct: false
explain: "Matching means matching. To load a file whose columns are in a different order, name them in that order in the copy's own column list - and then the header check counts the fields in the list, not in the table."
```

```quiz
id: cq-bom
question: "A UTF-8 file starts with a byte order mark. When is that a problem?"
options:
  - text: When there is no header line to skip, because the three bytes end up in the first value
    correct: true
  - text: Always, because the server rejects the file
    correct: false
  - text: Never, because the server strips it
    correct: false
  - text: Only when the client encoding is not UTF-8
    correct: false
explain: "With a header line the mark is skipped along with it and nothing notices. Without one, the first field is three invisible bytes followed by the value, and the error quotes something that looks exactly like a value that would have worked."
```

```quiz
id: cq-backslash
question: "A CSV field holds a backslash followed by a letter. What does each format do with it?"
options:
  - text: CSV keeps both characters; the text format treats the backslash as an escape and drops it
    correct: true
  - text: Both keep both characters
    correct: false
  - text: Both treat the backslash as an escape
    correct: false
  - text: CSV rejects the field; the text format keeps both characters
    correct: false
explain: "That is why reading a CSV file without saying so can corrupt values quietly rather than loudly - if the fields happen to line up, the row loads with a character missing."
```

```quiz
id: cq-end-marker
question: "A file has a line containing only a backslash and a full stop. What does a load make of it?"
options:
  - text: In the text format it means the data has ended, so the rest of the file is ignored; in CSV it is data
    correct: true
  - text: Both formats treat it as the end of the data
    correct: false
  - text: Both formats treat it as data
    correct: false
  - text: Both formats reject it
    correct: false
explain: "The marker exists for the connection forms, where there is no end of file to rely on. In a file it is a quiet way to lose every row after it, and in CSV it fails loudly instead, which is the better accident."
```

```mistakes
- mistake: Treating an empty field and a quoted empty field as the same thing
  fix: Decide which the file means and say so. Unquoted empty is a null and quoted empty is an empty string, and the two force options override each reading on the columns you name.
- mistake: Loading a comma separated file without naming the format
  fix: Pass the CSV format. The default reader splits on tabs, so the whole line becomes the first column and the error complains about the first column's type.
- mistake: Using the header option on the way out and forgetting it on the way in
  fix: Pass it both times. Without it the header line is data, and the error quotes a column name as a value at line 1.
- mistake: Expecting the checking header option to sort the columns out
  fix: Name the columns in the copy, in the file's order. The check is a check - it refuses a mismatch and loads nothing.
- mistake: Blaming the encoding for a file that will not load
  fix: Look at the first line with od -c. Three bytes in octal 357 273 277 at the front are a byte order mark, and a header line is the cheapest way to get rid of them.
- mistake: Expecting the text format to keep a backslash in a value
  fix: Use CSV for data with backslashes in it, or double them. The text reader consumes the backslash as an escape, and an unrecognised escape means the character after it survives and the backslash does not.
- mistake: Leaving a line with a backslash and a full stop in a text format file
  fix: Use CSV, where the line is data. In the text format it ends the data and everything after it is ignored without a word.
- mistake: Choosing a delimiter of more than one byte
  fix: Pick one byte that is not the quote character. Both restrictions produce their own error, and neither is about your data.
- mistake: Reading a backslash escaped file as plain CSV
  fix: Name the escape character. Without it the reader keeps looking for a closing quote and reports an unterminated quoted field, which looks like a truncated file and is not one.
- mistake: Ignoring the warning count on a MySQL load
  fix: Ask for the warnings in the same session. An empty field in an integer column becomes a zero with a warning, and the load reports success either way.
```

## Practice

```task
id: xq-nulls-and-empties
title: "Three readings of the same two lines"
goal: |
  Work in `/home/learner/lab/csv-lab/nulls`. The setup has built `xq_c (id int, name text)`, a file
  `e.csv` whose first line has an empty field and whose second line has a quoted empty field, and
  `xq_t (id int, name text)` holding three awkward values - one with a comma, one with a double
  quote, one with a newline.

  Load `e.csv` three times, emptying the table in between - once plainly, once with the option that
  makes an unquoted empty field an empty string, and once with the option that makes a quoted empty
  field a null. Each time, record the null and empty pattern. Then unload `xq_t` as CSV and load it
  back into the emptied `xq_c`.

  Write four files, each line pipe separated - the id, whether the name is null, and whether it
  equals the empty string:

  1. `plain.txt`: two lines, from the plain load.
  2. `notnull.txt`: two lines, from the load that forces empty strings.
  3. `forcenull.txt`: two lines, from the load that forces nulls.
  4. `trip.txt`: one line, the number of rows that came back and the number of rows of `xq_t` that are not in `xq_c`.
folder: /home/learner/lab/csv-lab/nulls
setup: |
  mkdir -p /home/learner/lab/csv-lab/nulls
  rm -f /home/learner/lab/csv-lab/nulls/*.txt /home/learner/lab/csv-lab/nulls/*.csv
  printf '1,\n2,""\n' > /home/learner/lab/csv-lab/nulls/e.csv
  psql -q -c "DROP TABLE IF EXISTS xq_c, xq_t" 2>/dev/null
  psql -q -c "CREATE TABLE xq_c (id int, name text)" 2>/dev/null
  psql -q -c "CREATE TABLE xq_t (id int, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xq_t VALUES (1, 'a,b'), (2, 'c' || chr(34) || 'd'), (3, 'e' || chr(10) || 'f')" 2>/dev/null
hints:
  - 'The two read-side options are FORCE_NOT_NULL and FORCE_NULL, and each takes a column list in parentheses.'
  - 'A boolean prints as t or f, and a null prints as nothing at all, so a null name leaves the third field empty.'
  - 'EXCEPT in one direction is enough here, because the counts answer the other one.'
checks:
  - name: Plain, the two lines read differently
    run: cd /home/learner/lab/csv-lab/nulls && test -s plain.txt && cat plain.txt
    expect: |
      1|t|
      2|f|t
  - name: Forced to empty strings, both the same
    run: cd /home/learner/lab/csv-lab/nulls && test -s notnull.txt && cat notnull.txt
    expect: |
      1|f|t
      2|f|t
  - name: Forced to nulls, both the same the other way
    run: cd /home/learner/lab/csv-lab/nulls && test -s forcenull.txt && cat forcenull.txt
    expect: |
      1|t|
      2|t|
  - name: The comma, the quote and the newline all survived
    run: cd /home/learner/lab/csv-lab/nulls && test -s trip.txt && cat trip.txt
    expect: "3|0"
solution: |
  cd ~/lab/csv-lab/nulls
  psql -q -c "TRUNCATE xq_c" -c "\copy xq_c FROM '/home/learner/lab/csv-lab/nulls/e.csv' WITH (FORMAT csv)"
  psql -q -tA -F '|' -c "select id, name is null, name = '' from xq_c order by id" > plain.txt
  psql -q -c "TRUNCATE xq_c" -c "\copy xq_c FROM '/home/learner/lab/csv-lab/nulls/e.csv' WITH (FORMAT csv, FORCE_NOT_NULL (name))"
  psql -q -tA -F '|' -c "select id, name is null, name = '' from xq_c order by id" > notnull.txt
  psql -q -c "TRUNCATE xq_c" -c "\copy xq_c FROM '/home/learner/lab/csv-lab/nulls/e.csv' WITH (FORMAT csv, FORCE_NULL (name))"
  psql -q -tA -F '|' -c "select id, name is null, name = '' from xq_c order by id" > forcenull.txt
  psql -q -c "TRUNCATE xq_c" -c "\copy xq_t TO '/home/learner/lab/csv-lab/nulls/t.csv' WITH (FORMAT csv)" -c "\copy xq_c FROM '/home/learner/lab/csv-lab/nulls/t.csv' WITH (FORMAT csv)"
  psql -q -tA -F '|' -c "select (select count(*) from xq_c), (select count(*) from (select * from xq_t except select * from xq_c) d)" > trip.txt
  cat plain.txt notnull.txt forcenull.txt trip.txt
```

```task
id: xq-header-and-bom
title: "A header that is checked, and three bytes that are not there"
goal: |
  Work in `/home/learner/lab/csv-lab/head`. The setup has built `xq_h (id int, name text)` and three
  files - `h.csv` with a correct header and three rows, `r.csv` with the two column names the other
  way round and one row, and `b.csv` which has a correct header and one row and begins with a byte
  order mark.

  Load `h.csv` with the checking form of the header option. Load `r.csv` the same way and collect
  the refusal. Load `b.csv` with no header option at all and collect that error, passing it through
  the filter that renders the three bytes as printable text. Then load `b.csv` properly.

  Write four files:

  1. `ok.txt`: one line, the command tag from the first load.
  2. `mismatch.txt`: two lines, the error and its context line from `r.csv`.
  3. `bom.txt`: two lines, the error and its context line from `b.csv` read with no header option, with the bytes made printable.
  4. `withheader.txt`: one line, the command tag from loading `b.csv` with the header skipped.
folder: /home/learner/lab/csv-lab/head
setup: |
  mkdir -p /home/learner/lab/csv-lab/head
  rm -f /home/learner/lab/csv-lab/head/*.txt /home/learner/lab/csv-lab/head/*.csv
  printf 'id,name\n1,alpha\n2,beta\n3,gamma\n' > /home/learner/lab/csv-lab/head/h.csv
  printf 'name,id\nalpha,1\n' > /home/learner/lab/csv-lab/head/r.csv
  printf '\357\273\277id,name\n4,delta\n' > /home/learner/lab/csv-lab/head/b.csv
  psql -q -c "DROP TABLE IF EXISTS xq_h" 2>/dev/null
  psql -q -c "CREATE TABLE xq_h (id int, name text)" 2>/dev/null
hints:
  - 'The checking form is HEADER MATCH, and it goes in the same parenthesised option list as the format.'
  - 'cat -v renders each byte above 127 as M- and a letter, which is how the mark can be printed here at all.'
  - 'Empty the table between loads if you want the tags to be about the rows you just read.'
checks:
  - name: The matching header loaded three rows
    run: cd /home/learner/lab/csv-lab/head && test -s ok.txt && cat ok.txt
    expect: "COPY 3"
  - name: The reordered header was refused by field number
    run: cd /home/learner/lab/csv-lab/head && test -s mismatch.txt && cat mismatch.txt
    expect: |
      ERROR:  column name mismatch in header line field 1: got "name", expected "id"
      CONTEXT:  COPY xq_h, line 1: "name,id"
  - name: Without a header line the mark is in the first value
    run: cd /home/learner/lab/csv-lab/head && test -s bom.txt && cat bom.txt
    expect: |
      ERROR:  invalid input syntax for type integer: "M-oM-;M-?id"
      CONTEXT:  COPY xq_h, line 1, column id: "M-oM-;M-?id"
  - name: Skipping the header takes the mark with it
    run: cd /home/learner/lab/csv-lab/head && test -s withheader.txt && cat withheader.txt
    expect: "COPY 1"
solution: |
  cd ~/lab/csv-lab/head
  psql -c "\copy xq_h FROM '/home/learner/lab/csv-lab/head/h.csv' WITH (FORMAT csv, HEADER MATCH)" > ok.txt
  psql -c "\copy xq_h FROM '/home/learner/lab/csv-lab/head/r.csv' WITH (FORMAT csv, HEADER MATCH)" 2>&1 | head -2 > mismatch.txt
  psql -c "\copy xq_h FROM '/home/learner/lab/csv-lab/head/b.csv' WITH (FORMAT csv)" 2>&1 | head -2 | cat -v > bom.txt
  psql -c "\copy xq_h FROM '/home/learner/lab/csv-lab/head/b.csv' WITH (FORMAT csv, HEADER)" > withheader.txt
  cat ok.txt mismatch.txt bom.txt withheader.txt
```

```task
id: xq-formats-and-escapes
title: "A backslash, two refusals and the other convention"
goal: |
  Work in `/home/learner/lab/csv-lab/esc`. The setup has built `xq_e (id int, name text)` and two
  files - `bs.csv`, one line whose second field is a backslash between two letters, and `esc.csv`,
  one line whose second field is quoted and contains a backslash in front of a double quote.

  Load `bs.csv` as CSV and read the value back with its length. Load it again with no format option
  and collect the error, which shows what the text reader did to the backslash. Ask for a delimiter
  of two characters, and then for a delimiter equal to the quote character, and collect both
  refusals. Then load `esc.csv`, naming the escape character, and read that value back with its
  length.

  Write four files:

  1. `bs.txt`: one line, pipe separated - the name and its length after the CSV load.
  2. `bserr.txt`: two lines, the error and its context line from the load with no format option.
  3. `delim.txt`: two lines, the two refusals, in the order asked for above.
  4. `esc.txt`: one line, pipe separated - the name and its length after the load that names the escape character.
folder: /home/learner/lab/csv-lab/esc
setup: |
  mkdir -p /home/learner/lab/csv-lab/esc
  rm -f /home/learner/lab/csv-lab/esc/*.txt /home/learner/lab/csv-lab/esc/*.csv
  printf '11,z\\w\n' > /home/learner/lab/csv-lab/esc/bs.csv
  printf '15,"a%s%sb"\n' '\' '"' > /home/learner/lab/csv-lab/esc/esc.csv
  psql -q -c "DROP TABLE IF EXISTS xq_e" 2>/dev/null
  psql -q -c "CREATE TABLE xq_e (id int, name text)" 2>/dev/null
hints:
  - 'The escape option is ESCAPE, and the character it needs is a single backslash in a SQL string.'
  - 'Both delimiter refusals are one line each, so two heads of one line will do.'
  - 'Empty the table before the last load so the select returns one row.'
checks:
  - name: CSV kept both characters
    run: cd /home/learner/lab/csv-lab/esc && test -s bs.txt && cat bs.txt
    expect: 'z\w|3'
  - name: The text reader ate the backslash before splitting the line
    run: cd /home/learner/lab/csv-lab/esc && test -s bserr.txt && cat bserr.txt
    expect: |
      ERROR:  invalid input syntax for type integer: "11,zw"
      CONTEXT:  COPY xq_e, line 1, column id: "11,zw"
  - name: Both restrictions on the delimiter
    run: cd /home/learner/lab/csv-lab/esc && test -s delim.txt && cat delim.txt
    expect: |
      ERROR:  COPY delimiter must be a single one-byte character
      ERROR:  COPY delimiter and quote must be different
  - name: With the escape named, the quote came through
    run: cd /home/learner/lab/csv-lab/esc && test -s esc.txt && cat esc.txt
    expect: 'a"b|3'
solution: |
  cd ~/lab/csv-lab/esc
  psql -q -c "TRUNCATE xq_e" -c "\copy xq_e FROM '/home/learner/lab/csv-lab/esc/bs.csv' WITH (FORMAT csv)"
  psql -q -tA -F '|' -c "select name, length(name) from xq_e" > bs.txt
  psql -c "\copy xq_e FROM '/home/learner/lab/csv-lab/esc/bs.csv'" 2>&1 | head -2 > bserr.txt
  psql -c "\copy xq_e FROM '/home/learner/lab/csv-lab/esc/bs.csv' WITH (FORMAT csv, DELIMITER ';;')" 2>&1 | head -1 > delim.txt
  psql -c "\copy xq_e FROM '/home/learner/lab/csv-lab/esc/bs.csv' WITH (FORMAT csv, DELIMITER ',', QUOTE ',')" 2>&1 | head -1 >> delim.txt
  psql -q -c "TRUNCATE xq_e" -c "\copy xq_e FROM '/home/learner/lab/csv-lab/esc/esc.csv' WITH (FORMAT csv, ESCAPE '\\')"
  psql -q -tA -F '|' -c "select name, length(name) from xq_e" > esc.txt
  cat bs.txt bserr.txt delim.txt esc.txt
```
