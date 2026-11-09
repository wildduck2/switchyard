---
id: output-formats
title: "Output formats"
summary: "Switch psql between aligned, expanded, CSV and HTML output, and time or paginate what it prints."
minutes: 40
objectives:
  - "Set, report and toggle any of the twenty-two printing settings, and name the four with a single-letter command of their own"
  - "Choose between the nine output formats, and say which of them quote a value containing the separator and which do not"
  - "Print one record at a time rather than one row per line, automatically when the row does not fit"
  - "Produce output another program can read, and say why a copy statement ignores every setting in this lesson"
---

Everything psql prints goes through one formatter with twenty-two settings. This lesson is a tour of those settings, because a surprising amount of day-to-day friction with the client is somebody not knowing that the thing they are about to write a script to do is one of them.

The settings divide into three kinds. The format decides the overall shape, and there are nine of them. The decorations decide how much frame and header and footer go around that shape. The separators decide what goes between the fields and between the records, which only matters for the formats that have no frame at all.

None of this reaches the server. The rows come back the same way whatever is set, and the formatter is the client deciding how to print what it already has. That matters once, near the end of the lesson, where the one thing that formats rows on the server rather than in the client ignores every setting here.

## The lab

One cluster on port 5966 with a database called shop and a schema called app holding a table of four columns whose three rows contain, on purpose, a null, a value with a comma in it, and a number big enough to be grouped. Beside it is a table of four rows for the pivot at the end, and a table holding one sentence too long for a narrow terminal. The same three rows exist in a MySQL database on the course server and in a SQLite file.

```console runnable
$ psql -w -X -c "select * from app.items order by id"
 id | sku  |          note           |   price    
----+------+-------------------------+------------
  1 | AA-1 | plain                   |       4.50
  2 | BB-2 | two words, with a comma |      19.00
  3 | CC-3 |                         | 1234567.89
(3 rows)
```

That is the default, and it is four settings at once: the aligned format, a single-line border, a header, and a footer saying how many rows there were.

The whole set is one command with no argument, which is the fastest way to find out what the client can be told to do.

```console runnable
$ psql -w -X -c "\pset"
border                   1
columns                  0
csv_fieldsep             ','
expanded                 off
fieldsep                 '|'
fieldsep_zero            off
footer                   on
format                   aligned
linestyle                ascii
null                     ''
numericlocale            off
pager                    1
pager_min_lines          0
recordsep                '\n'
recordsep_zero           off
tableattr                
title                    
tuples_only              off
unicode_border_linestyle single
unicode_column_linestyle single
unicode_header_linestyle single
xheader_width            full
```

## Asking, reporting and toggling

Every name in that listing is also a question. The command given a name and no value does not change the setting.

```console runnable
$ psql -w -X -c "\pset format"
Output format is aligned.
```

```console runnable
$ psql -w -X -c "\pset border"
Border style is 1.
```

```console runnable
$ psql -w -X -c "\pset columns"
Target width is unset.
```

A setting that has never been given a value reports as unset rather than as a number, which is the difference between the client taking the width from the terminal and the client having been told a width.

There is one exception to the reporting rule, and it covers the settings asked about most. The boolean ones toggle instead, so running one twice puts it back.

```console runnable
$ psql -w -X -c "\pset expanded" -c "\pset expanded"
Expanded display is on.
Expanded display is off.
```

Four settings have a single-letter command of their own, and those toggle as well, which is the trap the first lesson of this module measured for the timing command.

```console runnable
$ psql -w -X -c "\t" -c "\t"
Tuples only is on.
Tuples only is off.
```

The four are the aligned and unaligned pair, the tuples-only switch, the HTML format and the expanded display. The first two together are the quickest way to a machine-readable result at a prompt.

```console runnable
$ psql -w -X -c "\a" -c "\t" -c "select id, sku from app.items order by id"
Output format is unaligned.
Tuples only is on.
1|AA-1
2|BB-2
3|CC-3
```

## The nine formats

The format setting takes nine values, and the quickest way to see the list is to give it a wrong one.

```console runnable
$ psql -w -X -c "\pset format nosuch"
\pset: allowed formats are aligned, asciidoc, csv, html, latex, latex-longtable, troff-ms, unaligned, wrapped
```

The aligned one is the default and is for reading. The unaligned one puts a separator between the fields and nothing else, and is the shape most people mean when they say they want the output in a script.

```console runnable
$ psql -w -X -c "\pset format unaligned" -c "select * from app.items order by id"
Output format is unaligned.
id|sku|note|price
1|AA-1|plain|4.50
2|BB-2|two words, with a comma|19.00
3|CC-3||1234567.89
(3 rows)
```

The comma separated format is the one to actually use for that, and the difference is the row with the comma in it, which it quotes and the unaligned format does not.

```console runnable
$ psql -w -X -c "\pset format csv" -c "select * from app.items order by id"
Output format is csv.
id,sku,note,price
1,AA-1,plain,4.50
2,BB-2,"two words, with a comma",19.00
3,CC-3,,1234567.89
```

There is a command line option for it, because that is how it is usually wanted.

```console runnable
$ psql -w -X --csv -c "select * from app.items order by id"
id,sku,note,price
1,AA-1,plain,4.50
2,BB-2,"two words, with a comma",19.00
3,CC-3,,1234567.89
```

The three-option incantation people reach for instead produces almost the same thing and gets that row wrong, which turns one row of four fields into five as soon as anything downstream splits on commas.

```console runnable
$ psql -w -X -t -A -F, -c "select * from app.items order by id"
1,AA-1,plain,4.50
2,BB-2,two words, with a comma,19.00
3,CC-3,,1234567.89
```

A field separator on its own does nothing at all while the format is aligned, which is the other half of that mistake. The separator belongs to the formats that have no frame.

```console runnable
$ psql -w -X -F, -c "select id, sku from app.items where id = 1"
 id | sku  
----+------
  1 | AA-1
(1 row)
```

Turning the header off as well leaves exactly the rows, which is the shape for appending to a file that already has one.

```console runnable
$ psql -w -X -c "\pset format csv" -c "\pset tuples_only on" -c "select * from app.items order by id"
Output format is csv.
1,AA-1,plain,4.50
2,BB-2,"two words, with a comma",19.00
3,CC-3,,1234567.89
```

Sending it to a file is the output option of the scripting lesson, and the two combine the way you would hope.

```console runnable
$ psql -w -X --csv -o report.csv -c "select * from app.items order by id"
```

```console runnable
$ cat report.csv
id,sku,note,price
1,AA-1,plain,4.50
2,BB-2,"two words, with a comma",19.00
3,CC-3,,1234567.89
```

## The markup formats

Four of the nine formats exist to be pasted into something else. The HTML one writes a table, with a header row and a footer paragraph.

```console runnable
$ psql -w -X -c "\pset format html" -c "select id, sku from app.items where id = 1"
Output format is html.
<table border="1">
  <tr>
    <th align="center">id</th>
    <th align="center">sku</th>
  </tr>
  <tr valign="top">
    <td align="right">1</td>
    <td align="left">AA-1</td>
  </tr>
</table>
<p>(1 row)<br />
</p>
```

The table attributes setting goes into the opening tag as it stands, which is how a class or a width gets in, and which also means it is added to what is already there rather than replacing it.

```console runnable
$ psql -w -X -c "\pset tableattr 'border=1'" -c "\pset format html" -c "select id from app.items where id = 1"
Table attributes are "border=1".
Output format is html.
<table border="1" border=1>
  <tr>
    <th align="center">id</th>
  </tr>
  <tr valign="top">
    <td align="right">1</td>
  </tr>
</table>
<p>(1 row)<br />
</p>
```

That format has a one-letter command and a command line option of its own, because it was the first of the four.

```console runnable
$ psql -w -X -H -c "select id from app.items where id = 1"
<table border="1">
  <tr>
    <th align="center">id</th>
  </tr>
  <tr valign="top">
    <td align="right">1</td>
  </tr>
</table>
<p>(1 row)<br />
</p>
```

The other three are for documentation toolchains and are worth knowing exist rather than learning: a lightweight markup one, a LaTeX one, and one for the troff macros.

```console runnable
$ psql -w -X -c "\pset format asciidoc" -c "select id, sku from app.items where id = 1"
Output format is asciidoc.

[options="header",cols=">l,<l",frame="none"]
|====
^l|id ^l|sku
|1 |AA-1
|====

....
(1 row)
....
```

```console runnable
$ psql -w -X -c "\pset format latex" -c "select id, sku from app.items where id = 1"
Output format is latex.
\begin{tabular}{r | l}
\textit{id} & \textit{sku} \\
\hline
1 & AA-1 \\
\end{tabular}

\noindent (1 row) \\
```

```console runnable
$ psql -w -X -c "\pset format troff-ms" -c "select id from app.items where id = 1"
Output format is troff-ms.
.LP
.TS
center;
r.
\fIid\fP
_
1
.TE
.DS L
(1 row)
.DE
```

## When a value does not fit

The wrapped format is the aligned format that folds a value too wide for the terminal instead of letting the line run on. It needs to know the width, which it takes from the terminal when there is one and from a setting otherwise.

```console runnable
$ psql -w -X -c "\pset columns 40" -c "\pset format wrapped" -c "select * from app.wide"
Target width is 40.
Output format is wrapped.
 id |               body                
----+-----------------------------------
  1 | a sentence long enough that it wi.
    |.ll not fit inside a narrow termin.
    |.al without being folded somewhere
(1 row)
```

The folded lines are marked with a dot at the break on both sides, so a value the client folded can be told from one that contained a newline of its own. With a full border the marker sits inside the frame.

```console runnable
$ psql -w -X -c "\pset border 2" -c "\pset format wrapped" -c "\pset columns 30" -c "select * from app.wide"
Border style is 2.
Output format is wrapped.
Target width is 30.
+----+-----------------------+
| id |         body          |
+----+-----------------------+
|  1 | a sentence long enoug.|
|    |.h that it will not fi.|
|    |.t inside a narrow ter.|
|    |.minal without being f.|
|    |.olded somewhere       |
+----+-----------------------+
(1 row)
```

## One record at a time

The expanded display turns the table on its side: one record at a time, one line per column, with the column names down the left. For a row with more columns than fit across a screen it is the only readable shape.

```console runnable
$ psql -w -X -x -c "select * from app.items where id = 2"
-[ RECORD 1 ]------------------
id    | 2
sku   | BB-2
note  | two words, with a comma
price | 19.00
```

Its third value is the one to use. Set to automatic, the client prints the ordinary layout when the row fits in the width and the expanded one when it does not, which means never having to decide.

```console runnable
$ psql -w -X -c "\x auto" -c "select * from app.items where id = 1"
Expanded display is used automatically.
 id | sku  | note  | price 
----+------+-------+-------
  1 | AA-1 | plain |  4.50
(1 row)
```

```console runnable
$ psql -w -X -c "\pset columns 20" -c "\x auto" -c "select * from app.items where id = 1"
Target width is 20.
Expanded display is used automatically.
-[ RECORD 1 ]
id    | 1
sku   | AA-1
note  | plain
price | 4.50
```

The long name for the same setting is the expanded one, and it takes the same three values.

```console runnable
$ psql -w -X -c "\pset expanded auto" -c "select id from app.items where id = 1"
Expanded display is used automatically.
 id 
----
  1
(1 row)
```

For one query rather than for a session there is a variant of the go command that forces the expanded display for that query alone, which is the one to reach for at a prompt.

```console runnable
$ printf '%s\n' "select id, sku from app.items order by id \gx" | psql -w -X
-[ RECORD 1 ]
id  | 1
sku | AA-1
-[ RECORD 2 ]
id  | 2
sku | BB-2
-[ RECORD 3 ]
id  | 3
sku | CC-3
```

The width of the record header can be capped, which matters when one column name is forty characters long and the rest are three.

```console runnable
$ psql -w -X -c "\pset xheader_width 12" -c "\x on" -c "select id, sku from app.items where id = 1"
Expanded header width is 12.
Expanded display is on.
-[ RECORD 1 ]
id  | 1
sku | AA-1
```

## The frame, the footer and the title

The border setting has three values, and they are the difference between output for a person and output for a document.

```console runnable
$ psql -w -X -c "\pset border 0" -c "select id, sku from app.items order by id"
Border style is 0.
id sku  
-- ----
 1 AA-1
 2 BB-2
 3 CC-3
(3 rows)
```

```console runnable
$ psql -w -X -c "\pset border 2" -c "select id, sku from app.items order by id"
Border style is 2.
+----+------+
| id | sku  |
+----+------+
|  1 | AA-1 |
|  2 | BB-2 |
|  3 | CC-3 |
+----+------+
(3 rows)
```

The expanded display takes the border too, which is the shape to use when one record has to be pasted somewhere.

```console runnable
$ psql -w -X -c "\pset border 2" -c "\x on" -c "select id, sku from app.items where id = 1"
Border style is 2.
Expanded display is on.
+-[ RECORD 1 ]-+
| id  | 1      |
| sku | AA-1   |
+-----+--------+
```

What a null looks like is a setting, and the default is nothing at all, which is indistinguishable from an empty string. Anything that will be read by a person should set it.

```console runnable
$ psql -w -X -c "\pset null '(null)'" -c "select * from app.items where id = 3"
Null display is "(null)".
 id | sku  |  note  |   price    
----+------+--------+------------
  3 | CC-3 | (null) | 1234567.89
(1 row)
```

The footer is the line saying how many rows there were, and it can be turned off on its own.

```console runnable
$ psql -w -X -c "\pset footer off" -c "select id from app.items order by id"
 id 
----
  1
  2
  3
```

The tuples-only setting turns off the header and the footer and the title together, which is almost always what was wanted rather than turning them off one at a time.

```console runnable
$ psql -w -X -c "\pset tuples_only on" -c "select id, sku from app.items order by id"
  1 | AA-1
  2 | BB-2
  3 | CC-3
```

A title is printed above the table and is the easiest way to label several results in one transcript. The argument is split on whitespace like every meta-command argument, as the first lesson of this module measured, so a title containing a space has to be quoted.

```console runnable
$ psql -w -X -c "\pset title 'The items'" -c "select id from app.items where id = 1"
Title is "The items".
The items
 id 
----
  1
(1 row)
```

There is a command of its own for the title as well, which is older and shorter.

```console runnable
$ psql -w -X -c "\C 'A title'" -c "select id from app.items where id = 1"
Title is "A title".
A title
 id 
----
  1
(1 row)
```

## The separators

The field separator and the record separator only apply to the unaligned format, where there is nothing else to tell one value from the next.

```console runnable
$ psql -w -X -c "\pset format unaligned" -c "\pset fieldsep ';'" -c "select id, sku from app.items order by id"
Output format is unaligned.
Field separator is ";".
id;sku
1;AA-1
2;BB-2
3;CC-3
(3 rows)
```

```console runnable
$ psql -w -X -c "\pset format unaligned" -c "\pset recordsep ';'" -c "\pset tuples_only on" -c "select id from app.items order by id"
Output format is unaligned.
Record separator is ";".
1;2;3
```

Both of them can be a zero byte instead of a character, which is what a shell loop reading values that may themselves contain a newline needs. The record one has a command line option.

```console runnable
$ psql -w -X -0 -t -A -c "select id from app.items order by id" | od -c | head -2
0000000   1  \0   2  \0   3  \0
0000006
```

The setting behind that option is a switch rather than a value, and because it confirms itself like every other setting, the quiet option is what keeps the output clean enough to read with a byte dump.

```console runnable
$ psql -w -X -q -c "\pset recordsep_zero" -c "\pset format unaligned" -c "\pset tuples_only on" -c "select id from app.items order by id" | od -c | head -2
0000000   1  \0   2  \0   3  \0
0000006
```

The comma separated format has a separator of its own, which is a separate setting because it is a separate format. Changing it does not make the client re-decide what needs quoting, so the value containing a comma is no longer quoted once the separator is a semicolon.

```console runnable
$ psql -w -X -c "\pset csv_fieldsep ';'" -c "\pset format csv" -c "select id, note from app.items where id = 2"
Field separator for CSV is ";".
Output format is csv.
id;note
2;two words, with a comma
```

## Numbers and line styles

Numbers can be printed with the thousands separators of the locale, which is for a report a person reads and never for anything a program will parse. The module on [[localization]] is the long version of what a locale decides.

```console runnable
$ psql -w -X -c "\pset numericlocale on" -c "select price from app.items order by id"
    price     
--------------
         4.50
        19.00
 1,234,567.89
(3 rows)
```

The line style decides which characters the frame is drawn with. Its other value uses the Unicode box-drawing characters, and the three unicode settings in the listing then control the frame in detail.

```console runnable
$ psql -w -X -c "\pset linestyle"
Line style is ascii.
```

## The pager and the clock

The pager setting decides whether long output is handed to a pager. Its default value of one means only output taller than the screen goes to one, and it is a boolean as far as the command is concerned, so a bare command toggles it rather than reporting it.

```console runnable
$ psql -w -X -c "\pset pager"
Pager usage is off.
```

Its third value always pages, and the reason the output appears underneath it here is that there is no terminal in this transcript, so there is nothing to page into.

```console runnable
$ psql -w -X -c "\pset pager always" -c "select id from app.items where id = 1"
Pager is always used.
 id 
----
  1
(1 row)
```

The timing setting prints how long each statement took underneath its result. The number varies, so it is masked here, but the shape is what to recognise: this is the round trip measured in the client, so it includes the network and the formatting and is always a little more than the server spent, which is why the module on [[query-tuning]] measures the server side a different way.

```console runnable
$ psql -w -X -c "\timing on" -c "select count(*) from app.items" 2>&1 | sed -E 's/^Time: [0-9.]+ ms$/Time: <the time> ms/'
Timing is on.
 count 
-------
     3
(1 row)

Time: <the time> ms
```

## From the command line

Every setting can be given on the command line, which is how a script sets one without a line of SQL. The option takes the same names and values as the command, and can be repeated.

```console runnable
$ psql -w -X -P format=csv -c "select id, sku from app.items order by id"
id,sku
1,AA-1
2,BB-2
3,CC-3
```

```console runnable
$ psql -w -X -P border=2 -P footer=off -c "select id from app.items where id = 1"
+----+
| id |
+----+
|  1 |
+----+
```

The record separator has an option of its own, which is how a result becomes one line of HTML or one line of anything else.

```console runnable
$ psql -w -X -A -R '<br>' -t -c "select id from app.items order by id"
1<br>2<br>3
```

One more thing is worth knowing before writing a script. Each query gets its own header, so two queries in one invocation do not make one file with one header.

```console runnable
$ psql -w -X --csv -c "select id from app.items where id = 1" -c "select sku from app.items where id = 2"
id
1
sku
BB-2
```

## The copy statement ignores all of it

This is the one place in the lesson to read carefully. A copy statement formats its rows in the server, so none of the client's settings apply to it. Asking for comma separated output and then copying to standard output gets the server's text format, tab separated and unquoted.

```console runnable
$ psql -w -X --csv -c "copy (select 1 as id, 'two words, with a comma' as note) to stdout"
1	two words, with a comma
```

The way to get comma separated output out of a copy is to ask the copy for it, which is an option of the statement and not a setting of the client. The module on [[loading-and-unloading-data]] is where those options live.

```console runnable
$ psql -w -X --csv -c "copy (select 1 as id, 'two words, with a comma' as note) to stdout with (format csv)"
1,"two words, with a comma"
```

So there are two ways to produce a comma separated file and they are not the same mechanism. The client's format is a presentation setting applied to a result the client already holds, and it is for a report. The copy option is part of a statement that runs in the server, and it is the one for a file that has to be loaded back.

## A pivot in the client

The last of the printing commands is not a format but a rearrangement. It takes a three-column result and prints the first column down the side, the second across the top and the third in the cells, all of it in the client with one query sent.

```console runnable
$ printf '%s\n' "select region, quarter, amount from app.sales order by 1, 2 \crosstabview" | psql -w -X
 region | q1 | q2 
--------+----+----
 north  | 10 | 20
 south  | 30 | 40
(2 rows)
```

Given column names it uses those instead, in the order given, which is how the same result is pivoted the other way round without touching the query.

```console runnable
$ printf '%s\n' "select region, quarter, amount from app.sales order by 1, 2 \crosstabview quarter region amount" | psql -w -X
 quarter | north | south 
---------+-------+-------
 q1      |    10 |    30
 q2      |    20 |    40
(2 rows)
```

A result with fewer than three columns has nothing to pivot and says so.

```console runnable
$ printf '%s\n' "select region, amount from app.sales order by 1 \crosstabview" | psql -w -X
\crosstabview: query must return at least three columns
```

## The same job in MySQL

The MySQL client draws the distinction psql does not: it has an interactive mode and a batch mode, and which one it is in decides the default format. At a terminal it boxes the result. Here there is no terminal, so the boxed form has to be asked for.

```console runnable
$ mysql -t shopof -e "select * from items order by id"
+----+------+-------------------------+------------+
| id | sku  | note                    | price      |
+----+------+-------------------------+------------+
|  1 | AA-1 | plain                   |       4.50 |
|  2 | BB-2 | two words, with a comma |      19.00 |
|  3 | CC-3 | NULL                    | 1234567.89 |
+----+------+-------------------------+------------+
```

Without that option the default in batch mode is tab separated with a header, which is the unaligned format of psql with the separator already set to a tab and no way to spell nine formats.

```console runnable
$ mysql shopof -e "select * from items order by id"
id	sku	note	price
1	AA-1	plain	4.50
2	BB-2	two words, with a comma	19.00
3	CC-3	NULL	1234567.89
```

The header comes off with a short option, or with the long one that says what it means.

```console runnable
$ mysql -N shopof -e "select * from items order by id"
1	AA-1	plain	4.50
2	BB-2	two words, with a comma	19.00
3	CC-3	NULL	1234567.89
```

```console runnable
$ mysql --column-names=0 shopof -e "select id from items where id = 1"
1
```

The expanded display is spelled two ways and they are not the same thing. A capital G at the end of a statement, in place of the semicolon, prints that statement's result one field per line. It is part of the statement rather than a setting.

```console runnable
$ mysql shopof -e "select * from items where id = 2\G"
*************************** 1. row ***************************
   id: 2
  sku: BB-2
 note: two words, with a comma
price: 19.00
```

The option form sets it for the whole invocation, which is the one to use when every result in a script should be vertical.

```console runnable
$ mysql --vertical shopof -e "select id, sku from items where id = 1"
*************************** 1. row ***************************
 id: 1
sku: AA-1
```

There are two markup options and both are one-shot formats rather than settings. The HTML one writes the whole table on one line and does not end that line with a newline, which an echo after it makes visible and which anything appending several of these to a file has to allow for.

```console runnable
$ mysql -H shopof -e "select id, sku from items where id = 1"; echo "[end of output]"
<TABLE BORDER=1><TR><TH>id</TH><TH>sku</TH></TR><TR><TD>1</TD><TD>AA-1</TD></TR></TABLE>[end of output]
```

The XML one is the only machine-readable format of the two engines that carries the statement as well as the result, which is useful and also means the text of the statement appears in the output complete with the newline the client appended to it.

```console runnable
$ mysql -X shopof -e "select id, sku from items where id = 1"
<?xml version="1.0"?>

<resultset statement="select id, sku from items where id = 1
" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <row>
	<field name="id">1</field>
	<field name="sku">AA-1</field>
  </row>
</resultset>
```

Where the two clients differ most is a null. MySQL prints the four letters in every format, which is the same text a string holding those four letters would print, so a batch reader cannot tell them apart and psql's null setting has no equivalent.

```console runnable
$ mysql -t shopof -e "select note from items where id = 3"
+------+
| note |
+------+
| NULL |
+------+
```

```console runnable
$ mysql -NB shopof -e "select note from items where id = 3"
NULL
```

The escaping is the other difference, and it is the one that bites. In batch mode MySQL escapes a tab and a newline inside a value so that one row is always one line and one field is always one field, which means a value is not the bytes it holds.

```console runnable
$ mysql -NB shopof -e "select concat('a', char(9), 'b') as tabbed"
a\tb
```

Turning that off is one option, and what it produces is a real tab inside a value in a tab separated stream, which is exactly the ambiguity the escaping existed to avoid. The module on [[from-application-code]] is the argument for not parsing either of them.

```console runnable
$ mysql -NB --raw shopof -e "select concat('a', char(9), 'b') as tabbed"
a	b
```

```console runnable
$ mysql -NB shopof -e "select concat('one', char(10), 'two') as twolines"
one\ntwo
```

There is no thousands separator setting at all, which fits a client whose output is mostly consumed by other programs.

```console runnable
$ mysql -t shopof -e "select 1234567.89 as n"
+------------+
| n          |
+------------+
| 1234567.89 |
+------------+
```

## And in SQLite

The SQLite shell has the richest set of formats of the three and the plainest way of asking for them. The mode command takes fifteen values and names them all when given a wrong one.

```console runnable
$ sqlite3 shop.db ".mode nosuch" "select 1;"
Error: mode should be one of: ascii box column csv html insert json line list markdown qbox quote table tabs tcl
```

The default is the list mode, which is the unaligned format with a vertical bar between the fields.

```console runnable
$ sqlite3 shop.db ".mode list" "select * from items order by id;"
1|AA-1|plain|4.5
2|BB-2|two words, with a comma|19.0
3|CC-3||1234567.89
```

The comma separated mode quotes the value with the comma in it, exactly as psql does.

```console runnable
$ sqlite3 shop.db ".mode csv" "select * from items order by id;"
1,AA-1,plain,4.5
2,BB-2,"two words, with a comma",19.0
3,CC-3,,1234567.89
```

The quoted mode is the one neither of the other clients has, and it is the useful one: every value is printed as the SQL literal it would be written as, so a null is the word and a string is quoted and a number is not. It also prints the stored value rather than a rounded one, which is why the price appears here with the full binary floating point expansion the module on [[data-types]] explains.

```console runnable
$ sqlite3 shop.db ".mode quote" "select * from items order by id;"
1,'AA-1','plain',4.5
2,'BB-2','two words, with a comma',19.0
3,'CC-3',NULL,1234567.88999999989
```

The line mode is the expanded display, one field per line.

```console runnable
$ sqlite3 shop.db ".mode line" "select * from items where id = 2;"
   id = 2
  sku = BB-2
 note = two words, with a comma
price = 19.0
```

The column mode is the aligned format, and the widths can be set per column rather than computed.

```console runnable
$ sqlite3 shop.db ".mode column" "select id, sku, price from items order by id;"
id  sku   price     
--  ----  ----------
1   AA-1  4.5       
2   BB-2  19.0      
3   CC-3  1234567.89
```

```console runnable
$ sqlite3 shop.db ".mode column" ".width 4 10" "select id, sku from items where id = 1;"
id    sku       
----  ----------
1     AA-1      
```

The markup modes are the ones to copy out of. The markdown one produces a table that a documentation file will render.

```console runnable
$ sqlite3 shop.db ".mode markdown" "select id, sku from items order by id;"
| id | sku  |
|----|------|
| 1  | AA-1 |
| 2  | BB-2 |
| 3  | CC-3 |
```

The HTML one prints the rows and not the surrounding table element, which is the opposite choice from both of the other clients and means the output is meant to be pasted inside a table you wrote yourself.

```console runnable
$ sqlite3 shop.db ".mode html" "select id, sku from items where id = 1;"
<TR><TD>1</TD>
<TD>AA-1</TD>
</TR>
```

The insert mode is the one with no equivalent anywhere else: it prints each row as an insert statement for a named table, which turns a query into a loadable file without a dump utility, as the module on [[backup-and-restore]] notes.

```console runnable
$ sqlite3 shop.db ".mode insert newitems" "select * from items where id = 1;"
INSERT INTO newitems VALUES(1,'AA-1','plain',4.5);
```

The JSON mode prints the result as an array of objects with the column names as keys, and a null as the JSON null rather than as a word, which makes it the only format in this lesson that is unambiguous about a null. The module on [[json-and-documents]] is about the type rather than the format.

```console runnable
$ sqlite3 shop.db ".mode json" "select id, sku, note from items order by id;"
[{"id":1,"sku":"AA-1","note":"plain"},
{"id":2,"sku":"BB-2","note":"two words, with a comma"},
{"id":3,"sku":"CC-3","note":null}]
```

The tabs mode is the tab separated one, and a byte dump is the way to prove there is a real tab in there and nothing else.

```console runnable
$ sqlite3 shop.db ".mode tabs" "select id, sku from items where id = 1;" | od -c | head -2
0000000   1  \t   A   A   -   1  \n
0000007
```

The decorations are three separate commands rather than one with names. The header is off by default, which is the opposite of both other clients.

```console runnable
$ sqlite3 shop.db ".headers on" ".mode list" "select id, sku from items where id = 1;"
id|sku
1|AA-1
```

The separator is its own command, and it is the column separator rather than a format of its own.

```console runnable
$ sqlite3 shop.db ".mode list" ".separator ';'" "select id, sku from items where id = 1;"
1;AA-1
```

What a null prints as is a command too, and this is the one place the SQLite shell matches psql rather than MySQL, since the default is the empty string and anything a person will read should set it.

```console runnable
$ sqlite3 shop.db ".nullvalue (null)" ".mode list" "select id, note from items where id = 3;"
3|(null)
```

And the whole set is one command, like psql's, with twelve settings rather than twenty-two and the current output file at the end of it.

```console runnable
$ sqlite3 shop.db ".show"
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
    filename: shop.db
```

## What to remember

Everything in this lesson happens in the client, so nothing here changes what the server sends or what it costs.

The settings command with no argument lists all twenty-two, and with a name and no value it reports that one setting rather than changing it.

The boolean settings are the exception to that: given no value they toggle, so running one twice puts it back where it was.

Four settings have a single-letter command, and those always toggle: the aligned and unaligned pair, tuples-only, the HTML format, and the expanded display.

There are nine formats, and giving the format setting a wrong value is the quickest way to see their names.

The comma separated format quotes a value containing the separator and the unaligned format does not, which is the whole reason not to build a comma separated file by setting the field separator to a comma.

A field separator does nothing while the format is aligned, because the aligned format has a frame instead.

The wrapped format folds a value too wide for the width and marks both sides of the break with a dot.

The expanded display set to automatic uses the ordinary layout when a row fits and the expanded one when it does not, which is the setting to leave on.

The tuples-only setting removes the header, the footer and the title in one go, and is what most people mean when they turn the footer off.

The null setting defaults to the empty string, so by default a null and an empty string look exactly the same.

A copy statement formats its rows in the server and ignores every setting here, so comma separated output from a copy comes from an option of the statement.

The timing line is measured in the client, which means it includes the network and the formatting as well as the server.

The pivot command rearranges a three-column result in the client, and takes column names when the default choice of rows and columns is the wrong way round.

MySQL decides its default format by whether it has a terminal, prints a null as four letters in every format, and escapes a tab and a newline in batch mode unless told not to.

The SQLite shell has fifteen modes, two of which no other client has: one that prints every value as a SQL literal and one that prints each row as an insert statement.

```quiz
id: of-q1
question: What does the pset command with no argument at all do?
options:
  - text: Prints all twenty-two printing settings and their current values
    correct: true
    explain: It is the listing, and reading it once is the fastest way to learn what the client can be told to do.
  - text: Resets every printing setting to its default
    why: Nothing in the command resets anything. There is no reset form at all.
  - text: Prints only the settings that have been changed in this session
    why: It prints all of them, defaults included.
  - text: Reports the current format, since that is the setting most people want
    why: Reporting one setting needs that setting named.
```

```quiz
id: of-q2
question: The pset command given the name of a setting and no value does one of two things. Which?
options:
  - text: It reports the setting, unless the setting is a boolean, in which case it toggles it
    correct: true
    explain: Border, format, columns and the line style report. Expanded, tuples-only and the pager toggle, which is the same trap the single-letter commands have.
  - text: It always reports the setting without changing it
    why: The boolean settings toggle instead, which is how a script accidentally turns the expanded display on.
  - text: It always toggles, and a value is needed to report
    why: Asking for the border or the format or the width reports it and changes nothing.
  - text: It clears the setting and lets the client choose again
    why: Nothing clears a setting. The width reports as unset only if it was never given a value.
```

```quiz
id: of-q3
question: Which of these produces a file in which a value containing a comma is still one field?
options:
  - text: The comma separated format, because it quotes a value containing the separator
    correct: true
    explain: That is the whole difference between it and the unaligned format with the separator set to a comma, which writes the comma bare and turns one row into two fields downstream.
  - text: The unaligned format with the field separator set to a comma
    why: It writes the value exactly as it is, comma included, with no quoting at all.
  - text: The aligned format with the field separator set to a comma
    why: The separator does nothing while the format is aligned, so the output still has its frame.
  - text: Any of them, since the client quotes a value containing the separator whatever the format
    why: Only the comma separated format quotes. The others write the value as it stands.
```

```quiz
id: of-q4
question: A command line sets the field separator to a comma and nothing else. What comes out?
options:
  - text: The ordinary aligned table, because the separator applies to the unaligned formats only
    correct: true
    explain: The separator is silently ignored while the format has a frame, which is why the three-option incantation needs the unaligned option as well as the separator.
  - text: Comma separated rows with a header
    why: That needs the format changed as well. A separator on its own changes nothing.
  - text: An error saying the separator cannot be used with the aligned format
    why: There is no error. The setting is accepted and has no effect.
  - text: The aligned table with commas in place of the vertical bars
    why: The frame characters come from the line style and the border, not from the field separator.
```

```quiz
id: of-q5
question: The expanded display is set to its automatic value. When does the client print one record at a time?
options:
  - text: When the row is wider than the target width, and the ordinary layout when it fits
    correct: true
    explain: That is what makes it the value to leave on, since the decision is made per result rather than by hand.
  - text: Always, since automatic means the expanded display is on
    why: Automatic means the client chooses. A row that fits is printed as an ordinary table.
  - text: When the result has more than one row
    why: The number of rows has nothing to do with it. The width does.
  - text: Only when there is no terminal, since the client cannot measure the width
    why: Without a terminal the width comes from the width setting, and the same rule applies.
```

```quiz
id: of-q6
question: What does turning the tuples-only setting on remove?
options:
  - text: The header, the footer and the title, all three
    correct: true
    explain: It is the one setting to reach for when only the data is wanted, rather than turning the header and the footer off one at a time.
  - text: The footer only, which is what the footer setting also does
    why: The footer setting does exactly that. The tuples-only one does more.
  - text: The header only
    why: It takes the footer and the title with it.
  - text: The frame, so the output becomes unaligned
    why: The frame is the border setting, and the shape is the format. Neither changes.
```

```quiz
id: of-q7
question: A psql invocation asks for comma separated output and then runs a copy of two columns to standard output. What does it print?
options:
  - text: The server text format, tab separated and unquoted, because the copy formatted its own rows
    correct: true
    explain: A copy formats in the server, so no client setting applies to it. Comma separated output from a copy has to be asked for in the statement.
  - text: Comma separated output with the value containing a comma quoted
    why: That is what the statement produces only when the statement itself asks for the comma separated format.
  - text: Comma separated output with nothing quoted
    why: The client did not format these rows at all, so neither the separator nor the quoting came from it.
  - text: An error, since a copy cannot be used with the comma separated format
    why: The two do not interact. The setting is simply ignored.
```

```quiz
id: of-q8
question: In batch mode the MySQL client reads a value holding a tab. What reaches standard output?
options:
  - text: A backslash and the letter t, unless the raw option turns the escaping off
    correct: true
    explain: The escaping exists so that one row is always one line and one field is always one field, which means a value in batch mode is not the bytes it holds.
  - text: The tab itself, since batch mode does no processing
    why: That is what the raw option gives. The default escapes it.
  - text: The value quoted, the way the comma separated format quotes
    why: MySQL has no quoting in batch mode. It escapes instead.
  - text: An error, since a tab cannot appear in tab separated output
    why: The value is printed happily, with the tab escaped.
```

```quiz
id: of-q9
question: Which SQLite mode prints each value as the SQL literal it would be written as?
options:
  - text: The quoted mode, which writes a string in quotes, a null as the word and a number bare
    correct: true
    explain: It is the only format in the lesson that is unambiguous about both a null and a string, and it prints the stored number rather than a rounded one.
  - text: The insert mode, which is the one for literals
    why: That one writes whole insert statements, which is useful for a different job.
  - text: The list mode, since it writes the values with no decoration
    why: It writes them bare, so a null and an empty string look the same.
  - text: The JSON mode, since JSON has literals of its own
    why: Its literals are JSON rather than SQL, which is a different syntax with different rules about quoting.
```

```task
id: of-formats
title: Four formats and a null
folder: /home/learner/lab/of-fmt
timeout: 300
setup: |
  mkdir -p /home/learner/lab/of-fmt
  rm -f /home/learner/lab/of-fmt/nine.txt /home/learner/lab/of-fmt/csv.txt /home/learner/lab/of-fmt/unaligned.txt /home/learner/lab/of-fmt/nulls.txt
goal: |
  Build a cluster on port 6060 whose socket lives in the task folder, and give it a table called items of three columns holding three rows, one of which has a value containing a comma and one of which has a null in the third column.

  Then produce four files:

  1. `nine.txt` -- what the client says when the format setting is given a value that is not one of the nine
  2. `csv.txt` -- the three rows in the comma separated format, header included
  3. `unaligned.txt` -- the same three rows with the tuples-only, unaligned and comma separator options on the command line, which is the form that gets the comma wrong
  4. `nulls.txt` -- the third column of the row whose third column is null, printed with the null setting set to the five characters that spell null in brackets, with no header and no frame
hints:
  - 'A wrong value for the format setting is not an error that stops anything, so the message has to be captured from the output of the command that sets it.'
  - 'The comma separated format has a command line option of its own, which is shorter than setting it.'
  - 'The three options are the tuples-only one, the unaligned one and the field separator one, each a single letter.'
  - 'A setting command confirms itself on standard output, which the quiet option suppresses.'
solution: |
  cd /home/learner/lab/of-fmt
  rm -f nine.txt csv.txt unaligned.txt nulls.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6060" "unix_socket_directories = '/home/learner/lab/of-fmt'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/of-fmt
  export PGPORT=6060
  export PGDATABASE=postgres
  psql -w -X -q -c "create table items (id int, sku text, note text)"
  psql -w -X -q -c "insert into items values (1, 'AA-1', 'plain'), (2, 'BB-2', 'two words, with a comma'), (3, 'CC-3', null)"
  psql -w -X -c "\pset format nosuch" > nine.txt 2>&1
  psql -w -X --csv -c "select * from items order by id" > csv.txt
  psql -w -X -t -A -F, -c "select * from items order by id" > unaligned.txt
  psql -w -X -q -c "\pset null '(null)'" -t -A -c "select note from items where id = 3" > nulls.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "The nine formats are named"
    run: cd /home/learner/lab/of-fmt && test -s nine.txt && cat nine.txt
    expect: |
      \pset: allowed formats are aligned, asciidoc, csv, html, latex, latex-longtable, troff-ms, unaligned, wrapped
  - name: "The comma separated format quotes the value with the comma"
    run: cd /home/learner/lab/of-fmt && test -s csv.txt && cat csv.txt
    expect: |
      id,sku,note
      1,AA-1,plain
      2,BB-2,"two words, with a comma"
      3,CC-3,
  - name: "The unaligned form does not"
    run: cd /home/learner/lab/of-fmt && test -s unaligned.txt && cat unaligned.txt
    expect: |
      1,AA-1,plain
      2,BB-2,two words, with a comma
      3,CC-3,
  - name: "The null has a display of its own"
    run: cd /home/learner/lab/of-fmt && test -s nulls.txt && cat nulls.txt
    expect: |
      (null)
```

```task
id: of-decorations
title: The same two rows, four ways
folder: /home/learner/lab/of-dec
timeout: 300
setup: |
  mkdir -p /home/learner/lab/of-dec
  rm -f /home/learner/lab/of-dec/narrow.txt /home/learner/lab/of-dec/wide.txt /home/learner/lab/of-dec/onlyrows.txt /home/learner/lab/of-dec/seps.txt
goal: |
  Build a cluster on port 6061 whose socket lives in the task folder, and give it a table called items of three columns holding two rows, the third column being a numeric with two decimal places.

  Then print the same rows four ways, with every setting confirmation suppressed:

  1. `narrow.txt` -- all three columns of the first row with the full border and the expanded display set to automatic and the target width set to twelve, so the client chooses one record at a time
  2. `wide.txt` -- the same row with the same border and the same automatic setting and no width set at all, so the client chooses the ordinary table
  3. `onlyrows.txt` -- the id and the sku of both rows in the unaligned format with nothing but the data
  4. `seps.txt` -- the same two columns and rows again, unaligned and data only, with both the field separator and the record separator set to a semicolon
hints:
  - 'The expanded display has a value that means let the client decide, and the border has a value that draws a full frame.'
  - 'The width is a setting of its own, and leaving it out is what makes the second file different from the first.'
  - 'Nothing but the data is one setting rather than two.'
  - 'The field separator and the record separator are two settings, and both are set the same way.'
solution: |
  cd /home/learner/lab/of-dec
  rm -f narrow.txt wide.txt onlyrows.txt seps.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6061" "unix_socket_directories = '/home/learner/lab/of-dec'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/of-dec
  export PGPORT=6061
  export PGDATABASE=postgres
  psql -w -X -q -c "create table items (id int, sku text, price numeric(10,2))"
  psql -w -X -q -c "insert into items values (1, 'AA-1', 4.50), (2, 'BB-2', 19.00)"
  psql -w -X -q -c "\pset border 2" -c "\pset columns 12" -c "\x auto" -c "select * from items where id = 1" > narrow.txt
  psql -w -X -q -c "\pset border 2" -c "\x auto" -c "select * from items where id = 1" > wide.txt
  psql -w -X -q -c "\pset format unaligned" -c "\pset tuples_only on" -c "select id, sku from items order by id" > onlyrows.txt
  psql -w -X -q -c "\pset format unaligned" -c "\pset fieldsep ';'" -c "\pset recordsep ';'" -c "\pset tuples_only on" -c "select id, sku from items order by id" > seps.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "A row too wide is printed as a record"
    run: cd /home/learner/lab/of-dec && test -s narrow.txt && cat narrow.txt
    expect: |
      +-[ RECORD 1 ]-+
      | id    | 1    |
      | sku   | AA-1 |
      | price | 4.50 |
      +-------+------+
  - name: "A row that fits is printed as a table"
    run: cd /home/learner/lab/of-dec && test -s wide.txt && cat wide.txt
    expect: |
      +----+------+-------+
      | id | sku  | price |
      +----+------+-------+
      |  1 | AA-1 |  4.50 |
      +----+------+-------+
      (1 row)
  - name: "Nothing but the data"
    run: cd /home/learner/lab/of-dec && test -s onlyrows.txt && cat onlyrows.txt
    expect: |
      1|AA-1
      2|BB-2
  - name: "Both separators changed"
    run: cd /home/learner/lab/of-dec && test -s seps.txt && cat seps.txt
    expect: |
      1;AA-1;2;BB-2
```

```task
id: of-clients
title: A comma and a null in three clients
folder: /home/learner/lab/of-cli
timeout: 300
setup: |
  mkdir -p /home/learner/lab/of-cli
  rm -f /home/learner/lab/of-cli/pg.csv /home/learner/lab/of-cli/my.txt /home/learner/lab/of-cli/sq.txt /home/learner/lab/of-cli/tabs.txt
goal: |
  Put the same two rows in three places: a cluster on port 6062 whose socket lives in the task folder, a MySQL database called shopoft on the course server, and a SQLite file called shop.db in the task folder. Each has a table called items of two columns, an integer and a text, holding one row whose text contains a comma and one row whose text is null.

  Then produce four files:

  1. `pg.csv` -- both rows from Postgres in the comma separated format, header included
  2. `my.txt` -- both rows from MySQL with no header and no frame, passed through a command that shows the tabs and the line ends
  3. `sq.txt` -- both rows from SQLite in the mode that prints every value as the SQL literal it would be written as
  4. `tabs.txt` -- a one-field MySQL result holding the letter a and a tab and the letter b, with no header and no frame, twice and in this order, first with the default escaping and then with it turned off, both passed through the same command that shows the tabs
hints:
  - 'The MySQL database has to be dropped before it is created again, or a second run of the solution fails.'
  - 'No header and no frame is two single-letter options in MySQL, or one of each.'
  - 'A command that shows tabs as a caret and a letter and line ends as a dollar is one option of the command that prints a file.'
  - 'A tab inside a value can be built with the function that turns a number into a character.'
solution: |
  cd /home/learner/lab/of-cli
  rm -f pg.csv my.txt sq.txt tabs.txt p.log shop.db
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6062" "unix_socket_directories = '/home/learner/lab/of-cli'" "listen_addresses = ''" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/of-cli
  export PGPORT=6062
  export PGDATABASE=postgres
  psql -w -X -q -c "create table items (id int, note text)"
  psql -w -X -q -c "insert into items values (2, 'two words, with a comma'), (3, null)"
  mysql -e "drop database if exists shopoft"
  mysql -e "create database shopoft"
  mysql shopoft -e "create table items (id int, note text)"
  mysql shopoft -e "insert into items values (2, 'two words, with a comma'), (3, null)"
  sqlite3 shop.db "create table items (id integer, note text);"
  sqlite3 shop.db "insert into items values (2, 'two words, with a comma'), (3, null);"
  psql -w -X --csv -c "select * from items order by id" > pg.csv
  mysql -NB shopoft -e "select * from items order by id" | cat -A > my.txt
  sqlite3 shop.db ".mode quote" "select * from items order by id;" > sq.txt
  mysql -NB shopoft -e "select concat('a', char(9), 'b') as tabbed" | cat -A > tabs.txt
  mysql -NB --raw shopoft -e "select concat('a', char(9), 'b') as tabbed" | cat -A >> tabs.txt
  pg_ctl -D p -m fast stop > /dev/null
checks:
  - name: "Postgres quotes the comma and prints the null as nothing"
    run: cd /home/learner/lab/of-cli && test -s pg.csv && cat pg.csv
    expect: |
      id,note
      2,"two words, with a comma"
      3,
  - name: "MySQL separates with a tab and prints the null as a word"
    run: cd /home/learner/lab/of-cli && test -s my.txt && cat my.txt
    expect: |
      2^Itwo words, with a comma$
      3^INULL$
  - name: "SQLite prints both as SQL literals"
    run: cd /home/learner/lab/of-cli && test -s sq.txt && cat sq.txt
    expect: |
      2,'two words, with a comma'
      3,NULL
  - name: "The MySQL escaping, on and off"
    run: cd /home/learner/lab/of-cli && test -s tabs.txt && cat tabs.txt
    expect: |
      a\tb$
      a^Ib$
```
