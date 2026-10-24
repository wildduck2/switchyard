---
id: lexical-structure
title: Lexical structure
summary: "How the parser reads a statement before it understands it, one token at a time: the words it has reserved, the identifiers it folds to lower case, the operators it builds out of punctuation, where whitespace and comments are allowed, and what the caret under an error message is pointing at."
minutes: 35
objectives:
  - Split a statement into keywords, identifiers, constants, operators and special characters
  - Say which words are reserved, and what quoting an identifier changes
  - Predict what case folding does to a name, and what happens past 63 bytes
  - Put whitespace and both kinds of comment where the parser allows them
  - Read the LINE and caret of a syntax error back to the token that caused it
  - Say what a double-quoted word means in PostgreSQL, SQLite and MySQL
sources:
  - title: "PostgreSQL lexical structure"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html
  - title: "PostgreSQL SQL key words"
    url: https://www.postgresql.org/docs/18/sql-keywords-appendix.html
  - title: "SQLite keywords"
    url: https://sqlite.org/lang_keywords.html
  - title: "MySQL schema object names"
    url: https://dev.mysql.com/doc/refman/8.4/en/identifiers.html
resources:
  - title: "PostgreSQL system information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
    note: "Where pg_get_keywords lives, with the rest of the functions that answer questions about the server rather than about your data."
  - title: "Quirks, caveats and gotchas in SQLite"
    url: https://sqlite.org/quirks.html
    kind: article
    note: "The authors' own list of what SQLite does differently, the double-quoted string among them. Read once, and you will recognise half the surprises in this course before they happen."
  - title: "MySQL identifier case sensitivity"
    url: https://dev.mysql.com/doc/refman/8.4/en/identifier-case-sensitivity.html
    kind: reference
    note: "Why the same schema works on a developer's Mac and fails on the Linux server, in one page."
---

## What the parser sees

A statement arrives at the server as one string. Before anything can be executed, it is cut into tokens: keywords, identifiers, constants, operators and a few special characters. Everything the rest of this module is about happens after that cut, so it is worth watching the cut itself.

Here is a statement made entirely of pieces that look alike and are not:

```console runnable
$ psql -c 'select 1 AS a, 2 as B, 3 As "C d"'
 a | b | C d 
---+---+-----
 1 | 2 |   3
(1 row)
```

Five things happened in that line.

- `select` and `as` are **keywords**, and keywords are case insensitive. Written in three different cases here, all three were recognised.
- `1`, `2` and `3` are **constants** of type integer.
- `a` and `B` are **identifiers**. They were folded to lower case, which is why the second column is headed `b` and not `B`.
- `"C d"` is also an identifier, but a quoted one. Quoting stopped the folding and allowed the space, so the column is headed exactly as written.
- `,` is a **special character**: not an operator, just punctuation the grammar requires.

The parser does not know what `a` means at this point, nor whether the table in a `FROM` exists. It is only deciding where one token ends and the next begins. Errors from this stage say `syntax error`; errors about meaning, like a column that does not exist, come later and say something else. Telling the two apart in an error message saves a lot of time, and the end of this lesson does exactly that.

## Keywords, and the four kinds

A keyword is a word the grammar has claimed. PostgreSQL will tell you which words those are, from a function that reads the parser's own table:

```console runnable
$ psql -c 'SELECT catcode, catdesc, count(*) FROM pg_get_keywords() GROUP BY catcode, catdesc ORDER BY catcode'
 catcode |                   catdesc                    | count 
---------+----------------------------------------------+-------
 C       | unreserved (cannot be function or type name) |    63
 R       | reserved                                     |    78
 T       | reserved (can be function or type name)      |    23
 U       | unreserved                                   |   330
(4 rows)
```

Four categories, and the two in the middle are the ones that bite.

- **U, unreserved**, is most of the list. These words have a meaning in some statement, but the parser can still accept them as your names. `value` and `name` are here.
- **R, reserved**, cannot be a name at all without quoting. `select`, `from`, `where` and `table` are here.
- **T** is reserved as a name but allowed as a function or type name, which is how `float` and `inout` work.
- **C** is the mirror image: usable as a name, not as a function or type name.

You can ask about any particular word:

```console runnable
$ psql -c "SELECT word, catcode, catdesc FROM pg_get_keywords() WHERE word IN ('select', 'table', 'between', 'value', 'name') ORDER BY word"
  word   | catcode |                   catdesc                    
---------+---------+----------------------------------------------
 between | C       | unreserved (cannot be function or type name)
 name    | U       | unreserved
 select  | R       | reserved
 table   | R       | reserved
 value   | U       | unreserved
(5 rows)
```

Now the consequence. A reserved word where a column name belongs is a syntax error:

```console runnable
$ psql -c 'CREATE TABLE t_lex (select int)'
ERROR:  syntax error at or near "select"
LINE 1: CREATE TABLE t_lex (select int)
                            ^
```

The parser reached the opening parenthesis expecting a name, found a word it had reserved, and stopped. It is not an opinion about your schema; there is no grammar that could accept it.

Double quotes make any word a name, so the same statement with one change is accepted, and the two unreserved words beside it need no quoting at all:

```console runnable
$ psql -c 'CREATE TABLE t_lex ("select" int, value int, name text)'
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO t_lex VALUES (1, 10, 'one'), (2, 20, 'two')"
INSERT 0 2
```

From here on, the quoted column must be quoted every time it is mentioned, because `select` unquoted is still the keyword:

```console runnable
$ psql -c 'SELECT "select", value, name FROM t_lex ORDER BY value'
 select | value | name 
--------+-------+------
      1 |    10 | one
      2 |    20 | two
(2 rows)
```

That is the whole argument against naming anything after a keyword: the quotes are not optional afterwards, and every query, view and report that touches the column carries them for the rest of its life.

## Identifiers fold, unless you quote them

An unquoted identifier is folded to lower case before it is looked up. The folding is not a search that tries both cases; the name becomes lower case, and that is the name that is stored. So the table created above as `t_lex` can be asked for in any case you like:

```console runnable
$ psql -c 'SELECT count(*) FROM T_LEX'
 count 
-------
     2
(1 row)
```

But a quoted name is taken literally, and there is no table whose stored name has capitals in it:

```console runnable
$ psql -c 'SELECT count(*) FROM "T_LEX"'
ERROR:  relation "T_LEX" does not exist
LINE 1: SELECT count(*) FROM "T_LEX"
                             ^
```

Note which error this is. It is not a syntax error: `"T_LEX"` is a perfectly well formed identifier token, so the cut into tokens succeeded and the failure came afterwards, when the name was looked up. The caret points at the name rather than at a piece of punctuation, and the message names the thing that is missing.

The standard says unquoted names fold to upper case; PostgreSQL folds to lower, and documents the difference. Either way the practical rule is the same, and it is the reason this course never quotes an identifier unless it has to: **write names in lower case with underscores, and quoting never comes up.**

There is a second property of identifiers worth meeting now, because it arrives as a warning rather than an error. A name is cut off at 63 bytes:

```console runnable
$ psql -c 'CREATE TABLE this_is_a_very_long_table_name_that_goes_past_the_sixty_three_byte_limit (id int)'
NOTICE:  identifier "this_is_a_very_long_table_name_that_goes_past_the_sixty_three_byte_limit" will be truncated to "this_is_a_very_long_table_name_that_goes_past_the_sixty_three_b"
CREATE TABLE
```

The statement succeeded. The table exists under the shorter name:

```console runnable
$ psql -c '\dt this_is_a_very_long*'
                                       List of tables
 Schema |                              Name                               | Type  |  Owner  
--------+-----------------------------------------------------------------+-------+---------
 public | this_is_a_very_long_table_name_that_goes_past_the_sixty_three_b | table | learner
(1 row)
```

A notice rather than an error means that two long names that agree in their first 63 bytes become the same name, and the second `CREATE TABLE` fails with a message about a table that you never typed. It is also measured in bytes, not characters, so a name in a non-ASCII script reaches the limit sooner than it looks. Typing the long name again still works, because it is truncated the same way on the way in:

```console runnable
$ psql -c 'DROP TABLE this_is_a_very_long_table_name_that_goes_past_the_sixty_three_byte_limit'
NOTICE:  identifier "this_is_a_very_long_table_name_that_goes_past_the_sixty_three_byte_limit" will be truncated to "this_is_a_very_long_table_name_that_goes_past_the_sixty_three_b"
DROP TABLE
```

## Whitespace is free, inside a token it is not

Between two tokens, any amount of whitespace is the same as one space, and a newline is whitespace. That is the entire rule, and it is what lets a long statement be laid out for a reader. Write one across four lines, in a file, so there is something to point at:

```console runnable
$ printf 'SELECT\n  name\n  FROM t_lex\n WHERE value = 20;\n' > split.sql
```

```console runnable
$ cat split.sql
SELECT
  name
  FROM t_lex
 WHERE value = 20;
```

```console runnable
$ psql -f split.sql
 name 
------
 two
(1 row)
```

The server received one statement. The newlines and the uneven indentation were thrown away with the rest of the whitespace.

What you cannot do is put whitespace **inside** a token. `SELE CT` is two words, neither of which is a keyword, and `va lue` is two identifiers. The parser has no way to guess that a space was a typo:

```console runnable
$ psql -c 'SELEC 1'
ERROR:  syntax error at or near "SELEC"
LINE 1: SELEC 1
        ^
```

Comments count as whitespace, which is the useful way to think about them. There are two forms. A double hyphen comments out the rest of the line; a slash-star pair comments out everything up to the matching star-slash, over as many lines as you like, and unlike C those pairs **nest**. Put all of it in one file:

```console runnable
$ printf "SELECT value -- the unreserved keyword, used here as a column\n  FROM t_lex\n /* a block comment /* with another inside it */ still a comment */\n WHERE name = 'two';\n" > comments.sql
```

```console runnable
$ cat comments.sql
SELECT value -- the unreserved keyword, used here as a column
  FROM t_lex
 /* a block comment /* with another inside it */ still a comment */
 WHERE name = 'two';
```

```console runnable
$ psql -f comments.sql
 value 
-------
    20
(1 row)
```

Nesting is why commenting out a block of SQL that already contains a block comment works in PostgreSQL and corrupts the statement in a language where the first star-slash wins. It is also why the inner pair above did not end the comment at `it */`.

A line comment inside a statement sent with `-c` works the same way, and swallows everything to the end of the line, semicolon included:

```console runnable
$ psql -c 'SELECT 1 AS kept -- SELECT 2 AS thrown_away'
 kept 
------
    1
(1 row)
```

## Operators are built from punctuation

An operator token is a string of characters from a fixed set: `+ - * / < > = ~ ! @ # % ^ & | ? `. The parser takes the longest string of them it can, with two exceptions that stop it swallowing a minus sign that belongs to the next token. That sounds abstract until you see it decide:

```console runnable
$ psql -c 'SELECT 2*-3 AS times_minus, 3 <> 4 AS one_way, 3 != 4 AS the_other'
 times_minus | one_way | the_other 
-------------+---------+-----------
          -6 | t       | t
(1 row)
```

`2*-3` was read as `2`, `*`, `-3` and not as one operator called `*-`, because a multicharacter operator may not end in `+` or `-` unless it also contains one of the characters the manual lists. `<>` and `!=` are the same operator with two spellings, both meaning not equal; `<>` is the one in the standard.

Writing `2 * -3` with spaces is the same statement, and is what to do in your own SQL. The rule exists for the cases where you cannot tell, and the fix in every one of them is a space.

The special characters are the punctuation that is not an operator: parentheses, the comma, the semicolon, the colon, the asterisk when it means every column, and the brackets of a subscript. Two of them are worth a demonstration here, because they surprise people.

A subscript is a special character, and the grammar only allows it where a value expression is already complete, which an `ARRAY` constructor in a select list is not:

```console runnable
$ psql -c 'SELECT ARRAY[1,2,3][2]'
ERROR:  syntax error at or near "["
LINE 1: SELECT ARRAY[1,2,3][2]
                           ^
```

Parentheses make it one:

```console runnable
$ psql -c 'SELECT (ARRAY[1,2,3])[2]'
 array 
-------
     2
(1 row)
```

And the semicolon ends a statement, which means a single `-c` can carry two of them. psql prints a result for each:

```console runnable
$ psql -c 'SELECT 1 AS first; SELECT 2 AS second'
 first 
-------
     1
(1 row)

 second 
--------
      2
(1 row)
```

The colon is the one special character in that list that is not the server's at all. In psql, `:name` is a client-side variable that is substituted before anything is sent, which is why a lesson in [[psql-in-depth]] is where it belongs rather than here.

## The caret is pointing at a token

Every syntax error carries three lines: the message, the `LINE` the parser was on, and a caret under the character where it gave up. The caret is placed at the token the parser could not accept, which is usually one token **after** the mistake.

```console runnable
$ psql -c 'SELECT 1 + FROM t_lex'
ERROR:  syntax error at or near "FROM"
LINE 1: SELECT 1 + FROM t_lex
                   ^
```

Nothing is wrong with `FROM`. The mistake is the missing right operand of `+`, and the parser only discovered it on reaching the next token, so that is where the caret went. Read a caret as "everything up to here was acceptable", and look just to its left.

Compare an error from the stage after parsing:

```console runnable
$ psql -c 'SELECT nosuchcol FROM t_lex'
ERROR:  column "nosuchcol" does not exist
LINE 1: SELECT nosuchcol FROM t_lex
               ^
```

Here the caret is exactly on the offending token, because the statement parsed and the failure was a lookup. That is the practical difference: `syntax error` means look to the left of the caret, anything else means look at it.

With a file, `LINE` earns its name:

```console runnable
$ printf 'SELECT value,\n       name\n  FROM t_lex\n WHERE value == 20;\n' > broken.sql
```

```console runnable
$ psql -f broken.sql
psql:broken.sql:4: ERROR:  operator does not exist: integer == integer
LINE 4:  WHERE value == 20;
                     ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

Four pieces of information in five lines: the file, the line number in it, that `==` was read as an operator token at all, and that no such operator is defined for two integers. Equality in SQL is a single `=`.

## The same words in the other two shells

The three engines cut a statement into tokens in mostly the same way, and the exceptions are the ones that cost people afternoons. All three concern a word in double quotes and a name in mixed case.

PostgreSQL treats a double-quoted word as an identifier, always, and complains when there is no such column:

```console runnable
$ psql -c 'SELECT "hello"'
ERROR:  column "hello" does not exist
LINE 1: SELECT "hello"
               ^
```

SQLite accepts it as a string constant when it cannot be resolved as an identifier. Its own documentation calls this a misfeature, kept for compatibility with old applications:

```console runnable
$ sqlite3 lex.db 'SELECT "hello"'
hello
```

So a misspelled column name in SQLite does not fail; it quietly becomes the text of the misspelling. That is worth knowing before you port a query into it. When the word can be resolved, the identifier wins:

```console runnable
$ sqlite3 lex.db 'CREATE TABLE a (b int)'
```

```console runnable
$ sqlite3 lex.db 'INSERT INTO a VALUES (1)'
```

```console runnable
$ sqlite3 lex.db 'SELECT "b" FROM a'
1
```

SQLite folds nothing, and compares unquoted names case insensitively instead, so the table made as `a` answers to `A`:

```console runnable
$ sqlite3 lex.db 'SELECT b FROM A'
1
```

MySQL treats a double-quoted word as a string, like SQLite but without the fallback, because its own identifier quote is a different character. The `--table` here asks the client for the box it draws by default when it is printing to a terminal, and skips when it is printing anywhere else:

```console runnable
$ mysql --table -e 'SELECT "hello"'
+-------+
| hello |
+-------+
| hello |
+-------+
```

And MySQL stores a table name as the file it keeps it in, which on Linux is case sensitive. The name is not folded and not matched loosely, so a table created in mixed case can only be asked for that way:

```console runnable
$ mysql learner -e 'CREATE TABLE MyT (a int)'
```

```console runnable
$ mysql learner -e 'SELECT count(*) FROM myt'
ERROR 1146 (42S02) at line 1: Table 'learner.myt' doesn't exist
```

```console runnable
$ mysql learner --table -e 'SELECT count(*) FROM MyT'
+----------+
| count(*) |
+----------+
|        0 |
+----------+
```

That is the one that moves a schema from a developer's laptop, where the file system ignores case, to a Linux server that does not, and breaks half the queries on arrival. A full comparison of the three engines' dialects has a module of its own in [[other-engines]]; what matters here is that the tokeniser is where they first disagree.

```quiz
id: lexical-quoted-order
question: 'A column was created as `"Order"`, with the capital and the quotes. Which statement reads it?'
options:
  - text: 'The one that writes `"Order"` in double quotes, capital included'
    correct: true
    why: The stored name has a capital O, so only a quoted identifier spelling it exactly will find it.
  - text: 'The one that writes `Order` unquoted'
    why: Unquoted, this folds to `order`, which is also a reserved word, so it fails as a syntax error before the lookup.
  - text: 'The one that writes `order` unquoted and in lower case'
    why: Same folding, same reserved word, same syntax error.
  - text: 'The one that writes `"order"` quoted and in lower case'
    why: A well formed identifier, but the stored name is `Order`, so the column does not exist.
explain: A quoted identifier is matched byte for byte. This is the cost of one capital letter in one name, paid at every mention of it for ever.
```

```quiz
id: lexical-caret-position
question: Why does `SELECT 1 + FROM t` put the caret under `FROM`?
options:
  - text: The parser accepted everything up to that token and failed on reaching it
    correct: true
    why: The missing operand only becomes a failure when the next token turns out not to be one, so the caret lands one token past the mistake.
  - text: '`FROM` is misspelled or in the wrong case'
    why: It is neither; the keyword is fine, and keywords are case insensitive.
  - text: The caret always points at the last token of the statement
    why: It points at the token where parsing stopped, which is often in the middle.
  - text: '`FROM` is a reserved word and cannot follow an operator'
    why: It cannot, but the reason is that an operator needs an operand, not anything about reservation.
explain: Read a syntax error's caret as a mark of how far the parse got. Non-syntax errors, like a column that does not exist, point at the token itself.
```

```quiz
id: lexical-whitespace-token
question: Which of these is NOT thrown away as whitespace before the statement is executed?
options:
  - text: 'The space inside the quoted identifier `"C d"`'
    correct: true
    why: It is inside a quoted identifier, which is one token; the space is part of the name.
  - text: A newline between a select list and its `FROM`
    why: Between tokens, so it is whitespace.
  - text: Everything after `--` on a line
    why: A line comment is whitespace to the parser.
  - text: A block comment spanning three lines
    why: Also whitespace, however many lines or nested pairs it contains.
explain: Whitespace and comments separate tokens; inside a token, every character counts, which is what makes a quoted identifier able to hold spaces at all.
```

```mistakes
- **Naming a column after a keyword and discovering it later.** `CREATE TABLE t (select int)` fails outright, which is the kind outcome. The expensive one is a column called `value` or `name`, which works unquoted today and collides with a future release's new keyword. Check a name against `pg_get_keywords()` before you commit to it, and prefer a name with two words in it.
- **Expecting `"Name"` and `Name` to be the same column.** They are the same only while nothing is quoted anywhere. One quoted creation makes every later reference quote it too, including the ones in other people's reports.
- **Reading the caret as the error.** In a syntax error the caret is one token past the mistake. Look left of it; the token under it is usually innocent.
- **Trusting a misspelled column in SQLite.** `WHERE "nmae" = 'x'` is a comparison against the text `nmae` in SQLite and an error in PostgreSQL. A query that silently returns nothing is harder to find than one that fails.
- **Moving a mixed-case MySQL schema to Linux.** `MyTable` and `mytable` are two tables there and one on a Mac. Create everything in lower case and the question never arises.
```

## Practice

```task
id: lex-quoted-identifiers
title: One quoted name, and the cost of it
goal: |
  Work in `/home/learner/lab/sql-syntax/lexical-structure`, in your `learner` database.

  Create a table called `Orders`, written with the capital O and no quotes, with three columns: `"order"`, an integer primary key, written as a quoted identifier because the word is reserved; `value`, an integer that cannot be null, written unquoted; and `"Total Price"`, numeric, written quoted.

  Insert two rows: `(1, 10, 9.99)` and `(2, 20, 5.50)`.

  Then answer three questions from the catalog rather than from memory, writing bare values with no headers:

  - `stored.txt`: the table's name as `pg_class` stores it.
  - `cols.txt`: the three column names as `pg_attribute` stores them, one per line, in the order they were declared.
  - `total.txt`: the sum of the quoted `"order"` column.
folder: /home/learner/lab/sql-syntax/lexical-structure
setup: |
  mkdir -p /home/learner/lab/sql-syntax/lexical-structure
  psql -q -c "DROP TABLE IF EXISTS orders"
hints:
  - 'An unquoted name folds to lower case, so the table you created as `Orders` is not stored under that spelling.'
  - 'The columns of one table are `SELECT attname FROM pg_attribute WHERE attrelid = (quoted name)::regclass AND attnum > 0 ORDER BY attnum`.'
  - 'Every mention of a quoted column needs its quotes, including the one inside `sum(...)`.'
checks:
  - name: The table is stored under the folded name, with the two quoted columns as written
    run: psql -tAc "SELECT relname FROM pg_class WHERE relname = 'orders'" && psql -tAc "SELECT count(*) FROM pg_attribute WHERE attrelid = 'orders'::regclass AND attname IN ('order', 'Total Price')"
    expect: |
      orders
      2
  - name: The quoted key is the primary key, and value cannot be null
    run: psql -tAc "SELECT a.attname FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey) WHERE i.indrelid = 'orders'::regclass AND i.indisprimary" && psql -tAc "SELECT attnotnull FROM pg_attribute WHERE attrelid = 'orders'::regclass AND attname = 'value'"
    expect: |
      order
      t
  - name: Both rows are there
    run: psql -tAc 'SELECT count(*) FROM orders'
    expect: "2"
  - name: The stored name is the one the catalog reports now
    run: cd /home/learner/lab/sql-syntax/lexical-structure && test -s stored.txt && test "$(cat stored.txt)" = "$(psql -tAc "SELECT relname FROM pg_class WHERE oid = 'orders'::regclass")" && cat stored.txt
    expect: orders
  - name: The column names are the ones the catalog reports now, in declaration order
    run: cd /home/learner/lab/sql-syntax/lexical-structure && test -s cols.txt && test "$(cat cols.txt)" = "$(psql -tAc "SELECT attname FROM pg_attribute WHERE attrelid = 'orders'::regclass AND attnum > 0 ORDER BY attnum")" && cat cols.txt
    expect: |
      order
      value
      Total Price
  - name: The total is the sum the table holds now
    run: cd /home/learner/lab/sql-syntax/lexical-structure && test "$(cat total.txt)" = "$(psql -tAc 'SELECT sum("order") FROM orders')" && cat total.txt
    expect: "3"
solution: |
  mkdir -p ~/lab/sql-syntax/lexical-structure
  cd ~/lab/sql-syntax/lexical-structure
  psql -c 'CREATE TABLE Orders ("order" int PRIMARY KEY, value int NOT NULL, "Total Price" numeric)'
  psql -c 'INSERT INTO orders VALUES (1, 10, 9.99), (2, 20, 5.50)'
  psql -tAc "SELECT relname FROM pg_class WHERE oid = 'orders'::regclass" > stored.txt
  psql -tAc "SELECT attname FROM pg_attribute WHERE attrelid = 'orders'::regclass AND attnum > 0 ORDER BY attnum" > cols.txt
  psql -tAc 'SELECT sum("order") FROM orders' > total.txt
  cat stored.txt cols.txt total.txt
```

```task
id: lex-comments-and-layout
title: A statement laid out for a reader
goal: |
  The button below creates a table called `tokens` in your `learner` database, with five rows of words and counts, and empties the working folder.

  Write a file called `report.sql` in `/home/learner/lab/sql-syntax/comments` holding **one** statement that returns the total of `n` for the rows whose `word` begins with a lower-case `a`, as a single value.

  Lay it out the way you would want to find it in somebody else's repository:

  - at least four lines,
  - a line comment, written with a double hyphen, saying what the statement is for,
  - a block comment containing another block comment inside it.

  Leave the answer in `answer.txt` as a bare value, produced by running the file rather than by typing the query again.
folder: /home/learner/lab/sql-syntax/comments
setup: |
  @include shared/tokens-table.sh
hints:
  - 'Newlines between tokens are whitespace, so a statement may be broken wherever one token ends.'
  - 'PostgreSQL block comments nest, so `/* outer /* inner */ outer again */` is one comment.'
  - '`psql -tAf report.sql` runs a file and prints the bare value, which is what belongs in `answer.txt`.'
checks:
  - name: The file holds one statement over at least four lines
    run: cd /home/learner/lab/sql-syntax/comments && test -s report.sql && test "$(grep -c . report.sql)" -ge 4 && test "$(grep -c ';' report.sql)" -le 1 && echo laid-out
    expect: laid-out
  - name: It carries a line comment and a nested block comment
    run: cd /home/learner/lab/sql-syntax/comments && grep -c -- '--' report.sql > /dev/null && test "$(tr -cd '/' < report.sql | wc -c | tr -d ' ')" -ge 4 && test "$(grep -c -- '--' report.sql)" -ge 1 && echo commented
    expect: commented
  - name: Running the file gives the total the table holds now
    run: cd /home/learner/lab/sql-syntax/comments && test "$(psql -tAf report.sql)" = "$(psql -tAc "SELECT sum(n) FROM tokens WHERE word LIKE 'a%'")" && psql -tAf report.sql
    expect: "33"
  - name: The answer file is the file's own output
    run: cd /home/learner/lab/sql-syntax/comments && test "$(cat answer.txt)" = "$(psql -tAf report.sql)" && cat answer.txt
    expect: "33"
solution: |
  cd ~/lab/sql-syntax/comments
  printf 'SELECT sum(n) -- how much the a words came to\n  FROM tokens\n /* counts only the lower-case a /* the upper-case ones are another report */ */\n WHERE word LIKE %s;\n' "'a%'" > report.sql
  cat report.sql
  psql -tAf report.sql > answer.txt
  cat answer.txt
```

```task
id: lex-three-engines
title: One quoted word, three answers
goal: |
  Work in `/home/learner/lab/sql-syntax/three-engines`. Ask all three engines on this machine what `SELECT "hello"` means to them, and record what each one does, as bare values with no headers or decoration:

  - `pg.txt`: the five-character SQLSTATE PostgreSQL raises for it.
  - `sqlite.txt`: what the sqlite3 shell prints for it.
  - `mysql.txt`: what the mysql client prints for it, with no table drawing around it.
  - `mysql-missing.txt`: the error number MySQL gives when a table does not exist. Make that happen with a table name of your own choosing, in your `learner` database.
folder: /home/learner/lab/sql-syntax/three-engines
setup: |
  mkdir -p /home/learner/lab/sql-syntax/three-engines
  rm -f /home/learner/lab/sql-syntax/three-engines/*.txt
hints:
  - '`\set VERBOSITY verbose` puts the SQLSTATE in front of the message, and `sed` can cut it out.'
  - '`sqlite3 ":memory:"` needs no file for a one-line question.'
  - 'The mysql client prints bare values with `-N -B`, and its error lines begin with the word ERROR and the number.'
checks:
  - name: The PostgreSQL code is the one it raises now
    run: cd /home/learner/lab/sql-syntax/three-engines && test "$(cat pg.txt)" = "$(psql -c '\set VERBOSITY verbose' -c 'SELECT "hello"' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p')" && cat pg.txt
    expect: "42703"
  - name: SQLite printed the word itself
    run: cd /home/learner/lab/sql-syntax/three-engines && test "$(cat sqlite.txt)" = "$(sqlite3 ":memory:" 'SELECT "hello"')" && cat sqlite.txt
    expect: hello
  - name: MySQL printed the word itself, undecorated
    run: cd /home/learner/lab/sql-syntax/three-engines && test "$(cat mysql.txt)" = "$(mysql -N -B -e 'SELECT "hello"')" && cat mysql.txt
    expect: hello
  - name: The missing-table number is the one MySQL gives now
    run: cd /home/learner/lab/sql-syntax/three-engines && test "$(cat mysql-missing.txt)" = "$(mysql learner -e 'SELECT 1 FROM no_such_table_here' 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p')" && cat mysql-missing.txt
    expect: "1146"
solution: |
  mkdir -p ~/lab/sql-syntax/three-engines
  cd ~/lab/sql-syntax/three-engines
  psql -c '\set VERBOSITY verbose' -c 'SELECT "hello"' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p' > pg.txt
  sqlite3 ":memory:" 'SELECT "hello"' > sqlite.txt
  mysql -N -B -e 'SELECT "hello"' > mysql.txt
  mysql learner -e 'SELECT 1 FROM no_such_table_here' 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p' > mysql-missing.txt
  cat pg.txt sqlite.txt mysql.txt mysql-missing.txt
```
