---
id: string-functions
title: "String functions"
summary: "The string functions of chapter 9.4 beyond lengths, case and patterns: which ones the SQL standard defines and which are PostgreSQL's, trimming with a set of characters and the suffix it eats too far into, lpad and rpad and the cut they make, split_part and string_to_table with the empty and missing fields, replace, translate and overlay, left, right and the negative start that substr does not count from the end, format with %s, %L, widths and positions, the smaller tools from to_bin to casefold, and where SQLite and MySQL differ, MySQL's TRIM most of all."
minutes: 25
objectives:
  - Say which string functions are in the SQL standard and which are PostgreSQL's, and choose the portable spelling when it matters
  - Trim with a set of characters, and remove a suffix without trimming into the name
  - Pad to a width with lpad and rpad, knowing that both also cut
  - Split text with split_part, string_to_array and string_to_table, including the empty and the missing field
  - Replace substrings, map characters with translate and splice with overlay
  - Take characters from either end with left and right, and say what a negative start does to substr
  - Build strings with format, its %s, %L and %I, widths and positions
  - Say where SQLite and MySQL behave differently, from TRIM to negative positions
sources:
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
  - title: "PostgreSQL supported SQL features"
    url: https://www.postgresql.org/docs/18/features-sql-standard.html
resources:
  - title: "SQLite core functions"
    url: https://www.sqlite.org/lang_corefunc.html
    kind: reference
    note: "trim, substr, instr, printf and replace, with the negative start that counts from the end."
  - title: "MySQL string functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/string-functions.html
    kind: reference
    note: "TRIM with a whole string to remove, SUBSTRING_INDEX, LOCATE and INSERT."
---

Text is where most cleaning happens, and PostgreSQL has a function for nearly every job on it. Some of them came earlier: lengths and the three character types in [[data-types]], and case, collations, concatenation with its nulls, and patterns and regular expressions in [[filtering-in-depth]]. This lesson is the rest of the string section of the manual: trimming, padding, splitting, replacing and building, each with the edge case it is known for.

## The standard and the rest

The manual's string section has two tables. The first holds what the SQL standard defines, which is where the syntax with key words lives: `trim(LEADING 'x' FROM s)`, `substring(s FROM 2 FOR 3)`, `position('x' IN s)` and `overlay(s PLACING 'y' FROM 2 FOR 3)`. It also holds `char_length`, `octet_length`, `upper`, `lower` and `normalize`, and, since the 2023 standard added them, `lpad`, `rpad`, `ltrim`, `rtrim` and `btrim`, which the list of supported features calls T055 and T056. The second table holds everything else, and several everyday names are in it: `length`, `substr`, `strpos`, `replace`, `concat`, `left`, `right`, `split_part` and `format` are PostgreSQL's, even where another engine has a function with the same name.

Many of the PostgreSQL functions are the standard ones with commas in place of the key words:

```console runnable
$ psql -tAc "SELECT char_length('Thomas'), length('Thomas'), substring('Thomas' FROM 2 FOR 3), substr('Thomas', 2, 3), position('om' IN 'Thomas'), strpos('Thomas', 'om')"
6|6|hom|hom|3|3
```

`length` is `char_length`, `substr` is `substring`, and `strpos` is `position` with its arguments the other way round. The standard spelling is the one more engines accept, though not every engine: SQLite has neither `POSITION` nor the `FROM` and `FOR` of `SUBSTRING`. The function spelling is shorter and nests more easily inside other calls.

## Trimming takes a set of characters

```console runnable
$ psql -tAc "SELECT btrim('xyxtrimyyx', 'xyz'), trim(LEADING '0' FROM '000120'), rtrim('120.500', '0')"
trim|120|120.5
```

The second argument of `btrim`, `ltrim` and `rtrim`, and the characters before `FROM` in the standard form, are a set. Any character in the set is removed from the end being trimmed, in any order, until a character that is not in the set is reached. `btrim` trims both ends, `ltrim` the start and `rtrim` the end, and the default set is a single space.

The set is what goes wrong when the argument is meant as a suffix:

```console runnable
$ psql -tAc "SELECT rtrim('report.txt', '.txt'), rtrim('notes.txt', '.txt')"
repor|notes
```

`'.txt'` is the set of the three characters `.`, `t` and `x`, so the trim carried on into `report` and took its last `t` as well. `notes.txt` came out right only because `s` is not in the set, which is how this kind of bug gets past a test. To remove a suffix, cut a known number of characters or use a pattern anchored to the end:

```console runnable
$ psql -tAc "SELECT left('report.txt', -4), regexp_replace('report.txt', '\.txt$', '')"
report|report
```

`left` with a negative count keeps all but that many characters from the end, and `regexp_replace` removes `.txt` only where it ends the string. `left` cuts four characters whether or not they are `.txt`, so it belongs behind a `LIKE '%.txt'` test.

## Padding, and the cut that comes with it

```console runnable
$ psql -tAc "SELECT lpad('42', 6, '0'), rpad('ab', 7, 'xyz'), lpad('hello world', 5), rpad('hello world', 5)"
000042|abxyzxy|hello|hello
```

`lpad` fills on the left and `rpad` on the right, repeating the fill as often as needed and cutting the last copy short. A space is the default fill. A string that is already longer than the width is cut to the width, and both functions cut from the right, so `lpad` does not keep the end of a long string, whatever its name suggests.

Zero-padding a number is the usual reason to reach for `lpad`, and it is the wrong tool for that:

```console runnable
$ psql -tAc "SELECT lpad(7::text, 3, '0'), lpad((-7)::text, 3, '0'), lpad(1234::text, 3, '0')"
007|0-7|123
```

The minus sign is just another character, so it ends up inside the zeros, and a number with more digits than the width loses its last digit with no error. `to_char`, in the next lesson, puts the sign where it belongs and shows a number too wide for its pattern as `#` characters instead of cutting it.

## Splitting a string

```console runnable
$ psql -tAc "SELECT split_part('2026-10-25', '-', 2), split_part('a.b.c.d', '.', -1), split_part('a.b', '.', 5) = '', split_part('a.b', '.', 5) IS NULL"
10|d|t|f
```

`split_part` counts fields from one, and from the end when the number is negative. A field that is not there is an empty string, not a null, so a test for a missing part compares with `''`. Zero is the one number it refuses:

```console runnable
$ psql -c "SELECT split_part('a.b', '.', 0)"
ERROR:  field position must not be zero
```

`string_to_array` came in [[data-types]], with the empty field between two commas and the third argument that turns a matching field into a null. `string_to_table` takes the same arguments and returns rows instead of an array, and `WITH ORDINALITY` keeps the position of each field:

```console runnable
$ psql -c "SELECT n, colour, colour IS NULL AS missing FROM string_to_table('red,green,,blue', ',', '') WITH ORDINALITY AS t(colour, n)"
 n | colour | missing 
---+--------+---------
 1 | red    | f
 2 | green  | f
 3 |        | t
 4 | blue   | f
(4 rows)
```

Two separators have a meaning of their own. A null separator splits the string into its characters, and an empty one does not split it at all:

```console runnable
$ psql -tAc "SELECT string_to_array('abc', NULL), string_to_array('a,b', '')"
{a,b,c}|{"a,b"}
```

`regexp_split_to_table` and `regexp_split_to_array`, from [[filtering-in-depth]], take a pattern as the separator where these take a fixed string.

## Replace, translate and overlay

```console runnable
$ psql -tAc "SELECT replace('a-b-c', '-', ' / '), translate('2026-10-25', '-', ''), translate('hello', 'el', 'ip'), overlay('LAB-0042-XY' PLACING '****' FROM 5 FOR 4)"
a / b / c|20261025|hippo|LAB-****-XY
```

`replace` swaps every occurrence of one string for another. `translate` works on single characters: each character of the second argument becomes the character in the same place in the third, and a character with no partner there is deleted, which is how the dashes went. `overlay` lays a new string over the old one from a position, for a number of characters that defaults to the length of the new string. `overlay` is the standard one of the three; `replace` and `translate` are PostgreSQL's.

`translate` does all its mapping in one pass, which makes it the tool for swapping characters:

```console runnable
$ psql -tAc "SELECT translate('abc', 'ab', 'ba'), replace(replace('abc', 'a', 'b'), 'b', 'a'), replace('Abc abc', 'abc', 'x')"
bac|aac|Abc x
```

Chained `replace` calls run one after the other, so the second one also changed the `b` the first one had just written. `replace` is case-sensitive as well, and the capitalised `Abc` survived; `regexp_replace` with the `i` flag is the case-insensitive version.

## Counting from the ends

```console runnable
$ psql -tAc "SELECT left('abcdef', 2), left('abcdef', -2), right('abcdef', 2), right('abcdef', -2)"
ab|abcd|ef|cdef
```

`left` and `right` take the first or the last n characters, and with a negative n everything except the last or the first n. `substring` and `substr` do not count from the end. A start before 1 is a position before the string, and the length is counted from there:

```console runnable
$ psql -tAc "SELECT substr('abcdef', -2), substr('abcdef', -1, 3), substring('abcdef' FROM 0 FOR 3)"
abcdef|a|ab
```

`substr('abcdef', -2)` is the whole string, because it starts two places before the first character and runs to the end. Three characters from position -1 cover positions -1, 0 and 1, and only the last of those holds a character. SQLite and MySQL both read a negative start as a count from the end and return `ef` for the first call, so code that moves between engines needs `right` here.

## Building a string with format

```console runnable
$ psql -tAc "SELECT format('%s|%L|%L', NULL, NULL, 'O''Reilly')"
|NULL|'O''Reilly'
```

`format` copies its first argument and replaces each specifier with the next argument: `%s` as plain text, `%L` as a quoted literal and `%I` as a quoted identifier, the one [[querying-rows]] used. A null is written as nothing under `%s` and as the word `NULL`, without quotes, under `%L`, and an apostrophe inside a literal is doubled. That makes `%L` the same as `quote_nullable` and `%I` the same as `quote_ident`, which refuses a null. They are what keeps a statement built from values safe from a quote inside one of them, which is how [[functions-and-procedures]] builds dynamic SQL.

A number between the `%` and the letter is a minimum width, padded with spaces on the left, or on the right with a `-` flag. A number followed by `$` picks an argument by its position, so one argument can appear twice:

```console runnable
$ psql -tAc "SELECT format('[%-8s][%8s]', 'left', 'right'), format('%1\$s and %1\$s, then %2\$s', 'one', 'two')"
[left    ][   right]|one and one, then two
```

The backslashes are for the shell, which would otherwise read `$s` as one of its variables; typed into psql, the specifier is just `%1$s`. A width never cuts a longer value. Too many arguments is fine, and too few is an error:

```console runnable
$ psql -c "SELECT format('%s %s', 'one')"
ERROR:  too few arguments for format()
```

## Smaller tools

```console runnable
$ psql -tAc "SELECT to_hex(255), to_bin(10), to_oct(8), reverse('stressed'), repeat('ab', 3)"
ff|1010|10|desserts|ababab
```

`to_bin` and `to_oct` joined `to_hex` in PostgreSQL 16, and all three write a negative number in two's complement. `reverse` reverses characters, not bytes, and `repeat` was the example in the manual's notation.

`parse_ident` does the opposite of `quote_ident` for a qualified name. It splits the name at the dots, removes the quoting, and folds the unquoted parts to lower case:

```console runnable
$ psql -tAc "SELECT parse_ident('public.\"Order Lines\"'), quote_ident('Order Lines')"
{public,"Order Lines"}|"Order Lines"
```

`casefold`, new in PostgreSQL 18, lowers the case of a string for comparing it rather than for showing it. Under the builtin collation `pg_unicode_fast` it applies full Unicode case folding, so the German sharp s becomes two letters, which `lower` does not do. The database's own collation here comes from the C library, which has no case folding, and there `casefold` is the same as `lower`:

```console runnable
$ psql -tAc "SELECT lower('Straße' COLLATE pg_unicode_fast), casefold('Straße' COLLATE pg_unicode_fast), casefold('Straße')"
straße|strasse|straße
```

`unistr` reads Unicode escapes inside an ordinary string, the escapes of the `U&` strings in [[sql-syntax]] plus a few more forms:

```console runnable
$ psql -tAc "SELECT unistr('caf\00e9') = U&'caf\00e9', unistr('caf\00e9')"
t|café
```

The rest of the second table is covered elsewhere: `md5` with the binary types in [[data-types]], `chr` and `ascii` in [[sql-syntax]], `initcap` with case in [[filtering-in-depth]], and `pg_client_encoding`, the encoding of the connection, in [[localization]].

## The other two engines

SQLite has a short list of string functions. Its `trim`, `ltrim` and `rtrim` take a set of characters as PostgreSQL's do, `substr` counts from the end when the start is negative, `instr` is `strpos`, `printf`, also called `format`, does for numbers what `lpad` cannot, and `replace` is the same:

```console runnable
$ sqlite3 ":memory:" "SELECT rtrim('report.txt', '.txt'), substr('abcdef', -2), instr('abcabc', 'c'), printf('%06d', 42), replace('a-b-c', '-', ' / ');"
repor|ef|3|000042|a / b / c
```

There is no `lpad`, `rpad`, `split_part`, `translate`, `left` or `right`:

```console runnable
$ sqlite3 ":memory:" "SELECT lpad('42', 6, '0')"
Error: in prepare, no such function: lpad
  SELECT lpad('42', 6, '0')
         ^--- error here
```

MySQL's `TRIM` is the one that means something else. The string before `FROM` is removed as a whole string, as many times as it repeats at that end, not as a set of characters, so the suffix that went wrong above comes out right there:

```console runnable
$ mysql learner -N -B -e "SELECT TRIM(TRAILING '.txt' FROM 'report.txt'), SUBSTRING('abcdef', -2), LOCATE('c', 'abcabc'), LPAD('42', 6, '0'), SUBSTRING_INDEX('a.b.c.d', '.', -1), INSERT('LAB-0042-XY', 5, 4, '****')"
report	ef	3	000042	d	LAB-****-XY
```

`SUBSTRING` with a negative start counts from the end. `LOCATE` is `strpos` with its arguments in the order `POSITION` writes them. `LPAD` and `RPAD` cut a long string as PostgreSQL's do. `SUBSTRING_INDEX` returns everything before the nth separator, or after it when n is negative, so -1 gives the last field and a second call around a first one gives a field from the middle. `INSERT` is `overlay`.

```quiz
id: fn-trim-set
question: What does rtrim('report.txt', '.txt') return in PostgreSQL?
options:
  - text: repor, because the second argument is a set of characters and t is one of them
    correct: true
  - report, because the suffix .txt is removed once
  - report.txt, because rtrim removes only spaces
  - An error, because the second argument must be a single character
explain: Trailing characters are removed for as long as they are in the set, here up to the r. To drop a suffix, use left with a negative count after a LIKE test, or regexp_replace with a pattern anchored to the end.
```

```quiz
id: fn-lpad-number
question: Why is lpad the wrong way to zero-pad an integer to three digits?
options:
  - text: A minus sign ends up inside the zeros, and a wider number is cut without an error
    correct: true
  - lpad accepts no fill character other than a space
  - lpad pads on the right
  - lpad works only on char columns
explain: lpad((-7)::text, 3, '0') is 0-7 and lpad(1234::text, 3, '0') is 123. to_char handles the sign and shows overflow instead of cutting.
```

```quiz
id: fn-split-missing
question: What does split_part('a.b', '.', 5) return?
options:
  - text: An empty string
    correct: true
  - "NULL"
  - b, the last field
  - An error, because there is no fifth field
explain: Only a field number of zero is an error. A field that is not there is an empty string, so a test for it compares with '' rather than using IS NULL.
```

```quiz
id: fn-standard-spelling
question: Which of these is the SQL standard way to find where one string starts inside another?
options:
  - text: position('om' IN 'Thomas')
    correct: true
  - strpos('Thomas', 'om')
  - instr('Thomas', 'om')
  - locate('om', 'Thomas')
explain: POSITION with IN is in the standard, and PostgreSQL and MySQL both accept it. strpos is PostgreSQL's function, instr is SQLite's and MySQL's, and LOCATE is MySQL's.
```

```quiz
id: fn-translate-one-pass
question: What does translate('abc', 'ab', 'ba') return?
options:
  - text: bac
    correct: true
  - aac
  - abc
  - cab
explain: translate maps every character in one pass, a to b and b to a, so the two swap. Two chained replace calls give aac, because the second one also changes the b that the first one wrote.
```

```quiz
id: fn-negative-start
question: In PostgreSQL, what does substr('abcdef', -2) return?
options:
  - text: abcdef, because a start before 1 is a position before the string, not a count from the end
    correct: true
  - ef
  - An empty string
  - An error, because the start must be positive
explain: SQLite and MySQL count a negative start from the end and give ef. In PostgreSQL that is right('abcdef', 2).
```

```quiz
id: fn-format-null
question: What does format('%s|%L', NULL, NULL) return?
options:
  - text: "A bar followed by the word NULL, since %s writes a null as nothing and %L as NULL without quotes"
    correct: true
  - "NULL|NULL, since both specifiers write a null the same way"
  - "A null, since one of the arguments is null"
  - "A bar followed by NULL in quotes, since %L always quotes"
explain: Under %s a null becomes an empty string, and under %L it becomes NULL without quotes, which is what a statement being built needs. That makes %L the same as quote_nullable.
```

```mistakes
- **Passing a suffix to rtrim or btrim.** The second argument is a set of characters; use left after a LIKE test, or regexp_replace anchored to the end.
- **Zero-padding numbers with lpad.** A minus sign lands inside the zeros and a wider number is cut; use to_char.
- **Testing a missing split_part field with IS NULL.** It is an empty string.
- **Chaining replace to swap characters.** Each call sees what the one before it wrote; translate swaps in one pass.
- **Reading a negative substr start as a count from the end.** PostgreSQL starts before the string; use right.
- **Building a statement with %s.** It quotes nothing; %L and %I quote, and %L writes a null as NULL.
- **Expecting the TRIM of MySQL to take a set.** It removes the whole string, as often as it repeats.
```

## Practice

```task
id: fn-strings-suffix
title: Strip a suffix, pad a code
goal: |
  The button below empties the working folder and creates the table `upload_names (id int, filename text)`, dropping the old one, with four rows: `report.txt`, `notes.txt`, `data.csv` and `text.txt`, ids 1 to 4.

  Write four files, as bare lines with no headers:

  - `stems.txt`: each filename with a trailing `.txt` removed and any other name left as it is, one per line in id order.
  - `naive.txt`: one line, pipe separated, what `rtrim(filename, '.txt')` returns for ids 1 and 4.
  - `codes.txt`: one line per row in id order, the id padded with zeros to three digits, a dash, and the first three letters of the filename in capitals, for example `001-REP`.
  - `cut.txt`: one line, what `lpad` returns for the text `12345` at a width of 3 with `0` as the fill.
folder: /home/learner/lab/functions-and-operators/files
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/files
  rm -f /home/learner/lab/functions-and-operators/files/*.txt
  psql -q -c "DROP TABLE IF EXISTS upload_names" -c "CREATE TABLE upload_names (id int PRIMARY KEY, filename text)" -c "INSERT INTO upload_names VALUES (1, 'report.txt'), (2, 'notes.txt'), (3, 'data.csv'), (4, 'text.txt')"
hints:
  - 'The second argument of rtrim is a set of characters, so it can eat into the name itself.'
  - 'left with a negative count drops that many characters from the end; test for the suffix with LIKE first.'
  - 'lpad cuts a string that is already wider than the width, and it cuts from the right.'
checks:
  - name: Four names without the suffix
    run: cd /home/learner/lab/functions-and-operators/files && test -s stems.txt && cat stems.txt
    expect: |
      report
      notes
      data.csv
      text
  - name: What rtrim made of them
    run: cd /home/learner/lab/functions-and-operators/files && test -s naive.txt && cat naive.txt
    expect: "repor|te"
  - name: Four padded codes
    run: cd /home/learner/lab/functions-and-operators/files && test -s codes.txt && cat codes.txt
    expect: |
      001-REP
      002-NOT
      003-DAT
      004-TEX
  - name: The cut
    run: cd /home/learner/lab/functions-and-operators/files && test -s cut.txt && cat cut.txt
    expect: "123"
solution: |
  cd ~/lab/functions-and-operators/files
  psql -tAc "SELECT CASE WHEN filename LIKE '%.txt' THEN left(filename, -4) ELSE filename END FROM upload_names ORDER BY id" > stems.txt
  psql -tAc "SELECT string_agg(rtrim(filename, '.txt'), '|' ORDER BY id) FROM upload_names WHERE id IN (1, 4)" > naive.txt
  psql -tAc "SELECT lpad(id::text, 3, '0') || '-' || upper(left(filename, 3)) FROM upload_names ORDER BY id" > codes.txt
  psql -tAc "SELECT lpad('12345', 3, '0')" > cut.txt
  cat stems.txt naive.txt codes.txt cut.txt
```

```task
id: fn-strings-split
title: Split a path
goal: |
  The button below empties the working folder and creates the table `route_paths (id int, path text)`, dropping the old one, with three rows: `/srv/app/logs/today.log`, `/etc/hosts` and `relative/file`, ids 1 to 3.

  Write four files, as bare lines with no headers:

  - `last.txt`: the last component of each path, one per line in id order.
  - `depth.txt`: the number of non-empty components of each path, split at `/`, one per line in id order.
  - `missing.txt`: one line, pipe separated, for id 2, whether field 9 from `split_part(path, '/', 9)` equals the empty string, and whether it is null, each as `t` or `f`.
  - `fields.txt`: one line, pipe separated, for id 1, the number of rows `string_to_table` returns when it splits the path at `/` with an empty string as the null string, and how many of those rows are null.
folder: /home/learner/lab/functions-and-operators/split
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/split
  rm -f /home/learner/lab/functions-and-operators/split/*.txt
  psql -q -c "DROP TABLE IF EXISTS route_paths" -c "CREATE TABLE route_paths (id int PRIMARY KEY, path text)" -c "INSERT INTO route_paths VALUES (1, '/srv/app/logs/today.log'), (2, '/etc/hosts'), (3, 'relative/file')"
hints:
  - 'A negative field number counts from the end in split_part.'
  - 'Trim the slashes off both ends before splitting, and the empty first field goes away.'
  - 'string_to_table can stand in FROM next to the table, like any function that returns rows.'
checks:
  - name: Three last components
    run: cd /home/learner/lab/functions-and-operators/split && test -s last.txt && cat last.txt
    expect: |
      today.log
      hosts
      file
  - name: Three depths
    run: cd /home/learner/lab/functions-and-operators/split && test -s depth.txt && cat depth.txt
    expect: |
      4
      2
      2
  - name: A field that is not there
    run: cd /home/learner/lab/functions-and-operators/split && test -s missing.txt && cat missing.txt
    expect: "t|f"
  - name: Rows and nulls
    run: cd /home/learner/lab/functions-and-operators/split && test -s fields.txt && cat fields.txt
    expect: "5|1"
solution: |
  cd ~/lab/functions-and-operators/split
  psql -tAc "SELECT split_part(path, '/', -1) FROM route_paths ORDER BY id" > last.txt
  psql -tAc "SELECT cardinality(string_to_array(btrim(path, '/'), '/')) FROM route_paths ORDER BY id" > depth.txt
  psql -tAc "SELECT split_part(path, '/', 9) = '', split_part(path, '/', 9) IS NULL FROM route_paths WHERE id = 2" > missing.txt
  psql -tAc "SELECT count(*), count(*) FILTER (WHERE f IS NULL) FROM route_paths, string_to_table(path, '/', '') AS f WHERE id = 1" > fields.txt
  cat last.txt depth.txt missing.txt fields.txt
```

```task
id: fn-strings-build
title: Clean, mask and quote
goal: |
  The button below empties the working folder and creates the table `contact_cards (id int, name text, phone text)`, dropping the old one, with two rows: `Ana Benali` with the phone `0612-345-678`, and `Sam O'Neil` with no phone, ids 1 and 2.

  Write four files, as bare lines with no headers:

  - `digits.txt`: one line, the phone of id 1 with its dashes removed.
  - `masked.txt`: one line, the phone of id 1 with every character except the last three replaced by `*`.
  - `inserts.txt`: one line per row in id order, built with `format`, of the form `INSERT INTO people VALUES (name, phone);` with the name and the phone as quoted literals, and a missing phone as `NULL`.
  - `handle.txt`: one line, the name of id 2 with the space turned into an underscore and the apostrophe removed, in a single function call.
folder: /home/learner/lab/functions-and-operators/build
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/build
  rm -f /home/learner/lab/functions-and-operators/build/*.txt
  psql -q -c "DROP TABLE IF EXISTS contact_cards" -c "CREATE TABLE contact_cards (id int PRIMARY KEY, name text, phone text)" -c "INSERT INTO contact_cards VALUES (1, 'Ana Benali', '0612-345-678'), (2, 'Sam O''Neil', NULL)"
hints:
  - 'translate deletes a character that has no partner in its third argument.'
  - 'right gives the last characters, and lpad can fill the rest of the width with *.'
  - '%L quotes a value as a literal and writes a null as NULL.'
checks:
  - name: Digits only
    run: cd /home/learner/lab/functions-and-operators/build && test -s digits.txt && cat digits.txt
    expect: "0612345678"
  - name: The last three shown
    run: cd /home/learner/lab/functions-and-operators/build && test -s masked.txt && cat masked.txt
    expect: "*********678"
  - name: Two statements
    run: cd /home/learner/lab/functions-and-operators/build && test -s inserts.txt && cat inserts.txt
    expect: |
      INSERT INTO people VALUES ('Ana Benali', '0612-345-678');
      INSERT INTO people VALUES ('Sam O''Neil', NULL);
  - name: One call for two characters
    run: cd /home/learner/lab/functions-and-operators/build && test -s handle.txt && cat handle.txt
    expect: "Sam_ONeil"
solution: |
  cd ~/lab/functions-and-operators/build
  psql -tAc "SELECT translate(phone, '-', '') FROM contact_cards WHERE id = 1" > digits.txt
  psql -tAc "SELECT lpad(right(phone, 3), length(phone), '*') FROM contact_cards WHERE id = 1" > masked.txt
  psql -tAc "SELECT format('INSERT INTO people VALUES (%L, %L);', name, phone) FROM contact_cards ORDER BY id" > inserts.txt
  psql -tAc "SELECT translate(name, ' ''', '_') FROM contact_cards WHERE id = 2" > handle.txt
  cat digits.txt masked.txt inserts.txt handle.txt
```
