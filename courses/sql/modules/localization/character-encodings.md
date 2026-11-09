---
id: character-encodings
title: "Character encodings"
summary: "An encoding is the rule that turns characters into bytes. A PostgreSQL cluster has one per database, fixed at creation, and every client session has its own, changeable at any moment, and the server converts between them on every row in both directions. This lesson reads both settings, measures one character in characters and bytes and bits, watches the conversion happen on the wire with od, and collects the two errors it can fail with - a byte sequence that is not valid input, and a character that has no equivalent in the target. It then creates a database in LATIN1 to see the same work from the other side, and spends a section on SQL_ASCII, which performs no conversion and validates nothing, and is the reason some databases hold the same word in three incompatible spellings."
minutes: 45
objectives:
  - Read the server encoding of a database and the client encoding of a session
  - Measure one character in characters, bytes and bits, and print the bytes
  - Watch the client conversion happen, and read the bytes that arrive
  - Tell the invalid byte sequence error from the no equivalent error
  - Load a file whose bytes are in another encoding
  - Create a database in another encoding and find what it refuses
  - Explain what SQL_ASCII does and how to tell you are in one
sources:
  - title: "PostgreSQL character set support"
    url: https://www.postgresql.org/docs/18/multibyte.html
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
resources:
  - kind: reference
    title: "PostgreSQL CREATE DATABASE"
    url: https://www.postgresql.org/docs/18/sql-createdatabase.html
  - kind: reference
    title: "MySQL character sets and collations"
    url: https://dev.mysql.com/doc/refman/8.4/en/charset.html
  - kind: reference
    title: "SQLite PRAGMA encoding"
    url: https://www.sqlite.org/pragma.html#pragma_encoding
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A character is an idea. The letter e with an acute accent is a character, and so is the Polish L with a stroke, and so is a grinning face. A byte is a number from zero to two hundred and fifty-five. An encoding is the rule that turns the first into the second, and back.

PostgreSQL applies that rule in two places, and they are allowed to disagree. Each database has a **server encoding**, chosen when the database is created and unchangeable afterwards, which decides the bytes on disk. Each session has a **client encoding**, which you may change as often as you like, and which decides the bytes on the wire. When they differ the server converts, on every value, in both directions, and that conversion can fail in two distinct ways which this lesson will make you able to tell apart on sight.

One convention before starting. This lesson never prints a non-ASCII character. It writes them as Unicode escapes going in and prints bytes, code points and lengths coming out, because a character printed through a database driver, a terminal emulator and a font tells you almost nothing about what is stored - and when you are debugging an encoding problem for real, the thing you need is the bytes. So the letter e with an acute accent is written as the escape for its code point, and read back as hexadecimal.

## What the server stores and what the client sends

Start with the database you are in. Three of its properties are in `pg_database`, and they were all settled by `initdb` when the sandbox was built.
```console runnable
$ psql -tA -F '|' -c "select current_database(), pg_encoding_to_char(encoding), datlocprovider, datcollate from pg_database where datname = current_database()"
learner|UTF8|c|C.UTF-8
```
Four values. The database is `learner`. Its encoding is `UTF8`, the Unicode encoding that represents every character in one to four bytes. Its locale provider is `c`, meaning the C library's own locale machinery rather than ICU, which the next lessons in this module take apart. And its collate setting is `C.UTF-8`, which is the locale that decides sorting and case rules.

The encoding also has a settings-shaped face, which is the one most tools read.
```console runnable
$ psql -c "show server_encoding"
 server_encoding
-----------------
 UTF8
(1 row)
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name in ('server_encoding', 'client_encoding') order by name"
client_encoding|UTF8|user
server_encoding|UTF8|internal
```
`show server_encoding` prints `UTF8`, and the `pg_settings` rows add the part that matters: the `context` column. `client_encoding` has context `user`, which means any session can change it at any time. `server_encoding` has context `internal`, which means it was fixed when the software or the database was built and no statement can move it.

Try anyway, because the error is worth knowing by sight.
```console runnable
$ psql -c "set server_encoding to 'LATIN1'" 2>&1 | head -2
ERROR:  parameter "server_encoding" cannot be changed
```
`parameter "server_encoding" cannot be changed`. That is the whole message - no detail and no hint, because there is nothing to suggest. The server encoding of a database is decided by `CREATE DATABASE` and the only way to change it is to create another database and move the data, which the last section of this lesson does.

The client side has a function of its own, and a backslash command in psql.
```console runnable
$ psql -tA -c "select pg_client_encoding()"
UTF8
```
`UTF8` again, which is why nothing has gone wrong yet: the client and the server agree, so the conversion is the identity and you could believe encodings do not exist.

How many encodings are there to choose from? They are numbered, and the two functions convert between the numbers and the names.
```console runnable
$ psql -tA -c "select count(*) from (select pg_encoding_to_char(i) e from generate_series(0, 50) i) t where e <> ''"
42
$ psql -tA -F '|' -c "select i, pg_encoding_to_char(i) from generate_series(0, 9) i"
0|SQL_ASCII
1|EUC_JP
2|EUC_CN
3|EUC_KR
4|EUC_TW
5|EUC_JIS_2004
6|UTF8
7|MULE_INTERNAL
8|LATIN1
9|LATIN2
```
Forty-two, numbered from zero. Number zero is `SQL_ASCII`, which has a section of its own below. Numbers one to five are the East Asian EUC family. Number six is `UTF8`, the only one of the forty-two that can hold every character. Number eight is `LATIN1`, also called ISO 8859-1, a single-byte encoding covering western European languages, which this lesson uses as the foil because it is small enough to run out of.

The reverse function takes a name. It is more forgiving than you might expect, and it has one answer for nonsense.
```console runnable
$ psql -tA -F '|' -c "select pg_char_to_encoding('UTF8'), pg_char_to_encoding('LATIN1'), pg_char_to_encoding('SQL_ASCII'), pg_char_to_encoding('UTF-8'), pg_char_to_encoding('nonsense')"
6|8|0|6|-1
```
`UTF8` is six and `UTF-8` is also six, so the hyphen is accepted as an alias. `LATIN1` is eight and `SQL_ASCII` is zero. And a name that is not an encoding returns minus one rather than raising - which matters if you are validating a user-supplied encoding name, because the failure is a value you have to check for rather than an exception that will stop you.

## One character, several numbers

Now a single character, written as the Unicode escape for code point U+00E9. The `U&` prefix on a string literal makes the backslash escapes inside it mean code points.
```console runnable
$ psql -tA -F '|' -c "select length(U&'\00E9'), octet_length(U&'\00E9'), bit_length(U&'\00E9'), ascii(U&'\00E9')"
1|2|16|233
```
Four numbers for one character. `length` is 1, because the database counts characters and this is one character. `octet_length` is 2, because in UTF-8 this character is two bytes. `bit_length` is 16, which is the same fact in bits. And `ascii` is 233, which is the code point - the function is badly named, since it returns the Unicode code point rather than anything to do with ASCII, and only agrees with ASCII for the first 128 characters.

The pair to hold on to is 1 and 2. In UTF-8, `length` and `octet_length` are different numbers, and the one your `varchar(10)` limits is `length`. A column declared `varchar(10)` holds ten characters, which may be forty bytes.

Those are numbers about the character. Now the bytes themselves.
```console runnable
$ psql -tA -F '|' -c "select to_hex(ascii(U&'\00E9')), encode(convert_to(U&'\00E9', 'UTF8'), 'hex'), encode(convert_to(U&'\00E9', 'LATIN1'), 'hex')"
e9|c3a9|e9
```
Three hexadecimal strings, and the difference between them is the entire subject. The code point in hex is `e9`, which is 233. Encoded as UTF-8 the character is two bytes, `c3 a9`. Encoded as LATIN1 it is one byte, `e9`.

So `e9` appears twice with two different meanings: once as the number of the character, and once as the LATIN1 byte for it. That coincidence is not an accident - LATIN1 was built so that its bytes are the first 256 Unicode code points - and it is the single most effective generator of encoding confusion in the world, because a LATIN1 byte and a Unicode code point look identical up to 255 and then stop.

`convert_to` goes from text to bytes in a named encoding. `convert_from` goes the other way, and the round trip proves the three spellings are one character.
```console runnable
$ psql -tA -F '|' -c "select U&'\00E9' = chr(233), U&'\00E9' = convert_from('\xc3a9'::bytea, 'UTF8'), U&'\00E9' = convert_from('\xe9'::bytea, 'LATIN1')"
t|t|t
```
Three trues. `chr(233)` builds the character from its code point. `convert_from` of the two UTF-8 bytes read as UTF-8 gives the same character. And `convert_from` of the one byte `e9` read as LATIN1 also gives the same character. Same character, three ways of writing it down, and the comparison is on characters so all three are equal.

Put it in a word, so that the counting has something to count.
```console runnable
$ psql -tA -F '|' -c "select length(U&'\00E9lan'), octet_length(U&'\00E9lan'), encode(convert_to(U&'\00E9lan', 'UTF8'), 'hex')"
4|5|c3a96c616e
```
Four characters, five bytes, and the bytes spelled out: `c3a9` for the accented letter and then `6c`, `61`, `6e` for the l, a and n, which are ASCII and one byte each. That is the property that made UTF-8 win: every ASCII character is one byte with the same value it has in ASCII, so a file of plain English is byte-for-byte identical in ASCII and in UTF-8.

The widest characters take four bytes. Code points above U+FFFF need the longer escape form, with a plus and six digits.
```console runnable
$ psql -tA -F '|' -c "select length(U&'\+01F600'), octet_length(U&'\+01F600'), ascii(U&'\+01F600'), encode(convert_to(U&'\+01F600', 'UTF8'), 'hex')"
1|4|128512|f09f9880
```
One character, four bytes, code point 128512, and the four bytes are `f0 9f 98 80`. This is the character that breaks systems built before 2010, and the next section but one shows MySQL doing exactly that.

Since one character can be several bytes, every string function has to decide which it counts in. They are not consistent, and the difference is a real source of corruption.
```console runnable
$ psql -tA -F '|' -c "select encode(convert_to(substring(U&'\00E9lan' from 1 for 1), 'UTF8'), 'hex'), encode(substring(convert_to(U&'\00E9lan', 'UTF8') from 1 for 1), 'hex')"
c3a9|c3
```
`substring` of the text, from 1 for 1, gives `c3a9` - the first character, both of its bytes. `substring` of the bytea, from 1 for 1, gives `c3` - the first byte, which is half a character and not valid UTF-8 on its own. Both functions are named `substring` and both are doing exactly what they say; the first operates on characters because its argument is `text` and the second operates on bytes because its argument is `bytea`. Cut a UTF-8 string with a byte-oriented tool and you get a broken byte in the middle of your data. [[data-types]] has the two types side by side.

The case functions and the comparison operators work on characters too, and both lean on the locale rather than on the encoding.
```console runnable
$ psql -tA -F '|' -c "select upper(U&'\00E9') = U&'\00C9', lower(U&'\00C9') = U&'\00E9', U&'\00E9' < 'f', U&'\00E9' > 'z'"
t|t|f|t
```
The first two are true: upper of the small accented e is the capital accented E, and lower of the capital is the small one, so the case rules know about this character. The last two say something less comfortable. The accented e is not less than `f`, and it is greater than `z`. Under the `C.UTF-8` locale the comparison is by code point, and 233 is above both 102 and 122, so the accented letter sorts after the whole alphabet. That is not a bug and it is not an encoding problem - it is a collation problem, and it is what the next lessons in this module are about.

## The conversion at the client

Everything so far has been inside the server. Now watch the bytes arrive. `od -c` prints what psql actually wrote to its standard output, one byte at a time, which is the only way to see this.
```console runnable
$ psql -tA -c "select U&'\00E9lan'" | od -c | head -2
0000000 303 251   l   a   n  \n
0000006
```
`303 251 l a n \n`. Those first two numbers are octal - `od -c` prints unprintable bytes in octal - and 303 octal is 0xc3, 251 octal is 0xa9. So the server sent the UTF-8 bytes, which is right, because the client encoding is UTF8.

Now change the client encoding for one session and look again.
```console runnable
$ psql -tA -c "set client_encoding to 'LATIN1'" -c "select U&'\00E9lan'" | od -c | head -2
0000000   S   E   T  \n 351   l   a   n  \n
0000011
```
`SET`, and then `351 l a n`. One byte where there were two, and 351 octal is 0xe9, the LATIN1 byte for the character. The stored data did not move. The server converted on the way out, because this session said it wanted LATIN1.

This is the mechanism behind every piece of mojibake you have ever seen. The database was right, the bytes were right for the encoding they were declared to be in, and something downstream read them as a different encoding. Notice also what the terminal did with those four bytes: it is a UTF-8 terminal, 0xe9 is not a valid UTF-8 sequence on its own, and the character simply vanished from the display.

LATIN1 holds 256 characters. Ask for one that is not among them.
```console runnable
$ psql -tA -c "set client_encoding to 'LATIN1'" -c "select U&'\0141'" 2>&1 | head -2
SET
ERROR:  character with byte sequence 0xc5 0x81 in encoding "UTF8" has no equivalent in encoding "LATIN1"
```
`character with byte sequence 0xc5 0x81 in encoding "UTF8" has no equivalent in encoding "LATIN1"`. Read that carefully, because it is one of the two errors in this subject and it names everything you need: the bytes, the encoding they are in now, and the encoding they could not be converted to. The character is U+0141, the Polish capital L with a stroke, and LATIN1 has no byte for it. There is nothing wrong with the data; there is something wrong with the request.

The client encoding can also be set before psql starts, from the environment.
```console runnable
$ PGCLIENTENCODING=LATIN1 psql -tA -F '|' -c "select pg_client_encoding(), current_setting('server_encoding')"
LATIN1|UTF8
$ psql -tA -c "select pg_client_encoding()"
UTF8
```
`LATIN1|UTF8` - the client encoding came from `PGCLIENTENCODING` and the server encoding is still `UTF8`. The next command, with no environment variable, is back to `UTF8`. This is per connection and nothing persists, which is worth knowing when a driver you did not write is producing mojibake: look for this variable, and for whatever the driver sets in its place.

Inside psql there is a backslash command for it, which both reports and sets.
```console runnable
$ printf '\\encoding\n\\encoding LATIN1\n\\encoding\n' | psql -q -tA
UTF8
LATIN1
```
Bare, it prints the current client encoding. With an argument it changes it, and the third line proves the change took. [[psql-in-depth]] has the rest of the backslash commands.

Now the input direction, which is where the other error lives. Send the server a single raw byte, 0xe9, in a string literal - `printf` can write that byte, which is why these two commands are piped in rather than passed with a flag.
```console runnable
$ printf "select octet_length('\351'), encode(convert_to('\351', 'UTF8'), 'hex');\n" | psql -tA -F '|' 2>&1 | head -2
ERROR:  invalid byte sequence for encoding "UTF8": 0xe9 0x27 0x29
```
`invalid byte sequence for encoding "UTF8": 0xe9 0x27 0x29`. That is the second of the two errors, and it means the opposite of the first one: these bytes are not valid in the encoding this session claims to be using. The session said UTF8, and 0xe9 on its own is not a valid UTF-8 sequence - in UTF-8 a byte in that range must be followed by a continuation byte, and the next byte was 0x27, the closing quote.

Notice that the server printed three bytes, not one. It shows you the bytes it was looking at when it gave up, which includes the ones after the offender. That is useful in a real diagnosis and confusing the first time, because 0x27 and 0x29 are the quote and the parenthesis from your own SQL and have nothing to do with your data.

The same byte, with the session telling the truth about what it is sending.
```console runnable
$ printf "set client_encoding to 'LATIN1';\nselect octet_length('\351'), encode(convert_to('\351', 'UTF8'), 'hex');\n" | psql -q -tA -F '|' 2>&1 | head -2
2|c3a9
```
`2|c3a9`. The byte 0xe9 arrived, the server read it as LATIN1 because that is what the session declared, converted it to the database's UTF8, and stored two bytes. One byte on the wire, two bytes on disk, one character either way. Nothing was lost and nothing had to be guessed, because the session said what it meant.

That is the whole discipline of this subject: declare the encoding of the bytes you are sending, and the server will do the conversion correctly. Guess, and you get one of the two errors - or worse, no error at all, which the SQL_ASCII section is about.

## A bad byte in a file

Files are where this actually happens. Build a two-line CSV whose second line holds that LATIN1 byte, and look at it with `od -c` before showing it to anything else.
```console runnable
$ cd /home/learner/lab/ce && printf 'ok,1\n\351lan,2\n' > words.csv && od -c words.csv | head -2
0000000   o   k   ,   1  \n 351   l   a   n   ,   2  \n
0000014
$ cd /home/learner/lab/ce && file words.csv
words.csv: ISO-8859 text
```
The file is fourteen bytes: `o k , 1 \n` then `351 l a n , 2 \n`. And `file` has a guess about it: `ISO-8859 text`. That guess is only a guess - it is pattern matching on byte ranges, there is no encoding declaration in a text file to read, and `file` will tell you a UTF-8 file with no accented characters in it is `ASCII text`. Treat it as a hint, never as an answer.

Load it into a table with the client-side copy command, saying nothing about the encoding.
```console runnable
$ psql -q -c "CREATE TABLE ce_words (word text, n int)" && echo created
created
$ cd /home/learner/lab/ce && psql -c "\copy ce_words from words.csv with (format csv)" 2>&1 | head -3
ERROR:  invalid byte sequence for encoding "UTF8": 0xe9 0x6c 0x61
CONTEXT:  COPY ce_words, line 2
$ psql -tA -c "select count(*) from ce_words"
0
```
`invalid byte sequence for encoding "UTF8": 0xe9 0x6c 0x61` - the same error as before, and this time with a `CONTEXT` line naming the table and the line number. That is the one piece of information a bulk load must give you and it does: `COPY ce_words, line 2`.

And the count is zero. The first line was perfectly good and it is not in the table either, because a `COPY` is one statement and a statement either happens or does not. [[loading-and-unloading-data]] has the rest of the options, including the one that would have skipped the bad line.

Load the same file again, declaring what its bytes actually are.
```console runnable
$ cd /home/learner/lab/ce && psql -c "\copy ce_words from words.csv with (format csv, encoding 'LATIN1')"
COPY 2
$ psql -tA -F '|' -c "select word = 'ok', length(word), octet_length(word), encode(convert_to(word, 'UTF8'), 'hex') from ce_words order by n"
t|2|2|6f6b
f|4|5|c3a96c616e
```
`COPY 2`, and the two rows read back tell the story. The first word is `ok`, equal to the literal `ok`, two characters and two bytes. The second is not `ok`, has four characters and five bytes, and its UTF-8 bytes are `c3a96c616e`. The file had one byte for that character and the table has two, because the `encoding` option told `COPY` how to read the file and the conversion happened on the way in. The data on disk is now correct UTF-8 and nothing downstream has to know where it came from.

The same conversion can be done outside the database, which is often easier to reason about in a pipeline.
```console runnable
$ cd /home/learner/lab/ce && iconv -f LATIN1 -t UTF8 words.csv | od -c | head -2
0000000   o   k   ,   1  \n 303 251   l   a   n   ,   2  \n
0000015
```
`iconv` reads LATIN1 and writes UTF-8, and the output has `303 251` where the input had `351`. Same conversion, same result, done before the database ever sees the bytes.

Now run it the wrong way round, which is the thing people actually do.
```console runnable
$ cd /home/learner/lab/ce && iconv -f UTF8 -t LATIN1 words.csv 2>&1 | head -2
iconv: illegal input sequence at position 5
ok,1
```
`iconv: illegal input sequence at position 5`, and then `ok,1` - the first line, converted and printed, before the failure. That partial output is the trap. In a shell pipeline writing to a file, you now have a truncated file and a non-zero exit status, and if nothing is checking the exit status you have silently lost most of your data. Check it, or use the `-c` option deliberately and know you are discarding characters.

## A database in another encoding

So far the database has been UTF8 and the sessions have been doing the converting. Turn it around: make a database whose own encoding is LATIN1. The obvious statement does not work.
```console runnable
$ psql -c "CREATE DATABASE ce_l1 ENCODING 'LATIN1'" 2>&1 | head -4
ERROR:  encoding "LATIN1" does not match locale "C.UTF-8"
DETAIL:  The chosen LC_CTYPE setting requires encoding "UTF8".
```
`encoding "LATIN1" does not match locale "C.UTF-8"`, with a detail explaining that the chosen `LC_CTYPE` setting requires `UTF8`. The create copied its locale from the default template, that locale is a UTF-8 one, and the C library's character classification functions for a UTF-8 locale cannot be applied to LATIN1 bytes. The encoding and the locale have to agree.

Say both, and copy from the template that has no locale opinions.
```console runnable
$ psql -c "CREATE DATABASE ce_l1 ENCODING 'LATIN1' TEMPLATE template0 LOCALE 'C'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding), datlocprovider, datcollate, datctype from pg_database where datname like 'ce_%' order by datname"
ce_l1|LATIN1|c|C|C
```
`CREATE DATABASE`, and the catalog row shows `LATIN1` with collate and ctype both `C`. Two things made that work. `TEMPLATE template0` is the pristine template, which is the only one you may create a differently-encoded database from, because `template1` may contain data in its own encoding that could not be converted. And `LOCALE 'C'` is the locale that makes no assumptions about characters at all, so it is compatible with any encoding. [[databases-and-tablespaces]] has the templates in full.

Connect to it and ask both questions.
```console runnable
$ psql -d ce_l1 -tA -F '|' -c "select pg_client_encoding(), current_setting('server_encoding')"
LATIN1|LATIN1
```
`LATIN1|LATIN1`. The server encoding is LATIN1 because that is how the database was made. The client encoding is also LATIN1, and nobody asked for that - psql set it, because when the client encoding is not specified it defaults to the server's. So this session will do no conversion at all, which is efficient and is also how a terminal full of mojibake begins.

Put the accented character in, through a Unicode escape so that nothing in this lesson depends on what your keyboard does.
```console runnable
$ psql -d ce_l1 -q -c "CREATE TABLE t (c text)" && psql -d ce_l1 -q -tA -c "insert into t values (U&'\00E9') returning octet_length(c)"
1
```
`1`. One byte. The escape named code point 233, the server converted it to its own encoding on the way in, and in LATIN1 that character is the single byte 0xe9. The same insert into the UTF8 database would have stored two.

Now the character LATIN1 does not have.
```console runnable
$ psql -d ce_l1 -c "insert into t values (U&'\0141')" 2>&1 | head -2
ERROR:  character with byte sequence 0xc5 0x81 in encoding "UTF8" has no equivalent in encoding "LATIN1"
LINE 1: insert into t values (U&'\0141')
```
The same `no equivalent` error as before, and this time it is permanent rather than a display problem: that character cannot be stored in this database at all. This is the cost of a single-byte encoding and the reason new databases should be UTF8 without further discussion. The only honest reasons to choose otherwise are a legacy application that cannot be changed and a storage budget measured in bytes per row.

Read the row back, in several ways at once.
```console runnable
$ psql -d ce_l1 -tA -F '|' -c "select length(c), octet_length(c), encode(convert_to(c, 'UTF8'), 'hex'), c = chr(233) from t"
1|1|c3a9|t
```
`1|1|c3a9|t`. One character, one byte stored, and `convert_to` of it to UTF8 gives the two bytes `c3a9` - so the value is the same character the UTF8 database held, just stored differently. And it equals `chr(233)`, which is the point: inside SQL you are working with characters, and the encoding is a storage and transport detail. The functions in [[functions-and-operators]] behave the same way in both databases.

Except on the wire. Look at what this session sends.
```console runnable
$ psql -d ce_l1 -tA -c "select c from t" | od -c | head -2
0000000 351  \n
0000002
$ PGCLIENTENCODING=UTF8 psql -d ce_l1 -tA -c "select c from t" | od -c | head -2
0000000 303 251  \n
0000003
```
`351` and then `303 251`. The first command sends the LATIN1 byte, because that session's client encoding defaulted to LATIN1, and your UTF-8 terminal cannot render it. The second sets the client encoding to UTF8 and gets the correct two bytes for a UTF-8 terminal.

Same database, same row, two sets of bytes, and only one of them displays. When a web page shows a question mark in a black diamond, this is the layer it happened in, and the fix is a declaration rather than a change to the data.

## SQL_ASCII, which checks nothing

Forty-one of the forty-two encodings are encodings. The forty-second is `SQL_ASCII`, and it is not one.
```console runnable
$ psql -c "CREATE DATABASE ce_sa ENCODING 'SQL_ASCII' TEMPLATE template0 LOCALE 'C'"
CREATE DATABASE
```
Created. Now insert two values with `printf`, so that the exact bytes are under your control: first the single byte 0xe9, then the two bytes 0xc3 0xa9.
```console runnable
$ psql -d ce_sa -q -c "CREATE TABLE t (c text)" && printf "insert into t values ('\351');\ninsert into t values ('\303\251');\n" | psql -d ce_sa -q -tA 2>&1 | head -2 && echo "no error"
no error
```
No error. Neither insert was refused, and that is the entire problem. In a UTF8 database the first of those would have been `invalid byte sequence`. `SQL_ASCII` means no conversion and no validation: bytes zero to 127 are assumed to be ASCII, and bytes 128 to 255 are not interpreted at all. Whatever you send is stored, exactly.

Look at what is in there.
```console runnable
$ psql -d ce_sa -tA -F '|' -c "select length(c), octet_length(c), encode(convert_to(c, 'SQL_ASCII'), 'hex') from t order by octet_length(c)"
1|1|e9
2|2|c3a9
```
Two rows. One is one character and one byte, `e9`. The other is two characters and two bytes, `c3a9`. Both of them are the same character as far as the person who typed them is concerned, and the database has them as two unrelated values of different lengths.

That `length` of 2 on the second row is the fact to take away. In a `SQL_ASCII` database `length` counts bytes, because the server has no rule for grouping bytes into characters. Your `varchar(10)` column holds ten bytes, which may be three characters.
```console runnable
$ psql -d ce_sa -tA -F '|' -c "select count(*), count(distinct c) from t"
2|2
$ psql -d ce_sa -tA -c "select length(c) from t where octet_length(c) = 2"
2
```
Two rows, two distinct values, and the second value really does report a length of 2 for what is one character in UTF-8. Every `GROUP BY`, every `DISTINCT`, every unique index and every join on that column now treats the two spellings as different things. There is no query that will find them for you, because nothing in the database knows they are related.

And the conversion functions cannot save you either.
```console runnable
$ psql -d ce_sa -c "select convert_from(convert_to(c, 'SQL_ASCII'), 'UTF8') from t where octet_length(c) = 1" 2>&1 | head -2
ERROR:  invalid byte sequence for encoding "UTF8": 0xe9
```
`invalid byte sequence for encoding "UTF8": 0xe9`. Converting the stored bytes to UTF8 fails for the row whose bytes were LATIN1, succeeds for the other, and you have no column telling you which is which. Repairing a `SQL_ASCII` database means guessing, per row, what encoding each value was in, which is exactly the job the encoding system exists to prevent.

The only mercy is that it is easy to find out you are in one.
```console runnable
$ psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding) from pg_database where pg_encoding_to_char(encoding) = 'SQL_ASCII'"
ce_sa|SQL_ASCII
$ psql -q -c "DROP DATABASE ce_l1" && psql -q -c "DROP DATABASE ce_sa" && echo dropped
dropped
```
One query over `pg_database`, which is worth running on any cluster you inherit. If it returns a row, the data in that database has no declared encoding and everything in it is a guess. The fix is a dump, a determination of what each column really holds, a conversion, and a restore into a UTF8 database - and there is no shortcut, which is why the time to care about this is before the first insert.

## Other engines

MySQL puts the character set lower down: on the server, the database, the table and the individual column, with each level defaulting from the one above.
```console runnable
$ mysql -N -B -e "select @@character_set_server, @@character_set_client, @@collation_server"
utf8mb4	latin1	utf8mb4_0900_ai_ci
$ mysql -N -B -e "show variables like 'character_set_database'"
character_set_database	utf8mb4
```
`utf8mb4` for the server and `utf8mb4_0900_ai_ci` for its collation, which is the modern default and is a real Unicode encoding. But look at the middle value: the client character set in this installation is `latin1`. MySQL's client and server negotiate this at connection time, and a client that does not say otherwise can end up declaring an encoding it is not using - which is the MySQL version of the mojibake above, with the same cause and the same fix.

Set a character set on a database and it becomes the default for tables created in it.
```console runnable
$ mysql -e "DROP DATABASE IF EXISTS ce_m" 2>/dev/null; mysql -e "CREATE DATABASE ce_m CHARACTER SET latin1" && mysql -N -B -e "select default_character_set_name, default_collation_name from information_schema.schemata where schema_name = 'ce_m'"
latin1	latin1_swedish_ci
```
`latin1` and `latin1_swedish_ci` - and that collation name is worth a pause. It is the historical MySQL default, Swedish because of where the company was, and it is still what you get if you ask for `latin1` and say nothing else.

Now three columns in one table, with three different character sets, and the catalog's own measurement of what they cost.
```console runnable
$ mysql ce_m -e "CREATE TABLE t (a varchar(10), b varchar(10) CHARACTER SET utf8mb3, c varchar(10) CHARACTER SET utf8mb4)" && mysql ce_m -N -B -e "select column_name, character_set_name, character_maximum_length, character_octet_length from information_schema.columns where table_name = 't' order by column_name" 2>&1 | head -5
a	latin1	10	10
b	utf8mb3	10	30
c	utf8mb4	10	40
```
Three columns, each holding ten characters, costing ten, thirty and forty bytes. `latin1` is one byte per character. `utf8mb3` is up to three, and is MySQL's old and broken UTF-8, which cannot hold anything above U+FFFF. `utf8mb4` is up to four and is real UTF-8. The `character_maximum_length` is the same for all three because that is characters; the `character_octet_length` is what the row actually reserves.

Put the same two bytes in the first and third columns and measure them.
```console runnable
$ mysql ce_m -N -B -e "insert into t values (_utf8mb4 0xC3A9, _utf8mb4 0xC3A9, _utf8mb4 0xC3A9); select length(a), char_length(a), hex(a), length(c), char_length(c), hex(c) from t"
1	1	E9	2	1	C3A9
```
`1 1 E9` and `2 1 C3A9`. In the `latin1` column the character is one byte and one character. In the `utf8mb4` column it is two bytes and one character. MySQL's `length` counts bytes and its `char_length` counts characters, which is the same split as `octet_length` and `length` in PostgreSQL with the names moved around - a detail that has cost people a validation bug in both directions.

Now the four-byte character, into the old three-byte UTF-8.
```console runnable
$ mysql ce_m -e "insert into t (b) values (_utf8mb4 0xF09F9880)" 2>&1 | head -2
ERROR 1366 (HY000) at line 1: Incorrect string value: '\xF0\x9F\x98\x80' for column 'b' at row 1
```
`ERROR 1366 (HY000): Incorrect string value: '\xF0\x9F\x98\x80' for column 'b' at row 1`. The bytes, the column and the row, which is a better message than its reputation suggests. This is the error behind a decade of bug reports about emoji, and the cause is always a column still declared `utf8mb3` - frequently because it was created as `utf8`, which was an alias for the three-byte version for most of MySQL's history.

The same character into the column declared properly.
```console runnable
$ mysql ce_m -N -B -e "insert into t (c) values (_utf8mb4 0xF09F9880); select length(c), char_length(c), hex(c) from t where a is null"
4	1	F09F9880
$ mysql -e "DROP DATABASE ce_m" && echo dropped
dropped
```
`4 1 F09F9880`. Four bytes, one character, stored. The difference between the two inserts is four characters in a `CREATE TABLE` statement written years ago.

SQLite is at the other extreme. There is one encoding per database file, it is UTF-8 unless you say otherwise before the file exists, and there is no client encoding at all.
```console runnable
$ cd /home/learner/lab/ce && rm -f ce.db && sqlite3 ce.db "pragma encoding"
UTF-8
$ cd /home/learner/lab/ce && sqlite3 ce.db "create table t (c text); insert into t values (char(233)); select length(c), length(cast(c as blob)), hex(c) from t"
1|2|C3A9
```
`UTF-8`, and then `1|2|C3A9`: one character, two bytes, and the hex of the stored value. Note how the byte count was obtained - by casting the text to a blob, because in SQLite `length` of a text value counts characters and `length` of a blob counts bytes. Same function, two meanings, chosen by the type of the argument, exactly as in PostgreSQL.

The pragma that sets the encoding has one chance to work.
```console runnable
$ cd /home/learner/lab/ce && sqlite3 ce.db "pragma encoding = 'UTF-16'" && sqlite3 ce.db "pragma encoding"
UTF-8
```
Still `UTF-8`. The pragma was accepted, printed nothing and did nothing, because the database file already exists and its encoding was written into its header when it was created. A setting that silently does nothing is harder to debug than one that refuses, so check the pragma after setting it rather than assuming.

And SQLite's validation is as thin as `SQL_ASCII`, by design.
```console runnable
$ cd /home/learner/lab/ce && sqlite3 ce.db "insert into t values (cast(x'e9' as text)); select rowid, length(c), length(cast(c as blob)), hex(c) from t order by rowid"
1|1|2|C3A9
2|1|1|E9
```
Two rows. The first is the proper two-byte character. The second is a single byte 0xe9, cast from a blob to text and stored without complaint, and SQLite reports its length as 1 - counting the invalid byte as one character. SQLite's documentation is explicit that it does not validate UTF-8 and that the behaviour of string functions on invalid text is undefined, which puts the burden exactly where `SQL_ASCII` puts it: on you.

The one thing you can do is choose the encoding when the file is created.
```console runnable
$ cd /home/learner/lab/ce && rm -f ce16.db && sqlite3 ce16.db "pragma encoding = 'UTF-16'; create table t (c text); insert into t values (char(233));" && sqlite3 ce16.db "pragma encoding; select length(c), hex(c) from t"
UTF-16le
1|E900
```
`UTF-16le`, and the stored character is `E900` - two bytes, little-endian, the code point directly. The pragma worked this time because it came before the first table. In practice UTF-8 is the right answer for a SQLite file in almost every case, and the reason to know this corner exists is that a file someone hands you might be in the other one.
## Check yourself

```quiz
id: ce-two-settings
question: "A session connects to a UTF8 database and sets its client encoding to LATIN1. What happens to the data on disk?"
options:
  - text: Nothing - the server converts on the way out, and the stored bytes are untouched
    correct: true
  - text: The rows are rewritten in LATIN1 for that session
    correct: false
  - text: The database encoding changes to LATIN1
    correct: false
  - text: The setting is refused, because the two must match
    correct: false
explain: "The server encoding is fixed at CREATE DATABASE and has context internal in pg_settings, so no statement can move it. The client encoding has context user, and changing it changes only the conversion applied to that session's traffic in both directions."
```

```quiz
id: ce-length-vs-octet
question: "A UTF8 column holds the four character word that starts with e-acute. What do length and octet_length report?"
options:
  - text: 4 and 5, because the accented character is two bytes and the other three are one each
    correct: true
  - text: 5 and 5, because length counts bytes in UTF8
    correct: false
  - text: 4 and 4, because the server stores one byte per character
    correct: false
  - text: 4 and 8, because UTF8 uses two bytes for every character
    correct: false
explain: "length counts characters and octet_length counts bytes. UTF-8 uses one byte for every ASCII character and two to four for the rest, which is why a varchar(10) column can hold ten characters and reserve forty bytes."
```

```quiz
id: ce-two-errors
question: "Which message means the bytes you sent are not valid in the encoding your session declared?"
options:
  - text: invalid byte sequence for encoding UTF8
    correct: true
  - text: character with byte sequence 0xc5 0x81 has no equivalent in encoding LATIN1
    correct: false
  - text: encoding LATIN1 does not match locale C.UTF-8
    correct: false
  - text: parameter server_encoding cannot be changed
    correct: false
explain: "The invalid byte sequence error is about input the server cannot decode. The no equivalent error is the opposite: the character decoded perfectly and the target encoding has no byte for it. One is a problem with the bytes, the other with the request."
```

```quiz
id: ce-substring-bytes
question: "Why does substring of a bytea from 1 for 1 give you half a character where substring of the text gives you a whole one?"
options:
  - text: The bytea form operates on bytes and the text form on characters, and the first character here is two bytes
    correct: true
  - text: The bytea form is buggy for multibyte input
    correct: false
  - text: The bytea form needs an explicit encoding argument
    correct: false
  - text: Both return the same thing, printed differently
    correct: false
explain: "Both functions are named substring and both do what they say; the argument type chooses which unit applies. Cutting UTF-8 with a byte-oriented tool leaves a partial sequence in your data, which the next thing to read it will refuse."
```

```quiz
id: ce-create-mismatch
question: "CREATE DATABASE with ENCODING LATIN1 is refused with a message about the locale C.UTF-8. What makes it work?"
options:
  - text: Specifying a compatible locale and copying from template0
    correct: true
  - text: Specifying ENCODING UTF8 instead
    correct: false
  - text: Running the statement as a superuser
    correct: false
  - text: Running the statement outside a transaction block
    correct: false
explain: "The locale is copied from the template, and a UTF-8 locale's character classification rules cannot be applied to LATIN1 bytes. LOCALE C makes no assumptions about characters, and template0 is the only template a differently encoded database may be created from."
```

```quiz
id: ce-client-default
question: "You connect to a LATIN1 database with psql and never mention the client encoding. What does pg_client_encoding report?"
options:
  - text: LATIN1, because the client encoding defaults to the server's
    correct: true
  - text: UTF8, because that is the terminal's encoding
    correct: false
  - text: SQL_ASCII, because nothing was declared
    correct: false
  - text: An error, because the client encoding must be set explicitly
    correct: false
explain: "With nothing specified the client encoding follows the server's, so no conversion happens at all. That is efficient, and it is also how a UTF-8 terminal full of unreadable bytes begins, because the bytes are correct for an encoding nobody told the terminal about."
```

```quiz
id: ce-sql-ascii
question: "What does a SQL_ASCII database do with the single byte 0xe9 in an insert?"
options:
  - text: Stores it, with no conversion and no validation, and reports its length as 1
    correct: true
  - text: Refuses it as an invalid byte sequence
    correct: false
  - text: Converts it to the two UTF-8 bytes for that character
    correct: false
  - text: Replaces it with a question mark
    correct: false
explain: "SQL_ASCII is not an encoding - it means no conversion and no interpretation of bytes above 127. The same character can therefore be stored in two different byte sequences that no query will ever relate, and length counts bytes because there is no rule for grouping them."
```

```quiz
id: ce-mysql-utf8mb3
question: "An insert into a MySQL column fails with Incorrect string value and four bytes printed back. What is almost always the cause?"
options:
  - text: The column is utf8mb3, MySQL's three byte UTF-8, and the character needs four
    correct: true
  - text: The connection character set is latin1
    correct: false
  - text: The column is too short for the value
    correct: false
  - text: The table collation is case insensitive
    correct: false
explain: "utf8 was an alias for the three byte version for most of MySQL's history, so columns created years ago cannot hold anything above U+FFFF. The fix is a character set change on the column, not on the connection."
```

```quiz
id: ce-sqlite-pragma
question: "You run PRAGMA encoding = 'UTF-16' on an existing SQLite file and it prints nothing. What happened?"
options:
  - text: Nothing - the encoding was written into the file header at creation and the pragma is silently ignored afterwards
    correct: true
  - text: The file was converted to UTF-16 in place
    correct: false
  - text: The pragma applies to the next connection
    correct: false
  - text: The pragma was refused and the error went to standard error
    correct: false
explain: "The pragma only has an effect before the first table is created in a new file. Reading it back afterwards is the only way to know which of the two happened, which is why a setting that does nothing quietly is worse than one that refuses."
```

```mistakes
- mistake: Treating a file as self-describing and letting the file command decide its encoding.
  fix: A text file carries no encoding declaration. The file command pattern matches on byte ranges and will call a UTF-8 file ASCII text. Find out what wrote the file, and declare that encoding to COPY or to iconv.
- mistake: Confusing length with octet_length when sizing a column.
  fix: In PostgreSQL length counts characters and octet_length counts bytes; in MySQL char_length counts characters and length counts bytes. A varchar(10) holds ten characters and may reserve forty bytes.
- mistake: Reading invalid byte sequence as a problem with the database.
  fix: It means the bytes arriving are not valid in the encoding this session declared. Either the client is lying about its encoding or the data really is corrupt, and od on the input tells you which within seconds.
- mistake: Fixing mojibake by changing the stored data.
  fix: Mojibake is almost always a declaration problem one layer away from the data. Check the client encoding on the connection and the charset the consumer assumes before rewriting a single row.
- mistake: Choosing SQL_ASCII to avoid encoding errors.
  fix: It does not avoid the errors, it postpones them until the data is unrepairable. A SQL_ASCII database accepts any bytes and gives you no way to find out later what any value was supposed to be.
- mistake: Cutting or truncating UTF-8 text with a byte-oriented function.
  fix: substring on bytea, dd, head -c and most tools written before 2000 count bytes. A cut in the middle of a multibyte character leaves a partial sequence that the next reader refuses.
- mistake: Ignoring the exit status of iconv in a pipeline.
  fix: iconv writes everything it converted before the failure and then exits non-zero. Without a status check you get a silently truncated file that looks like a short data set rather than an error.
- mistake: Assuming a column is UTF-8 because the MySQL server variable says utf8mb4.
  fix: MySQL resolves the character set per column, defaulting down from server to database to table. A column created before the default changed keeps its own, and information_schema.columns is where you read what each one actually is.
- mistake: Setting a SQLite encoding pragma after the file exists.
  fix: It is accepted, prints nothing and does nothing. Set it before the first table in a new file, and read the pragma back to confirm.
- mistake: Expecting the server to tell you which encoding a value was stored in.
  fix: It stores characters, not provenance. Outside a SQL_ASCII database every value is in the database's one encoding; inside one, nothing records what any value was, which is the whole reason to avoid it.
```

## Practice

```task
id: xc-the-two-settings
title: Both settings, and both errors
goal: |
  Work in `/home/learner/lab/ce-lab/settings`. Read the encoding of the database you are in and the encoding of your session, then measure the three character word `U&'\00E9ta'` in characters, bytes and UTF-8 hex.

  Then collect both of the errors this subject has. Send the server the single raw byte `0xe9` inside a string literal with the session still declaring UTF8, and keep the first line. Then ask for the character `U&'\0141'` with the client encoding set to LATIN1, and keep the first line of that.

  Write four files:

  - `both.txt`: one line, `server|client`, the two encodings.
  - `sizes.txt`: one line, `chars|bytes|hex` for the word.
  - `bad.txt`: one line, the refusal the raw byte earned.
  - `noeq.txt`: one line, the refusal the LATIN1 client earned.
folder: /home/learner/lab/ce-lab/settings
setup: |
  mkdir -p /home/learner/lab/ce-lab/settings
  rm -f /home/learner/lab/ce-lab/settings/*.txt
hints:
  - 'current_setting reads server_encoding as a string, and pg_client_encoding is a function of no arguments.'
  - 'printf writes a byte from its octal code, so a raw 0xe9 is written as backslash 351 and piped into psql.'
  - 'The second error happens on the way out, so the client encoding has to be set in the same session that runs the select.'
checks:
  - name: Both encodings reported
    run: cd /home/learner/lab/ce-lab/settings && test -s both.txt && cat both.txt
    expect: |
      UTF8|UTF8
  - name: The word measured three ways
    run: cd /home/learner/lab/ce-lab/settings && test -s sizes.txt && cat sizes.txt
    expect: |
      3|4|c3a97461
  - name: The invalid byte sequence
    run: cd /home/learner/lab/ce-lab/settings && test -s bad.txt && cat bad.txt
    expect: |
      ERROR:  invalid byte sequence for encoding "UTF8": 0xe9 0x27 0x29
  - name: The character with no equivalent
    run: cd /home/learner/lab/ce-lab/settings && test -s noeq.txt && cat noeq.txt
    expect: |
      ERROR:  character with byte sequence 0xc5 0x81 in encoding "UTF8" has no equivalent in encoding "LATIN1"
solution: |
  cd /home/learner/lab/ce-lab/settings
  psql -tA -F '|' -c "select current_setting('server_encoding'), pg_client_encoding()" > both.txt
  psql -tA -F '|' -c "select length(U&'\00E9ta'), octet_length(U&'\00E9ta'), encode(convert_to(U&'\00E9ta', 'UTF8'), 'hex')" > sizes.txt
  printf "select octet_length('\351');\n" | psql -tA 2>&1 | head -1 > bad.txt
  psql -tA -c "set client_encoding to 'LATIN1'" -c "select U&'\0141'" 2>&1 | tail -1 > noeq.txt
  cat both.txt sizes.txt bad.txt noeq.txt
```

```task
id: xc-a-file-in-the-wrong-encoding
title: A file whose bytes are not what the server expects
goal: |
  Work in `/home/learner/lab/ce-lab/file`. The setup has written `names.csv`, a two line CSV whose second line contains a byte that is not valid UTF-8, and has removed any table called `xc_names`.

  Print the bytes of the file, so that you can see the offending one. Create `xc_names` with a `name text` column and an `n int` column, and try to load the file with the client side copy command saying nothing about its encoding - keep the first two lines of what comes back, and then check how many rows landed.

  Load it again, declaring the file to be LATIN1, and read the two rows back with their character and byte counts.

  Write four files:

  - `bytes.txt`: one line, the output of `od -An -c` for the file, with its leading and trailing spaces left alone.
  - `refused.txt`: two lines, the error and the context line beneath it.
  - `rows.txt`: one line, the number of rows in the table after the failed load.
  - `loaded.txt`: two lines, `name|chars|bytes`, ordered by `n`, after the load that worked.
folder: /home/learner/lab/ce-lab/file
setup: |
  mkdir -p /home/learner/lab/ce-lab/file
  rm -f /home/learner/lab/ce-lab/file/*.txt
  printf 'tea,1\nca\346,2\n' > /home/learner/lab/ce-lab/file/names.csv
  psql -q -c "DROP TABLE IF EXISTS xc_names CASCADE" 2>/dev/null
hints:
  - 'od -An drops the offset column, which is what makes the output one line.'
  - 'The copy that fails is one statement, so the good line does not land either.'
  - 'The encoding option goes inside the same parentheses as the format option.'
checks:
  - name: The bytes of the file
    run: cd /home/learner/lab/ce-lab/file && test -s bytes.txt && cat bytes.txt
    expect: |
      t   e   a   ,   1  \n   c   a 346   ,   2  \n
  - name: The load refused, with the line number
    run: cd /home/learner/lab/ce-lab/file && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  invalid byte sequence for encoding "UTF8": 0xe6 0x2c 0x32
      CONTEXT:  COPY xc_names, line 2
  - name: Nothing landed, including the good line
    run: cd /home/learner/lab/ce-lab/file && test -s rows.txt && cat rows.txt
    expect: |
      0
  - name: Both rows loaded once the encoding was declared
    run: cd /home/learner/lab/ce-lab/file && test -s loaded.txt && cat loaded.txt
    expect: |
      t|3|3
      f|3|4
solution: |
  cd /home/learner/lab/ce-lab/file
  od -An -c names.csv | head -1 > bytes.txt
  psql -q -c "CREATE TABLE xc_names (name text, n int)"
  psql -c "\copy xc_names from names.csv with (format csv)" 2>&1 | head -2 > refused.txt
  psql -tA -c "select count(*) from xc_names" > rows.txt
  psql -c "\copy xc_names from names.csv with (format csv, encoding 'LATIN1')"
  psql -tA -F '|' -c "select name = 'tea', length(name), octet_length(name) from xc_names order by n" > loaded.txt
  cat bytes.txt refused.txt rows.txt loaded.txt
```

```task
id: xc-the-database-that-checks-nothing
title: One character, two values, no way back
goal: |
  Work in `/home/learner/lab/ce-lab/sqlascii`. The setup has removed any database called `xc_sa`.

  Create `xc_sa` with the encoding `SQL_ASCII`, from `template0` and with the locale `C`. Read its encoding back out of the catalog. Then create a table `t` with one `text` column in it and insert two values with `printf`: the single byte `0xe9`, and then the two bytes `0xc3 0xa9`.

  Read both rows back with their character count, byte count and hexadecimal, ordered by byte count, and then count the rows and the distinct values. Finally try to convert the one byte value to UTF8 and keep the first line of the refusal.

  Write four files:

  - `made.txt`: one line, `datname|encoding` from the catalog.
  - `two.txt`: two lines, `chars|bytes|hex`, ordered by byte count.
  - `distinct.txt`: one line, `rows|distinct`.
  - `fail.txt`: one line, the refusal the conversion earned.
folder: /home/learner/lab/ce-lab/sqlascii
setup: |
  mkdir -p /home/learner/lab/ce-lab/sqlascii
  rm -f /home/learner/lab/ce-lab/sqlascii/*.txt
  psql -q -c "DROP DATABASE IF EXISTS xc_sa" 2>/dev/null
hints:
  - 'A differently encoded database may only be created from template0, and the locale has to be one that makes no assumptions about characters.'
  - 'printf writes a raw byte from its octal code, and two inserts can be piped into one psql.'
  - 'In a SQL_ASCII database length counts bytes, because the server has no rule for grouping them into characters.'
checks:
  - name: The database was created with no encoding at all
    run: cd /home/learner/lab/ce-lab/sqlascii && test -s made.txt && cat made.txt
    expect: |
      xc_sa|SQL_ASCII
  - name: One character stored two incompatible ways
    run: cd /home/learner/lab/ce-lab/sqlascii && test -s two.txt && cat two.txt
    expect: |
      1|1|e9
      2|2|c3a9
  - name: Two rows, two distinct values
    run: cd /home/learner/lab/ce-lab/sqlascii && test -s distinct.txt && cat distinct.txt
    expect: |
      2|2
  - name: The bytes cannot be converted back
    run: cd /home/learner/lab/ce-lab/sqlascii && test -s fail.txt && cat fail.txt
    expect: |
      ERROR:  invalid byte sequence for encoding "UTF8": 0xe9
solution: |
  cd /home/learner/lab/ce-lab/sqlascii
  psql -q -c "CREATE DATABASE xc_sa ENCODING 'SQL_ASCII' TEMPLATE template0 LOCALE 'C'"
  psql -tA -F '|' -c "select datname, pg_encoding_to_char(encoding) from pg_database where datname = 'xc_sa'" > made.txt
  psql -d xc_sa -q -c "CREATE TABLE t (c text)"
  printf "insert into t values ('\351');\ninsert into t values ('\303\251');\n" | psql -d xc_sa -q
  psql -d xc_sa -tA -F '|' -c "select length(c), octet_length(c), encode(convert_to(c, 'SQL_ASCII'), 'hex') from t order by octet_length(c)" > two.txt
  psql -d xc_sa -tA -F '|' -c "select count(*), count(distinct c) from t" > distinct.txt
  psql -d xc_sa -c "select convert_from(convert_to(c, 'SQL_ASCII'), 'UTF8') from t where octet_length(c) = 1" 2>&1 | head -1 > fail.txt
  cat made.txt two.txt distinct.txt fail.txt
```
