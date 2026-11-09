---
id: turning-json-into-rows
title: "Turning JSON into rows"
summary: "The functions that make a document into rows, where the call belongs in the query, the difference between two expansions in the select list and two in the from clause, and the standard spelling that does all of it at once."
minutes: 55
objectives:
  - "Expand an object into pairs and an array into elements, and say what type each one returns"
  - "Choose between the select list, a lateral join and a left lateral join for an expansion"
  - "Turn an array of objects into typed columns with a column list or with a composite type"
  - "Write a json_table query with ordinality, an existence column and a nested path"
  - "Say what an expansion costs and when to ask the question without one"
---

A document column answers questions one document at a time. Everything else
the server can do, which is grouping and joining and aggregating and ordering,
works on rows. So the bridge between the two is a family of functions that take
a document and produce rows, and most real work with a document column is a
choice about where in the query that bridge goes.

There are nine of them for the document type and seven for the type that stores
text, and since version seventeen there is also a piece of grammar from the SQL
standard that does the work of several of them in one go. The lesson is all of
them over one small table, and the one measurement to carry away is the
difference between two expansions written in the select list and the same two
written in the from clause, which produce different numbers of rows for reasons
that are perfectly logical and are nowhere near the surface.

The lab is three documents with an array of objects and an array of strings in
them. The first has two of each, the second has one item and an empty tag list,
and the third has nothing but a name and an empty array, because the documents
that have nothing to expand are where the behaviour differs.

```console runnable
$ psql -w -d learner -tA -c "select id, doc from tr_t1 order by id"
1|{"n": 10, "name": "one", "tags": ["red", "blue"], "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
2|{"n": 9, "name": "two", "tags": [], "items": [{"qty": 1, "sku": "c"}]}
3|{"name": "three", "items": []}
```

## What the server offers

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, prorettype::regtype as returns, prorows as the_row_estimate from pg_proc where proname like 'jsonb#_%' escape '#' and proretset and pronamespace = 'pg_catalog'::regnamespace order by proname"
jsonb_array_elements|jsonb|100
jsonb_array_elements_text|text|100
jsonb_each|record|100
jsonb_each_text|record|100
jsonb_object_keys|text|100
jsonb_path_query|jsonb|1000
jsonb_path_query_tz|jsonb|1000
jsonb_populate_recordset|anyelement|100
jsonb_to_recordset|record|100
```

Nine rows, and the column at the end is the one to notice: every one of them
tells the planner to expect a hundred rows, whatever the document holds. The
two path functions from the previous lesson say a thousand. Neither number is a
measurement and neither can be, since the function has not seen the document
when the plan is made.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where proname like 'json#_%' escape '#') as for_the_text_type, count(*) filter (where proname like 'jsonb#_%' escape '#') as for_the_document_type from pg_proc where proretset and pronamespace = 'pg_catalog'::regnamespace and proname like 'json%'"
7|9
```

Seven of the nine have twins for the type that stores text, the two missing
ones being the path functions, which only exist for the document type. See the
module on [[functions-and-operators]] for what a set returning function is in
general.

## Pairs out of an object

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_each('{\"a\": 1, \"b\": \"x\"}')"
a|1
b|"x"
```

One row per key, with the key as text and the value as a document. The keys come
out in the order the document stores them, which is by length and then by bytes.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_each_text('{\"a\": 1, \"b\": \"x\"}')"
a|1
b|x
```

The second spelling returns the value as text, which for a string means without
the quotes. That is the same pair of choices the two arrow operators offered,
and it is the same trap: the text version of a string is the characters, and the
text version of a number is the digits.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select key, pg_typeof(value) as from_each from jsonb_each('{\"a\": 1}') union all select key, pg_typeof(value) as from_each_text from jsonb_each_text('{\"a\": 1}')"
a|jsonb
a|text
```

The types side by side, which is the whole difference between the two.

```console runnable
$ psql -w -d learner -tAc "select * from jsonb_object_keys('{\"b\": 1, \"a\": 2}')"
a
b
```

And the keys on their own, for when the values are not wanted.

## Elements out of an array

```console runnable
$ psql -w -d learner -tAc "select * from jsonb_array_elements('[1, \"x\", {\"a\": 1}]')"
1
"x"
{"a": 1}
```

One row per element, whatever the elements are, with each one as a document.

```console runnable
$ psql -w -d learner -tAc "select * from jsonb_array_elements_text('[1, \"x\", {\"a\": 1}]')"
1
x
{"a": 1}
```

The text version again, where only the string loses its quotes, since a number
and an object print the same either way.

## The wrong shape

Every one of these functions is about one shape, and the refusal names it.

```console runnable
$ psql -w -d learner -c "select * from jsonb_each('[1, 2]')"
ERROR:  cannot call jsonb_each on a non-object
```

```console runnable
$ psql -w -d learner -c "select * from jsonb_array_elements('{\"a\": 1}')"
ERROR:  cannot extract elements from an object
```

```console runnable
$ psql -w -d learner -c "select * from jsonb_object_keys('[1]')"
ERROR:  cannot call jsonb_object_keys on an array
```

Three functions, three different sentences, and the middle one does not even
mention the function by name. None of them is a null and none of them is an
empty result, which matters because a document column is free to hold documents
of different shapes: one array where an object was expected and the query fails
for the whole statement.

## Where the call goes

The same expansion can be written four ways, and two of them are not the same
query.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, jsonb_array_elements(doc -> 'tags') as tag from tr_t1 order by id"
1|"red"
1|"blue"
```

In the select list, which is the shortest spelling. Two rows came out of the
first document and the other two documents produced no rows at all, which is
the part to notice: a set returning function in the select list that produces
nothing removes the row.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, e.tag from tr_t1 t, jsonb_array_elements(t.doc -> 'tags') as e(tag) order by t.id"
1|"red"
1|"blue"
```

In the from clause with a comma, which is a lateral join since the function
mentions a column of the table to its left. Same answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, e.tag from tr_t1 t cross join lateral jsonb_array_elements(t.doc -> 'tags') as e(tag) order by t.id"
1|"red"
1|"blue"
```

Written out as a lateral join, which is the same query again and says what it
is doing.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, e.tag from tr_t1 t left join lateral jsonb_array_elements(t.doc -> 'tags') as e(tag) on true order by t.id"
1|"red"
1|"blue"
2|
3|
```

And with a left join instead, which keeps the documents that had nothing to
expand and gives them a null. That is the only one of the four spellings that
answers the question how many documents are there as well as the question how
many elements are there, and it is the one to reach for whenever the answer has
to have a row per document. The module on [[subqueries-ctes-and-sets]] has the
lateral join on its own.

## Two expansions in one query

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, jsonb_array_elements(doc -> 'tags') as tag, jsonb_array_elements(doc -> 'items') as item from tr_t1 where id = 1"
1|"red"|{"qty": 2, "sku": "a"}
1|"blue"|{"qty": 5, "sku": "b"}
```

Two expansions in the select list over the same document, and the result is two
rows rather than four. They are evaluated in step with each other, the first tag
beside the first item and the second beside the second.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_array_elements('[1,2,3]'::jsonb) as three_elements, jsonb_array_elements('[\"x\",\"y\"]'::jsonb) as two_elements"
1|"x"
2|"y"
3|
```

Which is visible when the two have different lengths: the shorter one is padded
with nulls to the length of the longer. That is a defined behaviour and it is
rarely what anybody wanted.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, a.tag, b.item -> 'sku' as sku from tr_t1 t, jsonb_array_elements(t.doc -> 'tags') as a(tag), jsonb_array_elements(t.doc -> 'items') as b(item) where t.id = 1 order by a.tag, sku"
1|"blue"|"a"
1|"blue"|"b"
1|"red"|"a"
1|"red"|"b"
```

The same two expansions in the from clause give four rows, because two
expansions in the from clause are two joins and two joins are a cross product.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from tr_t1 t, jsonb_array_elements(t.doc -> 'tags') as a(tag), jsonb_array_elements(t.doc -> 'items') as b(item) where t.id = 1) as two_in_the_from_clause, (select count(*) from (select jsonb_array_elements(doc -> 'tags') as tag, jsonb_array_elements(doc -> 'items') as item from tr_t1 where id = 1) x) as two_in_the_select_list"
4|2
```

Four against two, from two spellings of what looks like the same query. The
select list version is in step and the from clause version is every combination,
and nothing in either spelling says so.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from rows from (jsonb_array_elements('[1,2,3]'::jsonb), jsonb_array_elements('[\"x\",\"y\"]'::jsonb)) as r(a, b)"
1|"x"
2|"y"
3|
```

If the lockstep behaviour is what was wanted, the from clause has a spelling for
it, which takes several functions in one call and pads the short ones with nulls
in exactly the way the select list does. That is the honest way to write it,
because it is in the from clause where the row count is decided and it says in
the query that the two are evaluated together.

## Keeping the position

An array has an order and rows do not, so the position has to be asked for.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, e.ord, e.tag from tr_t1 t, jsonb_array_elements(t.doc -> 'tags') with ordinality as e(tag, ord) order by t.id, e.ord"
1|1|"red"
1|2|"blue"
```

The clause adds a column counting from one, and the alias names both the value
and the counter. Without it there is nothing in the result that remembers which
element was first, and nothing that guarantees the order rows come back in.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, e.ord, e.key from tr_t1 t, jsonb_each(t.doc) with ordinality as e(key, value, ord) where t.id = 3 order by e.ord"
3|1|name
3|2|items
```

It works on the pairs of an object too, where it numbers the keys in the order
the document stores them, which is how to see that order rather than assume it.

## Columns instead of a document

Expanding an array of objects gives a document per element, and every field read
out of it needs an arrow and a cast. The record functions skip that.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_to_record('{\"a\": 1, \"b\": \"x\", \"c\": [1,2]}') as t(a int, b text, c jsonb)"
1|x|[1, 2]
```

The column list after the alias is the type declaration the document does not
have, and each name is looked up as a key. A field that is a document can be
declared as one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_to_recordset('[{\"a\": 1, \"b\": \"x\"}, {\"a\": 2}]') as t(a int, b text)"
1|x
2|
```

The set version does the same for an array of objects, one row each, and a key
that is not in an object becomes a null rather than an error. Missing is
missing, which is the right behaviour for documents of different shapes.

```console runnable
$ psql -w -d learner -c "select * from jsonb_to_record('{\"a\": 1}')"
ERROR:  a column definition list is required for functions returning "record"
LINE 1: select * from jsonb_to_record('{"a": 1}')
                      ^
```

The column list is not optional, and the refusal is the general one for a
function that returns a record. That is why these are always written with an
alias.

```console runnable
$ psql -w -d learner -c "select * from jsonb_to_recordset('{\"a\": 1}') as t(a int)"
ERROR:  cannot call jsonb_to_recordset on a non-array
```

```console runnable
$ psql -w -d learner -c "select * from jsonb_to_recordset('[1, 2]') as t(a int)"
ERROR:  argument of jsonb_to_recordset must be an array of objects
```

```console runnable
$ psql -w -d learner -c "select * from jsonb_to_record('{\"a\": \"x\"}') as t(a int)"
ERROR:  invalid input syntax for type integer: "x"
```

Three refusals: the wrong shape at the top, an array whose elements are not
objects, and a value that cannot become the type the column list asked for. The
last one is the one to keep in mind, since the cast happens for every row and a
single bad value in a million documents fails the statement.

## The version that takes a type

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tr_item, '{\"sku\": \"a\", \"qty\": 2}')"
a|2
```

The other pair takes a composite value instead of a column list, and the type
of the first argument is where the column names and types come from. A null of
that type is the usual way of writing it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tr_item, '{\"sku\": \"a\", \"qty\": 2, \"extra\": 9}')"
a|2
```

A key in the document that the type does not have is ignored, so the document
can be wider than the type.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(row('z', 7)::tr_item, '{\"qty\": 2}')"
z|2
```

And here is the one thing this pair does that the column list pair cannot: a
real value as the first argument supplies the fields the document does not
mention, so the result is the base row with the document applied on top of it.
That makes it the one of the four to reach for when a document is a patch rather
than a whole value.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tr_t1, '{\"id\": 5, \"doc\": {\"a\": 1}}')"
5|{"a": 1}
```

The type can be a table, since a table has a row type, which is the shortest
way to turn a document into something insertable into that table.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_recordset(null::tr_item, '[{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\"}]')"
a|2
b|
```

The set version over an array of objects, with the missing field null as before.

```console runnable
$ psql -w -d learner -c "select * from jsonb_populate_recordset(null::tr_item, '{\"sku\": \"a\"}')"
ERROR:  cannot call jsonb_populate_recordset on a non-array
```

And the same refusal for the wrong shape.

## The elements of one array as columns

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, r.sku, r.qty from tr_t1 t, jsonb_to_recordset(t.doc -> 'items') as r(sku text, qty int) order by t.id, r.sku"
1|a|2
1|b|5
2|c|1
```

The column list spelling over the table, which is the shape most queries over a
document column end up having: one row per element of one array, with the
document's own key beside it and the fields already typed.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, r.* from tr_t1 t, jsonb_populate_recordset(null::tr_item, t.doc -> 'items') as r order by t.id, r.sku"
1|a|2
1|b|5
2|c|1
```

And the same result through the composite type. The two differ in where the
column names are written down, which is the whole of the choice: in the query,
or once in a type that several queries can share.

## The standard spelling

Version seventeen added a piece of grammar from the SQL standard that does the
work of the expansion, the reading and the casting in one construct.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, j.sku, j.qty from tr_t1 t, json_table(t.doc, '\$.items[*]' columns (sku text path '\$.sku', qty int path '\$.qty')) as j order by t.id, j.sku"
1|a|2
1|b|5
2|c|1
```

The first argument is the document, the second is a path that says what a row
is, and the column list says what a column is with a path of its own. That is
the same three decisions as the function spelling, written in one place instead
of three.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"tags\": [\"red\", \"blue\"]}'::jsonb, '\$.tags[*]' columns (ord for ordinality, tag text path '\$')) as j"
1|red
2|blue
```

The ordinality column is part of the grammar rather than a clause after it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": 1}'::jsonb, '\$' columns (b int path '\$.b', has_b boolean exists path '\$.b', d text path '\$.b' default 'none' on empty)) as j"
|f|none
```

Three more kinds of column. A plain one is null when its path finds nothing, an
existence one is a boolean about whether the path found anything, and a clause
can supply a value for the empty case. The second of those is the only way to
tell a missing key from a key whose value is null without reading the document
twice.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"items\": [{\"sku\": \"a\", \"t\": [1,2]}]}'::jsonb, '\$.items[*]' columns (sku text path '\$.sku', nested path '\$.t[*]' columns (v int path '\$'))) as j"
a|1
a|2
```

A nested path is a second expansion inside the first, which in the function
spelling would be a second lateral join. One document, one item, two rows.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": [1,2], \"b\": [8,9]}'::jsonb, '\$' columns (nested path '\$.a[*]' columns (x int path '\$'), nested path '\$.b[*]' columns (y int path '\$'))) as j"
1|
2|
|8
|9
```

Two nested paths beside each other do not multiply. Each one produces its own
rows and the other columns are null, which is the standard's union behaviour and
the opposite of what two expansions in the from clause do.

```console runnable
$ psql -w -d learner -c "select j.* from json_table('{\"a\": [1,2], \"b\": [8,9]}'::jsonb, '\$' columns (nested path '\$.a[*]' columns (x int path '\$'), nested path '\$.b[*]' columns (y int path '\$')) plan default (cross)) as j"
ERROR:  syntax error at or near "plan"
LINE 1: ...), nested path '$.b[*]' columns (y int path '$')) plan defau...
                                                             ^
```

The standard has a clause for choosing between that and the cross product, and
Postgres does not implement it, so sibling nested paths are always the union
shape. It is worth knowing the clause exists, because a query copied from
another engine may have it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"tags\": [\"red\"], \"n\": 1}'::jsonb, '\$' columns (n int path '\$.n', as_a_document jsonb path '\$.tags', as_text text path '\$.tags', with_format text format json path '\$.tags')) as j"
1|["red"]||["red"]
```

Four columns from one object. A column typed as a document gets the array. A
column typed as text gets nothing, because the value is not a scalar and the
default on error is to return null. With the clause that says the column is a
document in text form, the same path gives the printed document. So an empty
text column from one of these is not a missing key, it is a value that would not
fit the type.

```console runnable
$ psql -w -d learner -c "select j.* from json_table('{\"a\": \"x\"}'::jsonb, '\$' columns (a int path '\$.a' error on error)) as j"
ERROR:  invalid input syntax for type integer: "x"
```

Which is only quiet because the default is to be quiet. The clause makes it an
error, and then it is the same message the cast in the function spelling gives.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": \"x\"}'::jsonb, '\$' columns (null_on_error int path '\$.a' null on error, zero_on_error int path '\$.a' default 0 on error)) as j"
|0
```

And the two ways to not raise, which can be set per column: a null, or a value
of your own. That per column control is the thing the function spelling has no
answer for at all, since a cast either works or fails the statement.

## Nothing to expand

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from jsonb_each(null::jsonb)) as from_a_null, (select count(*) from jsonb_each('{}'::jsonb)) as from_an_empty_object, (select count(*) from json_table(null::jsonb, '\$' columns (a int path '\$.a')) as j) as from_json_table"
0|0|0
```

A null document gives no rows from any of them, an empty object gives no rows,
and the standard spelling given a null gives no rows either. All of them are
strict in the sense that matters here: there is no row to be had, rather than
one row of nulls. Which is exactly why the left lateral join exists.

## Finding the documents rather than the elements

A question about whether a document has a matching element is not a question
about elements, and expanding is the long way round.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(distinct t.id) as by_expansion from tr_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1"
1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as by_exists from tr_t1 t where exists (select 1 from jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1)"
1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as by_a_path from tr_t1 t where t.doc @? '\$.items[*] ? (@.qty > 1)'"
1
```

Three spellings of one question and the same answer. The first expands and then
counts distinct documents, which means the row count went up and then came back
down. The second asks whether a row exists, which stops at the first match. The
third is the path operator from the previous lesson, which never produces a row
at all.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from tr_t1 t where exists (select 1 from jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1)"
                          QUERY PLAN                          
--------------------------------------------------------------
 Aggregate
   ->  Seq Scan on tr_t1 t
         Filter: EXISTS(SubPlan 1)
         SubPlan 1
           ->  Function Scan on jsonb_array_elements e
                 Filter: (((i ->> 'qty'::text))::integer > 1)
(6 rows)
```

The plan for the middle one, where the expansion is a subplan under the filter
rather than a join, so the documents that match on their first element do not
have the rest of their array expanded. That is the difference between the first
spelling and the second, and for a wide array it is most of the work.

## Putting it back together

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, jsonb_agg(e.i order by e.i) = t.doc -> 'items' as round_trips from tr_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) group by t.id, t.doc order by t.id"
1|t
2|t
```

The aggregate from the lesson on building documents puts the elements back, and
the result compares equal to what was there, which is the round trip proved
rather than assumed.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, sum((e.i ->> 'qty')::int) as total from tr_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) group by t.id order by t.id"
1|7
2|1
```

More usefully, the whole point of expanding is to use the things rows can do, so
here is a sum over a value inside an array, grouped by the document it came
from, which is not a question the document operators can answer at all.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_object_agg(key, value) = '{\"a\": 1, \"b\": 2}'::jsonb as object_round_trips from jsonb_each('{\"a\": 1, \"b\": 2}')"
t
```

And the object aggregate puts the pairs back, so both directions are closed.

## What an expansion costs

```console runnable
$ psql -w -q -d learner -tA -c "create table tr_t2 as select g as id, jsonb_build_object('n', g, 'items', jsonb_build_array(jsonb_build_object('sku', 'a', 'qty', g), jsonb_build_object('sku', 'b', 'qty', g + 1), jsonb_build_object('sku', 'c', 'qty', g + 2))) as doc from generate_series(1, 1000) g" -c "analyze tr_t2" -c "select count(*) as documents from tr_t2"
1000
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as after_expanding from tr_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i)"
3000
```

A thousand documents with three elements each are three thousand rows after the
expansion, which is the number every later node in the plan works on.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from tr_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5"
                         QUERY PLAN                         
------------------------------------------------------------
 Aggregate
   ->  Nested Loop
         ->  Seq Scan on tr_t2 t
         ->  Function Scan on jsonb_array_elements e
               Filter: (((i ->> 'qty'::text))::integer = 5)
(5 rows)
```

The plan is a nested loop with the function scan on the inside, run once per
document.

```console runnable
$ psql -w -d learner -c "explain select count(*) from tr_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5" | grep -o 'rows=[0-9]*' | head -3
rows=1
rows=1000
rows=1000
```

And the estimates are the reason to care. The first is the aggregate, the second
is the thousand rows of the table, and the third is the thousand the planner
expects out of the join, which is the table's row count rather than three
thousand, because the function scan contributes the fixed estimate from the
catalogue and the join estimate is built from it. A filter over the expansion is
therefore estimated from a number nobody measured.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from tr_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5) as by_expansion, (select count(*) from tr_t2 t where t.doc @? '\$.items[*] ? (@.qty == 5)') as by_a_path"
3|3
```

Both spellings find the same three documents. The next lesson is about the index
that makes the second one cheap, and no index helps the first one, because the
expansion has to happen before the filter can be applied.

## The same reading in MySQL

MySQL has one of these constructs and it is the standard one, which arrived in
version eight and is the only way to turn a document into rows there.

```console runnable
$ mysql learner -e "select id, doc from tr_t1 order by id"
id	doc
1	{"n": 10, "name": "one", "tags": ["red", "blue"], "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
2	{"n": 9, "name": "two", "tags": [], "items": [{"qty": 1, "sku": "c"}]}
```

```console runnable
$ mysql learner -e "select t.id, j.sku, j.qty from tr_t1 t, json_table(t.doc, '\$.items[*]' columns (sku text path '\$.sku', qty int path '\$.qty')) as j order by t.id, j.sku"
id	sku	qty
1	a	2
1	b	5
2	c	1
```

The same spelling as Postgres, over a column, with the same result.

```console runnable
$ mysql learner -e "select t.id, j.k, j.v from tr_t1 t, json_table(t.doc, '\$.tags[*]' columns (k for ordinality, v text path '\$')) as j order by t.id, j.k"
id	k	v
1	1	red
1	2	blue
```

Ordinality the same way.

```console runnable
$ mysql learner -e "select j.* from json_table('{\"a\": 1}', '\$' columns (b int path '\$.b', has_b int exists path '\$.b')) as j"
b	has_b
NULL	0
```

An existence column too, returning an integer rather than a boolean since there
is no boolean type.

```console runnable
$ mysql learner -e "select j.* from json_table('{\"a\": 1}', '\$' columns (d text path '\$.b' default 'none' on empty)) as j"
ERROR 3141 (22032) at line 1: Invalid JSON text in argument 1 to function JSON_TABLE: "Invalid value." at position 1.
```

And one real difference, worth the space because the message is so misleading.
The default value in that clause has to be valid JSON text rather than a SQL
literal, and a value that is not gets reported as a problem with the first
argument of the whole construct, at a position in a value nobody wrote.

```console runnable
$ mysql learner -e "select j.* from json_table('{\"a\": 1}', '\$' columns (d text path '\$.b' default '\"none\"' on empty, e text path '\$.b' null on empty)) as j"
d	e
none	NULL
```

Written as JSON text it works, and the clause for a null is a clause rather than
a value.

```console runnable
$ mysql learner -e "select j.* from json_table('{\"items\": [{\"sku\": \"a\", \"t\": [1,2]}]}', '\$.items[*]' columns (sku text path '\$.sku', nested path '\$.t[*]' columns (v int path '\$'))) as j"
sku	v
a	1
a	2
```

```console runnable
$ mysql learner -e "select j.* from json_table('{\"a\": [1,2], \"b\": [8,9]}', '\$' columns (nested path '\$.a[*]' columns (x int path '\$'), nested path '\$.b[*]' columns (y int path '\$'))) as j"
x	y
1	NULL
2	NULL
NULL	8
NULL	9
```

Nested paths behave the same way, including two siblings producing the union
shape, which is the standard behaviour that Postgres also has.

```console runnable
$ mysql learner -e "select j.* from json_table('{\"a\": \"x\"}', '\$' columns (a int path '\$.a' error on error)) as j"
ERROR 3156 (22018) at line 1: Invalid JSON value for CAST to INTEGER from column a at row 1
```

And the error clause gives a message about the cast rather than about the path,
naming the column and the row.

## The same reading in SQLite

SQLite has no document type and no standard construct, and what it has instead
is two table valued functions.

```console runnable
$ sqlite3 tr.db "create table tr_t1 (id integer primary key, doc text); insert into tr_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}]}'), (3, '{\"name\": \"three\", \"items\": []}')"
```

```console runnable
$ sqlite3 -table tr.db "select * from json_each('{\"a\": 1, \"b\": \"x\"}')"
+-----+-------+---------+------+----+--------+---------+------+
| key | value |  type   | atom | id | parent | fullkey | path |
+-----+-------+---------+------+----+--------+---------+------+
| a   | 1     | integer | 1    | 1  |        | $.a     | $    |
| b   | x     | text    | x    | 5  |        | $.b     | $    |
+-----+-------+---------+------+----+--------+---------+------+
```

The first walks one level and gives eight columns rather than two: the key, the
value, the shape, the value again for a scalar, an internal identifier, the
parent identifier, the full route to the value and the route to its container.
The identifiers are a position in the stored text and are not something to
depend on.

```console runnable
$ sqlite3 -table tr.db "select key, value, type, atom, fullkey, path from json_tree('{\"a\": {\"b\": 1}}')"
+-----+---------------+---------+------+---------+------+
| key |     value     |  type   | atom | fullkey | path |
+-----+---------------+---------+------+---------+------+
|     | {"a":{"b":1}} | object  |      | $       | $    |
| a   | {"b":1}       | object  |      | $.a     | $    |
| b   | 1             | integer | 1    | $.a.b   | $.a  |
+-----+---------------+---------+------+---------+------+
```

The second walks every depth, which neither of the other engines has as a
function. The first row is the document itself, and the route columns are how to
tell where each row came from.

```console runnable
$ sqlite3 -table tr.db "select t.id, e.key, e.value from tr_t1 t, json_each(t.doc, '\$.tags') as e order by t.id, e.key"
+----+-----+-------+
| id | key | value |
+----+-----+-------+
| 1  | 0   | red   |
| 1  | 1   | blue  |
+----+-----+-------+
```

With a path as a second argument it expands that part of the document, and the
key column is the index for an array.

```console runnable
$ sqlite3 -table tr.db "select t.id, e.key, json_extract(e.value, '\$.sku') as sku from tr_t1 t, json_each(t.doc, '\$.items') as e order by t.id, e.key"
+----+-----+-----+
| id | key | sku |
+----+-----+-----+
| 1  | 0   | a   |
+----+-----+-----+
```

Which is how an array of objects is read: expand it, then read each element with
the extraction function, because there is no column list and no type to declare.

```console runnable
$ sqlite3 -table tr.db "select (select count(*) from json_each('{}')) as from_an_empty_object, (select count(*) from json_each('[]')) as from_an_empty_array, (select count(*) from json_each('5')) as from_a_scalar, (select count(*) from json_tree('{\"a\": {\"b\": 1}}')) as every_depth"
+----------------------+---------------------+---------------+-------------+
| from_an_empty_object | from_an_empty_array | from_a_scalar | every_depth |
+----------------------+---------------------+---------------+-------------+
| 0                    | 0                   | 1             | 3           |
+----------------------+---------------------+---------------+-------------+
```

An empty object and an empty array give no rows, a scalar gives one row, and the
recursive one counts the document itself as a row.

```console runnable
$ sqlite3 tr.db "select * from json_table('{\"a\":1}', '\$')"
Error: in prepare, no such table: json_table
```

```console runnable
$ sqlite3 -table tr.db "select name from pragma_module_list where name like 'json%' order by name"
+-----------+
|   name    |
+-----------+
| json_each |
| json_tree |
+-----------+
```

No standard construct, and the two functions are the whole of it. They are
modules rather than functions, which is why they appear in a different catalogue
from the thirty two json functions.

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop table tr_t1" -c "drop table tr_t2" -c "drop type tr_item" > /dev/null
```

```console runnable
$ mysql learner -e "drop table tr_t1" > /dev/null
```

```console runnable
$ rm -f /home/learner/lab/tr/tr.db
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'tr#_%' escape '#'"
0
```

Both tables go, the type goes, the database file goes, and nothing is left.

## What to remember

There are nine of these functions for the document type and seven for the text
type, and every one of them tells the planner to expect a hundred rows whatever
the document holds.

Each function is about one shape and refuses the other one by raising, so a
document column holding documents of different shapes fails the whole statement
rather than skipping the row.

An expansion in the select list that produces nothing removes the row. A left
lateral join is the only spelling that keeps a row per document, and it is what
to reach for whenever the result has to have one.

Two expansions in the select list are evaluated in step and padded with nulls.
The same two in the from clause are a cross product. Nothing in either spelling
says which you have, and the spelling that takes several functions in one call
is the honest way to ask for the first.

The position of an element is not in the result unless the ordinality clause
asks for it, and without it there is nothing that guarantees the order either.

The column list spelling declares the types in the query and the composite type
spelling declares them once in a type, and only the second can take a base row
whose fields the document does not have to mention.

The standard construct does the expansion, the reading and the casting in one
place, and it is the only one of them with per column control over what happens
when a value does not fit.

A question about which documents have a matching element should not expand
anything: an exists clause stops at the first match and the path operator never
produces a row. MySQL has the standard construct and nothing else, and SQLite
has two table valued functions, one of which walks every depth.
```quiz
id: tr-q1
question: An expansion written in the select list returned rows for one document out of three. What happened to the other two?
options:
  - text: Their arrays were empty or missing, and a set returning function in the select list that produces no rows removes the row
    correct: true
    explain: Nothing warns, and the result looks like a table with fewer documents than the table has. The spelling that keeps a row per document is a left lateral join, which gives the documents with nothing to expand a single row with a null in the expanded column. That is the one to reach for whenever the answer has to have a row per document rather than a row per element.
  - text: The other two documents failed the expansion and were skipped
    why: A failed expansion raises for the whole statement rather than skipping a row.
  - text: The select list only evaluates the function for the first row
    why: It is evaluated for every row. The other rows produced nothing.
  - text: An order by clause was missing, so the rows were lost
    why: An order never removes rows.
```
```quiz
id: tr-q2
question: Two expansions over the same document give two rows in the select list and four rows in the from clause. Why?
options:
  - text: In the select list they are evaluated in step with each other and padded with nulls, and in the from clause they are two joins, which is a cross product
    correct: true
    explain: Both behaviours are defined and neither spelling says which one you have. The lockstep padding is rarely what anybody wanted, and when it is, the from clause has a construct that takes several functions in one call and does the same padding, which at least says in the query that the row count was decided there. Two arrays expanded as two joins multiply, and for arrays of any size that is the difference between a report and an outage.
  - text: The from clause version repeated the first array for each element of the second by mistake
    why: That is what a join does, and it is not a mistake. It is the defined behaviour of two expansions in the from clause.
  - text: The select list version dropped the rows that had no match
    why: Nothing was dropped. The shorter sequence is padded with nulls.
  - text: The two spellings differ only in which column comes first
    why: They differ in how many rows come out, which is the whole point.
```
```quiz
id: tr-q3
question: What does the ordinality clause add, and what is lost without it?
options:
  - text: A column counting the elements from one, and without it nothing in the result remembers which element was which or guarantees what order the rows arrive in
    correct: true
    explain: An array has an order and a set of rows does not, so the position has to be asked for or it is gone. It works on the pairs of an object too, where it numbers the keys in the order the document stores them, which is a way of seeing that order rather than assuming it. Any query that cares about the first element or about keeping the elements in their original order needs it.
  - text: A primary key for the expanded rows
    why: It is a counter per expansion, not a key, and it restarts for every document.
  - text: An index on the expanded values
    why: It is a column in the result. Indexes are the subject of the next lesson.
  - text: Nothing, since the rows already come back in array order
    why: Nothing guarantees that. Without an explicit order the server may return them any way it likes.
```
```quiz
id: tr-q4
question: Two of these functions expand an object into pairs. What is the difference?
options:
  - text: One returns each value as a document and the other returns it as text, so a string loses its quotes in the second
    correct: true
    explain: It is the same pair of choices the two arrow operators offered in the lesson on querying documents, and the same trap. The text version of a string is the characters inside the quotes and the text version of a number is the digits, so a value read as text and then compared or sorted is compared and sorted as text. The document version keeps the type information and can be given to another operator.
  - text: One returns only the keys and the other returns keys and values
    why: That is a third function, which returns the keys on their own.
  - text: One works on the document type and the other on the text type
    why: Both have twins for the text type. The difference is the type of the value they return.
  - text: One sorts the keys and the other keeps the order they were written in
    why: Neither chooses. The keys come out in the order the document type stores them.
```
```quiz
id: tr-q5
question: An expansion function is given a document of the wrong shape, an object where it wanted an array. What happens?
options:
  - text: It raises, and the message names the shape it cannot work with, so the whole statement fails
    correct: true
    explain: It is not a null and not an empty result. Since a document column is free to hold documents of different shapes, that means one document of the wrong shape fails a query over the whole table, and the three functions give three differently worded messages, one of which does not name the function at all. Guarding against it means filtering on the shape in the query, with the shape function or an existence test, before the expansion sees the document.
  - text: It returns no rows for that document and continues
    why: That is what the path language does. These functions raise.
  - text: It returns one row with a null
    why: There is no row to be had, and no null row is invented.
  - text: It silently treats the object as an array of one
    why: That is a rule in the path language, not in these functions.
```
```quiz
id: tr-q6
question: What can the pair of functions that take a composite type do that the pair taking a column list cannot?
options:
  - text: Take a real value as the first argument, so the fields the document does not mention come from that value rather than being null
    correct: true
    explain: That makes it the one to reach for when a document is a patch rather than a whole value, since the result is the base row with the document applied on top. The other differences are about where the names live, since the column list declares them in the query while the composite type declares them once where several queries can share them. The type can be a table, since a table has a row type.
  - text: Accept a document whose keys do not match the type
    why: Both ignore keys the target does not have.
  - text: Expand an array that is not an array of objects
    why: Both refuse that, with the same kind of message.
  - text: Avoid the cast, so a bad value cannot fail the statement
    why: Both cast each value to the declared type and both fail on a value that will not convert.
```
```quiz
id: tr-q7
question: In the standard construct a column declared as text, whose path points at an array, came back empty. Why, and what does that mean for reading the result?
options:
  - text: The value is not a scalar and the default behaviour on error is to return null, so an empty column there is a value that would not fit the type rather than a missing key
    correct: true
    explain: The clause that declares the column to be a document in text form gives the printed array instead, and the clause that asks for an error gives the same message the cast in the function spelling gives. That per column control over the empty and the error case is the one thing the function spelling has no answer for at all, since a cast either works or fails the whole statement.
  - text: The path was wrong, since an array needs a star
    why: The path found the array. It is the column type that could not hold it.
  - text: The column needs an ordinality clause to be populated
    why: Ordinality is a counter and has nothing to do with it.
  - text: The construct only reads scalars, so arrays are always null
    why: A column typed as a document gets the array, and so does a text column with the clause that says the value is a document.
```
```quiz
id: tr-q8
question: What is the row estimate the planner uses for one of these expansion functions?
options:
  - text: A hundred rows, stored in the catalogue beside the function and the same for every document
    correct: true
    explain: It cannot be a measurement, since the function has not seen the document when the plan is made. The two path functions say a thousand. The consequence is that a filter applied after an expansion is estimated from a number nobody measured, so the plan above it can be badly wrong in either direction, and a query that expands a wide array is a query whose shape the planner is guessing at.
  - text: The number of elements in the array, read from the document
    why: The document is not available at planning time.
  - text: One row, since the planner assumes the worst case
    why: The stored estimate is a hundred, which is neither the worst nor the best case.
  - text: Whatever the last execution produced
    why: Nothing records that for a function scan.
```
```quiz
id: tr-q9
question: Which statement about the other two engines is right?
options:
  - text: MySQL has the standard construct and nothing else, and SQLite has two table valued functions, one of which walks every depth
    correct: true
    explain: SQLite has no standard construct at all, and its two functions are modules rather than ordinary functions, which is why they appear in a different catalogue from its json functions. The recursive one has no equivalent in either of the other engines. MySQL has the construct with the same spelling Postgres uses, and the one real difference is that the default value in its empty clause has to be valid JSON text, with a misleading message when it is not.
  - text: Both engines have the standard construct
    why: SQLite does not, and the error says there is no such table.
  - text: SQLite has a column list for typing the expanded fields
    why: It has no types to declare, so each element is read with the extraction function instead.
  - text: MySQL has no way to number the expanded rows
    why: It has the same ordinality column as Postgres.
```
```task
id: p-tr-expanding
title: "Expanding a document, and where the call goes"
folder: /home/learner/lab/json-expanding
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-expanding
  cd /home/learner/lab/json-expanding
  rm -f pairs.txt elements.txt placing.txt counting.txt
  psql -w -q -d learner -c "drop table if exists ta_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ta_t1 (id int primary key, doc jsonb)" -c "insert into ta_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}]}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"items\": [{\"sku\": \"c\", \"qty\": 1}]}'), (3, '{\"name\": \"three\", \"items\": []}')" -c "analyze ta_t1" > /dev/null
goal: |
  Three documents are already in the database, the second with an empty tag
  list and the third with no tags at all. Expand objects and arrays, collect the
  refusals, then prove that the same expansion written four ways is not four
  spellings of one query.

  1. `pairs.txt` -- the pairs of an object and the same pairs as text, the type of
     the value each one returns, and the keys on their own
  2. `elements.txt` -- the elements of an array and the same elements as text, and
     the three refusals for the wrong shape
  3. `placing.txt` -- the same expansion in the select list, in the from clause
     with a comma, as a lateral join and as a left lateral join
  4. `counting.txt` -- two expansions in the select list and the same two with
     different lengths and the same two in the from clause, how many rows each way,
     the from clause spelling that keeps them in step, the position of each element
     and of each key, and nothing left behind
hints:
  - 'The text version of a value loses the quotes only for a string.'
  - 'An expansion in the select list that produces no rows removes the row.'
  - 'Two expansions in the from clause are two joins.'
  - 'The ordinality clause adds a column, so the alias names the value and the counter.'
solution: |
  cd /home/learner/lab/json-expanding
  rm -f pairs.txt elements.txt placing.txt counting.txt
  echo "pairs, and pairs as text:" >> pairs.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_each('{\"a\": 1, \"b\": \"x\"}')" >> pairs.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_each_text('{\"a\": 1, \"b\": \"x\"}')" >> pairs.txt
  echo "the two value types:" >> pairs.txt
  psql -w -d learner -tA -F '|' -c "select key, pg_typeof(value) as from_each from jsonb_each('{\"a\": 1}') union all select key, pg_typeof(value) as from_each_text from jsonb_each_text('{\"a\": 1}')" >> pairs.txt
  echo "the keys on their own:" >> pairs.txt
  psql -w -d learner -tAc "select * from jsonb_object_keys('{\"b\": 1, \"a\": 2}')" >> pairs.txt
  echo "elements, and elements as text:" >> elements.txt
  psql -w -d learner -tAc "select * from jsonb_array_elements('[1, \"x\", {\"a\": 1}]')" >> elements.txt
  psql -w -d learner -tAc "select * from jsonb_array_elements_text('[1, \"x\", {\"a\": 1}]')" >> elements.txt
  echo "the three refusals:" >> elements.txt
  psql -w -d learner -c "select * from jsonb_each('[1, 2]')" >> elements.txt 2>&1
  psql -w -d learner -c "select * from jsonb_array_elements('{\"a\": 1}')" >> elements.txt 2>&1
  psql -w -d learner -c "select * from jsonb_object_keys('[1]')" >> elements.txt 2>&1
  echo "in the select list:" >> placing.txt
  psql -w -d learner -tA -F '|' -c "select id, jsonb_array_elements(doc -> 'tags') as tag from ta_t1 order by id" >> placing.txt
  echo "in the from clause with a comma:" >> placing.txt
  psql -w -d learner -tA -F '|' -c "select t.id, e.tag from ta_t1 t, jsonb_array_elements(t.doc -> 'tags') as e(tag) order by t.id" >> placing.txt
  echo "as a lateral join:" >> placing.txt
  psql -w -d learner -tA -F '|' -c "select t.id, e.tag from ta_t1 t cross join lateral jsonb_array_elements(t.doc -> 'tags') as e(tag) order by t.id" >> placing.txt
  echo "and as a left lateral join:" >> placing.txt
  psql -w -d learner -tA -F '|' -c "select t.id, e.tag from ta_t1 t left join lateral jsonb_array_elements(t.doc -> 'tags') as e(tag) on true order by t.id" >> placing.txt
  echo "two expansions in the select list:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select id, jsonb_array_elements(doc -> 'tags') as tag, jsonb_array_elements(doc -> 'items') as item from ta_t1 where id = 1" >> counting.txt
  echo "the same with different lengths:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_array_elements('[1,2,3]'::jsonb) as three_elements, jsonb_array_elements('[\"x\",\"y\"]'::jsonb) as two_elements" >> counting.txt
  echo "two expansions in the from clause:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select t.id, a.tag, b.item -> 'sku' as sku from ta_t1 t, jsonb_array_elements(t.doc -> 'tags') as a(tag), jsonb_array_elements(t.doc -> 'items') as b(item) where t.id = 1 order by a.tag, sku" >> counting.txt
  echo "how many rows each way:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from ta_t1 t, jsonb_array_elements(t.doc -> 'tags') as a(tag), jsonb_array_elements(t.doc -> 'items') as b(item) where t.id = 1) as two_in_the_from_clause, (select count(*) from (select jsonb_array_elements(doc -> 'tags') as tag, jsonb_array_elements(doc -> 'items') as item from ta_t1 where id = 1) x) as two_in_the_select_list" >> counting.txt
  echo "the from clause spelling that keeps them in step:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select * from rows from (jsonb_array_elements('[1,2,3]'::jsonb), jsonb_array_elements('[\"x\",\"y\"]'::jsonb)) as r(a, b)" >> counting.txt
  echo "the position of each element, and of each key:" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select t.id, e.ord, e.tag from ta_t1 t, jsonb_array_elements(t.doc -> 'tags') with ordinality as e(tag, ord) order by t.id, e.ord" >> counting.txt
  psql -w -d learner -tA -F '|' -c "select t.id, e.ord, e.key from ta_t1 t, jsonb_each(t.doc) with ordinality as e(key, value, ord) where t.id = 3 order by e.ord" >> counting.txt
  psql -w -q -d learner -c "drop table ta_t1" > /dev/null
  echo "what is left:" >> counting.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ta#_%' escape '#'" >> counting.txt
checks:
  - name: "pairs out of an object"
    run: cd /home/learner/lab/json-expanding && test -s pairs.txt && cat pairs.txt
    expect: |
      pairs, and pairs as text:
      a|1
      b|"x"
      a|1
      b|x
      the two value types:
      a|jsonb
      a|text
      the keys on their own:
      a
      b
  - name: "elements out of an array"
    run: cd /home/learner/lab/json-expanding && test -s elements.txt && cat elements.txt
    expect: |
      elements, and elements as text:
      1
      "x"
      {"a": 1}
      1
      x
      {"a": 1}
      the three refusals:
      ERROR:  cannot call jsonb_each on a non-object
      ERROR:  cannot extract elements from an object
      ERROR:  cannot call jsonb_object_keys on an array
  - name: "four places for one expansion"
    run: cd /home/learner/lab/json-expanding && test -s placing.txt && cat placing.txt
    expect: |
      in the select list:
      1|"red"
      1|"blue"
      in the from clause with a comma:
      1|"red"
      1|"blue"
      as a lateral join:
      1|"red"
      1|"blue"
      and as a left lateral join:
      1|"red"
      1|"blue"
      2|
      3|
  - name: "how many rows come out"
    run: cd /home/learner/lab/json-expanding && test -s counting.txt && cat counting.txt
    expect: |
      two expansions in the select list:
      1|"red"|{"qty": 2, "sku": "a"}
      1|"blue"|{"qty": 5, "sku": "b"}
      the same with different lengths:
      1|"x"
      2|"y"
      3|
      two expansions in the from clause:
      1|"blue"|"a"
      1|"blue"|"b"
      1|"red"|"a"
      1|"red"|"b"
      how many rows each way:
      4|2
      the from clause spelling that keeps them in step:
      1|"x"
      2|"y"
      3|
      the position of each element, and of each key:
      1|1|"red"
      1|2|"blue"
      3|1|name
      3|2|items
      what is left:
      0
```

```task
id: p-tr-records
title: "Documents as typed columns, and back again"
folder: /home/learner/lab/json-records
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-records
  cd /home/learner/lab/json-records
  rm -f records.txt populate.txt table.txt folded.txt
  psql -w -q -d learner -c "drop table if exists tb_t1 cascade" -c "drop type if exists tb_item cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create type tb_item as (sku text, qty int)" -c "create table tb_t1 (id int primary key, doc jsonb)" -c "insert into tb_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}]}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"items\": [{\"sku\": \"c\", \"qty\": 1}]}'), (3, '{\"name\": \"three\", \"items\": []}')" -c "analyze tb_t1" > /dev/null
goal: |
  The same three documents and a composite type are in the database. Turn
  an array of objects into typed columns both ways, prove what only one of them
  can do, then fold the rows back into documents.

  1. `records.txt` -- one record and a set of them from a column list, and the four
     refusals
  2. `populate.txt` -- the same work through a composite type, a key the type does
     not have, a base row the document is applied on top of, a table row type, a
     set of them, and the refusal
  3. `table.txt` -- the column list over the table and the composite type over the
     table
  4. `folded.txt` -- the array put back together, a sum over a value inside the
     array, the pairs put back together, and nothing left behind
hints:
  - 'The column list is not optional, and the refusal is the general one for a function returning a record.'
  - 'A key missing from an object becomes a null rather than an error, but a value that will not cast fails the statement.'
  - 'A real value as the first argument supplies the fields the document does not mention.'
  - 'A table has a row type, so it can be the first argument too.'
solution: |
  cd /home/learner/lab/json-records
  rm -f records.txt populate.txt table.txt folded.txt
  echo "one record, and a set of them:" >> records.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_to_record('{\"a\": 1, \"b\": \"x\", \"c\": [1,2]}') as t(a int, b text, c jsonb)" >> records.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_to_recordset('[{\"a\": 1, \"b\": \"x\"}, {\"a\": 2}]') as t(a int, b text)" >> records.txt
  echo "the four refusals:" >> records.txt
  psql -w -d learner -c "select * from jsonb_to_record('{\"a\": 1}')" >> records.txt 2>&1
  psql -w -d learner -c "select * from jsonb_to_recordset('{\"a\": 1}') as t(a int)" >> records.txt 2>&1
  psql -w -d learner -c "select * from jsonb_to_recordset('[1, 2]') as t(a int)" >> records.txt 2>&1
  psql -w -d learner -c "select * from jsonb_to_record('{\"a\": \"x\"}') as t(a int)" >> records.txt 2>&1
  echo "a composite type instead of a column list:" >> populate.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tb_item, '{\"sku\": \"a\", \"qty\": 2}')" >> populate.txt
  echo "a key the type does not have:" >> populate.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tb_item, '{\"sku\": \"a\", \"qty\": 2, \"extra\": 9}')" >> populate.txt
  echo "a base row the document is applied on top of:" >> populate.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(row('z', 7)::tb_item, '{\"qty\": 2}')" >> populate.txt
  echo "a table row type:" >> populate.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_record(null::tb_t1, '{\"id\": 5, \"doc\": {\"a\": 1}}')" >> populate.txt
  echo "a set of them, and the refusal:" >> populate.txt
  psql -w -d learner -tA -F '|' -c "select * from jsonb_populate_recordset(null::tb_item, '[{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\"}]')" >> populate.txt
  psql -w -d learner -c "select * from jsonb_populate_recordset(null::tb_item, '{\"sku\": \"a\"}')" >> populate.txt 2>&1
  echo "the column list over the table:" >> table.txt
  psql -w -d learner -tA -F '|' -c "select t.id, r.sku, r.qty from tb_t1 t, jsonb_to_recordset(t.doc -> 'items') as r(sku text, qty int) order by t.id, r.sku" >> table.txt
  echo "and the composite type over the table:" >> table.txt
  psql -w -d learner -tA -F '|' -c "select t.id, r.* from tb_t1 t, jsonb_populate_recordset(null::tb_item, t.doc -> 'items') as r order by t.id, r.sku" >> table.txt
  echo "the array put back together:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select t.id, jsonb_agg(e.i order by e.i) = t.doc -> 'items' as round_trips from tb_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) group by t.id, t.doc order by t.id" >> folded.txt
  echo "a sum over a value inside the array:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select t.id, sum((e.i ->> 'qty')::int) as total from tb_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) group by t.id order by t.id" >> folded.txt
  echo "and the pairs put back together:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_object_agg(key, value) = '{\"a\": 1, \"b\": 2}'::jsonb as object_round_trips from jsonb_each('{\"a\": 1, \"b\": 2}')" >> folded.txt
  psql -w -q -d learner -c "drop table tb_t1" -c "drop type tb_item" > /dev/null
  echo "what is left:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'tb#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname like 'tb#_%' escape '#') as lab_types" >> folded.txt
checks:
  - name: "a column list"
    run: cd /home/learner/lab/json-records && test -s records.txt && cat records.txt
    expect: |
      one record, and a set of them:
      1|x|[1, 2]
      1|x
      2|
      the four refusals:
      ERROR:  a column definition list is required for functions returning "record"
      LINE 1: select * from jsonb_to_record('{"a": 1}')
                            ^
      ERROR:  cannot call jsonb_to_recordset on a non-array
      ERROR:  argument of jsonb_to_recordset must be an array of objects
      ERROR:  invalid input syntax for type integer: "x"
  - name: "a composite type"
    run: cd /home/learner/lab/json-records && test -s populate.txt && cat populate.txt
    expect: |
      a composite type instead of a column list:
      a|2
      a key the type does not have:
      a|2
      a base row the document is applied on top of:
      z|2
      a table row type:
      5|{"a": 1}
      a set of them, and the refusal:
      a|2
      b|
      ERROR:  cannot call jsonb_populate_recordset on a non-array
  - name: "both spellings over the table"
    run: cd /home/learner/lab/json-records && test -s table.txt && cat table.txt
    expect: |
      the column list over the table:
      1|a|2
      1|b|5
      2|c|1
      and the composite type over the table:
      1|a|2
      1|b|5
      2|c|1
  - name: "folding the rows back"
    run: cd /home/learner/lab/json-records && test -s folded.txt && cat folded.txt
    expect: |
      the array put back together:
      1|t
      2|t
      a sum over a value inside the array:
      1|7
      2|1
      and the pairs put back together:
      t
      what is left:
      0|0
```

```task
id: p-tr-standard
title: "The standard construct, the cost, and the other two engines"
folder: /home/learner/lab/json-standard
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-standard
  cd /home/learner/lab/json-standard
  rm -f standard.txt finding.txt cost.txt engines.txt tc.db
  psql -w -q -d learner -c "drop table if exists tc_t1 cascade" -c "drop table if exists tc_t2 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table tc_t1 (id int primary key, doc jsonb)" -c "insert into tc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}]}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"items\": [{\"sku\": \"c\", \"qty\": 1}]}'), (3, '{\"name\": \"three\", \"items\": []}')" -c "analyze tc_t1" > /dev/null
  mysql learner -e "drop table if exists tc_t1; create table tc_t1 (id int primary key, doc json); insert into tc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}]}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"items\": [{\"sku\": \"c\", \"qty\": 1}]}')" > /dev/null 2>&1
goal: |
  The same three documents are in the database, with two of them in MySQL.
  Write the standard construct with every kind of column it has, ask which
  documents match without expanding anything, measure what an expansion costs over
  a thousand documents, then ask the other two engines.

  1. `standard.txt` -- the construct over the table, the position and an existence
     column and a default, a nested path and two of them, the clause this server
     does not have, one array read as four column types, and the three ways a
     column can meet a value it cannot hold
  2. `finding.txt` -- what a null and an empty object give, one question asked by
     expanding and by an exists clause and by a path, and what the middle one does
  3. `cost.txt` -- a thousand documents and how many rows they are after
     expanding, the plan and the estimates, and the same answer by expanding and by
     a path
  4. `engines.txt` -- the same construct in MySQL with its position column and the
     default that has to be JSON text, the two SQLite functions with one level and
     every depth and an array of objects and the empty cases, no construct at all,
     and nothing left behind
hints:
  - 'The existence column is the only way to tell a missing key from a null without reading the document twice.'
  - 'Two nested paths beside each other do not multiply.'
  - 'A text column whose path finds an array comes back empty unless the clause says the value is a document.'
  - 'An exists clause stops at the first matching element, which the plan shows as a subplan rather than a join.'
solution: |
  cd /home/learner/lab/json-standard
  rm -f standard.txt finding.txt cost.txt engines.txt tc.db
  echo "the standard construct over the table:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select t.id, j.sku, j.qty from tc_t1 t, json_table(t.doc, '\$.items[*]' columns (sku text path '\$.sku', qty int path '\$.qty')) as j order by t.id, j.sku" >> standard.txt
  echo "the position, an existence column and a default:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"tags\": [\"red\", \"blue\"]}'::jsonb, '\$.tags[*]' columns (ord for ordinality, tag text path '\$')) as j" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": 1}'::jsonb, '\$' columns (b int path '\$.b', has_b boolean exists path '\$.b', d text path '\$.b' default 'none' on empty)) as j" >> standard.txt
  echo "a nested path, and two of them:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"items\": [{\"sku\": \"a\", \"t\": [1,2]}]}'::jsonb, '\$.items[*]' columns (sku text path '\$.sku', nested path '\$.t[*]' columns (v int path '\$'))) as j" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": [1,2], \"b\": [8,9]}'::jsonb, '\$' columns (nested path '\$.a[*]' columns (x int path '\$'), nested path '\$.b[*]' columns (y int path '\$'))) as j" >> standard.txt
  echo "the clause the standard has and this server does not:" >> standard.txt
  psql -w -d learner -c "select j.* from json_table('{\"a\": [1,2]}'::jsonb, '\$' columns (nested path '\$.a[*]' columns (x int path '\$')) plan default (cross)) as j" >> standard.txt 2>&1
  echo "one array read as four column types:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"tags\": [\"red\"], \"n\": 1}'::jsonb, '\$' columns (n int path '\$.n', as_a_document jsonb path '\$.tags', as_text text path '\$.tags', with_format text format json path '\$.tags')) as j" >> standard.txt
  echo "and the three ways a column can meet a value it cannot hold:" >> standard.txt
  psql -w -d learner -c "select j.* from json_table('{\"a\": \"x\"}'::jsonb, '\$' columns (a int path '\$.a' error on error)) as j" >> standard.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select j.* from json_table('{\"a\": \"x\"}'::jsonb, '\$' columns (null_on_error int path '\$.a' null on error, zero_on_error int path '\$.a' default 0 on error)) as j" >> standard.txt
  echo "nothing to expand:" >> finding.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from jsonb_each(null::jsonb)) as from_a_null, (select count(*) from jsonb_each('{}'::jsonb)) as from_an_empty_object, (select count(*) from json_table(null::jsonb, '\$' columns (a int path '\$.a')) as j) as from_json_table" >> finding.txt
  echo "one question three ways:" >> finding.txt
  psql -w -d learner -tA -F '|' -c "select (select count(distinct t.id) from tc_t1 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1) as by_expansion, (select count(*) from tc_t1 t where exists (select 1 from jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1)) as by_exists, (select count(*) from tc_t1 t where t.doc @? '\$.items[*] ? (@.qty > 1)') as by_a_path" >> finding.txt
  echo "and what the middle one does:" >> finding.txt
  psql -w -d learner -c "explain (costs off) select count(*) from tc_t1 t where exists (select 1 from jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int > 1)" >> finding.txt
  psql -w -q -d learner -tA -c "create table tc_t2 as select g as id, jsonb_build_object('n', g, 'items', jsonb_build_array(jsonb_build_object('sku', 'a', 'qty', g), jsonb_build_object('sku', 'b', 'qty', g + 1), jsonb_build_object('sku', 'c', 'qty', g + 2))) as doc from generate_series(1, 1000) g" -c "analyze tc_t2" -c "select count(*) as documents from tc_t2" >> cost.txt
  echo "after expanding:" >> cost.txt
  psql -w -d learner -tAc "select count(*) from tc_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i)" >> cost.txt
  echo "the plan, and the estimates:" >> cost.txt
  psql -w -d learner -c "explain (costs off) select count(*) from tc_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5" >> cost.txt
  psql -w -d learner -c "explain select count(*) from tc_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5" | grep -o 'rows=[0-9]*' | head -3 >> cost.txt
  echo "the same answer both ways:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from tc_t2 t, jsonb_array_elements(t.doc -> 'items') as e(i) where (e.i ->> 'qty')::int = 5) as by_expansion, (select count(*) from tc_t2 t where t.doc @? '\$.items[*] ? (@.qty == 5)') as by_a_path" >> cost.txt
  echo "the same construct in MySQL:" >> engines.txt
  mysql learner -e "select t.id, j.sku, j.qty from tc_t1 t, json_table(t.doc, '\$.items[*]' columns (sku text path '\$.sku', qty int path '\$.qty')) as j order by t.id, j.sku" >> engines.txt
  mysql learner -e "select t.id, j.k, j.v from tc_t1 t, json_table(t.doc, '\$.tags[*]' columns (k for ordinality, v text path '\$')) as j order by t.id, j.k" >> engines.txt
  echo "the default that has to be JSON text:" >> engines.txt
  mysql learner -e "select j.* from json_table('{\"a\": 1}', '\$' columns (d text path '\$.b' default 'none' on empty)) as j" >> engines.txt 2>&1
  mysql learner -e "select j.* from json_table('{\"a\": 1}', '\$' columns (d text path '\$.b' default '\"none\"' on empty, e text path '\$.b' null on empty)) as j" >> engines.txt
  echo "two SQLite functions instead:" >> engines.txt
  sqlite3 tc.db "create table tc_t1 (id integer primary key, doc text); insert into tc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"items\": [{\"sku\": \"a\", \"qty\": 2}]}'), (3, '{\"name\": \"three\", \"items\": []}')"
  sqlite3 -table tc.db "select * from json_each('{\"a\": 1, \"b\": \"x\"}')" >> engines.txt
  sqlite3 -table tc.db "select key, value, type, fullkey, path from json_tree('{\"a\": {\"b\": 1}}')" >> engines.txt
  sqlite3 -table tc.db "select t.id, e.key, json_extract(e.value, '\$.sku') as sku from tc_t1 t, json_each(t.doc, '\$.items') as e order by t.id, e.key" >> engines.txt
  sqlite3 -table tc.db "select (select count(*) from json_each('{}')) as from_an_empty_object, (select count(*) from json_each('5')) as from_a_scalar, (select count(*) from json_tree('{\"a\": {\"b\": 1}}')) as every_depth" >> engines.txt
  sqlite3 tc.db "select * from json_table('{\"a\":1}', '\$')" >> engines.txt 2>&1
  psql -w -q -d learner -c "drop table tc_t1" -c "drop table tc_t2" > /dev/null
  mysql learner -e "drop table tc_t1" > /dev/null
  rm -f /home/learner/lab/json-standard/tc.db
  echo "what is left:" >> engines.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'tc#_%' escape '#'" >> engines.txt
checks:
  - name: "the standard construct"
    run: cd /home/learner/lab/json-standard && test -s standard.txt && cat standard.txt
    expect: |
      the standard construct over the table:
      1|a|2
      1|b|5
      2|c|1
      the position, an existence column and a default:
      1|red
      2|blue
      |f|none
      a nested path, and two of them:
      a|1
      a|2
      1|
      2|
      |8
      |9
      the clause the standard has and this server does not:
      ERROR:  syntax error at or near "plan"
      LINE 1: ...s (nested path '$.a[*]' columns (x int path '$')) plan defau...
                                                                   ^
      one array read as four column types:
      1|["red"]||["red"]
      and the three ways a column can meet a value it cannot hold:
      ERROR:  invalid input syntax for type integer: "x"
      |0
  - name: "finding documents without expanding"
    run: cd /home/learner/lab/json-standard && test -s finding.txt && cat finding.txt
    expect: |
      nothing to expand:
      0|0|0
      one question three ways:
      1|1|1
      and what the middle one does:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Aggregate
         ->  Seq Scan on tc_t1 t
               Filter: EXISTS(SubPlan 1)
               SubPlan 1
                 ->  Function Scan on jsonb_array_elements e
                       Filter: (((i ->> 'qty'::text))::integer > 1)
      (6 rows)
  - name: "what an expansion costs"
    run: cd /home/learner/lab/json-standard && test -s cost.txt && cat cost.txt
    expect: |
      1000
      after expanding:
      3000
      the plan, and the estimates:
                               QUERY PLAN                         
      ------------------------------------------------------------
       Aggregate
         ->  Nested Loop
               ->  Seq Scan on tc_t2 t
               ->  Function Scan on jsonb_array_elements e
                     Filter: (((i ->> 'qty'::text))::integer = 5)
      (5 rows)

      rows=1
      rows=1000
      rows=1000
      the same answer both ways:
      3|3
  - name: "the other two engines"
    run: cd /home/learner/lab/json-standard && test -s engines.txt && cat engines.txt
    expect: |
      the same construct in MySQL:
      id	sku	qty
      1	a	2
      1	b	5
      2	c	1
      id	k	v
      1	1	red
      1	2	blue
      the default that has to be JSON text:
      ERROR 3141 (22032) at line 1: Invalid JSON text in argument 1 to function JSON_TABLE: "Invalid value." at position 1.
      d	e
      none	NULL
      two SQLite functions instead:
      +-----+-------+---------+------+----+--------+---------+------+
      | key | value |  type   | atom | id | parent | fullkey | path |
      +-----+-------+---------+------+----+--------+---------+------+
      | a   | 1     | integer | 1    | 1  |        | $.a     | $    |
      | b   | x     | text    | x    | 5  |        | $.b     | $    |
      +-----+-------+---------+------+----+--------+---------+------+
      +-----+---------------+---------+---------+------+
      | key |     value     |  type   | fullkey | path |
      +-----+---------------+---------+---------+------+
      |     | {"a":{"b":1}} | object  | $       | $    |
      | a   | {"b":1}       | object  | $.a     | $    |
      | b   | 1             | integer | $.a.b   | $.a  |
      +-----+---------------+---------+---------+------+
      +----+-----+-----+
      | id | key | sku |
      +----+-----+-----+
      | 1  | 0   | a   |
      +----+-----+-----+
      +----------------------+---------------+-------------+
      | from_an_empty_object | from_a_scalar | every_depth |
      +----------------------+---------------+-------------+
      | 0                    | 1             | 3           |
      +----------------------+---------------+-------------+
      Error: in prepare, no such table: json_table
      what is left:
      0
```
