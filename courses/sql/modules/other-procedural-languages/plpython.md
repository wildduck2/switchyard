---
id: plpython
title: PL/Python
summary: Writing functions, set returning functions, triggers and procedures in Python inside the server, with the type map, the plpy module, SD and GD, subtransactions and the errors a Python body produces.
minutes: 55
objectives:
  - Install the language and read the one catalogue row and the three C functions behind it
  - Know which Python the server embeds and that it is the one on the machine
  - Map every argument type to the Python type it arrives as, including arrays, composites and null
  - Return one row, many rows and no rows, in each of the shapes the server accepts
  - Run SQL from a body with plpy, prepare a plan and cache it in SD across calls
  - Raise, catch and roll back, and read the traceback a Python error produces
  - Write a trigger function in Python and use TD to modify or skip a row
---

The lesson before this one was about the flag that decides who may write a function in a language, and Python was the one entry in that list with nothing on either side of it. There is no trusted Python and there never was, so `plpython3u` is installed by a superuser, every function in it runs as the operating system account the server runs as, and anybody who can write one can read any file the server can read. That is the whole of the security story and the lesson before this one told it.

This lesson is about the language itself. Python is the procedural language people reach for when the job is not SQL shaped, which usually means a library: parsing something, talking to a format, doing arithmetic that would be painful in SQL. What makes it worth a lesson of its own is that the bridge between the two worlds is wide and has a lot of detail in it. Every argument has to arrive as some Python object, every return value has to turn back into something the server can store, and there is a module called `plpy` inside every body that is the only way back into the database. This lesson reads all of that out of real output.

The lab is the course database with one small table of three rows, a log table, a composite type, and every function body written into a file first so it can be read before it is created. There is also the course MySQL and a SQLite file at the end, which this time do not have the same answer as each other, because MySQL has no second language at all and SQLite is a library that the application extends in its own process.

## The language the extension installed

The reset script installed the extension, so the catalogue has a fifth row.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanispl, lanpltrusted, lanplcallfoid::regproc::text as handler, pg_get_userbyid(lanowner) as owner from pg_language where lanname = 'plpython3u'"
plpython3u|t|f|plpython3_call_handler|learner
```

The five columns say most of what the lesson before this one spent twenty sections on. The name ends in a letter that is a convention rather than anything the server enforces. The procedural flag is true, so this is a language whose bodies are handed to a handler. The trusted flag is false, which is why a superuser installed it. The handler is a C function named after the language. The owner is the account that ran the install, which here is the learner account because it is a superuser.

The three functions behind it are the usual three, and they are the same three every procedural language has.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, probin from pg_proc where proname like 'plpython3%' order by proname"
plpython3_call_handler|$libdir/plpython3
plpython3_inline_handler|$libdir/plpython3
plpython3_validator|$libdir/plpython3
```

All three live in the same shared library, which is one file on disk, and the server loads it into the backend process the first time a Python function is called in a session. The call handler runs a function body, the inline handler runs a `DO` block, and the validator checks a body when the function is created. The last of those three is the one that produces most of the error messages later in this lesson.

## Which Python

A body is not run by the `python3` program. There is no second process. The library has a Python interpreter linked into it, and asking the interpreter about itself is the shortest way to find out which one.

```console runnable
$ cat version.sql
create function py_version() returns text language plpython3u as $x$
  import sys
  return "%d.%d" % (sys.version_info[0], sys.version_info[1])
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat version.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select py_version() as embedded_in_the_server, current_setting('server_version_num')::int >= 180000 as pg_18_or_later"
3.14|t
```

```console runnable
$ python3 -c "import sys; print('%d.%d' % (sys.version_info[0], sys.version_info[1]))"
3.14
```

The version the server has embedded and the version the `python3` program on the machine reports are the same, because the extension was built against the system Python and loads the same shared library the program does. That is the normal arrangement and it is worth checking once on any machine, because it decides which standard library a body may import and which third party packages are visible. A package installed for the system Python is importable from a function body for exactly the same reason.

## The simplest function

A body is a Python function body with no `def` line. The server writes the `def` line for you, with the SQL arguments as its parameters, and then calls it.

```console runnable
$ cat scalar.sql
create function py_add(a int, b int) returns int language plpython3u as $x$
  return a + b
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat scalar.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select py_add(2, 3) as two_plus_three, py_add(-1, 1) as minus_one_plus_one"
5|0
```

Two arguments arrive as `a` and `b`, named after the SQL parameters, and a `return` statement ends the call. That is the whole of the calling convention for a scalar function.

What the server stored is the body exactly as it was typed, with no `def` line added and nothing normalised.

```console runnable
$ psql -w -d learner -tAc "select prosrc from pg_proc where proname = 'py_add'"

  return a + b
```

The blank lines above and below are the newlines inside the dollar quoted string, which the server keeps because the body is text to everything except the Python compiler. The practical consequence is that indentation matters and is yours to get right, which the section on the validator comes back to. The function definition printed back from the catalogue shows the same body inside a dollar quoted block.

```console runnable
$ psql -w -d learner -c "\sf py_add"
CREATE OR REPLACE FUNCTION public.py_add(a integer, b integer)
 RETURNS integer
 LANGUAGE plpython3u
AS $function$
  return a + b
$function$
```

That reading is the same shape as the one the module on [[functions-and-procedures]] used for a SQL body and the one the module on [[triggers]] used for a PL/pgSQL body. The body is a string column and the language is a pointer to whoever knows how to run it.

## What the types arrive as

Here is the map, read by asking Python what it has rather than by reading the manual.

```console runnable
$ cat kinds.sql
create function py_kind(i int, b bigint, n numeric, f float8, t bool, s text, y bytea, d date, j jsonb)
returns setof text language plpython3u as $x$
  args = [("int", i), ("bigint", b), ("numeric", n), ("float8", f),
          ("boolean", t), ("text", s), ("bytea", y), ("date", d), ("jsonb", j)]
  return ["%s -> %s" % (name, type(value).__name__) for name, value in args]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat kinds.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select py_kind(1, 2, 3.5, 4.5, true, 'six', '\x07'::bytea, '2026-01-01', '{\"a\": 1}')"
      py_kind       
--------------------
 int -> int
 bigint -> int
 numeric -> Decimal
 float8 -> float
 boolean -> bool
 text -> str
 bytea -> bytes
 date -> str
 jsonb -> str
(9 rows)
```

Nine arguments and nine answers, and most of them are what anybody would guess. An `int` arrives as a Python `int`. So does a `bigint`, because a Python integer has no width and there is nothing to lose. A `float8` arrives as a `float`, which is the same IEEE double on both sides. A `boolean` arrives as a `bool` and a `text` as a `str`, and a `bytea` arrives as `bytes`, which is the one pair where the distinction between text and binary is carried across properly.

The three to remember are the other three. A `numeric` arrives as a `Decimal`, which is correct and is the reason arithmetic on it does not silently lose precision, and is also the reason a body that multiplies a `numeric` by a Python `float` raises a type error. A `date` arrives as a `str`, not as a `datetime.date`, and so does every other date and time type, so a body that wants a real date object parses it itself. A `jsonb` arrives as a `str` too, which the section on json comes back to.

## Arrays and composites

An array is the one argument type where the mapping is structural rather than a single name.

```console runnable
$ cat arrays.sql
create function py_array(a int[], b text[][]) returns setof text language plpython3u as $x$
  return ["outer %s" % type(a).__name__,
          "first element %s" % type(a[0]).__name__,
          "values %s" % a,
          "nested %s" % b,
          "row count %d" % len(b)]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat arrays.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select py_array(array[1, 2, 3], array[['a', 'b'], ['c', 'd']])"
outer list
first element int
values [1, 2, 3]
nested [['a', 'b'], ['c', 'd']]
row count 2
```

A one dimensional `int` array arrives as a Python list whose elements are Python integers, which is the obvious answer. A two dimensional `text` array arrives as a list of lists, one inner list per row of the array, which is also the obvious answer once it is said out loud, and the length of the outer list is the number of rows rather than the total number of elements. Multidimensional arrays in Postgres are rectangular, so the inner lists always have the same length.

A composite value arrives as a dictionary.

```console runnable
$ cat composite.sql
create function py_comp(p py_pair) returns setof text language plpython3u as $x$
  keys = sorted(p.keys())
  return ["type %s" % type(p).__name__,
          "keys %s" % keys,
          "k is %r" % p["k"],
          "v is %r" % p["v"]]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat composite.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select py_comp(row('left', 7)::py_pair)"
type dict
keys ['k', 'v']
k is 'left'
v is 7
```

The keys are the attribute names of the type and the values are already converted, so the integer attribute is a Python `int` and the text one a `str`. There is no ordering in a dictionary, which is why the body sorts the keys before printing them, and no way to get at the attributes by position. If a body needs the declared order of a composite type it has to know it or read it from the catalogue.

## Nulls in both directions

A SQL null has an obvious Python counterpart and the server uses it.

```console runnable
$ cat nulls.sql
create function py_null(a int) returns text language plpython3u as $x$
  if a is None:
    return "the argument arrived as None"
  return "the argument arrived as %r" % a
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat nulls.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select py_null(5) as given_a_value, py_null(null) as given_null"
the argument arrived as 5|the argument arrived as None
```

So a body that takes any argument that could be null checks for `None` before using it, exactly as a PL/pgSQL body checks for null. There is a way to avoid writing that check, which is the same one every language has.

```console runnable
$ psql -w -d learner -c "create or replace function py_null_strict(a int) returns text language plpython3u strict as 'return \"never reached\"'"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select coalesce(py_null_strict(null), 'the function was not called') as strict_with_null"
the function was not called
```

A `strict` function is not called at all when any argument is null; the server returns null without entering the body. The `coalesce` in that reading is there to prove it, because a null result and a result of null look the same from outside. The one line body never ran.

The other direction is simpler.

```console runnable
$ cat retnull.sql
create function py_retnull(a int) returns int language plpython3u as $x$
  if a == 0:
    return None
  return a
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat retnull.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select py_retnull(5) as five, py_retnull(0) is null as zero_came_back_null"
5|t
```

Returning `None` from a scalar function gives SQL null. There is nothing else it could mean.

## Returning one composite

A function whose return type is a composite returns a dictionary with one key per attribute.

```console runnable
$ cat compscalar.sql
create function py_one_pair() returns py_pair language plpython3u as $x$
  return {"k": "only", "v": 42}
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat compscalar.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from py_one_pair()"
  k   | v  
------+----
 only | 42
(1 row)
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (py_one_pair()).k as k, (py_one_pair()).v as v"
only|42
```

The same dictionary shape that a composite argument arrives as is the shape a composite return value is built from, which is a pleasant symmetry and the thing to remember about composites in this language. A function returning a composite can be selected from, as the first reading does, or have its attributes picked out with the double bracket syntax the module on [[functions-and-procedures]] used, as the second one does.

## Returning many rows, five ways

A set returning function in Python returns something that can be iterated, and the server pulls rows out of it until it stops. That one sentence covers five shapes, and they are all worth seeing because the one somebody reaches for first is usually not the one they should keep.

A list is the obvious shape.

```console runnable
$ cat setlist.sql
create function py_set_list() returns setof int language plpython3u as $x$
  return [10, 20, 30]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat setlist.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from py_set_list()"
 py_set_list 
-------------
          10
          20
          30
(3 rows)
```

A tuple works for the same reason, because the server asks for an iterator and a tuple has one.

```console runnable
$ cat settuple.sql
create function py_set_tuple() returns setof int language plpython3u as $x$
  return (40, 50)
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat settuple.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_set_tuple()"
40
50
```

A generator is the shape to keep. A body that yields rather than returns never builds the whole result in memory, which matters the moment the result is large.

```console runnable
$ cat setgen.sql
create function py_set_gen(n int) returns setof int language plpython3u as $x$
  for i in range(1, n + 1):
    yield i * i
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat setgen.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_set_gen(4)"
1
4
9
16
```

The plan for a call like that names the function and nothing else.

```console runnable
$ psql -w -d learner -c "explain (costs off) select * from py_set_gen(4)"
         QUERY PLAN          
-----------------------------
 Function Scan on py_set_gen
(1 row)
```

A function scan is the node the module on [[explain-and-the-planner]] introduced, and a set returning function in any language gets that node and no more detail than that. The planner has no idea how many rows will come out of a Python generator and no idea what it costs, which is why a set returning function in a join is a thing to be careful with and why the row estimate is whatever the function declared.

When the rows are composite, the list holds dictionaries.

```console runnable
$ cat setcomp.sql
create function py_set_comp() returns setof py_pair language plpython3u as $x$
  return [{"k": "a", "v": 1}, {"k": "b", "v": 2}]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat setcomp.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from py_set_comp()"
 k | v 
---+---
 a | 1
 b | 2
(2 rows)
```

Or tuples, when the function was declared with a table of output columns instead of a named type.

```console runnable
$ cat settable.sql
create function py_set_table() returns table (k text, v int) language plpython3u as $x$
  return [("c", 3), ("d", 4)]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat settable.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from py_set_table()"
 k | v 
---+---
 c | 3
 d | 4
(2 rows)
```

A list of tuples and a list of dictionaries are both accepted for a composite result, and the difference is only which one the body finds easier to build. A tuple is matched by position and a dictionary by name, so the usual trade applies.

Output parameters are the fifth shape and the one that catches people, because what the body yields is a list for each row rather than a tuple of all the rows.

```console runnable
$ cat setout.sql
create function py_set_out(out k text, out v int) returns setof record language plpython3u as $x$
  yield ["e", 5]
  yield ["f", 6]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat setout.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from py_set_out()"
 k | v 
---+---
 e | 5
 f | 6
(2 rows)
```

Two `out` parameters and a return type of `setof record` give exactly the same result as the named table above. The body yields one sequence per row, and a list and a tuple are both fine there; what would be wrong is yielding the whole result at once.

## Returning no rows at all

The empty result is where the mapping has a sharp edge.

```console runnable
$ cat setempty.sql
create function py_set_empty(which text) returns setof int language plpython3u as $x$
  if which == "list":
    return []
  if which == "none":
    return None
  return iter([])
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat setempty.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as rows_from_an_empty_list from py_set_empty('list')"
0
```

```console runnable
$ psql -w -d learner -tAc "select count(*) as rows_from_an_empty_iterator from py_set_empty('iter')"
0
```

An empty list gives no rows and an empty iterator gives no rows, which is what anybody would expect. Returning `None` does not.

```console runnable
$ psql -w -d learner -c "select * from py_set_empty('none')"; echo "exit $?"
ERROR:  returned object cannot be iterated
DETAIL:  PL/Python set-returning functions must return an iterable object.
CONTEXT:  PL/Python function "py_set_empty"
exit 1
```

The message is the clearest the server has on the subject, and the detail line says the rule in one sentence. The trap is that `None` is what a Python function returns when it falls off the end, so a body with a conditional return and no final `return []` fails at run time for a reason that has nothing to do with the data. A set returning Python function should end with a return of an empty list, or be a generator, in which case falling off the end simply ends the iteration.

## Running SQL from a body

There is no connection to open and no cursor to manage. Every body has a module called `plpy` already imported, and that module is the only door back into the database.

The lab table has three rows.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select n, note from py_t1 order by id"
1.5|one
2.5|two
3.5|three
```

```console runnable
$ cat query.sql
create function py_query() returns setof text language plpython3u as $x$
  r = plpy.execute("select id, note from py_t1 order by id")
  out = ["type %s" % type(r).__name__,
         "nrows %d" % r.nrows(),
         "status %d" % r.status(),
         "colnames %s" % r.colnames(),
         "coltypes %s" % r.coltypes(),
         "first row %s" % sorted(r[0].items())]
  for row in r:
    out.append("row %d is %s" % (row["id"], row["note"]))
  return out
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat query.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_query()"
type PLyResult
nrows 3
status 5
colnames ['id', 'note']
coltypes [23, 25]
first row [('id', 1), ('note', 'one')]
row 1 is one
row 2 is two
row 3 is three
```

That one reading is most of what there is to know about reading rows from Python. The call returns an object of its own type rather than a list, and that object answers four questions about the result and behaves like a sequence of rows.

The row count is the number of rows the query produced. The status is the raw SPI status code, where five is the code for a successful select; it is there for completeness and almost nobody reads it. The column names come back as a list of strings in the order of the select list. The column types come back as a list of type oids rather than names, so a body that wants type names has to look them up, and the two values here are the oids of `integer` and `text`, which the module on [[the-catalogs]] has the table for.

Each row behaves like a dictionary keyed by column name, which is why the body can iterate the result and index each row by name. The first row printed as a sorted list of pairs is the clearest way to show that without depending on dictionary ordering.

## A prepared plan and a row limit

Building a query by string concatenation is the wrong habit everywhere, and here it is both wrong and unnecessary.

```console runnable
$ cat prepared.sql
create function py_prepared(cut int) returns setof text language plpython3u as $x$
  plan = plpy.prepare("select note from py_t1 where id > $1 order by id", ["int"])
  r = plpy.execute(plan, [cut])
  return ["rows %d" % r.nrows()] + [row["note"] for row in r]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat prepared.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_prepared(1)"
rows 2
two
three
```

The placeholder in the query text is written in the server's own style, which is a dollar sign and a number rather than a question mark, and the list in the second argument gives the type of each placeholder as a string. The prepared plan is then executed with a list of values. That is the parameterised query of the module on [[from-application-code]] in a different shape, and it is the only correct way to put a value from outside into a query inside a function body.

The call that executes a query also takes a row limit.

```console runnable
$ cat limited.sql
create function py_limited() returns setof text language plpython3u as $x$
  r = plpy.execute("select id from py_t1 order by id", 2)
  return ["rows %d" % r.nrows()] + ["id %d" % row["id"] for row in r]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat limited.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_limited()"
rows 2
id 1
id 2
```

The limit is applied by the executor, so a query with a limit of two stops after two rows rather than fetching the lot and discarding the rest. It is the same thing as writing a limit clause in the query, with the difference that the number can be a variable without the query text changing.

## The two dictionaries

A body that prepares a plan on every call has thrown away most of what preparing is for. There are two dictionaries available to every body for keeping things between calls.

```console runnable
$ cat cached.sql
create function py_cached(cut int) returns setof text language plpython3u as $x$
  if "plan" not in SD:
    SD["plan"] = plpy.prepare("select count(*) as n from py_t1 where id > $1", ["int"])
    first = "prepared in this call"
  else:
    first = "taken from the function dictionary"
  r = plpy.execute(SD["plan"], [cut])
  GD["calls"] = GD.get("calls", 0) + 1
  return [first, "count %d" % r[0]["n"], "calls this session %d" % GD["calls"]]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat cached.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_cached(0)" -c "select * from py_cached(1)"
prepared in this call
count 3
calls this session 1
taken from the function dictionary
count 2
calls this session 2
```

The first name is the dictionary private to this function, and the plan prepared on the first call is found there on the second, which is the whole point of it. The second name is shared by every Python function in the session, and the call counter proves it exists; the lesson is that a function dictionary is the right place for a plan and the global one is a shared namespace to be used carefully, because another function can write the same key.

Both of them live in the session, not in the database.

```console runnable
$ psql -w -d learner -tAc "select * from py_cached(0)"
prepared in this call
count 3
calls this session 1
```

A new client connection starts with a fresh interpreter, so the first call in it prepares the plan again and the counter starts from one. Nothing in either dictionary survives the connection, which makes them a cache and not storage, and makes a function that depends on something being in them already a function that breaks the first time it is called in a new session.

## Quoting

Sometimes a query really has to be built as text, because the thing that varies is an identifier rather than a value and a placeholder cannot hold an identifier. The module has three functions for that.

```console runnable
$ cat quoting.sql
create function py_quoting(v text) returns setof text language plpython3u as $x$
  return ["literal %s" % plpy.quote_literal(v),
          "nullable %s" % plpy.quote_nullable(v),
          "nullable of None %s" % plpy.quote_nullable(None),
          "ident %s" % plpy.quote_ident(v)]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat quoting.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_quoting('O''Brien')"
literal 'O''Brien'
nullable 'O''Brien'
nullable of None NULL
ident "O'Brien"
```

The first wraps a value in single quotes and doubles any quote inside it, which is what the SQL standard asks for and what the module on [[psql-in-depth]] showed the client doing. The second does the same but gives the unquoted word for a null, which is what a query needs when the value might be missing. The third quotes an identifier, in double quotes, which is the one to use for a table or column name that came from outside. The name with an apostrophe in it comes back in double quotes with the apostrophe untouched, because the two kinds of quoting have different rules.

None of those three is a substitute for a prepared plan. They are for the cases a plan cannot cover.

## Messages

Three of the server's message levels have a function of their own.

```console runnable
$ cat messages.sql
create function py_messages() returns int language plpython3u as $x$
  plpy.info("an info line")
  plpy.notice("a notice line")
  plpy.warning("a warning line")
  return 1
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat messages.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select py_messages()"
INFO:  an info line
NOTICE:  a notice line
WARNING:  a warning line
 py_messages 
-------------
           1
(1 row)
```

The three lines arrive before the result row, each at its own level, which the client prints with the level as a prefix. These are the same levels the module on [[functions-and-procedures]] raised from PL/pgSQL and they reach the client and the server log by exactly the same route. The practical use is the second one, because a notice is the cheapest way to find out what a body is doing without a debugger.

## Raising

An error is one function call and it does not return.

```console runnable
$ cat raising.sql
create function py_raising(a int) returns int language plpython3u as $x$
  if a < 0:
    plpy.error("a is negative", hint = "pass something above zero")
  return a
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat raising.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select py_raising(-1)"; echo "exit $?"
ERROR:  plpy.Error: a is negative
HINT:  pass something above zero
CONTEXT:  Traceback (most recent call last):
  PL/Python function "py_raising", line 3, in <module>
    plpy.error("a is negative", hint = "pass something above zero")
PL/Python function "py_raising"
exit 1
```

The message is prefixed with the name of the Python exception class the module raised, which is how a reader can tell at a glance that the error came out of a Python body rather than from the server itself. The keyword argument became the hint line, and the other fields of a server error message can be passed the same way. Then there is a traceback, which is the part worth looking at: the context names the function and the line number inside the body and prints the line itself, which is more than a PL/pgSQL error gives and is the single best reason to put a Python function's body on more than one line.

The error aborts the statement, so the exit status is one and anything the body had already done is rolled back with it.

## Catching a database error

A failure from a query is a Python exception, so it can be caught.

```console runnable
$ cat caught.sql
create function py_caught() returns setof text language plpython3u as $x$
  out = []
  try:
    plpy.execute("select 1 / 0")
  except plpy.SPIError as e:
    out.append("caught %s" % type(e).__name__)
    out.append("sqlstate %s" % e.sqlstate)
  out.append("still running")
  return out
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat caught.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_caught()"
caught DivisionByZero
sqlstate 22012
still running
```

The class the body catches is the module's own error class, and the class that actually arrived is a subclass named after the condition, which here is division by zero. Every SQL error condition the server has gets a class of that shape, so a body can catch exactly the one it expects. The exception also carries the five character SQLSTATE, which is the code the module on [[from-application-code]] used for handling errors in a client and is the thing to branch on rather than the message text.

The important half is the last line. The body carried on after catching the error, which means the failed query did not abort the whole function.

## A subtransaction

Catching the exception keeps the Python code running. It does not undo what the failed query had already done, and it does not by itself make the work before it safe. For that there is a block.

```console runnable
$ cat subtx.sql
create function py_subtx() returns setof text language plpython3u as $x$
  out = []
  plpy.execute("insert into py_log values (1, 'kept')")
  try:
    with plpy.subtransaction():
      plpy.execute("insert into py_log values (2, 'rolled back')")
      plpy.execute("select 1 / 0")
  except plpy.SPIError:
    out.append("the inner block was rolled back")
  r = plpy.execute("select id, what from py_log order by id")
  for row in r:
    out.append("row %d is %s" % (row["id"], row["what"]))
  return out
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat subtx.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -q -c "delete from py_log" > /dev/null
```

```console runnable
$ psql -w -d learner -tAc "select * from py_subtx()"
the inner block was rolled back
row 1 is kept
```

One row was inserted outside the block and one inside, the inner block then divided by zero, and after the whole thing the table holds the first row and not the second. So the block is a savepoint with a Python shape, exactly like the one the module on [[transactions]] created by hand, and leaving it by an exception rolls back to its start.

Without the block the two inserts would be in the same transaction as everything else in the statement, and catching the exception would leave the function running with a transaction that the server has already marked as failed, which is the situation the module on [[transactions]] described for a client. A body that catches an error from a query and then runs another query needs the block.

## A trigger in Python

A trigger function in Python returns a string rather than a row, which is the one place the calling convention is genuinely different from every other language.

```console runnable
$ cat trig.sql
create function py_trig() returns trigger language plpython3u as $x$
  keys = [k for k in sorted(TD.keys()) if k not in ("args", "relid", "old", "new")]
  plpy.notice("keys %s" % keys)
  plpy.notice("event %s when %s level %s name %s table %s" %
              (TD["event"], TD["when"], TD["level"], TD["name"], TD["table_name"]))
  if TD["new"]["note"] == "skip me":
    return "SKIP"
  TD["new"]["note"] = TD["new"]["note"].upper()
  return "MODIFY"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat trig.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "create trigger py_tr1 before insert on py_t1 for each row execute function py_trig()"
CREATE TRIGGER
```

The dictionary with the short name holds everything a trigger body needs to know, and the first notice lists its keys with the four that hold data filtered out so the list fits on a line. The six that are left are the event, the level, the name of the trigger, the table name, the table schema, and the timing. The four left out are the arguments the trigger was created with, the oid of the table, and the old and new rows.

```console runnable
$ psql -w -d learner -c "insert into py_t1 values (4, 'four', 4.5)"
NOTICE:  keys ['event', 'level', 'name', 'table_name', 'table_schema', 'when']
NOTICE:  event INSERT when BEFORE level ROW name py_tr1 table py_t1
INSERT 0 1
```

The notices arrive, the body upper cased the text of the new row, and the tag says one row was inserted. The string the body returned is the instruction: this one means the server should use the modified new row rather than the one it was given.

The other instruction is more interesting.

```console runnable
$ psql -w -d learner -c "insert into py_t1 values (5, 'skip me', 5.5)"
NOTICE:  keys ['event', 'level', 'name', 'table_name', 'table_schema', 'when']
NOTICE:  event INSERT when BEFORE level ROW name py_tr1 table py_t1
INSERT 0 0
```

The tag says no rows were inserted. A body returning that word suppresses the operation entirely, which a `before` trigger in PL/pgSQL does by returning null. The third possibility is returning nothing at all, which leaves the row as it was.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, note from py_t1 order by id"
1|one
2|two
3|three
4|FOUR
```

Three rows were in the table, a fourth arrived and was upper cased, and the fifth was skipped. Everything the module on [[triggers]] said about what a `before` trigger can do applies, with the three words in place of a return value.

```console runnable
$ psql -w -d learner -q -c "drop trigger py_tr1 on py_t1" -c "delete from py_t1 where id > 3" > /dev/null
```

## A Python error that nobody caught

The error does not have to be raised on purpose.

```console runnable
$ cat boom.sql
create function py_boom(a int) returns int language plpython3u as $x$
  return 100 // a
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat boom.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select py_boom(4)"
25
```

```console runnable
$ psql -w -d learner -c "select py_boom(0)"; echo "exit $?"
ERROR:  ZeroDivisionError: division by zero
CONTEXT:  Traceback (most recent call last):
  PL/Python function "py_boom", line 2, in <module>
    return 100 // a
PL/Python function "py_boom"
exit 1
```

An ordinary Python exception becomes a server error with the exception class name in front of the message and the same traceback the raised error had. There is no distinction in the result between an error the body chose and an error it fell into, which is worth knowing because it means a typo in a body that only runs on one branch is a production error with a perfectly good traceback rather than a mystery.

## The validator compiles the body

The validator that the first section listed runs when the function is created, and for this language it compiles the body.

```console runnable
$ cat badsyntax.sql
create function py_bad() returns int language plpython3u as $x$
  return 1 +
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat badsyntax.sql)"; echo "exit $?"
ERROR:  could not compile PL/Python function "py_bad"
DETAIL:  SyntaxError: invalid syntax (<string>, line 3)
exit 1
```

The message says it could not compile the function and the detail line is Python's own complaint, including a line number. The line number counts from the start of the string the server stored, which begins with the newline after the opening dollar quote, so the second line of the body is line three. That off by one is a thing to know rather than to fix.

The error that this catches most often is not a syntax error.

```console runnable
$ cat badindent.sql
create function py_indent() returns int language plpython3u as $x$
  a = 1
    b = 2
  return a
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat badindent.sql)"; echo "exit $?"
ERROR:  could not compile PL/Python function "py_indent"
DETAIL:  IndentationError: unexpected indent (<string>, line 4)
exit 1
```

Indentation in a Python body has to be consistent and the server does nothing to help, because the body is passed to the compiler exactly as it was stored. A body pasted in from somewhere else with a mixture of tabs and spaces fails here, which is the single most common way a first PL/Python function does not get created. The compile happens when the function is created, so the error arrives while somebody is looking at it, which is the whole point of having a validator.

## A procedure

Everything above was a function. A procedure in Python is the same body with a different statement in front of it.

```console runnable
$ cat proc.sql
create procedure py_proc(n int) language plpython3u as $x$
  plpy.execute("insert into py_log values (%d, 'from a procedure')" % n)
  plpy.notice("inserted, rows now %d" % plpy.execute("select count(*) as c from py_log")[0]["c"])
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat proc.sql)"
CREATE PROCEDURE
```

```console runnable
$ psql -w -d learner -c "call py_proc(9)"
NOTICE:  inserted, rows now 2
CALL
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, what from py_log order by id"
1|kept
9|from a procedure
```

The notice arrived and the row was inserted, and the tag at the end is the one a call gives rather than a select. A procedure has no return type, so the body returns nothing, and it is called rather than selected from. Everything the module on [[functions-and-procedures]] said about the difference between the two applies here unchanged.

The catalogue has the same two columns for both.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, prokind, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('py_proc', 'py_add')"
py_add|f|plpython3u
py_proc|p|plpython3u
```

The kind column distinguishes them and the language is the same, so a procedure is a row in the function catalogue with one letter different. The language does not know or care which it was asked to run.

## What comes with the language

A Python body can import anything the embedded interpreter can find, which is the whole standard library and anything installed for that Python on the machine. The most useful one in a database is the one for the format that is half of the module on [[json-and-documents]].

```console runnable
$ cat jsonwork.sql
create function py_json(j jsonb) returns setof text language plpython3u as $x$
  import json
  d = json.loads(j)
  return ["arrived as %s" % type(j).__name__,
          "parsed into %s" % type(d).__name__,
          "keys %s" % sorted(d.keys()),
          "name is %s" % d["name"],
          "back out %s" % json.dumps(d, sort_keys = True)]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat jsonwork.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from py_json('{\"name\": \"lab\", \"size\": 3}')"
arrived as str
parsed into dict
keys ['name', 'size']
name is lab
back out {"name": "lab", "size": 3}
```

The argument arrived as a string, as the type map section said it would, and the standard library parsed it into a dictionary. That is the normal way to work with a document in a Python body: take it as `jsonb` and parse it, rather than trying to do anything with the server's own type from Python. The dump at the end shows it going back out as text, and a function declared to return `jsonb` can return that string and the server will parse it on the way back in.

## Dropping the language

The lab has left a lot of functions behind.

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_proc where proname like 'py#_%' escape '#'"
29
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_depend d where d.refclassid = 'pg_language'::regclass and d.refobjid = (select oid from pg_language where lanname = 'plpython3u')"
29
```

Every one of them has a dependency row on the language, which is the row the extension put there and the reason the language cannot be removed while a single function in it exists.

```console runnable
$ psql -w -d learner -c "drop extension plpython3u" 2>&1 | sed -n '1,3p'
ERROR:  cannot drop extension plpython3u because other objects depend on it
DETAIL:  function py_version() depends on language plpython3u
function py_add(integer,integer) depends on language plpython3u
```

The refusal names the dependent functions one per line; the output here is trimmed to the first two of twenty nine. The whole list is printed every time, which for a database with a lot of Python in it is a long error message and is also exactly the list somebody needs.

```console runnable
$ psql -w -d learner -c "drop extension plpython3u cascade" 2>&1 | sed -n '1,2p'
NOTICE:  drop cascades to 29 other objects
DETAIL:  drop cascades to function py_version()
```

The cascade reports the count and then names every one of them. That is the cost of the language being an extension: the only way to remove it is to remove everything written in it, and the server will not let that happen by accident.

## The same job in MySQL

MySQL has no procedural language system, which the lesson before this one established by reading the one column its routine catalogue has for the question. Asking for Python is not a permission error or a missing extension.

```console runnable
$ mysql learner -e "drop function if exists py_m1; create function py_m1(a int) returns int language python deterministic return a"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
exit 1
```

It is a syntax error, because the grammar parses one value for that clause and nothing else. There is no catalogue to consult and nothing to install.

What it has instead is its own dialect, which is perfectly capable for the kind of work a function does.

```console runnable
$ mysql learner -e "drop function if exists py_m1; create function py_m1(a int) returns int deterministic return a + 1; select py_m1(2) as two_plus_one"
two_plus_one
3
```

```console runnable
$ mysql learner -e "drop procedure if exists py_mp1; create procedure py_mp1() select 10 as v union all select 20; call py_mp1()"
v
10
20
```

A procedure there can also produce a result set simply by ending with a select, which is a thing Postgres procedures cannot do and is worth noting as a genuine difference rather than a missing feature. What MySQL has no answer for is the case this lesson is about, which is a body that needs a library. The only mechanism is a shared object compiled in C and dropped into the plugin directory, which the lesson before this one looked at, and that is the whole of it.

```console runnable
$ mysql learner -e "drop function if exists py_m1; drop procedure if exists py_mp1"
```

## And in SQLite

SQLite is a library inside an application, so the question has a different shape. There is no server to install a language into, and the application that holds the library is already written in some language. Extending SQLite from Python means registering a Python function with the connection, which the standard library module does in one call.

```console runnable
$ cat sq1.py
import sqlite3

print("the library the module links: %s" % sqlite3.sqlite_version)

con = sqlite3.connect("py.db")
con.execute("create table py_t1 (id integer primary key, note text)")
con.executemany("insert into py_t1 values (?, ?)", [(1, "one"), (2, "two"), (3, "three")])

print("functions before: %d" %
      con.execute("select count(*) from pragma_function_list").fetchone()[0])


def shout(s):
    return s.upper()


con.create_function("shout", 1, shout)
print("functions after: %d" %
      con.execute("select count(*) from pragma_function_list").fetchone()[0])
print("the row for shout: %s" %
      (con.execute("select name, narg, type from pragma_function_list "
                   "where name = 'shout'").fetchone(),))
for row in con.execute("select id, shout(note) from py_t1 order by id"):
    print("%d %s" % (row[0], row[1]))
con.close()

con2 = sqlite3.connect("py.db")
try:
    con2.execute("select shout('gone')").fetchone()
except sqlite3.OperationalError as e:
    print("a new connection: %s" % e)
con2.close()
```

```console runnable
$ python3 sq1.py
the library the module links: 3.46.1
functions before: 172
functions after: 173
the row for shout: ('shout', 1, 's')
1 ONE
2 TWO
3 THREE
a new connection: no such function: shout
```

The library the module links is the same version the command line tool reports, because they are the same library on this machine. The function count before and after the registration differs by one, and the new function appears in the catalogue of functions with its name, its argument count, and a letter saying it is a scalar rather than an aggregate or a window function. The rows come back upper cased, so the function really ran inside the engine as part of the query rather than in a loop outside it.

The last line is the whole difference from everything above. A new connection to the same file cannot see the function, because the registration is a property of the connection object in the process that made it and nothing was written to the file. There is nowhere in a SQLite database to put a function body, which is why there is no statement for creating one.

The command line tool is itself an application that does this.

```console runnable
$ sqlite3 py.db "select count(*) as what_the_command_line_tool_has from pragma_function_list"
211
```

```console runnable
$ sqlite3 py.db "select group_concat(name, ' ') as four_the_tool_registered_itself from (select name from pragma_function_list where name in ('readfile', 'writefile', 'edit', 'shell') order by name)"
edit edit readfile writefile
```

The tool reports more functions than the library has, and those extra ones are the ones the tool registered for itself on startup, which is the same call this lesson's script made. The four looked for here are the ones that read and write files and the one for an external editor; one of them appears twice because the tool registered it with two different argument counts, and each is its own row. So the count the tool prints is a fact about the tool and not about SQLite, and a function available at that prompt is not available to any other program opening the same file.

That is the end of the comparison and it goes the same way as the lesson before this one. PostgreSQL has a language system with a catalogue, two flags and an extension per language. MySQL has one dialect and a shared library. SQLite has whatever the application registered.

## Clearing up

```console runnable
$ psql -w -d learner -q -c "drop extension if exists plpython3u cascade" -c "drop table py_t1, py_log cascade" -c "drop type py_pair cascade" 2>/dev/null
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'py#_%' escape '#') as lab_functions, (select count(*) from pg_class where relname like 'py#_%' escape '#') as lab_relations from pg_language"
4|0|0
```

The language count is back to the four a stock database has, and no lab functions or tables are left.

## What to remember

PL/Python ships in one form only, which is untrusted, so a superuser installs it and every function in it runs as the operating system account the server runs as.

The language is one catalogue row and three C functions in one shared library, and the interpreter is linked into that library rather than being a separate process, so the Python the server runs is the Python on the machine.

A body is a function body with no `def` line, stored verbatim in the catalogue, with the SQL arguments as its parameters.

Most types arrive as the obvious Python type. The three to remember are that `numeric` arrives as a `Decimal`, and that `date` and `jsonb` both arrive as a `str`.

An array arrives as a list, a multidimensional array as nested lists, and a composite as a dictionary keyed by attribute name; a composite result is built from a dictionary in the same shape.

Null arrives as `None` and returning `None` from a scalar function gives null; a `strict` function is not called at all when any argument is null.

A set returning function returns anything iterable, which means a list, a tuple, a generator, a list of dictionaries or a list of tuples; a generator is the one to keep because it does not build the result in memory.

Returning `None` from a set returning function is an error rather than an empty result, so a body with conditional returns ends with a return of an empty list.

Every body has the `plpy` module already imported, and its execute call returns a result object that answers the row count, the status, the column names and the column type oids, and iterates as dictionaries.

Values from outside go into a query through a prepared plan with dollar placeholders and a list of types, never by string concatenation; the three quoting functions are for identifiers and for the cases a plan cannot cover.

The function dictionary is the right place to cache a prepared plan and the global dictionary is shared by every Python function in the session; both live in the session and are empty again in a new connection.

An error from a query arrives as a Python exception whose class is named after the SQL condition and which carries the SQLSTATE; catching it keeps the body running, and the subtransaction block is what makes the work before it safe.

A trigger body reads the trigger dictionary and returns one of two words to use the modified row or to suppress the operation, and returning nothing leaves the row as it was.

An uncaught Python exception becomes a server error with the exception class name in the message and a traceback naming the body's own line, which is more than any other language here gives.

The validator compiles the body when the function is created, so a syntax error or an inconsistent indentation is caught at creation time, with a line number counted from the start of the stored string.

A procedure in Python is the same body with a different statement, distinguished in the catalogue by one letter.

Every function written in the language depends on it, so the extension cannot be dropped until they are all gone and the refusal lists every one of them.

MySQL answers the whole question with a syntax error because its grammar has one language, and SQLite answers it with a function registered on one connection in one process that no other connection can see.

```quiz
id: py-q1
question: Which Python runs a PL/Python function body?
options:
  - text: An interpreter linked into the language's shared library, inside the server backend process
    correct: true
    explain: There is no second process and no pipe. The library holds an embedded interpreter, which on this machine is the same build the python3 program on the path reports, so the same standard library and the same installed packages are importable.
  - text: A python3 process the server starts for each call
    why: Nothing is started. The three C functions behind the language live in one shared library that the backend loads on the first call in a session.
  - text: A sandboxed interpreter cut down for the server
    why: That describes a trusted language, and there is no trusted Python. The interpreter is a full one with nothing removed.
  - text: Whichever Python the client has, sent over with the query
    why: The client is not involved at all. The body runs on the server, in the server's process, with the server's interpreter.
```

```quiz
id: py-q2
question: A function takes one numeric, one date and one jsonb argument. What are the three Python types that arrive?
options:
  - text: Decimal, str and str
    correct: true
    explain: Only numeric gets a type that preserves what SQL meant. A date and every other date and time type arrive as a string, and so does a jsonb value, which is why a body that wants either one parses it itself.
  - text: float, datetime.date and dict
    why: Those are the three types people expect and none of them is what happens. A float would lose precision, and the other two would need conversions the language does not do.
  - text: Decimal, datetime.date and dict
    why: The first is right and the other two are not. Both a date and a jsonb value arrive as a string.
  - text: str, str and str
    why: A numeric arrives as a Decimal, so arithmetic on it is exact. It is the one of the three that is not a string.
```

```quiz
id: py-q3
question: A function takes an argument of a composite type with two attributes. What does the body receive?
options:
  - text: A dictionary with one key per attribute name, with the values already converted
    correct: true
    explain: The same dictionary shape is what a function returning a composite builds and returns, which is the one symmetry worth remembering here. There is no way to reach the attributes by position, so a body that needs the declared order has to know it.
  - text: A tuple of the attribute values in the declared order
    why: A tuple is one of the shapes accepted for a composite result, but an argument always arrives as a dictionary.
  - text: An object with one attribute per column
    why: There is no class built for the type. It is a plain dictionary keyed by strings.
  - text: The text the server would print for the value
    why: The attributes arrive converted, so an integer attribute is a Python integer rather than a string of digits.
```

```quiz
id: py-q4
question: A set returning function in Python hits a branch that returns None. What happens?
options:
  - text: The call fails with an error saying the returned object cannot be iterated
    correct: true
    explain: This is the sharp edge of the mapping, because None is also what a body returns when it falls off the end. A set returning function should end with a return of an empty list, or be a generator, where falling off the end simply ends the iteration.
  - text: The call returns no rows, the same as an empty list
    why: An empty list and an empty iterator both give no rows. None gives an error, with a detail line saying the function must return an iterable object.
  - text: The call returns one row holding null
    why: That is what returning None from a scalar function does. A set returning function is asked for something to iterate.
  - text: The call returns no rows and raises a warning
    why: Nothing is salvaged. The statement is aborted with an error.
```

```quiz
id: py-q5
question: What is the difference between the two dictionaries a body can write to?
options:
  - text: One is private to that function and the other is shared by every Python function in the session, and both are empty again in a new connection
    correct: true
    explain: The private one is the right place to cache a prepared plan, which is what it exists for. The shared one is a namespace another function can write the same key into, and neither of them is storage, so a body that assumes something is already there breaks on the first call in a new session.
  - text: One lives in the session and the other is stored in the database
    why: Neither is stored. A new client connection starts a fresh interpreter and both dictionaries start empty.
  - text: One holds strings and the other holds any Python object
    why: Both hold any Python object, including a prepared plan.
  - text: One is reset between statements and the other between transactions
    why: Both last for the whole session and are untouched by statement or transaction boundaries, which is also why a rolled back transaction does not undo a write to either.
```

```quiz
id: py-q6
question: A body has to filter on a number that came in as an argument. What is the right way to put it into the query?
options:
  - text: Prepare a plan whose text has a dollar sign and a number as the placeholder, with a list naming the type, and execute it with a list of values
    correct: true
    explain: That is the server's own placeholder style, and the plan can be cached in the function dictionary so later calls skip the planning. Building the query text with the value in it is both a performance problem and the usual way an injection gets in.
  - text: Format the value into the query text, after passing it through the quoting function for literals
    why: The quoting functions exist for the cases a plan cannot cover, mainly identifiers. For a value there is a placeholder, so there is no reason to quote anything.
  - text: Use a question mark as the placeholder and pass the values as a tuple
    why: That is the style of several client libraries. Inside the server the placeholder is a dollar sign and a number.
  - text: Set a session variable and read it in the query
    why: That works and is much slower and harder to read than a parameter, and it puts the value somewhere every other query in the session can see.
```

```quiz
id: py-q7
question: A body catches the exception from a failed query and then runs another query. What does it need?
options:
  - text: The failing query inside a subtransaction block, so leaving the block by an exception rolls its work back
    correct: true
    explain: Catching the exception keeps the Python code running but does nothing about the transaction, which the server has already marked as failed. The block is a savepoint with a Python shape and it is what makes the work before the failure safe.
  - text: Nothing, because catching the exception is enough
    why: The Python code does carry on, which is the trap. Without the block the function is running inside a transaction the server will not accept more work in.
  - text: A commit after the failed query
    why: A function body cannot commit. It runs inside the transaction of the statement that called it.
  - text: To re-raise the exception so the caller can retry
    why: Re-raising aborts the statement, which is the opposite of carrying on, and it is not needed when the block is used.
```

```quiz
id: py-q8
question: A trigger function written in Python wants to change the row being inserted. What does the body do?
options:
  - text: Write into the new row in the trigger dictionary and return the word MODIFY
    correct: true
    explain: The return value of a Python trigger function is a string instruction rather than a row. Returning the word for skipping suppresses the operation entirely, which shows up as a tag of no rows, and returning nothing at all leaves the row as it was.
  - text: Return the new row as a dictionary
    why: A trigger function returns a string. The row itself is changed in place through the trigger dictionary.
  - text: Return the word MODIFY and nothing else, with the change made by a query
    why: The change is made by assigning into the new row of the trigger dictionary, which the server then uses. A query would write a second row.
  - text: Return a tuple of the new values in column order
    why: There is no positional form here. The new row is a dictionary keyed by column name.
```

```quiz
id: py-q9
question: When is the Python in a function body compiled?
options:
  - text: When the function is created, by the language's validator
    correct: true
    explain: A syntax error or an inconsistent indentation is therefore caught while somebody is looking at it, with the compiler's own complaint as the detail line and a line number counted from the start of the stored string, which begins with the newline after the opening quote.
  - text: On the first call in each session, and cached after that
    why: The compile for a call does happen per session, but the validator has already compiled the body once at creation time, which is where the error arrives.
  - text: When the extension is installed
    why: The extension installs the language. It knows nothing about function bodies, which are created afterwards.
  - text: Never, because the body is only ever executed
    why: A Python body has to be compiled before it can run, and the validator is the C function that does it at creation time.
```

```task
id: p-py-basics
title: "The language, the type map and null"
folder: /home/learner/lab/py-basics
timeout: 300
setup: |
  mkdir -p /home/learner/lab/py-basics
  rm -f /home/learner/lab/py-basics/language.txt /home/learner/lab/py-basics/types.txt /home/learner/lab/py-basics/stored.txt /home/learner/lab/py-basics/nulls.txt
goal: |
  Install the language, then find out what the bridge between SQL and Python
  does to an argument on the way in and to a return value on the way out.

  1. `language.txt` -- the catalogue row the extension installed with its two
     flags and its handler, the three C functions behind it with their library,
     and the Python the server embeds beside the one on the path
  2. `types.txt` -- the body of a function taking seven different types, and what
     each one arrives as
  3. `stored.txt` -- the definition of a two line function printed back from the
     catalogue, and a test that the stored body is the text that was typed
  4. `nulls.txt` -- an argument given a value and given null, a strict function
     given null, a scalar function returning None, and nothing left behind
hints:
  - 'Create the extension as a superuser, since there is no trusted Python and never was.'
  - 'Ask Python what it has rather than reading a manual, with the name of the type of each value.'
  - 'The three types that are not what anybody expects are numeric, date and jsonb.'
  - 'A strict function is not called at all when an argument is null, so prove it with a coalesce rather than by reading a null result.'
solution: |
  cd /home/learner/lab/py-basics
  rm -f language.txt types.txt stored.txt nulls.txt kinds.sql add.sql version.sql null.sql retnull.sql
  psql -w -q -c "drop extension if exists plpython3u cascade" 2>/dev/null
  psql -w -q -c "create extension plpython3u"
  cat > version.sql <<'WA1'
  create function wa_version() returns text language plpython3u as $x$
    import sys
    return "%d.%d" % (sys.version_info[0], sys.version_info[1])
  $x$;
  WA1
  cat > add.sql <<'WA2'
  create function wa_add(a int, b int) returns int language plpython3u as $x$
    return a + b
  $x$;
  WA2
  cat > kinds.sql <<'WA3'
  create function wa_kind(i int, n numeric, f float8, s text, y bytea, d date, j jsonb)
  returns setof text language plpython3u as $x$
    args = [("int", i), ("numeric", n), ("float8", f), ("text", s),
            ("bytea", y), ("date", d), ("jsonb", j)]
    return ["%s -> %s" % (name, type(value).__name__) for name, value in args]
  $x$;
  WA3
  cat > null.sql <<'WA4'
  create function wa_null(a int) returns text language plpython3u as $x$
    if a is None:
      return "the argument arrived as None"
    return "the argument arrived as %r" % a
  $x$;
  WA4
  cat > retnull.sql <<'WA5'
  create function wa_retnull(a int) returns int language plpython3u as $x$
    if a == 0:
      return None
    return a
  $x$;
  WA5
  psql -w -q -d learner -c "$(cat version.sql)"
  psql -w -q -d learner -c "$(cat add.sql)"
  psql -w -q -d learner -c "$(cat kinds.sql)"
  psql -w -q -d learner -c "$(cat null.sql)"
  psql -w -q -d learner -c "$(cat retnull.sql)"
  psql -w -q -d learner -c "create function wa_strict(a int) returns text language plpython3u strict as 'return \"never reached\"'"
  echo "the row the extension installed:" > language.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanispl, lanpltrusted, lanplcallfoid::regproc::text as handler from pg_language where lanname = 'plpython3u'" >> language.txt
  echo "the three functions behind it:" >> language.txt
  psql -w -d learner -tA -F '|' -c "select proname, probin from pg_proc where proname like 'plpython3%' order by proname" >> language.txt
  echo "the python the server embeds and the one on the path:" >> language.txt
  P1=$(python3 -c "import sys; print('%d.%d' % (sys.version_info[0], sys.version_info[1]))")
  psql -w -d learner -tA -F '|' -c "select wa_version() as embedded, '$P1' as on_the_path, wa_version() = '$P1' as the_same" >> language.txt
  echo "the body that was typed:" > types.txt
  cat kinds.sql >> types.txt
  echo "what each type arrives as:" >> types.txt
  psql -w -d learner -tAc "select wa_kind(1, 2.5, 3.5, 'four', '\x05'::bytea, '2026-01-01', '{\"a\": 1}')" >> types.txt
  echo "what the catalogue stored:" > stored.txt
  psql -w -d learner -c "\sf wa_add" >> stored.txt
  echo "the body is the text that was typed:" >> stored.txt
  psql -w -d learner -tA -F '|' -c "select prosrc = E'\n  return a + b\n' as stored_verbatim, (select wa_add(2, 3)) as two_plus_three from pg_proc where proname = 'wa_add'" >> stored.txt
  echo "null in both directions:" > nulls.txt
  psql -w -d learner -tA -F '|' -c "select wa_null(5) as given_a_value, wa_null(null) as given_null" >> nulls.txt
  echo "a strict function given null:" >> nulls.txt
  psql -w -d learner -tAc "select coalesce(wa_strict(null), 'the function was not called')" >> nulls.txt
  echo "returning None from a scalar function:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select wa_retnull(5) as five, wa_retnull(0) is null as zero_came_back_null" >> nulls.txt
  psql -w -q -c "drop extension if exists plpython3u cascade" 2>/dev/null
  echo "what is left:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'wa#_%' escape '#') as lab_functions from pg_language" >> nulls.txt
checks:
  - name: "the language and the interpreter"
    run: cd /home/learner/lab/py-basics && test -s language.txt && cat language.txt
    expect: |
      the row the extension installed:
      plpython3u|t|f|plpython3_call_handler
      the three functions behind it:
      plpython3_call_handler|$libdir/plpython3
      plpython3_inline_handler|$libdir/plpython3
      plpython3_validator|$libdir/plpython3
      the python the server embeds and the one on the path:
      3.14|3.14|t
  - name: "what each type arrives as"
    run: cd /home/learner/lab/py-basics && test -s types.txt && cat types.txt
    expect: |
      the body that was typed:
      create function wa_kind(i int, n numeric, f float8, s text, y bytea, d date, j jsonb)
      returns setof text language plpython3u as $x$
        args = [("int", i), ("numeric", n), ("float8", f), ("text", s),
                ("bytea", y), ("date", d), ("jsonb", j)]
        return ["%s -> %s" % (name, type(value).__name__) for name, value in args]
      $x$;
      what each type arrives as:
      int -> int
      numeric -> Decimal
      float8 -> float
      text -> str
      bytea -> bytes
      date -> str
      jsonb -> str
  - name: "what the catalogue stored"
    run: cd /home/learner/lab/py-basics && test -s stored.txt && cat stored.txt
    expect: |
      what the catalogue stored:
      CREATE OR REPLACE FUNCTION public.wa_add(a integer, b integer)
       RETURNS integer
       LANGUAGE plpython3u
      AS $function$
        return a + b
      $function$
      the body is the text that was typed:
      t|5
  - name: "null in both directions"
    run: cd /home/learner/lab/py-basics && test -s nulls.txt && cat nulls.txt
    expect: |
      null in both directions:
      the argument arrived as 5|the argument arrived as None
      a strict function given null:
      the function was not called
      returning None from a scalar function:
      5|t
      what is left:
      4|0
```

```task
id: p-py-rows
title: "Returning rows, and running SQL from a body"
folder: /home/learner/lab/py-rows
timeout: 300
setup: |
  mkdir -p /home/learner/lab/py-rows
  rm -f /home/learner/lab/py-rows/shapes.txt /home/learner/lab/py-rows/empty.txt /home/learner/lab/py-rows/query.txt /home/learner/lab/py-rows/cached.txt
goal: |
  Return sets in three of the shapes the server accepts, find the one empty
  result that is an error, then go back into the database from inside a body.

  1. `shapes.txt` -- a function returning a list, a generator and its plan, and a
     function declared with a table of output columns
  2. `empty.txt` -- the body of a function with three ways out, the row count for
     an empty list and for an empty iterator, and what returning None gives with
     its exit status
  3. `query.txt` -- what the result object of a query answers about itself and
     its rows, the same query through a prepared plan with a placeholder, and a
     query with a row limit
  4. `cached.txt` -- two calls in one session with a plan cached between them,
     the first call in a new session, and nothing left behind
hints:
  - 'A generator yields rather than returning, so the whole result is never built in memory.'
  - 'The row count of a set returning function is read with a count over the call rather than by eye.'
  - 'The placeholder inside the server is a dollar sign and a number, and the second argument of the prepare call names the type of each one.'
  - 'Two statements passed to one client invocation share a session, and a second invocation is a new one.'
solution: |
  cd /home/learner/lab/py-rows
  rm -f shapes.txt empty.txt query.txt cached.txt gen.sql tab.sql mt.sql qr.sql pr.sql lim.sql cch.sql
  psql -w -q -c "drop extension if exists plpython3u cascade" 2>/dev/null
  psql -w -q -c "drop table if exists wb_t1" 2>/dev/null
  psql -w -q -c "create extension plpython3u"
  psql -w -q -c "create table wb_t1 (id int primary key, note text)"
  psql -w -q -c "insert into wb_t1 values (1, 'one'), (2, 'two'), (3, 'three')"
  cat > gen.sql <<'WB1'
  create function wb_gen(n int) returns setof int language plpython3u as $x$
    for i in range(1, n + 1):
      yield i * i
  $x$;
  WB1
  cat > tab.sql <<'WB2'
  create function wb_table() returns table (k text, v int) language plpython3u as $x$
    return [("c", 3), ("d", 4)]
  $x$;
  WB2
  cat > mt.sql <<'WB3'
  create function wb_empty(which text) returns setof int language plpython3u as $x$
    if which == "list":
      return []
    if which == "none":
      return None
    return iter([])
  $x$;
  WB3
  cat > qr.sql <<'WB4'
  create function wb_query() returns setof text language plpython3u as $x$
    r = plpy.execute("select id, note from wb_t1 order by id")
    out = ["type %s" % type(r).__name__,
           "nrows %d" % r.nrows(),
           "status %d" % r.status(),
           "colnames %s" % r.colnames(),
           "coltypes %s" % r.coltypes()]
    for row in r:
      out.append("row %d is %s" % (row["id"], row["note"]))
    return out
  $x$;
  WB4
  cat > pr.sql <<'WB5'
  create function wb_prepared(cut int) returns setof text language plpython3u as $x$
    plan = plpy.prepare("select note from wb_t1 where id > $1 order by id", ["int"])
    r = plpy.execute(plan, [cut])
    return ["rows %d" % r.nrows()] + [row["note"] for row in r]
  $x$;
  WB5
  cat > lim.sql <<'WB6'
  create function wb_limited() returns setof text language plpython3u as $x$
    r = plpy.execute("select id from wb_t1 order by id", 2)
    return ["rows %d" % r.nrows()] + ["id %d" % row["id"] for row in r]
  $x$;
  WB6
  cat > cch.sql <<'WB7'
  create function wb_cached(cut int) returns setof text language plpython3u as $x$
    if "plan" not in SD:
      SD["plan"] = plpy.prepare("select count(*) as n from wb_t1 where id > $1", ["int"])
      first = "prepared in this call"
    else:
      first = "taken from the function dictionary"
    r = plpy.execute(SD["plan"], [cut])
    GD["calls"] = GD.get("calls", 0) + 1
    return [first, "count %d" % r[0]["n"], "calls this session %d" % GD["calls"]]
  $x$;
  WB7
  psql -w -q -d learner -c "create function wb_list() returns setof int language plpython3u as 'return [10, 20, 30]'"
  psql -w -q -d learner -c "$(cat gen.sql)"
  psql -w -q -d learner -c "$(cat tab.sql)"
  psql -w -q -d learner -c "$(cat mt.sql)"
  psql -w -q -d learner -c "$(cat qr.sql)"
  psql -w -q -d learner -c "$(cat pr.sql)"
  psql -w -q -d learner -c "$(cat lim.sql)"
  psql -w -q -d learner -c "$(cat cch.sql)"
  echo "a list:" > shapes.txt
  psql -w -d learner -tAc "select * from wb_list()" >> shapes.txt
  echo "a generator:" >> shapes.txt
  cat gen.sql >> shapes.txt
  psql -w -d learner -tAc "select * from wb_gen(4)" >> shapes.txt
  echo "the plan for a call to it:" >> shapes.txt
  psql -w -d learner -c "explain (costs off) select * from wb_gen(4)" >> shapes.txt
  echo "a table of output columns:" >> shapes.txt
  psql -w -d learner -c "select * from wb_table()" >> shapes.txt
  echo "the body with three ways out:" > empty.txt
  cat mt.sql >> empty.txt
  echo "an empty list:" >> empty.txt
  psql -w -d learner -tAc "select count(*) from wb_empty('list')" >> empty.txt
  echo "an empty iterator:" >> empty.txt
  psql -w -d learner -tAc "select count(*) from wb_empty('iter')" >> empty.txt
  echo "returning None:" >> empty.txt
  psql -w -d learner -c "select * from wb_empty('none')" >> empty.txt 2>&1
  echo "exit $?" >> empty.txt
  echo "what the result object answers:" > query.txt
  psql -w -d learner -tAc "select * from wb_query()" >> query.txt
  echo "a prepared plan with a placeholder:" >> query.txt
  psql -w -d learner -tAc "select * from wb_prepared(1)" >> query.txt
  echo "a row limit:" >> query.txt
  psql -w -d learner -tAc "select * from wb_limited()" >> query.txt
  echo "two calls in one session:" > cached.txt
  psql -w -d learner -tAc "select * from wb_cached(0)" -c "select * from wb_cached(1)" >> cached.txt
  echo "the first call in a new session:" >> cached.txt
  psql -w -d learner -tAc "select * from wb_cached(0)" >> cached.txt
  psql -w -q -c "drop extension if exists plpython3u cascade" -c "drop table wb_t1" 2>/dev/null
  echo "what is left:" >> cached.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'wb#_%' escape '#') as lab_functions, (select count(*) from pg_class where relname like 'wb#_%' escape '#') as lab_relations from pg_language" >> cached.txt
checks:
  - name: "three shapes that return rows"
    run: cd /home/learner/lab/py-rows && test -s shapes.txt && cat shapes.txt
    expect: |
      a list:
      10
      20
      30
      a generator:
      create function wb_gen(n int) returns setof int language plpython3u as $x$
        for i in range(1, n + 1):
          yield i * i
      $x$;
      1
      4
      9
      16
      the plan for a call to it:
             QUERY PLAN        
      -------------------------
       Function Scan on wb_gen
      (1 row)

      a table of output columns:
       k | v 
      ---+---
       c | 3
       d | 4
      (2 rows)
  - name: "the empty result that is an error"
    run: cd /home/learner/lab/py-rows && test -s empty.txt && cat empty.txt
    expect: |
      the body with three ways out:
      create function wb_empty(which text) returns setof int language plpython3u as $x$
        if which == "list":
          return []
        if which == "none":
          return None
        return iter([])
      $x$;
      an empty list:
      0
      an empty iterator:
      0
      returning None:
      ERROR:  returned object cannot be iterated
      DETAIL:  PL/Python set-returning functions must return an iterable object.
      CONTEXT:  PL/Python function "wb_empty"
      exit 1
  - name: "what a query gives back"
    run: cd /home/learner/lab/py-rows && test -s query.txt && cat query.txt
    expect: |
      what the result object answers:
      type PLyResult
      nrows 3
      status 5
      colnames ['id', 'note']
      coltypes [23, 25]
      row 1 is one
      row 2 is two
      row 3 is three
      a prepared plan with a placeholder:
      rows 2
      two
      three
      a row limit:
      rows 2
      id 1
      id 2
  - name: "a plan cached across calls"
    run: cd /home/learner/lab/py-rows && test -s cached.txt && cat cached.txt
    expect: |
      two calls in one session:
      prepared in this call
      count 3
      calls this session 1
      taken from the function dictionary
      count 2
      calls this session 2
      the first call in a new session:
      prepared in this call
      count 3
      calls this session 1
      what is left:
      4|0|0
```

```task
id: p-py-errors
title: "Messages, errors, a trigger and what the others do"
folder: /home/learner/lab/py-errors
timeout: 300
setup: |
  mkdir -p /home/learner/lab/py-errors
  rm -f /home/learner/lab/py-errors/raised.txt /home/learner/lab/py-errors/caught.txt /home/learner/lab/py-errors/trigger.txt /home/learner/lab/py-errors/others.txt
goal: |
  Raise, catch and roll back, write a trigger in Python, then ask the other two
  engines the same question.

  1. `raised.txt` -- the three message levels a body can print, the result the
     same call returned, an error raised on purpose with its hint and traceback,
     and an error nobody chose, both with their exit statuses
  2. `caught.txt` -- the class and the SQLSTATE of a caught failure with the line
     that proves the body carried on, and a body whose inner work is rolled back
     by a subtransaction with the rows it leaves
  3. `trigger.txt` -- the keys of the trigger dictionary and the event it
     describes, a row modified and a row skipped with their tags, and what the
     table holds afterwards
  4. `others.txt` -- the two bodies the validator refuses, a procedure in the
     same language with its kind, what MySQL says about another language and what
     it accepts instead, what a Python program does to SQLite, and nothing left
     behind
hints:
  - 'A block producing both messages and rows interleaves them unpredictably, so run the call twice and keep one stream each time.'
  - 'The exception class that arrives is a subclass named after the SQL condition rather than the class the body catches.'
  - 'A Python trigger function returns a word rather than a row, and the row itself is changed through the trigger dictionary.'
  - 'A function registered on a SQLite connection is a property of that connection, so open a second one to prove it.'
solution: |
  cd /home/learner/lab/py-errors
  rm -f raised.txt caught.txt trigger.txt others.txt msg.sql rai.sql cau.sql sub.sql trg.sql bad.sql ind.sql prc.sql wc.py wc.db
  psql -w -q -c "drop extension if exists plpython3u cascade" 2>/dev/null
  psql -w -q -c "drop table if exists wc_t1, wc_log" 2>/dev/null
  psql -w -q -c "create extension plpython3u"
  psql -w -q -c "create table wc_t1 (id int primary key, note text)"
  psql -w -q -c "create table wc_log (id int, what text)"
  psql -w -q -c "insert into wc_t1 values (1, 'one')"
  cat > msg.sql <<'WC1'
  create function wc_messages() returns int language plpython3u as $x$
    plpy.info("an info line")
    plpy.notice("a notice line")
    plpy.warning("a warning line")
    return 1
  $x$;
  WC1
  cat > rai.sql <<'WC2'
  create function wc_raising(a int) returns int language plpython3u as $x$
    if a < 0:
      plpy.error("a is negative", hint = "pass something above zero")
    return a
  $x$;
  WC2
  cat > cau.sql <<'WC3'
  create function wc_caught() returns setof text language plpython3u as $x$
    out = []
    try:
      plpy.execute("select 1 / 0")
    except plpy.SPIError as e:
      out.append("caught %s" % type(e).__name__)
      out.append("sqlstate %s" % e.sqlstate)
    out.append("still running")
    return out
  $x$;
  WC3
  cat > sub.sql <<'WC4'
  create function wc_subtx() returns setof text language plpython3u as $x$
    out = []
    plpy.execute("insert into wc_log values (1, 'kept')")
    try:
      with plpy.subtransaction():
        plpy.execute("insert into wc_log values (2, 'rolled back')")
        plpy.execute("select 1 / 0")
    except plpy.SPIError:
      out.append("the inner block was rolled back")
    r = plpy.execute("select id, what from wc_log order by id")
    for row in r:
      out.append("row %d is %s" % (row["id"], row["what"]))
    return out
  $x$;
  WC4
  cat > trg.sql <<'WC5'
  create function wc_trig() returns trigger language plpython3u as $x$
    keys = [k for k in sorted(TD.keys()) if k not in ("args", "relid", "old", "new")]
    plpy.notice("keys %s" % keys)
    plpy.notice("event %s when %s level %s name %s table %s" %
                (TD["event"], TD["when"], TD["level"], TD["name"], TD["table_name"]))
    if TD["new"]["note"] == "skip me":
      return "SKIP"
    TD["new"]["note"] = TD["new"]["note"].upper()
    return "MODIFY"
  $x$;
  WC5
  cat > bad.sql <<'WC6'
  create function wc_bad() returns int language plpython3u as $x$
    return 1 +
  $x$;
  WC6
  cat > ind.sql <<'WC7'
  create function wc_indent() returns int language plpython3u as $x$
    a = 1
      b = 2
    return a
  $x$;
  WC7
  cat > prc.sql <<'WC8'
  create procedure wc_proc(n int) language plpython3u as $x$
    plpy.execute("insert into wc_log values (%d, 'from a procedure')" % n)
  $x$;
  WC8
  cat > wc.py <<'WC9'
  import sqlite3

  con = sqlite3.connect("wc.db")
  print("functions before: %d" %
        con.execute("select count(*) from pragma_function_list").fetchone()[0])


  def shout(s):
      return s.upper()


  con.create_function("shout", 1, shout)
  print("functions after: %d" %
        con.execute("select count(*) from pragma_function_list").fetchone()[0])
  print("it runs inside the engine: %s" %
        con.execute("select shout('lab')").fetchone()[0])
  con.close()

  con2 = sqlite3.connect("wc.db")
  try:
      con2.execute("select shout('gone')").fetchone()
  except sqlite3.OperationalError as e:
      print("a new connection: %s" % e)
  con2.close()
  WC9
  psql -w -q -d learner -c "$(cat msg.sql)"
  psql -w -q -d learner -c "$(cat rai.sql)"
  psql -w -q -d learner -c "$(cat cau.sql)"
  psql -w -q -d learner -c "$(cat sub.sql)"
  psql -w -q -d learner -c "$(cat trg.sql)"
  psql -w -q -d learner -c "create function wc_boom(a int) returns int language plpython3u as 'return 100 // a'"
  echo "the three message levels:" > raised.txt
  psql -w -d learner -c "select wc_messages()" > /dev/null 2>> raised.txt
  echo "the result the same call returned:" >> raised.txt
  psql -w -d learner -tAc "select wc_messages()" 2>/dev/null >> raised.txt
  echo "an error raised on purpose:" >> raised.txt
  psql -w -d learner -c "select wc_raising(-1)" >> raised.txt 2>&1
  echo "exit $?" >> raised.txt
  echo "an error nobody chose:" >> raised.txt
  psql -w -d learner -c "select wc_boom(0)" >> raised.txt 2>&1
  echo "exit $?" >> raised.txt
  echo "a failure from a query, caught:" > caught.txt
  psql -w -d learner -tAc "select * from wc_caught()" >> caught.txt
  echo "the body that needs a subtransaction:" >> caught.txt
  cat sub.sql >> caught.txt
  echo "what it leaves behind:" >> caught.txt
  psql -w -d learner -tAc "select * from wc_subtx()" >> caught.txt
  echo "the trigger function and the trigger:" > trigger.txt
  psql -w -d learner -c "create trigger wc_tr1 before insert on wc_t1 for each row execute function wc_trig()" >> trigger.txt 2>&1
  echo "a row that is modified:" >> trigger.txt
  psql -w -d learner -c "insert into wc_t1 values (2, 'two')" >> trigger.txt 2>&1
  echo "a row that is skipped:" >> trigger.txt
  psql -w -d learner -c "insert into wc_t1 values (3, 'skip me')" >> trigger.txt 2>&1
  echo "what the table holds:" >> trigger.txt
  psql -w -d learner -tA -F '|' -c "select id, note from wc_t1 order by id" >> trigger.txt
  psql -w -q -c "drop trigger wc_tr1 on wc_t1" 2>/dev/null
  echo "the body the validator refuses:" > others.txt
  cat bad.sql >> others.txt
  psql -w -d learner -c "$(cat bad.sql)" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "and the one it refuses for its indentation:" >> others.txt
  psql -w -d learner -c "$(cat ind.sql)" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  echo "a procedure in the same language:" >> others.txt
  psql -w -d learner -q -c "$(cat prc.sql)"
  psql -w -d learner -c "call wc_proc(9)" >> others.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select proname, prokind, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('wc_proc', 'wc_boom') order by proname" >> others.txt
  echo "what MySQL says about another language:" >> others.txt
  mysql learner -e "drop function if exists wc_m1; create function wc_m1(a int) returns int language python deterministic return a" >> others.txt 2>&1
  echo "exit $?" >> others.txt
  mysql learner -e "drop function if exists wc_m1; create function wc_m1(a int) returns int deterministic return a + 1; select wc_m1(2) as two_plus_one" >> others.txt 2>&1
  mysql learner -e "drop function if exists wc_m1"
  echo "what SQLite does instead:" >> others.txt
  python3 wc.py >> others.txt 2>&1
  psql -w -q -c "drop extension if exists plpython3u cascade" -c "drop table wc_t1, wc_log" 2>/dev/null
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'wc#_%' escape '#') as lab_functions, (select count(*) from pg_class where relname like 'wc#_%' escape '#') as lab_relations from pg_language" >> others.txt
checks:
  - name: "three levels and two errors"
    run: cd /home/learner/lab/py-errors && test -s raised.txt && cat raised.txt
    expect: |
      the three message levels:
      INFO:  an info line
      NOTICE:  a notice line
      WARNING:  a warning line
      the result the same call returned:
      1
      an error raised on purpose:
      ERROR:  plpy.Error: a is negative
      HINT:  pass something above zero
      CONTEXT:  Traceback (most recent call last):
        PL/Python function "wc_raising", line 3, in <module>
          plpy.error("a is negative", hint = "pass something above zero")
      PL/Python function "wc_raising"
      exit 1
      an error nobody chose:
      ERROR:  ZeroDivisionError: division by zero
      CONTEXT:  Traceback (most recent call last):
        PL/Python function "wc_boom", line 1, in <module>
          return 100 // a
      PL/Python function "wc_boom"
      exit 1
  - name: "caught, and rolled back"
    run: cd /home/learner/lab/py-errors && test -s caught.txt && cat caught.txt
    expect: |
      a failure from a query, caught:
      caught DivisionByZero
      sqlstate 22012
      still running
      the body that needs a subtransaction:
      create function wc_subtx() returns setof text language plpython3u as $x$
        out = []
        plpy.execute("insert into wc_log values (1, 'kept')")
        try:
          with plpy.subtransaction():
            plpy.execute("insert into wc_log values (2, 'rolled back')")
            plpy.execute("select 1 / 0")
        except plpy.SPIError:
          out.append("the inner block was rolled back")
        r = plpy.execute("select id, what from wc_log order by id")
        for row in r:
          out.append("row %d is %s" % (row["id"], row["what"]))
        return out
      $x$;
      what it leaves behind:
      the inner block was rolled back
      row 1 is kept
  - name: "a trigger written in Python"
    run: cd /home/learner/lab/py-errors && test -s trigger.txt && cat trigger.txt
    expect: |
      the trigger function and the trigger:
      CREATE TRIGGER
      a row that is modified:
      NOTICE:  keys ['event', 'level', 'name', 'table_name', 'table_schema', 'when']
      NOTICE:  event INSERT when BEFORE level ROW name wc_tr1 table wc_t1
      INSERT 0 1
      a row that is skipped:
      NOTICE:  keys ['event', 'level', 'name', 'table_name', 'table_schema', 'when']
      NOTICE:  event INSERT when BEFORE level ROW name wc_tr1 table wc_t1
      INSERT 0 0
      what the table holds:
      1|one
      2|TWO
  - name: "the validator, a procedure and the other engines"
    run: cd /home/learner/lab/py-errors && test -s others.txt && cat others.txt
    expect: |
      the body the validator refuses:
      create function wc_bad() returns int language plpython3u as $x$
        return 1 +
      $x$;
      ERROR:  could not compile PL/Python function "wc_bad"
      DETAIL:  SyntaxError: invalid syntax (<string>, line 3)
      exit 1
      and the one it refuses for its indentation:
      ERROR:  could not compile PL/Python function "wc_indent"
      DETAIL:  IndentationError: unexpected indent (<string>, line 4)
      exit 1
      a procedure in the same language:
      CALL
      wc_boom|f|plpython3u
      wc_proc|p|plpython3u
      what MySQL says about another language:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
      exit 1
      two_plus_one
      3
      what SQLite does instead:
      functions before: 172
      functions after: 173
      it runs inside the engine: LAB
      a new connection: no such function: shout
      what is left:
      4|0|0
```
