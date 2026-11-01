---
id: json-vs-jsonb
title: "json versus jsonb"
summary: "Two types for the same text, one that keeps it and one that rebuilds it, with the storage, the operators and the indexes each one gets."
minutes: 45
objectives:
  - "Read the two catalogue rows and say what each type stores"
  - "Predict what jsonb changes about a document and what json keeps"
  - "Measure what each type costs for a small document and for a large one"
  - "Name the operators, functions and indexes only jsonb has"
  - "Choose one of the two for a column you are about to create"
---

A column that holds a document is a decision you make once and live with for
years, and Postgres gives you two types to make it with. They take the same
text, they accept the same syntax, and the first time you use either one it
looks like the choice does not matter. It matters a great deal, and the whole
of the difference comes from one sentence: `json` stores the text you gave it
and `jsonb` throws the text away and stores the document.

Everything in this lesson follows from that. The type that keeps the text is
cheap to write and can do almost nothing afterwards. The type that keeps the
document costs more to write, changes your document on the way in, and is the
only one of the two that can be compared, grouped, indexed or searched. The
lesson measures both sides of that rather than asserting it, and ends with the
same question in MySQL, which has one type, and in SQLite, which has none.

## Two rows in the catalogue

Both types are ordinary rows in the type catalogue, and reading them together
says most of what they have in common.

```console runnable
$ psql -w -d learner -c "select oid, typname, typlen, typstorage, typcategory from pg_type where typname in ('json', 'jsonb') order by oid"
 oid  | typname | typlen | typstorage | typcategory 
------+---------+--------+------------+-------------
  114 | json    |     -1 | x          | U
 3802 | jsonb   |     -1 | x          | U
(2 rows)
```

The two oids are fixed numbers you will see again in error messages and in
`pg_proc` argument lists. `typlen` is -1 for both, which is how the catalogue
spells a variable length type: a value carries its own length rather than
occupying a fixed number of bytes. `typstorage` is `x` for both, the most
permissive setting there is, meaning a value may be compressed and may be
moved out of the row into the type's overflow table, which is the mechanism
the module on [[physical-storage]] covers and which turns up in this lesson
when the document gets large. `typcategory` is `U` for both, the category for
types that do not belong to any of the standard families, so neither type is a
string, a number or an array as far as the planner is concerned.

Nothing in those two rows tells the two types apart. The difference is in what
their input functions do.

## The same text, two values

Give both types the same object with the keys in the wrong order.

```console runnable
$ psql -w -d learner -c "select '{\"b\": 1, \"a\": 2}'::json as as_json, '{\"b\": 1, \"a\": 2}'::jsonb as as_jsonb"
     as_json      |     as_jsonb     
------------------+------------------
 {"b": 1, "a": 2} | {"a": 2, "b": 1}
(1 row)
```

The json value printed back exactly what was typed. The jsonb value printed
the keys the other way round. Nothing was lost, the document means the same
thing, and that is already the whole difference: one of the two columns is the
text, the other is a parsed document with its own idea of how to write itself
down.

That reordering is not free, and the cost is visible in the size.

```console runnable
$ psql -w -d learner -c "select pg_column_size('{\"b\": 1, \"a\": 2}'::json) as json_bytes, pg_column_size('{\"b\": 1, \"a\": 2}'::jsonb) as jsonb_bytes, length('{\"b\": 1, \"a\": 2}') as characters"
 json_bytes | jsonb_bytes | characters 
------------+-------------+------------
         20 |          44 |         16
(1 row)
```

Sixteen characters of text became twenty bytes as json: the sixteen characters
plus the four byte length header every variable length value carries. The same
sixteen characters became forty four bytes as jsonb, nearly three times as
much, because jsonb does not store characters at all. It stores a header, an
entry per key and per value with the offset and the type of each, the key names
as bytes, and the two numbers as `numeric` values. For a document this small
the bookkeeping is larger than the document.

## What jsonb throws away

The reordering was the first thing jsonb changed. There are four more, and each
one is something somebody has been surprised by.

Whitespace does not survive.

```console runnable
$ psql -w -d learner -c "select '{ \"x\" : 1 }'::json as json_kept, '{ \"x\" : 1 }'::jsonb as jsonb_rebuilt"
  json_kept  | jsonb_rebuilt 
-------------+---------------
 { "x" : 1 } | {"x": 1}
(1 row)
```

The json value kept the spaces around the colon because they were in the text.
The jsonb value printed itself with the one space Postgres puts after a colon,
because it is printing a document rather than echoing a string. If you are
storing a document whose exact formatting matters, for instance because you
are going to compare it byte for byte against a copy somebody else holds, json
is the only one of the two that can do it.

Key order does not survive either, and the order it comes back in is worth
knowing rather than guessing.

```console runnable
$ psql -w -d learner -c "select '{\"zz\": 1, \"a\": 2, \"mmm\": 3, \"b\": 4}'::jsonb as key_order"
              key_order              
-------------------------------------
 {"a": 2, "b": 4, "zz": 1, "mmm": 3}
(1 row)
```

Four keys went in as `zz`, `a`, `mmm`, `b` and came back as `a`, `b`, `zz`,
`mmm`. That is not alphabetical. jsonb sorts the keys of an object by length
first and then by their bytes, because the length is the first thing it has to
write down for each key and sorting that way makes the lookup inside a document
a binary search. The practical reading is that a jsonb object has no order you
chose, and any code that cares which key comes first is reading something
Postgres is free to change.

Duplicate keys do not survive.

```console runnable
$ psql -w -d learner -c "select '{\"a\": 1, \"a\": 2}'::json as json_doc, '{\"a\": 1, \"a\": 2}'::jsonb as jsonb_doc"
     json_doc     | jsonb_doc 
------------------+-----------
 {"a": 1, "a": 2} | {"a": 2}
(1 row)
```

Two keys called `a` went in. The json value kept both, which is the only
honest thing a type that stores text can do. The jsonb value kept one, the
last one, which is what the JSON specification says a parser should do. Both
answers are defensible and they are different, and the one that surprises
people is the json one, because reading a key out of a json document with a
duplicate gives the same answer jsonb would.

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1, \"a\": 2}'::json) ->> 'a' as from_json, ('{\"a\": 1, \"a\": 2}'::jsonb) ->> 'a' as from_jsonb"
 from_json | from_jsonb 
-----------+------------
 2         | 2
(1 row)
```

Both said 2. The json value still has both keys in it, and the operator that
reads a key walks the text and returns the last match. So the duplicate is
preserved in storage and invisible through the operators, which is the worst
of both worlds and a good argument against json for data you did not write
yourself.

Number literals do not survive.

```console runnable
$ psql -w -d learner -c "select '{\"n\": 1e3}'::json as json_number, '{\"n\": 1e3}'::jsonb as jsonb_number"
 json_number | jsonb_number 
-------------+--------------
 {"n": 1e3}  | {"n": 1000}
(1 row)
```

The author wrote `1e3`. The json value still says `1e3` because that is the
text. The jsonb value says 1000, because `1e3` was parsed into a `numeric` and
`numeric` has no memory of having been written in exponent form. A document
round tripped through jsonb is not the document you handed over, even when
every value in it is unchanged.

## The number that grows

The number case has a tail that is worth seeing, because it is the one place
where jsonb stores much more than json rather than a little more.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select length(('1e100000'::json)::text) as json_characters, length(('1e100000'::jsonb)::text) as jsonb_characters"
8|100001
```

Eight characters of text stayed eight characters as json. As jsonb they became
a hundred thousand and one characters, because `1e100000` is a perfectly valid
`numeric` and `numeric` writes itself out in full. The document is the same
number either way, and one of the two values is twelve thousand times the size
of the other.

There is a limit, and it belongs to `numeric` rather than to jsonb.

```console runnable
$ psql -w -d learner -c "select '1e1000000'::jsonb" 2>&1
ERROR:  value overflows numeric format
LINE 1: select '1e1000000'::jsonb
               ^
```

One more zero in the exponent and the value overflows the numeric format. The
same text is accepted by json without a word, because json never looked at the
number. So the set of documents the two types accept is not the same, and json
accepts strictly more.

## What each one refuses

The number overflow is one refusal only jsonb makes. The famous one is the
null character.

```console runnable
$ psql -w -d learner -c "select '{\"a\": \"\u0000\"}'::json is not null as json_took_it"
 json_took_it 
--------------
 t
(1 row)
```

```console runnable
$ psql -w -d learner -c "select '{\"a\": \"\u0000\"}'::jsonb" 2>&1
ERROR:  unsupported Unicode escape sequence
LINE 1: select '{"a": "\u0000"}'::jsonb
               ^
DETAIL:  \u0000 cannot be converted to text.
CONTEXT:  JSON data, line 1: {"a": "\u0000...
```

A JSON string may contain the escape `\u0000`, and Postgres has nowhere to put
it: a jsonb string is stored as server text and server text cannot contain a
zero byte. The detail line says so in as many words. The json value took the
document because it never decoded the escape, and a later attempt to read that
key out of the json value with a text returning operator will fail at that
point instead, which moves the error from the insert to the query.

Both types refuse text that is not JSON, with the same message, because they
share the same parser up to the point where one of them starts building.

```console runnable
$ psql -w -d learner -c "select '{\"a\": }'::json" 2>&1
ERROR:  invalid input syntax for type json
LINE 1: select '{"a": }'::json
               ^
DETAIL:  Expected JSON value, but found "}".
CONTEXT:  JSON data, line 1: {"a": }
```

```console runnable
$ psql -w -d learner -c "select '{\"a\": }'::jsonb" 2>&1 | head -2
ERROR:  invalid input syntax for type json
LINE 1: select '{"a": }'::jsonb
```

The error names the type as json in both cases, including when the cast asked
for jsonb, which is the parser reporting on the syntax it was given rather
than on the column it was filling.

Since version 16 there is also a way to ask the question without raising
anything.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '{\"a\":1}' is json as is_json, '{\"a\":1}' is json object as is_object, '[1]' is json array as is_array, '1' is json scalar as is_scalar, '{\"a\":1,\"a\":2}' is json with unique keys as unique_keys, '{]' is json as broken"
t|t|t|t|f|f
```

The `IS JSON` predicate takes an optional word for the shape you expect, so a
check constraint can require an object rather than just valid JSON, and
`WITH UNIQUE KEYS` is the one piece of validation neither type does on its own.
Our duplicate document answers false for that and true for everything else,
and the broken text answers false without an error.

## What a document costs

The forty four bytes against twenty was one measurement on one tiny document.
Here are the extremes.

```console runnable
$ psql -w -d learner -c "select pg_column_size('{}'::json) as empty_json, pg_column_size('{}'::jsonb) as empty_jsonb, pg_column_size('[]'::json) as empty_array_json, pg_column_size('[]'::jsonb) as empty_array_jsonb, pg_column_size('1'::json) as one_json, pg_column_size('1'::jsonb) as one_jsonb"
 empty_json | empty_jsonb | empty_array_json | empty_array_jsonb | one_json | one_jsonb 
------------+-------------+------------------+-------------------+----------+-----------
          6 |           8 |                6 |                 8 |        5 |        20
(1 row)
```

An empty object costs six bytes as json, which is two characters and the
header. As jsonb it costs eight, which is the header and a four byte container
header with nothing in it. An empty array is the same both ways. The scalar 1
costs five bytes as json and twenty as jsonb: the header, the container header,
one entry, and the number as a `numeric`. If what you are storing is a single
number, jsonb is four times the size and neither type is the right answer.

Real documents are bigger than that, so measure a thousand of them.

```console runnable
$ psql -w -q -d learner -c "create table jv_t3 (id int, doc json, docb jsonb)" -c "insert into jv_t3 select i, format('{\"id\": %s, \"name\": \"reading %s\", \"tags\": [\"a\", \"b\"], \"ok\": true, \"score\": %s}', i, i, i % 100)::json, format('{\"id\": %s, \"name\": \"reading %s\", \"tags\": [\"a\", \"b\"], \"ok\": true, \"score\": %s}', i, i, i % 100)::jsonb from generate_series(1, 1000) i" > /dev/null && echo "a thousand documents stored twice"
a thousand documents stored twice
```

```console runnable
$ psql -w -d learner -c "select sum(pg_column_size(doc)) as json_bytes, sum(pg_column_size(docb)) as jsonb_bytes, round(sum(pg_column_size(docb))::numeric / sum(pg_column_size(doc)), 2) as jsonb_over_json from jv_t3"
 json_bytes | jsonb_bytes | jsonb_over_json 
------------+-------------+-----------------
      79686 |      108980 |            1.37
(1 row)
```

A thousand documents with five keys each: eighty thousand bytes as text and a
hundred and nine thousand as jsonb, which is a little over a third more. That
ratio is the one to carry around. It is not the three to one of the sixteen
byte document, because the per key bookkeeping is a fixed cost and real
documents have more content per key than a one digit number.

Now make one document large enough that the storage mechanism takes over.

```console runnable
$ psql -w -q -d learner -c "create table jv_t4 (doc json, docb jsonb)" -c "insert into jv_t4 select x::json, x::jsonb from (select format('{\"blob\": \"%s\"}', repeat('ab', 50000)) as x) s" > /dev/null && echo "one document of a hundred thousand characters"
one document of a hundred thousand characters
```

```console runnable
$ psql -w -d learner -c "select length(doc::text) as characters, pg_column_size(doc) as json_bytes, pg_column_size(docb) as jsonb_bytes from jv_t4"
 characters | json_bytes | jsonb_bytes 
------------+------------+-------------
     100012 |       1171 |        1170
(1 row)
```

A hundred thousand characters of a repeating pattern. As json it is one
thousand one hundred and seventy one bytes on disk, and as jsonb one thousand
one hundred and seventy. The difference is one byte in a document where the
uncompressed difference would have been thousands, because `typstorage` of `x`
let Postgres compress the value, and the compressed size depends on the
content rather than on which of the two types held it. The reading is that
jsonb costs more for small documents and costs the same for large ones, so the
storage argument for json is an argument about many small documents and not
about big ones.

## What you can do with each

The sizes are the part people expect. The operator list is the part that
decides the question.

```console runnable
$ psql -w -d learner -c "select oprname, format_type(oprright, null) as right_side from pg_operator where format_type(oprleft, null) = 'json' order by oprname, 2"
 oprname | right_side 
---------+------------
 #>      | text[]
 #>>     | text[]
 ->      | integer
 ->      | text
 ->>     | integer
 ->>     | text
(6 rows)
```

Six rows, and only four operator names: an arrow for a key or an array index,
a double arrow for the same thing returning text, and the two path versions
that take an array of keys. Everything json can do is in that list. There is
no comparison, no containment, no existence test, no concatenation and no
delete.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select format_type(oprleft, null) as left_side, count(*) as operators from pg_operator where format_type(oprleft, null) in ('json', 'jsonb') group by 1 order by 1"
json|6
jsonb|24
```

```console runnable
$ psql -w -d learner -tA -c "select distinct oprname from pg_operator where format_type(oprleft, null) = 'jsonb' order by 1"
#-
#>
#>>
-
->
->>
<
<=
<>
<@
=
>
>=
?
?&
?|
@>
@?
@@
||
```

Twenty names against four. The comparison set is there, which is what makes
`order by` and `group by` possible. `@>` and `<@` are containment, `?` and its
two variants ask whether a key exists, `@?` and `@@` take a jsonpath
expression, `||` concatenates two documents and `-` and `#-` delete a key or a
path. Two of them are the reason most documents end up in jsonb at all.

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1, \"b\": 2}'::jsonb) @> '{\"a\": 1}' as contains_it, ('{\"a\": 1}'::jsonb) ? 'a' as has_the_key"
 contains_it | has_the_key 
-------------+-------------
 t           | t
(1 row)
```

Containment and key existence are single operator questions on jsonb, and both
are indexable. On json they are not questions you can ask.

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1, \"b\": 2}'::json) @> '{\"a\": 1}'" 2>&1 | head -2
ERROR:  operator does not exist: json @> unknown
LINE 1: select ('{"a": 1, "b": 2}'::json) @> '{"a": 1}'
```

The error is worth reading rather than skipping: there is no such operator,
not a type mismatch. Nobody wrote a containment operator for a type that
stores text, because answering it would mean parsing the text on every row.

The function lists are the same story one level down.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select format_type(t.oid, null) as takes, count(*) as functions from pg_type t join pg_proc p on t.oid = any (p.proargtypes) where t.typname in ('json', 'jsonb') and p.pronamespace = 'pg_catalog'::regnamespace group by 1 order by 1"
json|28
jsonb|81
```

```console runnable
$ psql -w -d learner -tA -c "select count(distinct substring(p.proname, 7)) as pairs from pg_proc p where p.proname like 'jsonb#_%' escape '#' and p.pronamespace = 'pg_catalog'::regnamespace and exists (select 1 from pg_proc q where q.proname = 'json_' || substring(p.proname, 7))"
40
```

```console runnable
$ psql -w -d learner -tA -c "select distinct substring(p.proname, 7) as only_in_jsonb from pg_proc p where p.proname like 'jsonb#_%' escape '#' and p.pronamespace = 'pg_catalog'::regnamespace and not exists (select 1 from pg_proc q where q.proname = 'json_' || substring(p.proname, 7)) order by 1"
cmp
concat
contained
contains
delete
delete_path
eq
exists
exists_all
exists_any
ge
gt
hash
hash_extended
insert
le
lt
ne
path_exists
path_exists_opr
path_exists_tz
path_match
path_match_opr
path_match_tz
path_query
path_query_array
path_query_array_tz
path_query_first
path_query_first_tz
path_query_tz
populate_record_valid
pretty
set
set_lax
subscript_handler
```

Twenty eight functions take a json argument and eighty one take a jsonb one.
Forty names exist in both spellings, which is the pair you get for the common
work: building a document, turning one into rows, reading a field out of one.
The thirty five in that list have no json twin at all, and reading down it is
a quick tour of everything the second type bought. The comparison and hashing
support functions are there because they are what the index access methods
call. `set`, `insert`, `delete_path` and `concat` are there because a document
you can modify has to be a document rather than a string. The nine `path`
entries are the jsonpath implementation. `subscript_handler` is there because
a jsonb value can be read with brackets.

Two of them are worth seeing on their own, starting with the one everybody
reaches for first.

```console runnable
$ psql -w -d learner -c "select jsonb_pretty('{\"b\": 1, \"a\": {\"c\": 2}}') as printed"
    printed     
----------------
 {             +
     "a": {    +
         "c": 2+
     },        +
     "b": 1    +
 }
(1 row)
```

```console runnable
$ psql -w -d learner -c "select json_pretty('{\"a\": 1}'::json)" 2>&1 | head -3
ERROR:  function json_pretty(json) does not exist
LINE 1: select json_pretty('{"a": 1}'::json)
               ^
```

There is no `json_pretty`. If you want a document printed for a human and the
column is json, you cast it to jsonb first, which also reorders the keys and
rewrites the numbers.

```console runnable
$ psql -w -d learner -c "select jsonb_set('{\"a\": 1}'::jsonb, '{a}', '2') as changed, ('{\"a\": 1}'::jsonb)['a'] as subscripted"
 changed  | subscripted 
----------+-------------
 {"a": 2} | 1
(1 row)
```

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1}'::json)['a']" 2>&1 | head -2
ERROR:  cannot subscript type json because it does not support subscripting
LINE 1: select ('{"a": 1}'::json)['a']
```

Setting a key gives a new document back, because a jsonb value is immutable
like every other value in SQL, and the bracket syntax reads a key the way an
array element is read. The json value cannot be subscripted at all, and the
error says why in the plainest terms the server has.

## Equality, grouping and indexes

A type with no equality operator is missing more than an operator.

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1}'::jsonb) = ('{ \"a\" : 1 }'::jsonb) as the_same_document"
 the_same_document 
-------------------
 t
(1 row)
```

Two documents written differently are the same jsonb value, which is what
equality on a parsed document ought to mean.

```console runnable
$ psql -w -d learner -c "select ('{\"a\": 1}'::json) = ('{\"a\": 1}'::json)" 2>&1 | head -2
ERROR:  operator does not exist: json = json
LINE 1: select ('{"a": 1}'::json) = ('{"a": 1}'::json)
```

There is no equality for json, and the consequences reach much further than
writing `=` by hand.

```console runnable
$ psql -w -d learner -c "select count(distinct docb) as distinct_documents from jv_t3"
 distinct_documents 
--------------------
               1000
(1 row)
```

```console runnable
$ psql -w -d learner -c "select count(distinct doc) from jv_t3" 2>&1 | head -2
ERROR:  could not identify an equality operator for type json
LINE 1: select count(distinct doc) from jv_t3
```

`distinct` needs equality. So does `group by`, so does a unique constraint, so
does `union`, and so does any plan node that has to put rows in groups. A json
column is excluded from all of them, and the error always names the missing
equality operator rather than the thing you were trying to do.

Indexes need equality too, or at least an operator class, and there is exactly
one type with any.

```console runnable
$ psql -w -d learner -c "select am.amname, opc.opcname, opc.opcdefault from pg_opclass opc join pg_am am on am.oid = opc.opcmethod where opc.opcintype in ('json'::regtype, 'jsonb'::regtype) order by 1, 2"
 amname |    opcname     | opcdefault 
--------+----------------+------------
 btree  | jsonb_ops      | t
 gin    | jsonb_ops      | t
 gin    | jsonb_path_ops | f
 hash   | jsonb_ops      | t
(4 rows)
```

Four operator classes and every one of them is for jsonb: a default for btree,
a default for gin, a default for hash, and a second gin class called
`jsonb_path_ops`, which the module on [[the-other-index-types]] takes apart.
There is no row for json.

```console runnable
$ psql -w -d learner -c "create index jv_t3_bx on jv_t3 (docb)" 2>&1
CREATE INDEX
```

```console runnable
$ psql -w -d learner -c "create index jv_t3_bj on jv_t3 (doc)" 2>&1 | head -2
ERROR:  data type json has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

```console runnable
$ psql -w -d learner -c "create index jv_t3_gj on jv_t3 using gin (doc)" 2>&1 | head -2
ERROR:  data type json has no default operator class for access method "gin"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

A plain index on the jsonb column is created without comment. The same index
on the json column is refused, and the hint is the server telling you what
would have to exist for it to work. The gin attempt is refused with the same
sentence and a different access method name.

There is a way round it, and it is the way people usually find.

```console runnable
$ psql -w -d learner -c "create index jv_t3_gx on jv_t3 using gin ((doc::jsonb))" 2>&1
CREATE INDEX
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select c.relname, am.amname from pg_class c join pg_am am on am.oid = c.relam where c.relname like 'jv#_t3#_%' escape '#' order by 1"
jv_t3_bx|btree
jv_t3_gx|gin
```

An index on an expression indexes the result of the expression, and the
expression here is a cast to jsonb. It works, and it costs a cast of every
document on every insert and on every query that wants to use the index, which
is a strange price to pay for having chosen the other type. If you find
yourself writing that index, the column wanted to be jsonb.

## Converting between them

The casts are the last thing in the catalogue worth reading.

```console runnable
$ psql -w -d learner -c "select castsource::regtype as from_type, casttarget::regtype as to_type, castcontext from pg_cast where castsource in ('json'::regtype, 'jsonb'::regtype) or casttarget in ('json'::regtype, 'jsonb'::regtype) order by 1, 2"
 from_type |     to_type      | castcontext 
-----------+------------------+-------------
 json      | jsonb            | a
 jsonb     | boolean          | e
 jsonb     | bigint           | e
 jsonb     | smallint         | e
 jsonb     | integer          | e
 jsonb     | json             | a
 jsonb     | real             | e
 jsonb     | double precision | e
 jsonb     | numeric          | e
(9 rows)
```

Nine rows. json to jsonb and jsonb to json are both assignment casts, so
either one happens on its own when a value of one type is stored in a column of
the other. The other seven go from jsonb to a number or a boolean and are
explicit, so you have to write the cast yourself. There is no row at all for
either type to text, because printing a value is the type's output function
rather than a cast, which is the distinction the module on
[[type-conversion]] draws.

Converting json to jsonb is lossy in exactly the five ways this lesson
measured, and converting back does not restore any of them.

## The same question in MySQL

MySQL has one document type, it is binary, and it behaves like jsonb.

```console runnable
$ mysql learner -e "create table jv_t1 (id int primary key, doc json); insert into jv_t1 values (1, '{ \"b\" : 1,   \"a\" : 2 }'), (2, '{\"a\": 1, \"a\": 2}'); select id, doc, json_storage_size(doc) as bytes, length(doc) as characters from jv_t1 order by id"
id	doc	bytes	characters
1	{"a": 2, "b": 1}	21	16
2	{"a": 2}	13	8
```

The type is called `json` and there is no text spelling of it. The storage size
function reports twenty one bytes for a sixteen character document, which is
the same kind of overhead jsonb pays, and the second row shows the two things
jsonb also does: the keys came back sorted and the duplicate key kept its last
value. The length function reports the length of the document as it prints,
not of the text that was inserted.

```console runnable
$ mysql learner -N --raw -e "select json_pretty(doc) from jv_t1 where id = 1"
{
  "a": 2,
  "b": 1
}
```

Printing it for a human is built in, which Postgres only offers for jsonb.

```console runnable
$ mysql learner -e "insert into jv_t1 values (3, '{\"a\": }')" 2>&1 | head -2
ERROR 3140 (22032) at line 1: Invalid JSON text: "Invalid value." at position 6 in value for column 'jv_t1.doc'.
```

Invalid text is refused at insert time with the position in the value, so a
MySQL document column cannot hold text that is not JSON. There is no way to
ask for the json behaviour of the other engine, because the type that stores
text is called `varchar` and has no document operators at all.

```console runnable
$ mysql learner -e "select id, doc = cast('{\"a\": 2, \"b\": 1}' as json) as the_same_document from jv_t1 order by id"
id	the_same_document
1	1
2	0
```

Equality compares documents rather than text, so the differently formatted
copy of the first row is equal to it and the deduplicated second row is not.

Where MySQL differs is the index.

```console runnable
$ mysql learner -e "create index jv_i on jv_t1 (doc)" 2>&1 | head -2
ERROR 3152 (42000) at line 1: JSON column 'doc' supports indexing only via generated columns on a specified JSON path.
```

```console runnable
$ mysql learner -e "create table jv_t2 (id int primary key, doc json, a int generated always as (doc ->> '\$.a') stored, key (a)); insert into jv_t2 (id, doc) values (1, '{\"a\": 7}'); select id, a from jv_t2"
id	a
1	7
```

A document column cannot be indexed directly in any form, and the error names
the only route: a generated column that extracts one path, which is then an
ordinary indexed column of an ordinary type. There is no equivalent of a gin
index over the whole document, so a MySQL schema that needs to search inside
documents declares the paths it will search in advance. That is a real
difference in what the two engines let you postpone.

## And in SQLite

SQLite has no document type at all, which is less of a problem than it sounds.

```console runnable
$ sqlite3 -table jv.db "select typeof('{\"b\":1,\"a\":2}') as stored_as, length('{\"b\":1,\"a\":2}') as characters"
+-----------+------------+
| stored_as | characters |
+-----------+------------+
| text      | 13         |
+-----------+------------+
```

A document in SQLite is text in a column with no declared type, and the storage
is the characters. There is no reordering and no validation, because nothing
parsed it.

```console runnable
$ sqlite3 -table jv.db "select json('{ \"b\" : 1, \"a\" : 2, \"a\" : 3 }') as minified"
+---------------------+
|      minified       |
+---------------------+
| {"b":1,"a":2,"a":3} |
+---------------------+
```

The function that minifies a document strips the whitespace and does nothing
else: the keys are in the order they were written and both copies of the
duplicate key are still there. That is json behaviour, from a function rather
than from a type.

```console runnable
$ sqlite3 -table jv.db "select length(jsonb('{\"a\": 1, \"b\": 2, \"c\": 3}')) as jsonb_bytes, length(json('{\"a\": 1, \"b\": 2, \"c\": 3}')) as text_bytes, typeof(jsonb('{\"a\": 1}')) as a_jsonb_value_is"
+-------------+------------+------------------+
| jsonb_bytes | text_bytes | a_jsonb_value_is |
+-------------+------------+------------------+
| 14          | 19         | blob             |
+-------------+------------+------------------+
```

Since version 3.45 there is a binary form as well, returned by a function
rather than stored in a column of its own, and it is a blob. Fourteen bytes
against nineteen of text, so unlike Postgres the binary form here is smaller
than the text, because SQLite's format is a compact tag and length encoding
rather than an array of offsets.

```console runnable
$ sqlite3 -table jv.db "select json_valid('{ \"b\" : 1 }') as valid, json_valid('{]') as broken, json_extract(jsonb('{\"a\": 1}'), '\$.a') as from_the_blob"
+-------+--------+---------------+
| valid | broken | from_the_blob |
+-------+--------+---------------+
| 1     | 0      | 1             |
+-------+--------+---------------+
```

```console runnable
$ sqlite3 jv.db "select json_extract('{\"a\": }', '\$.a')" 2>&1
Error: stepping, malformed JSON
```

Validity is a function you call rather than a promise the column makes, and
reading a key out of a malformed document fails when the row is produced
rather than when it was stored. A column constrained with a check on
`json_valid` is the nearest SQLite gets to the Postgres behaviour.

```console runnable
$ sqlite3 -table jv.db "select count(*) as json_functions from pragma_function_list where name like 'json%'"
+----------------+
| json_functions |
+----------------+
| 32             |
+----------------+
```

```console runnable
$ sqlite3 jv.db "create table jv_t1 (id integer primary key, doc text); create index jv_i on jv_t1 (doc)" && echo "sqlite indexed the column that holds the documents"
sqlite indexed the column that holds the documents
```

Thirty two functions, and an ordinary index on the column is accepted without
comment, because to SQLite that column holds text and an index on text is an
ordinary thing. It indexes the whole document as a string, so it answers
questions about documents being equal and nothing about what is inside them,
which the module on [[indexes]] would call a useless index with a cheerful
face. The way to index inside a document in SQLite is an index on an
expression that extracts a path, which is the same answer MySQL gives.

## Clearing up

Everything the lesson made goes away, and the two types are still there.

```console runnable
$ psql -w -q -d learner -c "drop table jv_t3, jv_t4" > /dev/null && mysql learner -e "drop table jv_t1, jv_t2" && rm -f jv.db && echo "cleaned up"
cleaned up
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'jv#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname in ('json', 'jsonb')) as document_types"
0|2
```

## What to remember

The one sentence that generates every other difference is that json stores the
text and jsonb stores the parsed document.

jsonb changes your document on the way in, in five ways: whitespace goes, keys
are reordered by length and then by bytes, duplicate keys lose all but the
last, number literals are rewritten as `numeric`, and the escape for a null
character is refused outright.

json accepts strictly more documents than jsonb, and a number too large for
`numeric` is the clearest example.

jsonb costs more for a small document, about a third more for a realistic one,
and the same for a large one, because a large value is compressed and the
compressed size depends on the content rather than on the type.

json has four operators and twenty eight functions, and no equality, so a json
column cannot be compared, grouped, made unique or indexed.

jsonb has twenty operators and eighty one functions, three operator classes,
containment, key existence and jsonpath, and that is the list people are
actually choosing when they choose a type.

The default answer is jsonb, and the reason to pick json is a need to give back
exactly the bytes you were given, which is a document archive rather than a
document store.

An expression index on a cast makes a json column indexable and means the
column wanted to be jsonb.

MySQL has one document type and it behaves like jsonb, except that it cannot be
indexed except through a generated column on a named path.

SQLite has no document type, stores documents as text, and offers the json
behaviour as a set of functions, with a binary form that is smaller than the
text rather than larger.
```quiz
id: jv-q1
question: What is the difference between the two document types in one sentence?
options:
  - text: json stores the text it was given and jsonb stores the parsed document
    correct: true
    explain: Every other difference follows from that. The type that keeps the text can hand back exactly what it was given and can do almost nothing else, because answering any question about the document would mean parsing the text again on every row. The type that keeps the document can be compared, indexed and searched, and cannot hand back the text.
  - text: jsonb is compressed and json is not
    why: Both have typstorage x, so both may be compressed. The measurement on a large document shows them within one byte of each other.
  - text: jsonb validates the document and json does not
    why: Both run the same parser and refuse the same broken text with the same message. jsonb refuses a little more, but validation is not the difference.
  - text: json is the older type kept for compatibility and the two are otherwise the same
    why: json is older, but it is not deprecated and it is not equivalent. It has four operators against twenty and no equality at all.
```
```quiz
id: jv-q2
question: An object is stored as jsonb with the keys zz, a, mmm, b. In what order do they come back?
options:
  - text: a, b, zz, mmm, because jsonb sorts keys by length first and then by their bytes
    correct: true
    explain: The length is the first thing the format has to record for each key, and sorting that way makes looking a key up inside a document a binary search. The practical reading is that a jsonb object has no order you chose, so any code that depends on which key comes first is reading something the server is free to change.
  - text: a, b, mmm, zz, because jsonb sorts keys alphabetically
    why: Alphabetical would put mmm before zz. The measurement shows zz first, because it is shorter.
  - text: zz, a, mmm, b, because jsonb preserves the order it was given
    why: That is what the json column does. jsonb rebuilt the object and chose its own order.
  - text: It is not defined and varies between rows
    why: It is entirely defined. The same keys always come back in the same order.
```
```quiz
id: jv-q3
question: A document with two keys both called a is stored in a json column, and the key is read back with the double arrow operator. What happens?
options:
  - text: The last value is returned, and both keys are still in storage
    correct: true
    explain: The text was kept exactly, so both duplicates are there, and the operator walks the text and returns the last match, which is what the specification says a parser should do. So the duplicate is preserved where nobody can see it and invisible through every operator, which is the worst of the two behaviours and a good argument against json for documents you did not write yourself.
  - text: An error is raised, because the document is ambiguous
    why: Neither type raises anything for a duplicate key. Only the IS JSON predicate with the unique keys clause reports it, and it reports false rather than failing.
  - text: The first value is returned
    why: Both types answer with the last value.
  - text: The duplicate was removed when the value was stored
    why: That is the jsonb behaviour. A json value keeps the text as typed.
```
```quiz
id: jv-q4
question: A document containing the number written as 1e3 is stored in both types. What comes back?
options:
  - text: json gives back 1e3 and jsonb gives back 1000
    correct: true
    explain: json kept the text, so the literal is still the literal. jsonb parsed the number into a numeric, and a numeric has no memory of having been written in exponent form. A document round tripped through jsonb is not the document you handed over, even when every value in it has the same meaning.
  - text: Both give back 1000, because both parse the number
    why: json never looks inside a number. It stores characters.
  - text: Both give back 1e3, because neither rewrites a value
    why: jsonb rewrites every number, because it stores numerics rather than text.
  - text: jsonb refuses the exponent form
    why: It accepts it and converts it. The only numbers it refuses are ones too large for numeric.
```
```quiz
id: jv-q5
question: Which statement about the size of the two types is right?
options:
  - text: jsonb costs more for a small document, about a third more for a realistic one, and the same for a large one
    correct: true
    explain: The per key bookkeeping is a fixed cost, so it dominates a sixteen byte document and nearly triples it, is about a third on a thousand five key documents, and disappears on a hundred thousand character document because the value is compressed and the compressed size depends on the content rather than on the type that held it.
  - text: jsonb is always smaller, because it is a binary format
    why: It is larger for every document small enough to be stored uncompressed. A binary format with offsets is not automatically compact.
  - text: jsonb is always about three times the size
    why: Three times is the ratio for a two key document. It falls to about a third more for realistic documents and to nothing for large ones.
  - text: The two are the same size, because both store the same characters
    why: Only json stores characters. The measurement on a two key object is twenty bytes against forty four.
```
```quiz
id: jv-q6
question: A query with count distinct over a json column fails. What is the real cause?
options:
  - text: There is no equality operator for json, and distinct needs one
    correct: true
    explain: The error names the missing equality operator rather than the distinct, because distinct is only the first thing to ask for it. Group by, union, a unique constraint and any plan node that has to put rows in groups all need the same operator, so a json column is excluded from all of them. Nobody wrote one because comparing two json values would mean parsing both texts on every comparison.
  - text: The column holds documents of different shapes, so they cannot be compared
    why: Shape has nothing to do with it. A jsonb column with wildly different documents counts distinct values without complaint.
  - text: Distinct is not allowed over a variable length type
    why: Text and arrays are variable length and work. The missing piece is the operator.
  - text: The planner needs an index to answer distinct
    why: It does not. A sort or a hash aggregate answers it, and both need equality.
```
```quiz
id: jv-q7
question: An index on a json column is refused. What does the hint tell you to do, and what do people actually do?
options:
  - text: It says an operator class would have to exist, and people index an expression that casts the column to jsonb
    correct: true
    explain: The four operator classes in the catalogue are all for jsonb, so there is nothing for the access method to call on a json value. An index on the cast works and is created without comment, and it pays for a cast of every document on every insert and on every query that wants to use the index. If you find yourself writing that index, the column wanted to be jsonb.
  - text: It says to use a gin index instead of a btree one
    why: Gin is refused with the same sentence and a different access method name. Neither method has a class for json.
  - text: It says to add a check constraint first
    why: A constraint has nothing to do with operator classes.
  - text: It says to cast the column in the query instead
    why: Casting in the query without an index on the same expression gives a sequential scan and a cast per row.
```
```quiz
id: jv-q8
question: A document containing the escape for a null character is stored in both types. What happens?
options:
  - text: json takes it and jsonb refuses it, because a jsonb string is server text and server text cannot contain a zero byte
    correct: true
    explain: The detail line says so in as many words. The json value took the document because it never decoded the escape, which moves the failure rather than removing it, since a later attempt to read that key out with a text returning operator fails at that point instead. This is the clearest case of json accepting strictly more documents than jsonb.
  - text: Both refuse it, because the escape is not valid JSON
    why: The escape is perfectly valid JSON. The refusal is about what Postgres can store, not about the syntax.
  - text: Both take it and store a zero byte
    why: No Postgres text value can contain a zero byte. That is why jsonb refuses.
  - text: jsonb replaces it with a space
    why: It raises an error rather than altering the document.
```
```quiz
id: jv-q9
question: How do MySQL and SQLite answer the same question?
options:
  - text: MySQL has one binary type that behaves like jsonb but cannot be indexed except through a generated column on a named path, and SQLite has no type at all and offers the json behaviour as functions over text
    correct: true
    explain: MySQL sorts keys, keeps the last duplicate, compares documents and refuses invalid text at insert, all like jsonb, and then refuses an index on the column with a message naming the only route. SQLite stores the characters, validates only when you call a function, and accepts an ordinary index on the column because to it that column holds text, which indexes whole documents and answers nothing about what is inside them.
  - text: Both have the two types under the same names
    why: Neither has two types. MySQL has one and SQLite has none.
  - text: MySQL stores documents as text and SQLite stores them in a binary format
    why: It is the other way round. MySQL has a binary type, and SQLite has a binary form only as the return value of a function.
  - text: Neither engine can search inside a document
    why: Both can, with path expressions. What differs is whether the whole document can be indexed in one go.
```
```task
id: p-jv-two-types
title: "What each type does with a document"
folder: /home/learner/lab/json-two-types
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-two-types
  cd /home/learner/lab/json-two-types
  rm -f rows.txt changed.txt refused.txt sizes.txt
  psql -w -q -d learner -c "drop table if exists ja_t3, ja_t4 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ja_t3 (id int, doc json, docb jsonb)" -c "insert into ja_t3 select i, format('{\"id\": %s, \"name\": \"reading %s\", \"tags\": [\"a\", \"b\"], \"ok\": true, \"score\": %s}', i, i, i % 100)::json, format('{\"id\": %s, \"name\": \"reading %s\", \"tags\": [\"a\", \"b\"], \"ok\": true, \"score\": %s}', i, i, i % 100)::jsonb from generate_series(1, 1000) i" > /dev/null
  psql -w -q -d learner -c "create table ja_t4 (doc json, docb jsonb)" -c "insert into ja_t4 select x::json, x::jsonb from (select format('{\"blob\": \"%s\"}', repeat('ab', 50000)) as x) s" > /dev/null
goal: |
  Two tables are already in the database, one with a thousand documents
  stored in both types and one with a single large document. Find out what each
  type keeps, what it changes, what it refuses, and what it costs.

  1. `rows.txt` -- the two catalogue rows, the same document in both types, and
     what each one costs
  2. `changed.txt` -- the five things one of the two types changes on the way in,
     and the key read back out of a document with a duplicate
  3. `refused.txt` -- the null escape and broken text in both types, a number too
     large for numeric, and the predicate that raises nothing
  4. `sizes.txt` -- the empty and the scalar, a thousand documents, one large
     document, and nothing left behind
hints:
  - 'Cast the same literal to both types in one select and read the two columns side by side.'
  - 'The size of a value is pg_column_size, and the length of the text is length.'
  - 'Four of the five changes are visible in the printed document, and the fifth is a hundred thousand characters long.'
  - 'The predicate is IS JSON, and it takes a word for the shape as well as a clause about unique keys.'
solution: |
  cd /home/learner/lab/json-two-types
  rm -f rows.txt changed.txt refused.txt sizes.txt
  echo "the two types in the catalogue:" >> rows.txt
  psql -w -d learner -tA -F '|' -c "select oid, typname, typlen, typstorage, typcategory from pg_type where typname in ('json', 'jsonb') order by oid" >> rows.txt
  echo "the same document in both:" >> rows.txt
  psql -w -d learner -tA -F '|' -c "select '{\"b\": 1, \"a\": 2}'::json as as_json, '{\"b\": 1, \"a\": 2}'::jsonb as as_jsonb" >> rows.txt
  echo "what each one costs:" >> rows.txt
  psql -w -d learner -tA -F '|' -c "select pg_column_size('{\"b\": 1, \"a\": 2}'::json) as json_bytes, pg_column_size('{\"b\": 1, \"a\": 2}'::jsonb) as jsonb_bytes, length('{\"b\": 1, \"a\": 2}') as characters" >> rows.txt
  echo "whitespace:" >> changed.txt
  psql -w -d learner -tA -F '|' -c "select '{ \"x\" : 1 }'::json as json_kept, '{ \"x\" : 1 }'::jsonb as jsonb_rebuilt" >> changed.txt
  echo "key order:" >> changed.txt
  psql -w -d learner -tAc "select '{\"zz\": 1, \"a\": 2, \"mmm\": 3, \"b\": 4}'::jsonb" >> changed.txt
  echo "duplicate keys:" >> changed.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\": 1, \"a\": 2}'::json as json_doc, '{\"a\": 1, \"a\": 2}'::jsonb as jsonb_doc" >> changed.txt
  echo "the key read out of each:" >> changed.txt
  psql -w -d learner -tA -F '|' -c "select ('{\"a\": 1, \"a\": 2}'::json) ->> 'a' as from_json, ('{\"a\": 1, \"a\": 2}'::jsonb) ->> 'a' as from_jsonb" >> changed.txt
  echo "a number literal:" >> changed.txt
  psql -w -d learner -tA -F '|' -c "select '{\"n\": 1e3}'::json as json_number, '{\"n\": 1e3}'::jsonb as jsonb_number" >> changed.txt
  echo "the number that grows:" >> changed.txt
  psql -w -d learner -tA -F '|' -c "select length(('1e100000'::json)::text) as json_characters, length(('1e100000'::jsonb)::text) as jsonb_characters" >> changed.txt
  echo "the null escape in json:" >> refused.txt
  psql -w -d learner -tAc "select '{\"a\": \"\u0000\"}'::json is not null" >> refused.txt
  echo "the null escape in jsonb:" >> refused.txt
  psql -w -d learner -c "select '{\"a\": \"\u0000\"}'::jsonb" >> refused.txt 2>&1
  echo "broken text in json:" >> refused.txt
  psql -w -d learner -c "select '{\"a\": }'::json" 2>&1 | head -2 >> refused.txt
  echo "broken text in jsonb:" >> refused.txt
  psql -w -d learner -c "select '{\"a\": }'::jsonb" 2>&1 | head -2 >> refused.txt
  echo "a number too large for numeric:" >> refused.txt
  psql -w -d learner -c "select '1e1000000'::jsonb" 2>&1 | head -2 >> refused.txt
  echo "the predicate that raises nothing:" >> refused.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\":1}' is json as is_json, '{\"a\":1}' is json object as is_object, '[1]' is json array as is_array, '1' is json scalar as is_scalar, '{\"a\":1,\"a\":2}' is json with unique keys as unique_keys, '{]' is json as broken" >> refused.txt
  echo "the empty and the scalar:" >> sizes.txt
  psql -w -d learner -tA -F '|' -c "select pg_column_size('{}'::json) as empty_json, pg_column_size('{}'::jsonb) as empty_jsonb, pg_column_size('1'::json) as one_json, pg_column_size('1'::jsonb) as one_jsonb" >> sizes.txt
  echo "a thousand documents:" >> sizes.txt
  psql -w -d learner -tA -F '|' -c "select sum(pg_column_size(doc)) as json_bytes, sum(pg_column_size(docb)) as jsonb_bytes, round(sum(pg_column_size(docb))::numeric / sum(pg_column_size(doc)), 2) as jsonb_over_json from ja_t3" >> sizes.txt
  echo "one large document:" >> sizes.txt
  psql -w -d learner -tA -F '|' -c "select length(doc::text) as characters, pg_column_size(doc) as json_bytes, pg_column_size(docb) as jsonb_bytes from ja_t4" >> sizes.txt
  psql -w -q -d learner -c "drop table ja_t3, ja_t4" > /dev/null
  echo "what is left:" >> sizes.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'ja#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname in ('json', 'jsonb')) as document_types" >> sizes.txt
checks:
  - name: "the two types and one document"
    run: cd /home/learner/lab/json-two-types && test -s rows.txt && cat rows.txt
    expect: |
      the two types in the catalogue:
      114|json|-1|x|U
      3802|jsonb|-1|x|U
      the same document in both:
      {"b": 1, "a": 2}|{"a": 2, "b": 1}
      what each one costs:
      20|44|16
  - name: "what jsonb changes"
    run: cd /home/learner/lab/json-two-types && test -s changed.txt && cat changed.txt
    expect: |
      whitespace:
      { "x" : 1 }|{"x": 1}
      key order:
      {"a": 2, "b": 4, "zz": 1, "mmm": 3}
      duplicate keys:
      {"a": 1, "a": 2}|{"a": 2}
      the key read out of each:
      2|2
      a number literal:
      {"n": 1e3}|{"n": 1000}
      the number that grows:
      8|100001
  - name: "what each one refuses"
    run: cd /home/learner/lab/json-two-types && test -s refused.txt && cat refused.txt
    expect: |
      the null escape in json:
      t
      the null escape in jsonb:
      ERROR:  unsupported Unicode escape sequence
      LINE 1: select '{"a": "\u0000"}'::jsonb
                     ^
      DETAIL:  \u0000 cannot be converted to text.
      CONTEXT:  JSON data, line 1: {"a": "\u0000...
      broken text in json:
      ERROR:  invalid input syntax for type json
      LINE 1: select '{"a": }'::json
      broken text in jsonb:
      ERROR:  invalid input syntax for type json
      LINE 1: select '{"a": }'::jsonb
      a number too large for numeric:
      ERROR:  value overflows numeric format
      LINE 1: select '1e1000000'::jsonb
      the predicate that raises nothing:
      t|t|t|t|f|f
  - name: "what a document costs"
    run: cd /home/learner/lab/json-two-types && test -s sizes.txt && cat sizes.txt
    expect: |
      the empty and the scalar:
      6|8|5|20
      a thousand documents:
      79686|108980|1.37
      one large document:
      100012|1171|1170
      what is left:
      0|2
```

```task
id: p-jv-operators
title: "What each type can do"
folder: /home/learner/lab/json-operators
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-operators
  cd /home/learner/lab/json-operators
  rm -f ops.txt funcs.txt compare.txt index.txt
  psql -w -q -d learner -c "drop table if exists jb_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table jb_t1 (id int, doc json, docb jsonb)" -c "insert into jb_t1 select i, format('{\"id\": %s, \"name\": \"reading %s\", \"ok\": true}', i, i)::json, format('{\"id\": %s, \"name\": \"reading %s\", \"ok\": true}', i, i)::jsonb from generate_series(1, 1000) i" > /dev/null
goal: |
  A table of a thousand documents stored in both types is already in the
  database. Count what each type has in the catalogue, then try the things only
  one of them can do.

  1. `ops.txt` -- every operator json has, how many each type has, the names the
     other one adds, and containment asked of both
  2. `funcs.txt` -- how many functions take each type, how many names exist in
     both spellings, how many do not, and printing a document for a human
  3. `compare.txt` -- equality, distinct and group by, each asked of both columns
  4. `index.txt` -- the operator classes, an index on each column, the way round
     the refusal, and nothing left behind
hints:
  - 'An operator belongs to a type through its left operand, which is oprleft in pg_operator.'
  - 'A function takes a type when the type is in proargtypes, and the built-in ones live in pg_catalog.'
  - 'Ask for distinct and for group by separately, because the error names the operator rather than the clause.'
  - 'An index can be built on an expression, and the expression can be a cast.'
solution: |
  cd /home/learner/lab/json-operators
  rm -f ops.txt funcs.txt compare.txt index.txt
  echo "what json has:" >> ops.txt
  psql -w -d learner -tA -F '|' -c "select oprname, format_type(oprright, null) as right_side from pg_operator where format_type(oprleft, null) = 'json' order by oprname, 2" >> ops.txt
  echo "how many each type has:" >> ops.txt
  psql -w -d learner -tA -F '|' -c "select format_type(oprleft, null) as left_side, count(*) as operators from pg_operator where format_type(oprleft, null) in ('json', 'jsonb') group by 1 order by 1" >> ops.txt
  echo "the names jsonb adds:" >> ops.txt
  psql -w -d learner -tAc "select distinct oprname from pg_operator where format_type(oprleft, null) = 'jsonb' and oprname not in ('->', '->>', '#>', '#>>') order by 1" >> ops.txt
  echo "containment and key existence:" >> ops.txt
  psql -w -d learner -tA -F '|' -c "select ('{\"a\": 1, \"b\": 2}'::jsonb) @> '{\"a\": 1}' as contains_it, ('{\"a\": 1}'::jsonb) ? 'a' as has_the_key" >> ops.txt
  echo "the same question of a json value:" >> ops.txt
  psql -w -d learner -c "select ('{\"a\": 1, \"b\": 2}'::json) @> '{\"a\": 1}'" 2>&1 | head -2 >> ops.txt
  echo "how many functions take each type:" >> funcs.txt
  psql -w -d learner -tA -F '|' -c "select format_type(t.oid, null) as takes, count(*) as functions from pg_type t join pg_proc p on t.oid = any (p.proargtypes) where t.typname in ('json', 'jsonb') and p.pronamespace = 'pg_catalog'::regnamespace group by 1 order by 1" >> funcs.txt
  echo "names that exist in both spellings:" >> funcs.txt
  psql -w -d learner -tAc "select count(distinct substring(p.proname, 7)) from pg_proc p where p.proname like 'jsonb#_%' escape '#' and p.pronamespace = 'pg_catalog'::regnamespace and exists (select 1 from pg_proc q where q.proname = 'json_' || substring(p.proname, 7))" >> funcs.txt
  echo "names only jsonb has:" >> funcs.txt
  psql -w -d learner -tAc "select count(distinct substring(p.proname, 7)) from pg_proc p where p.proname like 'jsonb#_%' escape '#' and p.pronamespace = 'pg_catalog'::regnamespace and not exists (select 1 from pg_proc q where q.proname = 'json_' || substring(p.proname, 7))" >> funcs.txt
  echo "four of them:" >> funcs.txt
  psql -w -d learner -tAc "select distinct substring(p.proname, 7) as only_in_jsonb from pg_proc p where p.proname like 'jsonb#_%' escape '#' and p.pronamespace = 'pg_catalog'::regnamespace and not exists (select 1 from pg_proc q where q.proname = 'json_' || substring(p.proname, 7)) and substring(p.proname, 7) in ('set', 'pretty', 'contains', 'path_query') order by 1" >> funcs.txt
  echo "printing a document for a human:" >> funcs.txt
  psql -w -d learner -tAc "select jsonb_pretty('{\"b\": 1, \"a\": {\"c\": 2}}')" >> funcs.txt
  echo "the same for a json one:" >> funcs.txt
  psql -w -d learner -c "select json_pretty('{\"a\": 1}'::json)" 2>&1 | head -2 >> funcs.txt
  echo "two spellings of one document:" >> compare.txt
  psql -w -d learner -tAc "select ('{\"a\": 1}'::jsonb) = ('{ \"a\" : 1 }'::jsonb)" >> compare.txt
  echo "the same comparison on json:" >> compare.txt
  psql -w -d learner -c "select ('{\"a\": 1}'::json) = ('{\"a\": 1}'::json)" 2>&1 | head -2 >> compare.txt
  echo "counting distinct documents:" >> compare.txt
  psql -w -d learner -tAc "select count(distinct docb) from jb_t1" >> compare.txt
  echo "the same count on the json column:" >> compare.txt
  psql -w -d learner -c "select count(distinct doc) from jb_t1" 2>&1 | head -2 >> compare.txt
  echo "grouping by the document:" >> compare.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as groups from (select docb from jb_t1 group by docb) g" >> compare.txt
  echo "the same grouping on json:" >> compare.txt
  psql -w -d learner -c "select count(*) from (select doc from jb_t1 group by doc) g" 2>&1 | head -2 >> compare.txt
  echo "the operator classes there are:" >> index.txt
  psql -w -d learner -tA -F '|' -c "select am.amname, opc.opcname, opc.opcdefault from pg_opclass opc join pg_am am on am.oid = opc.opcmethod where opc.opcintype in ('json'::regtype, 'jsonb'::regtype) order by 1, 2" >> index.txt
  echo "an index on the jsonb column:" >> index.txt
  psql -w -d learner -c "create index jb_t1_bx on jb_t1 (docb)" >> index.txt 2>&1
  echo "the same index on the json column:" >> index.txt
  psql -w -d learner -c "create index jb_t1_bj on jb_t1 (doc)" 2>&1 | head -2 >> index.txt
  echo "a gin index on the json column:" >> index.txt
  psql -w -d learner -c "create index jb_t1_gj on jb_t1 using gin (doc)" 2>&1 | head -2 >> index.txt
  echo "an index on the cast instead:" >> index.txt
  psql -w -d learner -c "create index jb_t1_gx on jb_t1 using gin ((doc::jsonb))" >> index.txt 2>&1
  echo "what got built:" >> index.txt
  psql -w -d learner -tA -F '|' -c "select c.relname, am.amname from pg_class c join pg_am am on am.oid = c.relam where c.relname like 'jb#_t1#_%' escape '#' order by 1" >> index.txt
  psql -w -q -d learner -c "drop table jb_t1" > /dev/null
  echo "what is left:" >> index.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'jb#_%' escape '#') as lab_relations, (select count(*) from pg_opclass where opcintype = 'json'::regtype) as classes_for_json" >> index.txt
checks:
  - name: "the operators each type has"
    run: cd /home/learner/lab/json-operators && test -s ops.txt && cat ops.txt
    expect: |
      what json has:
      #>|text[]
      #>>|text[]
      ->|integer
      ->|text
      ->>|integer
      ->>|text
      how many each type has:
      json|6
      jsonb|24
      the names jsonb adds:
      #-
      -
      <
      <=
      <>
      <@
      =
      >
      >=
      ?
      ?&
      ?|
      @>
      @?
      @@
      ||
      containment and key existence:
      t|t
      the same question of a json value:
      ERROR:  operator does not exist: json @> unknown
      LINE 1: select ('{"a": 1, "b": 2}'::json) @> '{"a": 1}'
  - name: "the functions each type has"
    run: cd /home/learner/lab/json-operators && test -s funcs.txt && cat funcs.txt
    expect: |
      how many functions take each type:
      json|28
      jsonb|81
      names that exist in both spellings:
      40
      names only jsonb has:
      35
      four of them:
      contains
      path_query
      pretty
      set
      printing a document for a human:
      {
          "a": {
              "c": 2
          },
          "b": 1
      }
      the same for a json one:
      ERROR:  function json_pretty(json) does not exist
      LINE 1: select json_pretty('{"a": 1}'::json)
  - name: "comparing and grouping"
    run: cd /home/learner/lab/json-operators && test -s compare.txt && cat compare.txt
    expect: |
      two spellings of one document:
      t
      the same comparison on json:
      ERROR:  operator does not exist: json = json
      LINE 1: select ('{"a": 1}'::json) = ('{"a": 1}'::json)
      counting distinct documents:
      1000
      the same count on the json column:
      ERROR:  could not identify an equality operator for type json
      LINE 1: select count(distinct doc) from jb_t1
      grouping by the document:
      1000
      the same grouping on json:
      ERROR:  could not identify an equality operator for type json
      LINE 1: select count(*) from (select doc from jb_t1 group by doc) g
  - name: "the indexes each type gets"
    run: cd /home/learner/lab/json-operators && test -s index.txt && cat index.txt
    expect: |
      the operator classes there are:
      btree|jsonb_ops|t
      gin|jsonb_ops|t
      gin|jsonb_path_ops|f
      hash|jsonb_ops|t
      an index on the jsonb column:
      CREATE INDEX
      the same index on the json column:
      ERROR:  data type json has no default operator class for access method "btree"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      a gin index on the json column:
      ERROR:  data type json has no default operator class for access method "gin"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      an index on the cast instead:
      CREATE INDEX
      what got built:
      jb_t1_bx|btree
      jb_t1_gx|gin
      what is left:
      0|0
```

```task
id: p-jv-engines
title: "The same question in the other two engines"
folder: /home/learner/lab/json-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-engines
  cd /home/learner/lab/json-engines
  rm -f mysql.txt generated.txt sqlite.txt left.txt jc.db
  mysql learner -e "drop table if exists jc_t1; drop table if exists jc_t2" > /dev/null 2>&1
goal: |
  Ask MySQL and SQLite what they do with a document, and compare each
  answer with the two types Postgres has.

  1. `mysql.txt` -- one document type, what it did with two documents, printing,
     comparing, and text that is not JSON
  2. `generated.txt` -- an index on the document column, the route the refusal
     names, and what is indexed afterwards
  3. `sqlite.txt` -- how a document is stored, minifying, the binary form,
     validity, a malformed document, the function count, and an index
  4. `left.txt` -- nothing left behind in any of the three engines
hints:
  - 'MySQL has one type and it is binary, so compare what came back with what went in.'
  - 'The MySQL client escapes newlines unless it is asked for raw output.'
  - 'In SQLite a document is text in an ordinary column, and the binary form is the return value of a function.'
  - 'Count what is left in all three places, including the SQLite file.'
solution: |
  cd /home/learner/lab/json-engines
  rm -f mysql.txt generated.txt sqlite.txt left.txt jc.db
  echo "one type, and what it did with two documents:" >> mysql.txt
  mysql learner -e "create table jc_t1 (id int primary key, doc json); insert into jc_t1 values (1, '{ \"b\" : 1,   \"a\" : 2 }'), (2, '{\"a\": 1, \"a\": 2}'); select id, doc, json_storage_size(doc) as bytes, length(doc) as characters from jc_t1 order by id" >> mysql.txt
  echo "printed for a human:" >> mysql.txt
  mysql learner -N --raw -e "select json_pretty(doc) from jc_t1 where id = 1" >> mysql.txt
  echo "compared against a differently written copy:" >> mysql.txt
  mysql learner -e "select id, doc = cast('{\"a\": 2, \"b\": 1}' as json) as the_same_document from jc_t1 order by id" >> mysql.txt
  echo "text that is not JSON:" >> mysql.txt
  mysql learner -e "insert into jc_t1 values (3, '{\"a\": }')" 2>&1 | head -2 >> mysql.txt
  echo "an index on the document column:" >> generated.txt
  mysql learner -e "create index jc_i on jc_t1 (doc)" 2>&1 | head -2 >> generated.txt
  echo "the route the message names:" >> generated.txt
  mysql learner -e "create table jc_t2 (id int primary key, doc json, a int generated always as (doc ->> '\$.a') stored, key (a)); insert into jc_t2 (id, doc) values (1, '{\"a\": 7}'), (2, '{\"a\": 9}'); select id, a from jc_t2 order by id" >> generated.txt
  echo "what is indexed now:" >> generated.txt
  mysql learner -e "select index_name, column_name from information_schema.statistics where table_schema = 'learner' and table_name = 'jc_t2' order by index_name" >> generated.txt
  echo "how a document is stored:" >> sqlite.txt
  sqlite3 -table jc.db "select typeof('{\"b\":1,\"a\":2}') as stored_as, length('{\"b\":1,\"a\":2}') as characters" >> sqlite.txt
  echo "minified, with the keys and the duplicate left alone:" >> sqlite.txt
  sqlite3 -table jc.db "select json('{ \"b\" : 1, \"a\" : 2, \"a\" : 3 }') as minified" >> sqlite.txt
  echo "the binary form against the text:" >> sqlite.txt
  sqlite3 -table jc.db "select length(jsonb('{\"a\": 1, \"b\": 2, \"c\": 3}')) as jsonb_bytes, length(json('{\"a\": 1, \"b\": 2, \"c\": 3}')) as text_bytes, typeof(jsonb('{\"a\": 1}')) as a_jsonb_value_is" >> sqlite.txt
  echo "validity as a function, and a key out of the blob:" >> sqlite.txt
  sqlite3 -table jc.db "select json_valid('{ \"b\" : 1 }') as valid, json_valid('{]') as broken, json_extract(jsonb('{\"a\": 1}'), '\$.a') as from_the_blob" >> sqlite.txt
  echo "reading a key out of a malformed document:" >> sqlite.txt
  sqlite3 jc.db "select json_extract('{\"a\": }', '\$.a')" >> sqlite.txt 2>&1
  echo "how many functions it has for this:" >> sqlite.txt
  sqlite3 -table jc.db "select count(*) as json_functions from pragma_function_list where name like 'json%'" >> sqlite.txt
  echo "an index on the column that holds them:" >> sqlite.txt
  sqlite3 jc.db "create table jc_t1 (id integer primary key, doc text); create index jc_i on jc_t1 (doc); select count(*) as indexes from pragma_index_list('jc_t1')" >> sqlite.txt
  mysql learner -e "drop table jc_t1, jc_t2" > /dev/null
  rm -f jc.db
  echo "what is left:" >> left.txt
  mysql learner -NB -e "select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner' and table_name like 'jc#_%' escape '#'" >> left.txt
  ls jc.db 2>/dev/null | wc -l >> left.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'jc#_%' escape '#'" >> left.txt
checks:
  - name: "one type, and what it does"
    run: cd /home/learner/lab/json-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      one type, and what it did with two documents:
      id	doc	bytes	characters
      1	{"a": 2, "b": 1}	21	16
      2	{"a": 2}	13	8
      printed for a human:
      {
        "a": 2,
        "b": 1
      }
      compared against a differently written copy:
      id	the_same_document
      1	1
      2	0
      text that is not JSON:
      ERROR 3140 (22032) at line 1: Invalid JSON text: "Invalid value." at position 6 in value for column 'jc_t1.doc'.
  - name: "the only route to an index"
    run: cd /home/learner/lab/json-engines && test -s generated.txt && cat generated.txt
    expect: |
      an index on the document column:
      ERROR 3152 (42000) at line 1: JSON column 'doc' supports indexing only via generated columns on a specified JSON path.
      the route the message names:
      id	a
      1	7
      2	9
      what is indexed now:
      INDEX_NAME	COLUMN_NAME
      a	a
      PRIMARY	id
  - name: "documents as text"
    run: cd /home/learner/lab/json-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      how a document is stored:
      +-----------+------------+
      | stored_as | characters |
      +-----------+------------+
      | text      | 13         |
      +-----------+------------+
      minified, with the keys and the duplicate left alone:
      +---------------------+
      |      minified       |
      +---------------------+
      | {"b":1,"a":2,"a":3} |
      +---------------------+
      the binary form against the text:
      +-------------+------------+------------------+
      | jsonb_bytes | text_bytes | a_jsonb_value_is |
      +-------------+------------+------------------+
      | 14          | 19         | blob             |
      +-------------+------------+------------------+
      validity as a function, and a key out of the blob:
      +-------+--------+---------------+
      | valid | broken | from_the_blob |
      +-------+--------+---------------+
      | 1     | 0      | 1             |
      +-------+--------+---------------+
      reading a key out of a malformed document:
      Error: stepping, malformed JSON
      how many functions it has for this:
      +----------------+
      | json_functions |
      +----------------+
      | 32             |
      +----------------+
      an index on the column that holds them:
      1
  - name: "nothing left behind"
    run: cd /home/learner/lab/json-engines && test -s left.txt && cat left.txt
    expect: |
      what is left:
      0
      0
      0
```
