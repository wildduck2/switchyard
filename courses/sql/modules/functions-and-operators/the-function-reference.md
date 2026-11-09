---
id: the-function-reference
title: "Finding a function"
summary: "Where the built-in functions are written down and how to look one up: the manual's chapter of functions and its notation, psql's \\df with name and argument patterns and the S that shows the system ones, what \\df+ and \\sf say about a function's language, volatility and C name, the SQL syntax that turns into an ordinary function and the constructs that are not functions at all, searching pg_proc by description and result type, \\do+ for the function behind an operator, and the function lists of SQLite and MySQL."
minutes: 20
objectives:
  - Find a function in the manual's chapter by the type or construct it belongs to, and read the chapter's notation
  - List functions with \df, by name pattern and by argument types, and say why \df alone lists nothing
  - Read what \df+ and \sf say about a function, from its volatility and language to its C name and description
  - Recognise the SQL syntax the parser turns into an ordinary function, and the constructs that are not functions
  - Search pg_proc by description or by result type when the name is unknown
  - Follow an operator to the function behind it with \do+
  - Find a function in SQLite's pragma_function_list and in MySQL's HELP
sources:
  - title: "PostgreSQL functions and operators"
    url: https://www.postgresql.org/docs/18/functions.html
  - title: "PostgreSQL psql"
    url: https://www.postgresql.org/docs/18/app-psql.html
  - title: "PostgreSQL pg_proc"
    url: https://www.postgresql.org/docs/18/catalog-pg-proc.html
resources:
  - title: "PostgreSQL pg_description"
    url: https://www.postgresql.org/docs/18/catalog-pg-description.html
    kind: reference
    note: "Where the one-line descriptions that \\df+ and obj_description print are kept."
  - title: "SQLite PRAGMA function_list"
    url: https://www.sqlite.org/pragma.html#pragma_function_list
    kind: reference
    note: "The table-valued pragma that lists every function a connection knows, one row per calling signature."
  - title: "MySQL HELP statement"
    url: https://dev.mysql.com/doc/refman/8.4/en/help.html
    kind: reference
    note: "The help tables in the server, which are the only list of MySQL's built-in functions there is."
---

PostgreSQL ships with more than three thousand functions, and most problems someone has already solved with one of them. [[sql-syntax]] called functions and read one signature with `\df`, and [[type-conversion]] showed how a call picks among overloads of the same name. This lesson is about finding the function in the first place: in the manual, in psql, and in the catalog that both of those read.

## The chapter, and its notation

Chapter 9 of the manual, Functions and Operators, has 31 sections, and they fall into three groups. Most are arranged by data type: logical operators, comparison, mathematical, string, binary string, bit string, pattern matching, formatting, date and time, enum, geometric, network, text search, UUID, XML, JSON, sequences, arrays, and ranges. A few are arranged by construct, for things that work on any type: conditional expressions such as `CASE` and `COALESCE`, aggregate functions, window functions, `MERGE` support, subquery expressions, row and array comparisons, and set-returning functions. The last group is about the system: information functions, administration functions, trigger and event trigger functions, and the statistics functions. A function that belongs to one feature can live outside the chapter altogether; the large object functions of [[more-data-types]] are documented with large objects, not here.

Each section is a set of tables, and each entry gives a signature, a sentence and an example. The chapter explains its notation once, at the top:

```
repeat ( text, integer ) → text
repeat('Pg', 4) → PgPgPgPg
```

The first line says that `repeat` takes a `text` and an `integer` and returns a `text`. The second line uses the same arrow for something else, the result of running the example, which you can check:

```console runnable
$ psql -tAc "SELECT repeat('Pg', 4)"
PgPgPgPg
```

Square brackets mark optional arguments, as they do in the synopses `\h` prints, so the entry `btrim ( string text [, characters text ] )` is two functions, one with the second argument and one without. The chapter also warns that very little of it is in the SQL standard: apart from the most basic arithmetic and comparison, and the functions marked as standard, everything in it is a PostgreSQL extension. The string section shows the split most clearly, with a table of the SQL-standard functions and a second table of the others.

## \df, and why it lists nothing at first

Ask psql for the functions in a new database and it finds none:

```console runnable
$ psql -c '\df'
                       List of functions
 Schema | Name | Result data type | Argument data types | Type 
--------+------+------------------+---------------------+------
(0 rows)
```

That is not a broken install. With no pattern, `\df` lists only the functions somebody created, and the built-in ones live in the schema `pg_catalog`, which it leaves out. Add `S` for system, or give it a pattern, and they appear:

```console runnable
$ psql -c '\dfS' | grep 'rows)'
(3417 rows)
```

A pattern is a name with wildcards, `*` for any run of characters and `?` for one, and it matches the whole name, not part of it. Anything ending in `trim`:

```console runnable
$ psql -c '\df *trim'
                         List of functions
   Schema   | Name  | Result data type | Argument data types | Type 
------------+-------+------------------+---------------------+------
 pg_catalog | btrim | bytea            | bytea, bytea        | func
 pg_catalog | btrim | text             | text                | func
 pg_catalog | btrim | text             | text, text          | func
 pg_catalog | ltrim | bytea            | bytea, bytea        | func
 pg_catalog | ltrim | text             | text                | func
 pg_catalog | ltrim | text             | text, text          | func
 pg_catalog | rtrim | bytea            | bytea, bytea        | func
 pg_catalog | rtrim | text             | text                | func
 pg_catalog | rtrim | text             | text, text          | func
(9 rows)
```

The words after the name are patterns for the argument types, first, second and so on, and a function may have more arguments than you list. A `-` in place of a type means there is no argument in that place, which is how you ask for the versions that take exactly one `text`:

```console runnable
$ psql -c '\df *trim text -'
                         List of functions
   Schema   | Name  | Result data type | Argument data types | Type 
------------+-------+------------------+---------------------+------
 pg_catalog | btrim | text             | text                | func
 pg_catalog | ltrim | text             | text                | func
 pg_catalog | rtrim | text             | text                | func
(3 rows)
```

The last column says what kind of function each row is: `func` for an ordinary one, `agg` for an aggregate, `window` for a window function and `proc` for a procedure. Letters after `\df` keep only some kinds, `a`, `n`, `w`, `p`, and `t` for the functions that return `trigger`. The window functions are a short list, all of them in [[window-functions]]:

```console runnable
$ psql -c '\dfwS'
                                               List of functions
   Schema   |     Name     | Result data type |          Argument data types          |  Type  
------------+--------------+------------------+---------------------------------------+--------
 pg_catalog | cume_dist    | double precision |                                       | window
 pg_catalog | dense_rank   | bigint           |                                       | window
 pg_catalog | first_value  | anyelement       | anyelement                            | window
 pg_catalog | lag          | anycompatible    | anycompatible, integer, anycompatible | window
 pg_catalog | lag          | anyelement       | anyelement                            | window
 pg_catalog | lag          | anyelement       | anyelement, integer                   | window
 pg_catalog | last_value   | anyelement       | anyelement                            | window
 pg_catalog | lead         | anycompatible    | anycompatible, integer, anycompatible | window
 pg_catalog | lead         | anyelement       | anyelement                            | window
 pg_catalog | lead         | anyelement       | anyelement, integer                   | window
 pg_catalog | nth_value    | anyelement       | anyelement, integer                   | window
 pg_catalog | ntile        | integer          | integer                               | window
 pg_catalog | percent_rank | double precision |                                       | window
 pg_catalog | rank         | bigint           |                                       | window
 pg_catalog | row_number   | bigint           |                                       | window
(15 rows)
```

## What \df+ and \sf add

A `+` adds nine columns, and an `x` prints each function as a record of lines, which suits a table that wide:

```console runnable
$ psql -c '\dfx+ repeat'
List of functions
-[ RECORD 1 ]-------+-------------------------
Schema              | pg_catalog
Name                | repeat
Result data type    | text
Argument data types | text, integer
Type                | func
Volatility          | immutable
Parallel            | safe
Owner               | postgres
Security            | invoker
Leakproof?          | no
Access privileges   | 
Language            | internal
Internal name       | repeat
Description         | replicate string n times
```

**Volatility** is the promise the function makes about its result: `immutable` means the same arguments always give the same answer, `stable` that the answer holds for the length of one statement, and `volatile` that it can change from call to call. **Parallel** says whether a parallel worker may run it. Both decide what the planner may do with a call, and [[functions-and-procedures]] goes into them. **Owner** is the bootstrap superuser, **Security** `invoker` means the function runs with the privileges of whoever calls it, and **Leakproof?** says whether it can reveal its arguments through an error, which matters for [[roles-and-security]]. An empty **Access privileges** means the default, `EXECUTE` for everyone. **Language** `internal` means the function is C code compiled into the server, and **Internal name** is the name of that C function. **Description** is the one-line comment stored in `pg_description`, the same text `obj_description` reads.

The internal name need not match the SQL name. The one-argument `ltrim` is a C function called `ltrim1`, because the C side has one function per variant:

```console runnable
$ psql -tA -c '\df+ ltrim text -' | cut -d'|' -f2,4,13
ltrim|text|ltrim1
```

`\sf` prints a function's definition. For an internal one, the definition is the C name and nothing else, since the code is in the server's source, not in the database:

```console runnable
$ psql -c '\sf repeat'
CREATE OR REPLACE FUNCTION pg_catalog.repeat(text, integer)
 RETURNS text
 LANGUAGE internal
 IMMUTABLE PARALLEL SAFE STRICT
AS $function$repeat$function$
```

Some built-ins are written in SQL, and those you can read in full. The one-argument `age` is the two-argument one with today's date filled in:

```console runnable
$ psql -c '\sf pg_catalog.age(timestamp)'
CREATE OR REPLACE FUNCTION pg_catalog.age(timestamp without time zone)
 RETURNS interval
 LANGUAGE sql
 STABLE PARALLEL SAFE STRICT COST 1
RETURN age((CURRENT_DATE)::timestamp without time zone, $1)
```

The type in the call had to be given, because `age` has five versions and `\sf` shows one function, not a name. The split between the languages, counted from the catalog:

```console runnable
$ psql -tAc "SELECT (SELECT lanname FROM pg_language WHERE oid = prolang), count(*) FROM pg_proc GROUP BY prolang ORDER BY 2 DESC"
internal|3263
c|93
sql|61
```

The C functions are not part of the server binary but loaded from libraries: most of them convert text between character encodings, and three belong to PL/pgSQL.

## Syntax that becomes a function

Some of what looks like a function call is syntax from the SQL standard, which the parser rewrites into a call to a function with another name. `trim` is the usual surprise:

```console runnable
$ psql -c '\df trim'
                       List of functions
 Schema | Name | Result data type | Argument data types | Type 
--------+------+------------------+---------------------+------
(0 rows)
```

```console runnable
$ psql -tAc "SELECT '[' || trim('  padded  ') || ']'"
[padded]
```

An error shows what the parser made of it, because the message names the function it went looking for:

```console runnable
$ psql -c "SELECT trim(1)"
ERROR:  function pg_catalog.btrim(integer) does not exist
LINE 1: SELECT trim(1)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

`TRIM(BOTH ...)` and plain `TRIM(...)` become `btrim`, `TRIM(LEADING ...)` becomes `ltrim` and `TRIM(TRAILING ...)` becomes `rtrim`. The same thing happens to `SUBSTRING (... FROM ... FOR ...)`, `POSITION (... IN ...)`, `OVERLAY`, `EXTRACT`, `NORMALIZE` and `OVERLAPS`, which become functions of the same name, and to `AT TIME ZONE`, which becomes `timezone`, and `COLLATION FOR`, which becomes `pg_collation_for`. The arguments do not always keep their order. `POSITION(a IN b)` calls `position(b, a)`, and the name is a keyword that can only be used in the standard form unless you qualify it:

```console runnable
$ psql -tAc "SELECT position('c' IN 'abcabc'), pg_catalog.position('abcabc', 'c')"
3|3
```

```console runnable
$ psql -c "SELECT position('abcabc', 'c')"
ERROR:  syntax error at or near ","
LINE 1: SELECT position('abcabc', 'c')
                                ^
```

Other constructs are not functions at all. `COALESCE`, `GREATEST` and `LEAST` are expressions of their own, `NULLIF` is a comparison, and `CURRENT_DATE`, `CURRENT_TIMESTAMP` and `CURRENT_USER` are special values, so `\df coalesce` finds nothing either, and their documentation is in the sections on conditional expressions and on date and time functions rather than in any `pg_proc` row. That is also why `COALESCE(VARIADIC ...)` does not work: only a real function can take its arguments as an array.

## Searching the catalog when you do not know the name

`\df` needs a name. When you know only what the function should do, search the descriptions instead. Something to quote a string for a query you are building:

```console runnable
$ psql -c "SELECT oid::regprocedure AS function, obj_description(oid, 'pg_proc') AS description FROM pg_proc WHERE obj_description(oid, 'pg_proc') ILIKE '%quote%' ORDER BY proname, oid"
          function          |                         description                         
----------------------------+-------------------------------------------------------------
 quote_ident(text)          | quote an identifier for usage in a querystring
 quote_literal(text)        | quote a literal for usage in a querystring
 quote_literal(anyelement)  | quote a data value for usage in a querystring
 quote_nullable(text)       | quote a possibly-null literal for usage in a querystring
 quote_nullable(anyelement) | quote a possibly-null data value for usage in a querystring
(5 rows)
```

Or search by the type of the result. Thirteen functions return a `date`, and the list shows what else lives in `pg_proc` besides the functions the manual describes:

```console runnable
$ psql -c "SELECT oid::regprocedure AS function, obj_description(oid, 'pg_proc') AS description FROM pg_proc WHERE prorettype = 'date'::regtype ORDER BY proname, oid"
              function              |               description                
------------------------------------+------------------------------------------
 date(timestamp with time zone)     | convert timestamp with time zone to date
 date(timestamp without time zone)  | convert timestamp to date
 date_in(cstring)                   | I/O
 date_larger(date,date)             | larger of two
 date_mii(date,integer)             | implementation of - operator
 date_pli(date,integer)             | implementation of + operator
 date_recv(internal)                | I/O
 date_smaller(date,date)            | smaller of two
 integer_pl_date(integer,date)      | implementation of + operator
 make_date(integer,integer,integer) | construct date
 max(date)                          | maximum value of all date input values
 min(date)                          | minimum value of all date input values
 to_date(text,text)                 | convert text to date
(13 rows)
```

Four of them are the functions the manual documents for you to call: `make_date`, `to_date`, and the aggregates `max` and `min`. The two `date` functions are the casts from the timestamp types, which run when you write `::date` or `date(...)`. `date_in` and `date_recv` read a date from text and from the binary protocol, and are what the type is made of. `date_larger` and `date_smaller` are the steps `max` and `min` take for each row. The three described as implementations are the functions behind operators.

## The function behind an operator

An operator is a name and two types pointing at a function, and `\do+` shows which one. The operator pattern comes first, then the two argument types:

```console runnable
$ psql -c '\do+ - date integer'
                                             List of operators
   Schema   | Name | Left arg type | Right arg type | Result type | Function | Leakproof? | Description 
------------+------+---------------+----------------+-------------+----------+------------+-------------
 pg_catalog | -    | date          | integer        | date        | date_mii | no         | subtract
(1 row)
```

The function can be called by name, and gives the same answer:

```console runnable
$ psql -tAc "SELECT date '2026-10-25' - 7, date_mii(date '2026-10-25', 7)"
2026-10-18|2026-10-18
```

That is a way to find out what an operator does when its symbol tells you nothing, not a reason to call `date_mii` in your queries: the operator is the documented interface, and the function behind it is an implementation detail that the manual does not list. [[extending-sql]] builds an operator of its own the same way, from a function.

## The other two engines

SQLite keeps its functions in a table-valued pragma, one row per name and number of arguments, so the question `\df *trim` asks looks like this:

```console runnable
$ sqlite3 ":memory:" "SELECT name, narg FROM pragma_function_list WHERE name LIKE '%trim' ORDER BY name, narg;"
ltrim|1
ltrim|2
rtrim|1
rtrim|2
trim|1
trim|2
```

`narg` is -1 for a function that takes any number of arguments, and the `type` column says `s` for a scalar function, `a` for an aggregate and `w` for a window function:

```console runnable
$ sqlite3 ":memory:" "SELECT type, count(DISTINCT name) FROM pragma_function_list GROUP BY type ORDER BY type;"
a|14
s|171
w|11
```

In SQLite `trim` is a real function with one or two arguments, and the standard `TRIM(BOTH ... FROM ...)` syntax does not exist.

MySQL has no table of its built-in functions at all. `information_schema.ROUTINES` lists only the stored functions and procedures that someone created, and the list of built-ins is the help in the server's own tables, which [[getting-started]] used for statements. A function is a help topic of its own, with examples:

```console runnable
$ mysql -e "help 'lpad'"
Name: 'LPAD'
Description:
Syntax:
LPAD(str,len,padstr)

Returns the string str, left-padded with the string padstr to a length
of len characters. If str is longer than len, the return value is
shortened to len characters.

URL: https://dev.mysql.com/doc/refman/8.4/en/string-functions.html

Examples:
mysql> SELECT LPAD('hi',4,'??');
        -> '??hi'
mysql> SELECT LPAD('hi',1,'??');
        -> 'h'

```

And each category lists the topics in it, which is the nearest MySQL comes to `\df`:

```console runnable
$ mysql -e "help 'String Functions'" | head -8
You asked for help about help category: "String Functions"
For more information, type 'help <item>', where <item> is one of the following
topics:
   ASCII
   BIN
   BIT_LENGTH
   CHAR FUNCTION
   CHAR_LENGTH
```

```quiz
id: fn-df-empty
question: In a new database, psql -c '\df' lists no rows. Why?
options:
  - text: Without a pattern or the S modifier, \df lists only functions that users created, and the built-ins are in pg_catalog
    correct: true
  - The built-in functions are loaded only when they are first called
  - \df lists only functions with a description
  - The learner role may not see the built-in functions
explain: \dfS lists all of them, and any pattern, such as \df *trim, includes pg_catalog too.
```

```quiz
id: fn-trim-syntax
question: \df trim finds nothing, yet SELECT trim(' a ') works. Why?
options:
  - text: TRIM is SQL syntax, which the parser turns into a call to btrim, ltrim or rtrim
    correct: true
  - trim is hidden because its name is a keyword
  - \df does not search pg_catalog
  - trim is an operator, not a function
explain: The error from trim(1) names pg_catalog.btrim(integer), the function the parser went looking for.
```

```quiz
id: fn-internal-name
question: \df+ shows the internal name ltrim1 for ltrim(text). What is it?
options:
  - text: The name of the C function inside the server that runs ltrim(text)
    correct: true
  - The name of an older version of ltrim kept for compatibility
  - A second SQL function that ltrim calls
  - The name ltrim had in the SQL standard
explain: The language is internal, so \sf shows only that name; the code is in the server's source, and each variant has a C function of its own.
```

```quiz
id: fn-operator-function
question: A list of the functions that return a date includes date_pli(date,integer). What is it?
options:
  - text: The function behind the + operator for a date and an integer, which \do+ shows in its Function column
    correct: true
  - A function for adding days that the manual recommends
  - The input function of the date type
  - An aggregate over dates
explain: Its description is implementation of + operator. It can be called by name, but the operator is the documented interface.
```

```quiz
id: fn-notation-arrow
question: In the manual's tables, the example repeat('Pg', 4) is followed by an arrow and PgPgPgPg. What does the arrow mean there?
options:
  - text: It gives the result of running the example
    correct: true
  - It gives the type the function returns
  - It shows that repeat is an operator
  - It shows the cast applied to the result
explain: In a signature the same arrow is followed by the result type, as in the entry for repeat ( text, integer ); in an example it is followed by the result.
```

```mistakes
- **Taking an empty \df for a database with no functions.** Without a pattern it shows only user functions; use \dfS or a pattern.
- **Writing a LIKE pattern for \df.** psql patterns use * and ?, and match the whole name.
- **Looking for TRIM, COALESCE or CURRENT_DATE in pg_proc.** The first becomes btrim, ltrim or rtrim; the others are not functions at all.
- **Calling the function behind an operator.** date_mii works, but the operator is the interface the manual documents.
- **Expecting \sf to show C code.** An internal function's definition is just the name of its C function.
- **Asking \sf about a name with several versions.** Give the argument types, as in \sf pg_catalog.age(timestamp).
- **Looking for MySQL's functions in information_schema.** ROUTINES holds only stored routines; the built-ins are in HELP.
```

## Practice

```task
id: fn-find-by-name
title: Find by name and by kind
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `trims.txt`: the functions whose names end in `trim` and that take exactly one `text` argument, one per line, sorted by name, written as `oid::regprocedure` writes them, for example `btrim(text)`.
  - `types.txt`: one line, pipe separated, the word `\df` shows in its Type column for `count`, `row_number` and `repeat`.
  - `windows.txt`: one line, the number of window functions in `pg_catalog`.
  - `operator.txt`: one line, the name of the function behind the operator `date - integer`.
folder: /home/learner/lab/functions-and-operators/find
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/find
  rm -f /home/learner/lab/functions-and-operators/find/*.txt
hints:
  - 'A - in place of an argument type tells \df there is no argument in that place.'
  - 'psql -tA prints \df as bare rows with | between the columns, so cut can pick the Type.'
  - '\do+ takes the operator first and then the two argument types, and shows the function.'
checks:
  - name: Three one-argument trims
    run: cd /home/learner/lab/functions-and-operators/find && test -s trims.txt && cat trims.txt
    expect: |
      btrim(text)
      ltrim(text)
      rtrim(text)
  - name: Three kinds
    run: cd /home/learner/lab/functions-and-operators/find && test -s types.txt && cat types.txt
    expect: "agg|window|func"
  - name: The window functions
    run: cd /home/learner/lab/functions-and-operators/find && test -s windows.txt && cat windows.txt
    expect: "15"
  - name: The function behind the operator
    run: cd /home/learner/lab/functions-and-operators/find && test -s operator.txt && cat operator.txt
    expect: "date_mii"
solution: |
  cd ~/lab/functions-and-operators/find
  psql -tAc "SELECT oid::regprocedure FROM pg_proc WHERE proname LIKE '%trim' AND pronargs = 1 AND proargtypes[0] = 'text'::regtype ORDER BY proname" > trims.txt
  a=$(psql -tA -c '\df count' | cut -d'|' -f5 | sort -u)
  b=$(psql -tA -c '\df row_number' | cut -d'|' -f5)
  c=$(psql -tA -c '\df repeat' | cut -d'|' -f5)
  echo "$a|$b|$c" > types.txt
  psql -tAc "SELECT count(*) FROM pg_proc WHERE prokind = 'w'" > windows.txt
  psql -tA -c '\do+ - date integer' | cut -d'|' -f6 > operator.txt
  cat trims.txt types.txt windows.txt operator.txt
```

```task
id: fn-read-a-builtin
title: Read a built-in
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `repeat.txt`: one line, pipe separated, the volatility, the language and the description that `\df+` shows for `repeat`.
  - `internal.txt`: one line, pipe separated, the internal names of `btrim(text)`, `ltrim(text)` and `rtrim(text)`.
  - `age.txt`: one line, pipe separated, the language of `age(timestamp)` and the count of lines of its definition that mention `CURRENT_DATE`.
  - `volatility.txt`: one line, pipe separated, the volatility of `now()`, `random()` and `repeat(text, integer)`, in the words `\df+` uses.
folder: /home/learner/lab/functions-and-operators/read
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/read
  rm -f /home/learner/lab/functions-and-operators/read/*.txt
hints:
  - 'In \df+ output the Volatility is the sixth column, the Language the twelfth, the Internal name the thirteenth and the Description the fourteenth.'
  - '\sf takes the argument types after the name, as in \sf pg_catalog.age(timestamp).'
  - 'random has several versions; \df+ random - keeps the one with no arguments.'
checks:
  - name: Three facts about repeat
    run: cd /home/learner/lab/functions-and-operators/read && test -s repeat.txt && cat repeat.txt
    expect: "immutable|internal|replicate string n times"
  - name: Three C names
    run: cd /home/learner/lab/functions-and-operators/read && test -s internal.txt && cat internal.txt
    expect: "btrim1|ltrim1|rtrim1"
  - name: A built-in in SQL
    run: cd /home/learner/lab/functions-and-operators/read && test -s age.txt && cat age.txt
    expect: "sql|1"
  - name: Three promises
    run: cd /home/learner/lab/functions-and-operators/read && test -s volatility.txt && cat volatility.txt
    expect: "stable|volatile|immutable"
solution: |
  cd ~/lab/functions-and-operators/read
  psql -tA -c '\df+ repeat' | cut -d'|' -f6,12,14 > repeat.txt
  a=$(psql -tA -c '\df+ btrim text -' | cut -d'|' -f13)
  b=$(psql -tA -c '\df+ ltrim text -' | cut -d'|' -f13)
  c=$(psql -tA -c '\df+ rtrim text -' | cut -d'|' -f13)
  echo "$a|$b|$c" > internal.txt
  a=$(psql -tA -c '\df+ age timestamp -' | cut -d'|' -f12)
  b=$(psql -c '\sf pg_catalog.age(timestamp)' | grep -c CURRENT_DATE)
  echo "$a|$b" > age.txt
  a=$(psql -tA -c '\df+ now' | cut -d'|' -f6)
  b=$(psql -tA -c '\df+ random -' | cut -d'|' -f6)
  c=$(psql -tA -c '\df+ repeat' | cut -d'|' -f6)
  echo "$a|$b|$c" > volatility.txt
  cat repeat.txt internal.txt age.txt volatility.txt
```

```task
id: fn-search-the-catalog
title: Search when the name is unknown
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `quote.txt`: the functions whose description contains the word `quote`, one per line, written as `oid::regprocedure` writes them, sorted by name and then by oid.
  - `dates.txt`: one line, pipe separated, the number of functions that return a `date`, and how many of those have a description that starts with `implementation of`.
  - `syntax.txt`: one line, pipe separated, the names of the functions that `TRIM(BOTH ...)`, `TRIM(LEADING ...)` and `TRIM(TRAILING ...)` become.
  - `position.txt`: one line, the result of calling the function behind `POSITION` by name, with `abcabc` as the string and `c` as what to look for.
folder: /home/learner/lab/functions-and-operators/search
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/search
  rm -f /home/learner/lab/functions-and-operators/search/*.txt
hints:
  - 'obj_description(oid, ''pg_proc'') is the description of a function, and prorettype its result type.'
  - 'Give TRIM an integer and the error names the function the parser looked for.'
  - 'POSITION(a IN b) calls position(b, a), and the name has to be qualified with pg_catalog to be called as a function.'
checks:
  - name: Five quoting functions
    run: cd /home/learner/lab/functions-and-operators/search && test -s quote.txt && cat quote.txt
    expect: |
      quote_ident(text)
      quote_literal(text)
      quote_literal(anyelement)
      quote_nullable(text)
      quote_nullable(anyelement)
  - name: Dates, and the operators among them
    run: cd /home/learner/lab/functions-and-operators/search && test -s dates.txt && cat dates.txt
    expect: "13|3"
  - name: Three trims behind TRIM
    run: cd /home/learner/lab/functions-and-operators/search && test -s syntax.txt && cat syntax.txt
    expect: "btrim|ltrim|rtrim"
  - name: POSITION by name
    run: cd /home/learner/lab/functions-and-operators/search && test -s position.txt && cat position.txt
    expect: "3"
solution: |
  cd ~/lab/functions-and-operators/search
  psql -tAc "SELECT oid::regprocedure FROM pg_proc WHERE obj_description(oid, 'pg_proc') ILIKE '%quote%' ORDER BY proname, oid" > quote.txt
  psql -tAc "SELECT count(*), count(*) FILTER (WHERE obj_description(oid, 'pg_proc') LIKE 'implementation of%') FROM pg_proc WHERE prorettype = 'date'::regtype" > dates.txt
  for w in BOTH LEADING TRAILING; do psql -c "SELECT trim($w FROM 1)" 2>&1 | sed -n 's/.*function pg_catalog\.\([a-z]*\)(.*/\1/p'; done | paste -sd'|' > syntax.txt
  psql -tAc "SELECT pg_catalog.position('abcabc', 'c')" > position.txt
  cat quote.txt dates.txt syntax.txt position.txt
```
