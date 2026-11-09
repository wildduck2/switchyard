---
id: function-call-syntax
title: Calling a function
summary: "The four ways to pass arguments to a function and the one way to read the error when none of them fit: positional arguments, arguments by name, defaults, a mixture of the two, the signature psql shows you, how an overloaded name is resolved, and why the same rounding call gives two different answers."
minutes: 35
objectives:
  - Call a function positionally, by name, and with a mix of both
  - Leave out an argument that has a default, and see the default in the signature
  - Read a function-does-not-exist error back to the types you actually passed
  - List a name's overloads and pick the one you meant with a cast
  - Call a variadic function, and an aggregate with its own ORDER BY
  - Say what the space before an opening parenthesis does in each engine
sources:
  - title: "PostgreSQL calling functions"
    url: https://www.postgresql.org/docs/18/sql-syntax-calling-funcs.html
  - title: "PostgreSQL function type resolution"
    url: https://www.postgresql.org/docs/18/typeconv-func.html
  - title: "PostgreSQL aggregate expressions"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-AGGREGATES
  - title: "MySQL function name parsing and resolution"
    url: https://dev.mysql.com/doc/refman/8.4/en/function-resolution.html
resources:
  - title: "PostgreSQL mathematical functions and operators"
    url: https://www.postgresql.org/docs/18/functions-math.html
    kind: reference
    note: "The table that shows which numeric functions exist for numeric and which for double precision. The gaps in it are what this lesson's rounding error is made of."
  - title: "PostgreSQL CREATE FUNCTION"
    url: https://www.postgresql.org/docs/18/sql-createfunction.html
    kind: reference
    note: "The whole statement, defaults and VARIADIC included. This lesson writes one small function in order to call it; the module on functions and procedures is where the statement itself is taken apart."
---

## A call is a name and a list of types

A function call is a name, a parenthesis, and arguments separated by commas. What makes it interesting is that the name alone does not identify the function: the server looks for one whose **argument types** match what you passed, so the same name can be several functions and a call can fail for a reason that has nothing to do with spelling.

```console runnable
$ psql -c 'SELECT length(1, 2)'
ERROR:  function length(integer, integer) does not exist
LINE 1: SELECT length(1, 2)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

Read that message as a question about your arguments rather than about the name. `length` exists; `length` taking two integers does not. The error always repeats the types it worked out from the call, which is the fastest way to discover that a column you thought was numeric is text.

A call can also name the schema the function lives in, which is how to be certain which one you got when two schemas offer the same name:

```console runnable
$ psql -c "SELECT pg_catalog.length('abc')"
 length 
--------
      3
(1 row)
```

## A function of your own to call

The built-in functions mostly take unnamed arguments, so to see the other ways of calling one, there has to be a function with named parameters. Writing one is three lines, and the module on [[functions-and-procedures]] is where the statement is explained properly:

```console runnable
$ psql -c "CREATE FUNCTION greet(name text, greeting text DEFAULT 'hello', shout boolean DEFAULT false) RETURNS text LANGUAGE sql IMMUTABLE AS \$\$ SELECT CASE WHEN shout THEN upper(greeting || ', ' || name) ELSE greeting || ', ' || name END \$\$"
CREATE FUNCTION
```

The backslashes in that line are the shell's, not SQL's: they stop zsh from treating `$$` as a variable, so that what psql receives is the dollar quoting from the lesson on constants. Three parameters, two of them with defaults.

The ordinary way to call it is positionally, in the order the parameters were declared:

```console runnable
$ psql -c "SELECT greet('ada', 'good morning', true)"
       greet       
-------------------
 GOOD MORNING, ADA
(1 row)
```

An argument with a default may be left out, and then the default is used. Leaving out the last two leaves only the one that has no default:

```console runnable
$ psql -c "SELECT greet('ada')"
   greet    
------------
 hello, ada
(1 row)
```

## Arguments by name

Positional calls get unreadable as soon as there are three arguments and two of them are booleans. PostgreSQL lets you name them instead, with an arrow:

```console runnable
$ psql -c "SELECT greet(name => 'ada', shout => true)"
   greet    
------------
 HELLO, ADA
(1 row)
```

The middle argument was skipped without a placeholder, which positional calling cannot do: once you want the third argument you must pass the second as well. Named arguments can also be mixed with positional ones, as long as the positional ones come first:

```console runnable
$ psql -c "SELECT greet('ada', shout => true)"
   greet    
------------
 HELLO, ADA
(1 row)
```

The other order is refused, because a positional argument after a named one has no position left to mean:

```console runnable
$ psql -c "SELECT greet(name => 'ada', 'hi')"
ERROR:  positional argument cannot follow named argument
LINE 1: SELECT greet(name => 'ada', 'hi')
                                    ^
```

A misspelled parameter name fails the same way a wrong type does, and the message shows what the server made of your call:

```console runnable
$ psql -c "SELECT greet(nome => 'ada')"
ERROR:  function greet(nome => unknown) does not exist
LINE 1: SELECT greet(nome => 'ada')
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

Two things are visible in `greet(nome => unknown)`. The name it could not match, and the type it gave the literal: `unknown`, because an unadorned string constant has no type until something needs it to have one, exactly as the last lesson showed.

## What the signature says

psql will show you a function's parameters, with their defaults:

```console runnable
$ psql -c '\df greet'
                                                   List of functions
 Schema | Name  | Result data type |                             Argument data types                             | Type 
--------+-------+------------------+-----------------------------------------------------------------------------+------
 public | greet | text             | name text, greeting text DEFAULT 'hello'::text, shout boolean DEFAULT false | func
(1 row)
```

And its whole definition, which is useful when the function is somebody else's:

```console runnable
$ psql -c '\sf greet'
CREATE OR REPLACE FUNCTION public.greet(name text, greeting text DEFAULT 'hello'::text, shout boolean DEFAULT false)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ SELECT CASE WHEN shout THEN upper(greeting || ', ' || name) ELSE greeting || ', ' || name END $function$
```

Both of those are psql reading the catalogs for you. The same two answers are available to any client as functions, which is what a tool or a migration script would use:

```console runnable
$ psql -tAc "SELECT pg_get_function_arguments('greet'::regproc)"
name text, greeting text DEFAULT 'hello'::text, shout boolean DEFAULT false
```

```console runnable
$ psql -tAc "SELECT pg_get_function_identity_arguments('greet'::regproc)"
name text, greeting text, shout boolean
```

The difference between those two matters. The first is the signature for a human, defaults included; the second is the **identity**, the same parameters with the defaults stripped off, which is what `DROP FUNCTION` and `ALTER FUNCTION` want in order to say which overload you mean. The names in it are decoration there as well, since an overload is identified by its types.

## Overloads, and the one that is not there

Several functions can share a name as long as their argument types differ. `round` is three functions:

```console runnable
$ psql -c '\df round'
                         List of functions
   Schema   | Name  | Result data type | Argument data types | Type 
------------+-------+------------------+---------------------+------
 pg_catalog | round | double precision | double precision    | func
 pg_catalog | round | numeric          | numeric             | func
 pg_catalog | round | numeric          | numeric, integer    | func
(3 rows)
```

Which one a call gets depends on the type of the argument, and the two one-argument versions do not agree about the answer:

```console runnable
$ psql -c 'SELECT round(4.5), round(4.5::float8)'
 round | round 
-------+-------
     5 |     4
(1 row)
```

`4.5` is a decimal literal, so the `numeric` version ran and rounded half away from zero, to 5. Cast it to `double precision` and the floating-point version ran, which rounds half to even, giving 4. Neither is wrong; they are different functions, selected by a cast you could easily write without thinking about it.

The third row of that table is the one that catches people, because there is no two-argument version for floats at all:

```console runnable
$ psql -c 'SELECT round(4.5::float8, 1)'
ERROR:  function round(double precision, integer) does not exist
LINE 1: SELECT round(4.5::float8, 1)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The hint is right for once. Rounding a float to a number of places means going through `numeric`:

```console runnable
$ psql -tAc 'SELECT round((4.5::float8)::numeric, 1)'
4.5
```

Resolution also has to deal with the untyped literal. Two functions of the same name taking different types will both accept one, and the rules pick text:

```console runnable
$ psql -c "CREATE FUNCTION amb(x int) RETURNS text LANGUAGE sql AS 'SELECT ''from int'''"
CREATE FUNCTION
```

```console runnable
$ psql -c "CREATE FUNCTION amb(x text) RETURNS text LANGUAGE sql AS 'SELECT ''from text'''"
CREATE FUNCTION
```

```console runnable
$ psql -c "SELECT amb('1'), amb(1), amb('1'::text)"
    amb    |   amb    |    amb    
-----------+----------+-----------
 from text | from int | from text
(1 row)
```

Those function bodies are written in the older single-quoted form rather than with dollar signs, which is why every quote inside them is doubled. The first call passed an untyped literal and got the text version; the other two said which they wanted. When a call is genuinely ambiguous the server refuses it and says so, and the cure is the same: cast an argument until only one candidate remains. The whole algorithm is in [[type-conversion]].

## Variadic calls and aggregate calls

A variadic function takes any number of trailing arguments, and converts them for you. `concat` is the familiar one:

```console runnable
$ psql -c "SELECT concat('a', 1, true) AS c, concat_ws('-', 'a', 'b', 'c') AS cw"
  c  |  cw   
-----+-------
 a1t | a-b-c
(1 row)
```

Three arguments of three types, all turned into text. When the values are already in an array, `VARIADIC` passes the array as the list rather than as one argument:

```console runnable
$ psql -c "SELECT concat(VARIADIC ARRAY['a', 'b', 'c']) AS v"
  v  
-----
 abc
(1 row)
```

Aggregate calls look like function calls and have two pieces of syntax of their own. The first is `*`, which is not an argument at all but a way of saying there is nothing to aggregate except the rows themselves:

```console runnable
$ psql -c "SELECT count(*) AS star, count(1) AS one, count('x') AS text_ FROM (VALUES (1), (2), (3)) AS t(x)"
 star | one | text_ 
------+-----+-------
    3 |   3 |     3
(1 row)
```

All three count the rows, because `count(expr)` counts the rows where the expression is not null and a constant is never null. `count(*)` is the one to write: it says what you mean and gives the planner nothing to evaluate.

The second piece is an `ORDER BY` **inside** the parentheses, which orders the values being aggregated rather than the result:

```console runnable
$ psql -c "SELECT string_agg(x::text, ',' ORDER BY x DESC) AS agg FROM (VALUES (1), (2), (3)) AS t(x)"
  agg  
-------
 3,2,1
(1 row)
```

That is a call, not a clause of the `SELECT`, and the module on [[grouping-and-aggregates]] is where it belongs. It is mentioned here because it is syntax you cannot guess from the ordinary call shape.

## The space before the parenthesis

PostgreSQL treats the space between a function's name and its arguments as whitespace, like any other whitespace between tokens:

```console runnable
$ psql -c "SELECT length ('abc')"
 length 
--------
      3
(1 row)
```

MySQL does not. By default its parser requires the parenthesis to follow the name immediately, and reads a name followed by a space as something else entirely:

```console runnable
$ mysql learner -N -B -e "SELECT count (1)"
ERROR 1630 (42000) at line 1: FUNCTION learner.count does not exist. Check the 'Function Name Parsing and Resolution' section in the Reference Manual
```

```console runnable
$ mysql learner -N -B -e "SELECT count(1)"
1
```

The error even tells you which section of its manual to read, which is a nice touch for a message that will arrive after you have reformatted somebody's SQL. The behaviour is a mode, `IGNORE_SPACE`, and this server does not have it on:

```console runnable
$ mysql -N -B -e "SELECT @@sql_mode LIKE '%IGNORE_SPACE%'"
0
```

Neither of the other engines has named arguments. MySQL answers the arrow with a syntax error:

```console runnable
$ mysql learner -N -B -e "SELECT concat(x => 'a')"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '=> 'a')' at line 1
```

SQLite reports a missing function and a wrong argument count with its own two messages, and marks the place in the statement with a caret of its own:

```console runnable
$ sqlite3 ":memory:" "SELECT nosuchfn(1)"
Error: in prepare, no such function: nosuchfn
  SELECT nosuchfn(1)
         ^--- error here
```

```console runnable
$ sqlite3 ":memory:" "SELECT length('abc', 2)"
Error: in prepare, wrong number of arguments to function length()
  SELECT length('abc', 2)
         ^--- error here
```

SQLite's own functions are fixed in number of arguments, so "wrong number of arguments" is the whole of its resolution story. PostgreSQL has to choose between candidates, which is why its message names types and theirs does not.

```quiz
id: call-named-order
question: Which call is refused?
options:
  - text: "`greet(name => 'ada', 'hi')`"
    correct: true
    why: A positional argument cannot follow a named one, because there is no position left for it to mean.
  - text: "`greet('ada', shout => true)`"
    why: Positional first, then named, which is the mixture the grammar allows.
  - text: "`greet(name => 'ada', shout => true)`"
    why: All named, in any order, skipping the middle parameter because it has a default.
  - text: "`greet('ada')`"
    why: One positional argument and two defaults.
explain: Named arguments exist so that you can skip a defaulted parameter in the middle, and so that a call with three arguments can be read a year later. The one rule is that the positional ones come first.
```

```quiz
id: call-round-overload
question: "`round(4.5)` is 5 and `round(4.5::float8)` is 4. Why?"
options:
  - text: They are two different functions, chosen by the argument's type, and they round halves differently
    correct: true
    why: The numeric version rounds half away from zero; the double precision one rounds half to even.
  - text: The cast loses precision, so the value is no longer 4.5
    why: 4.5 is exactly representable in binary floating point; the difference is in the rounding rule, not the value.
  - text: "`round` always returns an even number for floats"
    why: It rounds half to even, which only affects values exactly halfway.
  - text: psql formatted the two columns differently
    why: Both are the values the server returned.
explain: An overloaded name means a cast can change which function runs. When a result has to match a specification exactly, say which type you are rounding and know which rule it uses.
```

```quiz
id: call-mysql-space
question: A formatter rewrites `count(1)` as `count (1)` in a file of SQL. Where does that break?
options:
  - text: In MySQL, where the parenthesis must follow the name unless IGNORE_SPACE is set
    correct: true
    why: MySQL reads the name followed by a space as a reference to a stored function, and reports that it does not exist.
  - text: In PostgreSQL, where whitespace inside a call is not allowed
    why: PostgreSQL treats it as ordinary whitespace between tokens.
  - text: Nowhere; the space is whitespace everywhere
    why: It is in PostgreSQL and SQLite, and is not in MySQL by default.
  - text: In SQLite, which reports a wrong argument count
    why: That message is about the number of arguments, not about spacing.
explain: It is a small thing that produces a confident, misleading error, namely a complaint that a function does not exist, about a function that obviously does.
```

```mistakes
- **Reading `function f(integer, text) does not exist` as a missing function.** The function exists; the call's types do not match any of its versions. Look at the types in the message before looking for the function.
- **Dropping an overloaded function without its types.** `DROP FUNCTION greet` is ambiguous as soon as there are two; the identity arguments from `pg_get_function_identity_arguments` are what to paste in.
- **Rounding a float to two places.** There is no `round(double precision, integer)`. Cast to `numeric` first, and decide on purpose which rounding rule you want.
- **Using `count(1)` to be fast.** It is not faster than `count(*)`, and it reads as though the 1 mattered. `count(*)` is the form that says what is meant.
- **Assuming named arguments travel.** The arrow is PostgreSQL's. In MySQL and SQLite the same call is a syntax error, so a query that uses it cannot be ported without rewriting every call.
```

## Practice

```task
id: call-four-ways
title: One function, four calls
goal: |
  Work in `/home/learner/lab/sql-syntax/calls`, in your `learner` database.

  Create a function called `measure` that returns text and takes three parameters, in this order: `n`, an integer with no default; `unit`, text with a default of `kg`; and `upper_case`, boolean with a default of `false`. It returns `n` and `unit` with a space between them, in capitals when `upper_case` is true and as written otherwise.

  Then call it four times and write the four answers to `calls.txt`, one per line, in this order:

  1. positionally, with all three arguments, asking for capitals;
  2. with only the first argument;
  3. by name, giving `n` and `upper_case` and leaving `unit` to its default;
  4. mixing the two, with `n` positional and `upper_case` named.

  Calls 3 and 4 must give the same answer, and the point of the task is that only one of the four ways can skip a parameter in the middle.
folder: /home/learner/lab/sql-syntax/calls
setup: |
  mkdir -p /home/learner/lab/sql-syntax/calls
  rm -f /home/learner/lab/sql-syntax/calls/calls.txt
  psql -q -c "DROP FUNCTION IF EXISTS measure(int, text, boolean)"
hints:
  - 'A default is written in the parameter list, as `unit text DEFAULT ''kg''`.'
  - 'Dollar quoting makes the body easier to write, and the backslashes in front of the dollars are the shell''s.'
  - 'The arrow is two characters, `=>`, and named arguments may be given in any order.'
checks:
  - name: The function takes the three parameters, with the two defaults
    run: psql -tAc "SELECT pg_get_function_arguments('measure'::regproc)" && psql -tAc "SELECT pg_get_function_identity_arguments('measure'::regproc)"
    expect: |
      n integer, unit text DEFAULT 'kg'::text, upper_case boolean DEFAULT false
      n integer, unit text, upper_case boolean
  - name: It can be called all four ways, and gives what it should
    run: psql -tAc "SELECT measure(5, 'kg', true), measure(5), measure(n => 5, upper_case => true), measure(5, upper_case => true)"
    expect: "5 KG|5 kg|5 KG|5 KG"
  - name: The four answers in the file are the four the function gives now
    run: cd /home/learner/lab/sql-syntax/calls && test -s calls.txt && test "$(cat calls.txt)" = "$(psql -tAc "SELECT measure(5, 'kg', true) UNION ALL SELECT measure(5) UNION ALL SELECT measure(n => 5, upper_case => true) UNION ALL SELECT measure(5, upper_case => true)")" && cat calls.txt
    expect: |
      5 KG
      5 kg
      5 KG
      5 KG
solution: |
  mkdir -p ~/lab/sql-syntax/calls
  cd ~/lab/sql-syntax/calls
  psql -c "CREATE FUNCTION measure(n int, unit text DEFAULT 'kg', upper_case boolean DEFAULT false) RETURNS text LANGUAGE sql IMMUTABLE AS \$\$ SELECT CASE WHEN upper_case THEN upper(n || ' ' || unit) ELSE n || ' ' || unit END \$\$"
  psql -c '\df measure'
  psql -tAc "SELECT measure(5, 'kg', true) UNION ALL SELECT measure(5) UNION ALL SELECT measure(n => 5, upper_case => true) UNION ALL SELECT measure(5, upper_case => true)" > calls.txt
  cat calls.txt
```

```task
id: call-which-round
title: Which round did you call
goal: |
  Work in `/home/learner/lab/sql-syntax/overloads`. Answer five questions about the name `round`, writing bare values with no headers:

  - `overloads.txt`: the identity arguments of every `round` the server has, one per line, in alphabetical order.
  - `numeric.txt`: the result of rounding the decimal literal four and a half.
  - `float.txt`: the result of rounding the same number as a double precision value.
  - `code.txt`: the five-character SQLSTATE of the error you get when you ask for that float to be rounded to one decimal place.
  - `fixed.txt`: the result of rounding that float to one decimal place correctly, by going through numeric.
folder: /home/learner/lab/sql-syntax/overloads
setup: |
  mkdir -p /home/learner/lab/sql-syntax/overloads
  rm -f /home/learner/lab/sql-syntax/overloads/*.txt
hints:
  - '`pg_proc` has one row per function, and `pg_get_function_identity_arguments(oid)` turns a row into the types.'
  - 'The two one-argument versions do not agree, and that is the point of the two files.'
  - 'Class 42 is the syntax and access rule class; the code for a call that matches no function is in it.'
checks:
  - name: The overloads are the ones this server has
    run: cd /home/learner/lab/sql-syntax/overloads && test -s overloads.txt && test "$(cat overloads.txt)" = "$(psql -tAc "SELECT pg_get_function_identity_arguments(oid) FROM pg_proc WHERE proname = 'round' ORDER BY 1")" && cat overloads.txt
    expect: |
      double precision
      numeric
      numeric, integer
  - name: The two one-argument calls disagree, as they should
    run: cd /home/learner/lab/sql-syntax/overloads && test "$(cat numeric.txt)" = "$(psql -tAc 'SELECT round(4.5)')" && test "$(cat float.txt)" = "$(psql -tAc 'SELECT round(4.5::float8)')" && cat numeric.txt float.txt
    expect: |
      5
      4
  - name: The code is the one the two-argument float call raises now
    run: cd /home/learner/lab/sql-syntax/overloads && test "$(cat code.txt)" = "$(psql -c '\set VERBOSITY verbose' -c 'SELECT round(4.5::float8, 1)' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p')" && cat code.txt
    expect: "42883"
  - name: The corrected call goes through numeric
    run: cd /home/learner/lab/sql-syntax/overloads && test "$(cat fixed.txt)" = "$(psql -tAc 'SELECT round((4.5::float8)::numeric, 1)')" && cat fixed.txt
    expect: "4.5"
solution: |
  mkdir -p ~/lab/sql-syntax/overloads
  cd ~/lab/sql-syntax/overloads
  psql -c '\df round'
  psql -tAc "SELECT pg_get_function_identity_arguments(oid) FROM pg_proc WHERE proname = 'round' ORDER BY 1" > overloads.txt
  psql -tAc 'SELECT round(4.5)' > numeric.txt
  psql -tAc 'SELECT round(4.5::float8)' > float.txt
  psql -c '\set VERBOSITY verbose' -c 'SELECT round(4.5::float8, 1)' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p' > code.txt
  psql -tAc 'SELECT round((4.5::float8)::numeric, 1)' > fixed.txt
  cat overloads.txt numeric.txt float.txt code.txt fixed.txt
```

```task
id: call-space-and-names
title: The space, and the arrow, in three engines
goal: |
  Work in `/home/learner/lab/sql-syntax/spacing`. Find out what each engine makes of a space before an opening parenthesis, and of a named argument, recording bare values:

  - `pg-space.txt`: what PostgreSQL answers for the length of `abc` asked with a space between the name and the parenthesis.
  - `mysql-space.txt`: the error number MySQL gives for a counting call written with that same space, in your `learner` database.
  - `mysql-named.txt`: the error number MySQL gives for a call written with a named argument.
  - `sqlite-status.txt`: the exit status the sqlite3 shell leaves behind when a function is given one argument too many.
folder: /home/learner/lab/sql-syntax/spacing
setup: |
  mkdir -p /home/learner/lab/sql-syntax/spacing
  rm -f /home/learner/lab/sql-syntax/spacing/*.txt
hints:
  - 'MySQL error lines begin with the word ERROR and the number, so `sed` can cut the number out of the message.'
  - 'MySQL needs a database named on the command line for the spacing error to be the one it reports.'
  - 'The exit status of the last command is in the shell variable `$?`, and a shell can be asked for it right after a command that failed.'
checks:
  - name: PostgreSQL does not mind the space
    run: cd /home/learner/lab/sql-syntax/spacing && test "$(cat pg-space.txt)" = "$(psql -tAc "SELECT length ('abc')")" && cat pg-space.txt
    expect: "3"
  - name: The MySQL numbers are the ones it gives now
    run: cd /home/learner/lab/sql-syntax/spacing && test "$(cat mysql-space.txt)" = "$(mysql learner -N -B -e 'SELECT count (1)' 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p')" && test "$(cat mysql-named.txt)" = "$(mysql learner -N -B -e "SELECT concat(x => 'a')" 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p')" && cat mysql-space.txt mysql-named.txt
    expect: |
      1630
      1064
  - name: SQLite failed, and said so in its exit status
    run: cd /home/learner/lab/sql-syntax/spacing && test -s sqlite-status.txt && test "$(cat sqlite-status.txt)" = "$(sqlite3 ":memory:" "SELECT length('abc', 2)" >/dev/null 2>&1; echo $?)" && cat sqlite-status.txt
    expect: "1"
solution: |
  mkdir -p ~/lab/sql-syntax/spacing
  cd ~/lab/sql-syntax/spacing
  psql -tAc "SELECT length ('abc')" > pg-space.txt
  mysql learner -N -B -e 'SELECT count (1)' 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p' > mysql-space.txt
  mysql learner -N -B -e "SELECT concat(x => 'a')" 2>&1 | sed -n 's/^ERROR \([0-9][0-9]*\).*/\1/p' > mysql-named.txt
  sqlite3 ":memory:" "SELECT length('abc', 2)" > /dev/null 2>&1; echo $? > sqlite-status.txt
  cat pg-space.txt mysql-space.txt mysql-named.txt sqlite-status.txt
```
