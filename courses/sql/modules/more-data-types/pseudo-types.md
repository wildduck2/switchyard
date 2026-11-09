---
id: pseudo-types
title: Pseudo-types
summary: "The types a function may declare and no column may hold: the polymorphic family that lets one function serve every type, why anyelement refuses an integer beside a numeric and anycompatible does not, the record a caller has to describe, void, trigger and the handler types, the unknown type a bare literal starts as, and tsvector and tsquery, the two text search types, which normalize nothing by themselves."
minutes: 30
objectives:
  - List the pseudo-types and say why none of them can be the type of a column
  - Write a polymorphic function with anyelement and anyarray, and predict the type it returns
  - Explain why anyelement refuses an integer and a numeric together and anycompatible accepts them
  - Call a function that returns record with a column definition list
  - Recognise void, trigger, cstring, internal, "any" and the handler types in a function's signature
  - Say what type a bare string literal has before anything resolves it
  - Write tsvector and tsquery values, and explain why raw values match differently from to_tsvector output
sources:
  - title: "PostgreSQL pseudo-types"
    url: https://www.postgresql.org/docs/18/datatype-pseudo.html
  - title: "PostgreSQL polymorphic types"
    url: https://www.postgresql.org/docs/18/extend-type-system.html
  - title: "PostgreSQL text search types"
    url: https://www.postgresql.org/docs/18/datatype-textsearch.html
resources:
  - title: "PostgreSQL text search functions and operators"
    url: https://www.postgresql.org/docs/18/functions-textsearch.html
    kind: reference
    note: "to_tsvector, to_tsquery, the match operator and the rest, which the text search module uses in full."
  - title: "SQLite FTS5"
    url: https://sqlite.org/fts5.html
    kind: reference
    note: "SQLite's full text search: a virtual table with a query syntax and tokenizers of its own."
---

## Types no column can have

```console runnable
$ psql -tAc "SELECT typname FROM pg_type WHERE typtype = 'p' ORDER BY typname"
_record
any
anyarray
anycompatible
anycompatiblearray
anycompatiblemultirange
anycompatiblenonarray
anycompatiblerange
anyelement
anyenum
anymultirange
anynonarray
anyrange
cstring
event_trigger
fdw_handler
index_am_handler
internal
language_handler
pg_ddl_command
record
table_am_handler
trigger
tsm_handler
unknown
void
```

A pseudo-type is a row in `pg_type` with a `typtype` of `p`. It exists for function signatures: a function may take one or return one, but no value of the type is ever stored. `_record` is the array form of `record`.

```console runnable
$ psql -c "CREATE TABLE p (a anyelement)"
ERROR:  column "a" has pseudo-type anyelement
```

## One function for every type

```console runnable
$ psql -c "CREATE FUNCTION first_of(a anyelement, b anyelement) RETURNS anyelement LANGUAGE sql AS 'SELECT coalesce(a, b)'"
CREATE FUNCTION

$ psql -tAc "SELECT first_of(1, 2), first_of(NULL::text, 'y'), pg_typeof(first_of(1.5, 2.5))"
1|y|numeric
```

`anyelement` stands for any one type, decided at each call from the arguments: `integer` in the first call, `text` in the second and `numeric` in the third, and the result has the same type. That is a polymorphic function, written once and usable with every type. Every argument declared `anyelement` must have the type the call decided.

```console runnable
$ psql -tAc "SELECT first_of(1, 2.5)"
ERROR:  function first_of(integer, numeric) does not exist
LINE 1: SELECT first_of(1, 2.5)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT first_of(1, 'x')"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: SELECT first_of(1, 'x')
                           ^

$ psql -tAc "SELECT first_of('a', 'b')"
ERROR:  could not determine polymorphic type because input has type unknown
```

An integer and a numeric are two different types, so no single type fits both and no function matches. A quoted literal takes whatever type the other argument decided, so `'x'` has to be an integer and is not one. Two quoted literals decide nothing at all: their type is `unknown`, which comes back later in this lesson.

```console runnable
$ psql -c "CREATE FUNCTION first_of2(a anycompatible, b anycompatible) RETURNS anycompatible LANGUAGE sql AS 'SELECT coalesce(a, b)'"
CREATE FUNCTION

$ psql -tAc "SELECT first_of2(1, 2.5), pg_typeof(first_of2(1, 2.5)), first_of2(NULL, 2.5)"
1|numeric|2.5

$ psql -tAc "SELECT first_of2(1, 'x'::text)"
ERROR:  function first_of2(integer, text) does not exist
LINE 1: SELECT first_of2(1, 'x'::text)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

`anycompatible` resolves its arguments the way a `CASE` or a `UNION` does: it finds a common type the others can be cast to implicitly, `numeric` for an integer and a numeric, and casts them to it. Types with no common type, such as `integer` and `text`, are still refused.

```console runnable
$ psql -tAc "SELECT oid::regprocedure FROM pg_proc WHERE proname IN ('array_append', 'array_cat', 'array_position') ORDER BY oid::regprocedure::text"
array_append(anycompatiblearray,anycompatible)
array_cat(anycompatiblearray,anycompatiblearray)
array_position(anycompatiblearray,anycompatible)
array_position(anycompatiblearray,anycompatible,integer)

$ psql -tAc "SELECT array_append(ARRAY[1, 2], 2.5), pg_typeof(array_append(ARRAY[1, 2], 2.5))"
{1,2,2.5}|numeric[]
```

The built-in array functions are declared this way, which is why appending a numeric to an integer array works and gives a numeric array.

## Arrays, ranges and their elements

```console runnable
$ psql -c "CREATE FUNCTION last_of(a anyarray) RETURNS anyelement LANGUAGE sql AS 'SELECT a[array_upper(a, 1)]'"
CREATE FUNCTION

$ psql -tAc "SELECT last_of(ARRAY[1,2,3]), last_of(ARRAY['x','y']), pg_typeof(last_of(ARRAY[1.5]))"
3|y|numeric
```

The polymorphic types in one call are tied to each other. When `anyarray` is an integer array, `anyelement` is `integer`, which is how a function takes an array and returns one of its elements, whatever the element type.

```console runnable
$ psql -c "CREATE FUNCTION lower_of(r anyrange) RETURNS anyelement LANGUAGE sql AS 'SELECT lower(r)'"
CREATE FUNCTION

$ psql -tAc "SELECT lower_of(int4range(1, 5)), lower_of(daterange('2026-01-01', '2026-02-01')), pg_typeof(lower_of(numrange(1.5, 2)))"
1|2026-01-01|numeric
```

`anyrange` works the same way, with `anyelement` as the range's subtype, and `anymultirange` does it for multiranges. `anyenum` accepts any enum type and `anynonarray` any type that is not an array. Each has an `anycompatible` counterpart.

```console runnable
$ psql -c "CREATE FUNCTION bad(a int) RETURNS anyelement LANGUAGE sql AS 'SELECT a'"
ERROR:  cannot determine result data type
DETAIL:  A result of type anyelement requires at least one input of type anyelement, anyarray, anynonarray, anyenum, anyrange, or anymultirange.
```

A polymorphic result needs a polymorphic argument to decide it, because the result type is worked out from the call, before the function runs.

## A record the caller describes

```console runnable
$ psql -c "CREATE FUNCTION pair() RETURNS record LANGUAGE sql AS 'SELECT 1, ''a''::text'"
CREATE FUNCTION

$ psql -tAc "SELECT pair(), pg_typeof(pair())"
(1,a)|record

$ psql -tAc "SELECT * FROM pair()"
ERROR:  a column definition list is required for functions returning "record"
LINE 1: SELECT * FROM pair()
                      ^

$ psql -tAc "SELECT * FROM pair() AS t(n int, s text)"
1|a

$ psql -tAc "SELECT * FROM pair() AS t(n int, s int)"
ERROR:  return type mismatch in function declared to return record
DETAIL:  Final statement returns text instead of integer at column 2.
CONTEXT:  SQL function "pair" statement 1
```

`record` is a row whose columns are not declared. In the select list it is one composite value, printed as a row. In `FROM` the planner needs the names and types of the columns before the function runs, so the caller supplies them in a column definition list, and what the function returns is checked against it.

```console runnable
$ psql -tAc "SELECT * FROM json_to_record('{\"a\":1,\"b\":\"x\"}') AS t(a int, b text)"
1|x
```

Built-in functions that build rows from data, such as `json_to_record`, return `record` for the same reason: only the caller knows which fields it wants and what types they should be.

## Signatures that are not for calling

```console runnable
$ psql -tAc "SELECT pg_typeof(pg_sleep(0)), pg_sleep(0) IS NULL"
void|f
```

`void` is the result type of a function called for what it does, such as `pg_sleep`. A void result is not null; it is a value with nothing in it, and it prints as an empty line.

```console runnable
$ psql -c "CREATE FUNCTION trig() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RETURN NEW; END'"
CREATE FUNCTION

$ psql -tAc "SELECT trig()"
ERROR:  trigger functions can only be called as triggers
CONTEXT:  compilation of PL/pgSQL function "trig" near line 1
```

A function returning `trigger` runs only as a trigger, and `event_trigger` is the same for event triggers. They are the subjects of [[triggers]] and [[event-triggers-and-rules]], and `pg_ddl_command` is how a DDL command is handed to an event trigger.

```console runnable
$ psql -tAc "SELECT 'int4in'::regproc::regprocedure, 'int4out'::regproc::regprocedure, 'int4recv'::regproc::regprocedure"
int4in(cstring)|int4out(integer)|int4recv(internal)

$ psql -tAc "SELECT int4in('42'), pg_typeof(int4in('42'))"
42|integer

$ psql -tAc "SELECT int4recv(NULL)"
ERROR:  function int4recv(unknown) does not exist
LINE 1: SELECT int4recv(NULL)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

`cstring` is a C string, the type of the text a type's input function reads and its output function writes, and an input function can even be called from SQL. `internal` is a pointer into the server's memory: a function with an `internal` argument is written in C and called by the server itself, here to read the binary format, and SQL has no value of that type to pass it, so the call finds no function.

```console runnable
$ psql -tAc "SELECT oid::regprocedure FROM pg_proc WHERE proname IN ('concat', 'num_nulls', 'format') ORDER BY oid::regprocedure::text"
concat("any")
format(text)
format(text,"any")
num_nulls("any")

$ psql -tAc "SELECT num_nulls(1, NULL, 'x'::text, NULL), concat(1, 'a', 2.5, NULL, true)"
2|1a2.5t

$ psql -c "CREATE FUNCTION anyf(a \"any\") RETURNS int LANGUAGE sql AS 'SELECT 1'"
ERROR:  SQL functions cannot have arguments of type "any"
```

`"any"` is quoted because `any` is a reserved word. Unlike `anyelement`, it lets every argument have a type of its own, and declared variadic it takes any number of them. Only a function written in C can declare it: SQL refuses it, and so does PL/pgSQL.

```console runnable
$ psql -tAc "SELECT lanname, lanplcallfoid::regprocedure, (SELECT prorettype::regtype FROM pg_proc WHERE oid = lanplcallfoid) FROM pg_language WHERE lanplcallfoid <> 0 ORDER BY 1"
plpgsql|plpgsql_call_handler()|language_handler

$ psql -tAc "SELECT amname, amtype, amhandler::regprocedure, (SELECT prorettype::regtype FROM pg_proc WHERE oid = amhandler) FROM pg_am ORDER BY amtype, amname"
brin|i|brinhandler(internal)|index_am_handler
btree|i|bthandler(internal)|index_am_handler
gin|i|ginhandler(internal)|index_am_handler
gist|i|gisthandler(internal)|index_am_handler
hash|i|hashhandler(internal)|index_am_handler
spgist|i|spghandler(internal)|index_am_handler
heap|t|heap_tableam_handler(internal)|table_am_handler

$ psql -tAc "SELECT oid::regprocedure FROM pg_proc WHERE prorettype = 'tsm_handler'::regtype AND proname <> 'tsm_handler_in' ORDER BY oid::regprocedure::text"
bernoulli(internal)
system(internal)
```

The handler types mark the functions that plug an implementation into the server. `language_handler` is for a procedural language, `index_am_handler` and `table_am_handler` for index and table access methods, `fdw_handler` for a foreign data wrapper, and `tsm_handler` for a `TABLESAMPLE` method, `bernoulli` and `system` being the two built in. A language handler is called to run every function written in its language, and the others return the table of C functions that implements the method, so all of them are written in C.

## The type of a bare literal

```console runnable
$ psql -tAc "SELECT pg_typeof('abc'), pg_typeof('abc'::text), pg_typeof(NULL)"
unknown|text|unknown
```

A quoted literal has no type until its context gives it one: the column it is inserted into, the other operand of an operator, the parameter of a function. Left alone it is `unknown`, and so is a bare `NULL`.

```console runnable
$ psql -q -c "CREATE TABLE u AS SELECT 'abc' AS c, NULL AS d"

$ psql -tAc "SELECT attname, format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'u'::regclass AND attnum > 0 ORDER BY attnum"
c|text
d|text
```

When nothing decides, as in a table created from a query, an `unknown` becomes `text`. How the decision is made everywhere else is the subject of [[type-conversion]].

## Two types for text search

```console runnable
$ psql -tAc "SELECT 'a fat cat sat on a mat and ate a fat rat'::tsvector"
'a' 'and' 'ate' 'cat' 'fat' 'mat' 'on' 'rat' 'sat'

$ psql -tAc "SELECT 'fat:2 cat:3 a:1'::tsvector, 'fat:2A,4 rat:5B'::tsvector, pg_typeof('fat'::tsvector)"
'a':1 'cat':3 'fat':2|'fat':2A,4 'rat':5B|tsvector
```

A `tsvector` is a sorted list of distinct lexemes, the normalized words a document is searched by, each with its positions in the document if they are known and a weight from A to D, where D, the default, is not printed. The cast does nothing more than sort and remove duplicates: `a` and `and` are kept, and `fat` appears once.

```console runnable
$ psql -tAc "SELECT to_tsvector('english', 'The fat cats sat on the mats')"
'cat':3 'fat':2 'mat':7 'sat':4
```

`to_tsvector` is what normalizes. It splits the text into words, drops stop words such as `the` and `on`, reduces each remaining word to its stem with the `english` configuration, `cats` to `cat` and `mats` to `mat`, and records where each one was. The positions still count the words it dropped.

```console runnable
$ psql -tAc "SELECT 'fat & rat'::tsquery, 'fat & (rat | cat)'::tsquery, 'fat <-> rat'::tsquery, 'super:*'::tsquery"
'fat' & 'rat'|'fat' & ( 'rat' | 'cat' )|'fat' <-> 'rat'|'super':*
```

A `tsquery` is a condition on lexemes: `&` for and, `|` for or, `<->` for followed by, `:*` for a prefix, and an exclamation mark for not, which the commands here leave out because an interactive zsh reads it as history expansion even inside double quotes.

```console runnable
$ psql -tAc "SELECT to_tsquery('english', 'fat & cats'), plainto_tsquery('english', 'The fat cats'), websearch_to_tsquery('english', '\"fat cat\" or rat -dog')"
'fat' & 'cat'|'fat' & 'cat'|'fat' <-> 'cat' | 'rat' & !'dog'
```

`to_tsquery` normalizes each word of a query the way `to_tsvector` normalizes a document. `plainto_tsquery` takes plain text and joins its words with and, and `websearch_to_tsquery` reads what people type into a search box: quotes for a phrase, `or`, and a minus for not.

```console runnable
$ psql -tAc "SELECT 'fat cats'::tsvector @@ 'cat'::tsquery, to_tsvector('english', 'fat cats') @@ to_tsquery('english', 'cat'), to_tsvector('english', 'The fat cats sat') @@ to_tsquery('english', 'cat & fat')"
f|t|t
```

`@@` matches a `tsvector` against a `tsquery`. The first match is false because neither side was normalized: the lexeme is `cats` and the query asks for `cat`. The types store what they are given and only the functions apply a language's rules, so both sides have to go through the same configuration.

```console runnable
$ psql -tAc "SELECT to_tsvector('english', 'fat rats') @@ 'fat <-> rat'::tsquery, to_tsvector('english', 'rats fat') @@ 'fat <-> rat'::tsquery, to_tsvector('english', 'superman') @@ 'super:*'::tsquery"
t|f|t

$ psql -tAc "SELECT to_tsvector('english', 'the cat') @@ to_tsquery('english', 'the')"
NOTICE:  text-search query contains only stop words or doesn't contain lexemes, ignored
f
```

The positions are what `<->` uses: `fat` has to be immediately followed by `rat`. `super:*` matches any lexeme that starts with `super`. A query made only of stop words normalizes to nothing and matches nothing, with a notice to say so. Indexes, ranking and configurations are the subject of [[text-search]].

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE VIRTUAL TABLE docs USING fts5(body); INSERT INTO docs VALUES ('a fat cat sat on a mat'), ('the rat ate'); SELECT body FROM docs WHERE docs MATCH 'fat AND cat'; SELECT count(*) FROM docs WHERE docs MATCH 'cats';"
a fat cat sat on a mat
0

$ sqlite3 ":memory:" "CREATE VIRTUAL TABLE docs USING fts5(body, tokenize = 'porter'); INSERT INTO docs VALUES ('the fat cats sat'); SELECT body FROM docs WHERE docs MATCH 'cat';"
the fat cats sat
```

SQLite has no pseudo-types, and needs none: any value can be passed to any function, and a function written in C checks what it was given. Full text search is a virtual table, FTS5, with a query syntax of its own, and it does no stemming unless a tokenizer such as `porter` is asked for.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS ft; CREATE TABLE ft (body text, FULLTEXT (body)); INSERT INTO ft VALUES ('a fat cat sat on a mat'), ('the rat ate'), ('fat rats'); SELECT body FROM ft WHERE MATCH(body) AGAINST ('+fat +cat' IN BOOLEAN MODE); SELECT count(*) FROM ft WHERE MATCH(body) AGAINST ('cats' IN BOOLEAN MODE); DROP TABLE ft"
a fat cat sat on a mat
0
```

MySQL's stored functions have fixed parameter types, with nothing like `anyelement`. Full text search is an index type, `FULLTEXT`, queried with `MATCH ... AGAINST`, and its parser does not stem either: `cats` does not find `cat`.

```quiz
id: pseudo-anyelement-anycompatible
question: first_of(a anyelement, b anyelement) is called as first_of(1, 2.5). What happens?
options:
  - text: No function matches, because both arguments must have one type and integer is not numeric
    correct: true
  - It returns 1, cast to numeric
  - It returns 1 as an integer, since the first argument decides
  - It raises an invalid input syntax error for 2.5
explain: anyelement needs identical types. Declared with anycompatible instead, the call finds the common type numeric and returns 1 as a numeric.
```

```quiz
id: pseudo-record-list
question: Why does SELECT * FROM pair() fail when pair returns record?
options:
  - text: In FROM, the names and types of the columns must be known before the function runs, so a column definition list has to give them
    correct: true
  - Because a function returning record can only be called in the select list
  - Because record values cannot have more than one column
  - Because pair has no arguments to decide its type from
explain: SELECT * FROM pair() AS t(n int, s text) works, and the list is checked against what the function actually returns.
```

```quiz
id: pseudo-unknown
question: What is the type of the literal 'abc' when nothing around it decides?
options:
  - text: unknown, which becomes text if nothing else resolves it, as in CREATE TABLE AS
    correct: true
  - text, from the moment it is written
  - varchar, sized to its length
  - name, the type of identifiers
explain: pg_typeof('abc') is unknown. Two unknown literals passed to an anyelement function cannot decide its type, which is the error the lesson showed.
```

```quiz
id: pseudo-tsvector-raw
question: Why is 'fat cats'::tsvector @@ 'cat'::tsquery false?
options:
  - text: The cast does not normalize, so the lexeme is cats, and only to_tsvector would stem it to cat
    correct: true
  - Because @@ needs a configuration name as a third argument
  - Because a tsvector cast drops words shorter than four letters
  - Because cat must be written with a prefix marker
explain: to_tsvector('english', 'fat cats') @@ to_tsquery('english', 'cat') is true, since both sides went through the same configuration.
```

```mistakes
- **Declaring a column with a pseudo-type.** They exist only in function signatures.
- **Expecting anyelement to take an integer and a numeric together.** Use anycompatible, which finds a common type.
- **Passing two bare literals to a polymorphic function.** Nothing decides the type; cast one of them.
- **Returning anyelement from a function with no polymorphic argument.** The result type is decided from the arguments.
- **Selecting from a function returning record without a column list.** Give the names and types in the AS clause.
- **Treating a void result as null.** It is not null, only empty.
- **Calling a trigger function directly.** It runs only as a trigger.
- **Casting text to tsvector and expecting normalized words.** Only to_tsvector applies a language's rules.
- **Normalizing one side of @@ and not the other.** Put both through the same configuration.
```

## Practice

```task
id: pseudo-one-function-every-type
title: One function for every type
goal: |
  The button below empties the working folder and drops the three functions if they are there.

  Create `first_of(a anyelement, b anyelement)` and `first_of2(a anycompatible, b anycompatible)`, each returning the first argument that is not null, and `last_of(a anyarray)`, returning the last element. Then write four files, as bare lines with no headers:

  - `same.txt`: one line, pipe separated, `first_of` of 1 and 2, of a null text and `y`, and the type of `first_of` of 1.5 and 2.5.
  - `mixed.txt`: one line, the count of lines saying the function does not exist, from `first_of` of 1 and 2.5.
  - `compatible.txt`: one line, pipe separated, `first_of2` of 1 and 2.5, and its type.
  - `last.txt`: one line, pipe separated, `last_of` of the arrays 1, 2, 3 and `x`, `y`.
folder: /home/learner/lab/more-data-types/pseudo-poly
setup: |
  mkdir -p /home/learner/lab/more-data-types/pseudo-poly
  rm -f /home/learner/lab/more-data-types/pseudo-poly/*.txt
  psql -q -c "DROP FUNCTION IF EXISTS first_of(anyelement, anyelement), first_of2(anycompatible, anycompatible), last_of(anyarray)"
hints:
  - 'A LANGUAGE sql function can return coalesce(a, b).'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'array_upper(a, 1) is the last subscript of a one-dimensional array.'
checks:
  - name: One type per call
    run: cd /home/learner/lab/more-data-types/pseudo-poly && test -s same.txt && cat same.txt
    expect: "1|y|numeric"
  - name: Two types do not fit anyelement
    run: cd /home/learner/lab/more-data-types/pseudo-poly && test -s mixed.txt && cat mixed.txt
    expect: "1"
  - name: A common type for anycompatible
    run: cd /home/learner/lab/more-data-types/pseudo-poly && test -s compatible.txt && cat compatible.txt
    expect: "1|numeric"
  - name: An element of any array
    run: cd /home/learner/lab/more-data-types/pseudo-poly && test -s last.txt && cat last.txt
    expect: "3|y"
solution: |
  cd ~/lab/more-data-types/pseudo-poly
  psql -c "CREATE FUNCTION first_of(a anyelement, b anyelement) RETURNS anyelement LANGUAGE sql AS 'SELECT coalesce(a, b)'"
  psql -c "CREATE FUNCTION first_of2(a anycompatible, b anycompatible) RETURNS anycompatible LANGUAGE sql AS 'SELECT coalesce(a, b)'"
  psql -c "CREATE FUNCTION last_of(a anyarray) RETURNS anyelement LANGUAGE sql AS 'SELECT a[array_upper(a, 1)]'"
  psql -tAc "SELECT first_of(1, 2), first_of(NULL::text, 'y'), pg_typeof(first_of(1.5, 2.5))" > same.txt
  psql -tAc "SELECT first_of(1, 2.5)" 2>&1 | grep -c 'does not exist' > mixed.txt
  psql -tAc "SELECT first_of2(1, 2.5), pg_typeof(first_of2(1, 2.5))" > compatible.txt
  psql -tAc "SELECT last_of(ARRAY[1,2,3]), last_of(ARRAY['x','y'])" > last.txt
  cat same.txt mixed.txt compatible.txt last.txt
```

```task
id: pseudo-records-and-literals
title: Records and literals
goal: |
  The button below empties the working folder and drops the function `pair` if it is there.

  Create `pair()`, returning a `record` of the integer 1 and the text `a`. Then write four files, as bare lines with no headers:

  - `record.txt`: one line, every column of `pair()` read in `FROM` with the columns `n int` and `s text`.
  - `nolist.txt`: one line, the count of lines saying a column definition list is required, from selecting every column of `pair()` without one.
  - `json.txt`: one line, every column of `json_to_record` of the object with `a` set to 1 and `b` set to `x`, read as `a int` and `b text`.
  - `types.txt`: one line, pipe separated, the types of the bare literal `abc`, of a bare `NULL` and of `pg_sleep(0)`.
folder: /home/learner/lab/more-data-types/pseudo-record
setup: |
  mkdir -p /home/learner/lab/more-data-types/pseudo-record
  rm -f /home/learner/lab/more-data-types/pseudo-record/*.txt
  psql -q -c "DROP FUNCTION IF EXISTS pair()"
hints:
  - 'Inside a single-quoted function body, write a quote as two quotes.'
  - 'The column definition list goes after the function in FROM, as AS t(n int, s text).'
  - 'Inside double quotes, write the double quotes of the JSON as \".'
checks:
  - name: The record, described by the caller
    run: cd /home/learner/lab/more-data-types/pseudo-record && test -s record.txt && cat record.txt
    expect: "1|a"
  - name: Without a list, refused
    run: cd /home/learner/lab/more-data-types/pseudo-record && test -s nolist.txt && cat nolist.txt
    expect: "1"
  - name: A built-in function returning record
    run: cd /home/learner/lab/more-data-types/pseudo-record && test -s json.txt && cat json.txt
    expect: "1|x"
  - name: Two unknowns and a void
    run: cd /home/learner/lab/more-data-types/pseudo-record && test -s types.txt && cat types.txt
    expect: "unknown|unknown|void"
solution: |
  cd ~/lab/more-data-types/pseudo-record
  psql -c "CREATE FUNCTION pair() RETURNS record LANGUAGE sql AS 'SELECT 1, ''a''::text'"
  psql -tAc "SELECT * FROM pair() AS t(n int, s text)" > record.txt
  psql -tAc "SELECT * FROM pair()" 2>&1 | grep -c 'column definition list is required' > nolist.txt
  psql -tAc "SELECT * FROM json_to_record('{\"a\":1,\"b\":\"x\"}') AS t(a int, b text)" > json.txt
  psql -tAc "SELECT pg_typeof('abc'), pg_typeof(NULL), pg_typeof(pg_sleep(0))" > types.txt
  cat record.txt nolist.txt json.txt types.txt
```

```task
id: pseudo-lexemes-and-queries
title: Lexemes and queries
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `vector.txt`: two lines, the text `a fat cat sat on a mat and ate a fat rat` cast to `tsvector`, then `The fat cats sat on the mats` through `to_tsvector` with the `english` configuration.
  - `query.txt`: one line, pipe separated, `to_tsquery` of `fat & cats` and `websearch_to_tsquery` of `"fat cat" or rat -dog`, both with `english`.
  - `match.txt`: one line, pipe separated, whether `fat cats` cast to `tsvector` matches `cat` cast to `tsquery`, and whether the same two match after `to_tsvector` and `to_tsquery` with `english`.
  - `phrase.txt`: one line, pipe separated, whether `fat rats` and then `rats fat`, each through `to_tsvector` with `english`, match the query `fat <-> rat`.
folder: /home/learner/lab/more-data-types/pseudo-ts
setup: |
  mkdir -p /home/learner/lab/more-data-types/pseudo-ts
  rm -f /home/learner/lab/more-data-types/pseudo-ts/*.txt
hints:
  - 'The cast to tsvector only sorts and removes duplicates; to_tsvector stems and drops stop words.'
  - 'Inside double quotes, write the quotes of the phrase as \".'
  - 'The <-> operator needs the second word right after the first.'
checks:
  - name: Raw and normalized
    run: cd /home/learner/lab/more-data-types/pseudo-ts && test -s vector.txt && cat vector.txt
    expect: |
      'a' 'and' 'ate' 'cat' 'fat' 'mat' 'on' 'rat' 'sat'
      'cat':3 'fat':2 'mat':7 'sat':4
  - name: Two ways to write a query
    run: cd /home/learner/lab/more-data-types/pseudo-ts && test -s query.txt && cat query.txt
    expect: "'fat' & 'cat'|'fat' <-> 'cat' | 'rat' & !'dog'"
  - name: Only the normalized pair matches
    run: cd /home/learner/lab/more-data-types/pseudo-ts && test -s match.txt && cat match.txt
    expect: "f|t"
  - name: Order matters to a phrase
    run: cd /home/learner/lab/more-data-types/pseudo-ts && test -s phrase.txt && cat phrase.txt
    expect: "t|f"
solution: |
  cd ~/lab/more-data-types/pseudo-ts
  psql -tAc "SELECT 'a fat cat sat on a mat and ate a fat rat'::tsvector" > vector.txt
  psql -tAc "SELECT to_tsvector('english', 'The fat cats sat on the mats')" >> vector.txt
  psql -tAc "SELECT to_tsquery('english', 'fat & cats'), websearch_to_tsquery('english', '\"fat cat\" or rat -dog')" > query.txt
  psql -tAc "SELECT 'fat cats'::tsvector @@ 'cat'::tsquery, to_tsvector('english', 'fat cats') @@ to_tsquery('english', 'cat')" > match.txt
  psql -tAc "SELECT to_tsvector('english', 'fat rats') @@ 'fat <-> rat'::tsquery, to_tsvector('english', 'rats fat') @@ 'fat <-> rat'::tsquery" > phrase.txt
  cat vector.txt query.txt match.txt phrase.txt
```
