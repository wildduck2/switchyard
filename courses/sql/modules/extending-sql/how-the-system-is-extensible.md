---
id: how-the-system-is-extensible
title: "How the system is extensible"
summary: "The twelve catalog tables that hold the server's types and functions and operators and index methods, and what it means that a type you define gets a row in the same table as integer."
minutes: 40
objectives:
  - "Name the catalog tables that drive the server, and say what each one holds."
  - "Read a type's row and say which four functions a type names and what each is for."
  - "Say what a composite type, a shell type, an enum, a domain and a range each are in the catalog."
  - "Explain why an enum has no operators of its own and is still ordered and indexed."
  - "Say what one create extension statement does to those same tables."
  - "Name the three things that cannot be added, and the extension point with no catalog at all."
---

The thirty five lessons before this one have been about using what the server
has. This module is about adding to it. The whole of the rest of this module is
a type and an operator and an aggregate and an operator class and a package to
put them in, written one at a time, and none of that makes sense until you have
seen where the server keeps the things it already has, because adding one means
putting a row in the same table.

The claim this lesson is about is a short one, and the first half of it is easy
to believe and the second half is not. The easy half is that the server is
driven by tables. The hard half is that a type you define goes in the same
table as `integer`, is read by the same code, and is as much a type as
`integer` is. There is no second class of type for the ones that did not come
with the server, no interpreted layer, no registry beside the catalog. The
reason the eight lessons on [[the-supplied-modules]] could add a hierarchy
type and a product number type and a whole index access method is that there
was nothing to get around. Each of them is a script that inserts rows.

The lab is the course database, with one composite type and one enum and one
domain and one range and one operator built and dropped on the way through,
beside the course MySQL server and a SQLite file of its own, because the two
other engines answer this question differently and the differences are the
clearest statement of what the claim actually means.

## Twelve tables and sixty four

Start with the tables themselves. These twelve are the ones this module writes
to, one statement at a time, and the counts are what a server with one
extension installed has in them.

```console runnable
$ psql -w -X -d learner -tAc "select 'pg_type', count(*) from pg_type union all select 'pg_proc', count(*) from pg_proc union all select 'pg_operator', count(*) from pg_operator union all select 'pg_opclass', count(*) from pg_opclass union all select 'pg_opfamily', count(*) from pg_opfamily union all select 'pg_amop', count(*) from pg_amop union all select 'pg_amproc', count(*) from pg_amproc union all select 'pg_am', count(*) from pg_am union all select 'pg_cast', count(*) from pg_cast union all select 'pg_aggregate', count(*) from pg_aggregate union all select 'pg_language', count(*) from pg_language union all select 'pg_range', count(*) from pg_range"
pg_type|621
pg_proc|3413
pg_operator|799
pg_opclass|177
pg_opfamily|146
pg_amop|945
pg_amproc|714
pg_am|7
pg_cast|235
pg_aggregate|161
pg_language|4
pg_range|6
```

Read the shape rather than the numbers. There are six hundred and twenty one
types and three thousand four hundred and thirteen functions, which is about
five and a half functions per type, and that ratio is the whole design: a type
is a name and a length and a handful of pointers at functions, and the
functions are where everything actually happens. There are seven hundred and
ninety nine operators, which is fewer than a quarter of the functions, because
an operator is not an implementation but a spelling for one. There are a
hundred and seventy seven operator classes over a hundred and forty six
families, and then nine hundred and forty five rows saying which operator an
index method may use for which strategy and seven hundred and fourteen saying
which support function it may call. Those last two are the largest tables in
the list after the functions themselves, and they are the ones nobody ever
looks at, which is why `pg_amop` and `pg_amproc` get a whole lesson later in
this module.

Then seven access methods, two hundred and thirty five casts, a hundred and
sixty one aggregates, four languages and six ranges. Four languages on a
server that can run plpgsql and SQL and C is a number worth stopping on, and
it comes back in a moment.

The twelve are a small part of the catalog.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'"
64
```

Sixty four ordinary tables in the catalog schema, of which these twelve are
what this module is about. The other fifty two hold your tables and columns
and indexes and constraints and roles and tablespaces and the rest, and the
difference between the two groups is that the other fifty two describe your
database while these twelve describe the server. Both are tables. Both can be
queried. One of them you add to with `create table` and the other you add to
with `create type` and `create operator`, and from the server's point of view
there is no difference at all between those two kinds of statement: each one
inserts rows and the code that reads them does not know or care who put them
there.

## Four languages, and what a language is

```console runnable
$ psql -w -X -d learner -c "select lanname, lanpltrusted, lanplcallfoid::regproc as handler, lanvalidator::regproc as validator, laninline::regproc as inline from pg_language order by oid"
 lanname  | lanpltrusted |       handler        |        validator        |         inline         
----------+--------------+----------------------+-------------------------+------------------------
 internal | f            | -                    | fmgr_internal_validator | -
 c        | f            | -                    | fmgr_c_validator        | -
 sql      | t            | -                    | fmgr_sql_validator      | -
 plpgsql  | t            | plpgsql_call_handler | plpgsql_validator       | plpgsql_inline_handler
(4 rows)
```

Four rows, and three function columns, and reading the three columns is how you
find out what a language is in this server. A language is not a parser or a
compiler. It is up to three functions.

The handler is the one that matters: it is the function the server calls when
you call a function written in that language, and it is handed the function's
own row and arguments and is responsible for doing whatever running that
function means. For plpgsql the handler is `plpgsql_call_handler`, which reads
the function's source text out of its catalog row, compiles it the first time
and runs it. For the other three the handler column is a dash, meaning null,
and that is not an omission. A function in the internal language is a C
function compiled into the server binary, and a function in the C language is
a C function in a shared library, and in both cases the server calls it
directly rather than through anything, so there is nothing for a handler to
do. The SQL language is the same again: a SQL function's body is parsed and
planned by the server itself.

The validator is called when the function is created, and its job is to say
whether the body makes sense before you find out at run time. All four have
one, and the four are different because what a body is differs: the internal
one checks that the name matches something compiled in, the C one that the
symbol exists in the library, the SQL one that the body parses, and the
plpgsql one that it compiles.

The inline handler is the one only plpgsql has, and it is for `do` blocks,
which are a body with no function around them. The other three cannot have a
`do` block for the same reason they have no call handler.

The trusted column is the one with security in it. A trusted language is one
an ordinary role may write a function in, and the two that are trusted are the
two whose bodies cannot reach outside the database. The two that are not are
the two whose bodies are machine code, and a role that may create a C function
may run anything the server account can run, which is why that is a superuser
operation and always will be.

```console runnable
$ psql -w -X -d learner -tAc "select l.lanname, count(*) from pg_proc p join pg_language l on l.oid = p.prolang group by 1 order by 2 desc"
internal|3263
c|89
sql|61
```

Three thousand two hundred and sixty three functions in the internal language,
eighty nine in C, sixty one in SQL, and none in plpgsql on a server where
nobody has written one. The eighty nine are the ones that arrived with an
extension at some point in this database's life and are in a shared library
rather than the server binary; the three thousand two hundred and sixty three
are the server itself. The sixty one SQL ones are interesting: the server
ships sixty one functions whose body is a SQL query, written in SQL and not in
C, because for those sixty one that was the easier way and there is no
penalty. The same door is open to you.

## A type is fourteen columns and four function names

```console runnable
$ psql -w -X -d learner -x -c "select typname, typlen, typbyval, typtype, typcategory, typispreferred, typisdefined, typdelim, typinput::regproc, typoutput::regproc, typreceive::regproc, typsend::regproc, typalign, typstorage from pg_type where typname = 'int4'"
-[ RECORD 1 ]--+---------
typname        | int4
typlen         | 4
typbyval       | t
typtype        | b
typcategory    | N
typispreferred | f
typisdefined   | t
typdelim       | ,
typinput       | int4in
typoutput      | int4out
typreceive     | int4recv
typsend        | int4send
typalign       | i
typstorage     | p
```

That is the whole of what `integer` is. Thirty two columns in the table and
these fourteen are the ones that decide how it behaves.

The length is four, meaning a value of this type is four bytes. By value is
true, meaning the server passes it in a register rather than by pointer, which
is possible because it fits in one. The type is `b`, for base, which is the
kind of type that is not built out of other types. The category is `N` for
numeric and the preferred flag is false, and those two are what the parser uses
when it has to choose between candidate functions, which is the next section.
Defined is true, which sounds like a tautology and is not. The delimiter is a
comma, which is the character that separates elements when an array of this
type is written out.

Then the four function names, and these are the type.

The input function takes the text you wrote and returns a value. The output
function takes a value and returns text. Those two are what make a type a type:
without them there is no way to get a value in or out, and with them everything
else follows. The receive and send functions are the same pair for the binary
protocol rather than the text one, which is what a client asking for binary
results gets.

The alignment is `i`, for four byte alignment, which is how the server knows
where the next column starts. The storage is `p` for plain, meaning a value of
this type is never compressed or moved out of line, which is true of everything
fixed width and not true of `text`.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_attribute where attrelid = 'pg_type'::regclass and attnum > 0 and not attisdropped"
32
```

Thirty two columns. The fourteen above and eighteen more holding the owner and
the namespace and the array type and the base type and the default and a
handful of flags, and a type you define gets all thirty two because there is
one table.

```console runnable
$ psql -w -X -d learner -tAc "select proname, l.lanname, p.prosrc from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('int4in','int4out','int4recv','int4send') order by 1"
int4in|internal|int4in
int4out|internal|int4out
int4recv|internal|int4recv
int4send|internal|int4send
```

And there are the four functions, in the internal language, with a source
column holding the name of the C symbol compiled into the server. That is all
an internal function's row is: a name, a signature, and the symbol to call. The
input function for a type you define will be a row in this same table with the
same columns, differing only in the language being `c` and the row carrying the
name of a library as well.

## Six kinds of type, and thirteen categories

```console runnable
$ psql -w -X -d learner -tAc "select typtype, count(*) from pg_type group by 1 order by 1"
b|365
c|213
d|5
m|6
p|26
r|6
```

Six values in the type column and the counts are very uneven. Three hundred and
sixty five base types, which is everything that is not made of anything else.
Two hundred and thirteen composite types, which is one per table and view and
index in the whole database including the catalog's own, because every relation
has a row type and a row type is a type. Five domains and six ranges and six
multiranges, which are the server's own. And twenty six pseudo-types, which get
their own section below because they are how polymorphism works.

```console runnable
$ psql -w -X -d learner -tAc "select typcategory, count(*) from pg_type group by 1 order by 1"
A|297
B|1
C|213
D|6
G|7
I|2
N|20
P|25
R|12
S|7
T|1
U|20
V|2
X|1
Z|7
```

Thirteen categories, and the counts say what the server is mostly made of. Two
hundred and ninety seven in `A` for array, which is one per type that has an
array type, and two hundred and thirteen in `C` for composite, matching the
composite count above. Then twenty five pseudo-types in `P`, twenty numerics in
`N`, twenty user-defined in `U`, twelve ranges in `R`, seven each in `G` and
`S` and `Z`, six in `D` for date and time, two each in `I` and `V`, and one
each in `B` and `T` and `X`.

The category is not documentation. It is read by the parser, and this is what
it is for.

```console runnable
$ psql -w -X -d learner -tAc "select typcategory, typname from pg_type where typispreferred order by 1, 2"
B|bool
D|timestamptz
I|inet
N|float8
N|oid
S|text
T|interval
V|varbit
```

Eight preferred types, at most one per category except for numeric which has
two. A preferred type is the one the parser will cast towards when it has a
choice and no better reason to pick, and the eight are the obvious ones: `bool`
in boolean, `timestamptz` in date and time, `text` in string, `interval` in
timespan, `inet` in network, `varbit` in bit string, and `float8` and `oid` in
numeric.

```console runnable
$ psql -w -X -d learner -tAc "select pg_typeof(1 + 1), pg_typeof(1 + 1.0), pg_typeof('a' || 1)"
integer|numeric|text
```

That is the rule working. Adding two integers gives an integer because there is
an operator for exactly that. Adding an integer to a numeric gives numeric
rather than integer, because the parser looked for an operator taking both and
found the numeric one and cast the integer up, which is the direction the
preference points. Concatenating a string with an integer gives text, because
there is no concatenation operator over a string and an integer at all, and the
only way to get one is to cast the integer to a string type, and `text` is the
preferred one.

None of that is special-cased. It is a search over the rows of `pg_operator`
and `pg_cast` using the category and the preferred flag to break ties, and a
type you define participates in it by having a category and a flag like
everything else.

## A composite type is a type and a table at once

```console runnable
$ psql -w -X -d learner -c "create type hx_pair as (a int, b text)"
CREATE TYPE
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen, typrelid <> 0 as is_a_relation, typinput::regproc, typoutput::regproc from pg_type where typname = 'hx_pair'"
hx_pair|c|C|-1|t|record_in|record_out
```

The type is `c` and the category is `C` and the length is minus one, meaning
variable. The two function names are `record_in` and `record_out`, which are
not functions written for this type but the generic pair that reads and writes
any composite by looking up its columns. That is the first place you see the
design pay: the server needed no new code at all to make this type's values
readable.

And the relation flag is true, which is the interesting one.

```console runnable
$ psql -w -X -d learner -tAc "select relname, relkind, relnatts from pg_class where relname = 'hx_pair'"
hx_pair|c|2
```

There is a row in `pg_class` for it, of kind `c`, with two attributes. A
composite type is a relation in the catalog, with no storage and no file, whose
only purpose is to hold the columns.

```console runnable
$ psql -w -X -d learner -tAc "select attname, atttypid::regtype, attnum from pg_attribute where attrelid = 'hx_pair'::regclass and attnum > 0 order by attnum"
a|integer|1
b|text|2
```

And there they are, in `pg_attribute`, exactly as a table's columns would be,
with the same numbering. This is why a table's row type is a type: it is the
same arrangement read from the other end. A table has a `pg_class` row with
columns and a `pg_type` row pointing back at it, and a composite type has a
`pg_type` row and a `pg_class` row with columns and no storage. The two differ
in one column of `pg_class`.

```console runnable
$ psql -w -X -d learner -tAc "select typname, typlen, typelem::regtype, typcategory, typinput::regproc from pg_type where typname = '_hx_pair'"
_hx_pair|-1|hx_pair|A|array_in
```

And the array type arrived without being asked for. Its length is minus one,
its element type is the composite, its category is `A`, and its input function
is `array_in`, which again is the generic one. Every type you create gets this,
and the name is the type's with an underscore in front, which is why a type
whose name starts with an underscore is a bad idea.

```console runnable
$ psql -w -X -d learner -tAc "select row(1, 'one')::hx_pair, (row(1, 'one')::hx_pair).b, array[row(1, 'one')::hx_pair]"
(1,one)|one|{"(1,one)"}
```

So a value of the new type can be written with `row` and cast, a field can be
taken out of it with a dot, and an array of them can be built, and none of
those three needed anything from you. The type is a row in a table and the rest
of the server read the row.

```console runnable
$ psql -w -X -d learner -q -c "drop type hx_pair"
```

## A type with nothing in it

There is a statement that creates a type and says nothing about it at all.

```console runnable
$ psql -w -X -d learner -c "create type hx_shell"
CREATE TYPE
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typisdefined, typlen, typinput::regproc, typoutput::regproc from pg_type where typname = 'hx_shell'"
hx_shell|p|f|4|shell_in|shell_out
```

That is a shell type. The type column is `p`, the same as a pseudo-type, and
the defined flag is false, which is what that column is for. The length is four
and the two function names are `shell_in` and `shell_out`, which are
placeholders that exist to fail.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_type where typname = '_hx_shell'"
0
```

No array type, because there is nothing to make an array of yet.

```console runnable
$ psql -w -X -d learner -c "select 'x'::hx_shell"
ERROR:  type "hx_shell" is only a shell
LINE 1: select 'x'::hx_shell
                    ^
```

```console runnable
$ psql -w -X -d learner -c "create table hx_t (a hx_shell)"
ERROR:  type "hx_shell" is only a shell
LINE 1: create table hx_t (a hx_shell)
                             ^
```

Two refusals with the same message, one for using it in an expression and one
for using it as a column type. A shell type is a name in the catalog and
nothing else.

It exists for one reason, and it is the reason the rest of this module needs
it. A base type's input function takes text and returns a value of the type,
and so the function's signature names the type, and so the type has to exist
before the function can be created. And the type's own row names the input
function, so the function has to exist before the type can be created. The
shell type breaks that circle: create the shell, create the two functions
against it, then create the type properly, which fills in the row that is
already there. The next lesson in this module does exactly that.

```console runnable
$ psql -w -X -d learner -q -c "drop type hx_shell"
```

## Why the input function cannot be written in SQL

```console runnable
$ psql -w -X -d learner -c "create function hx_in(cstring) returns int as 'select 1' language sql"
ERROR:  SQL functions cannot have arguments of type cstring
```

A base type's input function takes `cstring`, which is a pseudo-type standing
for a C string, a pointer to bytes with a zero at the end. And the server will
not let a SQL function have an argument of that type.

The refusal is the boundary of this whole module, and it is worth being clear
about where it falls. Everything in the four lessons after this one, a type and
an operator and an aggregate and an operator class, can be written without
writing a line of C, with one exception, and the exception is the input and
output functions of a base type. A composite type needs none because the
generic pair handles it. An enum needs none for the same reason. A domain needs
none because it borrows the base type's. A range needs none. What needs them is
a base type with a representation of its own, and for that you are writing C,
which is the lesson on [[server-programming-in-c]] and not this one.

So the honest shape of the module is that the catalog is open to you from SQL
for everything except the bytes of a new scalar, and if you look back at
[[the-supplied-modules]] with that in mind, the division is exactly the one you
saw: the modules that are a shared library are the ones that brought a
representation, and the modules that are only a script are the ones that did
not.

## An enum has no operators and is ordered anyway

```console runnable
$ psql -w -X -d learner -q -c "create type hx_mood as enum ('low','mid','high')"
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen, typbyval, typinput::regproc, typoutput::regproc from pg_type where typname = 'hx_mood'"
hx_mood|e|E|4|t|enum_in|enum_out
```

The type is `e`, which is a seventh value for that column that did not appear
in the count above because there were no enums in the database when it was
taken. The category is `E`, also new. The length is four and by value is true,
so an enum value is four bytes passed in a register, which is to say it is an
identifier and not the text of the label. The two functions are `enum_in` and
`enum_out`, generic again.

```console runnable
$ psql -w -X -d learner -tAc "select enumlabel, enumsortorder from pg_enum where enumtypid = 'hx_mood'::regtype order by enumsortorder"
low|1
mid|2
high|3
```

The labels are in a table of their own, with a sort order, and that number is
what the four bytes are compared through. The order is the order you wrote
them, and the reason it is a float rather than an integer is so a label can
later be added between two existing ones without renumbering.

Now the part worth the lesson.

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprleft = 'hx_mood'::regtype), (select count(*) from pg_opclass where opcintype = 'hx_mood'::regtype), (select count(*) from pg_cast where casttarget = 'hx_mood'::regtype)"
0|0|0
```

No operators over this type. No operator class. No casts to it. And yet:

```console runnable
$ psql -w -X -d learner -c "select oprname, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcode::regproc from pg_operator where oprleft = 'anyenum'::regtype order by oprname"
 oprname | oprleft | oprright | oprresult | oprcode 
---------+---------+----------+-----------+---------
 <       | anyenum | anyenum  | boolean   | enum_lt
 <=      | anyenum | anyenum  | boolean   | enum_le
 <>      | anyenum | anyenum  | boolean   | enum_ne
 =       | anyenum | anyenum  | boolean   | enum_eq
 >       | anyenum | anyenum  | boolean   | enum_gt
 >=      | anyenum | anyenum  | boolean   | enum_ge
(6 rows)
```

Six operators whose left and right types are `anyenum`, which is a pseudo-type,
and whose implementations are six functions that work on any enum at all by
comparing the sort orders. The parser matching `'low'::hx_mood < 'high'::hx_mood`
finds no operator over `hx_mood` and then finds this one, because a
pseudo-type argument matches any type in its class.

```console runnable
$ psql -w -X -d learner -tAc "select opcname, opcintype::regtype, am.amname, opcdefault from pg_opclass o join pg_am am on am.oid = o.opcmethod where opcintype = 'anyenum'::regtype order by am.amname"
enum_ops|anyenum|btree|t
enum_ops|anyenum|hash|t
```

And the same again for indexing: two operator classes, one for each of the two
methods that can use them, both over `anyenum`, both marked default. So an
index on a column of your enum finds a default class without one being
created, because the class is not over your type but over the family your type
belongs to.

```console runnable
$ psql -w -X -d learner -q -c "create table hx_e (id int, m hx_mood)" -c "insert into hx_e select g, (array['low','mid','high'])[1 + g % 3]::hx_mood from generate_series(1, 300) g" -c "create index hx_e_m on hx_e (m)" -c "analyze hx_e"
```

```console runnable
$ psql -w -X -d learner -tAc "select m, count(*) from hx_e group by 1 order by m"
low|100
mid|100
high|100
```

```console runnable
$ psql -w -X -d learner -tAc "select min(m), max(m), array_agg(distinct m order by m) from hx_e"
low|high|{low,mid,high}
```

Three hundred rows, a hundred of each label. The minimum and the maximum are
the first and last label rather than the alphabetically first and last, which
is the sort order being used. The distinct aggregate with an order by returns
them in declaration order. All of that is the six `anyenum` operators doing
their work through the ordinary aggregate machinery.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from hx_e where m = 'high'"
SET
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on hx_e
         Recheck Cond: (m = 'high'::hx_mood)
         ->  Bitmap Index Scan on hx_e_m
               Index Cond: (m = 'high'::hx_mood)
(5 rows)
```

And with the sequential scan taken away the index is used, with the condition
inside it, over a type that was created four statements ago and has no operator
class of its own. The plan says `hx_mood` in the condition because the constant
was cast to it.

This is what first class means, said as concretely as it can be said. The
server did not learn about your type. Your type arrived in a shape the server
already knew how to handle.

```console runnable
$ psql -w -X -d learner -q -c "drop table hx_e" -c "drop type hx_mood"
```

## A domain is a base type with a condition on it

```console runnable
$ psql -w -X -d learner -q -c "create domain hx_pos as int check (value > 0)"
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typcategory, typbasetype::regtype, typnotnull, typlen, typinput::regproc from pg_type where typname = 'hx_pos'"
hx_pos|d|N|integer|f|4|domain_in
```

The type is `d`. The category is `N`, inherited from the base type rather than
chosen. The base type column names `integer`, the not null flag is false, the
length is four, and the input function is `domain_in`, which is the generic one
that calls the base type's input function and then checks the constraints.

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprleft = 'hx_pos'::regtype), (select count(*) from pg_opclass where opcintype = 'hx_pos'::regtype), pg_typeof(1::hx_pos + 1)"
0|0|integer
```

No operators of its own, no operator class of its own, and adding one to a
value of it gives an integer. A domain is not a new type in the sense an enum
is. It is the base type with a label and a list of constraints, and every
operator and function and index class that applied to the base type applies to
it, which is why the arithmetic works and why the result is the base type and
not the domain. The constraint is checked when a value is cast or assigned into
the domain, and not afterwards, which is the whole of its behaviour.

```console runnable
$ psql -w -X -d learner -c "select (-1)::hx_pos"
ERROR:  value for domain hx_pos violates check constraint "hx_pos_check"
```

And there is the check, with the constraint's generated name in it.

```console runnable
$ psql -w -X -d learner -q -c "drop domain hx_pos"
```

## A range brings two types and two functions

```console runnable
$ psql -w -X -d learner -q -c "create type hx_r as range (subtype = int)"
```

```console runnable
$ psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen from pg_type where typname like 'hx_r%' order by 1"
hx_r|r|R|-1
hx_r_multirange|m|R|-1
```

Two type rows from one statement. The range type and a multirange type, which
is a range of ranges and arrived unasked for the same way the array type did,
both of category `R` and both variable length.

```console runnable
$ psql -w -X -d learner -tAc "select rngsubtype::regtype, rngcollation, (select opcname from pg_opclass where oid = rngsubopc) as subopc, rngcanonical::regproc, rngsubdiff::regproc from pg_range where rngtypid = 'hx_r'::regtype"
integer|0|int4_ops|-|-
```

The range's own row says the subtype is `integer`, the collation is zero
because integers do not have one, and the subtype's operator class is
`int4_ops`, which is the default B-tree class for integers. That last one is
the mechanism: a range needs to know how to compare two bounds, and rather than
inventing a way it names an existing operator class and uses the comparison
function in it. The canonical and difference functions are null, which they may
be, and are what a range over a discrete type would use to normalise its bounds
and what a GiST index over the range would use to measure a gap.

```console runnable
$ psql -w -X -d learner -tAc "select p.proname, pg_get_function_arguments(p.oid), pg_get_function_result(p.oid) from pg_proc p where p.proname = 'hx_r' order by 2"
hx_r|integer, integer|hx_r
hx_r|integer, integer, text|hx_r
```

Two constructor functions came with it, both named after the type, one taking
two bounds and one taking two bounds and a text argument for the inclusivity.
That is a convention rather than a rule: the statement created them because a
range type is useless without a way to build a value, and the name is the
type's name because that is what the standard spelling of a constructor is.

```console runnable
$ psql -w -X -d learner -tAc "select hx_r(2, 7), lower(hx_r(2, 7)), upper(hx_r(2, 7)), 5 <@ hx_r(2, 7)"
[2,7)|2|7|t
```

And the value reads back in the half open notation, the bound functions work,
and the containment operator works, all of which came from the generic range
code reading the row.

```console runnable
$ psql -w -X -d learner -q -c "drop type hx_r"
```

## An operator is a row with a function behind it

```console runnable
$ psql -w -X -d learner -x -c "select oprname, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcom::regoper, oprnegate::regoper, oprcode::regproc, oprkind, oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'int4'::regtype and oprright = 'int4'::regtype"
-[ RECORD 1 ]--------------
oprname     | =
oprleft     | integer
oprright    | integer
oprresult   | boolean
oprcom      | pg_catalog.=
oprnegate   | pg_catalog.<>
oprcode     | int4eq
oprkind     | b
oprcanmerge | t
oprcanhash  | t
```

Ten columns and the first six are the whole of it. The name is `=`, the two
argument types are integer, the result is boolean, and the implementation is
`int4eq`, which is an ordinary function in `pg_proc` you can call by name.
There is nothing else. An operator is a spelling.

The two columns after the result are the ones the planner reads. The commutator
is the operator you get by swapping the arguments, which for equality over two
integers is itself, and the negator is the operator that is true exactly when
this one is false, which is `<>`. Those two are not decoration: the planner uses
the commutator to rewrite a condition so the indexed column is on the left,
which is why `100 = id` can use an index on `id`, and it uses the negator to
turn a `not` into a condition it can push down. The lesson on operators
later in this module is mostly about getting these two right.

The kind is `b` for binary, as against a prefix operator which takes one
argument on its right. And the last two are promises to the planner: can merge
says this operator can be the join condition of a merge join, and can hash says
it can be the condition of a hash join. Getting either of those wrong on an
operator of your own gives wrong answers rather than an error, which is the
sharpest edge in this module.

```console runnable
$ psql -w -X -d learner -tAc "select oprname, count(*) from pg_operator group by 1 order by 2 desc, 1 limit 6"
=|63
<>|59
<|58
<=|58
>|58
>=|58
```

Sixty three operators named `=`, fifty nine named `<>`, and fifty eight each of
the four comparisons. That is overloading, and it is not a special feature: the
name is just a column, there is no uniqueness constraint on it, and resolving
which one you meant is the parser's search over candidates using the categories
and the preferred flags from earlier in this lesson.

```console runnable
$ psql -w -X -d learner -tAc "select 1 = 1, int4eq(1, 1), 1 operator(pg_catalog.=) 1"
t|t|t
```

Three spellings of one thing. The operator, the function behind it called
directly, and the operator written with its schema spelled out, which is the
form that bypasses the search path and is what you write when you need to be
certain which of the sixty three you are getting.

## Seven access methods and what an index will accept

```console runnable
$ psql -w -X -d learner -tAc "select am.amname, am.amtype, am.amhandler::regproc, (select count(*) from pg_amop a where a.amopmethod = am.oid) as operators, (select count(*) from pg_amproc a join pg_opfamily f on f.oid = a.amprocfamily where f.opfmethod = am.oid) as support from pg_am am order by am.oid"
heap|t|heap_tableam_handler|0|0
btree|i|bthandler|285|132
hash|i|hashhandler|48|76
gist|i|gisthandler|100|68
gin|i|ginhandler|15|20
brin|i|brinhandler|422|382
spgist|i|spghandler|75|36
```

Seven methods, one for tables and six for indexes, each a name and a handler
and a type. And then the two counts, which are the ones worth having in front
of you.

The operator count is the number of rows saying which operator this method can
answer for which strategy, and the support count is the number of rows saying
which helper function it can call. BRIN is the largest on both, at four hundred
and twenty two and three hundred and eighty two, which is surprising until you
remember it has several kinds of summary and each needs its own set over every
type. B-tree is next at two hundred and eighty five and a hundred and thirty
two, which is five strategies over a great many types plus a comparison
function each. GIN is the smallest at fifteen and twenty, because almost
everything GIN does is delegated to the four support functions of the class
rather than being a strategy.

The heap row has zeros in both, because a table access method has no operators
and no strategies. Its handler returns a different pseudo-type and the server
asks it entirely different questions.

```console runnable
$ psql -w -X -d learner -tAc "select proname, prorettype::regtype, l.lanname, p.probin is null from pg_proc p join pg_language l on l.oid = p.prolang where p.oid in (select amhandler from pg_am) order by 1"
brinhandler|index_am_handler|internal|t
bthandler|index_am_handler|internal|t
ginhandler|index_am_handler|internal|t
gisthandler|index_am_handler|internal|t
hashhandler|index_am_handler|internal|t
heap_tableam_handler|table_am_handler|internal|t
spghandler|index_am_handler|internal|t
```

And the handlers are ordinary functions. Seven of them, in the internal
language, returning one of two pseudo-types, all compiled into the server. The
bloom module in [[the-supplied-modules]] put an eighth row in `pg_am` naming a
handler in a shared library, and nothing else about the arrangement changed.

## Twenty six pseudo-types

```console runnable
$ psql -w -X -d learner -tAc "select typname from pg_type where typtype = 'p' order by 1" | tr '\n' ' '
_record any anyarray anycompatible anycompatiblearray anycompatiblemultirange anycompatiblenonarray anycompatiblerange anyelement anyenum anymultirange anynonarray anyrange cstring event_trigger fdw_handler index_am_handler internal language_handler pg_ddl_command record table_am_handler trigger tsm_handler unknown void 
```

Twenty six names and they do three different jobs.

Thirteen of them begin with `any`, and those are polymorphism. A function
declared over `anyelement` is one function serving every type, with the server
working out at the call site which type you meant and requiring consistency
across the arguments. The `anycompatible` family is the looser version, which
allows the arguments to differ as long as a common type can be found. And
`anyenum` and `anyarray` and `anyrange` and `anymultirange` are the narrowed
ones that match only within a family, which is the mechanism the enum section
above was about.

Seven of them end in `handler`, and those are return types that exist to be
returned by nothing else. A function returning `index_am_handler` can only
usefully be the handler of an index method, and declaring the return type that
way is how the server is sure you did not point an access method at an
arbitrary function.

The rest are the odd ones. `cstring` is the C string from the input function
refusal above. `internal` marks an argument whose contents are the server's
business and which SQL may not construct, which is how an aggregate's state can
be a pointer. `record` is a row of unknown shape and `_record` its array.
`trigger` and `event_trigger` are the return types of trigger functions.
`unknown` is the type of a literal the parser has not yet resolved. And `void`
is a function that returns nothing, which you met in the lesson on
[[the-supplied-modules]] as the thing that is not null.

## An aggregate is a row naming four functions

```console runnable
$ psql -w -X -d learner -x -c "select aggfnoid::regproc, aggkind, aggnumdirectargs, aggtransfn::regproc, aggfinalfn::regproc, aggcombinefn::regproc, aggtranstype::regtype, aggmtransfn::regproc from pg_aggregate where aggfnoid = 'sum(int4)'::regprocedure"
-[ RECORD 1 ]----+---------------
aggfnoid         | pg_catalog.sum
aggkind          | n
aggnumdirectargs | 0
aggtransfn       | int4_sum
aggfinalfn       | -
aggcombinefn     | int8pl
aggtranstype     | bigint
aggmtransfn      | int4_avg_accum
```

The sum of integers, and there is no code here either. The aggregate's own row
names an ordinary function as its public face, then says the kind is normal as
against ordered-set or hypothetical-set, that it takes no direct arguments, and
then names the functions that do the work.

The transition function is `int4_sum`, called once per row with the state so
far and the row's value, returning the new state. The final function is null,
meaning the state is the answer and needs no conversion. The combine function
is `int8pl`, which is addition over bigints, and it is what makes this
aggregate parallel: two workers each accumulate a partial state and the combine
function puts two states together. The state type is bigint, which is why
summing integers gives a bigint. And the moving transition function is for a
window frame that slides, where the state has to be able to lose a row as well
as gain one.

Writing an aggregate of your own is writing those functions and inserting this
row, which is the lesson after next.

## Two hundred and thirty five casts in seven groups

```console runnable
$ psql -w -X -d learner -tAc "select castmethod, castcontext, count(*) from pg_cast group by 1, 2 order by 1, 2"
b|a|15
b|i|49
f|a|60
f|e|41
f|i|65
i|a|2
i|i|3
```

Two columns and seven combinations. The method says how the conversion happens
and the context says when the server will do it for you.

A method of `f` means a function is called, and that is a hundred and sixty six
of the two hundred and thirty five. A method of `b` means binary coercible,
which is to say the two types have the same representation and nothing happens
at all beyond the server agreeing to call it the other type, and that is sixty
four. A method of `i` is input and output, meaning the value is written out as
text and read back in by the target type's input function, which is five.

The context is the interesting column. Explicit means you have to write the
cast, and forty one of them are that. Assignment means the server will do it
when storing into a column of the target type but not otherwise, and seventy
seven are. Implicit means the server will do it anywhere, silently, including
in function resolution, and a hundred and seventeen are. An implicit cast you
add yourself is the most dangerous thing in this module, because it widens
every overload search in the database at once and the symptom is a query that
used to work resolving to a different function.

## What one statement does to all of it

Here is the whole claim measured.

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type), (select count(*) from pg_proc), (select count(*) from pg_operator), (select count(*) from pg_cast), (select count(*) from pg_opclass)"
621|3413|799|235|177
```

```console runnable
$ psql -w -X -d learner -q -c "create extension citext"
```

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type), (select count(*) from pg_proc), (select count(*) from pg_operator), (select count(*) from pg_cast), (select count(*) from pg_opclass)"
623|3460|825|243|180
```

Two types, forty seven functions, twenty six operators, eight casts and three
operator classes. That is a module whose entire purpose is a case insensitive
string, and it is five rows short of two hundred insertions into the tables
this lesson opened with. No new table was created, no code was loaded into the
server at install time, and nothing about the server's behaviour changed except
that there are more rows.

```console runnable
$ psql -w -X -d learner -tAc "select c.relname, count(*) from pg_depend d join pg_class c on c.oid = d.classid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' group by 1 order by 2 desc, 1"
pg_proc|50
pg_operator|26
pg_cast|8
pg_opclass|3
pg_opfamily|3
pg_type|2
pg_language|1
```

And the extension's hold on them is one dependency row per object, by catalog,
and the breakdown is the shape of the module. Fifty in `pg_proc`, twenty six in
`pg_operator`, eight in `pg_cast`, three each in `pg_opclass` and
`pg_opfamily`, two in `pg_type` and one in `pg_language`. Ninety three rows,
which include the handful the procedural language already owned, and which are
what the drop statement reads to know what to take away.

```console runnable
$ psql -w -X -d learner -tAc "select proname, probin, prosrc, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where proname = 'citext_eq'"
citext_eq|$libdir/citext|citext_eq|c
```

And there is a C function's row. The language is `c`, the source column holds
the symbol name, and the binary column holds the library, written with a
placeholder the server expands to the library directory at load time. That is
the row that gets the shared library mapped into the backend, lazily, the first
time the function is called, which is the mechanism behind the settings that
appeared in the lesson on [[the-supplied-modules]] only after a trivial call.

```console runnable
$ psql -w -X -d learner -tAc "select count(distinct probin) from pg_proc where probin is not null"
27
```

Twenty seven distinct libraries named by functions in this database, left over
from everything that has ever been installed in it. The row survives the
extension being dropped only in the sense that these counted the catalog
mid-statement; what matters is the column, which is where a function's code
comes from.

```console runnable
$ psql -w -X -d learner -q -c "drop extension citext"
```

## Three things that are not open

```console runnable
$ psql -w -X -d learner -c "create statement hx_thing as select 1"
ERROR:  syntax error at or near "statement"
LINE 1: create statement hx_thing as select 1
               ^
```

The grammar is not extensible. There is no statement for adding a statement,
and the parser is a compiled grammar in the server binary. Everything in this
module happens through the statements that already exist, which is a real limit
and the reason an extension cannot invent syntax.

```console runnable
$ psql -w -X -d learner -c "select 1 ??? 2"
ERROR:  operator does not exist: integer ??? integer
LINE 1: select 1 ??? 2
                 ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

Nor are operator names, or so it looks.

```console runnable
$ psql -w -X -d learner -q -c "create function hx_q(int, int) returns int as 'select \$1 * 10 + \$2' language sql immutable" -c "create operator ??? (leftarg = int, rightarg = int, function = hx_q)"
```

```console runnable
$ psql -w -X -d learner -tAc "select 1 ??? 2, oprname, oprleft::regtype, oprcode::regproc from pg_operator where oprname = '???'"
12|???|integer|hx_q
```

Except that they are. Those three characters are a legal operator name, and
once there is a row the parser finds it, because the lexer's rule for an
operator is a run of characters from a fixed set rather than a list of names.
So the first refusal was not about the spelling at all: it was the catalog
search failing, the same as it would for any other missing operator. The limit
is the set of characters, not the names.

```console runnable
$ psql -w -X -d learner -q -c "drop operator ??? (int, int)" -c "drop function hx_q(int, int)"
```

```console runnable
$ psql -w -X -d learner -tAc "select name, setting = '' as empty, context from pg_settings where name in ('shared_preload_libraries','session_preload_libraries','local_preload_libraries') order by name"
local_preload_libraries|t|user
session_preload_libraries|t|superuser
shared_preload_libraries|t|postmaster
```

And the third thing, which is not a limit but an extension point with no
catalog at all. Three settings, all empty on this server, naming libraries to
load into every backend or every session or your own session. A library loaded
that way can install a hook, which is a function pointer the server calls at a
particular moment, and there is no row anywhere saying it did. The plan logger
and the statement counter from [[the-supplied-modules]] are both exactly this,
and it is why neither has a `create extension` statement for the part that
matters. It is the one part of the server's extensibility that is invisible to
every query in this lesson.

The contexts are the security story in one column: the server wide one is
settable only at startup, the session one needs a superuser, and the one that
affects only your own backend you may set yourself, which is why it is
restricted to libraries in a particular directory.

## The same question in MySQL

```console runnable
$ mysql learner -e "create type hx_pair as (a int, b text)"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'type hx_pair as (a int, b text)' at line 1
```

There is no statement. The type list is fixed in the grammar, and a type of
your own is not a thing that exists, which makes the whole of the rest of this
module unavailable: with no user types there is nothing for an operator of your
own to be over, and operators are fixed too.

```console runnable
$ mysql learner -e "create function hx_f returns integer soname 'nosuch.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
```

What there is instead is a function in a compiled library, and this is the
refusal that describes the arrangement. You name a shared library and a symbol
and the server opens the library immediately, so the failure is the loader's
rather than the parser's. Note what is missing from that statement compared
with the Postgres one: there is no argument list and no body, because the
server does not know or check the signature at all. The library is responsible
for telling the server how many arguments it wants at call time.

```console runnable
$ mysql learner -e "select count(*) as n from mysql.func; select count(*) as plugins from information_schema.plugins; show variables like 'plugin_dir'"
n
0
plugins
49
Variable_name	Value
plugin_dir	/usr/lib/mysql/plugin/
```

And the table that holds them is empty, because nothing has been added. Forty
nine plugins, which is the other mechanism and the larger one, and a directory
they come from.

```console runnable
$ mysql learner -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type"
plugin_type	n
AUDIT	2
AUTHENTICATION	4
DAEMON	2
FTPARSER	1
INFORMATION SCHEMA	27
STORAGE ENGINE	13
```

Twenty seven of the forty nine are information schema tables, which is to say
most of what looks like an extensible plugin layer is the server's own
introspection implemented through it. Thirteen storage engines, four
authentication plugins, two audit, two daemon and one full text parser, the
last of which is the one you met in the lesson on [[the-supplied-modules]]
about text.

So the comparison is not that MySQL has no extensibility. It is that the unit
is a compiled plugin implementing one of a fixed list of interfaces, decided by
the server, and there is no catalog of types or operators to add a row to. A
storage engine is a far larger thing than anything in this lesson and a type is
not available at all, which is the opposite trade from the one Postgres made.

## And in SQLite

```console runnable
$ sqlite3 hx.db "create type hx_pair as (a int, b text)"
Error: in prepare, near "type": syntax error
  create type hx_pair as (a int, b text)
         ^--- error here
```

No statement either, and for a better reason.

```console runnable
$ sqlite3 hx.db "create table hx_t (a int, b text)" "insert into hx_t values (1, char(111, 110, 101))" "select typeof(a), typeof(b) from hx_t" "select typeof(a) from (select char(97) as a)"
integer|text
text
```

A column declared integer holds an integer and a column declared text holds
text, and a value with no column at all is whatever it is. SQLite has type
affinity rather than types: a column's declared type is a preference the engine
applies when storing, and the value carries its own storage class. There are
five of those classes and they are not extensible and there is no catalog of
types because there is nothing a type would be a row in.

```console runnable
$ sqlite3 hx.db "select (select count(*) from pragma_function_list), (select count(*) from pragma_module_list), (select count(*) from pragma_collation_list)"
211|20|5
```

Two hundred and eleven functions, twenty modules and five collations, and those
three numbers are the whole of what can be added, through the C interface
rather than through SQL. A function is registered by a program at run time
against its own connection, which is a different model again: there is nothing
persistent and nothing shared, and a database file carries no record of the
functions used to build it. A virtual table module is the larger unit, and the
R-tree and full text modules you met in [[the-supplied-modules]] are two of the
twenty.

```console runnable
$ sqlite3 hx.db "select name from pragma_collation_list order by name"
BINARY
NOCASE
RTRIM
decimal
uint
```

And five collations, three of them the built in ones and two more this build
happens to carry. A collation is the third extensible thing and the smallest:
a function comparing two strings.

So the three engines answer the question three different ways. Postgres put the
types and functions and operators and index methods in tables and left the
tables open, so adding one is an insert. MySQL fixed the type system in the
grammar and opened a set of plugin interfaces instead, which are larger and
fewer and compiled. SQLite has no type system to extend and offers three
registration calls in its C interface, scoped to a connection rather than to a
database. The lesson's claim is specific to the first of those, and the reason
to look at the other two is that it stops the claim from sounding like a
platitude: a server does not have to work this way, and two widely used ones do
not.

## Clearing up

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_type where typname like 'hx%'), (select count(*) from pg_proc where proname like 'hx%'), (select count(*) from pg_operator where oprname = '???')"
1|0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ rm -f hx.db
```

```console runnable
$ /bin/ls hx.db
ls: cannot access 'hx.db': No such file or directory
```

One extension, which is the procedural language a new database comes with.
Nothing in `public`. No type, no function and no operator of ours. No table in
the other engine, and the file is gone.

## What to remember

The server is driven by tables, and this module is about writing rows into
twelve of them. Six hundred and twenty one types and three thousand four
hundred and thirteen functions is five and a half functions per type, which is
the design in one ratio: a type is a name and a length and four function names,
and the functions are where the behaviour is.

A language is up to three functions, and the trusted flag is false for exactly
the two whose bodies are machine code. The internal and C languages have no
call handler because the server calls those functions directly.

A composite type is a `pg_type` row and a `pg_class` row with columns and no
storage, which is the same arrangement a table has, read from the other end.
Every type you create gets an array type unasked for, named with an underscore
in front.

A shell type is a name with the defined flag false and two placeholder
functions, and it exists to break the circle between a base type and the
functions its row has to name.

The one thing in this module you cannot do from SQL is the input and output pair
of a base type, because they take `cstring` and a SQL function may not. That
refusal is the line between this lesson's module and the C one.

An enum has no operators of its own and no operator class of its own and is
still ordered and indexable, because the six comparisons and the two classes
are declared over the pseudo-type `anyenum`. That is what first class means:
the type arrived in a shape the server already knew.

A domain is the base type with a label and constraints, so every operator and
index class of the base type applies and arithmetic on it returns the base type.

A range names an existing operator class for its subtype rather than inventing a
comparison, and brings a multirange type and two constructor functions with it.

An operator is a spelling for a function plus two pointers the planner reads:
the commutator, which lets it move the indexed column to the left, and the
negator, which lets it push a `not` down. The merge and hash flags are promises,
and a wrong one gives wrong answers rather than an error.

Sixty three operators are named `=`. The name is a column with no uniqueness
constraint, and resolution is a search using the type category and the preferred
flag.

An implicit cast you add yourself widens every overload search in the database,
and the symptom is a query resolving to a different function than it used to.

One `create extension` for a case insensitive string inserted a hundred and
ninety five rows into five of these tables and loaded nothing, and the extension
holds them with one dependency row each.

The grammar is not extensible, so an extension cannot invent syntax. An operator
name can be any run of characters from a fixed set, so the three question marks
were a catalog miss rather than a spelling error.

The three preload settings are the extension point with no catalog at all: a
library loaded that way installs hooks, and no query in this lesson can see that
it did.

MySQL has no user types and offers a fixed set of compiled plugin interfaces
instead, and its function statement names a library and a symbol with no
signature at all. SQLite has type affinity rather than types, and its three
extensible things are functions, virtual table modules and collations, all
registered through C against one connection.
```quiz
id: q-hx-ratio
question: Six hundred and twenty one types and three thousand four hundred and thirteen functions is about five and a half functions per type. What does that ratio say about the design?
options:
  - text: that a type is a name and a length and a handful of function names, and the functions are where all the behaviour is
    correct: true
    explain: A type row names an input and an output and a receive and a send function, and everything else about the type is reached through other rows that name more functions.
  - text: that most functions are not associated with any type
    why: Almost every function takes or returns a type, which is why the ratio is a ratio rather than two unrelated numbers.
  - text: that the server ships more functions than it needs
    why: The count is what a working server has, and the ratio is about where the behaviour lives rather than about excess.
  - text: that each type needs five and a half functions before it can be used
    why: A composite type needs none of its own, and an enum needs none, so the average is not a requirement.
```
```quiz
id: q-hx-handler
question: Two of the four languages have no call handler at all. Which two, and why is that not an omission?
options:
  - text: the internal and C languages, because a function in either is machine code the server calls directly, so there is nothing for a handler to do
    correct: true
    explain: A handler exists to interpret a body, and those two bodies are a symbol name resolved to a function pointer.
  - text: the SQL and plpgsql languages, because their bodies are parsed by the server
    why: plpgsql has a handler, which is the row that proves a procedural language needs one.
  - text: the internal and SQL languages, because both are built into the server
    why: SQL has no handler, but C does not either, and C is not built into the server.
  - text: the C and plpgsql languages, because both are loaded from libraries
    why: plpgsql has all three function columns filled in, and C has none of them.
```
```quiz
id: q-hx-relation
question: A composite type's row says it is a relation, and there is a row for it in the relation catalogue with two attributes and no storage. What does that tell you about a table's row type?
options:
  - text: that it is the same arrangement read from the other end, since a table also has a relation row with columns and a type row pointing back at it
    correct: true
    explain: The two differ in one column of the relation row, which is the kind, and that is why every table has a usable row type.
  - text: that a table's row type is a copy of the table's columns kept in step by the server
    why: There is no copy, since both the table and the composite type point at the same single list of attributes.
  - text: that a composite type is stored as a table with no rows
    why: There is no file at all, which is what no storage means, so nothing is stored anywhere.
  - text: that a composite type can be given an index
    why: A relation with no storage has nothing to index, and the kind column is what stops it.
```
```quiz
id: q-hx-shell
question: A shell type has the defined flag false and two placeholder functions and gives an error for any use. What is it for?
options:
  - text: breaking the circle between a base type and its input and output functions, since each has to name the other
    correct: true
    explain: You create the shell, then the two functions whose signatures name it, then the type properly, which fills in the row that is already there.
  - text: reserving a name so nobody else can take it
    why: Nothing in the server cares about a name being reserved, and a shell type that is never completed is only an error waiting to happen.
  - text: declaring a type whose representation is decided later at run time
    why: The representation is in the completed type row, and until then there is no representation at all rather than a late one.
  - text: making a type that can only be used as a function argument
    why: It cannot be used anywhere, including as a function argument of an ordinary function.
```
```quiz
id: q-hx-cstring
question: A SQL function may not take an argument of the C string pseudo-type. What does that refusal mark the boundary of?
options:
  - text: the one thing in this module that cannot be done from SQL, which is the input and output pair of a base type with a representation of its own
    correct: true
    explain: A composite and an enum and a domain and a range all use generic input and output functions, so a new scalar representation is the only case that needs C.
  - text: every user defined type, since all of them need an input function
    why: Four kinds of type need no input function of their own, which is why they can all be created from SQL.
  - text: operators, since an operator's function has to be written in C
    why: The operator in this lesson was built on a SQL function and worked.
  - text: aggregates, whose state has to be a C pointer
    why: An aggregate state can be an ordinary type, and only the internal pseudo-type case needs C.
```
```quiz
id: q-hx-anyenum
question: A new enum has no operators and no operator class and no casts of its own, and is still ordered and indexable. How?
options:
  - text: the six comparisons and the two default operator classes are declared over a pseudo-type that matches any enum, so the parser finds them for yours
    correct: true
    explain: That is what first class means here, which is that the type arrived in a shape the server already knew how to handle rather than the server learning about it.
  - text: the server generates the operators for the type when the type is created
    why: The counts over the type itself are zero, which is the reading that rules this out.
  - text: the enum is compared as text by a fallback the server applies to any type
    why: The order is the declaration order rather than the alphabetical one, so it is not a text comparison.
  - text: the comparisons come from the integer type because an enum value is four bytes
    why: The implementations are six functions whose names say enum, and they compare the sort order rather than the raw value.
```
```quiz
id: q-hx-domain
question: Adding one to a value of a domain over integer gives an integer, and the domain has no operators of its own. What is a domain?
options:
  - text: the base type with a label and a list of constraints, so every operator and function and index class of the base type applies and returns the base type
    correct: true
    explain: The constraint is checked when a value is cast or assigned into the domain and at no other moment, which is the whole of its behaviour.
  - text: a new type whose operators are inherited by a mechanism in the catalogue
    why: There is no inheritance here, since the parser resolves the operator against the base type after the value is coerced.
  - text: a base type with a different input function and the same output function
    why: Its input function is the generic domain one, which calls the base type's and then checks, and the point is the check rather than a different representation.
  - text: a check constraint that can be reused on several columns and nothing more
    why: It is a type, so it can be a function argument and a return type and an array element, which a constraint cannot.
```
```quiz
id: q-hx-commutator
question: An operator's row carries a commutator and a negator. What does the planner do with them?
options:
  - text: uses the commutator to move the indexed column to the left of a condition, and the negator to push a negation down into one
    correct: true
    explain: That is why a condition written with the constant first can still use an index, and getting either wrong on an operator of your own gives wrong answers rather than an error.
  - text: uses them to decide which of several overloaded operators you meant
    why: Resolution uses the argument types and the categories and the preferred flag, and not these two columns.
  - text: uses them to generate the missing operators automatically
    why: Both columns point at operators that already have rows of their own, and nothing is generated.
  - text: uses them to check that the operator is consistent before running a query
    why: Nothing verifies them, which is exactly why a wrong one is dangerous.
```
```quiz
id: q-hx-install
question: One create extension statement for a case insensitive string added two types, forty seven functions, twenty six operators, eight casts and three operator classes. What else did it do?
options:
  - text: nothing beyond one dependency row per object naming the extension, since no table was created and no code was loaded at install time
    correct: true
    explain: The library is mapped into the backend lazily the first time one of its C functions is called, which is why a module's settings only appear after a trivial call.
  - text: loaded the shared library into the server so the functions could be called
    why: The library is named in each function's row and mapped on first use, which is why the settings a module registers are missing until then.
  - text: created a schema of its own to hold the objects
    why: The objects go in the schema you name or the current one, and the extension's hold on them is a dependency row rather than a schema.
  - text: registered the new type with the parser so it could resolve it
    why: There is nothing to register, since resolution is a search over the rows that were just inserted.
```

```task
id: p-hx-tables
title: "The twelve tables and what a type is"
folder: /home/learner/lab/extensible-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/extensible-1
  rm -f /home/learner/lab/extensible-1/tables.txt /home/learner/lab/extensible-1/type.txt /home/learner/lab/extensible-1/composite.txt /home/learner/lab/extensible-1/shell.txt
goal: |
  Nothing is built for you.

  1. `tables.txt` -- the twelve catalog tables with their row counts, the number of ordinary tables in the catalog schema, the four languages with their trusted flag and their three function columns, how many functions are written in each language, how many languages are trusted, and how many have no call handler
  2. `type.txt` -- the ten behaviour columns of the integer type, then its four function names, then how many columns the type table has, then the four functions with their language and their source, then the type kinds with their counts, then the categories with their counts, then every preferred type, then the type three expressions come out as
  3. `composite.txt` -- a composite type of two columns created, its type row, its relation row, its two attributes, the array type that arrived with it, and three readings of a value of it
  4. `shell.txt` -- a type created with nothing in it, its row, the count that proves it has no array type, the two refusals it gives, the refusal a function taking a C string gives, and the three counts that prove nothing is left
hints:
  - 'The trusted column of the language table is the one that says whether an ordinary role may write a function in it.'
  - 'The relation flag is the type row pointing back at a row in the relation table, so ask whether that column is non-zero rather than printing it.'
  - 'An array type is named after the type with an underscore in front, so look for that name rather than for a flag.'
  - 'Both of the shell type refusals and the one about a C string arrive on the error stream, so redirect both streams into the file.'
solution: |
  cd /home/learner/lab/extensible-1
  # SOLUTION
  cd /home/learner/lab/extensible-1
  psql -w -X -q -d learner -c "drop type if exists ob_pair cascade" -c "drop type if exists ob_shell cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select 'pg_type', count(*) from pg_type union all select 'pg_proc', count(*) from pg_proc union all select 'pg_operator', count(*) from pg_operator union all select 'pg_opclass', count(*) from pg_opclass union all select 'pg_opfamily', count(*) from pg_opfamily union all select 'pg_amop', count(*) from pg_amop union all select 'pg_amproc', count(*) from pg_amproc union all select 'pg_am', count(*) from pg_am union all select 'pg_cast', count(*) from pg_cast union all select 'pg_aggregate', count(*) from pg_aggregate union all select 'pg_language', count(*) from pg_language union all select 'pg_range', count(*) from pg_range" > tables.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'" >> tables.txt 2>&1
  psql -w -X -d learner -tAc "select lanname, lanpltrusted, lanplcallfoid::regproc, lanvalidator::regproc, laninline::regproc from pg_language order by oid" >> tables.txt 2>&1
  psql -w -X -d learner -tAc "select l.lanname, count(*) from pg_proc p join pg_language l on l.oid = p.prolang group by 1 order by 2 desc" >> tables.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_language where lanpltrusted" >> tables.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_language where lanplcallfoid = 0" >> tables.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typlen, typbyval, typtype, typcategory, typispreferred, typisdefined, typdelim, typalign, typstorage from pg_type where typname = 'int4'" > type.txt 2>&1
  psql -w -X -d learner -tAc "select typinput::regproc, typoutput::regproc, typreceive::regproc, typsend::regproc from pg_type where typname = 'int4'" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_attribute where attrelid = 'pg_type'::regclass and attnum > 0 and not attisdropped" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select proname, l.lanname, p.prosrc from pg_proc p join pg_language l on l.oid = p.prolang where proname in ('int4in','int4out','int4recv','int4send') order by 1" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select typtype, count(*) from pg_type group by 1 order by 1" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select typcategory, count(*) from pg_type group by 1 order by 1" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select typcategory, typname from pg_type where typispreferred order by 1, 2" >> type.txt 2>&1
  psql -w -X -d learner -tAc "select pg_typeof(1 + 1), pg_typeof(1 + 1.0), pg_typeof('a' || 1)" >> type.txt 2>&1
  psql -w -X -d learner -c "create type ob_pair as (a int, b text)" > composite.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen, typrelid <> 0, typinput::regproc, typoutput::regproc from pg_type where typname = 'ob_pair'" >> composite.txt 2>&1
  psql -w -X -d learner -tAc "select relname, relkind, relnatts from pg_class where relname = 'ob_pair'" >> composite.txt 2>&1
  psql -w -X -d learner -tAc "select attname, atttypid::regtype, attnum from pg_attribute where attrelid = 'ob_pair'::regclass and attnum > 0 order by attnum" >> composite.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typlen, typelem::regtype, typcategory, typinput::regproc from pg_type where typname = '_ob_pair'" >> composite.txt 2>&1
  psql -w -X -d learner -tAc "select row(1, 'one')::ob_pair, (row(1, 'one')::ob_pair).b, array[row(1, 'one')::ob_pair]" >> composite.txt 2>&1
  psql -w -X -d learner -q -c "drop type ob_pair" >> composite.txt 2>&1
  psql -w -X -d learner -c "create type ob_shell" > shell.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typisdefined, typlen, typinput::regproc, typoutput::regproc from pg_type where typname = 'ob_shell'" >> shell.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from pg_type where typname = '_ob_shell'" >> shell.txt 2>&1
  psql -w -X -d learner -c "select 'x'::ob_shell" >> shell.txt 2>&1
  psql -w -X -d learner -c "create table ob_t (a ob_shell)" >> shell.txt 2>&1
  psql -w -X -d learner -q -c "drop type ob_shell" >> shell.txt 2>&1
  psql -w -X -d learner -c "create function ob_in(cstring) returns int as 'select 1' language sql" >> shell.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'ob%'), (select count(*) from pg_proc where proname like 'ob%'), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)" >> shell.txt 2>&1
checks:
  - name: "The twelve tables and the four languages"
    run: cd /home/learner/lab/extensible-1 && test -s tables.txt && cat tables.txt
    expect: |
      pg_type|621
      pg_proc|3413
      pg_operator|799
      pg_opclass|177
      pg_opfamily|146
      pg_amop|945
      pg_amproc|714
      pg_am|7
      pg_cast|235
      pg_aggregate|161
      pg_language|4
      pg_range|6
      64
      internal|f|-|fmgr_internal_validator|-
      c|f|-|fmgr_c_validator|-
      sql|t|-|fmgr_sql_validator|-
      plpgsql|t|plpgsql_call_handler|plpgsql_validator|plpgsql_inline_handler
      internal|3263
      c|89
      sql|61
      2
      3
  - name: "What a type is"
    run: cd /home/learner/lab/extensible-1 && test -s type.txt && cat type.txt
    expect: |
      int4|4|t|b|N|f|t|,|i|p
      int4in|int4out|int4recv|int4send
      32
      int4in|internal|int4in
      int4out|internal|int4out
      int4recv|internal|int4recv
      int4send|internal|int4send
      b|365
      c|213
      d|5
      m|6
      p|26
      r|6
      A|297
      B|1
      C|213
      D|6
      G|7
      I|2
      N|20
      P|25
      R|12
      S|7
      T|1
      U|20
      V|2
      X|1
      Z|7
      B|bool
      D|timestamptz
      I|inet
      N|float8
      N|oid
      S|text
      T|interval
      V|varbit
      integer|numeric|text
  - name: "A composite type is a type and a relation"
    run: cd /home/learner/lab/extensible-1 && test -s composite.txt && cat composite.txt
    expect: |
      CREATE TYPE
      ob_pair|c|C|-1|t|record_in|record_out
      ob_pair|c|2
      a|integer|1
      b|text|2
      _ob_pair|-1|ob_pair|A|array_in
      (1,one)|one|{"(1,one)"}
  - name: "A type with nothing in it"
    run: cd /home/learner/lab/extensible-1 && test -s shell.txt && cat shell.txt
    expect: |
      CREATE TYPE
      ob_shell|p|f|4|shell_in|shell_out
      0
      ERROR:  type "ob_shell" is only a shell
      LINE 1: select 'x'::ob_shell
                          ^
      ERROR:  type "ob_shell" is only a shell
      LINE 1: create table ob_t (a ob_shell)
                                   ^
      ERROR:  SQL functions cannot have arguments of type cstring
      0|2|0
```

```task
id: p-hx-kinds
title: "An enum, a domain and a range"
folder: /home/learner/lab/extensible-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/extensible-2
  rm -f /home/learner/lab/extensible-2/enum.txt /home/learner/lab/extensible-2/first.txt /home/learner/lab/extensible-2/domain.txt /home/learner/lab/extensible-2/range.txt
goal: |
  Nothing is built for you.

  1. `enum.txt` -- an enum of three labels created, its type row, its labels with their sort order, the three counts that are all zero, the six operators that serve it anyway, and the two operator classes behind them
  2. `first.txt` -- a table of three hundred rows of that enum with an index on it, the count per label, the smallest and largest and the distinct labels in order, and the plan an equality gets with the sequential scan taken away
  3. `domain.txt` -- a domain over integer with a condition, its type row, the two counts that are zero beside the type an addition comes out as, and the refusal a value failing the condition gives
  4. `range.txt` -- a range over integer created, the two type rows it made, its own row in the range table, the two constructor functions that came with it, four readings of a value, and the three counts that prove nothing is left
hints:
  - 'The three counts in the first file are three separate subselects, so write each as its own subselect rather than one select with several counts.'
  - 'The operators that serve every enum are declared over a pseudo-type rather than over your type, so ask for the ones whose left argument is that pseudo-type.'
  - 'The plan only uses the index once the sequential scan is switched off, and the setting and the explain have to be in the same session.'
  - 'The two constructor functions are named after the range type, so find them by that name and print their arguments and result.'
solution: |
  cd /home/learner/lab/extensible-2
  # SOLUTION
  cd /home/learner/lab/extensible-2
  psql -w -X -q -d learner -c "drop table if exists ob_e cascade" -c "drop type if exists ob_mood cascade" -c "drop domain if exists ob_pos cascade" -c "drop type if exists ob_r cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create type ob_mood as enum ('low','mid','high')" > enum.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen, typbyval, typinput::regproc, typoutput::regproc from pg_type where typname = 'ob_mood'" >> enum.txt 2>&1
  psql -w -X -d learner -tAc "select enumlabel, enumsortorder from pg_enum where enumtypid = 'ob_mood'::regtype order by enumsortorder" >> enum.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprleft = 'ob_mood'::regtype), (select count(*) from pg_opclass where opcintype = 'ob_mood'::regtype), (select count(*) from pg_cast where casttarget = 'ob_mood'::regtype)" >> enum.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcode::regproc from pg_operator where oprleft = 'anyenum'::regtype order by oprname" >> enum.txt 2>&1
  psql -w -X -d learner -tAc "select opcname, opcintype::regtype, am.amname, opcdefault from pg_opclass o join pg_am am on am.oid = o.opcmethod where opcintype = 'anyenum'::regtype order by am.amname" >> enum.txt 2>&1
  psql -w -X -d learner -q -c "create table ob_e (id int, m ob_mood)" -c "insert into ob_e select g, (array['low','mid','high'])[1 + g % 3]::ob_mood from generate_series(1, 300) g" -c "create index ob_e_m on ob_e (m)" -c "analyze ob_e" > first.txt 2>&1
  psql -w -X -d learner -tAc "select m, count(*) from ob_e group by 1 order by m" >> first.txt 2>&1
  psql -w -X -d learner -tAc "select min(m), max(m), array_agg(distinct m order by m) from ob_e" >> first.txt 2>&1
  psql -w -X -d learner -q -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from ob_e where m = 'high'" >> first.txt 2>&1
  psql -w -X -d learner -q -c "drop table ob_e" -c "drop type ob_mood" >> first.txt 2>&1
  psql -w -X -d learner -q -c "create domain ob_pos as int check (value > 0)" > domain.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typcategory, typbasetype::regtype, typnotnull, typlen, typinput::regproc from pg_type where typname = 'ob_pos'" >> domain.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_operator where oprleft = 'ob_pos'::regtype), (select count(*) from pg_opclass where opcintype = 'ob_pos'::regtype), pg_typeof(1::ob_pos + 1)" >> domain.txt 2>&1
  psql -w -X -d learner -c "select (-1)::ob_pos" >> domain.txt 2>&1
  psql -w -X -d learner -q -c "drop domain ob_pos" >> domain.txt 2>&1
  psql -w -X -d learner -q -c "create type ob_r as range (subtype = int)" > range.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typcategory, typlen from pg_type where typname like 'ob_r%' order by 1" >> range.txt 2>&1
  psql -w -X -d learner -tAc "select rngsubtype::regtype, rngcollation, (select opcname from pg_opclass where oid = rngsubopc), rngcanonical::regproc, rngsubdiff::regproc from pg_range where rngtypid = 'ob_r'::regtype" >> range.txt 2>&1
  psql -w -X -d learner -tAc "select p.proname, pg_get_function_arguments(p.oid), pg_get_function_result(p.oid) from pg_proc p where p.proname = 'ob_r' order by 2" >> range.txt 2>&1
  psql -w -X -d learner -tAc "select ob_r(2, 7), lower(ob_r(2, 7)), upper(ob_r(2, 7)), 5 <@ ob_r(2, 7)" >> range.txt 2>&1
  psql -w -X -d learner -q -c "drop type ob_r" >> range.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typname like 'ob%'), (select count(*) from pg_proc where proname like 'ob%'), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)" >> range.txt 2>&1
checks:
  - name: "An enum with no operators of its own"
    run: cd /home/learner/lab/extensible-2 && test -s enum.txt && cat enum.txt
    expect: |
      ob_mood|e|E|4|t|enum_in|enum_out
      low|1
      mid|2
      high|3
      0|0|0
      <|anyenum|anyenum|boolean|enum_lt
      <=|anyenum|anyenum|boolean|enum_le
      <>|anyenum|anyenum|boolean|enum_ne
      =|anyenum|anyenum|boolean|enum_eq
      >|anyenum|anyenum|boolean|enum_gt
      >=|anyenum|anyenum|boolean|enum_ge
      enum_ops|anyenum|btree|t
      enum_ops|anyenum|hash|t
  - name: "The enum as a first class column"
    run: cd /home/learner/lab/extensible-2 && test -s first.txt && cat first.txt
    expect: |
      low|100
      mid|100
      high|100
      low|high|{low,mid,high}
                         QUERY PLAN                    
      -------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ob_e
               Recheck Cond: (m = 'high'::ob_mood)
               ->  Bitmap Index Scan on ob_e_m
                     Index Cond: (m = 'high'::ob_mood)
      (5 rows)
  - name: "A domain is its base type with a condition"
    run: cd /home/learner/lab/extensible-2 && test -s domain.txt && cat domain.txt
    expect: |
      ob_pos|d|N|integer|f|4|domain_in
      0|0|integer
      ERROR:  value for domain ob_pos violates check constraint "ob_pos_check"
  - name: "A range brings two types and two functions"
    run: cd /home/learner/lab/extensible-2 && test -s range.txt && cat range.txt
    expect: |
      ob_r|r|R|-1
      ob_r_multirange|m|R|-1
      integer|0|int4_ops|-|-
      ob_r|integer, integer|ob_r
      ob_r|integer, integer, text|ob_r
      [2,7)|2|7|t
      0|2|0
```

```task
id: p-hx-rows
title: "An operator, the methods, and what an install does"
folder: /home/learner/lab/extensible-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/extensible-3
  rm -f /home/learner/lab/extensible-3/operator.txt /home/learner/lab/extensible-3/methods.txt /home/learner/lab/extensible-3/install.txt /home/learner/lab/extensible-3/engines.txt /home/learner/lab/extensible-3/ob.db
goal: |
  Nothing is built for you.

  1. `operator.txt` -- the ten columns of the integer equality operator, the six most overloaded operator names with their counts, three spellings of the same comparison, the refusal three question marks give, then the same three characters made into an operator of your own with the answer it gives and its row
  2. `methods.txt` -- the seven access methods with their type and handler and the number of operator and support rows each has, the handlers as ordinary functions, every pseudo-type on one line with the count, the row behind the sum of integers, and the cast methods and contexts with their counts
  3. `install.txt` -- five catalog counts before and after one extension is installed, the extension dependency rows by catalog, one C function's row, the refusal a statement that does not exist gives, and the three preload settings with their contexts
  4. `engines.txt` -- the MySQL refusals for a type of your own and for a function in a library, its function table count and plugin count and the plugins by kind, then the SQLite refusal for a type and what two columns and one expression report as their kind, then its three extensible counts and its collations, then the counts and the missing file that prove nothing is left in any of the three engines
hints:
  - 'The three question marks are a legal operator name, so the first refusal is the catalogue search failing rather than the spelling being rejected.'
  - 'A dollar sign in a function body inside a double quoted shell argument is expanded before the server sees it, so escape each one.'
  - 'Every pseudo-type on one line means piping the one column result through a translation of newlines into spaces, and then echoing a newline so the next line starts cleanly.'
  - 'The MySQL function statement opens the library immediately, so the refusal is the loader failing rather than the parser.'
solution: |
  cd /home/learner/lab/extensible-3
  # SOLUTION
  cd /home/learner/lab/extensible-3
  psql -w -X -q -d learner -c "drop operator if exists ??? (int, int)" -c "drop function if exists ob_q(int, int)" -c "drop extension if exists citext cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select oprname, oprleft::regtype, oprright::regtype, oprresult::regtype, oprcom::regoper, oprnegate::regoper, oprcode::regproc, oprkind, oprcanmerge, oprcanhash from pg_operator where oprname = '=' and oprleft = 'int4'::regtype and oprright = 'int4'::regtype" > operator.txt 2>&1
  psql -w -X -d learner -tAc "select oprname, count(*) from pg_operator group by 1 order by 2 desc, 1 limit 6" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select 1 = 1, int4eq(1, 1), 1 operator(pg_catalog.=) 1" >> operator.txt 2>&1
  psql -w -X -d learner -c "select 1 ??? 2" >> operator.txt 2>&1
  psql -w -X -d learner -q -c "create function ob_q(int, int) returns int as 'select \$1 * 10 + \$2' language sql immutable" -c "create operator ??? (leftarg = int, rightarg = int, function = ob_q)" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select 1 ??? 2, oprname, oprleft::regtype, oprcode::regproc from pg_operator where oprname = '???'" >> operator.txt 2>&1
  psql -w -X -d learner -q -c "drop operator ??? (int, int)" -c "drop function ob_q(int, int)" >> operator.txt 2>&1
  psql -w -X -d learner -tAc "select am.amname, am.amtype, am.amhandler::regproc, (select count(*) from pg_amop a where a.amopmethod = am.oid), (select count(*) from pg_amproc a join pg_opfamily f on f.oid = a.amprocfamily where f.opfmethod = am.oid) from pg_am am order by am.oid" > methods.txt 2>&1
  psql -w -X -d learner -tAc "select proname, prorettype::regtype, l.lanname, p.probin is null from pg_proc p join pg_language l on l.oid = p.prolang where p.oid in (select amhandler from pg_am) order by 1" >> methods.txt 2>&1
  psql -w -X -d learner -tAc "select typname from pg_type where typtype = 'p' order by 1" | tr '\n' ' ' >> methods.txt 2>&1
  echo >> methods.txt
  psql -w -X -d learner -tAc "select count(*) from pg_type where typtype = 'p'" >> methods.txt 2>&1
  psql -w -X -d learner -tAc "select aggfnoid::regproc, aggkind, aggnumdirectargs, aggtransfn::regproc, aggfinalfn::regproc, aggcombinefn::regproc, aggtranstype::regtype, aggmtransfn::regproc from pg_aggregate where aggfnoid = 'sum(int4)'::regprocedure" >> methods.txt 2>&1
  psql -w -X -d learner -tAc "select castmethod, castcontext, count(*) from pg_cast group by 1, 2 order by 1, 2" >> methods.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type), (select count(*) from pg_proc), (select count(*) from pg_operator), (select count(*) from pg_cast), (select count(*) from pg_opclass)" > install.txt 2>&1
  psql -w -X -d learner -q -c "create extension citext" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type), (select count(*) from pg_proc), (select count(*) from pg_operator), (select count(*) from pg_cast), (select count(*) from pg_opclass)" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select c.relname, count(*) from pg_depend d join pg_class c on c.oid = d.classid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' group by 1 order by 2 desc, 1" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select proname, probin, prosrc, l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where proname = 'citext_eq'" >> install.txt 2>&1
  psql -w -X -d learner -q -c "drop extension citext" >> install.txt 2>&1
  psql -w -X -d learner -c "create statement ob_thing as select 1" >> install.txt 2>&1
  psql -w -X -d learner -tAc "select name, setting = '' as empty, context from pg_settings where name in ('shared_preload_libraries','session_preload_libraries','local_preload_libraries') order by name" >> install.txt 2>&1
  mysql learner -e "create type ob_pair as (a int, b text)" > engines.txt 2>&1
  mysql learner -e "create function ob_f returns integer soname 'nosuch.so'" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from mysql.func; select count(*) as plugins from information_schema.plugins" >> engines.txt 2>&1
  mysql learner -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type" >> engines.txt 2>&1
  sqlite3 ob.db "create type ob_pair as (a int, b text)" >> engines.txt 2>&1
  sqlite3 ob.db "create table ob_t (a int, b text)" "insert into ob_t values (1, char(111, 110, 101))" "select typeof(a), typeof(b) from ob_t" "select typeof(a) from (select char(97) as a)" >> engines.txt 2>&1
  sqlite3 ob.db "select (select count(*) from pragma_function_list), (select count(*) from pragma_module_list), (select count(*) from pragma_collation_list)" >> engines.txt 2>&1
  sqlite3 ob.db "select name from pragma_collation_list order by name" >> engines.txt 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_proc where proname like 'ob%'), (select count(*) from pg_operator where oprname = '???')" >> engines.txt 2>&1
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'" >> engines.txt 2>&1
  rm -f /home/learner/lab/extensible-3/ob.db
  /bin/ls ob.db >> engines.txt 2>&1 || true
checks:
  - name: "An operator is a row with a function behind it"
    run: cd /home/learner/lab/extensible-3 && test -s operator.txt && cat operator.txt
    expect: |
      =|integer|integer|boolean|pg_catalog.=|pg_catalog.<>|int4eq|b|t|t
      =|63
      <>|59
      <|58
      <=|58
      >|58
      >=|58
      t|t|t
      ERROR:  operator does not exist: integer ??? integer
      LINE 1: select 1 ??? 2
                       ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
      12|???|integer|ob_q
  - name: "Seven methods and what they will accept"
    run: cd /home/learner/lab/extensible-3 && test -s methods.txt && cat methods.txt
    expect: |
      heap|t|heap_tableam_handler|0|0
      btree|i|bthandler|285|132
      hash|i|hashhandler|48|76
      gist|i|gisthandler|100|68
      gin|i|ginhandler|15|20
      brin|i|brinhandler|422|382
      spgist|i|spghandler|75|36
      brinhandler|index_am_handler|internal|t
      bthandler|index_am_handler|internal|t
      ginhandler|index_am_handler|internal|t
      gisthandler|index_am_handler|internal|t
      hashhandler|index_am_handler|internal|t
      heap_tableam_handler|table_am_handler|internal|t
      spghandler|index_am_handler|internal|t
      _record any anyarray anycompatible anycompatiblearray anycompatiblemultirange anycompatiblenonarray anycompatiblerange anyelement anyenum anymultirange anynonarray anyrange cstring event_trigger fdw_handler index_am_handler internal language_handler pg_ddl_command record table_am_handler trigger tsm_handler unknown void 
      26
      pg_catalog.sum|n|0|int4_sum|-|int8pl|bigint|int4_avg_accum
      b|a|15
      b|i|49
      f|a|60
      f|e|41
      f|i|65
      i|a|2
      i|i|3
  - name: "What one install statement does"
    run: cd /home/learner/lab/extensible-3 && test -s install.txt && cat install.txt
    expect: |
      621|3413|799|235|177
      623|3460|825|243|180
      pg_proc|50
      pg_operator|26
      pg_cast|8
      pg_opclass|3
      pg_opfamily|3
      pg_type|2
      pg_language|1
      citext_eq|$libdir/citext|citext_eq|c
      ERROR:  syntax error at or near "statement"
      LINE 1: create statement ob_thing as select 1
                     ^
      local_preload_libraries|t|user
      session_preload_libraries|t|superuser
      shared_preload_libraries|t|postmaster
  - name: "The same question in the other two engines"
    run: cd /home/learner/lab/extensible-3 && test -s engines.txt && cat engines.txt
    expect: |
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'type ob_pair as (a int, b text)' at line 1
      ERROR 1126 (HY000) at line 1: Can't open shared library 'nosuch.so' (errno: 11 /usr/lib/mysql/plugin/nosuch.so: cannot open shared object file: No such file or directory)
      n
      0
      plugins
      49
      plugin_type	n
      AUDIT	2
      AUTHENTICATION	4
      DAEMON	2
      FTPARSER	1
      INFORMATION SCHEMA	27
      STORAGE ENGINE	13
      Error: in prepare, near "type": syntax error
        create type ob_pair as (a int, b text)
               ^--- error here
      integer|text
      text
      211|20|5
      BINARY
      NOCASE
      RTRIM
      decimal
      uint
      1|0|2|0
      n
      0
      ls: cannot access 'ob.db': No such file or directory
```
