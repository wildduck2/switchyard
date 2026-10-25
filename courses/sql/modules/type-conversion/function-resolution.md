---
id: function-resolution
title: "Function resolution"
summary: "How a call finds its function among the overloads: the candidates that a name, an argument count and the search path allow, the exact match and the cast in disguise, the best-match steps the operators already use, a literal that two overloads both want, the schema order that decides between identical signatures and does not decide between different ones, defaults that make two functions one, a variadic function giving way to a specific one, and the two errors with their unhelpful hint."
minutes: 30
objectives:
  - List the candidates for a call from its name, its argument count and the search path
  - Predict the overload chosen for a call with no exact match, using the same best-match steps as operators
  - Explain why an untyped literal makes some overloaded calls ambiguous and others go to the text version
  - Predict which of two functions in different schemas a call reaches, with identical and with different argument types
  - Explain the ambiguity two functions with defaults can create, and settle it without a cast
  - Predict when a variadic function gives way to a specific one
  - Compare function lookup in SQLite and MySQL
sources:
  - title: "PostgreSQL function type resolution"
    url: https://www.postgresql.org/docs/18/typeconv-func.html
  - title: "PostgreSQL CREATE FUNCTION"
    url: https://www.postgresql.org/docs/18/sql-createfunction.html
  - title: "PostgreSQL the schema search path"
    url: https://www.postgresql.org/docs/18/ddl-schemas.html#DDL-SCHEMAS-PATH
resources:
  - title: "PostgreSQL function overloading"
    url: https://www.postgresql.org/docs/18/xfunc-overload.html
    kind: reference
    note: "What may and may not share a name, and the clash between defaults and overloads."
  - title: "MySQL ROUND and its two kinds of argument"
    url: https://dev.mysql.com/doc/refman/8.4/en/mathematical-functions.html#function_round
    kind: reference
    note: "One function per name, with rules that change with the argument: exact values round half away from zero, approximate ones to even."
  - title: "SQLite core functions"
    url: https://www.sqlite.org/lang_corefunc.html
    kind: reference
    note: "Functions that take any storage class, and max and min, which are a scalar or an aggregate by their argument count."
---

[[sql-syntax]] called overloaded functions and saw `round(4.5)` and `round(4.5::float8)` give different answers, and an untyped literal go to the text version of a function. The rules behind those calls are almost the operator rules from the last lesson, with three additions that only functions have: the search path decides between functions in different schemas, parameters with defaults let a call match with fewer arguments, and a variadic parameter lets it match with more.

## The candidates

The first cut is by name and by number of arguments:

```console runnable
$ psql -c "\df substr"
                              List of functions
   Schema   |  Name  | Result data type |   Argument data types   | Type 
------------+--------+------------------+-------------------------+------
 pg_catalog | substr | bytea            | bytea, integer          | func
 pg_catalog | substr | bytea            | bytea, integer, integer | func
 pg_catalog | substr | text             | text, integer           | func
 pg_catalog | substr | text             | text, integer, integer  | func
(4 rows)

```

A call with two arguments has two candidates, one for text and one for `bytea`. What the call passes decides between them:

```console runnable
$ psql -tAc "SELECT substr('12345', 3), substr(varchar '12345', 3), pg_typeof(substr('12345', 3))"
345|345|text

$ psql -tAc "SELECT substr(12345, 3)"
ERROR:  function substr(integer, integer) does not exist
LINE 1: SELECT substr(12345, 3)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The untyped literal could become either `text` or `bytea`. `text` is in the string category and `bytea` is not, and the best-match step for unknown arguments picks the string category whenever a candidate offers it, exactly as `||` did for two literals. A `varchar` reaches `substr(text, integer)` through its binary cast to `text`, and cannot reach `bytea` at all. An integer reaches neither, since nothing converts implicitly to text, and the call has no candidates left after the first cut.

## Step one, and the steps after it

An exact match ends the search, as it does for operators. Then comes the step operators do not have, the cast in disguise from this module's first lesson: a one-argument call named after a type becomes a cast when the argument is an untyped literal, converts without a function, or converts through text. Only after that do the best-match steps run, and they are the operator steps, word for word:

```console runnable
$ psql -c "\df sqrt"
                          List of functions
   Schema   | Name | Result data type | Argument data types | Type 
------------+------+------------------+---------------------+------
 pg_catalog | sqrt | double precision | double precision    | func
 pg_catalog | sqrt | numeric          | numeric             | func
(2 rows)

$ psql -tAc "SELECT sqrt(16), pg_typeof(sqrt(16)), sqrt(16.0), pg_typeof(sqrt(16.0)), round(4, 4), pg_typeof(round(4, 4))"
4|double precision|4.000000000000000|numeric|4.0000|numeric
```

`sqrt(16)` needs a conversion either way, and the preferred type wins, so it is `double precision`. `sqrt(16.0)` is an exact match for the `numeric` version. `round(4, 4)` has a single candidate with two arguments, `round(numeric, integer)`, and the integer is converted to `numeric` to reach it.

## Two overloads that both want a literal

An untyped literal is welcome everywhere at the first cut, so overloads in different categories leave the parser nothing to choose by:

```console runnable
$ psql -c "CREATE FUNCTION when_is(x integer) RETURNS text LANGUAGE sql RETURN 'integer'" -c "CREATE FUNCTION when_is(x date) RETURNS text LANGUAGE sql RETURN 'date'"
CREATE FUNCTION
CREATE FUNCTION

$ psql -tAc "SELECT when_is(7), when_is(date '2026-10-25'), when_is('7'::int)"
integer|date|integer

$ psql -tAc "SELECT when_is('7')"
ERROR:  function when_is(unknown) is not unique
LINE 1: SELECT when_is('7')
               ^
HINT:  Could not choose a best candidate function. You might need to add explicit type casts.
```

One candidate is numeric and the other is a date, neither is a string type, and with no other argument there is no known type to copy. The call fails as not unique, and the hint is right: a cast on the literal settles it. A third overload changes the picture:

```console runnable
$ psql -c "CREATE FUNCTION when_is(x text) RETURNS text LANGUAGE sql RETURN 'text'"
CREATE FUNCTION

$ psql -tAc "SELECT when_is('7'), when_is('2026-10-25')"
text|text
```

Now there is a string candidate, and every untyped literal goes to it, including the one that looks like a date. Had `when_is(integer)` been alone, `when_is('7')` would have reached it; adding an overload for text moves such a call to the new function, without an error anywhere. The first cut also explains this one:

```console runnable
$ psql -tAc "SELECT when_is(7.5)"
ERROR:  function when_is(numeric) does not exist
LINE 1: SELECT when_is(7.5)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

A `numeric` converts to an `integer` only on assignment, and function resolution counts implicit casts alone, so none of the three candidates accepts it.

## The search path

Functions with the same name can live in several schemas, and the search path decides which are visible. What it decides depends on whether the signatures are the same:

```console runnable
$ psql -q -c "CREATE SCHEMA early" -c "CREATE SCHEMA late" -c "CREATE FUNCTION early.pick(x numeric) RETURNS text LANGUAGE sql RETURN 'early, numeric'" -c "CREATE FUNCTION late.pick(x integer) RETURNS text LANGUAGE sql RETURN 'late, integer'" -c "CREATE FUNCTION early.same(x integer) RETURNS text LANGUAGE sql RETURN 'early'" -c "CREATE FUNCTION late.same(x integer) RETURNS text LANGUAGE sql RETURN 'late'"

$ psql -q -tA -c "SET search_path = early, late" -c "SELECT pick(1), pick(1.5), same(1)"
late, integer|early, numeric|early

$ psql -q -tA -c "SET search_path = late, early" -c "SELECT pick(1), pick(1.5), same(1)"
late, integer|early, numeric|late
```

`same` has the same argument types in both schemas, so only the one that comes first in the path is a candidate, and swapping the path swaps the answer. `pick` has different argument types, and then the path does not rank them: both are candidates on equal terms, and the exact match wins wherever it lives. `pick(1)` reached `late.pick` with `early` first in the path, because `late.pick` takes an integer and `early.pick` would have needed a conversion.

The system schema `pg_catalog` is searched before everything in the path unless the path names it somewhere else:

```console runnable
$ psql -c "CREATE FUNCTION public.upper(x text) RETURNS text LANGUAGE sql RETURN 'mine'"
CREATE FUNCTION

$ psql -tAc "SELECT upper('abc'), public.upper('abc')"
ABC|mine

$ psql -q -tA -c "SET search_path = public, pg_catalog" -c "SELECT upper('abc')"
mine

$ psql -c "DROP FUNCTION public.upper(text)"
DROP FUNCTION
```

Same signature, so the earlier schema wins, and `pg_catalog` is earlier until the path says otherwise. The two rules together are why the documentation warns about schemas that other users can create objects in: a function there with a better-matching argument type takes over a call even from a schema further down the path, and a call that relies on a conversion is the call it can take over. [[databases-and-tablespaces]] sets the path for a role and a database, and [[roles-and-security]] has the defences.

## Defaults, and the variadic last resort

A parameter with a default can be left out, so a function with defaults is a candidate for several argument counts. Two of them can become the same candidate:

```console runnable
$ psql -c "CREATE FUNCTION dflt(a integer, b integer DEFAULT 0) RETURNS text LANGUAGE sql RETURN 'with b'" -c "CREATE FUNCTION dflt(a integer, c text DEFAULT 'x') RETURNS text LANGUAGE sql RETURN 'with c'"
CREATE FUNCTION
CREATE FUNCTION

$ psql -tAc "SELECT dflt(1, 2), dflt(1, 'y'), dflt(1, c => 'y')"
with b|with c|with c

$ psql -tAc "SELECT dflt(1)"
ERROR:  function dflt(integer) is not unique
LINE 1: SELECT dflt(1)
               ^
HINT:  Could not choose a best candidate function. You might need to add explicit type casts.
```

With two arguments the second one tells the functions apart, a literal by going to the string type. With one, both functions take exactly one integer and fill in the rest themselves, and no cast can separate them: the hint is wrong this time. The fixes are to pass the second argument, to name it, or to drop one default.

A variadic parameter takes any number of trailing arguments as an array. A function declared with one matches many calls, and gives way to any function that matches more specifically:

```console runnable
$ psql -c "CREATE FUNCTION vf(VARIADIC numeric[]) RETURNS integer LANGUAGE sql RETURN 1"
CREATE FUNCTION

$ psql -tAc "SELECT vf(0), vf(0.0), vf(1, 2.5, 3), vf(VARIADIC ARRAY[0.0])"
1|1|1|1

$ psql -c "CREATE FUNCTION vf(numeric) RETURNS integer LANGUAGE sql RETURN 2" -c "CREATE FUNCTION vf(integer) RETURNS integer LANGUAGE sql RETURN 3"
CREATE FUNCTION
CREATE FUNCTION

$ psql -tAc "SELECT vf(0), vf(0.0), vf(1, 2.5, 3), vf(VARIADIC ARRAY[0.0])"
3|2|1|1
```

For a call without the `VARIADIC` keyword, the variadic function is treated as if its array were spelled out as one argument per value. `vf(0)` then finds an exact match in `vf(integer)`. `vf(0.0)` looks the same to `vf(numeric)` and to the expanded variadic function, and the rule for that tie is that the one without the variadic parameter wins. Only the calls with three arguments, or with the keyword, still reach the first function. Within one schema, a call written with `VARIADIC` and an array of exactly the declared type is the only one sure to keep reaching it.

## The two errors

The SQLSTATEs are the operator ones, `42883` for does not exist and `42725` for not unique, and the fixes follow the same split: a missing function needs an argument of a type it takes, and an ambiguous one needs a literal given a type. The hint is printed for both and is right more often than not, except in the case of defaults, where no cast helps.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT max(1, 2), max(3), substr(12345, 3), length(12345), round(2.5), round(-2.5);"
2|3|345|5|3.0|-3.0
```

SQLite has one function per name, and almost every one takes a value of any storage class and converts it as it needs. A number is used as its text by `substr` and `length`. Overloading by type does not exist, but overloading by argument count does: `max` with two arguments is the larger of them, and with one it is the aggregate over the rows, here a single row. `round` returns a floating point value and rounds a half away from zero.

```console runnable
$ mysql learner -N -B -e "SELECT SUBSTR(12345, 3), LENGTH(12345), ROUND(4.5), ROUND(4.5e0), ROUND(-2.5)"
345	5	5	4	-3
```

MySQL also has one built-in function per name, converts arguments to what the function needs, and does not allow two stored functions of the same name in one schema. Its functions change their behaviour by the kind of argument instead: `ROUND` of the exact value `4.5` rounds half away from zero, and of the approximate value `4.5e0` rounds to even, which is the `numeric` and `double precision` split PostgreSQL makes with two overloads.

```quiz
id: func-string-candidate
question: substr('12345', 3) has two candidates, substr(text, integer) and substr(bytea, integer). Why is the text one chosen?
options:
  - text: For an unknown argument the string category is chosen whenever a candidate offers it, and bytea is not a string type
    correct: true
  - text is listed first in the catalog
  - bytea cannot hold digits
  - The literal is read as both and the shorter result is returned
explain: The same step that makes two literals concatenate as text. A varchar reaches the text version through its binary cast; an integer reaches neither.
```

```quiz
id: func-path-exact
question: With search_path = early, late, early.pick(numeric) and late.pick(integer) both exist. Which one does pick(1) call?
options:
  - text: late.pick, because functions with different argument types compete on equal terms and the exact match wins
    correct: true
  - early.pick, because early comes first in the path
  - Neither; the call is not unique
  - early.pick, because numeric is the wider type
explain: The path only decides between functions with identical argument types. That is why a function in a schema other users can write to can take over a call that relies on a conversion.
```

```quiz
id: func-defaults
question: dflt(a integer, b integer DEFAULT 0) and dflt(a integer, c text DEFAULT 'x') both exist. How do you call one of them with a single integer?
options:
  - text: Name the parameter or pass it, as in dflt(1, c => 'y'), because both functions match dflt(1) identically
    correct: true
  - Write dflt(1::integer)
  - Write dflt('1')
  - Set the search path so that one comes first
explain: Both take one integer and fill in the rest, so no cast separates them. The hint about explicit casts is wrong here.
```

```quiz
id: func-assignment-only
question: when_is(integer) exists, yet when_is(7.5) fails with function when_is(numeric) does not exist. Why?
options:
  - text: numeric to integer is an assignment cast, and function resolution uses implicit casts only
    correct: true
  - 7.5 is not a number
  - The function must be called with a quoted literal
  - Functions never convert their arguments
explain: An integer would go to a numeric function, because that cast is implicit. Going the other way needs a written cast or round().
```

```quiz
id: func-variadic-yields
question: vf(VARIADIC numeric[]) and vf(numeric) both exist. Which does vf(0.0) call?
options:
  - text: vf(numeric), because when an expanded variadic function ties with an ordinary one, the ordinary one wins
    correct: true
  - The variadic one, because it was created first
  - Neither; the call is not unique
  - The variadic one, because it accepts more calls
explain: Written as vf(VARIADIC ARRAY[0.0]) the call reaches the variadic function whatever else is created in its schema.
```

```mistakes
- **Passing a number to a text function.** substr(12345, 3) finds no function; cast the number to text.
- **Adding a text overload next to typed ones.** Every untyped literal starts going to it, a date-shaped one included.
- **Relying on the search path to rank different signatures.** It ranks identical ones only; an exact match in a later schema wins.
- **Giving two overloads defaults that make them identical.** The short call is not unique, and no cast fixes it; name the argument.
- **Expecting an assignment cast in a call.** A numeric does not reach an integer parameter; resolution uses implicit casts only.
- **Trusting a variadic function to keep its calls.** A specific function added later takes them, unless they are written with VARIADIC.
- **Shadowing a built-in by creating it in public.** pg_catalog comes first unless the path names it later, and changing that changes every call.
```

## Practice

```task
id: func-overloads
title: Which overload
goal: |
  The button below empties the working folder, drops the functions `vsum(numeric[])` and `vsum(integer)` if they are there, and creates `vsum(VARIADIC numeric[])`, which returns `variadic`, and `vsum(integer)`, which returns `integer`.

  Write four files, as bare lines with no headers:

  - `substr.txt`: one line, pipe separated, `substr('12345', 3)`, `substr(varchar '12345', 3)`, the count of lines saying the function `substr(integer, integer)` does not exist, from `substr(12345, 3)`, and `substr(12345::text, 3)`.
  - `types.txt`: one line, pipe separated, the types of `sqrt(16)`, `sqrt(16.0)`, `round(4, 4)` and `abs((-2)::smallint)`.
  - `values.txt`: one line, pipe separated, `round(4, 4)` and `sqrt(16)`.
  - `variadic.txt`: one line, pipe separated, `vsum(5)`, `vsum(5.0)` and `vsum(5, 6)`.
folder: /home/learner/lab/type-conversion/func-overloads
setup: |
  mkdir -p /home/learner/lab/type-conversion/func-overloads
  rm -f /home/learner/lab/type-conversion/func-overloads/*.txt
  psql -q -c "DROP FUNCTION IF EXISTS vsum(numeric[])" \
    -c "DROP FUNCTION IF EXISTS vsum(integer)" \
    -c "CREATE FUNCTION vsum(VARIADIC numeric[]) RETURNS text LANGUAGE sql RETURN 'variadic'" \
    -c "CREATE FUNCTION vsum(integer) RETURNS text LANGUAGE sql RETURN 'integer'"
hints:
  - 'For an unknown argument the string category is chosen whenever a candidate offers one.'
  - 'When every candidate needs a conversion, the one taking the preferred type wins; an exact match beats both.'
  - 'A variadic function is expanded to one argument per value, and an ordinary function wins a tie with it.'
checks:
  - name: The text version, and none for an integer
    run: cd /home/learner/lab/type-conversion/func-overloads && test -s substr.txt && cat substr.txt
    expect: "345|345|1|345"
  - name: Preferred, exact, the only one, exact
    run: cd /home/learner/lab/type-conversion/func-overloads && test -s types.txt && cat types.txt
    expect: "double precision|numeric|numeric|smallint"
  - name: Converted to reach the candidate
    run: cd /home/learner/lab/type-conversion/func-overloads && test -s values.txt && cat values.txt
    expect: "4.0000|4"
  - name: Exact, then variadic twice
    run: cd /home/learner/lab/type-conversion/func-overloads && test -s variadic.txt && cat variadic.txt
    expect: "integer|variadic|variadic"
solution: |
  cd ~/lab/type-conversion/func-overloads
  a=$(psql -tAc "SELECT substr('12345', 3), substr(varchar '12345', 3)")
  b=$(psql -tAc "SELECT substr(12345, 3)" 2>&1 | grep -c 'function substr(integer, integer) does not exist')
  c=$(psql -tAc "SELECT substr(12345::text, 3)")
  echo "$a|$b|$c" > substr.txt
  psql -tAc "SELECT pg_typeof(sqrt(16)), pg_typeof(sqrt(16.0)), pg_typeof(round(4, 4)), pg_typeof(abs((-2)::smallint))" > types.txt
  psql -tAc "SELECT round(4, 4), sqrt(16)" > values.txt
  psql -tAc "SELECT vsum(5), vsum(5.0), vsum(5, 6)" > variadic.txt
  cat substr.txt types.txt values.txt variadic.txt
```

```task
id: func-search-path
title: The path decides, sometimes
goal: |
  The button below empties the working folder, drops the schemas `early` and `late` if they are there, and creates them again with four functions: `early.pick(numeric)` returning `early, numeric`, `late.pick(integer)` returning `late, integer`, and `early.same(integer)` and `late.same(integer)` returning their schema's name. It also creates `public.upper(text)`, which returns `mine`.

  Write four files, as bare lines with no headers:

  - `pick.txt`: one line, pipe separated, `pick(1)` and `pick(1.5)` with the search path set to `early, late`.
  - `same.txt`: one line, pipe separated, `same(1)` with the path `early, late`, and then with `late, early`.
  - `upper.txt`: one line, pipe separated, `upper('abc')` with the default path, and then with the path `public, pg_catalog`.
  - `qualified.txt`: one line, pipe separated, `late.same(1)` with the path `early, late`, and `pg_catalog.upper('abc')` with the path `public, pg_catalog`.
folder: /home/learner/lab/type-conversion/func-path
setup: |
  mkdir -p /home/learner/lab/type-conversion/func-path
  rm -f /home/learner/lab/type-conversion/func-path/*.txt
  psql -q -c "DROP SCHEMA IF EXISTS early CASCADE" \
    -c "DROP SCHEMA IF EXISTS late CASCADE" \
    -c "DROP FUNCTION IF EXISTS public.upper(text)" \
    -c "CREATE SCHEMA early" -c "CREATE SCHEMA late" \
    -c "CREATE FUNCTION early.pick(x numeric) RETURNS text LANGUAGE sql RETURN 'early, numeric'" \
    -c "CREATE FUNCTION late.pick(x integer) RETURNS text LANGUAGE sql RETURN 'late, integer'" \
    -c "CREATE FUNCTION early.same(x integer) RETURNS text LANGUAGE sql RETURN 'early'" \
    -c "CREATE FUNCTION late.same(x integer) RETURNS text LANGUAGE sql RETURN 'late'" \
    -c "CREATE FUNCTION public.upper(x text) RETURNS text LANGUAGE sql RETURN 'mine'"
hints:
  - 'A SET lasts for the session, and each -c of one psql runs in the same session: psql -q -tA -c "SET search_path = early, late" -c "SELECT ...".'
  - 'The path decides only between functions with identical argument types.'
  - 'pg_catalog is searched first unless the path names it somewhere else.'
checks:
  - name: The exact match, wherever it lives
    run: cd /home/learner/lab/type-conversion/func-path && test -s pick.txt && cat pick.txt
    expect: "late, integer|early, numeric"
  - name: Identical signatures follow the path
    run: cd /home/learner/lab/type-conversion/func-path && test -s same.txt && cat same.txt
    expect: "early|late"
  - name: pg_catalog first, until it is not
    run: cd /home/learner/lab/type-conversion/func-path && test -s upper.txt && cat upper.txt
    expect: "ABC|mine"
  - name: A schema name decides by itself
    run: cd /home/learner/lab/type-conversion/func-path && test -s qualified.txt && cat qualified.txt
    expect: "late|ABC"
solution: |
  cd ~/lab/type-conversion/func-path
  psql -q -tA -c "SET search_path = early, late" -c "SELECT pick(1), pick(1.5)" > pick.txt
  a=$(psql -q -tA -c "SET search_path = early, late" -c "SELECT same(1)")
  b=$(psql -q -tA -c "SET search_path = late, early" -c "SELECT same(1)")
  echo "$a|$b" > same.txt
  c=$(psql -tAc "SELECT upper('abc')")
  d=$(psql -q -tA -c "SET search_path = public, pg_catalog" -c "SELECT upper('abc')")
  echo "$c|$d" > upper.txt
  e=$(psql -q -tA -c "SET search_path = early, late" -c "SELECT late.same(1)")
  f=$(psql -q -tA -c "SET search_path = public, pg_catalog" -c "SELECT pg_catalog.upper('abc')")
  echo "$e|$f" > qualified.txt
  cat pick.txt same.txt upper.txt qualified.txt
```

```task
id: func-ambiguity
title: Ambiguous on purpose
goal: |
  The button below empties the working folder, drops every function called `when_is` or `dflt`, and creates `when_is(x integer)` and `when_is(x date)`, returning `integer` and `date`, and `dflt(a integer, b integer DEFAULT 0)` and `dflt(a integer, c text DEFAULT 'x')`, returning `with b` and `with c`.

  Write three files, then create a third `when_is(x text)` that returns `text`, and write the fourth. All are bare lines with no headers:

  - `unknown.txt`: one line, pipe separated, the count of lines saying the function is not unique, from `when_is('7')`, then `when_is('7'::int)` and `when_is('2026-01-31'::date)`.
  - `missing.txt`: one line, the count of lines saying the function does not exist, from `when_is(7.5)`.
  - `defaults.txt`: one line, pipe separated, the count of lines saying the function is not unique, from `dflt(1)`, then `dflt(1, 2)` and `dflt(1, c => 'y')`.
  - `text.txt`: after creating the text version, one line, pipe separated, `when_is('7')` and `when_is('2026-01-31')`.
folder: /home/learner/lab/type-conversion/func-ambiguity
setup: |
  mkdir -p /home/learner/lab/type-conversion/func-ambiguity
  rm -f /home/learner/lab/type-conversion/func-ambiguity/*.txt
  psql -q -c "DROP FUNCTION IF EXISTS when_is(integer)" -c "DROP FUNCTION IF EXISTS when_is(date)" \
    -c "DROP FUNCTION IF EXISTS when_is(text)" \
    -c "DROP FUNCTION IF EXISTS dflt(integer, integer)" -c "DROP FUNCTION IF EXISTS dflt(integer, text)" \
    -c "CREATE FUNCTION when_is(x integer) RETURNS text LANGUAGE sql RETURN 'integer'" \
    -c "CREATE FUNCTION when_is(x date) RETURNS text LANGUAGE sql RETURN 'date'" \
    -c "CREATE FUNCTION dflt(a integer, b integer DEFAULT 0) RETURNS text LANGUAGE sql RETURN 'with b'" \
    -c "CREATE FUNCTION dflt(a integer, c text DEFAULT 'x') RETURNS text LANGUAGE sql RETURN 'with c'"
hints:
  - 'An integer and a date are in different categories, and neither is a string type, so a bare literal cannot choose.'
  - 'Function resolution counts implicit casts only; numeric to integer is an assignment cast.'
  - 'Named notation, as in c => ''y'', only matches functions that have a parameter of that name.'
checks:
  - name: The text version exists
    run: psql -tAc "SELECT count(*) FROM pg_proc WHERE proname = 'when_is'"
    expect: "3"
  - name: Two categories, no string
    run: cd /home/learner/lab/type-conversion/func-ambiguity && test -s unknown.txt && cat unknown.txt
    expect: "1|integer|date"
  - name: No implicit way down
    run: cd /home/learner/lab/type-conversion/func-ambiguity && test -s missing.txt && cat missing.txt
    expect: "1"
  - name: Defaults make two functions one
    run: cd /home/learner/lab/type-conversion/func-ambiguity && test -s defaults.txt && cat defaults.txt
    expect: "1|with b|with c"
  - name: Every literal goes to text
    run: cd /home/learner/lab/type-conversion/func-ambiguity && test -s text.txt && cat text.txt
    expect: "text|text"
solution: |
  cd ~/lab/type-conversion/func-ambiguity
  a=$(psql -tAc "SELECT when_is('7')" 2>&1 | grep -c 'is not unique')
  b=$(psql -tAc "SELECT when_is('7'::int), when_is('2026-01-31'::date)")
  echo "$a|$b" > unknown.txt
  psql -tAc "SELECT when_is(7.5)" 2>&1 | grep -c 'does not exist' > missing.txt
  c=$(psql -tAc "SELECT dflt(1)" 2>&1 | grep -c 'is not unique')
  d=$(psql -tAc "SELECT dflt(1, 2), dflt(1, c => 'y')")
  echo "$c|$d" > defaults.txt
  psql -c "CREATE FUNCTION when_is(x text) RETURNS text LANGUAGE sql RETURN 'text'"
  psql -tAc "SELECT when_is('7'), when_is('2026-01-31')" > text.txt
  cat unknown.txt missing.txt defaults.txt text.txt
```
